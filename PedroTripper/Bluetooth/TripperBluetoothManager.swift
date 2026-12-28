import Foundation
import CoreBluetooth

/// Gerencia os dois papéis BLE exigidos pelo Tripper Pod:
/// - Central: conecta no Pod (anuncia como `RE_DISP`) e escreve os pacotes.
/// - Peripheral: hospeda o mesmo serviço/característica para receber as
///   respostas que o Pod escreve de volta (a característica dele não tem NOTIFY).
final class TripperBluetoothManager: NSObject, ObservableObject {

    static let serviceUUID = CBUUID(string: "01FF0100-BA5E-F4EE-5CA1-EB1E5E4B1CE0")
    static let characteristicUUID = CBUUID(string: "01FF0101-BA5E-F4EE-5CA1-EB1E5E4B1CE0")
    static let deviceName = "RE_DISP"

    enum State: Equatable {
        case bluetoothOff
        case idle
        case scanning
        case connecting
        case awaitingPIN
        case connected
        case disconnected(String)
    }

    struct DiscoveredDevice: Identifiable {
        let id: UUID
        let name: String
        let rssi: Int
        let peripheral: CBPeripheral
    }

    @Published var state: State = .idle
    @Published var discovered: [DiscoveredDevice] = []
    @Published var logLines: [String] = []
    @Published var lastReplyHex: String = ""

    private var central: CBCentralManager!
    private var peripheralManager: CBPeripheralManager!
    private var pod: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var localCharacteristic: CBMutableCharacteristic?

    private var writeQueue: [Data] = []
    private var isWriting = false
    private var lastWriteAt = Date.distantPast
    private var currentScreen: Data?
    private var lastScreenSentAt = Date.distantPast
    private var keepaliveTimer: Timer?
    private var userDisconnected = false
    private var clockReturnRequested = false
    private var lastAutoReconnectAttemptAt = Date.distantPast
    private var autoConnectToken = 0
    private var suppressNextAutoReconnect = false

    /// Reconectar sozinho no Pod conhecido (Ajustes, padrão ligado).
    /// Lido direto do UserDefaults para valer também fora da tela.
    var autoReconnectEnabled: Bool {
        UserDefaults.standard.object(forKey: "autoReconnect") as? Bool ?? true
    }

    var hasKnownPod: Bool { knownDeviceUUID != nil }

