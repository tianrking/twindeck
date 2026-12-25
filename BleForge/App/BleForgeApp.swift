import SwiftUI

@main
struct BleForgeApp: App {
    @StateObject private var coordinator = AppCoordinator()
    @State private var showSplash: Bool = !ProcessInfo.processInfo.arguments.contains("-screenshot-scene")

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootTabView(coordinator: coordinator)
                    .onOpenURL { url in
                        do {
                            try coordinator.importPackageFile(url: url)
                        } catch {
                            coordinator.appendLog(.error, "IMPORT", "打开配置包失败: \(error.localizedDescription)")
                        }
                    }

                if showSplash {
                    LaunchSplashOverlay {
                        showSplash = false
                    }
                    .zIndex(10)
                }
            }
        }
    }
}
