import SwiftUI

public struct SettingsAndGuideSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var l10n = LocalizationManager.shared
    @ObservedObject private var store = StoreManager.shared
    @ObservedObject private var prefs = AppPreferences.shared
    @ObservedObject private var hub = RobotModelHub.shared
    @Environment(\.dismiss) private var dismiss

    @State private var copiedCommand: String?
    @State private var showPaywall = false
    @State private var showChannelSheet = false
    @State private var cacheNotice: String?

    public var body: some View {
        NavigationStack {
            List {
                // 1. TwinDeck Pro Membership Card
                Section {
                    Button {
                        showPaywall = true
                    } label: {
                        HStack(spacing: 12) {
                            Image("TwinDeckLogo")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 46, height: 46)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(store.isPro ? L10n.t("settings.pro_active") : L10n.t("settings.pro_banner_title"))
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.primary)
                                    if store.isPro {
                                        Image(systemName: "checkmark.seal.fill")
                                            .foregroundStyle(ForgeTheme.success)
                                    }
                                }
                                Text(L10n.t("settings.pro_subtitle"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }

                // 2. Global Appearance, Language & Ergonomics
                Section(L10n.bi("外观与通用", "Appearance & General")) {
                    Picker(L10n.t("lang.title"), selection: $l10n.selectedLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.nativeDisplayName).tag(lang)
                        }
                    }
                    .pickerStyle(.navigationLink)

                    Picker(L10n.bi("外观主题", "Appearance"), selection: $prefs.appearanceMode) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Toggle(L10n.bi("触觉反馈 (Haptics)", "Haptic Feedback"), isOn: $prefs.hapticsEnabled)
                    Toggle(L10n.bi("调试期间屏幕常亮", "Keep Screen Awake"), isOn: $prefs.keepScreenAwake)
                }

                // 3. 3D Digital Twin & Hardware Control Cadence
                Section(L10n.bi("3D 数字孪生与发包频率", "3D Digital Twin & BLE Rate")) {
                    Toggle(L10n.bi("工作台默认显示 3D 视口", "Show 3D Twin by Default"), isOn: $prefs.show3DByDefault)
                    Toggle(L10n.bi("显示 3D 地面参考网格", "Show 3D Reference Grid"), isOn: $prefs.show3DFloorGrid)
                    Toggle(L10n.bi("常显所有关节运动轴环", "Always Show All Joint Axis Rings"), isOn: $prefs.show3DJointRings)
                    Picker(L10n.bi("实时拖动 BLE 发包频率", "Live Drag TX Cadence"), selection: $prefs.bleCommandRateHz) {
                        Text(L10n.bi("10 Hz (省电稳定)", "10 Hz (Power Saver)")).tag(10)
                        Text(L10n.bi("20 Hz (推荐平衡)", "20 Hz (Balanced)")).tag(20)
                        Text(L10n.bi("30 Hz (高速响应)", "30 Hz (High Rate)")).tag(30)
                    }
                }

                // 4. BLE, Hot-Reload Channels & Model Hub Mirror
                Section(L10n.bi("蓝牙、热重载通道与网络镜像", "BLE, Channels & Mirrors")) {
                    Button {
                        showChannelSheet = true
                    } label: {
                        HStack {
                            Label(L10n.bi("配置通道 1 (LAN / Relay / MQTT)", "Configure Channel 1 (LAN/Relay/MQTT)"), systemImage: "slider.horizontal.3")
                            Spacer()
                            Text(coordinator.lanRunning ? L10n.bi("LAN 在线", "LAN Live") : L10n.bi("已暂停", "Paused"))
                                .font(.caption2)
                                .foregroundStyle(coordinator.lanRunning ? ForgeTheme.success : .secondary)
                        }
                    }

                    Toggle(L10n.bi("启用双向 WebSocket BLE 透传网关", "WebSocket BLE Bridge"), isOn: $coordinator.wsBridgeEnabled)
                    Toggle(L10n.bi("连上硬件自动拉取 BLE 自描述面板", "Auto-Fetch BLE Self-Describing"), isOn: $coordinator.autoFetchSelfDescribing)

                    Picker(L10n.bi("社区模型下载镜像策略", "Model Hub Mirror Policy"), selection: $prefs.hubMirrorPolicy) {
                        ForEach(HubMirrorPolicy.allCases) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                }

                // 5. Offline Storage & Cache Management
                Section("离线缓存与数据管理") {
                    let hubModels = coordinator.profiles.filter { $0.manifest.id.hasPrefix("eu.w0x7ce.hub.") }.count
                    let bytes = hub.totalOfflineBytes()
                    LabeledContent("已下载社区模型", value: "\(hubModels) 款 · \(formatBytes(bytes))")
                    LabeledContent("当前抓包缓冲", value: "\(coordinator.packetRecords.count) 帧")

                    if hubModels > 0 {
                        Button("清空已下载的社区模型缓存", role: .destructive) {
                            let removed = coordinator.clearHubDownloadedCache()
                            cacheNotice = "已释放 \(removed) 款社区模型离线缓存"
                            ForgeHaptics.medium()
                        }
                    }

                    Button("清空抓包记录与波形缓存") {
                        coordinator.clearPacketRecords()
                        coordinator.clearCharts()
                        cacheNotice = "已清空实时抓包与波形缓存"
                        ForgeHaptics.light()
                    }

                    Button("恢复全局默认设置") {
                        prefs.resetToDefaults()
                        coordinator.wsBridgeEnabled = prefs.wsBridgeEnabled
                        coordinator.autoFetchSelfDescribing = prefs.autoFetchSelfDescribing
                        cacheNotice = "已恢复全部默认偏好设置"
                        ForgeHaptics.light()
                    }

                    if let cacheNotice {
                        Text(cacheNotice)
                            .font(.caption2)
                            .foregroundStyle(ForgeTheme.success)
                    }
                }

                // 6. Built-in Simulators & PC CLI Quick Commands
                Section(L10n.t("settings.sim_section")) {
                    Button {
                        coordinator.switchTransportMode(to: .mock)
                        coordinator.connect(device: BLEDeviceSummary(
                            id: MockBLETransport.mockPX4ID,
                            name: "BF-PX4-MAVLink (虚拟飞控)",
                            rssi: -38,
                            supportsSelfDescribing: false,
                            isSimulated: true
                        ))
                        ForgeHaptics.notify(.success)
                        dismiss()
                    } label: {
                        Label("一键连接虚拟 PX4 飞控 (MAVLink v2)", systemImage: "airplane.circle.fill")
                    }
                    Button {
                        coordinator.switchTransportMode(to: .mock)
                        coordinator.connect(device: BLEDeviceSummary(
                            id: MockBLETransport.mockArmID,
                            name: "BF-Arm6DOF-M1 (虚拟机械臂)",
                            rssi: -40,
                            supportsSelfDescribing: false,
                            isSimulated: true
                        ))
                        ForgeHaptics.notify(.success)
                        dismiss()
                    } label: {
                        Label("一键连接虚拟多轴机械臂 (3D IK 同步)", systemImage: "arm.and.hand")
                    }
                    Button {
                        coordinator.switchTransportMode(to: .mock)
                        coordinator.connect(device: BLEDeviceSummary(
                            id: MockBLETransport.mockRobotID,
                            name: "BF-Robot-X1 (虚拟机器人)",
                            rssi: -42,
                            supportsSelfDescribing: true,
                            isSimulated: true
                        ))
                        ForgeHaptics.notify(.success)
                        dismiss()
                    } label: {
                        Label("一键连接虚拟机器人 (通道 2 自描述)", systemImage: "cpu.fill")
                    }
                }

                Section(L10n.t("settings.cli_section")) {
                    commandRow(
                        title: "PC 保存即热重载 URDF / STL / Lua 到本机",
                        cmd: "twindeck watch ./samples/custom-urdf-robot --target \(coordinator.lanURLText)"
                    )
                    commandRow(
                        title: "PC 双向 WebSocket 透传桥接（发指令 + 收原始 BLE）",
                        cmd: "twindeck bridge --target \(coordinator.wsURLText)"
                    )
                    commandRow(
                        title: "生成硬件 BLE 自描述 C 头文件 (通道 2)",
                        cmd: "twindeck firmware-header ./samples/robot-chassis-lua -o bleforge_profile.h"
                    )
                }

                // 7. Compliance & About TwinDeck
                Section(L10n.t("settings.compliance_section")) {
                    LabeledContent("产品定位", value: "本地 3D 数字孪生 & BLE 硬件工作台")
                    LabeledContent("脚本沙盒", value: "Lua 5.4 / JS 仅限本地纯数据编解码")
                    LabeledContent("网络边界", value: "仅连接用户主动配置的局域网/中继/模型源")
                    LabeledContent("隐私保护", value: "零数据上报、零账号强制登录")
                    Text("TwinDeck 严格遵循本地开发者工具规范：Lua 沙盒已禁用 os/io/loadfile/dofile 并启用指令上限保护，社区模型仅下载纯几何 URDF/STL/OBJ/DAE 资产并由本地安全协议脚本驱动。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section(L10n.t("settings.about_section")) {
                    HStack(spacing: 12) {
                        Image("TwinDeckLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("TwinDeck · 孪控台")
                                .font(.headline)
                            Text("可编程 3D 数字孪生 & BLE 硬件工作台")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    LabeledContent("Bundle ID", value: Bundle.main.bundleIdentifier ?? "eu.w0x7ce.twindeck")
                    LabeledContent(L10n.bi("版本", "Version"), value: Self.appVersionString)
                    Link(destination: URL(string: "https://github.com/tianrking/twindeck/blob/main/PRIVACY.md")!) {
                        Label(L10n.bi("隐私政策 (Privacy Policy)", "Privacy Policy"), systemImage: "hand.raised.fill")
                    }
                    Link(destination: URL(string: "https://github.com/tianrking/twindeck/blob/main/TERMS.md")!) {
                        Label(L10n.bi("使用条款 (Terms of Use)", "Terms of Use (EULA)"), systemImage: "doc.text.fill")
                    }
                    Link(destination: URL(string: "https://github.com/tianrking/twindeck")!) {
                        Label(L10n.bi("开源主页与技术支持 (GitHub)", "GitHub Repository & Support"), systemImage: "safari.fill")
                    }
                }
            }
            .navigationTitle(L10n.t("settings.title"))
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showPaywall) {
                ProPaywallSheet()
            }
            .sheet(isPresented: $showChannelSheet) {
                ChannelSettingsSheet(coordinator: coordinator)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("settings.done")) { dismiss() }
                }
            }
            .onAppear {
                hub.syncOfflineStates(from: coordinator.profiles)
            }
        }
    }

    private func commandRow(title: String, cmd: String) -> some View {
        Button {
            UIPasteboard.general.string = cmd
            copiedCommand = cmd
            ForgeHaptics.light()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(copiedCommand == cmd ? L10n.t("settings.copied") : L10n.t("settings.copy"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(copiedCommand == cmd ? ForgeTheme.success : ForgeTheme.accent)
                }
                Text(cmd)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    private static var appVersionString: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.1"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "3"
        return "\(short) (\(build))"
    }

    private func formatBytes(_ bytes: Int) -> String {
        if bytes >= 1024 * 1024 {
            return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
        }
        return "\(max(0, bytes / 1024)) KB"
    }
}
