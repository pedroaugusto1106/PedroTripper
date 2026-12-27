import SwiftUI

@main
struct PedroTripperApp: App {
    @StateObject private var bluetooth = TripperBluetoothManager()
    @StateObject private var location = LocationManager()
    @StateObject private var route = RouteManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(bluetooth)
                .environmentObject(location)
                .environmentObject(route)
        }
    }
}