    private let knownDeviceKey = "knownTripperPodUUID"
    private var knownDeviceUUID: UUID? {
        get { UserDefaults.standard.string(forKey: knownDeviceKey).flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: knownDeviceKey) }
    }

    var isConnected: Bool { state == .connected || state == .awaitingPIN }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
        peripheralManager = CBPeripheralManager(delegate: self, queue: .main)
    }

    // MARK: - Ações públicas

    func startScan() {
        guard central.state == .poweredOn else {
            state = .bluetoothOff
            return
        }
        userDisconnected = false
        discovered.removeAll()
        state = .scanning
        log("Procurando \(Self.deviceName)… (ligue a ignição: o Pod anuncia por ~30 s)")
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func stopScan() {
        central.stopScan()
        if state == .scanning { state = .idle }
    }

    func connect(to device: DiscoveredDevice) {
        userDisconnected = false
        central.stopScan()
        pod = device.peripheral
        pod?.delegate = self
        state = .connecting
        log("Conectando em \(device.name)…")
        central.connect(device.peripheral, options: nil)
    }

    /// Reconecta no Pod conhecido, se houver.
    func reconnectKnown() {
        guard let uuid = knownDeviceUUID,
              let peripheral = central.retrievePeripherals(withIdentifiers: [uuid]).first
        else {
            startScan()
            return
        }
        userDisconnected = false
        pod = peripheral
        peripheral.delegate = self
        state = .connecting
        log("Reconectando no Tripper Pod conhecido…")
        central.connect(peripheral, options: nil)
    }

    /// Reconexão automática: ao abrir/voltar ao app, quando o
    /// Bluetooth liga e periodicamente (tick da tela). Se houver Pod
    /// conhecido e não estiver conectado/procurando, tenta conectar
    /// direto nele — já pareado, não pede PIN (handshake de retomada).
    /// Respeita o "Desconectar" manual e o toggle dos Ajustes.
    func attemptAutoReconnect() {
        guard autoReconnectEnabled, !userDisconnected,
              central.state == .poweredOn,
              let uuid = knownDeviceUUID,
              state == .idle || isDisconnectedState,
              Date().timeIntervalSince(lastAutoReconnectAttemptAt) >= 20,
              let peripheral = central.retrievePeripherals(
                  withIdentifiers: [uuid]).first
        else { return }
        lastAutoReconnectAttemptAt = Date()
        pod = peripheral
        peripheral.delegate = self
        state = .connecting
        log("Reconectando sozinho no Tripper Pod conhecido…")
        central.connect(peripheral, options: nil)
        // Se a moto estiver desligada, a conexão fica pendente: após
        // 45 s sem link, cancela e volta a "Desconectado" para a tela
        // não ficar presa em "Conectando…" (a próxima tentativa
        // periódica tenta de novo quando a ignição ligar).
        autoConnectToken += 1
        let token = autoConnectToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self] in
            guard let self, token == self.autoConnectToken,
                  self.state == .connecting, let pod = self.pod else { return }
            self.suppressNextAutoReconnect = true
            self.central.cancelPeripheralConnection(pod)
            self.state = .idle
            self.log("Pod não respondeu (ignição desligada?); tento de novo depois.")
        }
    }

    private var isDisconnectedState: Bool {
        if case .disconnected = state { return true }
        return false
    }

    func disconnect() {
        userDisconnected = true
        stopKeepalive()
        currentScreen = nil
        if let pod { central.cancelPeripheralConnection(pod) }
        state = .idle
        log("Desconectado pelo usuário.")
    }

    func submitPIN(_ pin: String) {
        let clean = pin.filter(\.isNumber)
        guard clean.count == 6 else {
            log("PIN inválido: digite os 6 números mostrados no Pod.")
            return
        }
        log("Enviando PIN…")
        send(TripperProtocol.pinPacket(clean))
        finishHandshake()
    }

    /// Define a tela atual (navegação/bússola). Ela é reenviada a cada ~2 s
    /// porque o firmware do Pod derruba o link se a tela parar de chegar.
    func showScreen(_ packet: Data) {
        currentScreen = packet
        send(packet)
        lastScreenSentAt = Date()
    }

    /// Para de enviar telas: o Pod derruba o link sozinho em ~5 s e a
    /// reconexão automática o traz de volta no relógio nativo.
    func returnToClock() {
        clockReturnRequested = true
        currentScreen = nil
        log("Voltando ao relógio: aguardando o Pod encerrar e reconectar…")
    }

    // MARK: - Handshake

    private func beginHandshake() {
        // Esperar ~200 ms após a descoberta antes da primeira escrita.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, let pod = self.pod else { return }
            self.startKeepalive()
            if pod.identifier == self.knownDeviceUUID {
                self.log("Dispositivo conhecido: handshake de retomada.")
                self.send(TripperProtocol.handshakeResume)
                self.finishHandshake()
            } else {
                self.log("Novo dispositivo: o Pod vai mostrar um PIN.")
                self.send(TripperProtocol.handshakeShowPIN)
                self.state = .awaitingPIN
            }
        }
    }

    private func finishHandshake() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            self.send(TripperProtocol.setTimePacket())
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.send(TripperProtocol.ping)
                self.send(TripperProtocol.ping)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if let pod = self.pod { self.knownDeviceUUID = pod.identifier }
                    self.state = .connected
                    self.log("Conectado ao Tripper Pod ✔")
                }
            }
        }
    }

    // MARK: - Keepalive e reenvio de tela

    private func startKeepalive() {
        stopKeepalive()
        keepaliveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, self.isConnected else { return }
            let now = Date()
            if let screen = self.currentScreen,
               now.timeIntervalSince(self.lastScreenSentAt) >= 2 {
                self.send(screen)
                self.lastScreenSentAt = now
            } else if now.timeIntervalSince(self.lastWriteAt) >= 2 {
                self.send(TripperProtocol.ping)
            }
        }
    }

    private func stopKeepalive() {
        keepaliveTimer?.invalidate()
        keepaliveTimer = nil
    }

    // MARK: - Fila de escrita serializada

    private func send(_ data: Data) {
        writeQueue.append(data)
        processQueue()
    }

    private func processQueue() {
        guard !isWriting, !writeQueue.isEmpty,
              let pod, let characteristic = writeCharacteristic else { return }

        let data = writeQueue[0]
        let type: CBCharacteristicWriteType =
            characteristic.properties.contains(.writeWithoutResponse)
            ? .withoutResponse : .withResponse

        if type == .withoutResponse && !pod.canSendWriteWithoutResponse {
            return // peripheralIsReady(toSendWriteWithoutResponse:) retoma a fila
        }

        isWriting = true
        writeQueue.removeFirst()
        pod.writeValue(data, for: characteristic, type: type)
        lastWriteAt = Date()

        if type == .withoutResponse {
            // Sem callback de confirmação: pequena pausa entre pacotes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                self?.isWriting = false
                self?.processQueue()
            }
        }
        // Com resposta, didWriteValueFor libera a fila.
    }

    private func log(_ message: String) {
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        logLines.append("[\(time)] \(message)")
        if logLines.count > 200 { logLines.removeFirst(logLines.count - 200) }
    }
}

