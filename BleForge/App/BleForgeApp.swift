import SwiftUI

@main
struct BleForgeApp: App {
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        WindowGroup {
            RootTabView(coordinator: coordinator)
        }
    }
}
