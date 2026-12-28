import SwiftUI
import MapKit
import CoreLocation

/// Mapa de fundo da tela de rota (pedido do Pedro após o teste real):
/// ruas, rodovias e entradas aparecendo atrás da linha, como no
/// Google Maps, com a rota destacada e a câmera seguindo com o rumo
/// para cima. A alternativa "linha limpa" continua na RouteLineView.
struct RouteMapView: UIViewRepresentable {
    @EnvironmentObject var location: LocationManager
    @EnvironmentObject var route: RouteManager
    /// Tema do app: dia = mapa claro, noite = mapa escuro.
    var isDayTheme: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.delegate = context.coordinator
        mapView.mapType = .standard
        mapView.showsUserLocation = true
        mapView.showsCompass = false
        mapView.showsScale = false
        mapView.isRotateEnabled = true
        mapView.isPitchEnabled = false
        mapView.pointOfInterestFilter = .excludingAll
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        mapView.overrideUserInterfaceStyle = isDayTheme ? .light : .dark

        // Linha da rota (recria só quando a rota muda).
        let coordinates = route.routeCoordinates
        let routeKey = coordinates.count
        if context.coordinator.routePointCount != routeKey {
            context.coordinator.routePointCount = routeKey
            mapView.removeOverlays(mapView.overlays)
            mapView.removeAnnotations(mapView.annotations.filter {
                !($0 is MKUserLocation)
            })
            if coordinates.count > 1 {
                // Contorno escuro por baixo + linha ciano grossa por cima.
                mapView.addOverlay(RouteCasingPolyline(coordinates: coordinates,
                                                       count: coordinates.count),
                                   level: .aboveRoads)
                mapView.addOverlay(MKPolyline(coordinates: coordinates,
                                              count: coordinates.count),
                                   level: .aboveRoads)
                if let last = coordinates.last {
                    let pin = MKPointAnnotation()
                    pin.coordinate = last
                    pin.title = route.destinationName
                    mapView.addAnnotation(pin)
                }
            }
        }

        // Câmera: segue a posição, rumo para cima, zoom conforme a
        // velocidade e a proximidade da próxima manobra.
        guard let current = location.location else { return }
        let heading = location.courseDegrees
            ?? context.coordinator.lastHeading
        context.coordinator.lastHeading = heading
        let speedAltitude = 500 + location.speedKmh * 35
        let maneuverAltitude = max(450, min(3200, route.distanceToManeuver * 4))
        let altitude = min(speedAltitude, maneuverAltitude)
        let camera = MKMapCamera(lookingAtCenter: current.coordinate,
                                 fromDistance: altitude,
                                 pitch: 0,
                                 heading: heading)
        mapView.setCamera(camera, animated: true)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var routePointCount: Int = -1
        var lastHeading: Double = 0

        func mapView(_ mapView: MKMapView,
                     rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKPolylineRenderer(polyline: polyline)
            if overlay is RouteCasingPolyline {
                renderer.strokeColor = UIColor.black.withAlphaComponent(0.55)
                renderer.lineWidth = 13
            } else {
                renderer.strokeColor = UIColor.systemCyan
                renderer.lineWidth = 8
            }
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }
    }
}

/// Marca a polilinha de contorno (desenhada mais grossa e escura).
final class RouteCasingPolyline: MKPolyline {}
