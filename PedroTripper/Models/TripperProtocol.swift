import Foundation

/// Implementação do protocolo BLE do Tripper Pod a partir da documentação
/// pública de interoperabilidade (docs/PROTOCOL.md do projeto WazeTripper,
/// licença Apache-2.0). Nenhum código de terceiros foi copiado.
///
/// Formato: todo pacote tem 20 bytes = 18 de payload + CRC-16/CCITT-FALSE
/// (polinômio 0x1021, init 0xFFFF, MSB first, sem XOR final), big-endian.
enum TripperProtocol {

    // MARK: - CRC

    static func crc16(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                if crc & 0x8000 != 0 {
                    crc = (crc << 1) ^ 0x1021
                } else {
                    crc <<= 1
                }
            }
        }
        return crc
    }

    /// Monta um pacote de 20 bytes a partir de até 18 bytes de payload.
    static func packet(_ payload: [UInt8]) -> Data {
        var bytes = Array(payload.prefix(18))
        while bytes.count < 18 { bytes.append(0) }
        let crc = crc16(bytes)
        bytes.append(UInt8(crc >> 8))
        bytes.append(UInt8(crc & 0xFF))
        return Data(bytes)
    }

    // MARK: - Pacotes fixos

    /// Novo dispositivo: o Pod mostra um PIN de 6 dígitos.
    static var handshakeShowPIN: Data { packet([0x21, 0x01]) }

    /// Dispositivo já pareado.
    static var handshakeResume: Data { packet([0x21, 0x00]) }

    /// Keepalive: o Pod derruba o link ~5 s após o último pacote.
    static var ping: Data { packet([0x03, 0x00]) }

    /// PIN digitado pelo usuário, em ASCII (até 6 caracteres).
    static func pinPacket(_ pin: String) -> Data {
        var payload: [UInt8] = [0x20]
        payload.append(contentsOf: Array(pin.utf8.prefix(6)))
        return packet(payload)
    }

    /// Ajusta o relógio do Pod (formato 24 h).
    static func setTimePacket(date: Date = Date()) -> Data {
        let cal = Calendar.current
        let hour = UInt8(cal.component(.hour, from: date))
        let minute = UInt8(cal.component(.minute, from: date))
        return packet([0x50, hour, minute])
    }

    // MARK: - Codificação de distância

    /// Até 999 m: metros crus, unidade 1. Acima: km × 10, unidade 2.
    static func encodeDistance(meters: Double) -> (value: UInt16, unit: UInt8) {
        let m = max(0, meters)
        if m <= 999 {
            return (UInt16(m.rounded()), 1)
        }
        return (UInt16(min(65535, (m / 100).rounded())), 2)
    }

    // MARK: - Linha inferior da tela de navegação

    enum BottomLine {
        case none
        case totalDistance(meters: Double)
        case arrivalTime(Date)
        case timeRemaining(seconds: TimeInterval)

        var bytes: [UInt8] {
            switch self {
            case .none:
                return [0xFF, 0xFF, 0xFF]
            case .totalDistance(let meters):
                let (value, unit) = encodeDistance(meters: meters)
                return [UInt8(value >> 8), UInt8(value & 0xFF), unit]
            case .arrivalTime(let date):
                let cal = Calendar.current
                return [UInt8(cal.component(.hour, from: date)),
                        UInt8(cal.component(.minute, from: date)), 0]
            case .timeRemaining(let seconds):
                let total = max(0, Int(seconds))
                return [UInt8(min(255, total / 3600)),
                        UInt8((total % 3600) / 60), 0]
            }
        }
    }

    // MARK: - Telas (CMD_NAVIGATE 10 11)

    /// Intensidade do byte [6] conforme a distância da manobra, +1 à noite.
    static func intensity(distanceMeters: Double, night: Bool) -> UInt8 {
        let base: UInt8
        switch distanceMeters {
        case ...10: base = 0x50
        case ...20: base = 0x40
        case ...45: base = 0x30
        case ...70: base = 0x20
        case ...95: base = 0x10
        default: base = 0x00
        }
        return base + (night ? 1 : 0)
    }

    static func navigationPacket(icon: UInt8,
                                 distanceMeters: Double,
                                 nextIcon: UInt8?,
                                 bottomLine: BottomLine,
                                 night: Bool) -> Data {
        let (value, unit) = encodeDistance(meters: distanceMeters)
        var payload: [UInt8] = [
            0x10, 0x11,
            icon,
            UInt8(value >> 8), UInt8(value & 0xFF),
            unit,
            intensity(distanceMeters: distanceMeters, night: night),
            nextIcon ?? 0xFF,
            0xFF, 0xFF,
            0x41
        ]
        payload.append(contentsOf: bottomLine.bytes)
        return packet(payload)
    }

    /// Tela "rota iniciada" (ícone grande 0x45), mostrada por ~2 s.
    static func routeStartedPacket(night: Bool) -> Data {
        packet([0x10, 0x11, 0x45, 0x00, 0x00, 0x01, night ? 1 : 0,
                0xFF, 0xFF, 0xFF, 0x41, 0xFF, 0xFF, 0xFF])
    }

    /// Tela de recalculando (ícone 0x1C).
    static func recalculatingPacket(night: Bool) -> Data {
        packet([0x10, 0x11, 0x1C, 0x00, 0x00, 0x00, night ? 1 : 0])
    }

    // MARK: - Bússola

    /// Códigos de direção por setor de 45°: N, NE, E, SE, S, SW, W, NW.
    static let compassCodes: [UInt8] = [0x10, 0x50, 0x20, 0x70, 0x40, 0x80, 0x30, 0x60]
    static let compassNames = ["N", "NE", "E", "SE", "S", "SO", "O", "NO"]

    static func compassSector(headingDegrees: Double) -> Int {
        let normalized = (headingDegrees.truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360)
        return Int((normalized + 22.5) / 45) % 8
    }

    static func compassPacket(headingDegrees: Double, night: Bool) -> Data {
        let code = compassCodes[compassSector(headingDegrees: headingDegrees)]
        return packet([0x10, 0x11, 0x41, 0, 0, 0, night ? 1 : 0,
                       0xFF, 0, 0, 0, 0xFF, 0xFF, 0xFF, code])
    }
}

/// Códigos de ícone de manobra (bytes [2] e [7] da tela de navegação).
enum TripperIcon {
    static let destination: UInt8 = 0x00
    static let mergeRight: UInt8 = 0x03
    static let mergeLeft: UInt8 = 0x04
    static let forkRight: UInt8 = 0x05
    static let forkLeft: UInt8 = 0x06
    static let exitRight: UInt8 = 0x2D   // saída acentuada à direita
    static let exitLeft: UInt8 = 0x2E
    static let straight: UInt8 = 0x09
    static let turnLeft: UInt8 = 0x14
    static let turnRight: UInt8 = 0x15
    static let sharpLeft: UInt8 = 0x16
    static let sharpRight: UInt8 = 0x17
    static let slightLeft: UInt8 = 0x18
    static let slightRight: UInt8 = 0x19
    static let uTurn: UInt8 = 0x3D
    static let keepRightSoft: UInt8 = 0x27
    static let keepLeftSoft: UInt8 = 0x28
    static let depart: UInt8 = 0x3C
    static let blank: UInt8 = 0xFF

    /// Rotatória (trânsito pela direita): 0x32 + (saída − 1), saída 1–9.
    static func roundabout(exit: Int) -> UInt8 {
        0x32 + UInt8(min(9, max(1, exit)) - 1)
    }
}
