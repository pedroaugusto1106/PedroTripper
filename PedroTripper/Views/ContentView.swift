import SwiftUI
import MapKit

struct ContentView: View {
    @EnvironmentObject var bluetooth: TripperBluetoothManager
    @EnvironmentObject var location: LocationManager
    @EnvironmentObject var route: RouteManager

    @AppStorage("appLanguage") private var appLanguage = "pt"
    @AppStorage("appTheme") private var appTheme = "auto"   // "auto", "day" ou "night"
    @AppStorage("mapBackground") private var mapBackground = "map"  // "map" ou "clean"
    @AppStorage("voiceEnabled") private var voiceEnabled = true
    @AppStorage("speedAlertEnabled") private var speedAlertEnabled = false
    @AppStorage("speedAlertLimitKmh") private var speedAlertLimitKmh = 80.0
    @AppStorage("autoReconnect") private var autoReconnect = true
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var voiceGuide = VoiceGuide()
    @State private var overSpeedSince: Date?
    @State private var lastSpeedAlertAt = Date.distantPast
    @State private var tickCount = 0
    @State private var lastTickAt = Date.distantPast
    @State private var arrivalAnnounced = false
    @State private var currentHour = Calendar.current.component(.hour, from: Date())
    @State private var selectedTab = 0
    @State private var pinText = ""
    @State private var searchText = ""
    @State private var compassEnabled = true
    @State private var autoNight = true
    @State private var manualNight = false
    @State private var bottomMode: BottomMode = .totalDistance
    @State private var routeStartedShownFor: String?
    @State private var showingRouteLine = false
    @State private var arrivalShownOnPod = false

    /// Texto no idioma escolhido nos Ajustes ("pt" ou "en").
    private func t(_ pt: String, _ en: String) -> String {
        appLanguage == "en" ? en : pt
    }

    // Atalhos, recentes e resumo (persistidos)
    @State private var homeAddress = UserDefaults.standard.string(forKey: "shortcutHome") ?? ""
    @State private var workAddress = UserDefaults.standard.string(forKey: "shortcutWork") ?? ""
    @State private var editingShortcut: String?   // "home" ou "work"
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

    private func bottomModeLabel(_ mode: BottomMode) -> String {
        switch mode {
        case .totalDistance: return t("Distância total", "Total distance")
        case .arrival: return t("Hora de chegada", "Arrival time")
        case .remaining: return t("Tempo restante", "Time remaining")
        case .none: return t("Nada", "Nothing")
        }
    }

    // MARK: - Tema

    private let accentRed = Color(red: 0.85, green: 0.13, blue: 0.10)

    /// Tema efetivo: dia = fundo branco/vermelho (sol), noite = preto/vermelho.
    /// No automático, dia das 6h às 18h e noite das 18h às 6h.
    private var isDayTheme: Bool {
        switch appTheme {
        case "day": return true
        case "night": return false
        default: return currentHour >= 6 && currentHour < 18
        }
    }

    private var bgColor: Color { isDayTheme ? .white : .black }
    private var cardColor: Color { isDayTheme ? Color(white: 0.94) : Color(white: 0.09) }
    private var cardStroke: Color { isDayTheme ? Color(white: 0.82) : Color(white: 0.18) }
    private var textColor: Color { isDayTheme ? .black : .white }
    private var secondaryTextColor: Color { isDayTheme ? Color(white: 0.35) : .gray }
    private var sectionTitleColor: Color {
        isDayTheme ? Color(red: 0.62, green: 0.07, blue: 0.05)
                   : Color(red: 0.85, green: 0.68, blue: 0.30)
    }

