import SwiftUI

public struct DevicesAndChannelsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var showChannelSheet = false

    public var body: some View {
        NavigationStack {
            List {
                Section("通道 1：PC 热重载 / 中继 / MQTT") {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("局域网 HTTP + Bonjour", systemImage: "bolt.horizontal.circle.fill")
                                .font(.subheadline.weight(.semibold))
                            Text(coordinator.lanURLText)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Circle()
                            .fill(coordinator.lanRunning ? ForgeTheme.success : Color.secondary.opacity(0.4))
                            .frame(width: 9, height: 9)
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("Relay 中继房间", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                                .font(.subheadline.weight(.semibold))
                            Text("\(coordinator.relayConfig.room) · \(coordinator.relayStatusText)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("拉取") {
                            coordinator.fetchRelayLatest()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("MQTT 3.1.1 订阅", systemImage: "antenna.radiowaves.left.and.right")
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
                        Label("配置热重载通道 (LAN / Relay / MQTT)", systemImage: "slider.horizontal.3")
                    }
                }

                Section("蓝牙通信模式") {
                    Picker("传输后端", selection: Binding(
                        get: { coordinator.transportMode },
                        set: { coordinator.switchTransportMode(to: $0) }
                    )) {
                        ForEach(TransportMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text("状态")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(coordinator.bluetoothStatusText)
                            .font(.caption)
                    }
                }

                if coordinator.connectionState.isConnected {
                    Section("当前已连接设备") {
                        if let dev = coordinator.connectionState.connectedDevice {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(dev.name).font(.headline)
                                    Text("MTU: \(coordinator.activeTransport.negotiatedWriteMTU) B · 服务数: \(coordinator.discoveredServices.count)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("断开", role: .destructive) {
                                    coordinator.disconnect()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        NavigationLink {
                            GATTExplorerView(coordinator: coordinator)
                        } label: {
                            Label("打开 GATT 底层浏览器", systemImage: "list.bullet.rectangle")
                        }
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
                                            Text("自描述")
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
                                Button("连接") {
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
                        Text("周边 BLE 设备")
                        Spacer()
                        if coordinator.isScanning {
                            ProgressView().controlSize(.mini)
                        }
                    }
                }
            }
            .navigationTitle("设备与通道")
            .sheet(isPresented: $showChannelSheet) {
                ChannelSettingsSheet(coordinator: coordinator)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(coordinator.isScanning ? "停止扫描" : "扫描") {
                        coordinator.isScanning ? coordinator.stopScan() : coordinator.startScan()
                    }
                }
            }
        }
    }
}
