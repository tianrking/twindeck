import CoreBluetooth
import Foundation

public final class CoreBluetoothTransport: NSObject, BLETransport {
    public var onBluetoothStateChanged: ((String) -> Void)?
    public var onDevicesUpdated: (([BLEDeviceSummary]) -> Void)?
    public var onConnectionStateChanged: ((BLEConnectionState) -> Void)?
    public var onServicesDiscovered: (([BLEServiceInfo]) -> Void)?
    public var onCharacteristicUpdated: ((String, String, Data) -> Void)?
    public var onLog: ((LogDirection, String, String, String?) -> Void)?

    private struct PendingWrite {
        let characteristic: CBCharacteristic
        let chunk: Data
        let type: CBCharacteristicWriteType
    }

    private let queue = DispatchQueue(label: "eu.w0x7ce.bleforge.corebluetooth", qos: .userInitiated)
    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var summaries: [UUID: BLEDeviceSummary] = [:]
    private var connectedPeripheral: CBPeripheral?
    private var characteristicsMap: [String: CBCharacteristic] = [:]
    private var writeQueue: [PendingWrite] = []
    private var isAwaitingWriteResponse = false
    private var pendingScanUUIDs: [CBUUID]?
    private var wantsScan = false

    public private(set) var isScanning: Bool = false
    public private(set) var currentConnectionState: BLEConnectionState = .disconnected
    public private(set) var discoveredServices: [BLEServiceInfo] = []
    public private(set) var negotiatedWriteMTU: Int = 20

    public override init() {
        super.init()
        self.central = CBCentralManager(delegate: self, queue: queue)
    }

    public func startScan(serviceUUIDs: [String]? = nil) {
        queue.async {
            let cbUUIDs = serviceUUIDs?.compactMap { $0.isEmpty ? nil : CBUUID(string: $0) }
            self.pendingScanUUIDs = (cbUUIDs?.isEmpty == false) ? cbUUIDs : nil
            self.wantsScan = true
            self.summaries.removeAll()
            self.peripherals.removeAll()
            self.emitDevices()

            guard self.central.state == .poweredOn else {
                self.emitLog(.system, "BLE", "等待蓝牙就绪后自动开始扫描…")
                return
            }
            self.beginCentralScan()
        }
    }

    public func stopScan() {
        queue.async {
            self.wantsScan = false
            if self.central.isScanning {
                self.central.stopScan()
            }
            self.isScanning = false
        }
    }

    public func connect(deviceID: UUID) {
        queue.async {
            guard let peripheral = self.peripherals[deviceID] else {
                self.updateConnectionState(.failed("未找到设备"))
                return
            }
            if self.central.isScanning {
                self.central.stopScan()
                self.isScanning = false
            }
            self.connectedPeripheral = peripheral
            peripheral.delegate = self
            self.discoveredServices = []
            self.characteristicsMap.removeAll()
            self.writeQueue.removeAll()
            self.isAwaitingWriteResponse = false

            let name = self.summaries[deviceID]?.name ?? peripheral.name ?? deviceID.uuidString
            self.updateConnectionState(.connecting(name))
            self.emitLog(.system, "BLE", "正在连接 \(name)…")
            self.central.connect(peripheral, options: nil)
        }
    }

    public func disconnect() {
        queue.async {
            if let peripheral = self.connectedPeripheral {
                self.central.cancelPeripheralConnection(peripheral)
            }
            self.cleanupConnection()
            self.updateConnectionState(.disconnected)
        }
    }

    public func write(serviceUUID: String?, characteristicUUID: String, data: Data, mode: BLEWriteMode) throws {
        var thrown: Error?
        queue.sync {
            guard let peripheral = self.connectedPeripheral, peripheral.state == .connected else {
                thrown = BLETransportError.notConnected
                return
            }
            guard let ch = self.resolveCharacteristic(serviceUUID: serviceUUID, characteristicUUID: characteristicUUID) else {
                thrown = BLETransportError.characteristicNotFound(characteristicUUID)
                return
            }

            let cbType: CBCharacteristicWriteType
            if mode == .withoutResponse && ch.properties.contains(.writeWithoutResponse) {
                cbType = .withoutResponse
            } else if ch.properties.contains(.write) {
                cbType = .withResponse
            } else {
                cbType = .withoutResponse
            }

            let mtu = max(20, peripheral.maximumWriteValueLength(for: cbType))
            self.negotiatedWriteMTU = mtu
            let chunks = BLEChunker.split(data, mtuPayloadSize: mtu)
            for chunk in chunks {
                self.writeQueue.append(PendingWrite(characteristic: ch, chunk: chunk, type: cbType))
            }
            self.emitLog(.tx, ch.uuid.uuidString, "写入 \(data.count) B (\(chunks.count) 片, MTU=\(mtu))", ProtocolCryptoHelper.toHex(Array(data)))
            self.drainWriteQueue()
        }
        if let thrown { throw thrown }
    }

