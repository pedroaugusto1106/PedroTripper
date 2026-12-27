import SwiftUI
import MapKit

struct ContentView: View {
    @EnvironmentObject var bluetooth: TripperBluetoothManager
    @EnvironmentObject var location: LocationManager
    @EnvironmentObject var route: RouteManager

    @State private var selectedTab = 0
    @State private var pinText = ""
    @State private var searchText = ""
    @State private var compassEnabled = true
    @State private var autoNight = true
    @State private var manualNight = false
    @State private var bottomMode: BottomMode = .totalDistance
    @State private var routeStartedShownFor: String?
    @State private var showingRouteLine = false

    // Atalhos, recentes e resumo (persistidos)
    @State private var homeAddress = UserDefaults.standard.string(forKey: "shortcutHome") ?? ""
    @State private var workAddress = UserDefaults.standard.string(forKey: "shortcutWork") ?? ""
    @State private var editingShortcut: String?   // "Casa" ou "Trabalho"
    @State private var shortcutDraft = ""
    @State private var recentDestinations: [String] =
        UserDefaults.standard.stringArray(forKey: "recentDestinations") ?? []
    @State private var totalKm = UserDefaults.standard.double(forKey: "totalKmRodados")
    @State private var tripCount = UserDefaults.standard.integer(forKey: "tripCount")
    @State private var lastKmLocation: CLLocation?

    enum BottomMode: String, CaseIterable {
        case totalDistance = "Distância total"
        case arrival = "Hora de chegada"
        case remaining = "Tempo restante"
        case none = "Nada"
    }

    // MARK: - Tema

    private let cardColor = Color(white: 0.09)
    private let cardStroke = Color(white: 0.18)
    private let accentRed = Color(red: 0.85, green: 0.13, blue: 0.10)
    private let gold = Color(red: 0.85, green: 0.68, blue: 0.30)

