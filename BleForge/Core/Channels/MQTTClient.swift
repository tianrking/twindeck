import Foundation
import Network

public struct MQTTConfig: Codable, Equatable, Sendable {
    public var host: String
    public var port: UInt16
    public var topic: String
    public var clientID: String
    public var username: String
    public var password: String
    public var useTLS: Bool
    public var keepAlive: UInt16

    public init(
        host: String = "127.0.0.1",
        port: UInt16 = 1883,
        topic: String = "bleforge/profiles/default",
        clientID: String = "bleforge-\(UUID().uuidString.prefix(8))",
        username: String = "",
        password: String = "",
        useTLS: Bool = false,
        keepAlive: UInt16 = 30
    ) {
        self.host = host
        self.port = port
        self.topic = topic
        self.clientID = clientID
        self.username = username
        self.password = password
        self.useTLS = useTLS
        self.keepAlive = keepAlive
    }
}

// MARK: - Pure Swift MQTT 3.1.1 Packet Codec & Stream Parser

public enum MQTTIncomingPacket: Equatable, Sendable {
    case connack(returnCode: UInt8)
    case suback(packetID: UInt16, returnCodes: [UInt8])
    case publish(topic: String, qos: UInt8, packetID: UInt16?, payload: Data)
    case puback(packetID: UInt16)
    case pingresp
    case unknown(type: UInt8)
}

public enum MQTTPacketCodec {
    public static func encodeRemainingLength(_ length: Int) -> Data {
        var x = length
        var out = Data()
        repeat {
            var encodedByte = UInt8(x % 128)
            x /= 128
            if x > 0 {
                encodedByte |= 0x80
            }
            out.append(encodedByte)
        } while x > 0
        return out
    }

    /// Returns (decodedLength, bytesConsumed) or nil if buffer is incomplete.
    public static func decodeRemainingLength(_ data: Data, startOffset: Int) -> (Int, Int)? {
        var multiplier = 1
        var value = 0
        var idx = startOffset
        var consumed = 0
        while consumed < 4 {
            guard idx < data.count else { return nil }
            let encodedByte = Int(data[idx])
            value += (encodedByte & 0x7F) * multiplier
            multiplier *= 128
            idx += 1
            consumed += 1
            if (encodedByte & 0x80) == 0 {
                return (value, consumed)
            }
        }
        return nil
    }

    public static func encodeUTF8String(_ str: String) -> Data {
        let utf8 = Data(str.utf8)
        var out = Data(capacity: 2 + utf8.count)
        out.append(UInt8((utf8.count >> 8) & 0xFF))
        out.append(UInt8(utf8.count & 0xFF))
        out.append(utf8)
        return out
    }

    public static func buildConnect(config: MQTTConfig) -> Data {
        var variableHeader = Data()
        variableHeader.append(encodeUTF8String("MQTT"))
        variableHeader.append(0x04) // Protocol Level 4 = MQTT 3.1.1

        var flags: UInt8 = 0x02 // Clean Session
        if !config.username.isEmpty { flags |= 0x80 }
        if !config.password.isEmpty { flags |= 0x40 }
        variableHeader.append(flags)
        variableHeader.append(UInt8((config.keepAlive >> 8) & 0xFF))
        variableHeader.append(UInt8(config.keepAlive & 0xFF))

        var payload = Data()
        payload.append(encodeUTF8String(config.clientID))
        if !config.username.isEmpty {
            payload.append(encodeUTF8String(config.username))
        }
        if !config.password.isEmpty {
            payload.append(encodeUTF8String(config.password))
        }

        let body = variableHeader + payload
        var packet = Data([0x10]) // CONNECT
        packet.append(encodeRemainingLength(body.count))
        packet.append(body)
        return packet
    }

    public static func buildSubscribe(packetID: UInt16, topic: String, qos: UInt8 = 1) -> Data {
        var body = Data()
        body.append(UInt8((packetID >> 8) & 0xFF))
        body.append(UInt8(packetID & 0xFF))
        body.append(encodeUTF8String(topic))
        body.append(min(qos, 1))

        var packet = Data([0x82]) // SUBSCRIBE (flags 0010 required)
        packet.append(encodeRemainingLength(body.count))
        packet.append(body)
        return packet
    }

    public static func buildPublish(topic: String, payload: Data, qos: UInt8 = 0, retain: Bool = false, packetID: UInt16? = nil) -> Data {
        var headerByte: UInt8 = 0x30 | ((qos & 0x03) << 1) | (retain ? 0x01 : 0x00)
        var body = encodeUTF8String(topic)
        if qos > 0 {
            let pid = packetID ?? 1
            body.append(UInt8((pid >> 8) & 0xFF))
            body.append(UInt8(pid & 0xFF))
        }
        body.append(payload)

        var packet = Data([headerByte])
        packet.append(encodeRemainingLength(body.count))
        packet.append(body)
        return packet
    }

