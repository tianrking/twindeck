import Foundation

/// Pure-Swift ROSBridge v2 JSON protocol codec (compatible with both ROS 2 `rosbridge_suite` and ROS 1).
public enum ROSBridgeProtocol {
    private static let degToRad: Double = .pi / 180.0
    private static let radToDeg: Double = 180.0 / .pi

    public struct JointStateMessage: Equatable, Sendable {
        public let topic: String
        public let names: [String]
        /// Positions in degrees (converted from ROS SI radians).
        public let positionsDeg: [Double]
        public let velocitiesRadPerSec: [Double]
        public let efforts: [Double]

        /// Maps ROS joint names onto TwinDeck joint IDs (preserves exact name AND adds `j1..jN` fallback aliases).
        public func toJointMap() -> [String: Double] {
            var map: [String: Double] = [:]
            for (idx, name) in names.enumerated() where idx < positionsDeg.count {
                map[name] = positionsDeg[idx]
                // Convenience alias for standard panda_jointN / joint_N / jN naming
                let lower = name.lowercased()
                if lower.hasPrefix("j") && Int(lower.dropFirst()) != nil {
                    map[lower] = positionsDeg[idx]
                } else if let lastDigit = lower.last, let num = Int(String(lastDigit)),
                          num >= 1 && num <= 7,
                          (lower.contains("joint") || lower.contains("shoulder") || lower.contains("elbow") || lower.contains("wrist")) {
                    if map["j\(num)"] == nil {
                        map["j\(num)"] = positionsDeg[idx]
                    }
                }
            }
            return map
        }
    }

    public static func encodeSubscribe(
        topic: String,
        messageType: String = "sensor_msgs/JointState",
        throttleRateMs: Int = 33
    ) -> String? {
        let obj: [String: Any] = [
            "op": "subscribe",
            "topic": topic,
            "type": messageType,
            "throttle_rate": throttleRateMs
        ]
        return jsonString(obj)
    }

    public static func encodeAdvertise(
        topic: String,
        messageType: String
    ) -> String? {
        let obj: [String: Any] = [
            "op": "advertise",
            "topic": topic,
            "type": messageType
        ]
        return jsonString(obj)
    }

    /// Encodes a `sensor_msgs/JointState` publish message (converts TwinDeck degrees → ROS radians).
    public static func encodeJointStatePublish(
        topic: String,
        jointsDeg: [String: Double],
        inRadians: Bool = false,
        linearIDs: Set<String> = []
    ) -> String? {
        let sorted = jointsDeg.sorted { $0.key < $1.key }
        let names = sorted.map(\.key)
        let positions = sorted.map { inRadians || linearIDs.contains($0.key) ? $0.value : ($0.value * degToRad) }
        let obj: [String: Any] = [
            "op": "publish",
            "topic": topic,
            "msg": [
                "name": names,
                "position": positions
            ]
        ]
        return jsonString(obj)
    }

    /// Encodes a `trajectory_msgs/JointTrajectory` publish message directly from a `PlannedTrajectory`.
    public static func encodeJointTrajectoryPublish(
        topic: String,
        trajectory: PlannedTrajectory,
        maxPoints: Int = 60,
        linearIDs: Set<String> = []
    ) -> String? {
        let names = trajectory.jointIDs
        guard !names.isEmpty, !trajectory.samples.isEmpty else { return nil }

        let last = trajectory.samples.count - 1
        let count = min(last + 1, max(2, maxPoints))
        func scale(_ id: String) -> Double { linearIDs.contains(id) ? 1 : degToRad }
        var points: [[String: Any]] = []
        for i in 0..<count {
            let idx = i * last / max(1, count - 1)
            let s = trajectory.samples[idx]
            guard s.time.isFinite, s.time >= 0, s.time < Double(Int32.max) else { return nil }
            let sec = Int(floor(s.time))
            let nsec = Int((s.time - Double(sec)) * 1_000_000_000.0)
            points.append([
                "positions": names.map { (s.positions[$0] ?? 0) * scale($0) },
                "velocities": names.map { (s.velocities[$0] ?? 0) * scale($0) },
                "accelerations": names.map { (s.accelerations[$0] ?? 0) * scale($0) },
                "time_from_start": ["sec": sec, "nanosec": nsec]
            ])
        }

        let obj: [String: Any] = [
            "op": "publish",
            "topic": topic,
            "msg": [
                "joint_names": names,
                "points": points
            ]
        ]
        return jsonString(obj)
    }

