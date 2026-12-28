import Foundation
import MapKit
import CoreLocation

/// Busca de destino (MKLocalSearch), cálculo de rota (MKDirections) e
/// acompanhamento dos passos conforme o Pedro anda.
final class RouteManager: ObservableObject {
    @Published var searchResults: [MKMapItem] = []
    @Published var route: MKRoute?
    @Published var destinationName: String = ""
    @Published var currentStepIndex: Int = 0
    @Published var distanceToManeuver: Double = 0   // metros
    @Published var remainingDistance: Double = 0     // metros
    @Published var isCalculating = false
    @Published var isSearching = false
    /// Busca falhou mesmo após as novas tentativas (a tela mostra a
    /// mensagem no idioma escolhido).
    @Published var searchFailed = false
    /// Chegou ao destino: a navegação foi encerrada e a tela avisa.
    @Published var arrived = false
    @Published var arrivedDestinationName: String = ""
    @Published var errorMessage: String?
    /// Recalculando a rota porque o Pedro saiu da linha (marginal,
    /// desvio etc.): a tela mostra o aviso discreto bilíngue.
    @Published var isRerouting = false
    /// Distância do GPS até a linha da rota (metros), nil sem rota.
    @Published var distanceFromRouteMeters: Double?
    /// Posição colada na linha quando está sobre a rota (< 40 m):
    /// a seta das telas de rota usa esta em vez da posição crua.
    @Published var snappedCoordinate: CLLocationCoordinate2D?
    /// Sobe a cada rota nova/recálculo, para o mapa redesenhar a
    /// linha mesmo se o número de pontos for igual ao da anterior.
    @Published var routeVersion: Int = 0

    // Progresso ao longo da polilinha da rota (metros desde a origem).
    private var progressMeters: Double = 0
    private var totalMeters: Double = 0
    private var cumulativeMeters: [Double] = []   // por ponto da polilinha
    private var stepEndMeters: [Double] = []      // progresso no fim de cada passo
    private var lastSegmentIndex: Int = 0
    private var searchToken: Int = 0
    // Recálculo automático ao sair da linha.
    private var destinationItem: MKMapItem?
    private var lastLocation: CLLocation?
    private var offRouteSince: Date?
    private var lastRerouteAttemptAt: Date?
    private var rerouteToken: Int = 0

    var isNavigating: Bool { route != nil }

    var steps: [MKRoute.Step] { route?.steps ?? [] }

    var currentStep: MKRoute.Step? {
        guard steps.indices.contains(currentStepIndex) else { return nil }
        return steps[currentStepIndex]
    }

    var nextStep: MKRoute.Step? {
        let next = currentStepIndex + 1
        guard steps.indices.contains(next) else { return nil }
        return steps[next]
    }

    var currentIcon: UInt8 {
        guard let step = currentStep else { return TripperIcon.straight }
        return ManeuverMapper.icon(forInstruction: step.instructions)
    }

    var nextIcon: UInt8? {
        guard let step = nextStep else { return nil }
        return ManeuverMapper.icon(forInstruction: step.instructions)
    }

    var expectedTravelTime: TimeInterval { route?.expectedTravelTime ?? 0 }

    /// Tempo restante estimado, proporcional ao que falta da rota.
    var remainingTravelTime: TimeInterval {
        guard totalMeters > 0 else { return expectedTravelTime }
        return expectedTravelTime * min(1, max(0, remainingDistance / totalMeters))
    }

    /// Horário estimado de chegada (ETA), para a tela de rota e o
    /// cartão de navegação.
    var arrivalDate: Date {
        Date().addingTimeInterval(remainingTravelTime)
    }

    /// Coordenadas da linha da rota, para a tela minimalista que mostra
    /// só o caminho a seguir (sem o mapa inteiro).
    var routeCoordinates: [CLLocationCoordinate2D] {
        guard let polyline = route?.polyline, polyline.pointCount > 0 else { return [] }
        let buffer = UnsafeBufferPointer(start: polyline.points(), count: polyline.pointCount)
        return buffer.map(\.coordinate)
    }

    // MARK: - Busca

