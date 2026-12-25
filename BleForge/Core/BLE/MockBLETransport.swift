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
    public static let mockArmID = UUID(uuidString: "11111111-2222-3333-4444-555555555503")!
    public static let mockPX4ID = UUID(uuidString: "11111111-2222-3333-4444-555555555504")!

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

    // 6-DOF Arm simulation state
    private var armTorqueOn = true
    private var armTargetJoints: [Double] = [0, 0, 0, 0, 0, 0]
    private var armActualJoints: [Double] = [0, 0, 0, 0, 0, 0]
    private var armGripper: UInt8 = 50

    // PX4 MAVLink v2 simulation state
    private var px4Armed = false
    private var px4MainMode: UInt8 = 1 // MANUAL
    private var px4SubMode: UInt8 = 0
    private var px4Altitude: Double = 0.0
    private var px4TargetAlt: Double = 0.0
    private var px4RcPitch: Double = 0.0
    private var px4RcRoll: Double = 0.0
    private var px4RcYaw: Double = 0.0
    private var px4RcThrottle: Double = 0.0
    private var px4YawDeg: Double = 45.0
    private var px4Seq: UInt8 = 0
    private var px4TickCount: Int = 0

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
        if let armBlob = try? RoboticsAndPX4Templates.roboticArm6DOF().encodeBinary(compressed: true) {
            selfDescribingImages[Self.mockArmID] = makeImage(payload: armBlob, chunkSize: 160, gzipped: true)
        }
        if let px4Blob = try? RoboticsAndPX4Templates.px4Multicopter().encodeBinary(compressed: true) {
            selfDescribingImages[Self.mockPX4ID] = makeImage(payload: px4Blob, chunkSize: 160, gzipped: true)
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
                id: Self.mockPX4ID,
                name: L10n.bi("TD-PX4-MAVLink (虚拟PX4飞控)", "TD-PX4-MAVLink (Sim FC)"),
                rssi: -38,
                advertisedServices: [BleForgeUUIDs.mavlinkService, BleForgeUUIDs.selfDescribingService],
                supportsSelfDescribing: true,
                isSimulated: true
            ),
            BLEDeviceSummary(
                id: Self.mockArmID,
                name: L10n.bi("TD-Arm6DOF-M1 (虚拟机械臂)", "TD-Arm6DOF-M1 (Sim Arm)"),
                rssi: -41,
                advertisedServices: [BleForgeUUIDs.armService, BleForgeUUIDs.selfDescribingService],
                supportsSelfDescribing: true,
                isSimulated: true
            ),
            BLEDeviceSummary(
                id: Self.mockRobotID,
                name: L10n.bi("TD-Robot-X1 (虚拟机器人)", "TD-Robot-X1 (Self-Describing)"),
                rssi: -42,
                advertisedServices: [BleForgeUUIDs.robotService, BleForgeUUIDs.selfDescribingService],
                supportsSelfDescribing: true,
                isSimulated: true
            ),
            BLEDeviceSummary(
                id: Self.mockSensorID,
                name: L10n.bi("TD-EnvSensor-S2 (虚拟传感器)", "TD-EnvSensor-S2 (Sim Sensor)"),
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
                self.onBluetoothStateChanged?(L10n.bi("虚拟硬件仿真模式已启用", "Hardware Simulator Ready"))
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
            } else if deviceID == Self.mockArmID && ch == BleForgeUUIDs.armTX {
                self.handleArmCommand(bytes)
            } else if deviceID == Self.mockPX4ID && ch == BleForgeUUIDs.mavlinkTX {
                self.handlePX4MavlinkCommand(bytes)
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
            } else if self.connectedID == Self.mockArmID {
                self.pushArmTelemetryFrame()
            } else if self.connectedID == Self.mockPX4ID {
                self.pushPX4TelemetryFrames()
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

    private func handleArmCommand(_ bytes: [UInt8]) {
        guard bytes.count >= 5, bytes[0] == 0xAB else { return }
        let body = Array(bytes.dropLast(2))
        let exp = ProtocolCryptoHelper.crc16Modbus(body)
        let got = UInt16(bytes[bytes.count - 2]) | (UInt16(bytes[bytes.count - 1]) << 8)
        guard exp == got else { return }

        switch bytes[1] {
        case 0x01:
            armTorqueOn = (bytes[2] == 1)
        case 0x02 where bytes.count >= 7:
            let idx = Int(bytes[2]) - 1
            if idx >= 0 && idx < 6 {
                let raw = Int16(bitPattern: (UInt16(bytes[3]) << 8) | UInt16(bytes[4]))
                armTargetJoints[idx] = Double(raw) / 10.0
            }
        case 0x03:
            armGripper = bytes[2]
        case 0x04:
            switch bytes[2] {
            case 0: armTargetJoints = [0, 0, 0, 0, 0, 0]
            case 1: armTargetJoints = [0, -25, 65, 0, -40, 0]
            case 2: armTargetJoints = [35, 42, -55, 0, 70, 90]
            case 255: armTorqueOn = false
            default: break
            }
        default: break
        }
        pushArmTelemetryFrame()
    }

    private func pushArmTelemetryFrame() {
        guard notifyingUUIDs.contains(BleForgeUUIDs.armRX) else { return }
        var totalDelta: Double = 0
        for i in 0..<6 {
            if armTorqueOn {
                let diff = armTargetJoints[i] - armActualJoints[i]
                armActualJoints[i] += diff * 0.35
                totalDelta += abs(diff)
            }
        }
        let currentA = armTorqueOn ? (1.15 + min(4.5, totalDelta * 0.04)) : 0.12
        let curInt = UInt16((currentA * 100.0).rounded())

        var frame: [UInt8] = [
            0xBA,
            armTorqueOn ? 1 : 0,
            UInt8((curInt >> 8) & 0xFF), UInt8(curInt & 0xFF)
        ]
        for i in 0..<6 {
            let v = Int16(max(-32000, min(32000, Int((armActualJoints[i] * 10.0).rounded()))))
            let u = UInt16(bitPattern: v)
            frame.append(UInt8((u >> 8) & 0xFF))
            frame.append(UInt8(u & 0xFF))
        }
        frame.append(armGripper)
        let crc = ProtocolCryptoHelper.crc16Modbus(frame)
        frame.append(UInt8(crc & 0xFF))
        frame.append(UInt8((crc >> 8) & 0xFF))
        emitCharUpdate(service: BleForgeUUIDs.armService, char: BleForgeUUIDs.armRX, data: Data(frame))
    }

    private func handlePX4MavlinkCommand(_ bytes: [UInt8]) {
        guard bytes.count >= 12, bytes[0] == 0xFD else { return }
        let plen = Int(bytes[1])
        guard bytes.count >= 10 + plen + 2 else { return }
        let msgID = Int(bytes[7]) | (Int(bytes[8]) << 8) | (Int(bytes[9]) << 16)
        let payload = Data(bytes[10..<(10 + plen)])

        if msgID == 76 && payload.count >= 30 {
            // COMMAND_LONG: 7 floats (28 bytes) + uint16 command
            let p1 = payload.readFloatLE(at: 0)
            let p2 = payload.readFloatLE(at: 4)
            let p3 = payload.readFloatLE(at: 8)
            let p7 = payload.readFloatLE(at: 24)
            let cmd = UInt16(payload[28]) | (UInt16(payload[29]) << 8)
            switch cmd {
            case 400: // ARM/DISARM
                px4Armed = p1 >= 0.5
                if !px4Armed { px4TargetAlt = 0 }
            case 22: // TAKEOFF
                px4Armed = true
                px4TargetAlt = max(2.0, Double(p7))
            case 21: // LAND
                px4TargetAlt = 0
            case 176: // DO_SET_MODE
                px4MainMode = UInt8(max(1, min(15, Int(p2))))
                px4SubMode = UInt8(max(0, min(15, Int(p3))))
            default:
                break
            }
        } else if msgID == 69 && payload.count >= 8 {
            // MANUAL_CONTROL: int16 x, y, z, r
            let x = Int16(bitPattern: UInt16(payload[0]) | (UInt16(payload[1]) << 8))
            let y = Int16(bitPattern: UInt16(payload[2]) | (UInt16(payload[3]) << 8))
            let z = Int16(bitPattern: UInt16(payload[4]) | (UInt16(payload[5]) << 8))
            let r = Int16(bitPattern: UInt16(payload[6]) | (UInt16(payload[7]) << 8))
            px4RcPitch = Double(x) / 1000.0
            px4RcRoll = Double(y) / 1000.0
            px4RcThrottle = Double(z) / 1000.0
            px4RcYaw = Double(r) / 1000.0
        }
        pushPX4TelemetryFrames()
    }

    private func buildMavlinkV2Frame(msgID: UInt32, crcExtra: UInt8, payload: Data) -> Data {
        px4Seq = px4Seq &+ 1
        var hdr = Data([
            UInt8(payload.count), 0, 0, px4Seq, 1, 1,
            UInt8(msgID & 0xFF), UInt8((msgID >> 8) & 0xFF), UInt8((msgID >> 16) & 0xFF)
        ])
        hdr.append(payload)
        let crc = ProtocolCryptoHelper.crc16Mavlink(Array(hdr), crcExtra: crcExtra)
        var full = Data([0xFD])
        full.append(hdr)
        full.appendLittleEndian(crc)
        return full
    }

    private func pushPX4TelemetryFrames() {
        guard notifyingUUIDs.contains(BleForgeUUIDs.mavlinkRX) else { return }
        px4TickCount += 1

        if px4Armed {
            if px4RcThrottle > 0.55 {
                px4TargetAlt = min(50.0, px4TargetAlt + (px4RcThrottle - 0.5) * 0.8)
            } else if px4RcThrottle < 0.35 && px4TargetAlt > 0 {
                px4TargetAlt = max(0, px4TargetAlt - 0.25)
            }
            px4Altitude += (px4TargetAlt - px4Altitude) * 0.15
            px4YawDeg = (px4YawDeg + px4RcYaw * 4.5 + 360.0).truncatingRemainder(dividingBy: 360.0)
        } else {
            px4Altitude = max(0, px4Altitude * 0.85)
        }

        // 1. ATTITUDE (msgid=30, CRC_EXTRA=39)
        let rollDeg = px4Armed ? (px4RcRoll * 28.0 + sin(tick * 1.3) * 2.2) : sin(tick * 0.4) * 0.6
        let pitchDeg = px4Armed ? (px4RcPitch * 24.0 + cos(tick * 1.1) * 1.8) : cos(tick * 0.3) * 0.5
        var attPayload = Data()
        attPayload.appendLittleEndian(UInt32(tick * 1000))
        attPayload.appendFloatLE(Float(rollDeg * .pi / 180.0))
        attPayload.appendFloatLE(Float(pitchDeg * .pi / 180.0))
        attPayload.appendFloatLE(Float(px4YawDeg * .pi / 180.0))
        attPayload.appendFloatLE(0); attPayload.appendFloatLE(0); attPayload.appendFloatLE(0)
        emitCharUpdate(service: BleForgeUUIDs.mavlinkService, char: BleForgeUUIDs.mavlinkRX, data: buildMavlinkV2Frame(msgID: 30, crcExtra: 39, payload: attPayload))

        // 2. VFR_HUD (msgid=74, CRC_EXTRA=20)
        let gs = px4Armed ? Float(hypot(px4RcPitch, px4RcRoll) * 12.0 + 0.3) : 0.0
        var hudPayload = Data()
        hudPayload.appendFloatLE(gs)
        hudPayload.appendFloatLE(gs)
        hudPayload.appendFloatLE(Float(px4Altitude))
        hudPayload.appendFloatLE(0)
        hudPayload.appendLittleEndian(Int16(px4YawDeg))
        hudPayload.appendLittleEndian(UInt16(px4RcThrottle * 100))
        emitCharUpdate(service: BleForgeUUIDs.mavlinkService, char: BleForgeUUIDs.mavlinkRX, data: buildMavlinkV2Frame(msgID: 74, crcExtra: 20, payload: hudPayload))

        // 3. Periodic HEARTBEAT (0) + SYS_STATUS (1)
        if px4TickCount % 4 == 1 {
            let customMode: UInt32 = (UInt32(px4MainMode) << 16) | (UInt32(px4SubMode) << 24)
            var hb = Data()
            hb.appendLittleEndian(customMode)
            hb.append(contentsOf: [2, 12, px4Armed ? 0x81 : 0x01, 4, 3]) // QUADROTOR, PX4
            emitCharUpdate(service: BleForgeUUIDs.mavlinkService, char: BleForgeUUIDs.mavlinkRX, data: buildMavlinkV2Frame(msgID: 0, crcExtra: 50, payload: hb))

            var sys = Data(repeating: 0, count: 31)
            let mv: UInt16 = px4Armed ? 22_450 : 22_820
            sys[14] = UInt8(mv & 0xFF)
            sys[15] = UInt8((mv >> 8) & 0xFF)
            emitCharUpdate(service: BleForgeUUIDs.mavlinkService, char: BleForgeUUIDs.mavlinkRX, data: buildMavlinkV2Frame(msgID: 1, crcExtra: 124, payload: sys))
        }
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
        } else if deviceID == Self.mockArmID {
            let armSvc = BLEServiceInfo(uuid: BleForgeUUIDs.armService, characteristics: [
                BLECharacteristicInfo(serviceUUID: BleForgeUUIDs.armService, uuid: BleForgeUUIDs.armTX, properties: [.write, .writeWithoutResponse]),
                BLECharacteristicInfo(serviceUUID: BleForgeUUIDs.armService, uuid: BleForgeUUIDs.armRX, properties: [.notify, .read])
            ])
            return [armSvc, selfDesc]
        } else if deviceID == Self.mockPX4ID {
            let mavSvc = BLEServiceInfo(uuid: BleForgeUUIDs.mavlinkService, characteristics: [
                BLECharacteristicInfo(serviceUUID: BleForgeUUIDs.mavlinkService, uuid: BleForgeUUIDs.mavlinkTX, properties: [.write, .writeWithoutResponse]),
                BLECharacteristicInfo(serviceUUID: BleForgeUUIDs.mavlinkService, uuid: BleForgeUUIDs.mavlinkRX, properties: [.notify, .read])
            ])
            return [mavSvc, selfDesc]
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

    mutating func appendFloatLE(_ value: Float) {
        appendLittleEndian(value.bitPattern)
    }

    func readFloatLE(at offset: Int) -> Float {
        let bits = UInt32(self[startIndex + offset])
            | (UInt32(self[startIndex + offset + 1]) << 8)
            | (UInt32(self[startIndex + offset + 2]) << 16)
            | (UInt32(self[startIndex + offset + 3]) << 24)
        return Float(bitPattern: bits)
    }
}
