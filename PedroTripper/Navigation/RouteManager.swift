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
    @Published var errorMessage: String?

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

    /// Coordenadas da linha da rota, para a tela minimalista que mostra
    /// só o caminho a seguir (sem o mapa inteiro).
    var routeCoordinates: [CLLocationCoordinate2D] {
        guard let polyline = route?.polyline, polyline.pointCount > 0 else { return [] }
        let buffer = UnsafeBufferPointer(start: polyline.points(), count: polyline.pointCount)
        return buffer.map(\.coordinate)
    }

    // MARK: - Busca

    func search(query: String, near location: CLLocation?) {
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
                if let error {
                    self?.errorMessage = "Busca falhou: \(error.localizedDescription)"
                    return
                }
                self?.searchResults = response?.mapItems ?? []
            }
        }
    }

    // MARK: - Rota

    func startRoute(to item: MKMapItem, from location: CLLocation?) {
        isCalculating = true
        errorMessage = nil
        destinationName = item.name ?? "Destino"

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
                self.remainingDistance = self.route?.distance ?? 0
                if let first = self.steps.first {
                    self.distanceToManeuver = first.distance
                }
            }
        }
    }

    func stopRoute() {
        route = nil
        destinationName = ""
        currentStepIndex = 0
        distanceToManeuver = 0
        remainingDistance = 0
    }

    // MARK: - Acompanhamento

    /// Chamado ~1×/s com a posição atual: avança de passo quando chega
    /// perto do fim do passo atual e atualiza as distâncias.
    func update(with location: CLLocation?) {
        guard let location, isNavigating, !steps.isEmpty else { return }

        // Avança enquanto estiver perto do fim do passo atual.
        while let step = currentStep,
              let end = endCoordinate(of: step),
              location.distance(from: CLLocation(latitude: end.latitude,
                                                 longitude: end.longitude)) < 30,
              currentStepIndex < steps.count - 1 {
            currentStepIndex += 1
        }

        if let step = currentStep, let end = endCoordinate(of: step) {
            distanceToManeuver = location.distance(
                from: CLLocation(latitude: end.latitude, longitude: end.longitude))
        }

        var remaining = distanceToManeuver
        for index in (currentStepIndex + 1)..<steps.count {
            remaining += steps[index].distance
        }
        remainingDistance = remaining
    }

    private func endCoordinate(of step: MKRoute.Step) -> CLLocationCoordinate2D? {
        let polyline = step.polyline
        guard polyline.pointCount > 0 else { return nil }
        return polyline.points()[polyline.pointCount - 1].coordinate
    }
}
