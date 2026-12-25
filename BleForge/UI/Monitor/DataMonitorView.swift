import SwiftUI

public struct DataMonitorView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var l10n = LocalizationManager.shared

    @State private var directionFilter: String = "ALL"
    @State private var searchText: String = ""
    @State private var quickTargetAlias: String = "tx"
    @State private var quickInput: String = ""
    @State private var quickIsHex: Bool = true
    @State private var copiedSequence: Int?

    private var filteredRecords: [BLEPacketRecord] {
        coordinator.packetRecords.filter { rec in
            let matchDir: Bool
            switch directionFilter {
            case "RX": matchDir = (rec.direction == .rx)
            case "TX": matchDir = (rec.direction == .tx || rec.direction == .wsIn)
            case "WS": matchDir = (rec.direction == .wsIn || rec.direction == .wsOut)
            default: matchDir = true
            }
            guard matchDir else { return false }
            if searchText.isEmpty { return true }
            let q = searchText.lowercased()
            return rec.hex.lowercased().contains(q)
                || rec.alias.lowercased().contains(q)
                || rec.utf8Preview.lowercased().contains(q)
                || (rec.decodedSummary?.lowercased().contains(q) ?? false)
        }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                wsGatewayBanner
                quickSendBar
                filterBar

                if filteredRecords.isEmpty {
                    ContentUnavailableView(
                        L10n.bi("等待蓝牙数据流", "Waiting for BLE & WS Frames"),
                        systemImage: "waveform.and.magnifyingglass",
                        description: Text(L10n.bi("连接 BLE 设备后，所有收发原始十六进制帧、ASCII 预览、脚本解码字段与 PC WebSocket 透传数据都会实时显示在此处。", "Connect a BLE device or simulator to inspect live HEX/ASCII frames, Lua/JS decoded telemetry, and PC WebSocket bridge traffic."))
                    )
                    .frame(maxHeight: .infinity)
                } else {
                    List(filteredRecords) { rec in
                        packetRow(rec)
                            .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                    }
                    .listStyle(.plain)
                }
            }
            .background(ForgeTheme.surfaceBackground)
            .navigationTitle(L10n.t("monitor.title"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: L10n.bi("搜索 HEX / ASCII / 别名 / 解码值", "Search HEX, ASCII, alias, decoded"))
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        coordinator.isCapturePaused.toggle()
                    } label: {
                        Image(systemName: coordinator.isCapturePaused ? "play.circle.fill" : "pause.circle")
                            .foregroundStyle(coordinator.isCapturePaused ? ForgeTheme.warning : ForgeTheme.accent)
                    }

                    if let exportURL = coordinator.exportCaptureURL(), !coordinator.packetRecords.isEmpty {
                        ShareLink(item: exportURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }

                    Button(role: .destructive) {
                        coordinator.clearPacketRecords()
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
            .onAppear {
                if let firstTX = coordinator.activePackage.manifest.gatt.keys.sorted().first {
                    if coordinator.activePackage.manifest.gatt[quickTargetAlias] == nil {
                        quickTargetAlias = firstTX
                    }
                }
            }
        }
    }

    private var wsGatewayBanner: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(coordinator.wsClientCount > 0 ? ForgeTheme.success : ForgeTheme.accent)
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(L10n.bi("PC 双向 WebSocket 透传网关", "Bidirectional WebSocket BLE Bridge"))
                        .font(.caption.weight(.semibold))
                    Text(L10n.bi("在线: \(coordinator.wsClientCount)", "Clients: \(coordinator.wsClientCount)"))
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
            Toggle("", isOn: $coordinator.wsBridgeEnabled)
                .labelsHidden()
                .tint(ForgeTheme.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(ForgeTheme.cardBackground)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private var quickSendBar: some View {
        let aliases = Array(coordinator.activePackage.manifest.gatt.keys).sorted()
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(aliases, id: \.self) { alias in
                        Button(alias) { quickTargetAlias = alias }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(quickTargetAlias)
                            .font(.caption.monospaced().weight(.semibold))
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(ForgeTheme.accent.opacity(0.15))
                    .foregroundStyle(ForgeTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                Button(quickIsHex ? "HEX" : "UTF-8") {
                    quickIsHex.toggle()
                }
                .font(.caption2.monospaced().weight(.bold))
                .buttonStyle(.bordered)
                .controlSize(.small)

                TextField(quickIsHex ? "AA 01 01..." : "AT+INFO", text: $quickInput)
                    .font(.caption.monospaced())
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                Button(L10n.bi("发", "Send")) {
                    sendQuickPayload()
                }
                .buttonStyle(.borderedProminent)
                .tint(ForgeTheme.accent)
                .controlSize(.small)
                .disabled(quickInput.trimmingCharacters(in: .whitespaces).isEmpty || !coordinator.connectionState.isConnected)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(ForgeTheme.cardBackground)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var filterBar: some View {
        HStack {
            Picker("Filter", selection: $directionFilter) {
                Text("\(L10n.bi("全部", "All")) (\(coordinator.packetRecords.count))").tag("ALL")
                Text("RX").tag("RX")
                Text("TX").tag("TX")
                Text(L10n.bi("WS 透传", "WS Bridge")).tag("WS")
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(ForgeTheme.surfaceBackground)
    }

    private func packetRow(_ rec: BLEPacketRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("#\(rec.sequence)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(rec.direction.rawValue)
                    .font(.caption2.monospaced().weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(directionColor(rec.direction).opacity(0.16))
                    .foregroundStyle(directionColor(rec.direction))
                    .clipShape(Capsule())
                Text(rec.alias)
                    .font(.caption.monospaced().weight(.semibold))
                Text("(\(rec.byteCount) B)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = rec.hex
                    copiedSequence = rec.sequence
                } label: {
                    Image(systemName: copiedSequence == rec.sequence ? "checkmark" : "doc.on.doc")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Text(rec.hex)
                .font(.caption.monospaced())
                .foregroundStyle(.primary)
                .textSelection(.enabled)

            HStack(spacing: 8) {
                Text("ASCII: \(rec.utf8Preview)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if let summary = rec.decodedSummary, !summary.isEmpty {
                Text("\(L10n.bi("解码", "Decoded")): \(summary)")
                    .font(.caption2.monospaced().weight(.medium))
                    .foregroundStyle(ForgeTheme.luaBadge)
                    .lineLimit(2)
            }
        }
    }

    private func directionColor(_ dir: PacketDirection) -> Color {
        switch dir {
        case .rx: return ForgeTheme.success
        case .tx: return ForgeTheme.accent
        case .wsIn: return ForgeTheme.luaBadge
        case .wsOut: return ForgeTheme.warning
        }
    }

    private func sendQuickPayload() {
        guard let ep = coordinator.activePackage.manifest.gatt[quickTargetAlias] else { return }
        let bytes = quickIsHex ? ProtocolCryptoHelper.fromHex(quickInput) : Array(quickInput.utf8)
        guard !bytes.isEmpty else { return }
        coordinator.writeRaw(
            serviceUUID: ep.service,
            characteristicUUID: ep.characteristic,
            data: Data(bytes),
            mode: ep.writeType ?? .withoutResponse
        )
    }
}
