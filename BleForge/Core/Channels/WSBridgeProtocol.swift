import CryptoKit
import Foundation

// MARK: - RFC 6455 Frame Codec (Zero External Dependencies)

public struct WSFrame: Equatable, Sendable {
    public let fin: Bool
    public let opcode: UInt8
    public let payload: Data

    public static let opcodeContinuation: UInt8 = 0x0
    public static let opcodeText: UInt8 = 0x1
    public static let opcodeBinary: UInt8 = 0x2
    public static let opcodeClose: UInt8 = 0x8
    public static let opcodePing: UInt8 = 0x9
    public static let opcodePong: UInt8 = 0xA
}

public enum WSFrameCodec {
    public static func computeAcceptKey(clientKey: String) -> String {
        let guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let digest = Insecure.SHA1.hash(data: Data((clientKey + guid).utf8))
        return Data(digest).base64EncodedString()
    }

    public static func encodeServerFrame(opcode: UInt8, payload: Data) -> Data {
        var out = Data()
        out.append(0x80 | (opcode & 0x0F))
        let count = payload.count
        if count < 126 {
            out.append(UInt8(count))
        } else if count <= 65_535 {
            out.append(126)
            out.append(UInt8((count >> 8) & 0xFF))
            out.append(UInt8(count & 0xFF))
        } else {
            out.append(127)
            var len64 = UInt64(count).bigEndian
            Swift.withUnsafeBytes(of: &len64) { out.append(contentsOf: $0) }
        }
        out.append(payload)
        return out
    }

    public static func encodeText(_ text: String) -> Data {
        encodeServerFrame(opcode: WSFrame.opcodeText, payload: Data(text.utf8))
    }

    /// Parses as many complete frames as possible from `buffer`, mutating `buffer` to drop consumed bytes.
    public static func parseFrames(from buffer: inout Data) -> [WSFrame] {
        var frames: [WSFrame] = []
        while buffer.count >= 2 {
            let b0 = buffer[0]
            let b1 = buffer[1]
            let fin = (b0 & 0x80) != 0
            let opcode = b0 & 0x0F
            let masked = (b1 & 0x80) != 0
            var payloadLen = Int(b1 & 0x7F)
            var offset = 2

            if payloadLen == 126 {
                guard buffer.count >= offset + 2 else { break }
                payloadLen = (Int(buffer[offset]) << 8) | Int(buffer[offset + 1])
                offset += 2
            } else if payloadLen == 127 {
                guard buffer.count >= offset + 8 else { break }
                var val: UInt64 = 0
                for i in 0..<8 {
                    val = (val << 8) | UInt64(buffer[offset + i])
                }
                guard val <= 4 * 1024 * 1024 else {
                    buffer.removeAll()
                    break
                }
                payloadLen = Int(val)
                offset += 8
            }

            var maskKey: [UInt8] = []
            if masked {
                guard buffer.count >= offset + 4 else { break }
                maskKey = [buffer[offset], buffer[offset + 1], buffer[offset + 2], buffer[offset + 3]]
                offset += 4
            }

            guard buffer.count >= offset + payloadLen else { break }
            var payload = buffer.subdata(in: offset..<(offset + payloadLen))
            buffer.removeSubrange(0..<(offset + payloadLen))

            if masked && maskKey.count == 4 {
                for i in 0..<payload.count {
                    payload[i] ^= maskKey[i & 3]
                }
            }
            frames.append(WSFrame(fin: fin, opcode: opcode, payload: payload))
        }
        return frames
    }
}

// MARK: - Bidirectional PC <-> iPhone Bridge Protocol Messages

public struct WSBridgeCommand: Decodable, Sendable {
    public let id: String?
    public let type: String

    // BLE raw operations
    public let alias: String?
    public let service: String?
    public let characteristic: String?
    public let hex: String?
    public let base64: String?
    public let utf8: String?
    public let mode: BLEWriteMode?
    public let enabled: Bool?

    // Script action dispatch
    public let action: String?
    public let value: AnyValue?

    // Device control
    public let deviceId: String?

    // Inline hot reload over WS
    public let packageBase64: String?
}

public struct WSBridgeEventEnvelope: Encodable, Sendable {
    public let type: String
    public let timestamp: String
    public let id: String?
    public let ok: Bool?
    public let error: String?
    public let detail: String?

    // BLE Packet Fields
    public let service: String?
    public let characteristic: String?
    public let alias: String?
    public let hex: String?
    public let utf8: String?
    public let base64: String?
    public let length: Int?
    public let decoded: [String: AnyValue]?

    // State / Profile Snapshot Fields
    public let deviceName: String?
    public let bleConnected: Bool?
    public let mtu: Int?
    public let profileId: String?
    public let profileName: String?
    public let revision: String?
    public let wsClients: Int?
    public let devices: [BLEDeviceSummary]?

    public init(
        type: String,
        id: String? = nil,
        ok: Bool? = nil,
        error: String? = nil,
        detail: String? = nil,
        service: String? = nil,
        characteristic: String? = nil,
        alias: String? = nil,
        hex: String? = nil,
        utf8: String? = nil,
        base64: String? = nil,
        length: Int? = nil,
        decoded: [String: AnyValue]? = nil,
        deviceName: String? = nil,
        bleConnected: Bool? = nil,
        mtu: Int? = nil,
        profileId: String? = nil,
        profileName: String? = nil,
        revision: String? = nil,
        wsClients: Int? = nil,
        devices: [BLEDeviceSummary]? = nil
    ) {
        self.type = type
        self.timestamp = Self.isoFormatter.string(from: Date())
        self.id = id
        self.ok = ok
        self.error = error
        self.detail = detail
        self.service = service
        self.characteristic = characteristic
        self.alias = alias
        self.hex = hex
        self.utf8 = utf8
        self.base64 = base64
        self.length = length
        self.decoded = decoded
        self.deviceName = deviceName
        self.bleConnected = bleConnected
        self.mtu = mtu
        self.profileId = profileId
        self.profileName = profileName
        self.revision = revision
        self.wsClients = wsClients
        self.devices = devices
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    public func toJSONString() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        guard let data = try? enc.encode(self), let str = String(data: data, encoding: .utf8) else {
            return "{\"type\":\"error\"}"
        }
        return str
    }
}