    public func read(serviceUUID: String?, characteristicUUID: String) throws {
        var thrown: Error?
        queue.sync {
            guard let peripheral = self.connectedPeripheral, peripheral.state == .connected else {
                thrown = BLETransportError.notConnected
                return
            }
            guard let ch = self.resolveCharacteristic(serviceUUID: serviceUUID, characteristicUUID: characteristicUUID) else {
                thrown = BLETransportError.characteristicNotFound(characteristicUUID)
                return
            }
            peripheral.readValue(for: ch)
        }
        if let thrown { throw thrown }
    }

    public func setNotify(serviceUUID: String?, characteristicUUID: String, enabled: Bool) throws {
        var thrown: Error?
        queue.sync {
            guard let peripheral = self.connectedPeripheral, peripheral.state == .connected else {
                thrown = BLETransportError.notConnected
                return
            }
            guard let ch = self.resolveCharacteristic(serviceUUID: serviceUUID, characteristicUUID: characteristicUUID) else {
                thrown = BLETransportError.characteristicNotFound(characteristicUUID)
                return
            }
            peripheral.setNotifyValue(enabled, for: ch)
        }
        if let thrown { throw thrown }
    }

    // MARK: - Internal Helpers

    private func beginCentralScan() {
        central.scanForPeripherals(
            withServices: pendingScanUUIDs,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
        isScanning = true
        emitLog(.system, "BLE", "开始扫描周边 BLE 设备…")
    }

    private func resolveCharacteristic(serviceUUID: String?, characteristicUUID: String) -> CBCharacteristic? {
        let chKey = characteristicUUID.uppercased()
        if let svc = serviceUUID?.uppercased(), let exact = characteristicsMap["\(svc)::\(chKey)"] {
            return exact
        }
        return characteristicsMap.first(where: { $0.key.hasSuffix("::\(chKey)") })?.value
    }

    private func drainWriteQueue() {
        guard let peripheral = connectedPeripheral, peripheral.state == .connected else { return }

        while !writeQueue.isEmpty {
            let next = writeQueue[0]
            if next.type == .withoutResponse {
                if !peripheral.canSendWriteWithoutResponse {
                    return
                }
                writeQueue.removeFirst()
                peripheral.writeValue(next.chunk, for: next.characteristic, type: .withoutResponse)
            } else {
                if isAwaitingWriteResponse {
                    return
                }
                writeQueue.removeFirst()
                isAwaitingWriteResponse = true
                peripheral.writeValue(next.chunk, for: next.characteristic, type: .withResponse)
                return
            }
        }
    }

    private func cleanupConnection() {
        connectedPeripheral = nil
        discoveredServices = []
        characteristicsMap.removeAll()
        writeQueue.removeAll()
        isAwaitingWriteResponse = false
        emitServices()
    }

    private func rebuildServiceInfos(for peripheral: CBPeripheral) {
        var list: [BLEServiceInfo] = []
        characteristicsMap.removeAll()
        for svc in peripheral.services ?? [] {
            let svcUUID = svc.uuid.uuidString.uppercased()
            var chInfos: [BLECharacteristicInfo] = []
            for ch in svc.characteristics ?? [] {
                let chUUID = ch.uuid.uuidString.uppercased()
                characteristicsMap["\(svcUUID)::\(chUUID)"] = ch
                var props: BLECharacteristicProperties = []
                if ch.properties.contains(.read) { props.insert(.read) }
                if ch.properties.contains(.write) { props.insert(.write) }
                if ch.properties.contains(.writeWithoutResponse) { props.insert(.writeWithoutResponse) }
                if ch.properties.contains(.notify) { props.insert(.notify) }
                if ch.properties.contains(.indicate) { props.insert(.indicate) }
                chInfos.append(BLECharacteristicInfo(
                    serviceUUID: svcUUID,
                    uuid: chUUID,
                    properties: props,
                    isNotifying: ch.isNotifying,
                    lastValue: ch.value
                ))
            }
            list.append(BLEServiceInfo(uuid: svcUUID, characteristics: chInfos))
        }
        discoveredServices = list
        emitServices()
    }

    private func emitDevices() {
        let sorted = summaries.values.sorted { lhs, rhs in
            if lhs.supportsSelfDescribing != rhs.supportsSelfDescribing {
                return lhs.supportsSelfDescribing
            }
            return lhs.rssi > rhs.rssi
        }
        DispatchQueue.main.async { [weak self] in
            self?.onDevicesUpdated?(sorted)
        }
    }

    private func updateConnectionState(_ state: BLEConnectionState) {
        currentConnectionState = state
        DispatchQueue.main.async { [weak self] in
            self?.onConnectionStateChanged?(state)
        }
    }

    private func emitServices() {
        let copy = discoveredServices
        DispatchQueue.main.async { [weak self] in
            self?.onServicesDiscovered?(copy)
        }
    }

    private func emitLog(_ direction: LogDirection, _ tag: String, _ message: String, _ hex: String? = nil) {
        DispatchQueue.main.async { [weak self] in
            self?.onLog?(direction, tag, message, hex)
        }
    }
}

extension CoreBluetoothTransport: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let label: String
        switch central.state {
        case .poweredOn: label = "蓝牙已开启"
        case .poweredOff: label = "蓝牙已关闭"
        case .unauthorized: label = "未授权蓝牙权限"
        case .unsupported: label = "当前设备不支持 BLE（模拟器请切换虚拟硬件模式）"
        case .resetting: label = "蓝牙重置中"
        default: label = "蓝牙状态未知"
        }
        DispatchQueue.main.async { [weak self] in
            self?.onBluetoothStateChanged?(label)
        }
        if central.state == .poweredOn && wantsScan {
            beginCentralScan()
        }
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? "未命名设备 (\(peripheral.identifier.uuidString.prefix(6)))"
        let serviceUUIDs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map { $0.uuidString.uppercased() } ?? []
        let selfDescribing = serviceUUIDs.contains(BleForgeUUIDs.selfDescribingService)

