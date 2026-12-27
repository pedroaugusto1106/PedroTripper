import SwiftUI
import MapKit

struct ContentView: View {
    @EnvironmentObject var bluetooth: TripperBluetoothManager
    @EnvironmentObject var location: LocationManager
    @EnvironmentObject var route: RouteManager

    @State private var pinText = ""
    @State private var searchText = ""
    @State private var compassEnabled = true
    @State private var autoNight = true
    @State private var manualNight = false
    @State private var bottomMode: BottomMode = .totalDistance
    @State private var routeStartedShownFor: String?
    @State private var showingRouteLine = false

    enum BottomMode: String, CaseIterable {
        case totalDistance = "Distância total"
        case arrival = "Hora de chegada"
        case remaining = "Tempo restante"
        case none = "Nada"
    }

    private var night: Bool {
        if !autoNight { return manualNight }
        let hour = Calendar.current.component(.hour, from: Date())
        return hour >= 18 || hour < 6
    }

    var body: some View {
        TabView {
            connectionTab
                .tabItem { Label("Conexão", systemImage: "antenna.radiowaves.left.and.right") }
            navigationTab
                .tabItem { Label("Navegação", systemImage: "location.north.line.fill") }
        }
        .onAppear { location.requestPermissionAndStart() }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            tick()
        }
        .sheet(isPresented: .constant(bluetooth.state == .awaitingPIN)) {
            pinSheet
                .interactiveDismissDisabled()
        }
        .fullScreenCover(isPresented: $showingRouteLine) {
            RouteLineView()
        }
    }

    // MARK: - Aba de conexão

    private var connectionTab: some View {
        NavigationStack {
            List {
                Section("Status") {
                    HStack {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 12, height: 12)
                        Text(statusText)
                    }
                    if bluetooth.isConnected {
                        Button("Voltar ao relógio do Pod") { bluetooth.returnToClock() }
                        Button("Desconectar", role: .destructive) { bluetooth.disconnect() }
                    } else {
                        Button("Procurar Tripper Pod") { bluetooth.startScan() }
                        Button("Reconectar no Pod conhecido") { bluetooth.reconnectKnown() }
                    }
                }

                if !bluetooth.discovered.isEmpty {
                    Section("Encontrados") {
                        ForEach(bluetooth.discovered) { device in
                            Button {
                                bluetooth.connect(to: device)
                            } label: {
                                HStack {
                                    Text(device.name)
                                    Spacer()
                                    Text("\(device.rssi) dBm").foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Section("Tela sem rota") {
                    Toggle("Mostrar bússola no Pod", isOn: $compassEnabled)
                    Toggle("Modo noturno automático", isOn: $autoNight)
                    if !autoNight {
                        Toggle("Modo noturno", isOn: $manualNight)
                    }
                    if let course = location.courseDegrees {
                        Text("Rumo atual: \(Int(course))° (\(TripperProtocol.compassNames[TripperProtocol.compassSector(headingDegrees: course)]))")
                    } else {
                        Text("Rumo: aguardando movimento/GPS")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Registro") {
                    ForEach(Array(bluetooth.logLines.suffix(30).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced())
                    }
                }
            }
            .navigationTitle("Pedro Tripper")
        }
    }

    private var statusText: String {
        switch bluetooth.state {
        case .bluetoothOff: return "Bluetooth desligado/sem permissão"
        case .idle: return "Desconectado"
        case .scanning: return "Procurando RE_DISP…"
        case .connecting: return "Conectando…"
        case .awaitingPIN: return "Digite o PIN mostrado no Pod"
        case .connected: return "Conectado ao Tripper Pod ✔"
        case .disconnected(let reason): return "Desconectado (\(reason))"
        }
    }

    private var statusColor: Color {
        switch bluetooth.state {
        case .connected: return .green
        case .scanning, .connecting, .awaitingPIN: return .orange
        default: return .red
        }
    }

    private var pinSheet: some View {
        VStack(spacing: 20) {
            Text("PIN do Tripper Pod").font(.title2.bold())
            Text("Digite os 6 números que apareceram no visor da moto.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            TextField("000000", text: $pinText)
                .keyboardType(.numberPad)
                .font(.largeTitle.monospaced())
                .multilineTextAlignment(.center)
                .onChange(of: pinText) { newValue in
                    pinText = String(newValue.filter(\.isNumber).prefix(6))
                }
            Button("Conectar") {
                bluetooth.submitPIN(pinText)
                pinText = ""
            }
            .buttonStyle(.borderedProminent)
            .disabled(pinText.count != 6)
        }
        .padding()
        .presentationDetents([.medium])
    }

    // MARK: - Aba de navegação

    private var navigationTab: some View {
        NavigationStack {
            List {
                if route.isNavigating {
                    Section("Rota para \(route.destinationName)") {
                        if let step = route.currentStep {
                            Text(step.instructions).font(.headline)
                            Text("Manobra em \(formatDistance(route.distanceToManeuver))")
                            Text("Restante: \(formatDistance(route.remainingDistance))")
                                .foregroundStyle(.secondary)
                        }
                        Picker("Linha inferior do Pod", selection: $bottomMode) {
                            ForEach(BottomMode.allCases, id: \.self) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        Button {
                            showingRouteLine = true
                        } label: {
                            Label("Ver só a linha da rota", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                        }
                        Button("Encerrar rota", role: .destructive) {
                            route.stopRoute()
                            routeStartedShownFor = nil
                        }
                    }
                    Section("Passos") {
                        ForEach(Array(route.steps.enumerated()), id: \.offset) { index, step in
                            HStack {
                                Image(systemName: index == route.currentStepIndex
                                      ? "location.fill" : "circle")
                                VStack(alignment: .leading) {
                                    Text(step.instructions)
                                    Text(formatDistance(step.distance))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .opacity(index < route.currentStepIndex ? 0.4 : 1)
                        }
                    }
                } else {
                    Section("Destino") {
                        HStack {
                            TextField("Para onde vamos?", text: $searchText)
                                .onSubmit {
                                    route.search(query: searchText, near: location.location)
                                }
                            Button("Buscar") {
                                route.search(query: searchText, near: location.location)
                            }
                        }
                        if route.isCalculating {
                            ProgressView("Calculando rota…")
                        }
                        if let error = route.errorMessage {
                            Text(error).foregroundStyle(.red)
                        }
                    }
                    if !route.searchResults.isEmpty {
                        Section("Resultados") {
                            ForEach(route.searchResults, id: \.self) { item in
                                Button {
                                    route.startRoute(to: item, from: location.location)
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(item.name ?? "Sem nome")
                                        if let title = item.placemark.title {
                                            Text(title)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Navegação")
        }
    }

    // MARK: - Atualização 1×/s

    private func tick() {
        route.update(with: location.location)
        guard bluetooth.state == .connected else { return }

        if route.isNavigating {
            if routeStartedShownFor != route.destinationName {
                routeStartedShownFor = route.destinationName
                bluetooth.showScreen(TripperProtocol.routeStartedPacket(night: night))
                return
            }
            let bottom: TripperProtocol.BottomLine
            switch bottomMode {
            case .totalDistance:
                bottom = .totalDistance(meters: route.remainingDistance)
            case .arrival:
                bottom = .arrivalTime(Date().addingTimeInterval(route.expectedTravelTime))
            case .remaining:
                bottom = .timeRemaining(seconds: route.expectedTravelTime)
            case .none:
                bottom = .none
            }
            bluetooth.showScreen(TripperProtocol.navigationPacket(
                icon: route.currentIcon,
                distanceMeters: route.distanceToManeuver,
                nextIcon: route.nextIcon,
                bottomLine: bottom,
                night: night
            ))
        } else if compassEnabled, let course = location.courseDegrees {
            bluetooth.showScreen(TripperProtocol.compassPacket(
                headingDegrees: course, night: night))
        }
    }

    private func formatDistance(_ meters: Double) -> String {
        if meters < 1000 { return "\(Int(meters.rounded())) m" }
        return String(format: "%.1f km", meters / 1000)
            .replacingOccurrences(of: ".", with: ",")
    }
}
