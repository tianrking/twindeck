import SwiftUI

public struct GATTExplorerView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var writeTarget: BLECharacteristicInfo?
    @State private var writeInput: String = ""
    @State private var writeIsHex: Bool = true

    public var body: some View {
        List {
            if coordinator.discoveredServices.isEmpty {
                ContentUnavailableView(
                    "暂无 GATT 服务",
                    systemImage: "antenna.radiowaves.left.and.right.slash",
                    description: Text("请先连接一台 BLE 设备或虚拟硬件，连接后将自动枚举全部服务与特征值。")
                )
            } else {
                ForEach(coordinator.discoveredServices) { service in
                    Section {
                        ForEach(service.characteristics) { ch in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(ch.uuid)
                                        .font(.caption.monospaced().weight(.semibold))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    HStack(spacing: 4) {
                                        ForEach(ch.properties.badges, id: \.self) { badge in
                                            Text(badge)
                                                .font(.caption2.monospaced().weight(.bold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(ForgeTheme.accent.opacity(0.15))
                                                .foregroundStyle(ForgeTheme.accent)
                                                .clipShape(Capsule())
                                        }
                                    }
                                }

                                if let val = ch.lastValue, !val.isEmpty {
                                    Text("HEX: \(ProtocolCryptoHelper.toHex(Array(val)))")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }

                                HStack(spacing: 10) {
                                    if ch.properties.contains(.read) {
                                        Button("读取") {
                                            coordinator.readRaw(serviceUUID: service.uuid, characteristicUUID: ch.uuid)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                    if ch.properties.contains(.write) || ch.properties.contains(.writeWithoutResponse) {
                                        Button("写入") {
                                            writeTarget = ch
                                            writeInput = ""
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                    if ch.properties.contains(.notify) || ch.properties.contains(.indicate) {
                                        Button(ch.isNotifying ? "停止 Notify" : "订阅 Notify") {
                                            coordinator.toggleNotifyRaw(
                                                serviceUUID: service.uuid,
                                                characteristicUUID: ch.uuid,
                                                enabled: !ch.isNotifying
                                            )
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(ch.isNotifying ? ForgeTheme.warning : ForgeTheme.accent)
                                        .controlSize(.mini)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    } header: {
                        Text("SERVICE \(service.uuid)")
                            .font(.caption2.monospaced())
                    }
                }
            }
        }
        .navigationTitle("GATT 底层浏览器")
        .sheet(item: $writeTarget) { target in
            NavigationStack {
                Form {
                    Section("目标特征值") {
                        Text(target.uuid).font(.caption.monospaced())
                    }
                    Section("写入载荷") {
                        Picker("格式", selection: $writeIsHex) {
                            Text("HEX").tag(true)
                            Text("UTF-8").tag(false)
                        }
                        .pickerStyle(.segmented)
                        TextField(writeIsHex ? "例如: AA 01 02 FF" : "输入文本…", text: $writeInput)
                            .font(.body.monospaced())
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                }
                .navigationTitle("写入特征值")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { writeTarget = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("发送") {
                            let bytes = writeIsHex ? ProtocolCryptoHelper.fromHex(writeInput) : Array(writeInput.utf8)
                            let mode: BLEWriteMode = target.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
                            coordinator.writeRaw(serviceUUID: target.serviceUUID, characteristicUUID: target.uuid, data: Data(bytes), mode: mode)
                            writeTarget = nil
                        }
                        .disabled(writeInput.isEmpty)
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }
}
