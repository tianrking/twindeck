import SwiftUI

public struct RootTabView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var l10n = LocalizationManager.shared

    public var body: some View {
        TabView {
            DashboardView(coordinator: coordinator)
                .tabItem {
                    Label(L10n.t("tab.dashboard"), systemImage: "gauge.with.dots.needle.67percent")
                }

            DataMonitorView(coordinator: coordinator)
                .tabItem {
                    Label(L10n.t("tab.monitor"), systemImage: "waveform.and.magnifyingglass")
                }

            DevicesAndChannelsView(coordinator: coordinator)
                .tabItem {
                    Label(L10n.t("tab.devices"), systemImage: "dot.radiowaves.left.and.right")
                }

            ProfileLibraryView(coordinator: coordinator)
                .tabItem {
                    Label(L10n.t("tab.library"), systemImage: "shippingbox.fill")
                }
        }
        .tint(ForgeTheme.accent)
        .environment(\.locale, l10n.effectiveLocale)
    }
}