    func search(query: String, near location: CLLocation?) {
        searchToken += 1
        let token = searchToken
        isSearching = true
        searchFailed = false
        errorMessage = nil
        attemptSearch(query: query, near: location, attempt: 1, token: token)
    }

    /// MKLocalSearch às vezes falha com erro de TLS/rede passageiro
    /// (visto no teste real de 28/12/2026): tenta até 3 vezes com
    /// pequeno atraso antes de desistir.
    private func attemptSearch(query: String, near location: CLLocation?,
                               attempt: Int, token: Int) {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        if let location {
            request.region = MKCoordinateRegion(
                center: location.coordinate,
                latitudinalMeters: 50_000,
                longitudinalMeters: 50_000
            )
        }
        MKLocalSearch(request: request).start { [weak self] response, error in
            DispatchQueue.main.async {
                guard let self, token == self.searchToken else { return }
                if error != nil {
                    if attempt < 3 {
                        DispatchQueue.main.asyncAfter(
                            deadline: .now() + Double(attempt) * 0.8) { [weak self] in
                            guard let self, token == self.searchToken else { return }
                            self.attemptSearch(query: query, near: location,
                                               attempt: attempt + 1, token: token)
                        }
                    } else {
                        self.isSearching = false
                        self.searchFailed = true
                    }
                    return
                }
                self.isSearching = false
                self.searchResults = response?.mapItems ?? []
            }
        }
    }

    // MARK: - Rota

