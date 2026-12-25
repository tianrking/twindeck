import CryptoKit
import Foundation

/// Built-in simulated BLE hardware transport so developers and QA can test end-to-end
/// Lua/JS encoding, real-time telemetry charts, and Channel 2 self-describing loading
/// directly on iOS Simulator or without physical boards at hand.
public final class MockBLETransport: BLETransport {
    public var onBluetoothStateChanged: ((String) -> Void)?
    public var onDevicesUpdated: (([BLEDeviceSummary]) -> Void)?
    public var onConnectionStateChanged: ((BLEConnectionState) -> Void)?
    public var onServicesDiscovered: (([BLEServiceInfo]) -> Void)?
    public var onCharacteristicUpdated: ((String, String, Data) -> Void)?
    public var onLog: ((LogDirection, String, String, String?) -> Void)?

    public private(set) var isScanning: Bool = false
    public private(set) var currentConnectionState: BLEConnectionState = .disconnected
    public private(set) var discoveredServices: [BLEServiceInfo] = []
    public private(set) var negotiatedWriteMTU: Int = 185

    public static let mockRobotID = UUID(uuidString: "11111111-2222-3333-4444-555555555501")!
    public static let mockSensorID = UUID(uuidString: "11111111-2222-3333-4444-555555555502")!