    private var night: Bool {
        if !autoNight { return manualNight }
        let hour = Calendar.current.component(.hour, from: Date())
        return hour >= 18 || hour < 6
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return t("Bom dia, Pedro", "Good morning, Pedro")
        case 12..<18: return t("Boa tarde, Pedro", "Good afternoon, Pedro")
        default: return t("Boa noite, Pedro", "Good evening, Pedro")
        }
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            homeTab
                .tabItem { Label(t("Início", "Home"), systemImage: "house.fill") }
                .tag(0)
            motoTab
                .tabItem { Label(t("Moto", "Bike"), systemImage: "antenna.radiowaves.left.and.right") }
                .tag(1)
            settingsTab
                .tabItem { Label(t("Ajustes", "Settings"), systemImage: "gearshape.fill") }
                .tag(2)
        }
        .tint(accentRed)
        .preferredColorScheme(isDayTheme ? .light : .dark)
        .onAppear {
            // Atualizar a tela do Pod a cada GPS/bússola, não só pelo
            // timer da interface: em segundo plano o timer para e o
            // visor congela na última imagem.
            location.onUpdate = { tick() }
            location.requestPermissionAndStart()
            bluetooth.attemptAutoReconnect()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { bluetooth.attemptAutoReconnect() }
        }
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
            RouteNavigationView(isDayTheme: isDayTheme)
        }
        .alert(t("Você chegou!", "You have arrived!"),
               isPresented: Binding(get: { route.arrived },
                                    set: { if !$0 { route.clearArrival() } })) {
            Button("OK") { route.clearArrival() }
        } message: {
            Text(t("Destino alcançado: \(route.arrivedDestinationName). Boa viagem, Pedro!",
                   "Destination reached: \(route.arrivedDestinationName). Have a great trip, Pedro!"))
        }
    }

    // MARK: - Componentes visuais

    private func sectionTitle(_ title: String) -> some View {
        HStack(spacing: 12) {
            Rectangle().fill(cardStroke).frame(height: 1)
            Text(title)
                .font(.subheadline.bold())
                .tracking(2)
                .foregroundColor(sectionTitleColor)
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
        case .connected: return t("Conectado", "Connected")
        case .scanning: return t("Procurando…", "Searching…")
        case .connecting: return t("Conectando…", "Connecting…")
        case .awaitingPIN: return t("Digite o PIN no Pod", "Enter the PIN on the Pod")
        case .bluetoothOff: return t("Bluetooth desligado", "Bluetooth off")
        default: return t("Desconectado", "Disconnected")
        }
    }

    private var statusText: String {
        switch bluetooth.state {
        case .bluetoothOff: return t("Bluetooth desligado/sem permissão", "Bluetooth off / no permission")
        case .idle: return t("Desconectado", "Disconnected")
        case .scanning: return t("Procurando RE_DISP… (ligue a ignição)", "Searching for RE_DISP… (turn on the ignition)")
        case .connecting: return t("Conectando…", "Connecting…")
        case .awaitingPIN: return t("Digite o PIN mostrado no Pod", "Enter the PIN shown on the Pod")
        case .connected: return t("Conectado ao Tripper Pod ✔", "Connected to the Tripper Pod ✔")
        case .disconnected(let reason): return t("Desconectado (\(reason))", "Disconnected (\(reason))")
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
            bgColor.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(greeting)
                        .font(.largeTitle.bold())
                        .foregroundColor(textColor)
                    statusPill

                    card {
                        HStack(spacing: 12) {
                            shortcutButton(key: "home", title: t("Casa", "Home"),
                                           systemImage: "house.fill", address: homeAddress)
                            shortcutButton(key: "work", title: t("Trabalho", "Work"),
                                           systemImage: "briefcase.fill", address: workAddress)
                        }
                        bigRedButton(t("ABRIR O MAPA", "OPEN THE MAP"), systemImage: "map.fill") {
                            selectedTab = 1
                        }
                    }

                    sectionTitle(t("ROTAS RECENTES", "RECENT ROUTES"))
                    card {
                        if recentDestinations.isEmpty {
                            Text(t("Você ainda não tem rotas recentes. Quando fizer a primeira viagem, ela aparece aqui.", "No recent routes yet. After your first trip, it will show up here."))
                                .foregroundColor(secondaryTextColor)
                        } else {
                            ForEach(recentDestinations, id: \.self) { name in
                                Button {
                                    searchDestination(name)
                                } label: {
                                    HStack {
                                        Image(systemName: "clock.arrow.circlepath")
                                            .foregroundColor(accentRed)
                                        Text(name).foregroundColor(textColor)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .foregroundColor(secondaryTextColor)
                                    }
                                }
                                if name != recentDestinations.last {
                                    Divider().background(cardStroke)
                                }
                            }
                        }
                    }

                    sectionTitle(t("RESUMO", "SUMMARY"))
                    card {
                        HStack {
                            Text(t("KM RODADOS", "KM RIDDEN"))
                                .font(.subheadline.bold()).tracking(2)
                                .foregroundColor(secondaryTextColor)
                            Spacer()
                            Text(t("\(tripCount) viagem(ns)", "\(tripCount) trip(s)"))
                                .font(.caption.bold())
                                .foregroundColor(.white)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(accentRed)
                                .clipShape(Capsule())
                        }
                        Text(appLanguage == "en"
                             ? String(format: "%.1f km", totalKm)
                             : String(format: "%.1f km", totalKm)
                                .replacingOccurrences(of: ".", with: ","))
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .foregroundColor(textColor)
                    }
                }
                .padding(18)
            }
        }
    }

    private func shortcutButton(key: String, title: String, systemImage: String,
                                address: String) -> some View {
        Button {
            if address.isEmpty {
                shortcutDraft = ""
                editingShortcut = key
            } else {
                searchDestination(address)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage).foregroundColor(accentRed)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundColor(textColor)
                    Text(address.isEmpty ? t("Toque para salvar", "Tap to save") : address)
                        .font(.caption).foregroundColor(secondaryTextColor).lineLimit(1)
                }
                Spacer()
            }
            .padding(14)
            .background(bgColor)
            .cornerRadius(14)
        }
        .contextMenu {
            Button(t("Editar endereço", "Edit address")) {
                shortcutDraft = address
                editingShortcut = key
            }
        }
    }

    private var shortcutSheet: some View {
        VStack(spacing: 20) {
            Text(editingShortcut == "work"
                 ? t("Endereço do Trabalho", "Work address")
                 : t("Endereço de Casa", "Home address"))
                .font(.title2.bold()).foregroundColor(textColor)
            TextField(t("Rua, número, bairro, cidade", "Street, number, district, city"), text: $shortcutDraft)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
            bigRedButton(t("SALVAR", "SAVE"), systemImage: "checkmark") {
                let value = shortcutDraft.trimmingCharacters(in: .whitespaces)
                if editingShortcut == "home" {
                    homeAddress = value
                    UserDefaults.standard.set(value, forKey: "shortcutHome")
                } else {
                    workAddress = value
                    UserDefaults.standard.set(value, forKey: "shortcutWork")
                }
                editingShortcut = nil
                if !value.isEmpty { searchDestination(value) }
            }
            Button(t("Cancelar", "Cancel")) { editingShortcut = nil }
                .foregroundColor(secondaryTextColor)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(bgColor)
        .presentationDetents([.medium])
    }

    // MARK: - Aba Moto (conexão + navegação)

    private var motoTab: some View {
        ZStack {
            bgColor.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(spacing: 6) {
                        Text("PedroTripper")
                            .font(.largeTitle.bold()).foregroundColor(textColor)
                        Text(t("Conecte-se ao visor da sua moto", "Connect to your bike display"))
                            .foregroundColor(secondaryTextColor)
                        statusPill.padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity)

                    if bluetooth.isConnected {
                        card {
                            Text(statusText).foregroundColor(textColor)
                            bigRedButton(t("VOLTAR AO RELÓGIO", "BACK TO CLOCK"), systemImage: "clock.fill") {
                                bluetooth.returnToClock()
                            }
                            Button(t("Desconectar", "Disconnect"), role: .destructive) {
                                bluetooth.disconnect()
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        bigRedButton(
                            bluetooth.state == .scanning ? t("PROCURANDO…", "SEARCHING…") : t("PROCURAR A MOTO", "FIND THE BIKE"),
                            systemImage: "antenna.radiowaves.left.and.right"
                        ) {
                            bluetooth.startScan()
                        }
                        Button(t("Reconectar no Pod conhecido", "Reconnect to known Pod")) {
                            bluetooth.reconnectKnown()
                        }
                        .foregroundColor(sectionTitleColor)
                        .frame(maxWidth: .infinity)
                    }

                    if !bluetooth.discovered.isEmpty {
                        sectionTitle(t("ENCONTRADOS", "FOUND"))
                        card {
                            ForEach(bluetooth.discovered) { device in
                                Button {
                                    bluetooth.connect(to: device)
                                } label: {
                                    HStack {
                                        Image(systemName: "dot.radiowaves.left.and.right")
                                            .foregroundColor(accentRed)
                                        Text(device.name).foregroundColor(textColor)
                                        Spacer()
                                        Text("\(device.rssi) dBm").foregroundColor(secondaryTextColor)
                                    }
                                }
                            }
                        }
                    }

                    sectionTitle(t("NAVEGAÇÃO", "NAVIGATION"))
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
                Text(t("Rota para \(route.destinationName)", "Route to \(route.destinationName)"))
                    .font(.headline).foregroundColor(textColor)
                if let step = route.currentStep {
                    Text(step.instructions)
                        .font(.title3.bold()).foregroundColor(textColor)
                    Text(t("Manobra em \(formatDistance(route.distanceToManeuver))", "Maneuver in \(formatDistance(route.distanceToManeuver))"))
                        .foregroundColor(sectionTitleColor)
                    Text(t("Restante: \(formatDistance(route.remainingDistance))", "Remaining: \(formatDistance(route.remainingDistance))"))
                        .foregroundColor(secondaryTextColor)
                    Text(t("Chegada às \(formatTime(route.arrivalDate)) • faltam \(formatDuration(route.remainingTravelTime))",
                           "Arrives at \(formatTime(route.arrivalDate)) • \(formatDuration(route.remainingTravelTime)) to go"))
                        .foregroundColor(secondaryTextColor)
                }
                if isOverSpeedLimit {
                    Label(t("Acima do seu limite de \(Int(speedAlertLimitKmh)) km/h",
                            "Above your \(Int(speedAlertLimitKmh)) km/h limit"),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.headline.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(accentRed)
                        .cornerRadius(12)
                }
                if route.isRerouting {
                    ProgressView(t("Recalculando rota…", "Rerouting…"))
                        .tint(accentRed)
                        .foregroundColor(textColor)
                }
                bigRedButton(t("VER A ROTA NO MAPA", "SEE ROUTE ON MAP"),
                             systemImage: "point.topleft.down.curvedto.point.bottomright.up") {
                    showingRouteLine = true
                }
                Button(t("Encerrar rota", "End route"), role: .destructive) {
                    route.stopRoute()
                    voiceGuide.reset()
                    overSpeedSince = nil
                    routeStartedShownFor = nil
                    lastKmLocation = nil
                }
                .frame(maxWidth: .infinity)
            }
            card {
                Text(t("Passos", "Steps")).font(.headline).foregroundColor(textColor)
                ForEach(Array(route.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top) {
                        Image(systemName: index == route.currentStepIndex
                              ? "location.fill" : "circle")
                            .foregroundColor(index == route.currentStepIndex ? accentRed : secondaryTextColor)
                        VStack(alignment: .leading) {
                            Text(step.instructions).foregroundColor(textColor)
                            Text(formatDistance(step.distance))
                                .font(.caption).foregroundColor(secondaryTextColor)
                        }
                    }
                    .opacity(index < route.currentStepIndex ? 0.4 : 1)
                }
            }
        } else {
            card {
                HStack(spacing: 10) {
                    TextField(t("Para onde vamos?", "Where to?"), text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { route.search(query: searchText, near: location.location) }
                    Button(t("Buscar", "Search")) {
                        route.search(query: searchText, near: location.location)
                    }
                    .font(.headline.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(accentRed)
                    .cornerRadius(10)
                }
                if route.isSearching {
                    ProgressView(t("Buscando destino…", "Searching…")).tint(accentRed)
                }
                if route.isCalculating {
                    ProgressView(t("Calculando rota…", "Calculating route…")).tint(accentRed)
                }
                if route.searchFailed {
                    Text(t("Não consegui buscar agora — pode ser a internet. Confira a conexão e toque em Buscar de novo.",
                           "Search failed — it may be your connection. Check it and tap Search again."))
                        .foregroundColor(accentRed)
                }
                if let error = route.errorMessage {
                    Text(error).foregroundColor(accentRed)
                }
            }
            if !route.searchResults.isEmpty {
                card {
                    Text(t("Resultados", "Results")).font(.headline).foregroundColor(textColor)
                    ForEach(route.searchResults, id: \.self) { item in
                        Button {
                            startRoute(to: item)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name ?? t("Sem nome", "Unnamed")).foregroundColor(textColor)
                                if let title = item.placemark.title {
                                    Text(title).font(.caption).foregroundColor(secondaryTextColor)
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
            bgColor.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(t("Ajustes", "Settings"))
                        .font(.largeTitle.bold()).foregroundColor(textColor)

                    sectionTitle(t("IDIOMA", "LANGUAGE"))
                    card {
                        Picker(t("Idioma", "Language"), selection: $appLanguage) {
                            Text("Português").tag("pt")
                            Text("English").tag("en")
                        }
                        .pickerStyle(.segmented)
                    }

                    sectionTitle(t("APARÊNCIA", "APPEARANCE"))
                    card {
                        Picker(t("Aparência", "Appearance"), selection: $appTheme) {
                            Text(t("Automático", "Automatic")).tag("auto")
                            Text(t("Dia", "Day")).tag("day")
                            Text(t("Noite", "Night")).tag("night")
                        }
                        .pickerStyle(.segmented)
                        Text(t("Automático: branco de dia (6h–18h) e preto à noite, para enxergar melhor no sol.", "Automatic: white during the day (6am–6pm) and black at night, for better visibility in the sun."))
                            .font(.caption)
                            .foregroundColor(secondaryTextColor)
                    }

                    sectionTitle(t("TELA DE ROTA", "ROUTE SCREEN"))
                    card {
                        Picker(t("Fundo do mapa", "Map background"), selection: $mapBackground) {
                            Text(t("Mapa", "Map")).tag("map")
                            Text(t("Linha limpa", "Clean line")).tag("clean")
                        }
                        .pickerStyle(.segmented)
                        Text(t("Mapa mostra ruas, rodovias e entradas atrás da linha da rota. Linha limpa mostra só o caminho, sem mapa.",
                               "Map shows streets, highways and exits behind the route line. Clean line shows only the path, with no map."))
                            .font(.caption)
                            .foregroundColor(secondaryTextColor)
                    }

                    sectionTitle(t("VOZ E ALERTAS", "VOICE & ALERTS"))
                    card {
                        Toggle(t("Voz nas manobras", "Voice guidance"), isOn: $voiceEnabled)
                            .foregroundColor(textColor).tint(accentRed)
                        Text(t("O celular fala a manobra a 500 m, 200 m e na hora, no fone ou intercomunicador, sem cortar a música.",
                               "Your phone speaks each maneuver at 500 m, 200 m and right at the turn, through your earbuds or intercom, without cutting the music."))
                            .font(.caption)
                            .foregroundColor(secondaryTextColor)
                        Toggle(t("Aviso de velocidade", "Speed warning"), isOn: $speedAlertEnabled)
                            .foregroundColor(textColor).tint(accentRed)
                        if speedAlertEnabled {
                            Stepper(value: $speedAlertLimitKmh, in: 30...120, step: 10) {
                                Text(t("Meu limite: \(Int(speedAlertLimitKmh)) km/h",
                                       "My limit: \(Int(speedAlertLimitKmh)) km/h"))
                                    .foregroundColor(textColor)
                            }
                            .tint(accentRed)
                        }
                        Text(t("O limite é definido por você, não é o limite da via — o mapa não informa a velocidade permitida de cada rua. Passando do seu limite por mais de 5 segundos, a tela destaca e a voz avisa.",
                               "This limit is set by you, not the road's speed limit — the map does not provide the allowed speed for each street. Above your limit for over 5 seconds, the screen highlights it and the voice warns you."))
                            .font(.caption)
                            .foregroundColor(secondaryTextColor)
                    }

                    sectionTitle(t("VISOR DO POD", "POD DISPLAY"))
                    card {
                        Toggle(t("Reconectar sozinho no Pod", "Reconnect to the Pod automatically"), isOn: $autoReconnect)
                            .foregroundColor(textColor).tint(accentRed)
                        Text(t("Ao abrir o aplicativo ou ligar a ignição, ele conecta no visor conhecido sem você tocar em nada (sem PIN, já pareado).",
                               "When you open the app or turn on the ignition, it connects to the known display by itself (no PIN, already paired)."))
                            .font(.caption)
                            .foregroundColor(secondaryTextColor)
                        Toggle(t("Mostrar bússola sem rota", "Show compass without a route"), isOn: $compassEnabled)
                            .foregroundColor(textColor).tint(accentRed)
                        Toggle(t("Modo noturno automático", "Automatic night mode"), isOn: $autoNight)
                            .foregroundColor(textColor).tint(accentRed)
                        if !autoNight {
                            Toggle(t("Modo noturno", "Night mode"), isOn: $manualNight)
                                .foregroundColor(textColor).tint(accentRed)
                        }
                        Picker(t("Linha inferior do Pod", "Pod bottom line"), selection: $bottomMode) {
                            ForEach(BottomMode.allCases, id: \.self) { mode in
                                Text(bottomModeLabel(mode)).tag(mode)
                            }
                        }
                        .foregroundColor(textColor).tint(sectionTitleColor)
                        if let course = location.courseDegrees {
                            Text(t("Rumo atual: \(Int(course))° (\(TripperProtocol.compassNames[TripperProtocol.compassSector(headingDegrees: course)]))", "Current heading: \(Int(course))° (\(TripperProtocol.compassNames[TripperProtocol.compassSector(headingDegrees: course)]))"))
                                .foregroundColor(secondaryTextColor)
                        } else {
                            Text(t("Rumo: aguardando movimento/GPS", "Heading: waiting for movement/GPS"))
                                .foregroundColor(secondaryTextColor)
                        }
                    }

                    sectionTitle(t("DADOS", "DATA"))
                    card {
                        Button(t("Apagar rotas recentes e resumo", "Delete recent routes and summary"), role: .destructive) {
                            recentDestinations = []
                            totalKm = 0
                            tripCount = 0
                            UserDefaults.standard.removeObject(forKey: "recentDestinations")
                            UserDefaults.standard.removeObject(forKey: "totalKmRodados")
                            UserDefaults.standard.removeObject(forKey: "tripCount")
                        }
                    }

                    sectionTitle(t("REGISTRO", "LOG"))
                    card {
                        if bluetooth.logLines.isEmpty {
                            Text(t("Sem registros ainda.", "No log entries yet.")).foregroundColor(secondaryTextColor)
                        }
                        ForEach(Array(bluetooth.logLines.suffix(30).enumerated()),
                                id: \.offset) { _, line in
                            Text(line)
                                .font(.caption.monospaced())
                                .foregroundColor(secondaryTextColor)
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
            Text(t("PIN do Tripper Pod", "Tripper Pod PIN")).font(.title2.bold()).foregroundColor(textColor)
            Text(t("Digite os 6 números que apareceram no visor da moto.", "Enter the 6 numbers shown on the bike display."))
                .multilineTextAlignment(.center)
                .foregroundColor(secondaryTextColor)
            TextField("000000", text: $pinText)
                .keyboardType(.numberPad)
                .font(.largeTitle.monospaced())
                .multilineTextAlignment(.center)
                .foregroundColor(textColor)
                .onChange(of: pinText) { newValue in
                    pinText = String(newValue.filter(\.isNumber).prefix(6))
                }
            bigRedButton(t("CONECTAR", "CONNECT"), systemImage: "checkmark") {
                bluetooth.submitPIN(pinText)
                pinText = ""
            }
            .disabled(pinText.count != 6)
            .opacity(pinText.count == 6 ? 1 : 0.4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(bgColor)
        .presentationDetents([.medium])
    }

    // MARK: - Ações de rota

    private func searchDestination(_ query: String) {
        searchText = query
        selectedTab = 1
        route.search(query: query, near: location.location)
    }

    private func startRoute(to item: MKMapItem) {
        voiceGuide.reset()
        arrivalAnnounced = false
        overSpeedSince = nil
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

    private var isOverSpeedLimit: Bool {
        speedAlertEnabled && location.speedKmh > speedAlertLimitKmh
    }

    private func tick() {
        // GPS/bússola podem chamar várias vezes por segundo; limitar
        // o trabalho a ~1 vez por segundo.
        let now = Date()
        if now.timeIntervalSince(lastTickAt) < 0.9 { return }
        lastTickAt = now
        let hour = Calendar.current.component(.hour, from: Date())
        if hour != currentHour { currentHour = hour }
        tickCount += 1
        route.update(with: location.location)
        accumulateKm()
        // Reconexão automática periódica (a cada ~30 s): cobre ligar
        // a ignição com o aplicativo já aberto.
        if tickCount % 30 == 0 { bluetooth.attemptAutoReconnect() }
        announceVoiceGuidance()
        checkSpeedAlert()
        guard bluetooth.state == .connected else { return }

        if route.arrived {
            if !arrivalShownOnPod {
                arrivalShownOnPod = true
                routeStartedShownFor = nil
                showingRouteLine = false
                bluetooth.showScreen(TripperProtocol.navigationPacket(
                    icon: TripperIcon.destination,
                    distanceMeters: 0,
                    nextIcon: nil,
                    bottomLine: .none,
                    night: night
                ))
            }
            return
        }
        arrivalShownOnPod = false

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
                bottom = .arrivalTime(Date().addingTimeInterval(route.remainingTravelTime))
            case .remaining:
                bottom = .timeRemaining(seconds: route.remainingTravelTime)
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

    /// Voz nas manobras (500 m / 200 m / na hora) e chegada falada,
    /// no idioma dos Ajustes. Funciona mesmo sem o Pod conectado.
    private func announceVoiceGuidance() {
        guard voiceEnabled else { return }
        if route.arrived {
            if !arrivalAnnounced {
                arrivalAnnounced = true
                voiceGuide.announceArrival(
                    destinationName: route.arrivedDestinationName,
                    language: appLanguage)
            }
            return
        }
        guard route.isNavigating, route.currentStep != nil else { return }
        // A distância é até o fim do passo atual, ou seja, até o
        // começo da próxima manobra: é ela que a voz anuncia (no
        // último passo, anuncia a chegada).
        let instructions = route.nextStep?.instructions
            ?? t("você chegará ao destino", "you will arrive at your destination")
        voiceGuide.announceManeuver(
            instructions: instructions,
            distanceMeters: route.distanceToManeuver,
            stepKey: "\(route.routeVersion)|\(route.currentStepIndex)",
            language: appLanguage)
    }

    /// Aviso de velocidade: acima do limite definido pelo Pedro por
    /// mais de 5 s → bipe + voz curta, no máximo 1×/min enquanto
    /// continuar acima. O destaque visual é `isOverSpeedLimit`.
    private func checkSpeedAlert() {
        guard speedAlertEnabled, route.isNavigating else {
            overSpeedSince = nil
            return
        }
        let now = Date()
        if location.speedKmh > speedAlertLimitKmh {
            if overSpeedSince == nil { overSpeedSince = now }
            let sustained = now.timeIntervalSince(overSpeedSince ?? now) > 5
            if sustained, now.timeIntervalSince(lastSpeedAlertAt) >= 60 {
                lastSpeedAlertAt = now
                if voiceEnabled {
                    voiceGuide.announceSpeed(
                        limitKmh: Int(speedAlertLimitKmh),
                        language: appLanguage)
                }
            }
        } else if location.speedKmh < speedAlertLimitKmh - 3 {
            overSpeedSince = nil
        }
    }

    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: appLanguage == "en" ? "en_US" : "pt_BR")
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60)h\(String(format: "%02d", minutes % 60))"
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
        let text = String(format: "%.1f km", meters / 1000)
        return appLanguage == "en" ? text : text.replacingOccurrences(of: ".", with: ",")
    }
}