    public static func buildPuback(packetID: UInt16) -> Data {
        Data([0x40, 0x02, UInt8((packetID >> 8) & 0xFF), UInt8(packetID & 0xFF)])
    }

    public static func buildPingReq() -> Data {
        Data([0xC0, 0x00])
    }

    public static func buildDisconnect() -> Data {
        Data([0xE0, 0x00])
    }
}

public final class MQTTStreamParser {
    private var buffer = Data()

    public init() {}

    public func feed(_ data: Data) -> [MQTTIncomingPacket] {
        buffer.append(data)
        var packets: [MQTTIncomingPacket] = []

        while buffer.count >= 2 {
            let fixedHeader = buffer[0]
            guard let (remainingLen, lenBytes) = MQTTPacketCodec.decodeRemainingLength(buffer, startOffset: 1) else {
                break
            }
            let totalLen = 1 + lenBytes + remainingLen
            guard buffer.count >= totalLen else {
                break
            }

            let bodyStart = 1 + lenBytes
            let body = buffer.subdata(in: bodyStart..<totalLen)
            buffer.removeSubrange(0..<totalLen)

            packets.append(parseBody(fixedHeader: fixedHeader, body: body))
        }

        return packets
    }

    private func parseBody(fixedHeader: UInt8, body: Data) -> MQTTIncomingPacket {
        let packetType = (fixedHeader >> 4) & 0x0F
        switch packetType {
        case 2: // CONNACK
            let rc: UInt8 = body.count >= 2 ? body[1] : 0xFF
            return .connack(returnCode: rc)
        case 3: // PUBLISH
            let qos = (fixedHeader >> 1) & 0x03
            guard body.count >= 2 else { return .unknown(type: packetType) }
            let topicLen = (Int(body[0]) << 8) | Int(body[1])
            guard body.count >= 2 + topicLen else { return .unknown(type: packetType) }
            let topicData = body.subdata(in: 2..<(2 + topicLen))
            let topic = String(data: topicData, encoding: .utf8) ?? ""
            var cursor = 2 + topicLen
            var packetID: UInt16?
            if qos > 0 {
                guard body.count >= cursor + 2 else { return .unknown(type: packetType) }
                packetID = (UInt16(body[cursor]) << 8) | UInt16(body[cursor + 1])
                cursor += 2
            }
            let payload = cursor <= body.count ? body.subdata(in: cursor..<body.count) : Data()
            return .publish(topic: topic, qos: qos, packetID: packetID, payload: payload)
        case 4: // PUBACK
            let pid: UInt16 = body.count >= 2 ? ((UInt16(body[0]) << 8) | UInt16(body[1])) : 0
            return .puback(packetID: pid)
        case 9: // SUBACK
            guard body.count >= 2 else { return .unknown(type: packetType) }
            let pid = (UInt16(body[0]) << 8) | UInt16(body[1])
            let codes = Array(body.dropFirst(2))
            return .suback(packetID: pid, returnCodes: codes)
        case 13: // PINGRESP
            return .pingresp
        default:
            return .unknown(type: packetType)
        }
    }
}

// MARK: - Native NWConnection MQTT 3.1.1 Client

public final class MQTTClient {
    public var onStatusChanged: ((Bool, String) -> Void)?
    public var onPackageReceived: ((ProfilePackage) -> Void)?
    public var onLog: ((LogDirection, String, String, String?) -> Void)?

    private let queue = DispatchQueue(label: "eu.w0x7ce.bleforge.mqtt", qos: .userInitiated)
    private var connection: NWConnection?
    private var parser = MQTTStreamParser()
    private var pingTimer: DispatchSourceTimer?
    private var activeConfig: MQTTConfig?
    private var nextPacketID: UInt16 = 1

    public init() {}

    deinit {
        pingTimer?.cancel()
        connection?.stateUpdateHandler = nil
        connection?.cancel()
    }

    public func connect(config: MQTTConfig) {
        queue.async {
            self.disconnectLocked(sendDisconnect: false)
            guard let nwPort = NWEndpoint.Port(rawValue: config.port) else {
                self.emitStatus(false, "端口无效")
                return
            }

            self.activeConfig = config
            self.parser = MQTTStreamParser()

            let params: NWParameters = config.useTLS ? .tls : .tcp
            let conn = NWConnection(host: NWEndpoint.Host(config.host), port: nwPort, using: params)
            self.connection = conn

            conn.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.emitLog(.system, "MQTT", "TCP 已连接 \(config.host):\(config.port)，发送 CONNECT…")
                    self.send(MQTTPacketCodec.buildConnect(config: config))
                    self.receiveLoop(conn)
                case .failed(let error):
                    self.emitLog(.error, "MQTT", "连接失败: \(error.localizedDescription)")
                    self.emitStatus(false, "失败: \(error.localizedDescription)")
                    self.stopPingTimer()
                case .cancelled:
                    self.emitStatus(false, "未连接")
                    self.stopPingTimer()
                default:
                    break
                }
            }

