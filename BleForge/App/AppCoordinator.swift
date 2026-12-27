import Combine
import Foundation
import SwiftUI

public enum TransportMode: String, CaseIterable, Identifiable {
    case coreBluetooth = "CoreBluetooth"
    case mock = "Simulator"

    public var id: String { rawValue }

    public var localizedName: String {
        switch self {
        case .coreBluetooth: return L10n.bi("真实蓝牙 (BLE)", "Real BLE")
        case .mock: return L10n.bi("虚拟硬件仿真", "Hardware Sim")
        }
    }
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
    public private(set) var activeRig: CustomRigSpec?
    public private(set) var activeJointSpecs: [JointAxisSpec] = []
    public private(set) var sceneGeneration = UUID()
    private var linearIDs: Set<String> = []
    @Published public var selectedPageID: String = ""
    @Published public var telemetryValues: [String: AnyValue] = [:]
    @Published public var liveJointAngles: [String: Double] = [:]
    @Published public var chartSeries: [String: [ChartSample]] = [:]
    private var lastJointBLESendAt: [String: Date] = [:]
    @Published public var logs: [ConsoleLogEntry] = []
    @Published public var reloadEvents: [HotReloadEvent] = []
    @Published public var activeBanner: HotReloadEvent?

    // Channel 1: LAN / Relay / MQTT / WS Bridge State
    @Published public var lanRunning: Bool = false
    @Published public var lanPort: UInt16 = 8765
    @Published public var lanURLText: String = "未启动"
    @Published public var wsClientCount: Int = 0
    @Published public var wsBridgeEnabled: Bool = AppPreferences.shared.wsBridgeEnabled {
        didSet { AppPreferences.shared.wsBridgeEnabled = wsBridgeEnabled }
    }
    public var wsURLText: String {
        guard lanRunning else { return "服务未启动" }
        return lanURLText.replacingOccurrences(of: "http://", with: "ws://") + "/api/v1/ws"
    }

    // Packet Sniffer / Raw Stream Monitor
    @Published public var packetRecords: [BLEPacketRecord] = []
    @Published public var isCapturePaused: Bool = false
    private var packetSequence: Int = 0
    private let maxPacketRecords = 600

    // 30fps Telemetry Coalescing Buffer (keeps 100Hz+ BLE streams butter-smooth)
    private var pendingTelemetry: [String: AnyValue] = [:]
    private var pendingChartPoints: [String: [ChartSample]] = [:]
    private var flushTimer: Timer?

    @Published public var relayConfig: RelayConfig = RelayConfig()
    @Published public var relayConnected: Bool = false
    @Published public var relayStatusText: String = L10n.bi("未连接", "Standby")

    @Published public var mqttConfig: MQTTConfig = MQTTConfig()
    @Published public var mqttConnected: Bool = false
    @Published public var mqttStatusText: String = L10n.bi("未连接", "Standby")

    // Wi-Fi Direct Hardware Transport State (UDP / TCP / PX4 MAVLink UDP / ROSBridge WS)
    @Published public var wifiConfig: WiFiTransportConfig = WiFiTransportConfig()
    @Published public var wifiConnectionState: WiFiConnectionState = .disconnected
    @Published public var wifiRxPackets: Int = 0
    @Published public var wifiTxPackets: Int = 0

    // Channel 2: Hardware BLE Self-Describing State
    @Published public var selfDescribingProgress: SelfDescribingProgress = .idle
    @Published public var autoFetchSelfDescribing: Bool = AppPreferences.shared.autoFetchSelfDescribing {
        didSet { AppPreferences.shared.autoFetchSelfDescribing = autoFetchSelfDescribing }
    }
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
    private let mavlinkUDPTransport = MAVLinkUDPTransport()
    private let rawUDPTransport = RawSocketTransport(kind: .rawUDP)
    private let rawTCPTransport = RawSocketTransport(kind: .rawTCP)
    private let rosBridgeTransport = ROSBridgeWebSocketTransport()
    private var activeWiFiTransport: WiFiTransportProtocol?
    private let wifiConfigKey = "eu.w0x7ce.twindeck.wifi_config"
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
        // On a fresh install, open directly into the flagship UR10e 6-DOF 3D digital twin for instant visual delight
        let initial = saved.first(where: {
            (try? $0.validateRig()) != nil && (try? ManifestValidator.validate($0.manifest)) != nil &&
            !($0.revision.hasPrefix("hf-") && $0.urdf == nil)
        })
            ?? merged.first(where: { $0.manifest.id == "eu.w0x7ce.nvidia.ur10-arm" })
            ?? merged[0]
        self.activePackage = initial
        self.selectedPageID = initial.manifest.pages.first?.id ?? ""

        bindTransportCallbacks(realTransport)
        bindTransportCallbacks(mockTransport)
        bindWiFiTransportCallbacks()
        bindChannel1Callbacks()
        bindChannel2Callbacks()
        bindChannel3Callbacks()
        loadPersistedChannelConfigs()
        loadWiFiConfig()

