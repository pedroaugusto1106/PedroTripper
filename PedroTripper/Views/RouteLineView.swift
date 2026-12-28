import SwiftUI
import MapKit
import CoreLocation

/// Tela minimalista pedida pelo Pedro: nada de mapa inteiro, só a linha
/// da rota a seguir sobre fundo escuro, com a posição dele e a próxima
/// manobra. O Tripper Pod original não desenha linhas livres (só ícones
/// pré-definidos), então esta linha vive na tela do celular — e é a mesma
/// ideia que um visor próprio futuro receberia.

/// Tela de rota em tela cheia: fundo de mapa (ruas/rodovias) ou linha
/// limpa, conforme os Ajustes, com os mesmos avisos por cima.
struct RouteNavigationView: View {
    @EnvironmentObject var location: LocationManager
    @EnvironmentObject var route: RouteManager
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "pt"
    @AppStorage("mapBackground") private var mapBackground = "map"  // "map" ou "clean"
    @AppStorage("speedAlertEnabled") private var speedAlertEnabled = false
    @AppStorage("speedAlertLimitKmh") private var speedAlertLimitKmh = 80.0
    var isDayTheme: Bool

    private func t(_ pt: String, _ en: String) -> String {
        appLanguage == "en" ? en : pt
    }

    /// Acima do limite definido pelo Pedro nos Ajustes (não é o
    /// limite da via): velocidade em vermelho + aviso na tela.
    private var isOverSpeedLimit: Bool {
        speedAlertEnabled && location.speedKmh > speedAlertLimitKmh
    }

    var body: some View {
        ZStack {
            if mapBackground == "clean" {
                RouteLineView()
            } else {
                RouteMapView(isDayTheme: isDayTheme)
                    .ignoresSafeArea()
            }

            VStack {
                if let step = route.currentStep {
                    VStack(spacing: 4) {
                        Text(step.instructions)
                            .font(.title3.bold())
                            .multilineTextAlignment(.center)
                        Text(t("em \(formatDistance(route.distanceToManeuver))",
                               "in \(formatDistance(route.distanceToManeuver))"))
                            .font(.headline)
                            .foregroundStyle(.cyan)
                    }
                    .foregroundStyle(.white)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(.black.opacity(0.55))
                }
                if route.isRerouting {
                    HStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text(t("Recalculando rota…", "Rerouting…"))
                            .font(.subheadline.bold())
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.black.opacity(0.65))
                    .cornerRadius(20)
                    .padding(.top, 10)
                }
                Spacer()
                if isOverSpeedLimit {
                    Label(t("Acima do seu limite de \(Int(speedAlertLimitKmh)) km/h",
                            "Above your \(Int(speedAlertLimitKmh)) km/h limit"),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.headline.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.red)
                        .cornerRadius(20)
                        .padding(.bottom, 10)
                }
                HStack {
                    VStack(alignment: .leading) {
                        Text("\(Int(location.speedKmh.rounded()))")
                            .font(.largeTitle.bold().monospacedDigit())
                            .foregroundStyle(isOverSpeedLimit ? .red : .white)
                        Text("km/h").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text(formatDistance(route.remainingDistance))
                            .font(.title2.bold().monospacedDigit())
                        Text(t("restante • chegada \(formatTime(route.arrivalDate))",
                               "remaining • arrives \(formatTime(route.arrivalDate))"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.white)
                .padding()
                .background(.black.opacity(0.55))
            }
        }
        .overlay(alignment: .topTrailing) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .foregroundStyle(.white.opacity(0.8))
                    .shadow(radius: 3)
            }
            .padding(.top, 56)
            .padding(.trailing, 16)
        }
        .statusBarHidden()
    }

    private func formatDistance(_ meters: Double) -> String {
        if meters < 1000 { return "\(Int(meters.rounded())) m" }
        let text = String(format: "%.1f km", meters / 1000)
        return appLanguage == "en" ? text : text.replacingOccurrences(of: ".", with: ",")
    }

    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: appLanguage == "en" ? "en_US" : "pt_BR")
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }
}

