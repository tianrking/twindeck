import Foundation

public enum AnyValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case bytes([UInt8])
    case object([String: AnyValue])

    public var doubleValue: Double? {
        switch self {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .bool(let b): return b ? 1 : 0
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .double(let d): return d != 0
        case .string(let s):
            let lower = s.lowercased()
            if lower == "true" || lower == "1" || lower == "on" { return true }
            if lower == "false" || lower == "0" || lower == "off" { return false }
            return nil
        default: return nil
        }
    }

    public func formatted(precision: Int = 2) -> String {
        switch self {
        case .null: return "--"
        case .bool(let b): return b ? "ON" : "OFF"
        case .int(let i): return "\(i)"
        case .double(let d): return String(format: "%.\(max(0, precision))f", d)
        case .string(let s): return s
        case .bytes(let b): return ProtocolCryptoHelper.toHex(b)
        case .object(let map):
            return map.sorted(by: { $0.key < $1.key }).map { "\($0.key):\($0.value.formatted(precision: precision))" }.joined(separator: " ")
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? c.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? c.decode(Double.self) {
            self = .double(d)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let arr = try? c.decode([UInt8].self) {
            self = .bytes(arr)
        } else if let obj = try? c.decode([String: AnyValue].self) {
            self = .object(obj)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .bytes(let arr): try c.encode(arr)
        case .object(let obj): try c.encode(obj)
        }
    }
}

public struct ChartSample: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let value: Double

    public init(id: UUID = UUID(), timestamp: Date = Date(), value: Double) {
        self.id = id
        self.timestamp = timestamp
        self.value = value
    }
}

public enum LogDirection: String, Sendable {
    case tx = "TX"
    case rx = "RX"
    case script = "LUA/JS"
    case system = "SYS"
    case error = "ERR"
}

public struct ConsoleLogEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let direction: LogDirection
    public let tag: String
    public let message: String
    public let hexPayload: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        direction: LogDirection,
        tag: String,
        message: String,
        hexPayload: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.direction = direction
        self.tag = tag
        self.message = message
        self.hexPayload = hexPayload
    }
}

public struct HotReloadEvent: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let source: ProfileSource
    public let profileID: String
    public let revision: String
    public let succeeded: Bool
    public let errorMessage: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        source: ProfileSource,
        profileID: String,
        revision: String,
        succeeded: Bool,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.profileID = profileID
        self.revision = revision
        self.succeeded = succeeded
        self.errorMessage = errorMessage
    }
}
