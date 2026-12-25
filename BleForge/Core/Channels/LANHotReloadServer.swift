import Darwin
import Foundation
import Network

public struct LANHealthSnapshot: Codable, Sendable {
    public let status: String
    public let deviceName: String
    public let activeProfileID: String
    public let revision: String
    public let bleConnected: Bool
    public let port: UInt16
    public let wsClients: Int

    public init(
        status: String,
        deviceName: String,
        activeProfileID: String,
        revision: String,
        bleConnected: Bool,
        port: UInt16,
        wsClients: Int = 0
    ) {
        self.status = status
        self.deviceName = deviceName
        self.activeProfileID = activeProfileID
        self.revision = revision
        self.bleConnected = bleConnected
        self.port = port
        self.wsClients = wsClients
    }
}

private final class WSClientSession {
    let id = UUID()
    let connection: NWConnection
    var buffer = Data()

    init(connection: NWConnection) {
        self.connection = connection
    }
}

public final class LANHotReloadServer {
    public var onStatusChanged: ((Bool, UInt16, String) -> Void)?
    public var onWSClientCountChanged: ((Int) -> Void)?
    public var onLog: ((LogDirection, String, String, String?) -> Void)?
    public var healthProvider: (() -> LANHealthSnapshot)?
    public var onReceivePackage: ((ProfilePackage) -> Result<HotReloadEvent, Error>)?
    public var onWSCommand: ((WSBridgeCommand, @escaping (WSBridgeEventEnvelope) -> Void) -> Void)?
    public var welcomeSnapshotProvider: (() -> WSBridgeEventEnvelope)?

    private let queue = DispatchQueue(label: "eu.w0x7ce.twindeck.lan-server", qos: .userInitiated)
    private var listener: NWListener?
    private var wsClients: [UUID: WSClientSession] = [:]
    private let maxBodyBytes = 16 * 1024 * 1024

    public private(set) var isRunning: Bool = false
    public private(set) var boundPort: UInt16 = 0
    public private(set) var advertisedIP: String = "127.0.0.1"
    public private(set) var wsClientCount: Int = 0

    public init() {}

    deinit {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        for client in wsClients.values {
            client.connection.cancel()
        }
    }

    public func start(port: UInt16 = 8765, serviceName: String = "TwinDeck", enableBonjour: Bool = true) {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopLocked()

            do {
                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                let listener: NWListener
                if port == 0 {
                    listener = try NWListener(using: params)
                } else if let nwPort = NWEndpoint.Port(rawValue: port) {
                    listener = try NWListener(using: params, on: nwPort)
                } else {
                    listener = try NWListener(using: params)
                }

                if enableBonjour {
                    listener.service = NWListener.Service(name: serviceName, type: "_twindeck._tcp")
                }

                listener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.boundPort = listener.port?.rawValue ?? port
                        self.advertisedIP = Self.localWiFiIPv4() ?? "127.0.0.1"
                        let url = "http://\(self.advertisedIP):\(self.boundPort)"
                        self.emitStatus(true, self.boundPort, url)
                        self.emitLog(.system, "LAN", "热重载 + WS 透传网关已启动: \(url) (WS: /api/v1/ws)")
                    case .failed(let error):
                        self.isRunning = false
                        self.emitStatus(false, 0, "启动失败: \(error.localizedDescription)")
                        self.emitLog(.error, "LAN", "服务异常: \(error.localizedDescription)")
                    case .cancelled:
                        self.isRunning = false
                        self.emitStatus(false, 0, "已停止")
                    default:
                        break
                    }
                }

                listener.newConnectionHandler = { [weak self] conn in
                    self?.handleConnection(conn)
                }