    /// Encodes a `geometry_msgs/Twist` publish message for mobile bases / drones.
    public static func encodeTwistPublish(
        topic: String,
        linearX: Double,
        linearY: Double = 0,
        linearZ: Double = 0,
        angularZ: Double = 0
    ) -> String? {
        let obj: [String: Any] = [
            "op": "publish",
            "topic": topic,
            "msg": [
                "linear": ["x": linearX, "y": linearY, "z": linearZ],
                "angular": ["x": 0.0, "y": 0.0, "z": angularZ]
            ]
        ]
        return jsonString(obj)
    }

    /// Parses an incoming ROSBridge publish message containing `sensor_msgs/JointState`.
    public static func decodeJointState(from text: String) -> JointStateMessage? {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["op"] as? String) == "publish",
              let topic = root["topic"] as? String,
              let msg = root["msg"] as? [String: Any],
              let names = msg["name"] as? [String],
              let positionsRad = msg["position"] as? [NSNumber] else {
            return nil
        }

        let posDeg = positionsRad.map { $0.doubleValue * radToDeg }
        let vel = (msg["velocity"] as? [NSNumber])?.map(\.doubleValue) ?? []
        let eff = (msg["effort"] as? [NSNumber])?.map(\.doubleValue) ?? []
        return JointStateMessage(
            topic: topic,
            names: names,
            positionsDeg: posDeg,
            velocitiesRadPerSec: vel,
            efforts: eff
        )
    }

    private static func jsonString(_ obj: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(obj), let data = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// Direct ROS 2 / ROS 1 `rosbridge_suite` WebSocket client (default port 9090).
/// Subscribes to `/joint_states` for live 3D twin animation and publishes `JointState`,
/// `JointTrajectory`, and `Twist` commands directly to the real robot.
public final class ROSBridgeWebSocketTransport: WiFiTransportProtocol {
    public let kind: WiFiTransportKind = .rosBridgeWS
    public private(set) var state: WiFiConnectionState = .disconnected {
        didSet { onStateChanged?(state) }
    }

    public var onStateChanged: ((WiFiConnectionState) -> Void)?
    public var onDataReceived: ((Data) -> Void)?
    public var onTelemetryDecoded: (([String: AnyValue]) -> Void)?
    public var onJointStatesReceived: (([String: Double]) -> Void)?
    public var onLog: ((LogDirection, String, String, String?) -> Void)?

    private var config: WiFiTransportConfig = WiFiTransportConfig()
    private var session: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var isActive = false

    public init() {}

    deinit {
        disconnect()
    }

    public func connect(config: WiFiTransportConfig) {
        disconnect()
        self.config = config
        let cleanHost = config.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "ws://\(cleanHost):\(config.port)") else {
            state = .failed("Invalid WebSocket URL: ws://\(cleanHost):\(config.port)")
            return
        }

        let label = "ROSBridge \(cleanHost):\(config.port)"
        state = .connecting(label)
        isActive = true

        let sess = URLSession(configuration: .default)
        session = sess
        let task = sess.webSocketTask(with: url)
        webSocketTask = task
        task.resume()

        // Verify connectivity via ping, then advertise & subscribe topics
        task.sendPing { [weak self] err in
            guard let self, self.isActive else { return }
            if let err {
                self.state = .failed(err.localizedDescription)
                self.onLog?(.error, "ROS2", "WebSocket 连接失败: \(err.localizedDescription)", nil)
                return
            }
            self.state = .connected(label)
            self.onLog?(.system, "ROS2", "已连接 \(url.absoluteString)", nil)
            self.sendInitialSubscriptions()
        }
        startReceiveLoop(task: task)
    }

    public func disconnect() {
        isActive = false
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        session?.invalidateAndCancel()
        session = nil
        if state != .disconnected {
            state = .disconnected
        }
    }

    public func send(_ data: Data) {
        if let text = String(data: data, encoding: .utf8) {
            sendJSON(text)
        } else {
            webSocketTask?.send(.data(data)) { [weak self] err in
                if let err {
                    self?.onLog?(.error, "ROS2", "WS 发送失败: \(err.localizedDescription)", nil)
                }
            }
        }
    }

    public func publishJointState(_ jointsDeg: [String: Double], linearIDs: Set<String> = []) {
        guard state.isConnected,
              let json = ROSBridgeProtocol.encodeJointStatePublish(topic: config.rosJointCommandTopic, jointsDeg: jointsDeg, linearIDs: linearIDs) else {
            return
        }
        sendJSON(json)
    }

    public func publishTrajectory(_ trajectory: PlannedTrajectory, linearIDs: Set<String> = []) {
        guard state.isConnected,
              let json = ROSBridgeProtocol.encodeJointTrajectoryPublish(topic: config.rosTrajectoryTopic, trajectory: trajectory, linearIDs: linearIDs) else {
            return
        }
        sendJSON(json)
        onLog?(.tx, "ROS2", "已发布轨迹至 \(config.rosTrajectoryTopic) (\(trajectory.samples.count) pts)", nil)
    }

    public func publishTwist(linearX: Double, linearY: Double = 0, linearZ: Double = 0, angularZ: Double = 0) {
        guard state.isConnected,
              let json = ROSBridgeProtocol.encodeTwistPublish(
                topic: config.rosCmdVelTopic,
                linearX: linearX,
                linearY: linearY,
                linearZ: linearZ,
                angularZ: angularZ
              ) else {
            return
        }
        sendJSON(json)
    }

    private func sendInitialSubscriptions() {
        if let sub = ROSBridgeProtocol.encodeSubscribe(topic: config.rosJointStatesTopic, messageType: "sensor_msgs/JointState") {
            sendJSON(sub)
        }
        if let advCmd = ROSBridgeProtocol.encodeAdvertise(topic: config.rosJointCommandTopic, messageType: "sensor_msgs/JointState") {
            sendJSON(advCmd)
        }
        if let advTraj = ROSBridgeProtocol.encodeAdvertise(topic: config.rosTrajectoryTopic, messageType: "trajectory_msgs/JointTrajectory") {
            sendJSON(advTraj)
        }
        if let advVel = ROSBridgeProtocol.encodeAdvertise(topic: config.rosCmdVelTopic, messageType: "geometry_msgs/Twist") {
            sendJSON(advVel)
        }
        onLog?(.system, "ROS2", "已订阅 \(config.rosJointStatesTopic) · 已广播 \(config.rosJointCommandTopic) / \(config.rosTrajectoryTopic)", nil)
    }

    private func sendJSON(_ text: String) {
        webSocketTask?.send(.string(text)) { [weak self] err in
            if let err {
                self?.onLog?(.error, "ROS2", "WS 发送失败: \(err.localizedDescription)", nil)
            }
        }
    }

    private func startReceiveLoop(task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self, self.isActive else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    if let d = text.data(using: .utf8) { self.onDataReceived?(d) }
                    if let js = ROSBridgeProtocol.decodeJointState(from: text) {
                        self.onJointStatesReceived?(js.toJointMap())
                    }
                case .data(let data):
                    self.onDataReceived?(data)
                    if let text = String(data: data, encoding: .utf8),
                       let js = ROSBridgeProtocol.decodeJointState(from: text) {
                        self.onJointStatesReceived?(js.toJointMap())
                    }
                @unknown default:
                    break
                }
                self.startReceiveLoop(task: task)

            case .failure(let err):
                if self.isActive {
                    self.state = .failed(err.localizedDescription)
                    self.onLog?(.error, "ROS2", "WS 已断开: \(err.localizedDescription)", nil)
                    self.isActive = false
                }
            }
        }
    }
}
