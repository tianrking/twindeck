import Combine
import Foundation
import SwiftUI

public enum TransportMode: String, CaseIterable, Identifiable {
    case coreBluetooth = "真实蓝牙 (BLE)"
    case mock = "虚拟硬件仿真"

    public var id: String { rawValue }
}

@MainActor
public final class AppCoordinator: ObservableObject {
    // Transport & BLE State
    @Published public var transportMode: TransportMode
    @Published public var bluetoothStatusText: String = "初始化中…"
    @Published public var isScanning: Bool = false
    @Published public var discoveredDevices: [BLEDeviceSummary] = []
    @Published public var connectionState: BLEConnectionState = .disconnected
    @Published public var discoveredServices: [BLEServiceInfo] = []

    // Profile & Runtime State
    @Published public var profiles: [ProfilePackage] = []
    @Published public var activePackage: ProfilePackage
    @Published public var selectedPageID: String = ""
    @Published public var telemetryValues: [String: AnyValue] = [:]
    @Published public var chartSeries: [String: [ChartSample]] = [:]
    @Published public var logs: [ConsoleLogEntry] = []
    @Published public var reloadEvents: [HotReloadEvent] = []
    @Published public var activeBanner: HotReloadEvent?

    // Channel 1: LAN / Relay / MQTT State
    @Published public var lanRunning: Bool = false
    @Published public var lanPort: UInt16 = 8765
    @Published public var lanURLText: String = "未启动"

    @Published public var relayConfig: RelayConfig = RelayConfig()
    @Published public var relayConnected: Bool = false
    @Published public var relayStatusText: String = "未连接"

    @Published public var mqttConfig: MQTTConfig = MQTTConfig()
    @Published public var mqttConnected: Bool = false
    @Published public var mqttStatusText: String = "未连接"

    // Channel 2: Hardware BLE Self-Describing State
    @Published public var selfDescribingProgress: SelfDescribingProgress = .idle
    @Published public var autoFetchSelfDescribing: Bool = true
    public var connectedSupportsSelfDescribing: Bool {
        discoveredServices.contains { $0.uuid == BleForgeUUIDs.selfDescribingService }
    }

    // Channel 3: Storage & iCloud
    @Published public var iCloudSyncAvailable: Bool = false

    // Internal Engines
    public let runtime = RuntimeContainer()
    public let store: ProfileStore
    public let lanServer = LANHotReloadServer()
    public let relayClient = RelayClient()
    public let mqttClient = MQTTClient()
    public let selfDescribingLoader = SelfDescribingLoader()
    private let realTransport = CoreBluetoothTransport()
    private let mockTransport = MockBLETransport()
    public var activeTransport: BLETransport {
        transportMode == .mock ? mockTransport : realTransport
    }

    private let maxChartPoints = 180
    private let maxLogEntries = 400

    public init(store: ProfileStore = ProfileStore()) {
        self.store = store
        #if targetEnvironment(simulator)
        self.transportMode = .mock
        #else
        self.transportMode = .coreBluetooth
        #endif

        let builtins = BuiltinTemplates.all()
        let saved = store.loadAll()
        var merged: [ProfilePackage] = saved
        for tpl in builtins where !merged.contains(where: { $0.manifest.id == tpl.manifest.id }) {
            merged.append(tpl)
        }
        self.profiles = merged
        self.activePackage = merged[0]
        self.selectedPageID = merged[0].manifest.pages.first?.id ?? ""

        bindTransportCallbacks(realTransport)
        bindTransportCallbacks(mockTransport)
        bindChannel1Callbacks()
        bindChannel2Callbacks()
        bindChannel3Callbacks()
        loadPersistedChannelConfigs()

        _ = applyHotReload(merged[0], silentBanner: true, persist: false)
        startLANServer()
        store.probeICloudAndStartMonitor()

        if transportMode == .mock {
            startScan()
        }
    }

    // MARK: - Channel 3 (.blepkg / AirDrop / Files / iCloud)

    public func importPackageFile(url: URL) throws {
        let pkg = try store.importFile(at: url)
        _ = applyHotReload(pkg, silentBanner: false, persist: false)
    }

    public func exportTemporaryPackageURL(_ package: ProfilePackage) -> URL? {
        try? store.exportToTemporaryFile(package)
    }

