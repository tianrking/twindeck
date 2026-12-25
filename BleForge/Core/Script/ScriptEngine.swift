import Foundation

public struct ScriptEncodeResult: Equatable, Sendable {
    public let target: String?
    public let bytes: [UInt8]
    public let logs: [String]

    public init(target: String? = nil, bytes: [UInt8], logs: [String] = []) {
        self.target = target
        self.bytes = bytes
        self.logs = logs
    }
}

public struct ScriptDecodeResult: Equatable, Sendable {
    public let values: [String: AnyValue]
    public let logs: [String]

    public init(values: [String: AnyValue], logs: [String] = []) {
        self.values = values
        self.logs = logs
    }
}

public enum ScriptEngineError: LocalizedError, Equatable {
    case syntaxError(String)
    case runtimeError(String)
    case missingFunction(String)
    case invalidReturnType(String)
    case notLoaded

    public var errorDescription: String? {
        switch self {
        case .syntaxError(let msg): return "脚本语法错误: \(msg)"
        case .runtimeError(let msg): return "脚本运行错误: \(msg)"
        case .missingFunction(let name): return "脚本未定义函数: \(name)"
        case .invalidReturnType(let msg): return "脚本返回值格式无效: \(msg)"
        case .notLoaded: return "脚本引擎尚未加载"
        }
    }
}

public protocol ScriptEngine: AnyObject {
    var kind: ScriptRuntimeKind { get }
    func validateSyntax(_ script: String) throws
    func load(script: String) throws
    func encode(action: String, value: AnyValue, state: [String: AnyValue]) throws -> ScriptEncodeResult?
    func decode(alias: String, bytes: [UInt8], state: [String: AnyValue]) throws -> ScriptDecodeResult
}

public enum ProtocolCryptoHelper {
    /// CRC-16/MODBUS (poly 0xA001, init 0xFFFF)
    public static func crc16Modbus(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for b in bytes {
            crc ^= UInt16(b)
            for _ in 0..<8 {
                if (crc & 0x0001) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    /// CRC-8/MAXIM (poly 0x8C reflected, init 0x00)
    public static func crc8Maxim(_ bytes: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0x00
        for b in bytes {
            crc ^= b
            for _ in 0..<8 {
                if (crc & 0x01) != 0 {
                    crc = (crc >> 1) ^ 0x8C
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    public static func toHex(_ bytes: [UInt8], separator: String = " ") -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: separator)
    }

    public static func fromHex(_ text: String) -> [UInt8] {
        let cleaned = text
            .replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
            .filter { $0.isHexDigit }
        guard cleaned.count >= 2 else { return [] }
        var result: [UInt8] = []
        result.reserveCapacity(cleaned.count / 2)
        var idx = cleaned.startIndex
        while cleaned.distance(from: idx, to: cleaned.endIndex) >= 2 {
            let next = cleaned.index(idx, offsetBy: 2)
            if let byte = UInt8(cleaned[idx..<next], radix: 16) {
                result.append(byte)
            }
            idx = next
        }
        return result
    }
}
