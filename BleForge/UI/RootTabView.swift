import SwiftUI

public struct RootTabView: View {
    @ObservedObject var coordinator: AppCoordinator

    public var body: some View {
        TabView {
            DashboardView(coordinator: coordinator)
                .tabItem {
                    Label("工作台", systemImage: "gauge.with.dots.needle.67percent")
                }

            DevicesAndChannelsView(coordinator: coordinator)
                .tabItem {
                    Label("设备与通道", systemImage: "dot.radiowaves.left.and.right")
                }

            NavigationStack {
                List(coordinator.profiles) { pkg in
                    Button {
                        coordinator.applyHotReload(pkg)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(pkg.manifest.name)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(pkg.manifest.description ?? pkg.manifest.id)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            if pkg.manifest.id == coordinator.activePackage.manifest.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(ForgeTheme.success)
                            }
                        }
                    }
                }
                .navigationTitle("配置库")
            }
            .tabItem {
                Label("配置库", systemImage: "shippingbox.fill")
            }
        }
        .tint(ForgeTheme.accent)
    }
}
