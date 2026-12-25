import CryptoKit
import Foundation

public struct SelfDescribingMeta: Equatable, Sendable {
    public let formatVersion: UInt16
    public let flags: UInt16
    public let totalSize: UInt32
    public let chunkSize: UInt16
    public let totalChunks: UInt16
    public let sha256: Data

    public var isGzipped: Bool { (flags & 0x0001) != 0 }

    public static func parse(_ data: Data) throws -> SelfDescribingMeta {
        guard data.count >= 48 else {
            throw SelfDescribingError.invalidMeta("Meta 头长度不足 48 字节（实际 \(data.count) B）")
        }
        let magic = data.subdata(in: 0..<4)
        guard magic == Data([0x42, 0x46, 0x50, 0x31]) else { // "BFP1"
            throw SelfDescribingError.invalidMeta("Magic 不匹配，期望 BFP1")
        }
        let version = data.readUInt16LE(at: 4)
        guard version == 1 else {
            throw SelfDescribingError.invalidMeta("不支持的自描述格式版本: \(version)")
        }
        let flags = data.readUInt16LE(at: 6)
        let totalSize = data.readUInt32LE(at: 8)
        let chunkSize = data.readUInt16LE(at: 12)
        let totalChunks = data.readUInt16LE(at: 14)
        let sha256 = data.subdata(in: 16..<48)

        guard totalSize > 0, chunkSize > 0, totalChunks > 0 else {
            throw SelfDescribingError.invalidMeta("Meta 尺寸字段为 0")
        }

        return SelfDescribingMeta(
            formatVersion: version,
            flags: flags,
            totalSize: totalSize,
            chunkSize: chunkSize,
            totalChunks: totalChunks,
            sha256: sha256
        )
    }

    public static func encode(payload: Data, chunkSize: UInt16, gzipped: Bool) -> Data {
        let totalChunks = UInt16((payload.count + Int(chunkSize) - 1) / Int(chunkSize))
        let digest = Data(SHA256.hash(data: payload))
        var meta = Data(capacity: 48)
        meta.append(contentsOf: [0x42, 0x46, 0x50, 0x31])
        meta.appendLittleEndian(UInt16(1))
        meta.appendLittleEndian(UInt16(gzipped ? 1 : 0))
        meta.appendLittleEndian(UInt32(payload.count))
        meta.appendLittleEndian(chunkSize)
        meta.appendLittleEndian(totalChunks)
        meta.append(digest)
        return meta
    }
}

public enum SelfDescribingError: LocalizedError, Equatable {
    case invalidMeta(String)
    case checksumMismatch
    case transferTimeout(missingCount: Int)
    case decodeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidMeta(let msg): return "自描述元信息无效: \(msg)"
        case .checksumMismatch: return "SHA-256 校验失败，硬件传输数据已损坏"
        case .transferTimeout(let count): return "分片读取超时（仍缺失 \(count) 片）"
        case .decodeFailed(let msg): return "自描述配置包解析失败: \(msg)"
        }
    }
}

public enum SelfDescribingProgress: Equatable, Sendable {
    case idle
    case readingMeta
    case downloading(received: Int, total: Int)
    case verifying
    case completed(profileName: String, revision: String)
    case failed(String)

    public var isBusy: Bool {
        switch self {
        case .readingMeta, .downloading, .verifying: return true
        default: return false
        }
    }

    public var fraction: Double {
        switch self {
        case .idle: return 0
        case .readingMeta: return 0.05
        case .downloading(let r, let t): return t > 0 ? 0.1 + 0.85 * (Double(r) / Double(t)) : 0.1
        case .verifying: return 0.96
        case .completed: return 1.0
        case .failed: return 0
        }
    }
}

/// Channel 2 state machine: reads Meta + streams/retries chunks over GATT, validates SHA-256,
/// decompresses GZIP if flagged, and yields a ready-to-hot-swap ProfilePackage.
public final class SelfDescribingLoader {
    public var onProgressChanged: ((SelfDescribingProgress) -> Void)?
    public var onCompleted: ((ProfilePackage) -> Void)?
    public var onFailed: ((Error) -> Void)?
    public var onLog: ((LogDirection, String, String, String?) -> Void)?

