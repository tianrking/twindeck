import Foundation

public struct RelayConfig: Codable, Equatable, Sendable {
    public var baseURL: String
    public var room: String
    public var token: String

    public init(baseURL: String = "http://127.0.0.1:8787", room: String = "default", token: String = "") {
        self.baseURL = baseURL
        self.room = room
        self.token = token
    }
}

public final class RelayClient {
    public var onStatusChanged: ((Bool, String) -> Void)?
    public var onPackageReceived: ((ProfilePackage) -> Void)?
    public var onLog: ((LogDirection, String, String, String?) -> Void)?

    private let session: URLSession
    private var webSocketTask: URLSessionWebSocketTask?
    private var pingTimer: Timer?
    private var shouldReconnect = false
    private var activeConfig: RelayConfig?

    public init(session: URLSession = .shared) {
        self.session = session
    }

    deinit {
        pingTimer?.invalidate()
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
    }

    public func fetchLatest(config: RelayConfig) {
        guard let url = makeHTTPURL(config: config) else {
            emitStatus(false, "Relay 地址格式无效")
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        if !config.token.isEmpty {
            request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        }

        emitLog(.system, "RELAY", "正在拉取房间 [\(config.room)] 最新配置…")
        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            if let error {
                self.emitLog(.error, "RELAY", "拉取失败: \(error.localizedDescription)")
                self.emitStatus(false, "拉取失败: \(error.localizedDescription)")
                return
            }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                self.emitLog(.error, "RELAY", "服务器返回 HTTP \(http.statusCode)")
                self.emitStatus(false, "HTTP \(http.statusCode)")
                return
            }
            guard let data, !data.isEmpty else {
                self.emitLog(.error, "RELAY", "房间内暂无配置包")
                return
            }
            self.decodeAndDeliver(data)
        }.resume()
    }

    public func connectWebSocket(config: RelayConfig) {
        disconnect()
        guard let wsURL = makeWebSocketURL(config: config) else {
            emitStatus(false, "WebSocket 地址无效")
            return
        }
        activeConfig = config
        shouldReconnect = true

        var request = URLRequest(url: wsURL)
        request.timeoutInterval = 15
        if !config.token.isEmpty {
            request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        }

        let task = session.webSocketTask(with: request)
        self.webSocketTask = task
        task.resume()
        emitStatus(true, "已订阅房间 \(config.room)")
        emitLog(.system, "RELAY", "已连接中继 WebSocket: \(wsURL.absoluteString)")
        receiveLoop(for: task)
        startPingTimer()
    }

    public func disconnect() {
        shouldReconnect = false
        pingTimer?.invalidate()
        pingTimer = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        emitStatus(false, "未连接")
    }

    private func receiveLoop(for task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                switch message {
                case .data(let data):
                    self.decodeAndDeliver(data)
                case .string(let text):
                    if let decoded = Data(base64Encoded: text), GzipCodec.isGzipped(decoded) {
                        self.decodeAndDeliver(decoded)
                    } else if let raw = text.data(using: .utf8) {
                        self.decodeAndDeliver(raw)
                    }
                @unknown default:
                    break
                }
                self.receiveLoop(for: task)
            case .failure(let error):
                self.emitLog(.error, "RELAY", "WebSocket 断开: \(error.localizedDescription)")
                self.emitStatus(false, "连接已断开")
                if self.shouldReconnect, let cfg = self.activeConfig {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 3.0) { [weak self] in
                        guard let self, self.shouldReconnect else { return }
                        self.connectWebSocket(config: cfg)
                    }
                }
            }
        }
    }

    private func startPingTimer() {
        DispatchQueue.main.async { [weak self] in
            self?.pingTimer?.invalidate()
            self?.pingTimer = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self] _ in
                self?.webSocketTask?.sendPing { _ in }
            }
        }
    }

    private func decodeAndDeliver(_ data: Data) {
        do {
            let pkg = try ProfilePackage.decodeBinary(data, overrideSource: .relay)
            DispatchQueue.main.async { [weak self] in
                self?.onPackageReceived?(pkg)
            }
        } catch {
            emitLog(.error, "RELAY", "解码中继配置包失败: \(error.localizedDescription)")
        }
    }

    private func makeHTTPURL(config: RelayConfig) -> URL? {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let room = config.room.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "default"
        return URL(string: "\(base)/api/v1/rooms/\(room)/package")
    }

    private func makeWebSocketURL(config: RelayConfig) -> URL? {
        let trimmed = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let wsBase: String
        if trimmed.hasPrefix("https://") {
            wsBase = "wss://" + trimmed.dropFirst("https://".count)
        } else if trimmed.hasPrefix("http://") {
            wsBase = "ws://" + trimmed.dropFirst("http://".count)
        } else if trimmed.hasPrefix("ws://") || trimmed.hasPrefix("wss://") {
            wsBase = trimmed
        } else {
            wsBase = "ws://" + trimmed
        }
        let room = config.room.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "default"
        return URL(string: "\(wsBase)/api/v1/rooms/\(room)/ws")
    }

    private func emitStatus(_ connected: Bool, _ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onStatusChanged?(connected, text)
        }
    }

    private func emitLog(_ dir: LogDirection, _ tag: String, _ msg: String, _ hex: String? = nil) {
        DispatchQueue.main.async { [weak self] in
            self?.onLog?(dir, tag, msg, hex)
        }
    }
}