// MARK: - CBCentralManagerDelegate

extension TripperBluetoothManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn {
            state = .bluetoothOff
            log("Bluetooth desligado ou sem permissão.")
        } else if state == .bluetoothOff {
            state = .idle
        }
        if central.state == .poweredOn {
            attemptAutoReconnect()
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let name = peripheral.name
            ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
            ?? ""
        guard name == Self.deviceName || name.hasPrefix(Self.deviceName) else { return }
        if !discovered.contains(where: { $0.id == peripheral.identifier }) {
            discovered.append(DiscoveredDevice(id: peripheral.identifier,
                                               name: name,
                                               rssi: RSSI.intValue,
                                               peripheral: peripheral))
            log("Encontrado: \(name) (sinal \(RSSI.intValue) dBm)")
        }
        // Achou o Pod conhecido durante a procura: conecta sozinho.
        if autoReconnectEnabled, !userDisconnected,
           peripheral.identifier == knownDeviceUUID, state == .scanning {
            connect(to: DiscoveredDevice(id: peripheral.identifier, name: name,
                                         rssi: RSSI.intValue,
                                         peripheral: peripheral))
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        autoConnectToken += 1 // cancela o timeout da reconexão automática
        log("Link BLE estabelecido; descobrindo serviços…")
        peripheral.discoverServices([Self.serviceUUID])
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        state = .disconnected(error?.localizedDescription ?? "Falha ao conectar")
        log("Falha ao conectar: \(error?.localizedDescription ?? "erro desconhecido")")
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        stopKeepalive()
        writeCharacteristic = nil
        writeQueue.removeAll()
        isWriting = false

        if userDisconnected || suppressNextAutoReconnect {
            suppressNextAutoReconnect = false
            state = .idle
            return
        }
        // Queda pelo watchdog do Pod (ou volta ao relógio): ele volta a
        // anunciar na hora, então reconectamos automaticamente — se o
        // toggle estiver ligado (a volta ao relógio, ação explícita,
        // reconecta de qualquer forma para o relógio nativo aparecer).
        let reason = clockReturnRequested ? "volta ao relógio" : "link encerrado pelo Pod"
        let shouldReconnect = clockReturnRequested || autoReconnectEnabled
        clockReturnRequested = false
        state = .disconnected(reason)
        guard shouldReconnect else {
            log("Desconectado (\(reason)).")
            return
        }
        log("Desconectado (\(reason)). Reconectando em 1 s…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, !self.userDisconnected else { return }
            self.reconnectKnown()
        }
    }
}

// MARK: - CBPeripheralDelegate

extension TripperBluetoothManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) else {
            log("Serviço do Tripper não encontrado neste dispositivo.")
            return
        }
        peripheral.discoverCharacteristics([Self.characteristicUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard let characteristic = service.characteristics?
            .first(where: { $0.uuid == Self.characteristicUUID }) else {
            log("Característica de escrita não encontrada.")
            return
        }
        writeCharacteristic = characteristic
        log("Característica pronta. Iniciando handshake…")
        beginHandshake()
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let error {
            log("Erro de escrita: \(error.localizedDescription)")
        }
        isWriting = false
        processQueue()
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        processQueue()
    }
}

// MARK: - CBPeripheralManagerDelegate (respostas do Pod)

extension TripperBluetoothManager: CBPeripheralManagerDelegate {
    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral.state == .poweredOn else { return }
        let characteristic = CBMutableCharacteristic(
            type: Self.characteristicUUID,
            properties: [.write, .writeWithoutResponse],
            value: nil,
            permissions: [.writeable]
        )
        let service = CBMutableService(type: Self.serviceUUID, primary: true)
        service.characteristics = [characteristic]
        localCharacteristic = characteristic
        peripheral.add(service)
        log("Serviço local ativo para receber respostas do Pod.")
    }

    func peripheralManager(_ peripheral: CBPeripheralManager,
                           didReceiveWrite requests: [CBATTRequest]) {
        for request in requests {
            if let value = request.value {
                lastReplyHex = value.map { String(format: "%02X", $0) }.joined(separator: " ")
                log("Resposta do Pod: \(lastReplyHex)")
            }
            peripheral.respond(to: request, withResult: .success)
        }
    }
}
