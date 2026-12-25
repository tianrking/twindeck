import SwiftUI

@main
struct BleForgeApp: App {
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        WindowGroup {
            RootTabView(coordinator: coordinator)
                .onOpenURL { url in
                    do {
                        try coordinator.importPackageFile(url: url)
                    } catch {
                        coordinator.appendLog(.error, "IMPORT", "打开 .blepkg 失败: \(error.localizedDescription)")
                    }
                }
        }
    }
}
