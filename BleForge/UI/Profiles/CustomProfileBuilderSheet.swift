import SwiftUI

public struct CustomProfileBuilderSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = "我的自定义机器人"
    @State private var model3D: Model3DType = .arm6
    @State private var include3D: Bool = true
    @State private var runtime: ScriptRuntimeKind = .lua
    @State private var jointCount: Int = 6
    @State private var includeJoystick: Bool = false

    // User's own BLE GATT interface
    @State private var serviceUUID: String = "FFF0"
    @State private var txCharUUID: String = "FFF1"
    @State private var rxCharUUID: String = "FFF2"
    @State private var writeMode: BLEWriteMode = .withoutResponse
    @State private var errorMsg: String?

    public var body: some View {
        NavigationStack {
            Form {
                Section("基本信息与 3D 数字孪生") {
                    TextField("硬件 / 机器人名称", text: $name)
                    Toggle("启用交互式 3D 数字孪生视图", isOn: $include3D)
                    if include3D {
                        Picker("3D 构型模板", selection: $model3D) {
                            ForEach(Model3DType.allCases) { m in
                                Label(m.displayName, systemImage: m.symbolName).tag(m)
                            }
                        }
                    }
                }

                Section("自定义 BLE GATT 接口") {
                    TextField("Service UUID (如 FFF0 或 128-bit)", text: $serviceUUID)
                        .font(.subheadline.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("TX 写入特征 UUID", text: $txCharUUID)
                        .font(.subheadline.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("RX 通知特征 UUID", text: $rxCharUUID)
                        .font(.subheadline.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Picker("写入模式", selection: $writeMode) {
                        Text("Without Response (高速)").tag(BLEWriteMode.withoutResponse)
                        Text("With Response (应答)").tag(BLEWriteMode.withResponse)
                    }
                }

                Section("控件与脚本引擎") {
                    Picker("协议脚本引擎", selection: $runtime) {
                        Text("Lua 5.4 (推荐嵌入式)").tag(ScriptRuntimeKind.lua)
                        Text("JavaScript").tag(ScriptRuntimeKind.js)
                        Text("免脚本纯透传").tag(ScriptRuntimeKind.none)
                    }
                    Stepper("关节控制滑块数量: \(jointCount) 轴", value: $jointCount, in: 0...8)
                    Toggle("加入双轴虚拟摇杆", isOn: $includeJoystick)
                }

                if let errorMsg {
                    Section {
                        Text(errorMsg)
                            .font(.caption)
                            .foregroundStyle(ForgeTheme.danger)
                    }
                }
            }
            .navigationTitle("新建自定义硬件配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建并加载") {
                        createAndActivate()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func createAndActivate() {
        let pkg = Self.buildCustomPackage(
            name: name.trimmingCharacters(in: .whitespaces),
            model3D: include3D ? model3D : nil,
            runtime: runtime,
            jointCount: jointCount,
            includeJoystick: includeJoystick,
            serviceUUID: serviceUUID.trimmingCharacters(in: .whitespaces),
            txCharUUID: txCharUUID.trimmingCharacters(in: .whitespaces),
            rxCharUUID: rxCharUUID.trimmingCharacters(in: .whitespaces),
            writeMode: writeMode
        )

        switch coordinator.applyHotReload(pkg) {
        case .success:
            ForgeHaptics.notify(.success)
            dismiss()
        case .failure(let err):
            errorMsg = err.localizedDescription
        }
    }

    public static func buildCustomPackage(
        name: String,
        model3D: Model3DType?,
        runtime: ScriptRuntimeKind,
        jointCount: Int,
        includeJoystick: Bool,
        serviceUUID: String,
        txCharUUID: String,
        rxCharUUID: String,
        writeMode: BLEWriteMode
    ) -> ProfilePackage {
        let slug = UUID().uuidString.prefix(8).lowercased()
        var widgets: [WidgetSpec] = [
            WidgetSpec(id: "st_online", type: .status, title: "设备使能", bindKey: "armed", trueLabel: "ACTIVE", falseLabel: "IDLE"),
            WidgetSpec(id: "val_v", type: .value, title: "遥测数值", bindKey: "value1", unit: "", precision: 2),
            WidgetSpec(id: "btn_en", type: .button, title: "使能 / 启动", action: "enable", target: "tx", payloadHex: "AA 01 01", style: .success),
            WidgetSpec(id: "btn_stop", type: .button, title: "停止 / 急停", action: "estop", target: "tx", payloadHex: "AA FF 00", style: .danger)
        ]

        if includeJoystick {
            widgets.append(WidgetSpec(id: "joy_custom", type: .joystick, title: "自定义双轴摇杆", span: 2, action: "joystick", target: "tx", xLabel: "X", yLabel: "Y"))
        }

        if jointCount > 0 {
            let axes = (1...jointCount).map { i in
                JointAxisSpec(id: "j\(i)", label: "Joint \(i)", min: -180, max: 180, step: 1, defaultValue: 0, unit: "°", bindKey: "j\(i)")
            }
            widgets.append(WidgetSpec(
                id: "jg_custom",
                type: .jointGroup,
                title: "自定义 \(jointCount) 轴关节控制",
                span: 2,
                action: "set_joint",
                target: "tx",
                joints: axes
            ))
        }

        widgets.append(WidgetSpec(id: "inp_custom", type: .input, title: "原始 HEX 指令发送", span: 2, target: "tx", placeholder: "AA 01 02 FF", inputMode: .hex))
        widgets.append(WidgetSpec(id: "log_custom", type: .console, title: "收发日志", span: 2, maxLines: 100))

        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.custom.\(slug)",
            name: name,
            version: "1.0.0",
            category: "自定义 / 热加载",
            model3D: model3D,
            description: "用户自定义 BLE 接口 (\(serviceUUID) / TX:\(txCharUUID) / RX:\(rxCharUUID))",
            runtime: runtime,
            gatt: [
                "tx": GATTEndpoint(service: serviceUUID.isEmpty ? "FFF0" : serviceUUID, characteristic: txCharUUID.isEmpty ? "FFF1" : txCharUUID, writeType: writeMode),
                "rx": GATTEndpoint(service: serviceUUID.isEmpty ? "FFF0" : serviceUUID, characteristic: rxCharUUID.isEmpty ? "FFF2" : rxCharUUID, notify: true)
            ],
            pages: [
                DashboardPage(id: "main", title: "主控面板", icon: "slider.horizontal.3", widgets: widgets)
            ]
        )

        let script: String
        switch runtime {
        case .lua:
            script = """
            -- 自定义硬件 Lua 5.4 协议骨架（可随时在配置库编辑或 PC 热推送）
            function encode(action, value, state)
                if action == "enable" then
                    bleforge.log("发送使能帧")
                    return { target = "tx", bytes = { 0xAA, 0x01, 0x01 } }
                elseif action == "estop" then
                    bleforge.log("发送急停帧")
                    return { target = "tx", bytes = { 0xAA, 0xFF, 0x00 } }
                elseif action == "set_joint" and type(value) == "table" then
                    local idx = tonumber(string.match(tostring(value.joint), "%d+")) or 1
                    local deg = math.floor(tonumber(value.value) or 0)
                    if deg < 0 then deg = deg + 65536 end
                    bleforge.log(string.format("Joint %d -> %d°", idx, math.floor(tonumber(value.value) or 0)))
                    return { target = "tx", bytes = { 0xAA, 0x02, idx, (deg >> 8) & 0xFF, deg & 0xFF } }
                elseif action == "joystick" and type(value) == "table" then
                    local x = math.floor((value.x or 0) * 100) & 0xFF
                    local y = math.floor((value.y or 0) * 100) & 0xFF
                    return { target = "tx", bytes = { 0xAA, 0x03, x, y } }
                end
                return nil
            end

            function decode(alias, bytes, state)
                if #bytes >= 3 and bytes[1] == 0x55 then
                    return { armed = (bytes[2] == 1), value1 = bytes[3] }
                end
                return nil
            end
            """
        case .js:
            script = """
            function encode(action, value, state) {
                if (action === "enable") return { target: "tx", bytes: [0xAA, 0x01, 0x01] };
                if (action === "estop") return { target: "tx", bytes: [0xAA, 0xFF, 0x00] };
                if (action === "set_joint" && value && typeof value === "object") {
                    const idx = parseInt(String(value.joint).replace(/\\D/g, ""), 10) || 1;
                    const deg = Math.round(Number(value.value) || 0) & 0xFFFF;
                    return { target: "tx", bytes: [0xAA, 0x02, idx, (deg >> 8) & 0xFF, deg & 0xFF] };
                }
                return null;
            }
            function decode(alias, bytes, state) {
                if (bytes.length >= 3 && bytes[0] === 0x55) {
                    return { armed: bytes[1] === 1, value1: bytes[2] };
                }
                return null;
            }
            """
        case .none:
            script = ""
        }

        return ProfilePackage(
            manifest: manifest,
            script: script,
            revision: ProfilePackage.makeRevision(),
            source: .editor
        )
    }
}
