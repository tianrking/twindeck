import SwiftUI

public struct ChannelSettingsSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var relayURL: String = ""
    @State private var relayRoom: String = ""
    @State private var relayToken: String = ""

    @State private var mqttHost: String = ""
    @State private var mqttPort: String = "1883"
    @State private var mqttTopic: String = ""
    @State private var mqttUser: String = ""
    @State private var mqttPass: String = ""
    @State private var mqttTLS: Bool = false

    public var body: some View {
        NavigationStack {
            Form {
                Section("通道 1A：局域网实时热重载 & 双向 WS 网关") {
                    Toggle("启用局域网监听 (HTTP + Bonjour)", isOn: Binding(
                        get: { coordinator.lanRunning },
                        set: { enabled in
                            enabled ? coordinator.startLANServer() : coordinator.stopLANServer()
                        }
                    ))
                    Toggle("启用双向 WebSocket BLE 透传网关", isOn: $coordinator.wsBridgeEnabled)
                    LabeledContent("HTTP 热重载", value: coordinator.lanURLText)
                        .font(.caption.monospaced())
                    LabeledContent("WS 透传网关", value: coordinator.wsURLText)
                        .font(.caption.monospaced())
                    Text("PC 端运行 `twindeck push ./panel`、`twindeck watch ./panel` 或 `twindeck bridge` 即可实时热重载与双向 BLE 透传。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("通道 1B：Relay 中继服务器 (HTTP / WebSocket)") {
                    TextField("中继地址 (如 http://192.168.1.5:8787)", text: $relayURL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.subheadline.monospaced())
                    TextField("房间名 (Room)", text: $relayRoom)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField("访问令牌 (可选)", text: $relayToken)

                    HStack {
                        Button("立即拉取最新版") {
                            applyRelayFields()
                            coordinator.fetchRelayLatest()
                        }
                        .buttonStyle(.bordered)
                        Spacer()
                        Button(coordinator.relayConnected ? "断开 WS 订阅" : "开启 WS 实时订阅") {
                            applyRelayFields()
                            coordinator.toggleRelaySubscription()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(coordinator.relayConnected ? ForgeTheme.danger : ForgeTheme.accent)
                    }
                }

                Section("通道 1C：MQTT 3.1.1 Broker 订阅") {
                    TextField("Broker 主机 (如 192.168.1.5)", text: $mqttHost)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.subheadline.monospaced())
                    TextField("端口 (默认 1883 / TLS 8883)", text: $mqttPort)
                        .keyboardType(.numberPad)
                    TextField("订阅 Topic", text: $mqttTopic)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.subheadline.monospaced())
                    TextField("用户名 (可选)", text: $mqttUser)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField("密码 (可选)", text: $mqttPass)
                    Toggle("启用 TLS (MQTTS)", isOn: $mqttTLS)

                    HStack {
                        Text("状态: \(coordinator.mqttStatusText)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(coordinator.mqttConnected ? "断开 MQTT" : "连接并订阅") {
                            applyMQTTFields()
                            coordinator.toggleMQTTConnection()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(coordinator.mqttConnected ? ForgeTheme.danger : ForgeTheme.accent)
                    }
                }
            }
            .navigationTitle("通道 1 热重载配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        applyRelayFields()
                        applyMQTTFields()
                        dismiss()
                    }
                }
            }
            .onAppear {
                relayURL = coordinator.relayConfig.baseURL
                relayRoom = coordinator.relayConfig.room
                relayToken = coordinator.relayConfig.token
                mqttHost = coordinator.mqttConfig.host
                mqttPort = String(coordinator.mqttConfig.port)
                mqttTopic = coordinator.mqttConfig.topic
                mqttUser = coordinator.mqttConfig.username
                mqttPass = coordinator.mqttConfig.password
                mqttTLS = coordinator.mqttConfig.useTLS
            }
        }
    }

    private func applyRelayFields() {
        coordinator.saveRelayConfig(RelayConfig(baseURL: relayURL, room: relayRoom, token: relayToken))
    }

    private func applyMQTTFields() {
        var cfg = coordinator.mqttConfig
        cfg.host = mqttHost
        cfg.port = UInt16(mqttPort) ?? (mqttTLS ? 8883 : 1883)
        cfg.topic = mqttTopic
        cfg.username = mqttUser
        cfg.password = mqttPass
        cfg.useTLS = mqttTLS
        coordinator.saveMQTTConfig(cfg)
    }
}
