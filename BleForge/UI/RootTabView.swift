import SwiftUI

public struct RootTabView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var l10n = LocalizationManager.shared
    @ObservedObject private var prefs = AppPreferences.shared
    @State private var selectedTab: Int = 0

    public var body: some View {
        TabView(selection: $selectedTab) {
            DashboardView(coordinator: coordinator)
                .tag(0)
                .tabItem {
                    Label(L10n.t("tab.dashboard"), systemImage: "gauge.with.dots.needle.67percent")
                }

            ProfileLibraryView(coordinator: coordinator) {
                selectedTab = 0
            }
            .tag(1)
            .tabItem {
                Label(L10n.t("tab.library"), systemImage: "cube.transparent.fill")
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
        }
        .tint(ForgeTheme.accent)
        .environment(\.locale, l10n.effectiveLocale)
        .preferredColorScheme(prefs.preferredColorScheme)
    }
}
