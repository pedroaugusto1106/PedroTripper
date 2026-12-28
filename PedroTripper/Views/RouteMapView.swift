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
        // A posição é desenhada por nós (snap na linha); o ponto
        // azul do sistema só aparece fora da rota.
        mapView.showsUserLocation = false
        mapView.showsCompass = false
        mapView.showsScale = false
        mapView.isRotateEnabled = true
        mapView.isPitchEnabled = false
        mapView.pointOfInterestFilter = .excludingAll
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        mapView.overrideUserInterfaceStyle = isDayTheme ? .light : .dark

        // Linha da rota (recria quando a rota muda ou recalcula —
        // routeVersion cobre recálculo com mesmo nº de pontos).
        let coordinates = route.routeCoordinates
        if context.coordinator.routeVersion != route.routeVersion {
            context.coordinator.routeVersion = route.routeVersion
            mapView.removeOverlays(mapView.overlays)
            mapView.removeAnnotations(mapView.annotations.filter {
                !($0 is MKUserLocation) && !($0 is SnapAnnotation)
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

        // Snap visual: sobre a rota (< 40 m) a seta cola na linha;
        // fora dela, volta o ponto azul na posição real.
        let snapped = route.snappedCoordinate
        mapView.showsUserLocation = snapped == nil
        if let snapped {
            if let existing = mapView.annotations
                .first(where: { $0 is SnapAnnotation }) as? SnapAnnotation {
                existing.coordinate = snapped
            } else {
                let annotation = SnapAnnotation()
                annotation.coordinate = snapped
                mapView.addAnnotation(annotation)
            }
        } else {
            mapView.removeAnnotations(mapView.annotations.filter {
                $0 is SnapAnnotation
            })
        }

        // Câmera: segue a posição (colada na linha, se houver),
        // rumo para cima, zoom conforme a velocidade e a
        // proximidade da próxima manobra.
        guard let current = location.location else { return }
        let center = snapped ?? current.coordinate
        let heading = location.courseDegrees
            ?? context.coordinator.lastHeading
        context.coordinator.lastHeading = heading
        let speedAltitude = 500 + location.speedKmh * 35
        let maneuverAltitude = max(450, min(3200, route.distanceToManeuver * 4))
        let altitude = min(speedAltitude, maneuverAltitude)
        let camera = MKMapCamera(lookingAtCenter: center,
                                 fromDistance: altitude,
                                 pitch: 0,
                                 heading: heading)
        mapView.setCamera(camera, animated: true)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var routeVersion: Int = -1
        var lastHeading: Double = 0

        func mapView(_ mapView: MKMapView,
                     viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is SnapAnnotation else { return nil }
            let identifier = "snapArrow"
            let view = mapView.dequeueReusableAnnotationView(
                withIdentifier: identifier)
                ?? MKAnnotationView(annotation: annotation,
                                    reuseIdentifier: identifier)
            view.annotation = annotation
            view.image = Coordinator.arrowImage
            view.canShowCallout = false
            return view
        }

        /// Seta branca com contorno, apontando para cima (o mapa já
        /// gira com o rumo para cima).
        static let arrowImage: UIImage = {
            let size = CGSize(width: 36, height: 36)
            return UIGraphicsImageRenderer(size: size).image { _ in
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 18, y: 2))
                path.addLine(to: CGPoint(x: 32, y: 32))
                path.addLine(to: CGPoint(x: 18, y: 24))
                path.addLine(to: CGPoint(x: 4, y: 32))
                path.close()
                UIColor.white.setFill()
                path.fill()
                UIColor.black.withAlphaComponent(0.6).setStroke()
                path.lineWidth = 2
                path.stroke()
            }
        }()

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

/// Marcador da posição colada na linha da rota (snap).
final class SnapAnnotation: MKPointAnnotation {}
