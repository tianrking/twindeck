import SwiftUI

public struct DashboardView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var l10n = LocalizationManager.shared
    @ObservedObject private var store = StoreManager.shared
    @ObservedObject private var prefs = AppPreferences.shared
    @State private var showGuideSheet = false
    @State private var showPaywall = false
    @State private var show3DTwin = AppPreferences.shared.show3DByDefault

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    statusHeaderCard

                    if let banner = coordinator.activeBanner {
                        hotReloadBanner(banner)
                    }

                    let resolvedRig = coordinator.activePackage.resolvedCustomRig()
                    if show3DTwin, let model3D = coordinator.activePackage.manifest.model3D ?? (resolvedRig != nil ? .custom : nil) {
                        let pair = coordinator.activePackage.manifest.primaryJointActionAndTarget()
                        Interactive3DViewportView(
                            coordinator: coordinator,
                            modelType: model3D,
                            customRig: resolvedRig,
                            assets: coordinator.activePackage.assets ?? [:],
                            rigSignature: coordinator.activePackage.rigSignature,
                            jointSpecs: coordinator.activePackage.effectiveJointSpecs(),
                            jointAction: pair.action,
                            jointTarget: pair.target
                        )
                        .id(coordinator.activePackage.rigSignature)
                    }

                    if coordinator.activePackage.manifest.pages.count > 1 {
                        pagePicker
                    }

                    if let page = currentPage {
                        widgetLayout(for: page)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(ForgeTheme.surfaceBackground)
            .navigationTitle(L10n.t("tab.dashboard"))
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showGuideSheet) {
                SettingsAndGuideSheet(coordinator: coordinator)
            }
            .sheet(isPresented: $showPaywall) {
                ProPaywallSheet()
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 12) {
                        Button {
                            showGuideSheet = true
                        } label: {
                            Image(systemName: "gearshape.fill")
                        }
                        Button {
                            showPaywall = true
                        } label: {
                            Image(systemName: store.isPro ? "crown.fill" : "crown")
                                .foregroundStyle(store.isPro ? ForgeTheme.warning : .secondary)
                        }
                        if coordinator.activePackage.manifest.model3D != nil || coordinator.activePackage.resolvedCustomRig() != nil {
                            Button {
                                withAnimation(.spring(response: 0.25)) {
                                    show3DTwin.toggle()
                                }
                                ForgeHaptics.light()
                            } label: {
                                Image(systemName: show3DTwin ? "cube.fill" : "cube")
                                    .foregroundStyle(show3DTwin ? ForgeTheme.accent : .secondary)
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        let groups = Dictionary(grouping: coordinator.profiles) { pkg -> String in
                            if pkg.manifest.id.hasPrefix("eu.w0x7ce.hub.") {
                                return "社区下载"
                            }
                            return pkg.source != .builtin ? "自定义 / 热加载" : (pkg.manifest.category ?? "基础与通用")
                        }
                        let order = ["社区下载", "自定义 / 热加载", "动态 URDF / 自定义结构", "NVIDIA 开源机器人", "PX4 经典载具", "基础与通用"]
                        ForEach(order, id: \.self) { cat in
                            if let list = groups[cat], !list.isEmpty {
                                Section(cat) {
                                    ForEach(list) { pkg in
                                        Button {
                                            coordinator.applyHotReload(pkg)
                                        } label: {
                                            Label(
                                                pkg.manifest.name,
                                                systemImage: pkg.manifest.id == coordinator.activePackage.manifest.id ? "checkmark.circle.fill" : "doc.text"
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    } label: {
                        Label(L10n.t("dashboard.switch_model"), systemImage: "square.stack.3d.up")
                    }
                }
            }
        }
    }

    private var currentPage: DashboardPage? {
        coordinator.activePackage.manifest.pages.first(where: { $0.id == coordinator.selectedPageID })
            ?? coordinator.activePackage.manifest.pages.first
    }

    private var statusHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(coordinator.activePackage.manifest.name)
                            .font(.headline)
                            .lineLimit(1)
                        runtimeBadge(coordinator.activePackage.manifest.runtime)
                    }
                    Text("rev \(coordinator.activePackage.revision) · \(coordinator.activePackage.source.displayName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if coordinator.lanRunning {
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.horizontal.fill")
                            .font(.caption2)
                        Text("WS:\(coordinator.wsClientCount)")
                            .font(.caption2.monospacedDigit().weight(.bold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background((coordinator.wsClientCount > 0 ? ForgeTheme.success : ForgeTheme.accent).opacity(0.16))
                    .foregroundStyle(coordinator.wsClientCount > 0 ? ForgeTheme.success : ForgeTheme.accent)
                    .clipShape(Capsule())
                }
            }

            Divider()

            HStack {
                Circle()
                    .fill(coordinator.connectionState.isConnected ? ForgeTheme.success : ForgeTheme.warning)
                    .frame(width: 9, height: 9)
                Text(connectionSummaryText)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Spacer()
                if coordinator.connectionState.isConnected {
                    Button(L10n.t("dashboard.disconnect")) {
                        ForgeHaptics.light()
                        coordinator.disconnect()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else {
                    let quickTarget = recommendedMockDevice
                    Button(quickTarget.buttonTitle) {
                        ForgeHaptics.medium()
                        if coordinator.transportMode != .mock {
                            coordinator.switchTransportMode(to: .mock)
                        }
                        coordinator.connect(device: BLEDeviceSummary(
                            id: quickTarget.id,
                            name: quickTarget.name,
                            rssi: -42,
                            supportsSelfDescribing: quickTarget.supportsSelfDescribing,
                            isSimulated: true
                        ))
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(ForgeTheme.accent)
                    .controlSize(.mini)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(coordinator.connectionState.isConnected ? ForgeTheme.heroGradientOnline : ForgeTheme.heroGradientIdle)
        .background(ForgeTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder((coordinator.connectionState.isConnected ? ForgeTheme.success : Color.primary).opacity(0.14), lineWidth: 1)
        )
    }

    private var recommendedMockDevice: (id: UUID, name: String, buttonTitle: String, supportsSelfDescribing: Bool) {
        switch coordinator.activePackage.manifest.model3D {
        case .multicopter, .fixedWing, .vtol, .helicopter, .rover, .usv, .uuv:
            return (MockBLETransport.mockPX4ID, "BF-PX4-MAVLink", L10n.t("dashboard.quick_px4"), false)
        case .arm6, .arm7:
            return (MockBLETransport.mockArmID, "BF-Arm6DOF-M1", L10n.t("dashboard.quick_arm"), false)
        default:
            return (MockBLETransport.mockRobotID, "BF-Robot-X1", L10n.t("dashboard.quick_robot"), true)
        }
    }

    private var connectionSummaryText: String {
        switch coordinator.connectionState {
        case .disconnected:
            return "\(L10n.t("dashboard.disconnected")) (\(coordinator.transportMode.localizedName))"
        case .connecting(let name):
            return "\(L10n.t("dashboard.connecting")) \(name)…"
        case .connected(let dev):
            return "\(L10n.t("dashboard.connected")): \(dev.name) · MTU \(coordinator.activeTransport.negotiatedWriteMTU)"
        case .failed(let reason):
            return "\(reason)"
        }
    }

    private func runtimeBadge(_ runtime: ScriptRuntimeKind) -> some View {
        let text: String
        let color: Color
        switch runtime {
        case .lua: text = "LUA 5.4"; color = ForgeTheme.luaBadge
        case .js: text = "JS"; color = ForgeTheme.jsBadge
        case .none: text = "NO-SCRIPT"; color = .secondary
        }
        return Text(text)
            .font(.caption2.monospaced().weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.18))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    private func hotReloadBanner(_ event: HotReloadEvent) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: event.succeeded ? "bolt.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(event.succeeded ? ForgeTheme.success : ForgeTheme.danger)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.succeeded ? L10n.t("dashboard.reload_ok") : L10n.t("dashboard.reload_fail"))
                    .font(.caption.weight(.bold))
                Text(event.succeeded
                     ? "\(L10n.bi("来源", "Source")): \(event.source.displayName) · rev \(event.revision)"
                     : (event.errorMessage ?? "Error"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                coordinator.dismissBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background((event.succeeded ? ForgeTheme.success : ForgeTheme.danger).opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var pagePicker: some View {
        Picker("页面", selection: $coordinator.selectedPageID) {
            ForEach(coordinator.activePackage.manifest.pages) { page in
                Text(page.title).tag(page.id)
            }
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder
    private func widgetLayout(for page: DashboardPage) -> some View {
        let rows = groupWidgetsIntoRows(page.widgets)
        VStack(spacing: 12) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                if row.count == 1 {
                    WidgetRendererView(coordinator: coordinator, widget: row[0])
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(row) { widget in
                            WidgetRendererView(coordinator: coordinator, widget: widget)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    private func isFullWidth(_ widget: WidgetSpec) -> Bool {
        if let span = widget.span {
            return span >= 2
        }
        switch widget.type {
        case .chart, .dpad, .console, .input, .slider, .toggle, .attitude, .scene3d, .jointGroup, .modePicker:
            return true
        case .button, .value, .status, .joystick:
            return false
        }
    }

    private func groupWidgetsIntoRows(_ widgets: [WidgetSpec]) -> [[WidgetSpec]] {
        var rows: [[WidgetSpec]] = []
        var buffer: [WidgetSpec] = []
        for w in widgets {
            if isFullWidth(w) {
                if !buffer.isEmpty {
                    rows.append(buffer)
                    buffer.removeAll()
                }
                rows.append([w])
            } else {
                buffer.append(w)
                if buffer.count == 2 {
                    rows.append(buffer)
                    buffer.removeAll()
                }
            }
        }
        if !buffer.isEmpty {
            rows.append(buffer)
        }
        return rows
    }
}
