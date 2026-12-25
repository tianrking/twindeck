import SwiftUI

public struct RootTabView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var l10n = LocalizationManager.shared
    @State private var selectedTab: Int = 0

    public var body: some View {
        TabView(selection: $selectedTab) {
            DashboardView(coordinator: coordinator)
                .tag(0)
                .tabItem {
                    Label(L10n.t("tab.dashboard"), systemImage: "gauge.with.dots.needle.67percent")
                }

            RobotModelHubView(coordinator: coordinator) {
                selectedTab = 0
            }
            .tag(1)
            .tabItem {
                Label(L10n.t("tab.hub"), systemImage: "globe.americas.fill")
            }

            DataMonitorView(coordinator: coordinator)
                .tag(2)
                .tabItem {
                    Label(L10n.t("tab.monitor"), systemImage: "waveform.and.magnifyingglass")
                }

            DevicesAndChannelsView(coordinator: coordinator)
                .tag(3)
                .tabItem {
                    Label(L10n.t("tab.devices"), systemImage: "dot.radiowaves.left.and.right")
                }

            ProfileLibraryView(coordinator: coordinator)
                .tag(4)
                .tabItem {
                    Label(L10n.t("tab.library"), systemImage: "shippingbox.fill")
                }
        }
        .tint(ForgeTheme.accent)
        .environment(\.locale, l10n.effectiveLocale)
    }
}