    private let queue = DispatchQueue(label: "eu.w0x7ce.bleforge.mockble", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var connectedID: UUID?
    private var notifyingUUIDs = Set<String>()

    // Robot simulation state
    private var armed = false
    private var targetSpeed: UInt16 = 40
    private var driveDir: UInt8 = 0
    private var imuZeroOffset: Double = 0
    private var tick: Double = 0

    // Sensor simulation state
    private var ledOn = false
    private var sampleRateHz: Int = 4

    // Channel 2 self-describing binary images hosted on virtual devices
    private struct SelfDescribingImage {
        let metaData: Data
        let payload: Data
        let chunkSize: Int
        var requestedChunk: UInt16 = 0
    }

    private var selfDescribingImages: [UUID: SelfDescribingImage] = [:]

    public init() {
        prepareSelfDescribingImages()
    }

    deinit {
        stopTimer()
    }

    private func prepareSelfDescribingImages() {
        if let robotBlob = try? BuiltinTemplates.robotChassisLua().encodeBinary(compressed: true) {
            selfDescribingImages[Self.mockRobotID] = makeImage(payload: robotBlob, chunkSize: 160, gzipped: true)
        }
        if let sensorBlob = try? BuiltinTemplates.sensorHubJS().encodeBinary(compressed: true) {
            selfDescribingImages[Self.mockSensorID] = makeImage(payload: sensorBlob, chunkSize: 160, gzipped: true)
        }
    }

    private func makeImage(payload: Data, chunkSize: Int, gzipped: Bool) -> SelfDescribingImage {
        let totalChunks = UInt16((payload.count + chunkSize - 1) / chunkSize)
        let digest = Data(SHA256.hash(data: payload))
        var meta = Data(capacity: 48)
        meta.append(contentsOf: [0x42, 0x46, 0x50, 0x31]) // "BFP1"
        meta.appendLittleEndian(UInt16(1))                 // formatVersion = 1
        meta.appendLittleEndian(UInt16(gzipped ? 1 : 0))   // flags: bit0 = gzip
        meta.appendLittleEndian(UInt32(payload.count))     // totalSize
        meta.appendLittleEndian(UInt16(chunkSize))         // chunkSize
        meta.appendLittleEndian(totalChunks)               // totalChunks
        meta.append(digest)                                // 32-byte SHA-256
        return SelfDescribingImage(metaData: meta, payload: payload, chunkSize: chunkSize)
    }

    private func allMockDevices() -> [BLEDeviceSummary] {
        [
            BLEDeviceSummary(
                id: Self.mockRobotID,
                name: "BF-Robot-X1 (虚拟机器人)",
                rssi: -42,
                advertisedServices: [BleForgeUUIDs.robotService, BleForgeUUIDs.selfDescribingService],
                supportsSelfDescribing: true,
                isSimulated: true
            ),
            BLEDeviceSummary(
                id: Self.mockSensorID,
                name: "BF-EnvSensor-S2 (虚拟传感器)",
                rssi: -54,
                advertisedServices: [BleForgeUUIDs.sensorService, BleForgeUUIDs.selfDescribingService],
                supportsSelfDescribing: true,
                isSimulated: true
            )
        ]
    }

    public func startScan(serviceUUIDs: [String]? = nil) {
        queue.async {
            self.isScanning = true
            let devices = self.allMockDevices()
            DispatchQueue.main.async {
                self.onBluetoothStateChanged?("虚拟硬件仿真模式已启用")
                self.onDevicesUpdated?(devices)
                self.onLog?(.system, "MOCK", "已发现 \(devices.count) 台内置虚拟 BLE 硬件（均支持通道 2 自描述）", nil)
            }
        }
    }

    public func stopScan() {
        queue.async { self.isScanning = false }
    }

    public func connect(deviceID: UUID) {
        queue.async {
            guard let summary = self.allMockDevices().first(where: { $0.id == deviceID }) else {
                self.emitState(.failed("未找到虚拟设备"))
                return
            }
            self.connectedID = deviceID
            self.notifyingUUIDs.removeAll()
            self.emitState(.connecting(summary.name))

            self.queue.asyncAfter(deadline: .now() + 0.15) {
                self.emitState(.connected(summary))
                self.discoveredServices = self.buildServices(for: deviceID)
                let servicesCopy = self.discoveredServices
                DispatchQueue.main.async {
                    self.onServicesDiscovered?(servicesCopy)
                    self.onLog?(.system, "MOCK", "已连接 \(summary.name) (MTU=\(self.negotiatedWriteMTU))", nil)
                }
                self.startTelemetryTimer()
            }
        }
    }

    public func disconnect() {
        queue.async {
            self.stopTimer()
            self.connectedID = nil
            self.notifyingUUIDs.removeAll()
            self.discoveredServices = []
            self.emitState(.disconnected)
            DispatchQueue.main.async {
                self.onServicesDiscovered?([])
                self.onLog?(.system, "MOCK", "已断开虚拟设备", nil)
            }
        }
    }

    public func write(serviceUUID: String?, characteristicUUID: String, data: Data, mode: BLEWriteMode) throws {
        var err: Error?
        queue.sync {
            guard let deviceID = self.connectedID else {
                err = BLETransportError.notConnected
                return
            }
            let ch = characteristicUUID.uppercased()
            let bytes = Array(data)
            DispatchQueue.main.async {
                self.onLog?(.tx, ch, "写入 \(bytes.count) B", ProtocolCryptoHelper.toHex(bytes))
            }

            if ch == BleForgeUUIDs.selfDescribingControl {
                self.handleSelfDescribingControl(deviceID: deviceID, data: data)
                return
            }

            if deviceID == Self.mockRobotID && ch == BleForgeUUIDs.robotTX {
                self.handleRobotCommand(bytes)
            } else if deviceID == Self.mockSensorID && ch == BleForgeUUIDs.sensorTX {
                self.handleSensorCommand(bytes)
            }
        }
        if let err { throw err }
    }

    public func read(serviceUUID: String?, characteristicUUID: String) throws {
        var err: Error?
        queue.sync {
            guard let deviceID = self.connectedID else {
                err = BLETransportError.notConnected
                return
            }
            let ch = characteristicUUID.uppercased()
            if ch == BleForgeUUIDs.selfDescribingMeta, let img = self.selfDescribingImages[deviceID] {
                self.emitCharUpdate(service: BleForgeUUIDs.selfDescribingService, char: ch, data: img.metaData)
            } else if ch == BleForgeUUIDs.selfDescribingData, let img = self.selfDescribingImages[deviceID] {
                let pkt = self.makeChunkPacket(image: img, chunkIndex: img.requestedChunk)
                self.emitCharUpdate(service: BleForgeUUIDs.selfDescribingService, char: ch, data: pkt)
            }
        }
        if let err { throw err }
    }

    public func setNotify(serviceUUID: String?, characteristicUUID: String, enabled: Bool) throws {
        var err: Error?
        queue.sync {
            guard self.connectedID != nil else {
                err = BLETransportError.notConnected
                return
            }
            let ch = characteristicUUID.uppercased()
            if enabled {
                self.notifyingUUIDs.insert(ch)
            } else {
                self.notifyingUUIDs.remove(ch)
            }
            for sIdx in self.discoveredServices.indices {
                for cIdx in self.discoveredServices[sIdx].characteristics.indices {
                    if self.discoveredServices[sIdx].characteristics[cIdx].uuid == ch {
                        self.discoveredServices[sIdx].characteristics[cIdx].isNotifying = enabled
                    }
                }
            }
            let copy = self.discoveredServices
            DispatchQueue.main.async {
                self.onServicesDiscovered?(copy)
            }
        }
        if let err { throw err }
    }

    // MARK: - Virtual Hardware Behavior

    private func handleRobotCommand(_ bytes: [UInt8]) {
        guard bytes.count >= 5, bytes[0] == 0xAA else { return }
        let body = Array(bytes.dropLast(2))
        let expected = ProtocolCryptoHelper.crc16Modbus(body)
        let got = UInt16(bytes[bytes.count - 2]) | (UInt16(bytes[bytes.count - 1]) << 8)
        guard expected == got else {
            DispatchQueue.main.async {
                self.onLog?(.error, "MOCK-ROBOT", "收到损坏帧 (CRC16 不匹配)", ProtocolCryptoHelper.toHex(bytes))
            }
            return
        }

        switch bytes[1] {
        case 0x01: // arm/disarm
            armed = bytes[2] == 1
        case 0x02 where bytes.count >= 6: // speed
            targetSpeed = (UInt16(bytes[2]) << 8) | UInt16(bytes[3])
        case 0x03: // drive direction
            driveDir = bytes[2]
        case 0x04: // IMU zero calibration
            imuZeroOffset = sin(tick * 0.7) * 5.0
        case 0xFF: // E-STOP
            armed = false
            driveDir = 0
            targetSpeed = 0
        default:
            break
        }
        pushRobotTelemetryFrame()
    }

    private func handleSensorCommand(_ bytes: [UInt8]) {
        guard bytes.count >= 4, bytes[0] == 0xA5 else { return }
        let body = Array(bytes.dropLast(1))
        guard ProtocolCryptoHelper.crc8Maxim(body) == bytes.last else { return }
        if bytes[1] == 0x01 {
            ledOn = bytes[2] == 1
        } else if bytes[1] == 0x02 {
            sampleRateHz = max(1, min(20, Int(bytes[2])))
        }
        pushSensorTelemetryFrame()
    }

    private func handleSelfDescribingControl(deviceID: UUID, data: Data) {
        guard data.count >= 2, var img = selfDescribingImages[deviceID] else { return }
        let requested = UInt16(data[data.startIndex]) | (UInt16(data[data.startIndex + 1]) << 8)
        if requested == 0xFFFF {
            // Stream all chunks over Notify
            let totalChunks = (img.payload.count + img.chunkSize - 1) / img.chunkSize
            for idx in 0..<totalChunks {
                let delay = Double(idx) * 0.015
                queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.connectedID == deviceID else { return }
                    let pkt = self.makeChunkPacket(image: img, chunkIndex: UInt16(idx))
                    self.emitCharUpdate(service: BleForgeUUIDs.selfDescribingService, char: BleForgeUUIDs.selfDescribingData, data: pkt)
                }
            }
        } else {
            img.requestedChunk = requested
            selfDescribingImages[deviceID] = img
            let pkt = makeChunkPacket(image: img, chunkIndex: requested)
            emitCharUpdate(service: BleForgeUUIDs.selfDescribingService, char: BleForgeUUIDs.selfDescribingData, data: pkt)
        }
    }