    func startRoute(to item: MKMapItem, from location: CLLocation?) {
        isCalculating = true
        errorMessage = nil
        destinationName = item.name ?? "Destino"
        destinationItem = item
        offRouteSince = nil
        lastRerouteAttemptAt = nil
        isRerouting = false
        rerouteToken += 1

        let request = MKDirections.Request()
        if let location {
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: location.coordinate))
        } else {
            request.source = MKMapItem.forCurrentLocation()
        }
        request.destination = item
        request.transportType = .automobile
        request.requestsAlternateRoutes = false

        MKDirections(request: request).calculate { [weak self] response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isCalculating = false
                if let error {
                    self.errorMessage = "Rota falhou: \(error.localizedDescription)"
                    return
                }
                self.route = response?.routes.first
                self.currentStepIndex = 0
                self.arrived = false
                self.routeVersion += 1
                self.prepareProgress()
                self.remainingDistance = self.totalMeters
                self.distanceToManeuver = self.stepEndMeters.first ?? self.totalMeters
                if let location { self.update(with: location) }
            }
        }
    }

    func stopRoute() {
        route = nil
        destinationItem = nil
        destinationName = ""
        isRerouting = false
        distanceFromRouteMeters = nil
        snappedCoordinate = nil
        offRouteSince = nil
        lastRerouteAttemptAt = nil
        rerouteToken += 1
        currentStepIndex = 0
        distanceToManeuver = 0
        remainingDistance = 0
        progressMeters = 0
        totalMeters = 0
        cumulativeMeters = []
        stepEndMeters = []
        lastSegmentIndex = 0
    }

    func clearArrival() {
        arrived = false
        arrivedDestinationName = ""
    }

    /// Pré-calcula o comprimento acumulado da polilinha e o progresso
    /// (em metros desde a origem) do fim de cada passo.
    private func prepareProgress() {
        progressMeters = 0
        lastSegmentIndex = 0
        let coordinates = routeCoordinates
        cumulativeMeters = [0]
        if coordinates.count > 1 {
            for index in 1..<coordinates.count {
                let a = CLLocation(latitude: coordinates[index - 1].latitude,
                                   longitude: coordinates[index - 1].longitude)
                let b = CLLocation(latitude: coordinates[index].latitude,
                                   longitude: coordinates[index].longitude)
                cumulativeMeters.append(cumulativeMeters[index - 1] + a.distance(from: b))
            }
        }
        totalMeters = cumulativeMeters.last ?? route?.distance ?? 0
        // Fim de cada passo proporcional ao comprimento da polilinha
        // (a soma dos passos pode diferir um pouco dela).
        let stepsTotal = steps.reduce(0) { $0 + $1.distance }
        let scale = stepsTotal > 0 ? totalMeters / stepsTotal : 1
        var accumulated = 0.0
        stepEndMeters = steps.map { step in
            accumulated += step.distance * scale
            return min(accumulated, totalMeters)
        }
        if let last = stepEndMeters.indices.last {
            stepEndMeters[last] = totalMeters
        }
    }

    // MARK: - Acompanhamento

    /// Chamado ~1×/s com a posição atual. Projeta o GPS no ponto mais
    /// próximo da polilinha da rota: o progresso só anda para a frente
    /// (monotônico), e restante/manobra saem dele — antes, a distância
    /// em linha reta até o fim do passo travava os números no celular
    /// e no Pod durante o trajeto inteiro.
    func update(with location: CLLocation?) {
        guard let location, isNavigating, !steps.isEmpty,
              totalMeters > 0 else { return }
        lastLocation = location

        var offRouteDistance: Double?
        if let projected = projectedProgress(for: location.coordinate) {
            offRouteDistance = projected.distance
            distanceFromRouteMeters = projected.distance
            // Snap visual: sobre a rota, a seta cola na linha; fora
            // dela (marginal/desvio), mostra a posição real.
            snappedCoordinate = projected.distance < 40
                ? projected.coordinate : nil
            // Longe da linha, a projeção numa via paralela não deve
            // fazer o progresso andar como se estivesse na rota.
            if projected.distance <= 60 {
                progressMeters = max(progressMeters,
                                     min(projected.progress, totalMeters))
            }
        }

        // Avança de passo ao passar do ponto da manobra.
        while currentStepIndex < steps.count - 1,
              currentStepIndex < stepEndMeters.count,
              progressMeters >= stepEndMeters[currentStepIndex] - 15 {
            currentStepIndex += 1
        }

        remainingDistance = max(0, totalMeters - progressMeters)
        if currentStepIndex < stepEndMeters.count {
            distanceToManeuver = max(0, stepEndMeters[currentStepIndex] - progressMeters)
        } else {
            distanceToManeuver = remainingDistance
        }

        // Chegada: quase no fim da linha ou perto do destino.
        let destinationDistance: Double
        if let last = routeCoordinates.last {
            destinationDistance = location.distance(
                from: CLLocation(latitude: last.latitude, longitude: last.longitude))
        } else {
            destinationDistance = .infinity
        }
        if (remainingDistance < 50 && (offRouteDistance ?? 0) <= 60)
            || (destinationDistance < 75 && progressMeters > totalMeters * 0.5) {
            arrivedDestinationName = destinationName
            stopRoute()
            arrived = true
            return
        }

        checkOffRoute(distance: offRouteDistance, location: location)
    }

    /// Saiu da linha (ex.: pegou a marginal): > 120 m recalcula na
    /// hora; > 60 m por mais de 5 s também. GPS impreciso (> 50 m)
    /// não dispara, e há no mínimo 15 s entre tentativas.
    private func checkOffRoute(distance: Double?, location: CLLocation) {
        guard let distance, !isRerouting, !isCalculating,
              destinationItem != nil else { return }
        let accuracy = location.horizontalAccuracy
        guard accuracy >= 0, accuracy <= 50 else {
            offRouteSince = nil
            return
        }
        let now = Date()
        if distance <= 60 {
            offRouteSince = nil
            return
        }
        if offRouteSince == nil { offRouteSince = now }
        let sustained = now.timeIntervalSince(offRouteSince ?? now) >= 5
        guard distance > 120 || sustained else { return }
        if let last = lastRerouteAttemptAt,
           now.timeIntervalSince(last) < 15 { return }
        reroute(from: location)
    }

    /// Recalcula da posição atual até o mesmo destino e troca
    /// passos/polilinha/progresso; distâncias, manobra e o pacote
    /// do Pod (tick de 1 s) passam a usar a rota nova de imediato.
    /// Se falhar, mantém a rota antiga e tenta de novo após o
    /// intervalo mínimo, enquanto continuar fora da linha.
    private func reroute(from location: CLLocation) {
        guard let destinationItem, !isRerouting else { return }
        isRerouting = true
        lastRerouteAttemptAt = Date()
        rerouteToken += 1
        let token = rerouteToken

        let request = MKDirections.Request()
        request.source = MKMapItem(
            placemark: MKPlacemark(coordinate: location.coordinate))
        request.destination = destinationItem
        request.transportType = .automobile
        request.requestsAlternateRoutes = false

        MKDirections(request: request).calculate { [weak self] response, error in
            DispatchQueue.main.async {
                guard let self, token == self.rerouteToken else { return }
                self.isRerouting = false
                guard error == nil, let newRoute = response?.routes.first,
                      self.isNavigating else { return }
                self.route = newRoute
                self.currentStepIndex = 0
                self.offRouteSince = nil
                self.routeVersion += 1
                self.prepareProgress()
                self.remainingDistance = self.totalMeters
                self.distanceToManeuver = self.stepEndMeters.first
                    ?? self.totalMeters
                // Reprojeta com a posição mais recente para os números
                // (e o próximo pacote do Pod) já nascerem certos.
                if let latest = self.lastLocation {
                    self.update(with: latest)
                }
            }
        }
    }

    /// Progresso (metros desde a origem) do ponto da polilinha mais
    /// próximo da posição. Procura primeiro numa janela ao redor do
    /// último trecho; se estiver longe da linha, procura na rota toda.
    private func projectedProgress(for coordinate: CLLocationCoordinate2D)
        -> (progress: Double, distance: Double,
            coordinate: CLLocationCoordinate2D)? {
        let coordinates = routeCoordinates
        guard coordinates.count > 1, cumulativeMeters.count == coordinates.count
        else { return nil }

        func best(in range: ClosedRange<Int>)
            -> (progress: Double, distance: Double, segment: Int,
                coordinate: CLLocationCoordinate2D)? {
            var winner: (progress: Double, distance: Double, segment: Int,
                         coordinate: CLLocationCoordinate2D)?
            for index in range {
                let candidate = project(coordinate,
                                        ontoSegmentFrom: coordinates[index],
                                        to: coordinates[index + 1])
                let segmentLength = cumulativeMeters[index + 1] - cumulativeMeters[index]
                let progress = cumulativeMeters[index] + candidate.fraction * segmentLength
                if winner == nil || candidate.distance < winner!.distance {
                    let a = coordinates[index]
                    let b = coordinates[index + 1]
                    let snapped = CLLocationCoordinate2D(
                        latitude: a.latitude
                            + (b.latitude - a.latitude) * candidate.fraction,
                        longitude: a.longitude
                            + (b.longitude - a.longitude) * candidate.fraction)
                    winner = (progress, candidate.distance, index, snapped)
                }
            }
            return winner
        }

        let lastSegment = coordinates.count - 2
        let windowStart = max(0, lastSegmentIndex - 5)
        let windowEnd = min(lastSegment, lastSegmentIndex + 300)
        var result = best(in: windowStart...windowEnd)
        if result == nil || result!.distance > 150 {
            result = best(in: 0...lastSegment)
        }
        if let result {
            lastSegmentIndex = result.segment
            return (result.progress, result.distance, result.coordinate)
        }
        return nil
    }

    /// Projeção em metros locais: fração ao longo do trecho (0–1) e
    /// distância perpendicular até ele.
    private func project(_ point: CLLocationCoordinate2D,
                         ontoSegmentFrom start: CLLocationCoordinate2D,
                         to end: CLLocationCoordinate2D)
        -> (fraction: Double, distance: Double) {
        let metersPerDegreeLat = 111_320.0
        let metersPerDegreeLon = 111_320.0 * cos(start.latitude * .pi / 180)
        func local(_ c: CLLocationCoordinate2D) -> (x: Double, y: Double) {
            ((c.longitude - start.longitude) * metersPerDegreeLon,
             (c.latitude - start.latitude) * metersPerDegreeLat)
        }
        let p = local(point)
        let b = local(end)
        let lengthSquared = b.x * b.x + b.y * b.y
        let fraction = lengthSquared > 0
            ? min(1, max(0, (p.x * b.x + p.y * b.y) / lengthSquared))
            : 0
        let dx = p.x - fraction * b.x
        let dy = p.y - fraction * b.y
        return (fraction, (dx * dx + dy * dy).squareRoot())
    }

}
