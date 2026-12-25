import SwiftUI

public struct DevicesAndChannelsView: View {
    @ObservedObject var coordinator: AppCoordinator

    public var body: some View {
        NavigationStack {
            List {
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
