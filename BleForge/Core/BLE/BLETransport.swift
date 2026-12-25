import Foundation

public enum BleForgeUUIDs {
    /// Channel 2: Self-Describing Profile Service & Characteristics
    public static let selfDescribingService = "BF000001-7CE0-4B1E-8F00-000000000001"
    public static let selfDescribingMeta    = "BF000002-7CE0-4B1E-8F00-000000000001"
    public static let selfDescribingControl = "BF000003-7CE0-4B1E-8F00-000000000001"
    public static let selfDescribingData    = "BF000004-7CE0-4B1E-8F00-000000000001"

    /// Built-in Robot Demo Service
    public static let robotService = "BF000100-7CE0-4B1E-8F00-000000000001"
    public static let robotTX      = "BF000101-7CE0-4B1E-8F00-000000000001"
    public static let robotRX      = "BF000102-7CE0-4B1E-8F00-000000000001"

    /// Built-in Sensor Demo Service
    public static let sensorService = "BF000200-7CE0-4B1E-8F00-000000000001"
    public static let sensorTX      = "BF000201-7CE0-4B1E-8F00-000000000001"
    public static let sensorRX      = "BF000202-7CE0-4B1E-8F00-000000000001"

    /// Built-in 6-DOF Robotic Arm Service
    public static let armService = "BF000300-7CE0-4B1E-8F00-000000000001"
    public static let armTX      = "BF000301-7CE0-4B1E-8F00-000000000001"
    public static let armRX      = "BF000302-7CE0-4B1E-8F00-000000000001"

    /// Built-in PX4 / MAVLink v2 BLE Telemetry Bridge Service
    public static let mavlinkService = "BF000400-7CE0-4B1E-8F00-000000000001"
    public static let mavlinkTX      = "BF000401-7CE0-4B1E-8F00-000000000001"
    public static let mavlinkRX      = "BF000402-7CE0-4B1E-8F00-000000000001"

    /// Standard Nordic UART Service (NUS)
    public static let nusService = "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"
    public static let nusRX      = "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"
    public static let nusTX      = "6E400003-B5A3-F393-E0A9-E50E24DCCA9E"
}

public struct BLEDeviceSummary: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let rssi: Int
    public let advertisedServices: [String]
    public let supportsSelfDescribing: Bool
    public let isSimulated: Bool

    public init(
        id: UUID,
        name: String,
        rssi: Int,
        advertisedServices: [String] = [],
        supportsSelfDescribing: Bool = false,
        isSimulated: Bool = false
    ) {
        self.id = id
        self.name = name
        self.rssi = rssi
        self.advertisedServices = advertisedServices
        self.supportsSelfDescribing = supportsSelfDescribing
        self.isSimulated = isSimulated
    }
}

public struct BLECharacteristicProperties: OptionSet, Equatable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let read                 = BLECharacteristicProperties(rawValue: 1 << 0)
    public static let write                = BLECharacteristicProperties(rawValue: 1 << 1)
    public static let writeWithoutResponse = BLECharacteristicProperties(rawValue: 1 << 2)
    public static let notify               = BLECharacteristicProperties(rawValue: 1 << 3)
    public static let indicate             = BLECharacteristicProperties(rawValue: 1 << 4)

    public var badges: [String] {
        var result: [String] = []
        if contains(.read) { result.append("R") }
        if contains(.write) { result.append("W") }
        if contains(.writeWithoutResponse) { result.append("WNR") }
        if contains(.notify) { result.append("N") }
        if contains(.indicate) { result.append("I") }
        return result
    }
}

public struct BLECharacteristicInfo: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(serviceUUID.uppercased())::\(uuid.uppercased())" }
    public let serviceUUID: String
    public let uuid: String
    public let properties: BLECharacteristicProperties
    public var isNotifying: Bool
    public var lastValue: Data?

    public init(
        serviceUUID: String,
        uuid: String,
        properties: BLECharacteristicProperties,
        isNotifying: Bool = false,
        lastValue: Data? = nil
    ) {
        self.serviceUUID = serviceUUID.uppercased()
        self.uuid = uuid.uppercased()
        self.properties = properties
        self.isNotifying = isNotifying
        self.lastValue = lastValue
    }
}

public struct BLEServiceInfo: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { uuid.uppercased() }
    public let uuid: String
    public var characteristics: [BLECharacteristicInfo]

    public init(uuid: String, characteristics: [BLECharacteristicInfo] = []) {
        self.uuid = uuid.uppercased()
        self.characteristics = characteristics
    }
}

public enum BLEConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(String)
    case connected(BLEDeviceSummary)
    case failed(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var connectedDevice: BLEDeviceSummary? {
        if case .connected(let dev) = self { return dev }
        return nil
    }
}

public enum BLETransportError: LocalizedError {
    case bluetoothUnavailable(String)
    case notConnected
    case deviceNotFound
    case characteristicNotFound(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .bluetoothUnavailable(let msg): return "蓝牙不可用: \(msg)"
        case .notConnected: return "尚未连接任何 BLE 设备"
        case .deviceNotFound: return "未找到目标设备"
        case .characteristicNotFound(let uuid): return "未找到特征值: \(uuid)"
        case .writeFailed(let msg): return "蓝牙写入失败: \(msg)"
        }
    }
}

public enum BLEChunker {
    public static func split(_ data: Data, mtuPayloadSize: Int) -> [Data] {
        let size = max(20, mtuPayloadSize)
        guard !data.isEmpty else { return [] }
        if data.count <= size { return [data] }
        var chunks: [Data] = []
        chunks.reserveCapacity((data.count + size - 1) / size)
        var offset = 0
        while offset < data.count {
            let end = min(offset + size, data.count)
            chunks.append(data.subdata(in: offset..<end))
            offset = end
        }
        return chunks
    }
}

public protocol BLETransport: AnyObject {
    var onBluetoothStateChanged: ((String) -> Void)? { get set }
    var onDevicesUpdated: (([BLEDeviceSummary]) -> Void)? { get set }
    var onConnectionStateChanged: ((BLEConnectionState) -> Void)? { get set }
    var onServicesDiscovered: (([BLEServiceInfo]) -> Void)? { get set }
    var onCharacteristicUpdated: ((String, String, Data) -> Void)? { get set }
    var onLog: ((LogDirection, String, String, String?) -> Void)? { get set }

    var isScanning: Bool { get }
    var currentConnectionState: BLEConnectionState { get }
    var discoveredServices: [BLEServiceInfo] { get }
    var negotiatedWriteMTU: Int { get }

    func startScan(serviceUUIDs: [String]?)
    func stopScan()
    func connect(deviceID: UUID)
    func disconnect()
    func write(serviceUUID: String?, characteristicUUID: String, data: Data, mode: BLEWriteMode) throws
    func read(serviceUUID: String?, characteristicUUID: String) throws
    func setNotify(serviceUUID: String?, characteristicUUID: String, enabled: Bool) throws
}