struct RouteLineView: View {
    @EnvironmentObject var location: LocationManager
    @EnvironmentObject var route: RouteManager

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Canvas { context, size in
                drawRoute(context: context, size: size)
            }
            .ignoresSafeArea()
        }
    }

    // MARK: - Desenho da linha

    private func drawRoute(context: GraphicsContext, size: CGSize) {
        let coordinates = route.routeCoordinates
        guard coordinates.count > 1 else { return }

        // Origem: posição colada na linha quando sobre a rota
        // (snap), senão a posição real (ou o início, sem GPS).
        let origin = route.snappedCoordinate
            ?? location.location?.coordinate ?? coordinates[0]
        let heading = location.courseDegrees ?? bearing(from: coordinates[0],
                                                        to: coordinates[1])

        // Raio visível em metros: abre com a velocidade, fecha perto da curva.
        let speedRadius = 250 + location.speedKmh * 12
        let maneuverRadius = max(180, min(900, route.distanceToManeuver * 1.6))
        let viewRadius = min(speedRadius, maneuverRadius)

        // Posição do Pedro: centro horizontal, terço inferior da tela,
        // para enxergar mais caminho à frente (rumo sempre para cima).
        let anchor = CGPoint(x: size.width / 2, y: size.height * 0.68)
        let scale = (size.height * 0.62) / viewRadius

        func project(_ coordinate: CLLocationCoordinate2D) -> CGPoint {
            // Metros locais a partir da origem.
            let metersPerDegreeLat = 111_320.0
            let metersPerDegreeLon = 111_320.0 * cos(origin.latitude * .pi / 180)
            let east = (coordinate.longitude - origin.longitude) * metersPerDegreeLon
            let north = (coordinate.latitude - origin.latitude) * metersPerDegreeLat
            // Gira para o rumo ficar para cima.
            let radians = heading * .pi / 180
            let forward = east * sin(radians) + north * cos(radians)
            let right = east * cos(radians) - north * sin(radians)
            return CGPoint(x: anchor.x + right * scale,
                           y: anchor.y - forward * scale)
        }

        var path = Path()
        path.move(to: project(coordinates[0]))
        for coordinate in coordinates.dropFirst() {
            path.addLine(to: project(coordinate))
        }

        // Brilho externo + linha principal.
        context.stroke(path, with: .color(.cyan.opacity(0.25)),
                       style: StrokeStyle(lineWidth: 16, lineCap: .round, lineJoin: .round))
        context.stroke(path, with: .color(.cyan),
                       style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))

        // Destino.
        if let last = coordinates.last {
            let point = project(last)
            let rect = CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18)
            context.fill(Path(ellipseIn: rect), with: .color(.white))
            context.stroke(Path(ellipseIn: rect), with: .color(.cyan), lineWidth: 4)
        }

        // Marcador do Pedro: seta apontando para cima (o rumo).
        var arrow = Path()
        arrow.move(to: CGPoint(x: anchor.x, y: anchor.y - 20))
        arrow.addLine(to: CGPoint(x: anchor.x - 13, y: anchor.y + 14))
        arrow.addLine(to: CGPoint(x: anchor.x, y: anchor.y + 6))
        arrow.addLine(to: CGPoint(x: anchor.x + 13, y: anchor.y + 14))
        arrow.closeSubpath()
        context.fill(arrow, with: .color(.white))
        context.stroke(arrow, with: .color(.black.opacity(0.6)), lineWidth: 2)
    }

    private func bearing(from start: CLLocationCoordinate2D,
                         to end: CLLocationCoordinate2D) -> Double {
        let lat1 = start.latitude * .pi / 180
        let lat2 = end.latitude * .pi / 180
        let deltaLon = (end.longitude - start.longitude) * .pi / 180
        let y = sin(deltaLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(deltaLon)
        let degrees = atan2(y, x) * 180 / .pi
        return degrees < 0 ? degrees + 360 : degrees
    }

}