            self.emitStatus(false, "连接中…")
            conn.start(queue: self.queue)
        }
    }

    public func disconnect() {
        queue.async { [weak self] in
            self?.disconnectLocked(sendDisconnect: true)
        }
    }

    private func disconnectLocked(sendDisconnect: Bool) {
        stopPingTimer()
        if sendDisconnect, let conn = connection, conn.state == .ready {
            conn.send(content: MQTTPacketCodec.buildDisconnect(), completion: .contentProcessed { _ in
                conn.cancel()
            })
        } else {
            connection?.cancel()
        }
        connection = nil
        emitStatus(false, "未连接")
    }

    private func send(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error {
                self?.emitLog(.error, "MQTT", "发送失败: \(error.localizedDescription)")
            }
        })
    }

    private func receiveLoop(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] content, _, isComplete, error in
            guard let self else { return }
            if let content, !content.isEmpty {
                let packets = self.parser.feed(content)
                for packet in packets {
                    self.handlePacket(packet)
                }
            }
            if let error {
                self.emitLog(.error, "MQTT", "接收错误: \(error.localizedDescription)")
                self.emitStatus(false, "连接中断")
                self.stopPingTimer()
                return
            }
            if isComplete {
                self.emitLog(.system, "MQTT", "Broker 已关闭连接")
                self.emitStatus(false, "已断开")
                self.stopPingTimer()
                return
            }
            self.receiveLoop(conn)
        }
    }

    private func handlePacket(_ packet: MQTTIncomingPacket) {
        switch packet {
        case .connack(let rc):
            if rc == 0, let cfg = activeConfig {
                emitStatus(true, "已连接 · 订阅 \(cfg.topic)")
                emitLog(.system, "MQTT", "CONNACK 成功，正在订阅主题: \(cfg.topic)")
                let pid = allocPacketID()
                send(MQTTPacketCodec.buildSubscribe(packetID: pid, topic: cfg.topic, qos: 1))
                startPingTimer(keepAlive: cfg.keepAlive)
            } else {
                emitLog(.error, "MQTT", "Broker 拒绝连接 (returnCode=\(rc))")
                emitStatus(false, "鉴权/连接被拒 (rc=\(rc))")
                disconnectLocked(sendDisconnect: false)
            }
        case .suback(_, let codes):
            emitLog(.system, "MQTT", "订阅确认 SUBACK (codes=\(codes))")
        case .publish(let topic, let qos, let pid, let payload):
            if qos == 1, let pid {
                send(MQTTPacketCodec.buildPuback(packetID: pid))
            }
            emitLog(.system, "MQTT", "收到主题 [\(topic)] 配置包 (\(payload.count) B)")
            deliverPayload(payload)
        case .pingresp, .puback, .unknown:
            break
        }
    }

    private func deliverPayload(_ payload: Data) {
        let candidate: Data
        if GzipCodec.isGzipped(payload) {
            candidate = payload
        } else if let str = String(data: payload, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !str.hasPrefix("{"),
                  let b64 = Data(base64Encoded: str) {
            candidate = b64
        } else {
            candidate = payload
        }

        do {
            let pkg = try ProfilePackage.decodeBinary(candidate, overrideSource: .mqtt)
            DispatchQueue.main.async { [weak self] in
                self?.onPackageReceived?(pkg)
            }
        } catch {
            emitLog(.error, "MQTT", "解析配置包失败: \(error.localizedDescription)")
        }
    }

    private func allocPacketID() -> UInt16 {
        let current = nextPacketID
        nextPacketID = nextPacketID == UInt16.max ? 1 : (nextPacketID + 1)
        return current
    }

    private func startPingTimer(keepAlive: UInt16) {
        stopPingTimer()
        let interval = max(10, Int(keepAlive) - 5)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .seconds(interval), repeating: .seconds(interval))
        t.setEventHandler { [weak self] in
            self?.send(MQTTPacketCodec.buildPingReq())
        }
        t.resume()
        pingTimer = t
    }

    private func stopPingTimer() {
        pingTimer?.cancel()
        pingTimer = nil
    }

    private func emitStatus(_ connected: Bool, _ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onStatusChanged?(connected, text)
        }
    }

    private func emitLog(_ dir: LogDirection, _ tag: String, _ msg: String, _ hex: String? = nil) {
        DispatchQueue.main.async { [weak self] in
            self?.onLog?(dir, tag, msg, hex)
        }
    }
}
