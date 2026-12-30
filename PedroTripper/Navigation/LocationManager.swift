import Foundation
import CoreLocation

/// Localização e rumo (course do GPS, mais estável que a bússola
/// magnética numa moto em movimento).
final class LocationManager: NSObject, ObservableObject {
    @Published var location: CLLocation?
    @Published var authorization: CLAuthorizationStatus = .notDetermined

    private let manager = CLLocationManager()

    /// Chamado a cada atualização de GPS/bússola. É o que mantém a tela
    /// do Pod atualizando com o aplicativo em segundo plano (tela
    /// bloqueada ou filmando): timers da interface param em background,
    /// mas as atualizações de localização continuam chegando.
    var onUpdate: (() -> Void)?

    /// Rumo em graus (0 = norte), ou nil se parado/sem GPS.
    var courseDegrees: Double? {
        guard let course = location?.course, course >= 0 else { return nil }
        return course
    }

    var speedKmh: Double {
        max(0, (location?.speed ?? 0) * 3.6)
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    func requestPermissionAndStart() {
        manager.requestAlwaysAuthorization()
        manager.startUpdatingLocation()
        manager.startUpdatingHeading()
    }
}

extension LocationManager: CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if authorization == .authorizedAlways || authorization == .authorizedWhenInUse {
            manager.allowsBackgroundLocationUpdates = true
            manager.startUpdatingLocation()
            manager.startUpdatingHeading()
        }
    }

    func locationManager(_ manager: CLLocationManager,
                         didUpdateLocations locations: [CLLocation]) {
        location = locations.last
        onUpdate?()
    }

    func locationManager(_ manager: CLLocationManager,
                         didUpdateHeading newHeading: CLHeading) {
        // Mesmo parado no semáforo, a bússola gera atualizações e
        // mantém o reenvio da tela do Pod vivo.
        onUpdate?()
    }

    func locationManager(_ manager: CLLocationManager,
                         didFailWithError error: Error) {
        // Sem GPS por um instante é normal; a última posição é mantida.
    }
}