    private let queue = DispatchQueue(label: "eu.w0x7ce.bleforge.self-describing", qos: .userInitiated)
    private weak var transport: BLETransport?
    private var meta: SelfDescribingMeta?
    private var chunks: [UInt16: Data] = [:]
    private var retryRound = 0
    private let maxRetryRounds = 3
    private var stallTimer: DispatchSourceTimer?
    private var isActive = false

    public init() {}

    deinit {
        stallTimer?.cancel()
    }

    public func start(using transport: BLETransport) {
        queue.async { [weak self] in
            guard let self else { return }
            self.cancelLocked()
            self.transport = transport
            self.isActive = true
            self.meta = nil
            self.chunks.removeAll()
            self.retryRound = 0

            self.emitProgress(.readingMeta)
            self.emitLog(.system, "BLE-DESC", "启动通道 2 自描述拉取：订阅数据特征值并读取 Meta 头…")

            do {
                try transport.setNotify(
                    serviceUUID: BleForgeUUIDs.selfDescribingService,
                    characteristicUUID: BleForgeUUIDs.selfDescribingData,
                    enabled: true
                )
                try transport.read(
                    serviceUUID: BleForgeUUIDs.selfDescribingService,
                    characteristicUUID: BleForgeUUIDs.selfDescribingMeta
                )
                self.armStallTimer(seconds: 4.0)
            } catch {
                self.failLocked(error)
            }
        }
    }

    public func cancel() {
        queue.async { [weak self] in
            self?.cancelLocked()
            self?.emitProgress(.idle)
        }
    }

    /// Feed incoming BLE characteristic updates; returns true if consumed by Channel 2 loader.
    @discardableResult
    public func handleCharacteristicUpdate(serviceUUID: String, characteristicUUID: String, data: Data) -> Bool {
        let ch = characteristicUUID.uppercased()
        guard ch == BleForgeUUIDs.selfDescribingMeta || ch == BleForgeUUIDs.selfDescribingData else {
            return false
        }

        queue.async { [weak self] in
            guard let self, self.isActive else { return }
            if ch == BleForgeUUIDs.selfDescribingMeta {
                self.handleMeta(data)
            } else if ch == BleForgeUUIDs.selfDescribingData {
                self.handleDataChunk(data)
            }
        }
        return true
    }

    // MARK: - Internal State Machine

    private func handleMeta(_ data: Data) {
        do {
            let parsed = try SelfDescribingMeta.parse(data)
            self.meta = parsed
            self.chunks.removeAll(keepingCapacity: true)
            self.emitLog(.system, "BLE-DESC", "Meta 就绪：\(parsed.totalSize) B, \(parsed.totalChunks) 片, gzip=\(parsed.isGzipped)")
            self.emitProgress(.downloading(received: 0, total: Int(parsed.totalChunks)))

            // Request streaming all chunks by writing 0xFFFF to Control characteristic
            var cmd = Data()
            cmd.appendLittleEndian(UInt16(0xFFFF))
            try self.transport?.write(
                serviceUUID: BleForgeUUIDs.selfDescribingService,
                characteristicUUID: BleForgeUUIDs.selfDescribingControl,
                data: cmd,
                mode: .withResponse
            )
            self.armStallTimer(seconds: 2.5)
        } catch {
            self.failLocked(error)
        }
    }

    private func handleDataChunk(_ data: Data) {
        guard let meta, data.count >= 2 else { return }
        let idx = data.readUInt16LE(at: 0)
        guard idx < meta.totalChunks else { return }

        let payload = data.subdata(in: 2..<data.count)
        chunks[idx] = payload
        emitProgress(.downloading(received: chunks.count, total: Int(meta.totalChunks)))

        if chunks.count == Int(meta.totalChunks) {
            finalizeTransfer(meta: meta)
        } else {
            armStallTimer(seconds: 1.5)
        }
    }