    private func makeChunkPacket(image: SelfDescribingImage, chunkIndex: UInt16) -> Data {
        let start = Int(chunkIndex) * image.chunkSize
        var out = Data()
        out.appendLittleEndian(chunkIndex)
        if start < image.payload.count {
            let end = min(start + image.chunkSize, image.payload.count)
            out.append(image.payload.subdata(in: start..<end))
        }
        return out
    }

    private func startTelemetryTimer() {
        stopTimer()
        let src = DispatchSource.makeTimerSource(queue: queue)
        src.schedule(deadline: .now() + 0.2, repeating: .milliseconds(150))
        src.setEventHandler { [weak self] in
            guard let self else { return }
            self.tick += 0.15
            if self.connectedID == Self.mockRobotID {
                self.pushRobotTelemetryFrame()
            } else if self.connectedID == Self.mockSensorID {
                self.pushSensorTelemetryFrame()
            }
        }
        src.resume()
        timer = src
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func pushRobotTelemetryFrame() {
        guard notifyingUUIDs.contains(BleForgeUUIDs.robotRX) else { return }
        let motionBoost: Double = (armed && driveDir != 0) ? Double(targetSpeed) * 0.06 : 0.0
        let pitchDeg = (sin(tick * 1.4) * (2.5 + motionBoost)) - imuZeroOffset
        let rollDeg = cos(tick * 1.1) * (1.8 + motionBoost * 0.7)
        let battVolts = 12.42 - (armed ? 0.18 : 0.0) + sin(tick * 0.2) * 0.04

        let battInt = UInt16(max(0, min(65535, Int((battVolts * 100.0).rounded()))))
        let pitchInt = Int16(max(-32000, min(32000, Int((pitchDeg * 100.0).rounded()))))
        let rollInt = Int16(max(-32000, min(32000, Int((rollDeg * 100.0).rounded()))))

        var frame: [UInt8] = [
            0x55,
            armed ? 1 : 0,
            UInt8((battInt >> 8) & 0xFF), UInt8(battInt & 0xFF),
            UInt8((UInt16(bitPattern: pitchInt) >> 8) & 0xFF), UInt8(UInt16(bitPattern: pitchInt) & 0xFF),
            UInt8((UInt16(bitPattern: rollInt) >> 8) & 0xFF), UInt8(UInt16(bitPattern: rollInt) & 0xFF),
            UInt8((targetSpeed >> 8) & 0xFF), UInt8(targetSpeed & 0xFF)
        ]
        let crc = ProtocolCryptoHelper.crc16Modbus(frame)
        frame.append(UInt8(crc & 0xFF))
        frame.append(UInt8((crc >> 8) & 0xFF))

        emitCharUpdate(service: BleForgeUUIDs.robotService, char: BleForgeUUIDs.robotRX, data: Data(frame))
    }

    private func pushSensorTelemetryFrame() {
        guard notifyingUUIDs.contains(BleForgeUUIDs.sensorRX) else { return }
        let temp = 24.5 + sin(tick * 0.5) * 1.8
        let hum = 52.0 + cos(tick * 0.35) * 4.5
        let tInt = UInt16((temp * 10.0).rounded())
        let hInt = UInt16((hum * 10.0).rounded())

        var frame: [UInt8] = [
            0x5A,
            UInt8((tInt >> 8) & 0xFF), UInt8(tInt & 0xFF),
            UInt8((hInt >> 8) & 0xFF), UInt8(hInt & 0xFF),
            ledOn ? 1 : 0
        ]
        frame.append(ProtocolCryptoHelper.crc8Maxim(frame))
        emitCharUpdate(service: BleForgeUUIDs.sensorService, char: BleForgeUUIDs.sensorRX, data: Data(frame))
    }

    private func buildServices(for deviceID: UUID) -> [BLEServiceInfo] {
        let selfDesc = BLEServiceInfo(uuid: BleForgeUUIDs.selfDescribingService, characteristics: [
            BLECharacteristicInfo(serviceUUID: BleForgeUUIDs.selfDescribingService, uuid: BleForgeUUIDs.selfDescribingMeta, properties: [.read]),
            BLECharacteristicInfo(serviceUUID: BleForgeUUIDs.selfDescribingService, uuid: BleForgeUUIDs.selfDescribingControl, properties: [.write, .writeWithoutResponse]),
            BLECharacteristicInfo(serviceUUID: BleForgeUUIDs.selfDescribingService, uuid: BleForgeUUIDs.selfDescribingData, properties: [.read, .notify])
        ])

        if deviceID == Self.mockRobotID {
            let robotSvc = BLEServiceInfo(uuid: BleForgeUUIDs.robotService, characteristics: [
                BLECharacteristicInfo(serviceUUID: BleForgeUUIDs.robotService, uuid: BleForgeUUIDs.robotTX, properties: [.write, .writeWithoutResponse]),
                BLECharacteristicInfo(serviceUUID: BleForgeUUIDs.robotService, uuid: BleForgeUUIDs.robotRX, properties: [.notify, .read])
            ])
            return [robotSvc, selfDesc]
        } else {
            let sensorSvc = BLEServiceInfo(uuid: BleForgeUUIDs.sensorService, characteristics: [
                BLECharacteristicInfo(serviceUUID: BleForgeUUIDs.sensorService, uuid: BleForgeUUIDs.sensorTX, properties: [.write]),
                BLECharacteristicInfo(serviceUUID: BleForgeUUIDs.sensorService, uuid: BleForgeUUIDs.sensorRX, properties: [.notify, .read])
            ])
            return [sensorSvc, selfDesc]
        }
    }

    private func emitState(_ state: BLEConnectionState) {
        currentConnectionState = state
        DispatchQueue.main.async {
            self.onConnectionStateChanged?(state)
        }
    }

    private func emitCharUpdate(service: String, char: String, data: Data) {
        DispatchQueue.main.async {
            self.onCharacteristicUpdated?(service, char, data)
        }
    }
}

extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
