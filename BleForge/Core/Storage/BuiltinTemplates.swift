import Foundation

public enum BuiltinTemplates {
    public static func all() -> [ProfilePackage] {
        [robotChassisLua(), sensorHubJS(), genericUART()]
            + NvidiaRobotTemplates.all()
            + RoboticsAndPX4Templates.all()
            + DynamicRigTemplates.all()
    }

    /// Template 1: Robot Chassis Controller + IMU/Battery Telemetry (Lua 5.4 + CRC16)
    public static func robotChassisLua() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.template.robot-chassis-lua",
            name: "机器人底盘调试台 (Lua 5.4)",
            version: "1.0.0",
            category: "基础与通用",
            model3D: .rover,
            description: "差速机器人遥控、PID/速度滑块调节、CRC-16 帧编解码与 IMU/电池实时双通道波形",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-Robot", "ESP32-Bot"],
                serviceUUIDs: [BleForgeUUIDs.robotService]
            ),
            gatt: [
                "tx": GATTEndpoint(
                    service: BleForgeUUIDs.robotService,
                    characteristic: BleForgeUUIDs.robotTX,
                    writeType: .withoutResponse
                ),
                "rx": GATTEndpoint(
                    service: BleForgeUUIDs.robotService,
                    characteristic: BleForgeUUIDs.robotRX,
                    notify: true
                )
            ],
            pages: [
                DashboardPage(
                    id: "control",
                    title: "底盘控制",
                    icon: "gamecontroller.fill",
                    widgets: [
                        WidgetSpec(id: "st_armed", type: .status, title: "底盘使能状态", bindKey: "armed", trueLabel: "已使能 (ARMED)", falseLabel: "锁定 (SAFE)"),
                        WidgetSpec(id: "val_batt", type: .value, title: "电池电压", span: 1, bindKey: "battery", unit: "V", precision: 2),
                        WidgetSpec(id: "tgl_arm", type: .toggle, title: "电机使能开关", span: 2, action: "set_armed", target: "tx", bindKey: "armed"),
                        WidgetSpec(id: "dpad_drive", type: .dpad, title: "方向遥控 (D-Pad)", span: 2, action: "drive", target: "tx"),
                        WidgetSpec(id: "sld_speed", type: .slider, title: "巡航目标速度", span: 2, action: "set_speed", target: "tx", bindKey: "targetSpeed", unit: "cm/s", min: 0, max: 120, step: 5, defaultValue: 40),
                        WidgetSpec(id: "btn_calib", type: .button, title: "IMU 零点校准", icon: "gyroscope", span: 1, action: "calibrate_imu", target: "tx", style: .primary),
                        WidgetSpec(id: "btn_estop", type: .button, title: "紧急急停", icon: "exclamationmark.octagon.fill", span: 1, action: "estop", target: "tx", style: .danger)
                    ]
                ),
                DashboardPage(
                    id: "telemetry",
                    title: "实时波形",
                    icon: "waveform.path.ecg",
                    widgets: [
                        WidgetSpec(id: "val_pitch", type: .value, title: "俯仰角 Pitch", span: 1, bindKey: "pitch", unit: "°", precision: 2),
                        WidgetSpec(id: "val_roll", type: .value, title: "横滚角 Roll", span: 1, bindKey: "roll", unit: "°", precision: 2),
                        WidgetSpec(
                            id: "cht_imu",
                            type: .chart,
                            title: "IMU 实时姿态曲线",
                            span: 2,
                            unit: "°",
                            channels: [
                                ChartChannel(key: "pitch", label: "Pitch", color: "#38BDF8"),
                                ChartChannel(key: "roll", label: "Roll", color: "#F59E0B")
                            ],
                            maxPoints: 80
                        ),
                        WidgetSpec(id: "log_console", type: .console, title: "协议收发终端", span: 2, maxLines: 120)
                    ]
                )
            ]
        )

        let script = """
        -- BleForge Lua 5.4 机器人二进制协议编解码示例
        -- 下行帧格式: [0xAA, cmd, payload..., crc16_lo, crc16_hi]
        -- 上行帧格式: [0x55, armed, batt_hi, batt_lo, pitch_hi, pitch_lo, roll_hi, roll_lo, spd_hi, spd_lo, crc16_lo, crc16_hi]

        local function with_crc16(frame)
            local crc = bleforge.crc16(frame)
            table.insert(frame, crc & 0xFF)
            table.insert(frame, (crc >> 8) & 0xFF)
            return frame
        end

        local function to_int16(hi, lo)
            local v = (hi << 8) | lo
            if v >= 32768 then v = v - 65536 end
            return v
        end

        function encode(action, value, state)
            if action == "set_armed" then
                local flag = value and 1 or 0
                bleforge.log("切换使能状态 -> " .. tostring(flag))
                return { target = "tx", bytes = with_crc16({ 0xAA, 0x01, flag }) }
            elseif action == "set_speed" then
                local spd = math.floor(tonumber(value) or 0)
                return { target = "tx", bytes = with_crc16({ 0xAA, 0x02, (spd >> 8) & 0xFF, spd & 0xFF }) }
            elseif action == "drive" then
                local codeMap = { stop = 0, up = 1, down = 2, left = 3, right = 4 }
                local code = codeMap[tostring(value)] or 0
                bleforge.log("运动指令: " .. tostring(value))
                return { target = "tx", bytes = with_crc16({ 0xAA, 0x03, code }) }
            elseif action == "calibrate_imu" then
                bleforge.log("发送 IMU 校准指令")
                return { target = "tx", bytes = with_crc16({ 0xAA, 0x04, 0x01 }) }
            elseif action == "estop" then
                bleforge.log("触发紧急停止！")
                return { target = "tx", bytes = with_crc16({ 0xAA, 0xFF, 0x00 }) }
            end
            return nil
        end

        function decode(alias, bytes, state)
            if #bytes < 12 or bytes[1] ~= 0x55 then
                return nil
            end
            local body = {}
            for i = 1, 10 do body[i] = bytes[i] end
            local expected = bleforge.crc16(body)
            local got = bytes[11] | (bytes[12] << 8)
            if expected ~= got then
                bleforge.log("CRC16 校验失败: got=" .. tostring(got) .. " exp=" .. tostring(expected))
                return nil
            end

            local armed = (bytes[2] == 1)
            local batt = ((bytes[3] << 8) | bytes[4]) / 100.0
            local pitch = to_int16(bytes[5], bytes[6]) / 100.0
            local roll = to_int16(bytes[7], bytes[8]) / 100.0
            local spd = (bytes[9] << 8) | bytes[10]

            return {
                armed = armed,
                battery = batt,
                pitch = pitch,
                roll = roll,
                targetSpeed = spd
            }
        end
        """

        return ProfilePackage(
            manifest: manifest,
            script: script,
            revision: "builtin-1.0.0",
            source: .builtin
        )
    }

    /// Template 2: Environment Sensor Hub (JavaScriptCore + CRC8)
    public static func sensorHubJS() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.template.sensor-hub-js",
            name: "环境传感器节点 (JS)",
            version: "1.0.0",
            category: "基础与通用",
            description: "JavaScriptCore 协议解析示例：温湿度监控、采样率调节与报警灯控制",
            runtime: .js,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-EnvSensor"],
                serviceUUIDs: [BleForgeUUIDs.sensorService]
            ),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.sensorService, characteristic: BleForgeUUIDs.sensorTX, writeType: .withResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.sensorService, characteristic: BleForgeUUIDs.sensorRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "env",
                    title: "环境监控",
                    icon: "thermometer.medium",
                    widgets: [
                        WidgetSpec(id: "val_temp", type: .value, title: "温度", span: 1, bindKey: "temp", unit: "°C", precision: 1),
                        WidgetSpec(id: "val_hum", type: .value, title: "相对湿度", span: 1, bindKey: "humidity", unit: "%", precision: 1),
                        WidgetSpec(id: "tgl_led", type: .toggle, title: "板载提示灯", span: 2, action: "set_led", target: "tx", bindKey: "led"),
                        WidgetSpec(id: "sld_rate", type: .slider, title: "上报频率", span: 2, action: "set_rate", target: "tx", bindKey: "rateHz", unit: "Hz", min: 1, max: 10, step: 1, defaultValue: 4),
                        WidgetSpec(
                            id: "cht_env",
                            type: .chart,
                            title: "温湿度趋势",
                            span: 2,
                            channels: [
                                ChartChannel(key: "temp", label: "温度 °C", color: "#FB7185"),
                                ChartChannel(key: "humidity", label: "湿度 %", color: "#34D399")
                            ],
                            maxPoints: 60
                        ),
                        WidgetSpec(id: "log_env", type: .console, title: "收发日志", span: 2, maxLines: 80)
                    ]
                )
            ]
        )

        let script = """
        // BleForge JavaScriptCore 传感器协议示例 (CRC-8/MAXIM)
        function encode(action, value, state) {
            if (action === "set_led") {
                const payload = [0xA5, 0x01, value ? 1 : 0];
                payload.push(bleforge.crc8(payload));
                bleforge.log("切换 LED -> " + (value ? "ON" : "OFF"));
                return { target: "tx", bytes: payload };
            }
            if (action === "set_rate") {
                const hz = Math.max(1, Math.min(20, Math.round(Number(value) || 4)));
                const payload = [0xA5, 0x02, hz];
                payload.push(bleforge.crc8(payload));
                bleforge.log("设置采样率 -> " + hz + "Hz");
                return { target: "tx", bytes: payload };
            }
            return null;
        }

        function decode(alias, bytes, state) {
            if (bytes.length < 7 || bytes[0] !== 0x5A) return null;
            const body = bytes.slice(0, 6);
            if (bleforge.crc8(body) !== bytes[6]) {
                bleforge.log("CRC8 校验失败");
                return null;
            }
            const temp = ((bytes[1] << 8) | bytes[2]) / 10.0;
            const hum = ((bytes[3] << 8) | bytes[4]) / 10.0;
            const led = bytes[5] === 1;
            return { temp: temp, humidity: hum, led: led };
        }
        """

        return ProfilePackage(
            manifest: manifest,
            script: script,
            revision: "builtin-1.0.0",
            source: .builtin
        )
    }

    /// Template 3: Pure Config Zero-Script Nordic UART Console
    public static func genericUART() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.template.nus-uart",
            name: "通用串口透传 (NUS 免脚本)",
            version: "1.0.0",
            category: "基础与通用",
            description: "纯 JSON 声明式配置，无需写任何脚本即可调试 Nordic UART 透传模块",
            runtime: .none,
            deviceFilter: DeviceFilter(
                namePrefixes: ["Nordic", "UART", "BLE-"],
                serviceUUIDs: [BleForgeUUIDs.nusService]
            ),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.nusService, characteristic: BleForgeUUIDs.nusRX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.nusService, characteristic: BleForgeUUIDs.nusTX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "uart",
                    title: "UART 透传",
                    icon: "terminal.fill",
                    widgets: [
                        WidgetSpec(id: "btn_at", type: .button, title: "发送 AT", span: 1, target: "tx", payloadUtf8: "AT\r\n", style: .primary),
                        WidgetSpec(id: "btn_ver", type: .button, title: "查询版本", span: 1, target: "tx", payloadUtf8: "AT+VER?\r\n", style: .secondary),
                        WidgetSpec(id: "btn_hex", type: .button, title: "发心跳帧 HEX", span: 2, target: "tx", payloadHex: "AA 55 01 00 56", style: .success),
                        WidgetSpec(id: "inp_utf8", type: .input, title: "UTF-8 指令发送", span: 2, target: "tx", placeholder: "输入 AT 指令或文本…", inputMode: .utf8),
                        WidgetSpec(id: "inp_hex", type: .input, title: "HEX 字节流发送", span: 2, target: "tx", placeholder: "例如: AA 01 02 FF", inputMode: .hex),
                        WidgetSpec(id: "log_uart", type: .console, title: "串口收发日志", span: 2, maxLines: 150)
                    ]
                )
            ]
        )

        return ProfilePackage(
            manifest: manifest,
            script: "",
            revision: "builtin-1.0.0",
            source: .builtin
        )
    }
}