        _ = applyHotReload(initial, silentBanner: true, persist: false)
        startTelemetryFlushTimer()
        startLANServer()
        store.probeICloudAndStartMonitor()

        if transportMode == .mock {
            startScan()
        }
    }

    deinit {
        flushTimer?.invalidate()
    }

    private func startTelemetryFlushTimer() {
        flushTimer?.invalidate()
        flushTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.flushBufferedTelemetry()
            }
        }
    }

    private func flushBufferedTelemetry() {
        guard !pendingTelemetry.isEmpty || !pendingChartPoints.isEmpty else { return }
        for (k, v) in pendingTelemetry {
            telemetryValues[k] = v
        }
        pendingTelemetry.removeAll(keepingCapacity: true)

        for (k, samples) in pendingChartPoints {
            var list = chartSeries[k] ?? []
            list.append(contentsOf: samples)
            if list.count > maxChartPoints {
                list.removeFirst(list.count - maxChartPoints)
            }
            chartSeries[k] = list
        }
        pendingChartPoints.removeAll(keepingCapacity: true)
    }

    public func clearPacketRecords() {
        packetRecords.removeAll()
        packetSequence = 0
    }

    public func exportCaptureURL() -> URL? {
        try? BLEPacketRecord.exportJSONL(packetRecords)
    }

    private func recordPacket(
        direction: PacketDirection,
        serviceUUID: String,
        characteristicUUID: String,
        alias: String,
        bytes: [UInt8],
        decodedSummary: String? = nil
    ) {
        guard !isCapturePaused else { return }
        packetSequence += 1
        let rec = BLEPacketRecord(
            sequence: packetSequence,
            direction: direction,
            serviceUUID: serviceUUID,
            characteristicUUID: characteristicUUID,
            alias: alias,
            bytes: bytes,
            decodedSummary: decodedSummary
        )
        packetRecords.insert(rec, at: 0)
        if packetRecords.count > maxPacketRecords {
            packetRecords.removeLast(packetRecords.count - maxPacketRecords)
        }
    }

    // MARK: - Channel 3 (.tdpkg / .blepkg / .urdf / AirDrop / Files / iCloud)

    public func importPackageFile(url: URL) throws {
        let ext = url.pathExtension.lowercased()
        if ext == "urdf" || ext == "xml" {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let xml = try String(contentsOf: url, encoding: .utf8)
            let rig = try URDFParser.parse(xmlString: xml)
            let autoJoints = rig.autoJointAxisSpecs()
            let cleanID = rig.name.lowercased().replacingOccurrences(of: " ", with: "-")
            var widgets: [WidgetSpec] = []
            if !autoJoints.isEmpty {
                widgets.append(
                    WidgetSpec(
                        id: "urdf_joints",
                        type: .jointGroup,
                        title: "\(rig.name) 关节示教",
                        span: 2,
                        action: "set_joint",
                        target: "tx",
                        joints: autoJoints
                    )
                )
            }
            if rig.vehicleControl == true || widgets.isEmpty {
                widgets.append(
                    WidgetSpec(id: "urdf_joy", type: .joystick, title: "运动控制", span: 2, action: "cmd_vel_xy", target: "tx", xLabel: "X", yLabel: "Y")
                )
            }
            let manifest = ProfileManifest(
                schemaVersion: 1,
                id: "eu.w0x7ce.urdf.\(cleanID).\(Int(Date().timeIntervalSince1970) % 10000)",
                name: "URDF · \(rig.name)",
                version: "1.0.0",
                category: DynamicRigTemplates.dynamicCategory,
                model3D: .custom,
                description: "从外部 URDF 文件动态解析加载（\(rig.links.count) 连杆 · \(autoJoints.count) 可控关节）",
                runtime: .lua,
                gatt: [
                    "tx": GATTEndpoint(service: "FFE0", characteristic: "FFE1", writeType: .withoutResponse),
                    "rx": GATTEndpoint(service: "FFE0", characteristic: "FFE2", notify: true)
                ],
                pages: [DashboardPage(id: "urdf_main", title: "URDF 示教", icon: "cube.transparent.fill", widgets: widgets)]
            )
            let lua = """
            function encode(action, value, state)
              if action == "set_joint" and type(value) == "table" then
                local v = math.floor((value.value or 0) * 100)
                return { target = "tx", bytes = { 0xAA, 0x30, (v >> 8) & 0xFF, v & 0xFF } }
              end
              return nil
            end
            function decode(alias, bytes, state) return {} end
            """
            let pkg = ProfilePackage(manifest: manifest, script: lua, urdf: xml, source: .file)
            try store.save(pkg)
            _ = applyHotReload(pkg, silentBanner: false, persist: false)
            return
        }

        let pkg = try store.importFile(at: url)
        _ = applyHotReload(pkg, silentBanner: false, persist: false)
    }

    /// Compression of CAD assets should not block the main thread.
    public func installHubPackage(_ package: ProfilePackage) async throws {
        let store = self.store
        try await Task.detached(priority: .utility) {
            try store.save(package)
        }.value
        upsertProfileInMemory(package)
    }

    /// Saves a downloaded Robot Model Hub package into persistent offline cache and registers it in `profiles`.
    public func saveAndRegisterHubPackage(_ pkg: ProfilePackage) throws {
        try store.save(pkg)
        if let idx = profiles.firstIndex(where: { $0.manifest.id == pkg.manifest.id }) {
            profiles[idx] = pkg
        } else {
            profiles.insert(pkg, at: 0)
        }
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

    public func clearHubDownloadedCache() -> Int {
        let targets = profiles.filter { $0.manifest.id.hasPrefix("eu.w0x7ce.hub.") }
        for pkg in targets {
            deleteProfile(pkg)
        }
        RobotModelHub.shared.syncOfflineStates(from: profiles)
        return targets.count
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
        lanServer.onWSClientCountChanged = { [weak self] count in
            Task { @MainActor in
                self?.wsClientCount = count
            }
        }
        lanServer.welcomeSnapshotProvider = { [weak self] in
            guard let self else { return WSBridgeEventEnvelope(type: "welcome") }
            var snap: WSBridgeEventEnvelope!
            let sem = DispatchSemaphore(value: 0)
            Task { @MainActor in
                snap = self.makeStatusEnvelope(type: "welcome")
                sem.signal()
            }
            sem.wait()
            return snap
        }
        lanServer.onWSCommand = { [weak self] cmd, reply in
            Task { @MainActor in
                guard let self else {
                    reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "AppCoordinator unavailable"))
                    return
                }
                self.handleWSBridgeCommand(cmd, reply: reply)
            }
        }
        lanServer.onLog = { [weak self] dir, tag, msg, hex in
            Task { @MainActor in
                self?.appendLog(dir, tag, msg, hex)
            }
        }
        lanServer.healthProvider = { [weak self] in
            guard let self else {
                return LANHealthSnapshot(status: "ok", deviceName: "TwinDeck", activeProfileID: "", revision: "", bleConnected: false, port: 0)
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
                    port: self.lanPort,
                    wsClients: self.wsClientCount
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

    // MARK: - Wi-Fi Direct Hardware Transport (UDP / TCP / PX4 MAVLink / ROSBridge WS)

    public var isAnyHardwareConnected: Bool {
        connectionState.isConnected || wifiConnectionState.isConnected
    }

    public func connectWiFi() {
        disconnectWiFi()
        saveWiFiConfig()
        let transport: WiFiTransportProtocol
        switch wifiConfig.kind {
        case .mavlinkUDP: transport = mavlinkUDPTransport
        case .rawUDP: transport = rawUDPTransport
        case .rawTCP: transport = rawTCPTransport
        case .rosBridgeWS: transport = rosBridgeTransport
        }
        activeWiFiTransport = transport
        transport.connect(config: wifiConfig)
    }

    public func disconnectWiFi() {
        activeWiFiTransport?.disconnect()
        activeWiFiTransport = nil
        wifiConnectionState = .disconnected
    }

    public func sendRawWiFi(_ data: Data) {
        guard wifiConnectionState.isConnected, let t = activeWiFiTransport else { return }
        t.send(data)
        wifiTxPackets += 1
    }

    public func sendJointStateOverWiFi(_ jointsDeg: [String: Double]) {
        guard wifiConnectionState.isConnected else { return }
        if wifiConfig.kind == .rosBridgeWS {
            rosBridgeTransport.publishJointState(jointsDeg, linearIDs: linearIDs)
            wifiTxPackets += 1
        }
    }

    public func publishTrajectoryOverWiFi(_ trajectory: PlannedTrajectory) {
        guard wifiConnectionState.isConnected else { return }
        if wifiConfig.kind == .rosBridgeWS {
            rosBridgeTransport.publishTrajectory(trajectory, linearIDs: linearIDs)
            wifiTxPackets += 1
        }
    }

    public func sendTwistOverWiFi(linearX: Double, linearY: Double = 0, linearZ: Double = 0, angularZ: Double = 0) {
        guard wifiConnectionState.isConnected else { return }
        if wifiConfig.kind == .rosBridgeWS {
            rosBridgeTransport.publishTwist(linearX: linearX, linearY: linearY, linearZ: linearZ, angularZ: angularZ)
            wifiTxPackets += 1
        }
    }

    public func saveWiFiConfig() {
        if let data = try? JSONEncoder().encode(wifiConfig) {
            UserDefaults.standard.set(data, forKey: wifiConfigKey)
        }
    }

    private func loadWiFiConfig() {
        guard let data = UserDefaults.standard.data(forKey: wifiConfigKey),
              let saved = try? JSONDecoder().decode(WiFiTransportConfig.self, from: data) else { return }
        wifiConfig = saved
    }

    private func bindWiFiTransportCallbacks() {
        let all: [WiFiTransportProtocol] = [mavlinkUDPTransport, rawUDPTransport, rawTCPTransport, rosBridgeTransport]
        for t in all {
            t.onStateChanged = { [weak self, weak t] state in
                Task { @MainActor in
                    guard let self, self.activeWiFiTransport === t else { return }
                    self.wifiConnectionState = state
                }
            }
            t.onDataReceived = { [weak self, weak t] _ in
                Task { @MainActor in
                    guard let self, self.activeWiFiTransport === t else { return }
                    self.wifiRxPackets += 1
                }
            }
            t.onTelemetryDecoded = { [weak self, weak t] values in
                Task { @MainActor in
                    guard let self, self.activeWiFiTransport === t else { return }
                    let now = Date()
                    for (k, v) in values {
                        self.pendingTelemetry[k] = v
                        if let num = v.doubleValue {
                            var list = self.pendingChartPoints[k] ?? []
                            list.append(ChartSample(timestamp: now, value: num))
                            self.pendingChartPoints[k] = list
                        }
                    }
                }
            }
            t.onJointStatesReceived = { [weak self, weak t] jointMap in
                Task { @MainActor in
                    guard let self, self.activeWiFiTransport === t else { return }
                    var frame = self.liveJointAngles
                    for spec in self.activeJointSpecs {
                        guard let deg = jointMap[spec.id], deg.isFinite else { continue }
                        let value = self.linearIDs.contains(spec.id) ? deg * .pi / 180 : deg
                        frame[spec.id] = value
                        self.pendingTelemetry[spec.bindKey ?? spec.id] = .double(value)
                    }
                    self.liveJointAngles = frame
                }
            }
            t.onLog = { [weak self, weak t] dir, tag, msg, hex in
                Task { @MainActor in
                    guard let self, self.activeWiFiTransport === t else { return }
                    self.appendLog(dir, tag, msg, hex)
                }
            }
        }
    }

    public func writeRaw(serviceUUID: String?, characteristicUUID: String, data: Data, mode: BLEWriteMode = .withResponse, fromWS: Bool = false) {
        do {
            try activeTransport.write(serviceUUID: serviceUUID, characteristicUUID: characteristicUUID, data: data, mode: mode)
            let bytes = Array(data)
            let alias = activePackage.manifest.gatt.first(where: {
                $0.value.characteristic.caseInsensitiveCompare(characteristicUUID) == .orderedSame
            })?.key ?? characteristicUUID
            recordPacket(
                direction: fromWS ? .wsIn : .tx,
                serviceUUID: serviceUUID ?? "",
                characteristicUUID: characteristicUUID,
                alias: alias,
                bytes: bytes
            )
            if wsBridgeEnabled {
                lanServer.broadcastWSEvent(WSBridgeEventEnvelope(
                    type: "ble_tx",
                    service: serviceUUID,
                    characteristic: characteristicUUID,
                    alias: alias,
                    hex: ProtocolCryptoHelper.toHex(bytes),
                    utf8: BLEPacketRecord.printableASCII(bytes),
                    base64: data.base64EncodedString(),
                    length: bytes.count
                ))
            }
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
            let rig = package.resolvedCustomRig()
            let specs = package.effectiveJointSpecs()
            let changed = previousID != package.manifest.id || rig != activeRig || specs != activeJointSpecs ||
                package.manifest.model3D != activePackage.manifest.model3D || package.assets != activePackage.assets
            activeRig = rig
            activeJointSpecs = specs
            linearIDs = Set(specs.filter { $0.unit == "m" }.map(\.id))
            if changed { sceneGeneration = UUID() }
            activePackage = package
            upsertProfileInMemory(package)
            if persist && package.source != .builtin {
                try? store.save(package)
            }

            if changed {
                lastJointBLESendAt.removeAll()
                pendingTelemetry.removeAll(keepingCapacity: true)
                pendingChartPoints.removeAll(keepingCapacity: true)
                telemetryValues.removeAll()
                liveJointAngles.removeAll()
                chartSeries.removeAll()
                selectedPageID = package.manifest.pages.first?.id ?? ""
                for j in specs {
                    let lo = min(j.min, j.max)
                    let hi = max(j.min, j.max)
                    let def = j.defaultValue ?? 0
                    liveJointAngles[j.id] = def.isFinite ? max(lo, min(hi, def)) : lo
                }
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
            if wsBridgeEnabled {
                lanServer.broadcastWSEvent(WSBridgeEventEnvelope(
                    type: "profile_reloaded",
                    detail: package.source.rawValue,
                    profileId: package.manifest.id,
                    profileName: package.manifest.name,
                    revision: package.revision
                ))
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

    public func setVehicleAttitudeLive(
        pitchDeg: Double? = nil,
        rollDeg: Double? = nil,
        yawDeg: Double? = nil,
        altitudeM: Double? = nil,
        groundspeed: Double? = nil,
        vtolState: String? = nil,
        sendRC: Bool = false
    ) {
        let now = Date()
        if let p = pitchDeg {
            telemetryValues["pitch"] = .double(p)
            appendChartSampleImmediate(key: "pitch", value: p, at: now)
        }
        if let r = rollDeg {
            telemetryValues["roll"] = .double(r)
            appendChartSampleImmediate(key: "roll", value: r, at: now)
        }
        if let y = yawDeg {
            let normY = ((y.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
            telemetryValues["yaw"] = .double(normY)
        }
        if let a = altitudeM {
            telemetryValues["altitude"] = .double(a)
            appendChartSampleImmediate(key: "altitude", value: a, at: now)
        }
        if let gs = groundspeed {
            telemetryValues["groundspeed"] = .double(gs)
        }
        if let vs = vtolState {
            telemetryValues["vtolState"] = .string(vs)
            if connectionState.isConnected {
                let w = WidgetSpec(id: "sim_vtol", type: .modePicker, title: "VTOL", action: "px4_vtol_transition", target: "tx")
                triggerWidget(w, value: .string(vs))
            }
        }

        if sendRC && connectionState.isConnected {
            let last = lastJointBLESendAt["__vehicle_rc"] ?? .distantPast
            if now.timeIntervalSince(last) >= AppPreferences.shared.bleCommandMinInterval {
                lastJointBLESendAt["__vehicle_rc"] = now
                let pitchNorm = max(-1.0, min(1.0, (telemetryValues["pitch"]?.doubleValue ?? 0) / 30.0))
                let rollNorm = max(-1.0, min(1.0, (telemetryValues["roll"]?.doubleValue ?? 0) / 30.0))
                let w = WidgetSpec(id: "sim_rc_r", type: .joystick, title: "3D RC", action: "rc_right", target: "tx")
                triggerWidget(w, value: .object(["x": .double(rollNorm), "y": .double(pitchNorm)]))
            }
        }
    }

    private func appendChartSampleImmediate(key: String, value: Double, at date: Date) {
        var list = chartSeries[key] ?? []
        list.append(ChartSample(timestamp: date, value: value))
        if list.count > maxChartPoints {
            list.removeFirst(list.count - maxChartPoints)
        }
        chartSeries[key] = list
    }

    private func applyLocalVehicleSimulation(action: String?, value: AnyValue) {
        guard let action else { return }
        switch action {
        case "px4_arm", "set_armed":
            let on = (action == "px4_arm") ? true : (value.boolValue ?? true)
            telemetryValues["armed"] = .bool(on)
            if telemetryValues["battery"] == nil { telemetryValues["battery"] = .double(22.6) }
        case "px4_disarm", "estop":
            telemetryValues["armed"] = .bool(false)
            setVehicleAttitudeLive(pitchDeg: 0, rollDeg: 0, altitudeM: 0, groundspeed: 0)
        case "px4_takeoff":
            telemetryValues["armed"] = .bool(true)
            setVehicleAttitudeLive(altitudeM: 5.0)
        case "px4_land":
            setVehicleAttitudeLive(pitchDeg: 0, rollDeg: 0, altitudeM: 0.0, groundspeed: 0.0)
        case "px4_mode":
            if case .string(let m) = value {
                telemetryValues["flightMode"] = .string(m)
            }
        case "px4_vtol_transition":
            if case .string(let s) = value {
                telemetryValues["vtolState"] = .string(s)
            }
        case "rc_left":
            if case .object(let obj) = value {
                let yawStick = obj["x"]?.doubleValue ?? 0
                let thrStick = obj["y"]?.doubleValue ?? 0
                let curYaw = telemetryValues["yaw"]?.doubleValue ?? 0
                let alt = max(0, (thrStick + 1.0) * 6.0)
                setVehicleAttitudeLive(yawDeg: curYaw + yawStick * 10.0, altitudeM: alt)
            }
        case "rc_right", "cmd_vel_xy", "vel_xy", "dog_vel":
            if case .object(let obj) = value {
                let x = obj["x"]?.doubleValue ?? 0
                let y = obj["y"]?.doubleValue ?? 0
                let curYaw = telemetryValues["yaw"]?.doubleValue ?? 0
                let isSurface = activePackage.manifest.model3D == .rover || activePackage.manifest.model3D == .usv
                if isSurface {
                    setVehicleAttitudeLive(pitchDeg: y * 4.0, rollDeg: -x * 6.0, yawDeg: curYaw + x * 8.0, groundspeed: abs(y) * 5.0)
                } else {
                    setVehicleAttitudeLive(pitchDeg: y * 28.0, rollDeg: x * 28.0, groundspeed: hypot(x, y) * 12.0)
                }
            }
        case "cmd_vel_wz", "yaw_height", "dog_att":
            if case .object(let obj) = value {
                let x = obj["x"]?.doubleValue ?? 0
                let y = obj["y"]?.doubleValue ?? 0
                let curYaw = telemetryValues["yaw"]?.doubleValue ?? 0
                setVehicleAttitudeLive(pitchDeg: y * 18.0, yawDeg: curYaw + x * 10.0)
            }
        case "drive":
            if case .string(let d) = value {
                switch d {
                case "up": setVehicleAttitudeLive(pitchDeg: 5, rollDeg: 0, groundspeed: 2.5)
                case "down": setVehicleAttitudeLive(pitchDeg: -5, rollDeg: 0, groundspeed: 2.0)
                case "left": setVehicleAttitudeLive(yawDeg: (telemetryValues["yaw"]?.doubleValue ?? 0) - 15, groundspeed: 1.5)
                case "right": setVehicleAttitudeLive(yawDeg: (telemetryValues["yaw"]?.doubleValue ?? 0) + 15, groundspeed: 1.5)
                default: setVehicleAttitudeLive(pitchDeg: 0, rollDeg: 0, groundspeed: 0)
                }
            }
        default:
            break
        }
    }

    // MARK: - Zero-Latency 60fps Joint & Slider Sync (Throttled BLE TX)

    public func setJointAngleLive(
        id: String,
        bindKey: String?,
        displayAngle: Double,
        hardwareAngle: Double? = nil,
        action: String,
        target: String,
        forceSend: Bool = false
    ) {
        setJointFrame([(id, bindKey, displayAngle, hardwareAngle ?? displayAngle)],
                      action: action, target: target, forceSend: forceSend)
    }

    /// Publish a complete pose once. Subscribers never receive a partially updated chain.
    public func setJointFrame(
        _ updates: [(id: String, bindKey: String?, display: Double, hardware: Double)],
        action: String, target: String, forceSend: Bool
    ) {
        guard !updates.isEmpty, updates.allSatisfy({ Float($0.display).isFinite && $0.hardware.isFinite }) else { return }
        var frame = liveJointAngles
        var state = telemetryValues
        for u in updates {
            frame[u.id] = u.display
            if let key = u.bindKey, !key.isEmpty { state[key] = .double(u.display) }
        }
        liveJointAngles = frame
        telemetryValues = state
        guard isAnyHardwareConnected else { return }
        let now = Date()
        var publish = false
        for u in updates {
            let last = lastJointBLESendAt[u.id] ?? .distantPast
            guard forceSend || now.timeIntervalSince(last) >= AppPreferences.shared.bleCommandMinInterval else { continue }
            lastJointBLESendAt[u.id] = now
            publish = true
            if connectionState.isConnected || wifiConfig.kind != .rosBridgeWS {
                let widget = WidgetSpec(id: "live_joint_\(u.id)", type: .jointGroup, title: u.id, action: action, target: target)
                triggerWidget(widget, value: .object(["joint": .string(u.id), "value": .double(u.hardware)]))
            }
        }
        if publish && wifiConnectionState.isConnected && wifiConfig.kind == .rosBridgeWS {
            sendJointStateOverWiFi(frame)
        }
    }

    // MARK: - Widget Dispatch

    public func triggerWidget(_ widget: WidgetSpec, value: AnyValue) {
        if let bindKey = widget.bindKey, !bindKey.isEmpty {
            telemetryValues[bindKey] = value
        }

        // Local 3D digital-twin simulation feedback when offline (so joysticks, modes, takeoff, VTOL animate 3D live)
        if !isAnyHardwareConnected {
            applyLocalVehicleSimulation(action: widget.action, value: value)
        }

        // Forward velocity joystick commands directly as ROS2 geometry_msgs/Twist when ROSBridge is connected
        if wifiConnectionState.isConnected && wifiConfig.kind == .rosBridgeWS,
           let action = widget.action,
           (action == "cmd_vel_xy" || action == "vel_xy" || action == "dog_vel"),
           case .object(let obj) = value {
            let x = obj["x"]?.doubleValue ?? 0
            let y = obj["y"]?.doubleValue ?? 0
            sendTwistOverWiFi(linearX: y, linearY: 0, linearZ: 0, angularZ: -x)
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

        // Forward raw bytes to Wi-Fi Direct UDP/TCP/MAVLink socket when connected
        if wifiConnectionState.isConnected && wifiConfig.kind != .rosBridgeWS {
            sendRawWiFi(Data(bytes))
        }

        guard let alias, let endpoint = activePackage.manifest.gatt[alias] else {
            if !wifiConnectionState.isConnected {
                appendLog(.error, "GATT", "未找到目标端点别名: \(alias ?? "nil")")
            }
            return
        }
        guard connectionState.isConnected else {
            if !wifiConnectionState.isConnected {
                appendLog(.error, "BLE", "设备未连接，已生成帧但未发送", ProtocolCryptoHelper.toHex(bytes))
            }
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
                if self.wsBridgeEnabled {
                    self.lanServer.broadcastWSEvent(WSBridgeEventEnvelope(type: "devices", devices: devices))
                }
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
                if self.wsBridgeEnabled {
                    self.lanServer.broadcastWSEvent(self.makeStatusEnvelope(type: "ble_state"))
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

        // Always record raw RX & forward to WebSocket bridge with zero delay
        var decodedValues: [String: AnyValue]?
        var summary: String?

        if activePackage.manifest.runtime == .none {
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines)
            appendLog(.rx, alias, text ?? "\(bytes.count) B", ProtocolCryptoHelper.toHex(bytes))
        } else {
            do {
                let decoded = try runtime.decode(alias: alias, bytes: bytes, state: telemetryValues)
                for line in decoded.logs {
                    appendLog(.script, activePackage.manifest.runtime.rawValue.uppercased(), line)
                }
                if !decoded.values.isEmpty {
                    decodedValues = decoded.values
                    summary = decoded.values
                        .sorted(by: { $0.key < $1.key })
                        .map { "\($0.key)=\($0.value.formatted(precision: 2))" }
                        .joined(separator: " ")
                    let now = Date()
                    for (k, v) in decoded.values {
                        pendingTelemetry[k] = v
                        if let num = v.doubleValue {
                            var list = pendingChartPoints[k] ?? []
                            list.append(ChartSample(timestamp: now, value: num))
                            pendingChartPoints[k] = list
                        }
                    }
                }
            } catch {
                appendLog(.error, "DECODE", error.localizedDescription, ProtocolCryptoHelper.toHex(bytes))
            }
        }

        recordPacket(
            direction: .rx,
            serviceUUID: serviceUUID,
            characteristicUUID: characteristicUUID,
            alias: alias,
            bytes: bytes,
            decodedSummary: summary
        )

        if wsBridgeEnabled {
            lanServer.broadcastWSEvent(WSBridgeEventEnvelope(
                type: "ble_rx",
                service: serviceUUID,
                characteristic: characteristicUUID,
                alias: alias,
                hex: ProtocolCryptoHelper.toHex(bytes),
                utf8: BLEPacketRecord.printableASCII(bytes),
                base64: data.base64EncodedString(),
                length: bytes.count,
                decoded: decodedValues
            ))
        }
    }

    // MARK: - Bidirectional WebSocket Bridge Command Handler

    public func makeStatusEnvelope(type: String, id: String? = nil) -> WSBridgeEventEnvelope {
        WSBridgeEventEnvelope(
            type: type,
            id: id,
            ok: true,
            deviceName: connectionState.connectedDevice?.name ?? UIDevice.current.name,
            bleConnected: connectionState.isConnected,
            mtu: activeTransport.negotiatedWriteMTU,
            profileId: activePackage.manifest.id,
            profileName: activePackage.manifest.name,
            revision: activePackage.revision,
            wsClients: wsClientCount,
            devices: discoveredDevices
        )
    }

    private func handleWSBridgeCommand(_ cmd: WSBridgeCommand, reply: @escaping (WSBridgeEventEnvelope) -> Void) {
        switch cmd.type.lowercased() {
        case "status", "ping":
            reply(makeStatusEnvelope(type: "status", id: cmd.id))

        case "scan":
            startScan()
            reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: true, detail: "started scan", devices: discoveredDevices))

        case "stop_scan":
            stopScan()
            reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: true, detail: "stopped scan"))

        case "connect":
            guard let idStr = cmd.deviceId, let uuid = UUID(uuidString: idStr) else {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "缺少合法的 deviceId (UUID)"))
                return
            }
            activeTransport.connect(deviceID: uuid)
            reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: true, detail: "connecting \(idStr)"))

        case "disconnect":
            disconnect()
            reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: true, detail: "disconnected"))

        case "ble_write":
            guard connectionState.isConnected else {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "iPhone 尚未连接 BLE 设备"))
                return
            }
            let payloadData: Data
            if let hex = cmd.hex, !hex.isEmpty {
                payloadData = Data(ProtocolCryptoHelper.fromHex(hex))
            } else if let b64 = cmd.base64, let d = Data(base64Encoded: b64) {
                payloadData = d
            } else if let text = cmd.utf8 {
                payloadData = Data(text.utf8)
            } else {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "ble_write 需要提供 hex / base64 / utf8"))
                return
            }

            let resolvedSvc: String?
            let resolvedCh: String
            let resolvedMode: BLEWriteMode
            if let alias = cmd.alias, let ep = activePackage.manifest.gatt[alias] {
                resolvedSvc = ep.service
                resolvedCh = ep.characteristic
                resolvedMode = cmd.mode ?? ep.writeType ?? .withoutResponse
            } else if let ch = cmd.characteristic, !ch.isEmpty {
                resolvedSvc = cmd.service
                resolvedCh = ch
                resolvedMode = cmd.mode ?? .withoutResponse
            } else {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "未指定有效的 alias 或 characteristic UUID"))
                return
            }

            do {
                try activeTransport.write(serviceUUID: resolvedSvc, characteristicUUID: resolvedCh, data: payloadData, mode: resolvedMode)
                let bytes = Array(payloadData)
                let aliasLabel = cmd.alias ?? resolvedCh
                recordPacket(direction: .wsIn, serviceUUID: resolvedSvc ?? "", characteristicUUID: resolvedCh, alias: aliasLabel, bytes: bytes)
                reply(WSBridgeEventEnvelope(
                    type: "ack",
                    id: cmd.id,
                    ok: true,
                    detail: "已通过 BLE 发送 \(bytes.count) B",
                    service: resolvedSvc,
                    characteristic: resolvedCh,
                    alias: aliasLabel,
                    hex: ProtocolCryptoHelper.toHex(bytes),
                    length: bytes.count
                ))
            } catch {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: error.localizedDescription))
            }

        case "ble_read":
            guard connectionState.isConnected else {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "iPhone 尚未连接 BLE 设备"))
                return
            }
            let resolvedSvc: String?
            let resolvedCh: String
            if let alias = cmd.alias, let ep = activePackage.manifest.gatt[alias] {
                resolvedSvc = ep.service
                resolvedCh = ep.characteristic
            } else if let ch = cmd.characteristic, !ch.isEmpty {
                resolvedSvc = cmd.service
                resolvedCh = ch
            } else {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "未指定有效的 alias 或 characteristic"))
                return
            }
            do {
                try activeTransport.read(serviceUUID: resolvedSvc, characteristicUUID: resolvedCh)
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: true, detail: "已触发读取 \(resolvedCh)"))
            } catch {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: error.localizedDescription))
            }

        case "ble_notify":
            guard connectionState.isConnected else {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "iPhone 尚未连接 BLE 设备"))
                return
            }
            let enabled = cmd.enabled ?? true
            let resolvedSvc: String?
            let resolvedCh: String
            if let alias = cmd.alias, let ep = activePackage.manifest.gatt[alias] {
                resolvedSvc = ep.service
                resolvedCh = ep.characteristic
            } else if let ch = cmd.characteristic, !ch.isEmpty {
                resolvedSvc = cmd.service
                resolvedCh = ch
            } else {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "未指定有效的 alias 或 characteristic"))
                return
            }
            do {
                try activeTransport.setNotify(serviceUUID: resolvedSvc, characteristicUUID: resolvedCh, enabled: enabled)
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: true, detail: "Notify=\(enabled)"))
            } catch {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: error.localizedDescription))
            }

        case "action":
            guard let action = cmd.action, !action.isEmpty else {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "缺少 action 名称"))
                return
            }
            do {
                guard let encoded = try runtime.encode(action: action, value: cmd.value ?? .null, state: telemetryValues) else {
                    reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "脚本 encode() 未返回字节流"))
                    return
                }
                let targetAlias = encoded.target ?? cmd.alias ?? "tx"
                guard let ep = activePackage.manifest.gatt[targetAlias] else {
                    reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "未定义 GATT 端点别名: \(targetAlias)"))
                    return
                }
                guard connectionState.isConnected else {
                    reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "iPhone 尚未连接 BLE 设备"))
                    return
                }
                try activeTransport.write(
                    serviceUUID: ep.service,
                    characteristicUUID: ep.characteristic,
                    data: Data(encoded.bytes),
                    mode: ep.writeType ?? .withoutResponse
                )
                recordPacket(direction: .wsIn, serviceUUID: ep.service, characteristicUUID: ep.characteristic, alias: targetAlias, bytes: encoded.bytes)
                reply(WSBridgeEventEnvelope(
                    type: "ack",
                    id: cmd.id,
                    ok: true,
                    detail: "action \(action) 已编码并发送 \(encoded.bytes.count) B",
                    alias: targetAlias,
                    hex: ProtocolCryptoHelper.toHex(encoded.bytes),
                    length: encoded.bytes.count
                ))
            } catch {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: error.localizedDescription))
            }

        case "reload":
            guard let b64 = cmd.packageBase64, let raw = Data(base64Encoded: b64) else {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "缺少有效的 packageBase64"))
                return
            }
            do {
                let pkg = try ProfilePackage.decodeBinary(raw, overrideSource: .lan)
                switch applyHotReload(pkg) {
                case .success(let ev):
                    reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: true, profileId: ev.profileID, revision: ev.revision))
                case .failure(let err):
                    reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: err.localizedDescription))
                }
            } catch {
                reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: error.localizedDescription))
            }

        default:
            reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "未知指令类型: \(cmd.type)"))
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