    private func armStallTimer(seconds: Double) {
        stallTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + seconds)
        timer.setEventHandler { [weak self] in
            self?.handleStallTimeout()
        }
        timer.resume()
        stallTimer = timer
    }

    private func handleStallTimeout() {
        guard isActive else { return }
        guard let meta else {
            failLocked(SelfDescribingError.transferTimeout(missingCount: 1))
            return
        }

        let missing = (0..<meta.totalChunks).filter { chunks[$0] == nil }
        if missing.isEmpty {
            finalizeTransfer(meta: meta)
            return
        }

        if retryRound >= maxRetryRounds {
            failLocked(SelfDescribingError.transferTimeout(missingCount: missing.count))
            return
        }

        retryRound += 1
        emitLog(.system, "BLE-DESC", "检测到缺失 \(missing.count) 个分片，开始第 \(retryRound) 轮按片补传…")
        for idx in missing {
            var cmd = Data()
            cmd.appendLittleEndian(idx)
            try? transport?.write(
                serviceUUID: BleForgeUUIDs.selfDescribingService,
                characteristicUUID: BleForgeUUIDs.selfDescribingControl,
                data: cmd,
                mode: .withResponse
            )
        }
        armStallTimer(seconds: 2.5)
    }

    private func finalizeTransfer(meta: SelfDescribingMeta) {
        stallTimer?.cancel()
        stallTimer = nil
        emitProgress(.verifying)

        var assembled = Data(capacity: Int(meta.totalSize))
        for idx in 0..<meta.totalChunks {
            guard let part = chunks[idx] else {
                failLocked(SelfDescribingError.transferTimeout(missingCount: 1))
                return
            }
            assembled.append(part)
        }
        if assembled.count > Int(meta.totalSize) {
            assembled = assembled.prefix(Int(meta.totalSize))
        }

        let digest = Data(SHA256.hash(data: assembled))
        guard digest == meta.sha256 else {
            failLocked(SelfDescribingError.checksumMismatch)
            return
        }

        do {
            let pkg = try ProfilePackage.decodeBinary(assembled, overrideSource: .bleSelfDescribing)
            isActive = false
            emitProgress(.completed(profileName: pkg.manifest.name, revision: pkg.revision))
            emitLog(.system, "BLE-DESC", "自描述加载校验通过：\(pkg.manifest.name) (rev=\(pkg.revision))")
            DispatchQueue.main.async { [weak self] in
                self?.onCompleted?(pkg)
            }
        } catch {
            failLocked(SelfDescribingError.decodeFailed(error.localizedDescription))
        }
    }

    private func failLocked(_ error: Error) {
        cancelLocked()
        emitProgress(.failed(error.localizedDescription))
        emitLog(.error, "BLE-DESC", error.localizedDescription)
        DispatchQueue.main.async { [weak self] in
            self?.onFailed?(error)
        }
    }

    private func cancelLocked() {
        isActive = false
        stallTimer?.cancel()
        stallTimer = nil
        meta = nil
        chunks.removeAll()
    }

    private func emitProgress(_ progress: SelfDescribingProgress) {
        DispatchQueue.main.async { [weak self] in
            self?.onProgressChanged?(progress)
        }
    }

    private func emitLog(_ dir: LogDirection, _ tag: String, _ msg: String, _ hex: String? = nil) {
        DispatchQueue.main.async { [weak self] in
            self?.onLog?(dir, tag, msg, hex)
        }
    }
}

private extension Data {
    func readUInt16LE(at offset: Int) -> UInt16 {
        UInt16(self[startIndex + offset]) | (UInt16(self[startIndex + offset + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[startIndex + offset])
            | (UInt32(self[startIndex + offset + 1]) << 8)
            | (UInt32(self[startIndex + offset + 2]) << 16)
            | (UInt32(self[startIndex + offset + 3]) << 24)
    }
}
