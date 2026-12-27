import Foundation
import Network

/// Direct LAN Raw TCP or UDP socket transport for ESP32 / STM32 / Jetson / Raspberry Pi hardware.
public final class RawSocketTransport: WiFiTransportProtocol {
    public let kind: WiFiTransportKind
    public private(set) var state: WiFiConnectionState = .disconnected {
        didSet { onStateChanged?(state) }
    }

    public var onStateChanged: ((WiFiConnectionState) -> Void)?
    public var onDataReceived: ((Data) -> Void)?
    public var onTelemetryDecoded: (([String: AnyValue]) -> Void)?
    public var onJointStatesReceived: (([String: Double]) -> Void)?
    public var onLog: ((LogDirection, String, String, String?) -> Void)?

    private let queue = DispatchQueue(label: "eu.w0x7ce.twindeck.raw-socket")
    private var connection: NWConnection?

    public init(kind: WiFiTransportKind = .rawTCP) {
        self.kind = (kind == .rawUDP) ? .rawUDP : .rawTCP
    }

    deinit {
        disconnect()
    }

    public func connect(config: WiFiTransportConfig) {
        disconnect()
        guard let nwPort = NWEndpoint.Port(rawValue: config.port) else {
            state = .failed("Invalid port \(config.port)")
            return
        }
        let host = NWEndpoint.Host(config.host.trimmingCharacters(in: .whitespacesAndNewlines))
        let isUDP = (kind == .rawUDP)
        let params: NWParameters = isUDP ? .udp : .tcp
        if !isUDP, let tcpOpts = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcpOpts.noDelay = true // Low-latency real-time robotics control
            tcpOpts.connectionTimeout = 8
        }

        let label = "\(isUDP ? "UDP" : "TCP") \(config.host):\(config.port)"
        state = .connecting(label)

        let conn = NWConnection(host: host, port: nwPort, using: params)
        connection = conn
        conn.stateUpdateHandler = { [weak self] nwState in
            guard let self else { return }
            switch nwState {
            case .ready:
                self.state = .connected(label)
                self.onLog?(.system, isUDP ? "UDP" : "TCP", "已连接 \(label)", nil)
                self.startReceiveLoop(on: conn, isUDP: isUDP)
            case .failed(let err):
                self.state = .failed(err.localizedDescription)
                self.onLog?(.error, isUDP ? "UDP" : "TCP", "连接失败: \(err.localizedDescription)", nil)
            case .waiting(let err):
                self.state = .connecting("\(label) (\(err.localizedDescription))")
            case .cancelled:
                self.state = .disconnected
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    public func disconnect() {
        connection?.cancel()
        connection = nil
        if state != .disconnected {
            state = .disconnected
        }
    }

    public func send(_ data: Data) {
        guard let conn = connection, state.isConnected else { return }
        conn.send(content: data, completion: .contentProcessed { [weak self] err in
            if let err {
                self?.onLog?(.error, self?.kind.shortBadge ?? "NET", "TX 失败: \(err.localizedDescription)", nil)
            }
        })
    }

    private func startReceiveLoop(on conn: NWConnection, isUDP: Bool) {
        if isUDP {
            conn.receiveMessage { [weak self] content, _, _, error in
                guard let self else { return }
                if let data = content, !data.isEmpty {
                    self.handleIncoming(data)
                }
                if error == nil {
                    self.startReceiveLoop(on: conn, isUDP: true)
                }
            }
        } else {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] content, _, isComplete, error in
                guard let self else { return }
                if let data = content, !data.isEmpty {
                    self.handleIncoming(data)
                }
                if error == nil && !isComplete {
                    self.startReceiveLoop(on: conn, isUDP: false)
                } else if isComplete {
                    self.state = .disconnected
                    self.onLog?(.system, "TCP", "远端已关闭连接", nil)
                }
            }
        }
    }

    private func handleIncoming(_ data: Data) {
        onDataReceived?(data)
        // Best-effort JSON telemetry auto-decode for ESP32/Jetson/Python quick prototyping
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var map: [String: AnyValue] = [:]
            for (k, v) in json {
                if let d = v as? Double { map[k] = .double(d) }
                else if let i = v as? Int { map[k] = .double(Double(i)) }
                else if let b = v as? Bool { map[k] = .bool(b) }
                else if let s = v as? String { map[k] = .string(s) }
            }
            if !map.isEmpty {
                onTelemetryDecoded?(map)
            }
        }
    }
}