        peripherals[peripheral.identifier] = peripheral
        summaries[peripheral.identifier] = BLEDeviceSummary(
            id: peripheral.identifier,
            name: name,
            rssi: RSSI.intValue,
            advertisedServices: serviceUUIDs,
            supportsSelfDescribing: selfDescribing,
            isSimulated: false
        )
        emitDevices()
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        negotiatedWriteMTU = max(20, peripheral.maximumWriteValueLength(for: .withoutResponse))
        let summary = summaries[peripheral.identifier] ?? BLEDeviceSummary(
            id: peripheral.identifier,
            name: peripheral.name ?? "BLE Device",
            rssi: -50
        )
        updateConnectionState(.connected(summary))
        emitLog(.system, "BLE", "已连接 \(summary.name) (MTU=\(negotiatedWriteMTU))，正在发现服务…")
        peripheral.discoverServices(nil)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let reason = error?.localizedDescription ?? "连接失败"
        cleanupConnection()
        updateConnectionState(.failed(reason))
        emitLog(.error, "BLE", "连接失败: \(reason)")
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        cleanupConnection()
        updateConnectionState(.disconnected)
        if let error {
            emitLog(.error, "BLE", "连接意外断开: \(error.localizedDescription)")
        } else {
            emitLog(.system, "BLE", "已断开设备连接")
        }
    }
}

extension CoreBluetoothTransport: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            emitLog(.error, "GATT", "服务发现失败: \(error.localizedDescription)")
            return
        }
        for svc in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(nil, for: svc)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error {
            emitLog(.error, "GATT", "特征值发现失败: \(error.localizedDescription)")
            return
        }
        rebuildServiceInfos(for: peripheral)
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            emitLog(.error, "GATT", "订阅 Notify 失败: \(error.localizedDescription)")
        }
        rebuildServiceInfos(for: peripheral)
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            emitLog(.error, "GATT", "读取/接收数据错误: \(error.localizedDescription)")
            return
        }
        guard let data = characteristic.value, let svcUUID = characteristic.service?.uuid.uuidString.uppercased() else { return }
        let chUUID = characteristic.uuid.uuidString.uppercased()
        rebuildServiceInfos(for: peripheral)
        DispatchQueue.main.async { [weak self] in
            self?.onCharacteristicUpdated?(svcUUID, chUUID, data)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        isAwaitingWriteResponse = false
        if let error {
            emitLog(.error, "GATT", "写入确认错误: \(error.localizedDescription)")
        }
        drainWriteQueue()
    }

    public func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        drainWriteQueue()
    }
}
