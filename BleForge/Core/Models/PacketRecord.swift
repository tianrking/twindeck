import Foundation

public enum PacketDirection: String, Codable, CaseIterable, Sendable {
    case rx = "BLE RX"
    case tx = "BLE TX"
    case wsIn = "WS→BLE"
    case wsOut = "BLE→WS"
}

public struct BLEPacketRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let sequence: Int
    public let timestamp: Date
    public let direction: PacketDirection
    public let serviceUUID: String
    public let characteristicUUID: String
    public let alias: String
    public let hex: String
    public let utf8Preview: String
    public let byteCount: Int
    public let decodedSummary: String?

    public init(
        id: UUID = UUID(),
        sequence: Int,
        timestamp: Date = Date(),
        direction: PacketDirection,
        serviceUUID: String,
        characteristicUUID: String,
        alias: String,
        bytes: [UInt8],
        decodedSummary: String? = nil
    ) {
        self.id = id
        self.sequence = sequence
        self.timestamp = timestamp
        self.direction = direction
        self.serviceUUID = serviceUUID
        self.characteristicUUID = characteristicUUID
        self.alias = alias
        self.hex = ProtocolCryptoHelper.toHex(bytes)
        self.utf8Preview = Self.printableASCII(bytes)
        self.byteCount = bytes.count
        self.decodedSummary = decodedSummary
    }

    public static func printableASCII(_ bytes: [UInt8]) -> String {
        String(bytes.map { b in
            (b >= 32 && b <= 126) ? Character(UnicodeScalar(b)) : "."
        })
    }

    public static func exportJSONL(_ records: [BLEPacketRecord]) throws -> URL {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        var lines: [String] = []
        lines.reserveCapacity(records.count)
        for r in records.reversed() {
            if let data = try? enc.encode(r), let line = String(data: data, encoding: .utf8) {
                lines.append(line)
            }
        }
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("BleForgeCaptures", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let url = tmpDir.appendingPathComponent("bleforge-capture-\(ProfilePackage.makeRevision()).jsonl")
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