    public func deleteProfile(_ package: ProfilePackage) {
        store.delete(profileID: package.manifest.id)
        profiles.removeAll { $0.manifest.id == package.manifest.id }
        if activePackage.manifest.id == package.manifest.id, let fallback = profiles.first {
            _ = applyHotReload(fallback, silentBanner: true, persist: false)
        }
    }

    private func bindChannel3Callbacks() {
        store.onICloudPackageUpdated = { [weak self] pkg in
            Task { @MainActor in
                self?.iCloudSyncAvailable = self?.store.iCloudAvailable ?? false
                self?.applyHotReload(pkg, silentBanner: false, persist: false)
            }
        }
        store.onLog = { [weak self] dir, tag, msg, hex in
            Task { @MainActor in
                self?.iCloudSyncAvailable = self?.store.iCloudAvailable ?? false
                self?.appendLog(dir, tag, msg, hex)
            }
        }
    }

    // MARK: - Channel 2 (Hardware BLE Self-Describing)

    public func triggerSelfDescribingFetch() {
        guard connectionState.isConnected else {
            appendLog(.error, "BLE-DESC", "尚未连接硬件设备")
            return
        }
        guard connectedSupportsSelfDescribing else {
            appendLog(.error, "BLE-DESC", "当前设备未提供 BleForge 自描述服务 (\(BleForgeUUIDs.selfDescribingService))")
            return
        }
        selfDescribingLoader.start(using: activeTransport)
    }

    private func bindChannel2Callbacks() {
        selfDescribingLoader.onProgressChanged = { [weak self] progress in
            Task { @MainActor in
                self?.selfDescribingProgress = progress
            }
        }
        selfDescribingLoader.onCompleted = { [weak self] pkg in
            Task { @MainActor in
                self?.applyHotReload(pkg)
            }
        }
        selfDescribingLoader.onLog = { [weak self] dir, tag, msg, hex in
            Task { @MainActor in
                self?.appendLog(dir, tag, msg, hex)
            }
        }
    }

    // MARK: - Channel 1 (LAN / Relay / MQTT)

    public func startLANServer(port: UInt16 = 8765) {
        lanServer.start(port: port, serviceName: UIDevice.current.name, enableBonjour: true)
    }

    public func stopLANServer() {
        lanServer.stop()
    }

