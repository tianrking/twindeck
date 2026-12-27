import CryptoKit
import Foundation
import zlib

public enum ProfileSource: String, Codable, Sendable {
    case builtin
    case lan
    case relay
    case mqtt
    case bleSelfDescribing = "ble_self_describing"
    case file
    case icloud
    case editor

    public var displayName: String {
        switch self {
        case .builtin: return L10n.bi("内置模板", "Built-in")
        case .lan: return L10n.bi("局域网热重载", "LAN Hot-Reload")
        case .relay: return L10n.bi("中继服务器", "Relay")
        case .mqtt: return "MQTT"
        case .bleSelfDescribing: return L10n.bi("硬件 BLE 自描述", "BLE Self-Describing")
        case .file: return L10n.bi("文件 / 离线缓存", "File / Offline")
        case .icloud: return "iCloud Drive"
        case .editor: return L10n.bi("内置编辑器", "In-App Editor")
        }
    }
}

public struct ProfilePackage: Codable, Equatable, Identifiable, Sendable {
    public var id: String { manifest.id }
    public var formatVersion: Int
    public var manifest: ProfileManifest
    public var script: String
    /// Optional raw standard ROS URDF XML string hot-loaded with the package
    public var urdf: String?
    /// Optional embedded binary/ASCII STL mesh assets keyed by filename (e.g. "base.stl")
    public var assets: [String: Data]?
    public var revision: String
    public var updatedAt: Date
    public var source: ProfileSource

    public init(
        formatVersion: Int = 1,
        manifest: ProfileManifest,
        script: String = "",
        urdf: String? = nil,
        assets: [String: Data]? = nil,
        revision: String = ProfilePackage.makeRevision(),
        updatedAt: Date = Date(),
        source: ProfileSource = .builtin
    ) {
        self.formatVersion = formatVersion
        self.manifest = manifest
        self.script = script
        self.urdf = urdf
        self.assets = assets
        self.revision = revision
        self.updatedAt = updatedAt
        self.source = source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
        self.manifest = try c.decode(ProfileManifest.self, forKey: .manifest)
        self.script = try c.decodeIfPresent(String.self, forKey: .script) ?? ""
        self.urdf = try c.decodeIfPresent(String.self, forKey: .urdf)
        self.assets = try c.decodeIfPresent([String: Data].self, forKey: .assets)
        self.revision = try c.decodeIfPresent(String.self, forKey: .revision) ?? ProfilePackage.makeRevision()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.source = try c.decodeIfPresent(ProfileSource.self, forKey: .source) ?? .file
    }

    /// Resolves either declarative `manifest.customRig` or parses embedded ROS `urdf` XML.
    public func resolvedCustomRig() -> CustomRigSpec? {
        if let rig = manifest.customRig {
            return rig
        }
        if let xml = urdf, !xml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return try? URDFParser.parse(xmlString: xml)
        }
        return nil
    }

    public func validateRig() throws {
        if let rig = manifest.customRig {
            try rig.validateTree()
        } else if let xml = urdf, !xml.isEmpty {
            _ = try URDFParser.parse(xmlString: xml)
        }
    }

    /// Aggregates declared joint widgets AND any movable joints discovered dynamically from URDF / customRig.
    public func effectiveJointSpecs() -> [JointAxisSpec] {
        var specs = manifest.allJointSpecs()
        var seen = Set(specs.map(\.id))
        if let rig = resolvedCustomRig() {
            for auto in rig.autoJointAxisSpecs() where seen.insert(auto.id).inserted {
                specs.append(auto)
            }
        }
        return specs
    }

    /// Stable signature identifying the 3D scene structure for automatic SceneKit hot-rebuild.
    public var rigSignature: String {
        let base = manifest.model3D?.rawValue ?? "none"
        let hasDyn = (manifest.customRig != nil || urdf != nil) ? "dyn" : "std"
        let assetCount = assets?.count ?? 0
        return "\(manifest.id)::\(revision)::\(base)::\(hasDyn)::\(assetCount)"
    }

    public static func makeRevision() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date())
    }

    public static var jsonEncoder: JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return enc
    }

    public static var jsonDecoder: JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }

    public func encodeJSONData() throws -> Data {
        try Self.jsonEncoder.encode(self)
    }

    public func encodeBinary(compressed: Bool = true) throws -> Data {
        let raw = try encodeJSONData()
        return compressed ? try GzipCodec.compress(raw) : raw
    }

    public static func decodeBinary(_ data: Data, overrideSource: ProfileSource? = nil) throws -> ProfilePackage {
        let payload: Data
        if GzipCodec.isGzipped(data) {
            payload = try GzipCodec.decompress(data)
        } else {
            payload = data
        }
        var pkg = try Self.jsonDecoder.decode(ProfilePackage.self, from: payload)
        if let overrideSource {
            pkg.source = overrideSource
        }
        return pkg
    }

    public func contentSHA256() -> Data {
        let raw = (try? encodeJSONData()) ?? Data()
        return Data(SHA256.hash(data: raw))
    }

    public func contentSHA256Hex() -> String {
        contentSHA256().map { String(format: "%02x", $0) }.joined()
    }
}

