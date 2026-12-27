import Foundation

public enum WiFiTransportKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case mavlinkUDP = "mavlink_udp"
    case rawUDP = "raw_udp"
    case rawTCP = "raw_tcp"
    case rosBridgeWS = "rosbridge_ws"

    public var id: String { rawValue }

    public var defaultPort: UInt16 {
        switch self {
        case .mavlinkUDP: return 14550
        case .rawUDP: return 9000
        case .rawTCP: return 9000
        case .rosBridgeWS: return 9090
        }
    }

    public var localizedName: String {
        switch self {
        case .mavlinkUDP: return L10n.bi("PX4 MAVLink UDP", "PX4 MAVLink UDP")
        case .rawUDP: return L10n.bi("原始 UDP Socket", "Raw UDP Socket")
        case .rawTCP: return L10n.bi("原始 TCP Socket", "Raw TCP Socket")
        case .rosBridgeWS: return L10n.bi("ROSBridge WS", "ROSBridge WS")
        }
    }

    public var shortBadge: String {
        switch self {
        case .mavlinkUDP: return "MAVLINK UDP"
        case .rawUDP: return "UDP"
        case .rawTCP: return "TCP"
        case .rosBridgeWS: return "ROS2 WS"
        }
    }

    public var symbolName: String {
        switch self {
        case .mavlinkUDP: return "airplane.circle.fill"
        case .rawUDP: return "wave.3.forward.circle.fill"
        case .rawTCP: return "cable.connector"
        case .rosBridgeWS: return "point.3.connected.trianglepath.dotted"
        }
    }
}

public enum WiFiConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(String)
    case connected(String)
    case failed(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var statusText: String {
        switch self {
        case .disconnected: return L10n.bi("未连接", "Disconnected")
        case .connecting(let msg): return L10n.bi("连接中: \(msg)", "Connecting: \(msg)")
        case .connected(let msg): return msg
        case .failed(let msg): return L10n.bi("失败: \(msg)", "Failed: \(msg)")
        }
    }
}

public struct WiFiTransportConfig: Codable, Equatable, Sendable {
    public var kind: WiFiTransportKind
    public var host: String
    public var port: UInt16
    public var rosJointStatesTopic: String
    public var rosJointCommandTopic: String
    public var rosTrajectoryTopic: String
    public var rosCmdVelTopic: String
    public var autoReconnect: Bool

    public init(
        kind: WiFiTransportKind = .rosBridgeWS,
        host: String = "192.168.1.100",
        port: UInt16 = 9090,
        rosJointStatesTopic: String = "/joint_states",
        rosJointCommandTopic: String = "/joint_commands",
        rosTrajectoryTopic: String = "/joint_trajectory",
        rosCmdVelTopic: String = "/cmd_vel",
        autoReconnect: Bool = false
    ) {
        self.kind = kind
        self.host = host
        self.port = port
        self.rosJointStatesTopic = rosJointStatesTopic
        self.rosJointCommandTopic = rosJointCommandTopic
        self.rosTrajectoryTopic = rosTrajectoryTopic
        self.rosCmdVelTopic = rosCmdVelTopic
        self.autoReconnect = autoReconnect
    }
}

public protocol WiFiTransportProtocol: AnyObject {
    var kind: WiFiTransportKind { get }
    var state: WiFiConnectionState { get }
    var onStateChanged: ((WiFiConnectionState) -> Void)? { get set }
    var onDataReceived: ((Data) -> Void)? { get set }
    var onTelemetryDecoded: (([String: AnyValue]) -> Void)? { get set }
    var onJointStatesReceived: (([String: Double]) -> Void)? { get set }
    var onLog: ((LogDirection, String, String, String?) -> Void)? { get set }

    func connect(config: WiFiTransportConfig)
    func disconnect()
    func send(_ data: Data)
}
