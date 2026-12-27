import Foundation
import Network

/// Pure-Swift MAVLink v2 frame parser & encoder (zero external dependencies).
/// Decodes core PX4/ArduPilot telemetry messages directly into TwinDeck `AnyValue` dictionaries.
public enum MAVLinkV2Codec {
    public static let magicV2: UInt8 = 0xFD
    public static let headerLength = 10

    public struct Frame: Equatable, Sendable {
        public let seq: UInt8
        public let sysID: UInt8
        public let compID: UInt8
        public let msgID: UInt32
        public let payload: Data
    }

    /// Scans `buffer` for valid MAVLink v2 frames, returning decoded frames and leaving incomplete bytes intact.
    public static func parseFrames(from buffer: inout Data) -> [Frame] {
        var frames: [Frame] = []
        var offset = 0

        while offset < buffer.count {
            guard buffer[buffer.startIndex + offset] == magicV2 else {
                offset += 1
                continue
            }
            guard offset + headerLength <= buffer.count else { break }

            let payloadLen = Int(buffer[buffer.startIndex + offset + 1])
            let incompatFlags = buffer[buffer.startIndex + offset + 2]
            let sigLen = ((incompatFlags & 0x01) != 0) ? 13 : 0
            let totalLen = headerLength + payloadLen + 2 + sigLen

            guard offset + totalLen <= buffer.count else { break }

            let base = buffer.startIndex + offset
            let seq = buffer[base + 4]
            let sysID = buffer[base + 5]
            let compID = buffer[base + 6]
            let msgID = UInt32(buffer[base + 7])
                | (UInt32(buffer[base + 8]) << 8)
                | (UInt32(buffer[base + 9]) << 16)
            let payloadStart = base + headerLength
            let payload = buffer.subdata(in: payloadStart..<(payloadStart + payloadLen))

            frames.append(Frame(seq: seq, sysID: sysID, compID: compID, msgID: msgID, payload: payload))
            offset += totalLen
        }

        if offset > 0 {
            buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + offset))
        }
        return frames
    }

    /// Decodes a single MAVLink v2 frame into TwinDeck telemetry key/value pairs.
    public static func decodeTelemetry(from frame: Frame) -> [String: AnyValue] {
        let p = frame.payload
        switch frame.msgID {
        case 0: // HEARTBEAT (9 bytes)
            guard p.count >= 7 else { return [:] }
            let baseMode = p[6]
            let armed = (baseMode & 0x80) != 0
            return ["armed": .bool(armed)]

        case 1: // SYS_STATUS (31 bytes)
            guard p.count >= 31 else { return [:] }
            let voltageMV = readUInt16LE(p, at: 14)
            let pct = Int8(bitPattern: p[30])
            var out: [String: AnyValue] = [:]
            if voltageMV != 0xFFFF {
                out["battery"] = .double(Double(voltageMV) / 1000.0)
            }
            if pct >= 0 && pct <= 100 {
                out["batteryPct"] = .double(Double(pct))
            }
            return out

        case 30: // ATTITUDE (28 bytes)
            guard p.count >= 16 else { return [:] }
            let radToDeg = 180.0 / Double.pi
            let roll = Double(readFloatLE(p, at: 4)) * radToDeg
            let pitch = Double(readFloatLE(p, at: 8)) * radToDeg
            var yaw = Double(readFloatLE(p, at: 12)) * radToDeg
            yaw = ((yaw.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
            return [
                "roll": .double(roll),
                "pitch": .double(pitch),
                "yaw": .double(yaw)
            ]

        case 33: // GLOBAL_POSITION_INT (28 bytes)
            guard p.count >= 20 else { return [:] }
            let lat = Double(readInt32LE(p, at: 4)) * 1e-7
            let lon = Double(readInt32LE(p, at: 8)) * 1e-7
            let relAltM = Double(readInt32LE(p, at: 16)) / 1000.0
            return [
                "lat": .double(lat),
                "lon": .double(lon),
                "altitude": .double(relAltM)
            ]

        case 74: // VFR_HUD (20 bytes)
            guard p.count >= 16 else { return [:] }
            let airspeed = Double(readFloatLE(p, at: 0))
            let groundspeed = Double(readFloatLE(p, at: 4))
            let heading = Double(readInt16LE(p, at: 8))
            let alt = Double(readFloatLE(p, at: 12))
            return [
                "airspeed": .double(airspeed),
                "groundspeed": .double(groundspeed),
                "yaw": .double(heading),
                "altitude": .double(alt)
            ]

        default:
            return [:]
        }
    }

    /// Encodes a MAVLink v2 frame with X.25 CRC checksum.
    public static func encodeFrame(
        seq: UInt8,
        sysID: UInt8 = 255,
        compID: UInt8 = 190,
        msgID: UInt32,
        payload: Data,
        crcExtra: UInt8
    ) -> Data {
        var bytes = [UInt8]()
        bytes.reserveCapacity(headerLength + payload.count + 2)
        bytes.append(magicV2)
        bytes.append(UInt8(payload.count))
        bytes.append(0) // incompat
        bytes.append(0) // compat
        bytes.append(seq)
        bytes.append(sysID)
        bytes.append(compID)
        bytes.append(UInt8(msgID & 0xFF))
        bytes.append(UInt8((msgID >> 8) & 0xFF))
        bytes.append(UInt8((msgID >> 16) & 0xFF))
        bytes.append(contentsOf: payload)

        var crc: UInt16 = 0xFFFF
        for b in bytes[1...] {
            crcAccumulate(b, crc: &crc)
        }
        crcAccumulate(crcExtra, crc: &crc)
        bytes.append(UInt8(crc & 0xFF))
        bytes.append(UInt8((crc >> 8) & 0xFF))
        return Data(bytes)
    }

    /// Builds a GCS HEARTBEAT frame (`msgID=0`, `crcExtra=50`).
    public static func buildGCSHeartbeat(seq: UInt8) -> Data {
        // custom_mode(4) + type(1=GCS=6) + autopilot(1=INVALID=8) + base_mode(1) + system_status(1) + mavlink_version(1=3)
        let payload = Data([0, 0, 0, 0, 6, 8, 0, 0, 3])
        return encodeFrame(seq: seq, msgID: 0, payload: payload, crcExtra: 50)
    }

    private static func crcAccumulate(_ byte: UInt8, crc: inout UInt16) {
        var tmp = byte ^ UInt8(crc & 0xFF)
        tmp ^= (tmp << 4)
        let t = UInt16(tmp)
        crc = (crc >> 8) ^ (t << 8) ^ (t << 3) ^ (t >> 4)
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    private static func readInt16LE(_ data: Data, at offset: Int) -> Int16 {
        Int16(bitPattern: readUInt16LE(data, at: offset))
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }

    private static func readInt32LE(_ data: Data, at offset: Int) -> Int32 {
        Int32(bitPattern: readUInt32LE(data, at: offset))
    }

    private static func readFloatLE(_ data: Data, at offset: Int) -> Float {
        Float(bitPattern: readUInt32LE(data, at: offset))
    }
}

/// Direct PX4 / ArduPilot MAVLink v2 UDP transport (default port 14550).
/// Listens on the configured local UDP port for telemetry broadcasts AND sends commands to `host:port`.
public final class MAVLinkUDPTransport: WiFiTransportProtocol {
    public let kind: WiFiTransportKind = .mavlinkUDP
    public private(set) var state: WiFiConnectionState = .disconnected {
        didSet { onStateChanged?(state) }
    }

    public var onStateChanged: ((WiFiConnectionState) -> Void)?
    public var onDataReceived: ((Data) -> Void)?
    public var onTelemetryDecoded: (([String: AnyValue]) -> Void)?
    public var onJointStatesReceived: (([String: Double]) -> Void)?
    public var onLog: ((LogDirection, String, String, String?) -> Void)?

    private let queue = DispatchQueue(label: "eu.w0x7ce.twindeck.mavlink-udp")
    private var connection: NWConnection?
    private var listener: NWListener?
    private var rxBuffer = Data()
    private var heartbeatTimer: DispatchSourceTimer?
    private var txSeq: UInt8 = 0

    public init() {}

    deinit {
        disconnect()
    }

    public func connect(config: WiFiTransportConfig) {
        disconnect()
        guard let nwPort = NWEndpoint.Port(rawValue: config.port) else {
            state = .failed("Invalid port \(config.port)")
            return
        }
        let host = NWEndpoint.Host(config.host.trimmingCharacters(in: .whitespacesAndNewlines))
        let targetDesc = "MAVLink UDP \(config.host):\(config.port)"
        state = .connecting(targetDesc)

        // 1. Outbound UDP connection for sending commands & GCS heartbeat
        let params = NWParameters.udp
        params.allowLocalEndpointReuse = true
        let conn = NWConnection(host: host, port: nwPort, using: params)
        connection = conn

        conn.stateUpdateHandler = { [weak self] nwState in
            guard let self else { return }
            switch nwState {
            case .ready:
                self.state = .connected(targetDesc)
                self.onLog?(.system, "MAVLINK", "UDP 已就绪 \(config.host):\(config.port)", nil)
                self.startReceiveLoop(on: conn)
                self.startHeartbeatLoop()
            case .failed(let err):
                self.state = .failed(err.localizedDescription)
                self.onLog?(.error, "MAVLINK", "UDP 失败: \(err.localizedDescription)", nil)
            case .cancelled:
                self.state = .disconnected
            default:
                break
            }
        }
        conn.start(queue: queue)

        // 2. Local UDP listener so PX4/SITL broadcasts on port 14550 are always captured
        do {
            let lParams = NWParameters.udp
            lParams.allowLocalEndpointReuse = true
            let list = try NWListener(using: lParams, on: nwPort)
            list.newConnectionHandler = { [weak self] inbound in
                inbound.start(queue: self?.queue ?? .global())
                self?.startReceiveLoop(on: inbound)
            }
            list.start(queue: queue)
            listener = list
        } catch {
            onLog?(.system, "MAVLINK", "本地监听端口 \(config.port) 未开启: \(error.localizedDescription)", nil)
        }
    }

    public func disconnect() {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        connection?.cancel()
        connection = nil
        listener?.cancel()
        listener = nil
        rxBuffer.removeAll()
        if state != .disconnected {
            state = .disconnected
        }
    }

    public func send(_ data: Data) {
        guard let conn = connection else { return }
        conn.send(content: data, completion: .contentProcessed { [weak self] err in
            if let err {
                self?.onLog?(.error, "MAVLINK", "UDP TX 失败: \(err.localizedDescription)", nil)
            }
        })
    }

    private func startReceiveLoop(on conn: NWConnection) {
        conn.receiveMessage { [weak self] content, _, _, error in
            guard let self else { return }
            if let data = content, !data.isEmpty {
                self.handleIncoming(data)
            }
            if error == nil {
                self.startReceiveLoop(on: conn)
            }
        }
    }

    private func handleIncoming(_ data: Data) {
        onDataReceived?(data)
        rxBuffer.append(data)
        if rxBuffer.count > 16_384 {
            rxBuffer.removeFirst(rxBuffer.count - 4096)
        }
        let frames = MAVLinkV2Codec.parseFrames(from: &rxBuffer)
        for frame in frames {
            let decoded = MAVLinkV2Codec.decodeTelemetry(from: frame)
            if !decoded.isEmpty {
                onTelemetryDecoded?(decoded)
            }
        }
    }

    private func startHeartbeatLoop() {
        heartbeatTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.2, repeating: .seconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let frame = MAVLinkV2Codec.buildGCSHeartbeat(seq: self.txSeq)
            self.txSeq &+= 1
            self.send(frame)
        }
        timer.resume()
        heartbeatTimer = timer
    }
}
