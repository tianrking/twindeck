import SwiftUI

public struct SettingsAndGuideSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var l10n = LocalizationManager.shared
    @ObservedObject private var store = StoreManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var copiedCommand: String?
    @State private var showPaywall = false

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showPaywall = true
                    } label: {
                        HStack(spacing: 12) {
                            Image("TwinDeckLogo")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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

                Section(L10n.t("lang.title")) {
                    Picker(L10n.t("lang.title"), selection: $l10n.selectedLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.nativeDisplayName).tag(lang)
                        }
                    }
                    .pickerStyle(.navigationLink)
                }

                Section(L10n.t("settings.cli_section")) {
                    commandRow(
                        title: "PC 保存即热重载配置到本机",
                        cmd: "bleforge watch ./samples/robot-chassis-lua --target \(coordinator.lanURLText)"
                    )
                    commandRow(
                        title: "PC 双向 WebSocket 透传桥接（发指令 + 收原始 BLE）",
                        cmd: "bleforge bridge --target \(coordinator.wsURLText)"
                    )
                    commandRow(
                        title: "生成硬件 BLE 自描述 C 头文件 (通道 2)",
                        cmd: "bleforge firmware-header ./samples/robot-chassis-lua -o bleforge_profile.h"
                    )
                }

                Section(L10n.t("settings.sim_section")) {
                    Text("无需外接开发板即可完整验证 Lua 5.4 / JS 编解码、12 套官方 STL 3D 数字孪生与运动学、多通道实时波形、硬件 BLE 自描述加载与 PC WebSocket 透传网关。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                        Label("一键连接虚拟机器人 (验证通道 2 自描述加载)", systemImage: "cpu.fill")
                    }
                }

                Section(L10n.t("settings.compliance_section")) {
                    LabeledContent("定位", value: "本地 BLE 硬件开发者调试工具")
                    LabeledContent("脚本沙盒", value: "Lua 5.4 / JS 仅限本地纯数据编解码")
                    LabeledContent("网络边界", value: "仅连接用户主动配置的局域网/中继/MQTT")
                    LabeledContent("隐私保护", value: "零数据上报、零账号强制登录")
                    Text("BleForge 严格遵循本地开发者工具规范：不提供远程应用/脚本市场，Lua 沙盒已禁用 os/io/loadfile/dofile 并启用指令上限保护，所有 UI 均由声明式 JSON 驱动原生 SwiftUI 组件渲染。")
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
                    LabeledContent("Bundle ID", value: "eu.w0x7ce.twindeck")
                    LabeledContent("版本", value: "1.1.0")
                }
            }
            .navigationTitle(L10n.t("settings.title"))
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showPaywall) {
                ProPaywallSheet()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("settings.done")) { dismiss() }
                }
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
}
