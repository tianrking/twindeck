import SwiftUI

public struct RootTabView: View {
    @ObservedObject var coordinator: AppCoordinator

    public var body: some View {
        TabView {
            DashboardView(coordinator: coordinator)
                .tabItem {
                    Label("工作台", systemImage: "gauge.with.dots.needle.67percent")
                }

            DataMonitorView(coordinator: coordinator)
                .tabItem {
                    Label("透传抓包", systemImage: "waveform.and.magnifyingglass")
                }

            DevicesAndChannelsView(coordinator: coordinator)
                .tabItem {
                    Label("设备与通道", systemImage: "dot.radiowaves.left.and.right")
                }

            ProfileLibraryView(coordinator: coordinator)
                .tabItem {
                    Label("配置库", systemImage: "shippingbox.fill")
                }
        }
        .tint(ForgeTheme.accent)
    }
}