                self.listener = listener
                listener.start(queue: self.queue)
            } catch {
                self.emitStatus(false, 0, "无法绑定端口: \(error.localizedDescription)")
                self.emitLog(.error, "LAN", "绑定端口失败: \(error.localizedDescription)")
            }
        }
    }

    public func stop() {
        queue.async { [weak self] in
            self?.stopLocked()
        }
    }

    /// Broadcasts a BLE RX/TX/state/reload event to all connected PC WebSocket bridge clients.
    public func broadcastWSEvent(_ event: WSBridgeEventEnvelope) {
        let frame = WSFrameCodec.encodeText(event.toJSONString())
        queue.async { [weak self] in
            guard let self, !self.wsClients.isEmpty else { return }
            for session in self.wsClients.values {
                session.connection.send(content: frame, completion: .contentProcessed { [weak self] err in
                    if err != nil {
                        self?.removeWSClient(session.id)
                    }
                })
            }
        }
    }

    private func stopLocked() {
        listener?.cancel()
        listener = nil
        for client in wsClients.values {
            client.connection.cancel()
        }
        wsClients.removeAll()
        updateWSCountLocked()
        isRunning = false
        boundPort = 0
        emitStatus(false, 0, "已停止")
    }

    // MARK: - HTTP/1.1 & WebSocket Upgrade Handling

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPData(on: connection, buffer: Data())
    }

    private func receiveHTTPData(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] content, _, isComplete, error in
            guard let self else { return }
            if error != nil {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let content {
                accumulated.append(content)
            }

            if accumulated.count > self.maxBodyBytes + 16_384 {
                self.sendResponse(on: connection, status: "413 Payload Too Large", jsonBody: ["ok": false, "error": "配置包超过 4MB 限制"])
                return
            }

            if let parsed = Self.tryParseHTTPRequest(accumulated) {
                self.routeRequest(parsed, on: connection)
                return
            }

            if isComplete {
                self.sendResponse(on: connection, status: "400 Bad Request", jsonBody: ["ok": false, "error": "无效的 HTTP 请求"])
                return
            }

            self.receiveHTTPData(on: connection, buffer: accumulated)
        }
    }

    private struct HTTPRequest {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
        let trailingBytes: Data
    }

    private static func tryParseHTTPRequest(_ data: Data) -> HTTPRequest? {
        let delimiter = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
        guard let headerEndRange = data.range(of: delimiter) else {
            return nil
        }

        let headerData = data.subdata(in: 0..<headerEndRange.lowerBound)
        guard let headerStr = String(data: headerData, encoding: .utf8) else {
            return nil
        }
        let lines = headerStr.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let path = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[key] = val
            }
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerEndRange.upperBound
        let availableBody = data.count - bodyStart
        if availableBody < contentLength {
            return nil
        }

        let body = contentLength > 0
            ? data.subdata(in: bodyStart..<(bodyStart + contentLength))
            : Data()
        let trailing = (bodyStart + contentLength) < data.count
            ? data.subdata(in: (bodyStart + contentLength)..<data.count)
            : Data()

        return HTTPRequest(method: method, path: path, headers: headers, body: body, trailingBytes: trailing)
    }

    private func routeRequest(_ req: HTTPRequest, on connection: NWConnection) {
        let cleanPath = req.path.split(separator: "?").first.map(String.init) ?? req.path

        if req.method == "OPTIONS" {
            sendRawResponse(on: connection, status: "204 No Content", contentType: "text/plain", body: Data())
            return
        }

        // Bidirectional WebSocket BLE Bridge: ws://<ip>:8765/api/v1/ws
        if req.method == "GET" && (cleanPath == "/api/v1/ws" || cleanPath == "/ws"),
           let wsKey = req.headers["sec-websocket-key"], !wsKey.isEmpty {
            upgradeToWebSocket(connection: connection, clientKey: wsKey, initialBytes: req.trailingBytes)
            return
        }

        if req.method == "GET" && (cleanPath == "/api/v1/health" || cleanPath == "/health") {
            let base = healthProvider?() ?? LANHealthSnapshot(
                status: "ok",
                deviceName: "TwinDeck",
                activeProfileID: "",
                revision: "",
                bleConnected: false,
                port: boundPort,
                wsClients: wsClientCount
            )
            let snap = LANHealthSnapshot(
                status: base.status,
                deviceName: base.deviceName,
                activeProfileID: base.activeProfileID,
                revision: base.revision,
                bleConnected: base.bleConnected,
                port: boundPort,
                wsClients: wsClientCount
            )
            let data = (try? JSONEncoder().encode(snap)) ?? Data("{\"status\":\"ok\"}".utf8)
            sendRawResponse(on: connection, status: "200 OK", contentType: "application/json", body: data)
            return
        }

        if req.method == "POST" && (cleanPath == "/api/v1/reload" || cleanPath == "/reload") {
            do {
                let pkg = try ProfilePackage.decodeBinary(req.body, overrideSource: .lan)
                guard let handler = onReceivePackage else {
                    sendResponse(on: connection, status: "500 Internal Server Error", jsonBody: ["ok": false, "error": "热重载回调未注册"])
                    return
                }
                let result = handler(pkg)
                switch result {
                case .success(let event):
                    sendResponse(on: connection, status: "200 OK", jsonBody: [
                        "ok": true,
                        "profileId": event.profileID,
                        "revision": event.revision
                    ])
                case .failure(let error):
                    sendResponse(on: connection, status: "422 Unprocessable Entity", jsonBody: [
                        "ok": false,
                        "error": error.localizedDescription
                    ])
                }
            } catch {
                emitLog(.error, "LAN", "解码推送包失败: \(error.localizedDescription)")
                sendResponse(on: connection, status: "400 Bad Request", jsonBody: [
                    "ok": false,
                    "error": "无法解析 .blepkg 载荷: \(error.localizedDescription)"
                ])
            }
            return
        }

        sendResponse(on: connection, status: "404 Not Found", jsonBody: ["ok": false, "error": "未知路径: \(cleanPath)"])
    }

    // MARK: - WebSocket Session Loop

    private func upgradeToWebSocket(connection: NWConnection, clientKey: String, initialBytes: Data) {
        let accept = WSFrameCodec.computeAcceptKey(clientKey: clientKey)
        let handshake = "HTTP/1.1 101 Switching Protocols\r\n" +
            "Upgrade: websocket\r\n" +
            "Connection: Upgrade\r\n" +
            "Sec-WebSocket-Accept: \(accept)\r\n\r\n"

        let session = WSClientSession(connection: connection)
        session.buffer = initialBytes
        wsClients[session.id] = session
        updateWSCountLocked()
        emitLog(.system, "WS-BRIDGE", "PC 调试客户端已连接 WebSocket 透传桥接（当前在线: \(wsClients.count)）")

        connection.send(content: Data(handshake.utf8), completion: .contentProcessed { [weak self] err in
            guard let self else { return }
            if err != nil {
                self.removeWSClient(session.id)
                return
            }
            if let welcome = self.welcomeSnapshotProvider?() {
                let frame = WSFrameCodec.encodeText(welcome.toJSONString())
                connection.send(content: frame, completion: .contentProcessed { _ in })
            }
            if !session.buffer.isEmpty {
                self.processWSBuffer(session)
            }
            self.receiveWSLoop(session)
        })
    }

    private func receiveWSLoop(_ session: WSClientSession) {
        session.connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] content, _, isComplete, error in
            guard let self else { return }
            if let content, !content.isEmpty {
                session.buffer.append(content)
                self.processWSBuffer(session)
            }
            if error != nil || isComplete {
                self.removeWSClient(session.id)
                return
            }
            self.receiveWSLoop(session)
        }
    }

    private func processWSBuffer(_ session: WSClientSession) {
        let frames = WSFrameCodec.parseFrames(from: &session.buffer)
        for frame in frames {
            switch frame.opcode {
            case WSFrame.opcodeClose:
                let closeFrame = WSFrameCodec.encodeServerFrame(opcode: WSFrame.opcodeClose, payload: Data())
                session.connection.send(content: closeFrame, completion: .contentProcessed { [weak self] _ in
                    self?.removeWSClient(session.id)
                })
                return
            case WSFrame.opcodePing:
                let pong = WSFrameCodec.encodeServerFrame(opcode: WSFrame.opcodePong, payload: frame.payload)
                session.connection.send(content: pong, completion: .contentProcessed { _ in })
            case WSFrame.opcodeText, WSFrame.opcodeBinary:
                handleIncomingWSMessage(frame.payload, session: session)
            default:
                break
            }
        }
    }

    private func handleIncomingWSMessage(_ payload: Data, session: WSClientSession) {
        do {
            let cmd = try JSONDecoder().decode(WSBridgeCommand.self, from: payload)
            guard let handler = onWSCommand else {
                let ack = WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: "命令处理器未就绪")
                sendWSEvent(ack, to: session)
                return
            }
            handler(cmd) { [weak self] reply in
                self?.sendWSEvent(reply, to: session)
            }
        } catch {
            let ack = WSBridgeEventEnvelope(type: "ack", ok: false, error: "JSON 指令解析失败: \(error.localizedDescription)")
            sendWSEvent(ack, to: session)
        }
    }

    private func sendWSEvent(_ event: WSBridgeEventEnvelope, to session: WSClientSession) {
        let frame = WSFrameCodec.encodeText(event.toJSONString())
        queue.async { [weak self] in
            guard let self, self.wsClients[session.id] != nil else { return }
            session.connection.send(content: frame, completion: .contentProcessed { [weak self] err in
                if err != nil {
                    self?.removeWSClient(session.id)
                }
            })
        }
    }

    private func removeWSClient(_ id: UUID) {
        queue.async { [weak self] in
            guard let self else { return }
            if let removed = self.wsClients.removeValue(forKey: id) {
                removed.connection.cancel()
                self.updateWSCountLocked()
                self.emitLog(.system, "WS-BRIDGE", "PC WebSocket 客户端已断开（当前在线: \(self.wsClients.count)）")
            }
        }
    }

    private func updateWSCountLocked() {
        let count = wsClients.count
        wsClientCount = count
        DispatchQueue.main.async { [weak self] in
            self?.onWSClientCountChanged?(count)
        }
    }

    private func sendResponse(on connection: NWConnection, status: String, jsonBody: [String: Any]) {
        let data = (try? JSONSerialization.data(withJSONObject: jsonBody, options: [.sortedKeys])) ?? Data("{}".utf8)
        sendRawResponse(on: connection, status: status, contentType: "application/json; charset=utf-8", body: data)
    }

    private func sendRawResponse(on connection: NWConnection, status: String, contentType: String, body: Data) {
        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: \(contentType)\r
        Content-Length: \(body.count)\r
        Access-Control-Allow-Origin: *\r
        Access-Control-Allow-Methods: GET, POST, OPTIONS\r
        Access-Control-Allow-Headers: Content-Type, Authorization\r
        Connection: close\r
        \r

        """
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func emitStatus(_ running: Bool, _ port: UInt16, _ url: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onStatusChanged?(running, port, url)
        }
    }

    private func emitLog(_ dir: LogDirection, _ tag: String, _ msg: String, _ hex: String? = nil) {
        DispatchQueue.main.async { [weak self] in
            self?.onLog?(dir, tag, msg, hex)
        }
    }

    public static func localWiFiIPv4() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let interface = current.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "en1" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(
                        interface.ifa_addr,
                        socklen_t(interface.ifa_addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    let ip = String(cString: hostname)
                    if !ip.isEmpty && !ip.hasPrefix("169.254.") {
                        address = ip
                        if name == "en0" { break }
                    }
                }
            }
            ptr = interface.ifa_next
        }
        return address
    }
}
