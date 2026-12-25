import SwiftUI

public struct DevicesAndChannelsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var l10n = LocalizationManager.shared
    @State private var showChannelSheet = false
    @State private var showGlobalSettings = false

    public var body: some View {
        NavigationStack {
            List {
                Section(L10n.bi("通道 1：PC 热重载 / WS 双向网关 / 中继 / MQTT", "Channel 1: LAN Hot-Reload / WS Bridge / Relay / MQTT")) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(L10n.bi("局域网 HTTP 热重载 (Bonjour)", "LAN HTTP Hot-Reload (Bonjour)"), systemImage: "bolt.horizontal.circle.fill")
                                .font(.subheadline.weight(.semibold))
                            Text(coordinator.lanURLText)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L10n.t("settings.copy")) {
                            UIPasteboard.general.string = coordinator.lanURLText
                            ForgeHaptics.light()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Label(L10n.bi("双向 WebSocket BLE 透传网关", "Bidirectional WebSocket BLE Bridge"), systemImage: "arrow.left.arrow.right.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                Text(L10n.bi("在线 \(coordinator.wsClientCount)", "Live \(coordinator.wsClientCount)"))
                                    .font(.caption2.monospacedDigit().weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background((coordinator.wsClientCount > 0 ? ForgeTheme.success : Color.secondary).opacity(0.18))
                                    .foregroundStyle(coordinator.wsClientCount > 0 ? ForgeTheme.success : .secondary)
                                    .clipShape(Capsule())
                            }
                            Text(coordinator.wsURLText)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button(L10n.t("settings.copy")) {
                            UIPasteboard.general.string = coordinator.wsURLText
                            ForgeHaptics.light()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(L10n.bi("Relay 中继房间", "Relay Room"), systemImage: "arrow.triangle.2.circlepath.circle.fill")
                                .font(.subheadline.weight(.semibold))
                            Text("\(coordinator.relayConfig.room) · \(coordinator.relayStatusText)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L10n.bi("拉取", "Pull")) {
                            coordinator.fetchRelayLatest()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(L10n.bi("MQTT 3.1.1 订阅", "MQTT 3.1.1 Broker"), systemImage: "antenna.radiowaves.left.and.right")
                                .font(.subheadline.weight(.semibold))
                            Text("\(coordinator.mqttConfig.topic) · \(coordinator.mqttStatusText)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Circle()
                            .fill(coordinator.mqttConnected ? ForgeTheme.success : Color.secondary.opacity(0.4))
                            .frame(width: 9, height: 9)
                    }

                    Button {
                        showChannelSheet = true
                    } label: {
                        Label(L10n.bi("配置热重载通道 (LAN / Relay / MQTT)", "Configure Hot-Reload Channels"), systemImage: "slider.horizontal.3")
                    }
                }

                Section(L10n.bi("蓝牙通信模式", "BLE Transport")) {
                    Picker(L10n.bi("传输后端", "Backend"), selection: Binding(
                        get: { coordinator.transportMode },
                        set: { coordinator.switchTransportMode(to: $0) }
                    )) {
                        ForEach(TransportMode.allCases) { mode in
                            Text(mode.localizedName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text(L10n.bi("状态", "Status"))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(coordinator.bluetoothStatusText)
                            .font(.caption)
                    }
                }

                if coordinator.connectionState.isConnected {
                    Section(L10n.bi("当前已连接设备", "Connected Device")) {
                        if let dev = coordinator.connectionState.connectedDevice {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(dev.name).font(.headline)
                                    Text(L10n.bi("MTU: \(coordinator.activeTransport.negotiatedWriteMTU) B · 服务数: \(coordinator.discoveredServices.count)", "MTU: \(coordinator.activeTransport.negotiatedWriteMTU) B · Services: \(coordinator.discoveredServices.count)"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(L10n.t("dashboard.disconnect"), role: .destructive) {
                                    coordinator.disconnect()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        NavigationLink {
                            GATTExplorerView(coordinator: coordinator)
                        } label: {
                            Label(L10n.bi("打开 GATT 底层浏览器", "Open GATT Service Explorer"), systemImage: "list.bullet.rectangle")
                        }

                        if coordinator.connectedSupportsSelfDescribing {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Label(L10n.bi("通道 2：硬件 BLE 自描述加载", "Channel 2: Hardware BLE Self-Describing"), systemImage: "cpu.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(ForgeTheme.success)
                                    Spacer()
                                    Button(L10n.bi("从硬件拉取面板", "Fetch from MCU")) {
                                        coordinator.triggerSelfDescribingFetch()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(ForgeTheme.success)
                                    .controlSize(.mini)
                                    .disabled(coordinator.selfDescribingProgress.isBusy)
                                }

                                switch coordinator.selfDescribingProgress {
                                case .readingMeta:
                                    ProgressView(value: 0.05) {
                                        Text("读取硬件 Meta 校验头…").font(.caption2)
                                    }
                                case .downloading(let received, let total):
                                    ProgressView(value: coordinator.selfDescribingProgress.fraction) {
                                        Text("从硬件 Flash 读取分片 \(received)/\(total)…").font(.caption2.monospacedDigit())
                                    }
                                case .verifying:
                                    ProgressView(value: 0.96) {
                                        Text("SHA-256 校验与 GZIP 解压中…").font(.caption2)
                                    }
                                case .completed(let name, let rev):
                                    Text("已自动加载: \(name) (rev \(rev))")
                                        .font(.caption2)
                                        .foregroundStyle(ForgeTheme.success)
                                case .failed(let msg):
                                    Text("拉取失败: \(msg)")
                                        .font(.caption2)
                                        .foregroundStyle(ForgeTheme.danger)
                                case .idle:
                                    Text("连接支持自描述的机器人/硬件后，可直接从其 Flash 读出专属 UI 与脚本。")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }

                        Toggle("连接时自动拉取硬件自描述面板", isOn: $coordinator.autoFetchSelfDescribing)
                            .font(.caption)
                    }
                }

                Section {
                    if coordinator.discoveredDevices.isEmpty {
                        Text("暂未发现设备，点击右上角开始扫描")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(coordinator.discoveredDevices) { dev in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(dev.name)
                                            .font(.subheadline.weight(.semibold))
                                        if dev.supportsSelfDescribing {
                                            Text(L10n.bi("自描述", "Self-Desc"))
                                                .font(.caption2.weight(.bold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(ForgeTheme.success.opacity(0.18))
                                                .foregroundStyle(ForgeTheme.success)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    Text("RSSI: \(dev.rssi) dBm · \(dev.id.uuidString.prefix(8))")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(L10n.bi("连接", "Connect")) {
                                    coordinator.connect(device: dev)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(ForgeTheme.accent)
                                .controlSize(.small)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(L10n.bi("周边 BLE 设备", "Nearby BLE Devices"))
                        Spacer()
                        if coordinator.isScanning {
                            ProgressView().controlSize(.mini)
                        }
                    }
                }
            }
            .navigationTitle(L10n.t("devices.title"))
            .sheet(isPresented: $showChannelSheet) {
                ChannelSettingsSheet(coordinator: coordinator)
            }
            .sheet(isPresented: $showGlobalSettings) {
                SettingsAndGuideSheet(coordinator: coordinator)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showGlobalSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(coordinator.isScanning ? L10n.bi("停止扫描", "Stop") : L10n.bi("扫描", "Scan")) {
                        coordinator.isScanning ? coordinator.stopScan() : coordinator.startScan()
                    }
                }
            }
        }
    }
}