public enum GzipError: LocalizedError {
    case compressionFailed(Int32)
    case decompressionFailed(Int32)
    case emptyInput

    public var errorDescription: String? {
        switch self {
        case .compressionFailed(let code): return "GZIP 压缩失败 (zlib code: \(code))"
        case .decompressionFailed(let code): return "GZIP 解压失败 (zlib code: \(code))"
        case .emptyInput: return "GZIP 输入数据为空"
        }
    }
}

public enum GzipCodec {
    public static func isGzipped(_ data: Data) -> Bool {
        data.count >= 2 && data[data.startIndex] == 0x1F && data[data.index(after: data.startIndex)] == 0x8B
    }

    public static func compress(_ data: Data, level: Int32 = Z_DEFAULT_COMPRESSION) throws -> Data {
        guard !data.isEmpty else { return Data() }

        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            level,
            Z_DEFLATED,
            MAX_WBITS + 16, // RFC 1952 GZIP wrapper
            MAX_MEM_LEVEL,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw GzipError.compressionFailed(initStatus)
        }
        defer { deflateEnd(&stream) }

        var output = Data(capacity: max(64, data.count / 2))
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        try data.withUnsafeBytes { rawInput in
            guard let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress else {
                throw GzipError.emptyInput
            }
            stream.next_in = UnsafeMutablePointer(mutating: basePtr)
            stream.avail_in = uInt(data.count)

            var status: Int32 = Z_OK
            repeat {
                status = buffer.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(buffer, count: produced)
                }
            } while status == Z_OK

            guard status == Z_STREAM_END else {
                throw GzipError.compressionFailed(status)
            }
        }
        return output
    }

    public static func decompress(_ data: Data) throws -> Data {
        guard !data.isEmpty else { throw GzipError.emptyInput }

        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            MAX_WBITS + 32, // Auto-detect gzip/zlib header
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw GzipError.decompressionFailed(initStatus)
        }
        defer { inflateEnd(&stream) }

        var output = Data(capacity: min(data.count, 4 * 1024 * 1024))
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        try data.withUnsafeBytes { rawInput in
            guard let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress else {
                throw GzipError.emptyInput
            }
            stream.next_in = UnsafeMutablePointer(mutating: basePtr)
            stream.avail_in = uInt(data.count)

            var status: Int32 = Z_OK
            repeat {
                status = buffer.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(buffer, count: produced)
                }
                guard output.count <= 64 * 1024 * 1024 else {
                    throw GzipError.decompressionFailed(Z_MEM_ERROR)
                }
                if status != Z_OK && status != Z_STREAM_END {
                    throw GzipError.decompressionFailed(status)
                }
            } while status != Z_STREAM_END
        }
        return output
    }
}