    private var night: Bool {
        if !autoNight { return manualNight }
        let hour = Calendar.current.component(.hour, from: Date())
        return hour >= 18 || hour < 6
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Bom dia, Pedro"
        case 12..<18: return "Boa tarde, Pedro"
        default: return "Boa noite, Pedro"
        }
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            homeTab
                .tabItem { Label("Início", systemImage: "house.fill") }
                .tag(0)
            motoTab
                .tabItem { Label("Moto", systemImage: "antenna.radiowaves.left.and.right") }
                .tag(1)
            settingsTab
                .tabItem { Label("Ajustes", systemImage: "gearshape.fill") }
                .tag(2)
        }
        .tint(accentRed)
        .preferredColorScheme(.dark)
        .onAppear { location.requestPermissionAndStart() }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            tick()
        }
        .sheet(isPresented: .constant(bluetooth.state == .awaitingPIN)) {
            pinSheet
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: Binding(
            get: { editingShortcut != nil },
            set: { if !$0 { editingShortcut = nil } }
        )) {
            shortcutSheet
        }
        .fullScreenCover(isPresented: $showingRouteLine) {
            RouteLineView()
        }
    }

    // MARK: - Componentes visuais

    private func sectionTitle(_ title: String) -> some View {
        HStack(spacing: 12) {
            Rectangle().fill(cardStroke).frame(height: 1)
            Text(title)
                .font(.subheadline.bold())
                .tracking(2)
                .foregroundColor(gold)
                .fixedSize()
            Rectangle().fill(cardStroke).frame(height: 1)
        }
        .padding(.vertical, 4)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardColor)
        .cornerRadius(18)
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(cardStroke, lineWidth: 1))
    }

    private func bigRedButton(_ title: String, systemImage: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                Text(title).font(.headline.bold()).tracking(1)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(accentRed)
            .cornerRadius(16)
        }
    }

    private var statusPill: some View {
        HStack(spacing: 8) {
            Circle().fill(statusColor).frame(width: 9, height: 9)
            Text(statusShortText).font(.subheadline.bold())
        }
        .foregroundColor(statusColor)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(statusColor.opacity(0.15))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(statusColor.opacity(0.5), lineWidth: 1))
    }

    private var statusShortText: String {
        switch bluetooth.state {
        case .connected: return "Conectado"
        case .scanning: return "Procurando…"
        case .connecting: return "Conectando…"
        case .awaitingPIN: return "Digite o PIN no Pod"
        case .bluetoothOff: return "Bluetooth desligado"
        default: return "Desconectado"
        }
    }

    private var statusText: String {
        switch bluetooth.state {
        case .bluetoothOff: return "Bluetooth desligado/sem permissão"
        case .idle: return "Desconectado"
        case .scanning: return "Procurando RE_DISP… (ligue a ignição)"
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
        default: return accentRed
        }
    }

    // MARK: - Aba Início

    private var homeTab: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(greeting)
                        .font(.largeTitle.bold())
                        .foregroundColor(.white)
                    statusPill

                    card {
                        HStack(spacing: 12) {
                            shortcutButton(title: "Casa", systemImage: "house.fill",
                                           address: homeAddress)
                            shortcutButton(title: "Trabalho", systemImage: "briefcase.fill",
                                           address: workAddress)
                        }
                        bigRedButton("ABRIR O MAPA", systemImage: "map.fill") {
                            selectedTab = 1
                        }
                    }

                    sectionTitle("ROTAS RECENTES")
                    card {
                        if recentDestinations.isEmpty {
                            Text("Você ainda não tem rotas recentes. Quando fizer a primeira viagem, ela aparece aqui.")
                                .foregroundColor(.gray)
                        } else {
                            ForEach(recentDestinations, id: \.self) { name in
                                Button {
                                    searchDestination(name)
                                } label: {
                                    HStack {
                                        Image(systemName: "clock.arrow.circlepath")
                                            .foregroundColor(accentRed)
                                        Text(name).foregroundColor(.white)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .foregroundColor(.gray)
                                    }
                                }
                                if name != recentDestinations.last {
                                    Divider().background(cardStroke)
                                }
                            }
                        }
                    }

                    sectionTitle("RESUMO")
                    card {
                        HStack {
                            Text("KM RODADOS")
                                .font(.subheadline.bold()).tracking(2)
                                .foregroundColor(.gray)
                            Spacer()
                            Text("\(tripCount) viagem(ns)")
                                .font(.caption.bold())
                                .foregroundColor(.white)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(accentRed)
                                .clipShape(Capsule())
                        }
                        Text(String(format: "%.1f km", totalKm)
                                .replacingOccurrences(of: ".", with: ","))
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                    }
                }
                .padding(18)
            }
        }
    }

    private func shortcutButton(title: String, systemImage: String,
                                address: String) -> some View {
        Button {
            if address.isEmpty {
                shortcutDraft = ""
                editingShortcut = title
            } else {
                searchDestination(address)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage).foregroundColor(accentRed)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundColor(.white)
                    Text(address.isEmpty ? "Toque para salvar" : address)
                        .font(.caption).foregroundColor(.gray).lineLimit(1)
                }
                Spacer()
            }
            .padding(14)
            .background(Color.black.opacity(0.6))
            .cornerRadius(14)
        }
        .contextMenu {
            Button("Editar endereço") {
                shortcutDraft = address
                editingShortcut = title
            }
        }
    }

    private var shortcutSheet: some View {
        VStack(spacing: 20) {
            Text("Endereço de \(editingShortcut ?? "")")
                .font(.title2.bold()).foregroundColor(.white)
            TextField("Rua, número, bairro, cidade", text: $shortcutDraft)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
            bigRedButton("SALVAR", systemImage: "checkmark") {
                let value = shortcutDraft.trimmingCharacters(in: .whitespaces)
                if editingShortcut == "Casa" {
                    homeAddress = value
                    UserDefaults.standard.set(value, forKey: "shortcutHome")
                } else {
                    workAddress = value
                    UserDefaults.standard.set(value, forKey: "shortcutWork")
                }
                editingShortcut = nil
                if !value.isEmpty { searchDestination(value) }
            }
            Button("Cancelar") { editingShortcut = nil }
                .foregroundColor(.gray)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .presentationDetents([.medium])
    }

    // MARK: - Aba Moto (conexão + navegação)

    private var motoTab: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(spacing: 6) {
                        Text("PedroTripper")
                            .font(.largeTitle.bold()).foregroundColor(.white)
                        Text("Conecte-se ao visor da sua moto")
                            .foregroundColor(.gray)
                        statusPill.padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity)

                    if bluetooth.isConnected {
                        card {
                            Text(statusText).foregroundColor(.white)
                            bigRedButton("VOLTAR AO RELÓGIO", systemImage: "clock.fill") {
                                bluetooth.returnToClock()
                            }
                            Button("Desconectar", role: .destructive) {
                                bluetooth.disconnect()
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        bigRedButton(
                            bluetooth.state == .scanning ? "PROCURANDO…" : "PROCURAR A MOTO",
                            systemImage: "antenna.radiowaves.left.and.right"
                        ) {
                            bluetooth.startScan()
                        }
                        Button("Reconectar no Pod conhecido") {
                            bluetooth.reconnectKnown()
                        }
                        .foregroundColor(gold)
                        .frame(maxWidth: .infinity)
                    }

                    if !bluetooth.discovered.isEmpty {
                        sectionTitle("ENCONTRADOS")
                        card {
                            ForEach(bluetooth.discovered) { device in
                                Button {
                                    bluetooth.connect(to: device)
                                } label: {
                                    HStack {
                                        Image(systemName: "dot.radiowaves.left.and.right")
                                            .foregroundColor(accentRed)
                                        Text(device.name).foregroundColor(.white)
                                        Spacer()
                                        Text("\(device.rssi) dBm").foregroundColor(.gray)
                                    }
                                }
                            }
                        }
                    }

                    sectionTitle("NAVEGAÇÃO")
                    navigationContent
                }
                .padding(18)
            }
        }
    }

    @ViewBuilder
    private var navigationContent: some View {
        if route.isNavigating {
            card {
                Text("Rota para \(route.destinationName)")
                    .font(.headline).foregroundColor(.white)
                if let step = route.currentStep {
                    Text(step.instructions)
                        .font(.title3.bold()).foregroundColor(.white)
                    Text("Manobra em \(formatDistance(route.distanceToManeuver))")
                        .foregroundColor(gold)
                    Text("Restante: \(formatDistance(route.remainingDistance))")
                        .foregroundColor(.gray)
                }
                bigRedButton("VER SÓ A LINHA DA ROTA",
                             systemImage: "point.topleft.down.curvedto.point.bottomright.up") {
                    showingRouteLine = true
                }
                Button("Encerrar rota", role: .destructive) {
                    route.stopRoute()
                    routeStartedShownFor = nil
                    lastKmLocation = nil
                }
                .frame(maxWidth: .infinity)
            }
            card {
                Text("Passos").font(.headline).foregroundColor(.white)
                ForEach(Array(route.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top) {
                        Image(systemName: index == route.currentStepIndex
                              ? "location.fill" : "circle")
                            .foregroundColor(index == route.currentStepIndex ? accentRed : .gray)
                        VStack(alignment: .leading) {
                            Text(step.instructions).foregroundColor(.white)
                            Text(formatDistance(step.distance))
                                .font(.caption).foregroundColor(.gray)
                        }
                    }
                    .opacity(index < route.currentStepIndex ? 0.4 : 1)
                }
            }
        } else {
            card {
                HStack(spacing: 10) {
                    TextField("Para onde vamos?", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { route.search(query: searchText, near: location.location) }
                    Button("Buscar") {
                        route.search(query: searchText, near: location.location)
                    }
                    .font(.headline.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(accentRed)
                    .cornerRadius(10)
                }
                if route.isCalculating {
                    ProgressView("Calculando rota…").tint(accentRed)
                }
                if let error = route.errorMessage {
                    Text(error).foregroundColor(accentRed)
                }
            }
            if !route.searchResults.isEmpty {
                card {
                    Text("Resultados").font(.headline).foregroundColor(.white)
                    ForEach(route.searchResults, id: \.self) { item in
                        Button {
                            startRoute(to: item)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name ?? "Sem nome").foregroundColor(.white)
                                if let title = item.placemark.title {
                                    Text(title).font(.caption).foregroundColor(.gray)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Aba Ajustes

    private var settingsTab: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Ajustes")
                        .font(.largeTitle.bold()).foregroundColor(.white)

                    sectionTitle("VISOR DO POD")
                    card {
                        Toggle("Mostrar bússola sem rota", isOn: $compassEnabled)
                            .foregroundColor(.white).tint(accentRed)
                        Toggle("Modo noturno automático", isOn: $autoNight)
                            .foregroundColor(.white).tint(accentRed)
                        if !autoNight {
                            Toggle("Modo noturno", isOn: $manualNight)
                                .foregroundColor(.white).tint(accentRed)
                        }
                        Picker("Linha inferior do Pod", selection: $bottomMode) {
                            ForEach(BottomMode.allCases, id: \.self) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .foregroundColor(.white).tint(gold)
                        if let course = location.courseDegrees {
                            Text("Rumo atual: \(Int(course))° (\(TripperProtocol.compassNames[TripperProtocol.compassSector(headingDegrees: course)]))")
                                .foregroundColor(.gray)
                        } else {
                            Text("Rumo: aguardando movimento/GPS")
                                .foregroundColor(.gray)
                        }
                    }

                    sectionTitle("DADOS")
                    card {
                        Button("Apagar rotas recentes e resumo", role: .destructive) {
                            recentDestinations = []
                            totalKm = 0
                            tripCount = 0
                            UserDefaults.standard.removeObject(forKey: "recentDestinations")
                            UserDefaults.standard.removeObject(forKey: "totalKmRodados")
                            UserDefaults.standard.removeObject(forKey: "tripCount")
                        }
                    }

                    sectionTitle("REGISTRO")
                    card {
                        if bluetooth.logLines.isEmpty {
                            Text("Sem registros ainda.").foregroundColor(.gray)
                        }
                        ForEach(Array(bluetooth.logLines.suffix(30).enumerated()),
                                id: \.offset) { _, line in
                            Text(line)
                                .font(.caption.monospaced())
                                .foregroundColor(.gray)
                        }
                    }
                }
                .padding(18)
            }
        }
    }

    // MARK: - PIN

    private var pinSheet: some View {
        VStack(spacing: 20) {
            Text("PIN do Tripper Pod").font(.title2.bold()).foregroundColor(.white)
            Text("Digite os 6 números que apareceram no visor da moto.")
                .multilineTextAlignment(.center)
                .foregroundColor(.gray)
            TextField("000000", text: $pinText)
                .keyboardType(.numberPad)
                .font(.largeTitle.monospaced())
                .multilineTextAlignment(.center)
                .foregroundColor(.white)
                .onChange(of: pinText) { newValue in
                    pinText = String(newValue.filter(\.isNumber).prefix(6))
                }
            bigRedButton("CONECTAR", systemImage: "checkmark") {
                bluetooth.submitPIN(pinText)
                pinText = ""
            }
            .disabled(pinText.count != 6)
            .opacity(pinText.count == 6 ? 1 : 0.4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .presentationDetents([.medium])
    }

    // MARK: - Ações de rota

    private func searchDestination(_ query: String) {
        searchText = query
        selectedTab = 1
        route.search(query: query, near: location.location)
    }

    private func startRoute(to item: MKMapItem) {
        route.startRoute(to: item, from: location.location)
        tripCount += 1
        UserDefaults.standard.set(tripCount, forKey: "tripCount")
        lastKmLocation = location.location
        if let name = item.name, !name.isEmpty {
            var recents = recentDestinations.filter { $0 != name }
            recents.insert(name, at: 0)
            recentDestinations = Array(recents.prefix(8))
            UserDefaults.standard.set(recentDestinations, forKey: "recentDestinations")
        }
    }

    // MARK: - Atualização 1×/s

    private func tick() {
        route.update(with: location.location)
        accumulateKm()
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

    /// Soma ao total a distância percorrida enquanto navega.
    private func accumulateKm() {
        guard route.isNavigating, let current = location.location else {
            lastKmLocation = nil
            return
        }
        if let last = lastKmLocation {
            let delta = current.distance(from: last)
            // Ignora ruído do GPS parado e saltos impossíveis.
            if delta >= 5 && delta <= 500 {
                totalKm += delta / 1000
                UserDefaults.standard.set(totalKm, forKey: "totalKmRodados")
            }
        }
        lastKmLocation = current
    }

    private func formatDistance(_ meters: Double) -> String {
        if meters < 1000 { return "\(Int(meters.rounded())) m" }
        return String(format: "%.1f km", meters / 1000)
            .replacingOccurrences(of: ".", with: ",")
    }
}