    public func saveRelayConfig(_ config: RelayConfig) {
        relayConfig = config
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: "bf.relayConfig")
        }
    }

    public func fetchRelayLatest() {
        saveRelayConfig(relayConfig)
        relayClient.fetchLatest(config: relayConfig)
    }

    public func toggleRelaySubscription() {
        if relayConnected {
            relayClient.disconnect()
        } else {
            saveRelayConfig(relayConfig)
            relayClient.connectWebSocket(config: relayConfig)
        }
    }

    public func saveMQTTConfig(_ config: MQTTConfig) {
        mqttConfig = config
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: "bf.mqttConfig")
        }
    }

    public func toggleMQTTConnection() {
        if mqttConnected {
            mqttClient.disconnect()
        } else {
            saveMQTTConfig(mqttConfig)
            mqttClient.connect(config: mqttConfig)
        }
    }

    private func loadPersistedChannelConfigs() {
        if let data = UserDefaults.standard.data(forKey: "bf.relayConfig"),
           let cfg = try? JSONDecoder().decode(RelayConfig.self, from: data) {
            relayConfig = cfg
        }
        if let data = UserDefaults.standard.data(forKey: "bf.mqttConfig"),
           let cfg = try? JSONDecoder().decode(MQTTConfig.self, from: data) {
            mqttConfig = cfg
        }
    }

    private func bindChannel1Callbacks() {
        lanServer.onStatusChanged = { [weak self] running, port, url in
            Task { @MainActor in
                self?.lanRunning = running
                if port > 0 { self?.lanPort = port }
                self?.lanURLText = url
            }
        }
        lanServer.onLog = { [weak self] dir, tag, msg, hex in
            Task { @MainActor in
                self?.appendLog(dir, tag, msg, hex)
            }
        }
        lanServer.healthProvider = { [weak self] in
            guard let self else {
                return LANHealthSnapshot(status: "ok", deviceName: "BleForge", activeProfileID: "", revision: "", bleConnected: false, port: 0)
            }
            var snapshot: LANHealthSnapshot!
            let sem = DispatchSemaphore(value: 0)
            Task { @MainActor in
                snapshot = LANHealthSnapshot(
                    status: "ok",
                    deviceName: UIDevice.current.name,
                    activeProfileID: self.activePackage.manifest.id,
                    revision: self.activePackage.revision,
                    bleConnected: self.connectionState.isConnected,
                    port: self.lanPort
                )
                sem.signal()
            }
            sem.wait()
            return snapshot
        }
        lanServer.onReceivePackage = { [weak self] pkg in
            guard let self else {
                return .failure(NSError(domain: "BleForge", code: -1))
            }
            var result: Result<HotReloadEvent, Error> = .failure(NSError(domain: "BleForge", code: -1))
            let sem = DispatchSemaphore(value: 0)
            Task { @MainActor in
                result = self.applyHotReload(pkg)
                sem.signal()
            }
            sem.wait()
            return result
        }

        relayClient.onStatusChanged = { [weak self] connected, text in
            Task { @MainActor in
                self?.relayConnected = connected
                self?.relayStatusText = text
            }
        }
        relayClient.onPackageReceived = { [weak self] pkg in
            Task { @MainActor in
                self?.applyHotReload(pkg)
            }
        }
        relayClient.onLog = { [weak self] dir, tag, msg, hex in
            Task { @MainActor in
                self?.appendLog(dir, tag, msg, hex)
            }
        }

        mqttClient.onStatusChanged = { [weak self] connected, text in
            Task { @MainActor in
                self?.mqttConnected = connected
                self?.mqttStatusText = text
            }
        }
        mqttClient.onPackageReceived = { [weak self] pkg in
            Task { @MainActor in
                self?.applyHotReload(pkg)
            }
        }
        mqttClient.onLog = { [weak self] dir, tag, msg, hex in
            Task { @MainActor in
                self?.appendLog(dir, tag, msg, hex)
            }
        }
    }

    // MARK: - Transport Switching & BLE Operations

    public func switchTransportMode(to mode: TransportMode) {
        guard mode != transportMode else { return }
        activeTransport.stopScan()
        activeTransport.disconnect()
        discoveredDevices = []
        discoveredServices = []
        connectionState = .disconnected
        isScanning = false
        transportMode = mode
        appendLog(.system, "BLE", "已切换到 \(mode.rawValue)")
        if mode == .mock {
            startScan()
        }
    }

    public func startScan() {
        activeTransport.startScan(serviceUUIDs: nil)
        isScanning = true
    }

    public func stopScan() {
        activeTransport.stopScan()
        isScanning = false
    }

    public func connect(device: BLEDeviceSummary) {
        activeTransport.connect(deviceID: device.id)
    }

    public func disconnect() {
        activeTransport.disconnect()
    }

    public func writeRaw(serviceUUID: String?, characteristicUUID: String, data: Data, mode: BLEWriteMode = .withResponse) {
        do {
            try activeTransport.write(serviceUUID: serviceUUID, characteristicUUID: characteristicUUID, data: data, mode: mode)
        } catch {
            appendLog(.error, "BLE", error.localizedDescription)
        }
    }

    public func readRaw(serviceUUID: String?, characteristicUUID: String) {
        do {
            try activeTransport.read(serviceUUID: serviceUUID, characteristicUUID: characteristicUUID)
        } catch {
            appendLog(.error, "BLE", error.localizedDescription)
        }
    }

    public func toggleNotifyRaw(serviceUUID: String?, characteristicUUID: String, enabled: Bool) {
        do {
            try activeTransport.setNotify(serviceUUID: serviceUUID, characteristicUUID: characteristicUUID, enabled: enabled)
            appendLog(.system, "GATT", "\(enabled ? "开启" : "关闭") Notify: \(characteristicUUID)")
        } catch {
            appendLog(.error, "GATT", error.localizedDescription)
        }
    }

    // MARK: - Atomic Hot Reload (Preserves BLE Connection)

    @discardableResult
    public func applyHotReload(_ package: ProfilePackage, silentBanner: Bool = false, persist: Bool = true) -> Result<HotReloadEvent, Error> {
        let result = runtime.hotSwap(package: package)
        switch result {
        case .success(let event):
            let previousID = activePackage.manifest.id
            activePackage = package
            upsertProfileInMemory(package)
            if persist && package.source != .builtin {
                try? store.save(package)
            }

            if previousID != package.manifest.id {
                telemetryValues.removeAll()
                chartSeries.removeAll()
                selectedPageID = package.manifest.pages.first?.id ?? ""
            } else if !package.manifest.pages.contains(where: { $0.id == selectedPageID }) {
                selectedPageID = package.manifest.pages.first?.id ?? ""
            }

            reloadEvents.insert(event, at: 0)
            if reloadEvents.count > 50 { reloadEvents.removeLast() }
            if !silentBanner {
                activeBanner = event
            }
            appendLog(.system, "RELOAD", "已热加载 [\(package.manifest.name)] rev=\(package.revision) (来源: \(package.source.displayName))")

            if connectionState.isConnected {
                subscribeProfileNotifyEndpoints()
            }
            return .success(event)

        case .failure(let error):
            let failedEvent = HotReloadEvent(
                source: package.source,
                profileID: package.manifest.id,
                revision: package.revision,
                succeeded: false,
                errorMessage: error.localizedDescription
            )
            reloadEvents.insert(failedEvent, at: 0)
            if reloadEvents.count > 50 { reloadEvents.removeLast() }
            activeBanner = failedEvent
            appendLog(.error, "RELOAD", "热加载失败（已保留旧版本继续运行）: \(error.localizedDescription)")
            return .failure(error)
        }
    }

    public func dismissBanner() {
        activeBanner = nil
    }

    public func clearLogs() {
        logs.removeAll()
    }

    public func clearCharts() {
        chartSeries.removeAll()
    }

    // MARK: - Widget Dispatch

    public func triggerWidget(_ widget: WidgetSpec, value: AnyValue) {
        if let bindKey = widget.bindKey, !bindKey.isEmpty {
            telemetryValues[bindKey] = value
        }

        // 1. Script-backed encode if action is configured and runtime has a script
        if let action = widget.action, !action.isEmpty, activePackage.manifest.runtime != .none {
            do {
                if let encoded = try runtime.encode(action: action, value: value, state: telemetryValues) {
                    for line in encoded.logs {
                        appendLog(.script, activePackage.manifest.runtime.rawValue.uppercased(), line)
                    }
                    let targetAlias = encoded.target ?? widget.target
                    sendToAlias(targetAlias, bytes: encoded.bytes)
                    return
                }
            } catch {
                appendLog(.error, "SCRIPT", error.localizedDescription)
                return
            }
        }

        // 2. Zero-script fallback (payloadHex / payloadUtf8 / input string)
        if let hex = widget.payloadHex, !hex.isEmpty {
            let bytes = ProtocolCryptoHelper.fromHex(hex)
            sendToAlias(widget.target, bytes: bytes)
        } else if let utf8 = widget.payloadUtf8, !utf8.isEmpty {
            sendToAlias(widget.target, bytes: Array(utf8.utf8))
        } else if case .string(let text) = value {
            let bytes: [UInt8]
            if widget.inputMode == .hex {
                bytes = ProtocolCryptoHelper.fromHex(text)
            } else {
                bytes = Array(text.utf8)
            }
            if !bytes.isEmpty {
                sendToAlias(widget.target, bytes: bytes)
            }
        }
    }

    private func sendToAlias(_ alias: String?, bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        guard let alias, let endpoint = activePackage.manifest.gatt[alias] else {
            appendLog(.error, "GATT", "未找到目标端点别名: \(alias ?? "nil")")
            return
        }
        guard connectionState.isConnected else {
            appendLog(.error, "BLE", "设备未连接，已生成帧但未发送", ProtocolCryptoHelper.toHex(bytes))
            return
        }
        writeRaw(
            serviceUUID: endpoint.service,
            characteristicUUID: endpoint.characteristic,
            data: Data(bytes),
            mode: endpoint.writeType ?? .withoutResponse
        )
    }

    private func subscribeProfileNotifyEndpoints() {
        for (alias, endpoint) in activePackage.manifest.gatt where endpoint.notify == true {
            do {
                try activeTransport.setNotify(
                    serviceUUID: endpoint.service,
                    characteristicUUID: endpoint.characteristic,
                    enabled: true
                )
                appendLog(.system, "GATT", "自动订阅端点 [\(alias)] Notify")
            } catch {
                // Service may not belong to current peripheral; log quietly
                appendLog(.system, "GATT", "跳过订阅 [\(alias)]: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - BLE Callbacks

    private func bindTransportCallbacks(_ transport: BLETransport) {
        transport.onBluetoothStateChanged = { [weak self, weak transport] status in
            Task { @MainActor in
                guard let self, self.activeTransport === transport else { return }
                self.bluetoothStatusText = status
            }
        }

        transport.onDevicesUpdated = { [weak self, weak transport] devices in
            Task { @MainActor in
                guard let self, self.activeTransport === transport else { return }
                self.discoveredDevices = devices
            }
        }

        transport.onConnectionStateChanged = { [weak self, weak transport] state in
            Task { @MainActor in
                guard let self, self.activeTransport === transport else { return }
                self.connectionState = state
                if !state.isConnected {
                    self.discoveredServices = []
                    self.selfDescribingLoader.cancel()
                    self.selfDescribingProgress = .idle
                }
            }
        }

        transport.onServicesDiscovered = { [weak self, weak transport] services in
            Task { @MainActor in
                guard let self, self.activeTransport === transport else { return }
                let hadServices = !self.discoveredServices.isEmpty
                self.discoveredServices = services
                if !hadServices && !services.isEmpty {
                    self.subscribeProfileNotifyEndpoints()
                    if self.autoFetchSelfDescribing && self.connectedSupportsSelfDescribing {
                        self.triggerSelfDescribingFetch()
                    }
                }
            }
        }

        transport.onCharacteristicUpdated = { [weak self, weak transport] svcUUID, chUUID, data in
            Task { @MainActor in
                guard let self, self.activeTransport === transport else { return }
                self.handleIncomingCharacteristic(serviceUUID: svcUUID, characteristicUUID: chUUID, data: data)
            }
        }

        transport.onLog = { [weak self, weak transport] dir, tag, msg, hex in
            Task { @MainActor in
                guard let self, self.activeTransport === transport else { return }
                self.appendLog(dir, tag, msg, hex)
            }
        }
    }

    private func handleIncomingCharacteristic(serviceUUID: String, characteristicUUID: String, data: Data) {
        // Intercept Channel 2 Self-Describing packets before profile script decoding
        if selfDescribingLoader.handleCharacteristicUpdate(serviceUUID: serviceUUID, characteristicUUID: characteristicUUID, data: data) {
            return
        }

        let bytes = Array(data)
        let alias = activePackage.manifest.gatt.first(where: {
            $0.value.characteristic.caseInsensitiveCompare(characteristicUUID) == .orderedSame
        })?.key ?? characteristicUUID

        // Always record raw RX unless high-frequency telemetry (keep console clean yet inspectable)
        if activePackage.manifest.runtime == .none {
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines)
            appendLog(.rx, alias, text ?? "\(bytes.count) B", ProtocolCryptoHelper.toHex(bytes))
            return
        }

        do {
            let decoded = try runtime.decode(alias: alias, bytes: bytes, state: telemetryValues)
            for line in decoded.logs {
                appendLog(.script, activePackage.manifest.runtime.rawValue.uppercased(), line)
            }
            if !decoded.values.isEmpty {
                let now = Date()
                for (k, v) in decoded.values {
                    telemetryValues[k] = v
                    if let num = v.doubleValue {
                        var list = chartSeries[k] ?? []
                        list.append(ChartSample(timestamp: now, value: num))
                        if list.count > maxChartPoints {
                            list.removeFirst(list.count - maxChartPoints)
                        }
                        chartSeries[k] = list
                    }
                }
            }
        } catch {
            appendLog(.error, "DECODE", error.localizedDescription, ProtocolCryptoHelper.toHex(bytes))
        }
    }

    public func upsertProfileInMemory(_ package: ProfilePackage) {
        if let idx = profiles.firstIndex(where: { $0.manifest.id == package.manifest.id }) {
            profiles[idx] = package
        } else {
            profiles.insert(package, at: 0)
        }
    }

    public func appendLog(_ direction: LogDirection, _ tag: String, _ message: String, _ hex: String? = nil) {
        logs.insert(
            ConsoleLogEntry(direction: direction, tag: tag, message: message, hexPayload: hex),
            at: 0
        )
        if logs.count > maxLogEntries {
            logs.removeLast(logs.count - maxLogEntries)
        }
    }
}
