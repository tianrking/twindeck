import Foundation

public enum RoboticsAndPX4Templates {
    public static func all() -> [ProfilePackage] {
        [
            roboticArm6DOF(),
            humanoidBiped(),
            quadrupedRobot(),
            px4Multicopter(),
            px4VTOLAndFixedWing(),
            px4RoverAndUSV()
        ]
    }

    // MARK: - 1. 6-DOF Robotic Arm (J1-J6 + Gripper + Presets + Current Chart)

    public static func roboticArm6DOF() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.template.arm-6dof-lua",
            name: "6 轴工业/桌面机械臂 (Lua)",
            version: "1.0.0",
            description: "J1~J6 关节角同步控制与实际反馈、末端夹爪、Home/Ready 预设姿态、扭矩使能与关节电流波形",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-Arm", "MyCobot", "Arm6DOF"],
                serviceUUIDs: [BleForgeUUIDs.armService]
            ),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.armService, characteristic: BleForgeUUIDs.armTX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.armService, characteristic: BleForgeUUIDs.armRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "joints",
                    title: "6 轴关节",
                    icon: "wrench.and.screwdriver.fill",
                    widgets: [
                        WidgetSpec(id: "st_torque", type: .status, title: "伺服力矩", bindKey: "torqueOn", trueLabel: "已上电 (HOLD)", falseLabel: "自由示教 (FREE)"),
                        WidgetSpec(id: "val_cur", type: .value, title: "总电流", bindKey: "busCurrent", unit: "A", precision: 2),
                        WidgetSpec(id: "tgl_torque", type: .toggle, title: "伺服力矩使能（关=拖动示教）", span: 2, action: "set_torque", target: "tx", bindKey: "torqueOn"),
                        WidgetSpec(
                            id: "mode_pose",
                            type: .modePicker,
                            title: "快捷预设姿态",
                            span: 2,
                            action: "goto_pose",
                            target: "tx",
                            bindKey: "pose",
                            modes: [
                                ModeOptionSpec(label: "HOME 归零", value: "home", icon: "house.fill", style: .primary),
                                ModeOptionSpec(label: "READY 待命", value: "ready", icon: "hand.raised.fill", style: .success),
                                ModeOptionSpec(label: "PICK 抓取位", value: "pick", icon: "arrow.down.to.line", style: .secondary),
                                ModeOptionSpec(label: "急停", value: "estop", icon: "octagon.fill", style: .danger)
                            ]
                        ),
                        WidgetSpec(
                            id: "jg_arm6",
                            type: .jointGroup,
                            title: "J1 ~ J6 关节角度控制",
                            span: 2,
                            action: "set_joint",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "j1", label: "J1 底座旋转", min: -170, max: 170, step: 1, defaultValue: 0, unit: "°", bindKey: "j1"),
                                JointAxisSpec(id: "j2", label: "J2 大臂俯仰", min: -120, max: 120, step: 1, defaultValue: 0, unit: "°", bindKey: "j2"),
                                JointAxisSpec(id: "j3", label: "J3 小臂肘部", min: -145, max: 145, step: 1, defaultValue: 0, unit: "°", bindKey: "j3"),
                                JointAxisSpec(id: "j4", label: "J4 腕部翻转", min: -180, max: 180, step: 1, defaultValue: 0, unit: "°", bindKey: "j4"),
                                JointAxisSpec(id: "j5", label: "J5 腕部俯仰", min: -120, max: 120, step: 1, defaultValue: 0, unit: "°", bindKey: "j5"),
                                JointAxisSpec(id: "j6", label: "J6 法兰旋转", min: -180, max: 180, step: 1, defaultValue: 0, unit: "°", bindKey: "j6")
                            ]
                        ),
                        WidgetSpec(id: "sld_grip", type: .slider, title: "末端夹爪开合度", span: 2, action: "set_gripper", target: "tx", bindKey: "gripper", unit: "%", min: 0, max: 100, step: 5, defaultValue: 50)
                    ]
                ),
                DashboardPage(
                    id: "arm_scope",
                    title: "角度与电流",
                    icon: "waveform.path.ecg",
                    widgets: [
                        WidgetSpec(
                            id: "cht_arm_joints",
                            type: .chart,
                            title: "J1 / J2 / J3 实时跟踪曲线",
                            span: 2,
                            unit: "°",
                            channels: [
                                ChartChannel(key: "j1", label: "J1", color: "#38BDF8"),
                                ChartChannel(key: "j2", label: "J2", color: "#F59E0B"),
                                ChartChannel(key: "j3", label: "J3", color: "#10B981")
                            ],
                            maxPoints: 90
                        ),
                        WidgetSpec(id: "log_arm", type: .console, title: "机械臂报文日志", span: 2, maxLines: 100)
                    ]
                )
            ]
        )

        let script = """
        -- 6-DOF 机械臂二进制协议 (CRC-16/MODBUS)
        -- TX: [0xAB, cmd, payload..., crc_lo, crc_hi]
        -- RX: [0xBA, torque, cur_hi, cur_lo, j1..j6 (int16 * 10), grip, crc_lo, crc_hi]
        local jointIndex = { j1=1, j2=2, j3=3, j4=4, j5=5, j6=6 }

        local function frame_crc16(f)
            local crc = bleforge.crc16(f)
            table.insert(f, crc & 0xFF)
            table.insert(f, (crc >> 8) & 0xFF)
            return f
        end

        local function to_int16(hi, lo)
            local v = (hi << 8) | lo
            if v >= 32768 then v = v - 65536 end
            return v
        end

        function encode(action, value, state)
            if action == "set_torque" then
                return { target = "tx", bytes = frame_crc16({ 0xAB, 0x01, value and 1 or 0 }) }
            elseif action == "set_joint" and type(value) == "table" then
                local idx = jointIndex[tostring(value.joint)] or 1
                local deg10 = math.floor((tonumber(value.value) or 0) * 10)
                if deg10 < 0 then deg10 = deg10 + 65536 end
                bleforge.log(string.format("Joint %s -> %.1f°", tostring(value.joint), (tonumber(value.value) or 0)))
                return { target = "tx", bytes = frame_crc16({ 0xAB, 0x02, idx, (deg10 >> 8) & 0xFF, deg10 & 0xFF }) }
            elseif action == "set_gripper" then
                local pct = math.max(0, math.min(100, math.floor(tonumber(value) or 0)))
                return { target = "tx", bytes = frame_crc16({ 0xAB, 0x03, pct }) }
            elseif action == "goto_pose" then
                local pmap = { home=0, ready=1, pick=2, estop=255 }
                local code = pmap[tostring(value)] or 0
                bleforge.log("切换姿态: " .. tostring(value))
                return { target = "tx", bytes = frame_crc16({ 0xAB, 0x04, code }) }
            end
            return nil
        end

        function decode(alias, bytes, state)
            if #bytes < 19 or bytes[1] ~= 0xBA then return nil end
            local body = {}
            for i = 1, 17 do body[i] = bytes[i] end
            local exp = bleforge.crc16(body)
            local got = bytes[18] | (bytes[19] << 8)
            if exp ~= got then return nil end

            return {
                torqueOn = (bytes[2] == 1),
                busCurrent = ((bytes[3] << 8) | bytes[4]) / 100.0,
                j1 = to_int16(bytes[5], bytes[6]) / 10.0,
                j2 = to_int16(bytes[7], bytes[8]) / 10.0,
                j3 = to_int16(bytes[9], bytes[10]) / 10.0,
                j4 = to_int16(bytes[11], bytes[12]) / 10.0,
                j5 = to_int16(bytes[13], bytes[14]) / 10.0,
                j6 = to_int16(bytes[15], bytes[16]) / 10.0,
                gripper = bytes[17]
            }
        end
        """

        return ProfilePackage(manifest: manifest, script: script, revision: "builtin-1.0.0", source: .builtin)
    }

    // MARK: - 2. Humanoid Biped Robot (Gaits + Dual Joysticks + Upper/Lower Body Joints + Attitude)

    public static func humanoidBiped() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.template.humanoid-lua",
            name: "双足人形机器人 (Humanoid)",
            version: "1.0.0",
            description: "人形机器人步态切换（站立/行走/挥手/阻尼保护）、双摇杆运动控制、躯干姿态仪与上下肢关节微调",
            runtime: .lua,
            deviceFilter: DeviceFilter(namePrefixes: ["BF-Humanoid", "Unitree", "G1", "H1"]),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.robotService, characteristic: BleForgeUUIDs.robotTX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.robotService, characteristic: BleForgeUUIDs.robotRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "locomotion",
                    title: "步态与遥控",
                    icon: "figure.walk",
                    widgets: [
                        WidgetSpec(id: "st_hr", type: .status, title: "控制器状态", bindKey: "armed", trueLabel: "运控在线", falseLabel: "阻尼保护"),
                        WidgetSpec(id: "val_hbatt", type: .value, title: "高压电池", bindKey: "battery", unit: "V", precision: 2),
                        WidgetSpec(
                            id: "mode_gait",
                            type: .modePicker,
                            title: "人形步态 / 动作模式",
                            span: 2,
                            action: "set_gait",
                            target: "tx",
                            bindKey: "gait",
                            modes: [
                                ModeOptionSpec(label: "STAND 站立", value: "stand", icon: "figure.stand", style: .primary),
                                ModeOptionSpec(label: "WALK 行走", value: "walk", icon: "figure.walk", style: .success),
                                ModeOptionSpec(label: "SQUAT 蹲起", value: "squat", icon: "arrow.down.circle", style: .secondary),
                                ModeOptionSpec(label: "WAVE 挥手", value: "wave", icon: "hand.wave.fill", style: .secondary),
                                ModeOptionSpec(label: "DAMP 阻尼急停", value: "damp", icon: "exclamationmark.octagon.fill", style: .danger)
                            ]
                        ),
                        WidgetSpec(id: "joy_move", type: .joystick, title: "平移速度 (Vx/Vy)", span: 1, action: "vel_xy", target: "tx", xLabel: "Vy", yLabel: "Vx", autoCenterX: true, autoCenterY: true),
                        WidgetSpec(id: "joy_yaw", type: .joystick, title: "偏航 / 身高", span: 1, action: "yaw_height", target: "tx", xLabel: "Yaw", yLabel: "H+", autoCenterX: true, autoCenterY: true),
                        WidgetSpec(id: "att_torso", type: .attitude, title: "躯干 IMU 平衡姿态", span: 2, pitchKey: "pitch", rollKey: "roll", yawKey: "yaw")
                    ]
                ),
                DashboardPage(
                    id: "body_joints",
                    title: "全身关节",
                    icon: "figure.arms.open",
                    widgets: [
                        WidgetSpec(
                            id: "jg_upper",
                            type: .jointGroup,
                            title: "上肢与腰部关节微调",
                            span: 2,
                            action: "set_body_joint",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "waist_yaw", label: "腰部偏航 Waist Yaw", min: -90, max: 90, step: 1, defaultValue: 0, bindKey: "waist_yaw"),
                                JointAxisSpec(id: "l_shoulder", label: "左肩俯仰 L-Shoulder", min: -150, max: 150, step: 1, defaultValue: 0, bindKey: "l_shoulder"),
                                JointAxisSpec(id: "l_elbow", label: "左肘弯曲 L-Elbow", min: -120, max: 20, step: 1, defaultValue: -20, bindKey: "l_elbow"),
                                JointAxisSpec(id: "r_shoulder", label: "右肩俯仰 R-Shoulder", min: -150, max: 150, step: 1, defaultValue: 0, bindKey: "r_shoulder"),
                                JointAxisSpec(id: "r_elbow", label: "右肘弯曲 R-Elbow", min: -120, max: 20, step: 1, defaultValue: -20, bindKey: "r_elbow"),
                                JointAxisSpec(id: "head_yaw", label: "头部偏航 Head Yaw", min: -60, max: 60, step: 1, defaultValue: 0, bindKey: "head_yaw")
                            ]
                        ),
                        WidgetSpec(id: "log_humanoid", type: .console, title: "人形运控日志", span: 2, maxLines: 80)
                    ]
                )
            ]
        )

        let script = """
        -- 双足人形机器人运控协议 (Lua 5.4 + CRC-16)
        local function pack_crc(f)
            local c = bleforge.crc16(f)
            table.insert(f, c & 0xFF)
            table.insert(f, (c >> 8) & 0xFF)
            return f
        end

        local function clamp_i8(v)
            local n = math.max(-127, math.min(127, math.floor(v)))
            if n < 0 then n = n + 256 end
            return n
        end

        function encode(action, value, state)
            if action == "set_gait" then
                local g = { stand=1, walk=2, squat=3, wave=4, damp=0 }
                bleforge.log("切换人形步态 -> " .. tostring(value))
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x10, g[tostring(value)] or 0 }) }
            elseif action == "vel_xy" and type(value) == "table" then
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x11, clamp_i8((value.y or 0) * 100), clamp_i8((value.x or 0) * 100) }) }
            elseif action == "yaw_height" and type(value) == "table" then
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x12, clamp_i8((value.x or 0) * 100), clamp_i8((value.y or 0) * 100) }) }
            elseif action == "set_body_joint" and type(value) == "table" then
                local jmap = { waist_yaw=1, l_shoulder=2, l_elbow=3, r_shoulder=4, r_elbow=5, head_yaw=6 }
                local idx = jmap[tostring(value.joint)] or 1
                local deg = math.floor(tonumber(value.value) or 0)
                if deg < 0 then deg = deg + 65536 end
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x13, idx, (deg >> 8) & 0xFF, deg & 0xFF }) }
            end
            return nil
        end

        function decode(alias, bytes, state)
            -- 兼容虚拟机器人底盘 0x55 帧以便直接体验姿态仪与波形
            if #bytes >= 12 and bytes[1] == 0x55 then
                local function s16(h, l) local v=(h<<8)|l; return v>=32768 and v-65536 or v end
                return {
                    armed = (bytes[2] == 1),
                    battery = ((bytes[3] << 8) | bytes[4]) / 100.0,
                    pitch = s16(bytes[5], bytes[6]) / 100.0,
                    roll = s16(bytes[7], bytes[8]) / 100.0
                }
            end
            return nil
        end
        """

        return ProfilePackage(manifest: manifest, script: script, revision: "builtin-1.0.0", source: .builtin)
    }

    // MARK: - 3. Quadruped Robot Dog (Trot / Crawl / Stand / Dual Joysticks / 4-Leg Joints)

    public static func quadrupedRobot() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.template.quadruped-lua",
            name: "四足机器狗 (Quadruped)",
            version: "1.0.0",
            description: "四足步态切换（Trot/Crawl/Bound/Sit）、双摇杆全向运动、机身高度调节与四腿髋/膝关节微调",
            runtime: .lua,
            deviceFilter: DeviceFilter(namePrefixes: ["BF-Dog", "Go2", "Spot", "Quadruped"]),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.robotService, characteristic: BleForgeUUIDs.robotTX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.robotService, characteristic: BleForgeUUIDs.robotRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "dog_drive",
                    title: "四足遥控",
                    icon: "pawprint.fill",
                    widgets: [
                        WidgetSpec(
                            id: "mode_dog",
                            type: .modePicker,
                            title: "四足步态切换",
                            span: 2,
                            action: "dog_gait",
                            target: "tx",
                            bindKey: "dogGait",
                            modes: [
                                ModeOptionSpec(label: "STAND 站立", value: "stand", style: .primary),
                                ModeOptionSpec(label: "TROT 小跑", value: "trot", style: .success),
                                ModeOptionSpec(label: "CRAWL 爬行", value: "crawl", style: .secondary),
                                ModeOptionSpec(label: "SIT 坐下", value: "sit", style: .secondary),
                                ModeOptionSpec(label: "DAMP 趴下急停", value: "damp", style: .danger)
                            ]
                        ),
                        WidgetSpec(id: "joy_dog_l", type: .joystick, title: "全向移动 (Vx/Vy)", span: 1, action: "dog_vel", target: "tx", xLabel: "Vy", yLabel: "Vx"),
                        WidgetSpec(id: "joy_dog_r", type: .joystick, title: "偏航 / 机身俯仰", span: 1, action: "dog_att", target: "tx", xLabel: "Yaw", yLabel: "Pitch"),
                        WidgetSpec(id: "sld_dog_h", type: .slider, title: "机身离地高度", span: 2, action: "dog_height", target: "tx", bindKey: "bodyHeight", unit: "cm", min: 15, max: 38, step: 1, defaultValue: 28),
                        WidgetSpec(id: "att_dog", type: .attitude, title: "机身 IMU 姿态仪", span: 2, pitchKey: "pitch", rollKey: "roll", yawKey: "yaw")
                    ]
                ),
                DashboardPage(
                    id: "dog_legs",
                    title: "四腿关节",
                    icon: "slider.horizontal.3",
                    widgets: [
                        WidgetSpec(
                            id: "jg_legs",
                            type: .jointGroup,
                            title: "单腿标定关节测试 (FL/FR/RL/RR)",
                            span: 2,
                            action: "leg_joint",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "fl_hip", label: "左前腿 FL 大腿", min: -60, max: 90, defaultValue: 35, bindKey: "fl_hip"),
                                JointAxisSpec(id: "fl_knee", label: "左前腿 FL 小腿", min: -130, max: -20, defaultValue: -70, bindKey: "fl_knee"),
                                JointAxisSpec(id: "fr_hip", label: "右前腿 FR 大腿", min: -60, max: 90, defaultValue: 35, bindKey: "fr_hip"),
                                JointAxisSpec(id: "fr_knee", label: "右前腿 FR 小腿", min: -130, max: -20, defaultValue: -70, bindKey: "fr_knee"),
                                JointAxisSpec(id: "rl_hip", label: "左后腿 RL 大腿", min: -60, max: 90, defaultValue: 35, bindKey: "rl_hip"),
                                JointAxisSpec(id: "rr_hip", label: "右后腿 RR 大腿", min: -60, max: 90, defaultValue: 35, bindKey: "rr_hip")
                            ]
                        )
                    ]
                )
            ]
        )

        let script = """
        local function pack_crc(f)
            local c = bleforge.crc16(f)
            table.insert(f, c & 0xFF)
            table.insert(f, (c >> 8) & 0xFF)
            return f
        end
        local function i8(v) local n = math.max(-127, math.min(127, math.floor(v))); return n < 0 and n + 256 or n end

        function encode(action, value, state)
            if action == "dog_gait" then
                local m = { damp=0, stand=1, trot=2, crawl=3, sit=4 }
                bleforge.log("四足步态 -> " .. tostring(value))
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x20, m[tostring(value)] or 0 }) }
            elseif action == "dog_vel" and type(value) == "table" then
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x21, i8((value.y or 0) * 100), i8((value.x or 0) * 100) }) }
            elseif action == "dog_att" and type(value) == "table" then
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x22, i8((value.x or 0) * 100), i8((value.y or 0) * 100) }) }
            elseif action == "dog_height" then
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x23, math.floor(tonumber(value) or 28) }) }
            elseif action == "leg_joint" and type(value) == "table" then
                local idxMap = { fl_hip=1, fl_knee=2, fr_hip=3, fr_knee=4, rl_hip=5, rr_hip=6 }
                local deg = math.floor(tonumber(value.value) or 0)
                if deg < 0 then deg = deg + 65536 end
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x24, idxMap[tostring(value.joint)] or 1, (deg >> 8) & 0xFF, deg & 0xFF }) }
            end
            return nil
        end

        function decode(alias, bytes, state)
            if #bytes >= 12 and bytes[1] == 0x55 then
                local function s16(h, l) local v=(h<<8)|l; return v>=32768 and v-65536 or v end
                return {
                    armed = (bytes[2] == 1),
                    battery = ((bytes[3] << 8) | bytes[4]) / 100.0,
                    pitch = s16(bytes[5], bytes[6]) / 100.0,
                    roll = s16(bytes[7], bytes[8]) / 100.0
                }
            end
            return nil
        end
        """

        return ProfilePackage(manifest: manifest, script: script, revision: "builtin-1.0.0", source: .builtin)
    }

    // MARK: - 4. PX4 Multicopter (Real MAVLink v2 0xFD + X.25 CRC16 + Horizon + Mode 2 Sticks)

    public static func px4Multicopter() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.template.px4-multicopter",
            name: "PX4 多旋翼无人机 (MAVLink v2)",
            version: "1.0.0",
            description: "标准 PX4 MAVLink v2 (0xFD + X.25 CRC) 飞控调试台：人工地平线、美国手双摇杆、飞行模式切换与起飞/返航/上锁",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-PX4", "PX4", "MAVLink", "FMU"],
                serviceUUIDs: [BleForgeUUIDs.mavlinkService]
            ),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.mavlinkService, characteristic: BleForgeUUIDs.mavlinkTX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.mavlinkService, characteristic: BleForgeUUIDs.mavlinkRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "px4_flight",
                    title: "飞行控制台",
                    icon: "airplane.circle.fill",
                    widgets: [
                        WidgetSpec(id: "st_px4_arm", type: .status, title: "飞控解锁", bindKey: "armed", trueLabel: "ARMED 已解锁", falseLabel: "DISARMED 上锁"),
                        WidgetSpec(id: "val_px4_batt", type: .value, title: "电池电压", bindKey: "battery", unit: "V", precision: 2),
                        WidgetSpec(id: "att_px4", type: .attitude, title: "PX4 航空姿态仪 (ATTITUDE)", span: 2, pitchKey: "pitch", rollKey: "roll", yawKey: "yaw", altitudeKey: "altitude"),
                        WidgetSpec(
                            id: "mode_px4",
                            type: .modePicker,
                            title: "PX4 飞行模式 (MAV_CMD_DO_SET_MODE)",
                            span: 2,
                            action: "px4_mode",
                            target: "tx",
                            bindKey: "flightMode",
                            modes: [
                                ModeOptionSpec(label: "MANUAL", value: "MANUAL", style: .secondary),
                                ModeOptionSpec(label: "ALTCTL", value: "ALTCTL", style: .primary),
                                ModeOptionSpec(label: "POSCTL", value: "POSCTL", style: .primary),
                                ModeOptionSpec(label: "OFFBOARD", value: "OFFBOARD", style: .success),
                                ModeOptionSpec(label: "HOLD", value: "HOLD", style: .secondary),
                                ModeOptionSpec(label: "RTL 返航", value: "RTL", icon: "house.fill", style: .danger)
                            ]
                        ),
                        WidgetSpec(id: "btn_px4_arm", type: .button, title: "ARM 解锁", icon: "lock.open.fill", action: "px4_arm", target: "tx", style: .success),
                        WidgetSpec(id: "btn_px4_disarm", type: .button, title: "DISARM 上锁", icon: "lock.fill", action: "px4_disarm", target: "tx", style: .danger),
                        WidgetSpec(id: "btn_px4_takeoff", type: .button, title: "一键起飞 (5m)", icon: "arrow.up.circle.fill", action: "px4_takeoff", target: "tx", style: .primary),
                        WidgetSpec(id: "btn_px4_land", type: .button, title: "原地降落", icon: "arrow.down.circle.fill", action: "px4_land", target: "tx", style: .secondary),
                        WidgetSpec(id: "joy_mode2_l", type: .joystick, title: "左杆: 油门 / 偏航", span: 1, action: "rc_left", target: "tx", defaultValue: -1.0, xLabel: "Yaw", yLabel: "Thr", autoCenterX: true, autoCenterY: false),
                        WidgetSpec(id: "joy_mode2_r", type: .joystick, title: "右杆: 俯仰 / 横滚", span: 1, action: "rc_right", target: "tx", xLabel: "Roll", yLabel: "Pitch", autoCenterX: true, autoCenterY: true)
                    ]
                ),
                DashboardPage(
                    id: "px4_tel",
                    title: "MAVLink 遥测",
                    icon: "waveform.path.ecg",
                    widgets: [
                        WidgetSpec(id: "val_alt", type: .value, title: "相对高度", bindKey: "altitude", unit: "m", precision: 2),
                        WidgetSpec(id: "val_gs", type: .value, title: "地速", bindKey: "groundspeed", unit: "m/s", precision: 1),
                        WidgetSpec(
                            id: "cht_px4_att",
                            type: .chart,
                            title: "飞控姿态三轴曲线",
                            span: 2,
                            unit: "°",
                            channels: [
                                ChartChannel(key: "pitch", label: "Pitch", color: "#38BDF8"),
                                ChartChannel(key: "roll", label: "Roll", color: "#F59E0B"),
                                ChartChannel(key: "altitude", label: "Alt(m)", color: "#10B981")
                            ],
                            maxPoints: 90
                        ),
                        WidgetSpec(id: "log_px4", type: .console, title: "MAVLink v2 日志", span: 2, maxLines: 100)
                    ]
                )
            ]
        )

        return ProfilePackage(manifest: manifest, script: sharedPX4MavlinkLuaScript(), revision: "builtin-1.0.0", source: .builtin)
    }

    // MARK: - 5. PX4 VTOL & Fixed-Wing (Transition MC <-> FW + Airspeed + Horizon)

    public static func px4VTOLAndFixedWing() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.template.px4-vtol",
            name: "PX4 垂起 VTOL / 固定翼",
            version: "1.0.0",
            description: "PX4 VTOL 与固定翼调试台：旋翼 ↔ 固定翼模式过渡 (MAV_CMD_DO_VTOL_TRANSITION)、空速/爬升率监控与 MAVLink v2 协议",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-PX4", "PX4-VTOL", "PX4-FW"],
                serviceUUIDs: [BleForgeUUIDs.mavlinkService]
            ),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.mavlinkService, characteristic: BleForgeUUIDs.mavlinkTX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.mavlinkService, characteristic: BleForgeUUIDs.mavlinkRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "vtol_main",
                    title: "VTOL / 固定翼",
                    icon: "airplane",
                    widgets: [
                        WidgetSpec(id: "st_vtol_arm", type: .status, title: "飞控状态", bindKey: "armed", trueLabel: "ARMED", falseLabel: "DISARMED"),
                        WidgetSpec(id: "val_airspeed", type: .value, title: "指示空速", bindKey: "groundspeed", unit: "m/s", precision: 1),
                        WidgetSpec(id: "att_vtol", type: .attitude, title: "固定翼 / VTOL 姿态仪", span: 2, pitchKey: "pitch", rollKey: "roll", yawKey: "yaw", altitudeKey: "altitude"),
                        WidgetSpec(
                            id: "mode_vtol_trans",
                            type: .modePicker,
                            title: "VTOL 构型转换 (DO_VTOL_TRANSITION)",
                            span: 2,
                            action: "px4_vtol_transition",
                            target: "tx",
                            bindKey: "vtolState",
                            modes: [
                                ModeOptionSpec(label: "MC 多旋翼悬停", value: "MC", icon: "helicopter", style: .primary),
                                ModeOptionSpec(label: "FW 固定翼巡航", value: "FW", icon: "airplane", style: .success)
                            ]
                        ),
                        WidgetSpec(
                            id: "mode_fw",
                            type: .modePicker,
                            title: "PX4 飞行模式",
                            span: 2,
                            action: "px4_mode",
                            target: "tx",
                            bindKey: "flightMode",
                            modes: [
                                ModeOptionSpec(label: "MANUAL", value: "MANUAL", style: .secondary),
                                ModeOptionSpec(label: "STABILIZED", value: "STABILIZED", style: .primary),
                                ModeOptionSpec(label: "POSCTL", value: "POSCTL", style: .primary),
                                ModeOptionSpec(label: "MISSION", value: "MISSION", style: .success),
                                ModeOptionSpec(label: "RTL 盘旋返航", value: "RTL", style: .danger)
                            ]
                        ),
                        WidgetSpec(id: "btn_vtol_arm", type: .button, title: "ARM 解锁", action: "px4_arm", target: "tx", style: .success),
                        WidgetSpec(id: "btn_vtol_disarm", type: .button, title: "DISARM 上锁", action: "px4_disarm", target: "tx", style: .danger),
                        WidgetSpec(id: "joy_fw_l", type: .joystick, title: "油门 / 方向舵", span: 1, action: "rc_left", target: "tx", defaultValue: -1.0, xLabel: "Rud", yLabel: "Thr", autoCenterX: true, autoCenterY: false),
                        WidgetSpec(id: "joy_fw_r", type: .joystick, title: "升降舵 / 副翼", span: 1, action: "rc_right", target: "tx", xLabel: "Ail", yLabel: "Elev")
                    ]
                )
            ]
        )

        return ProfilePackage(manifest: manifest, script: sharedPX4MavlinkLuaScript(), revision: "builtin-1.0.0", source: .builtin)
    }

    // MARK: - 6. PX4 UGV Rover / USV Boat (Ackermann / Differential + MAVLink v2)

    public static func px4RoverAndUSV() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.template.px4-rover",
            name: "PX4 无人车 Rover / 无人船 USV",
            version: "1.0.0",
            description: "PX4 UGV/USV 地面与水面载具控制台：转向/油门摇杆、MANUAL/ACRO/HOLD/MISSION/RTL 模式与 MAVLink v2 协议",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-PX4", "PX4-Rover", "PX4-USV"],
                serviceUUIDs: [BleForgeUUIDs.mavlinkService]
            ),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.mavlinkService, characteristic: BleForgeUUIDs.mavlinkTX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.mavlinkService, characteristic: BleForgeUUIDs.mavlinkRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "rover_main",
                    title: "Rover / USV",
                    icon: "car.fill",
                    widgets: [
                        WidgetSpec(id: "st_rov_arm", type: .status, title: "载具解锁", bindKey: "armed", trueLabel: "ARMED", falseLabel: "DISARMED"),
                        WidgetSpec(id: "val_rov_spd", type: .value, title: "当前航速", bindKey: "groundspeed", unit: "m/s", precision: 1),
                        WidgetSpec(id: "val_rov_hdg", type: .value, title: "磁航向", bindKey: "yaw", unit: "°", precision: 0),
                        WidgetSpec(id: "val_rov_batt", type: .value, title: "电池电压", bindKey: "battery", unit: "V", precision: 2),
                        WidgetSpec(
                            id: "mode_rover",
                            type: .modePicker,
                            title: "PX4 Rover / USV 模式",
                            span: 2,
                            action: "px4_mode",
                            target: "tx",
                            bindKey: "flightMode",
                            modes: [
                                ModeOptionSpec(label: "MANUAL 手动", value: "MANUAL", style: .primary),
                                ModeOptionSpec(label: "POSCTL 定向", value: "POSCTL", style: .primary),
                                ModeOptionSpec(label: "MISSION 航点", value: "MISSION", style: .success),
                                ModeOptionSpec(label: "HOLD 驻停", value: "HOLD", style: .secondary),
                                ModeOptionSpec(label: "RTL 返航", value: "RTL", style: .danger)
                            ]
                        ),
                        WidgetSpec(id: "joy_rover", type: .joystick, title: "油门 / 转向摇杆", span: 2, action: "rc_right", target: "tx", xLabel: "Steer", yLabel: "Throttle"),
                        WidgetSpec(id: "btn_rov_arm", type: .button, title: "ARM 解锁", action: "px4_arm", target: "tx", style: .success),
                        WidgetSpec(id: "btn_rov_stop", type: .button, title: "DISARM 急停", action: "px4_disarm", target: "tx", style: .danger),
                        WidgetSpec(id: "log_rover", type: .console, title: "MAVLink v2 日志", span: 2, maxLines: 80)
                    ]
                )
            ]
        )

        return ProfilePackage(manifest: manifest, script: sharedPX4MavlinkLuaScript(), revision: "builtin-1.0.0", source: .builtin)
    }

    // MARK: - Shared Authentic MAVLink v2 (0xFD + X.25 CRC16) Lua 5.4 Engine Script

    public static func sharedPX4MavlinkLuaScript() -> String {
        """
        -- 真实 PX4 MAVLink v2 (STX=0xFD, X.25 CRC16 with CRC_EXTRA) Lua 5.4 编解码器
        -- 支持:
        --   TX: COMMAND_LONG (msgid=76, CRC_EXTRA=152) -> ARM/DISARM/TAKEOFF/LAND/SET_MODE/VTOL_TRANSITION
        --       MANUAL_CONTROL (msgid=69, CRC_EXTRA=243) -> 摇杆归一化控制
        --   RX: HEARTBEAT (msgid=0, CRC_EXTRA=50)
        --       SYS_STATUS (msgid=1, CRC_EXTRA=124)
        --       ATTITUDE (msgid=30, CRC_EXTRA=39)
        --       VFR_HUD (msgid=74, CRC_EXTRA=20)

        local seq = 0
        local rcState = { x = 0, y = 0, z = 0, r = 0 }

        local function str_to_bytes(s)
            local t = {}
            for i = 1, #s do t[i] = string.byte(s, i) end
            return t
        end

        local function build_mavlink_v2(msgid, crc_extra, payload_str)
            local plen = #payload_str
            seq = (seq + 1) & 0xFF
            -- Header after STX: len, incompat, compat, seq, sysid(255 GCS), compid(190), msgid(24-bit LE)
            local hdr = string.pack("<BBBBBBB",
                plen, 0, 0, seq, 255, 190,
                msgid & 0xFF
            ) .. string.pack("<BB", (msgid >> 8) & 0xFF, (msgid >> 16) & 0xFF)

            local crc_input = str_to_bytes(hdr .. payload_str)
            local crc = bleforge.crc16Mavlink(crc_input, crc_extra)
            local full = string.char(0xFD) .. hdr .. payload_str .. string.pack("<H", crc)
            return str_to_bytes(full)
        end

        local function build_command_long(command_id, p1, p2, p3, p4, p5, p6, p7)
            -- MAVLink v2 wire order for COMMAND_LONG (76): 7 floats + uint16 cmd + uint8 target_sys + target_comp + confirmation
            local payload = string.pack("<fffffffHBBB",
                p1 or 0, p2 or 0, p3 or 0, p4 or 0, p5 or 0, p6 or 0, p7 or 0,
                command_id, 1, 1, 0
            )
            return build_mavlink_v2(76, 152, payload)
        end

        local function build_manual_control()
            -- MANUAL_CONTROL (69): int16 x, y, z, r + uint16 buttons + uint8 target
            local x = math.max(-1000, math.min(1000, math.floor(rcState.x * 1000)))
            local y = math.max(-1000, math.min(1000, math.floor(rcState.y * 1000)))
            local z = math.max(0, math.min(1000, math.floor((rcState.z + 1.0) * 500)))
            local r = math.max(-1000, math.min(1000, math.floor(rcState.r * 1000)))
            local payload = string.pack("<hhhhHB", x, y, z, r, 0, 1)
            return build_mavlink_v2(69, 243, payload)
        end

        -- PX4 main_mode mapping (MAV_MODE_FLAG_CUSTOM_MODE_ENABLED = 1)
        local px4MainMode = {
            MANUAL = 1, ALTCTL = 2, POSCTL = 3, MISSION = 4,
            HOLD = 4, RTL = 4, OFFBOARD = 6, STABILIZED = 7
        }
        local px4SubMode = {
            HOLD = 3, MISSION = 4, RTL = 5
        }

        function encode(action, value, state)
            if action == "px4_arm" then
                bleforge.log("MAVLink v2 -> MAV_CMD_COMPONENT_ARM_DISARM (ARM)")
                return { target = "tx", bytes = build_command_long(400, 1, 0) }
            elseif action == "px4_disarm" then
                bleforge.log("MAVLink v2 -> MAV_CMD_COMPONENT_ARM_DISARM (DISARM)")
                return { target = "tx", bytes = build_command_long(400, 0, 0) }
            elseif action == "px4_takeoff" then
                bleforge.log("MAVLink v2 -> MAV_CMD_NAV_TAKEOFF (5m)")
                return { target = "tx", bytes = build_command_long(22, 0, 0, 0, 0, 0, 0, 5.0) }
            elseif action == "px4_land" then
                bleforge.log("MAVLink v2 -> MAV_CMD_NAV_LAND")
                return { target = "tx", bytes = build_command_long(21) }
            elseif action == "px4_mode" then
                local m = tostring(value)
                local mainM = px4MainMode[m] or 1
                local subM = px4SubMode[m] or 0
                bleforge.log("MAVLink v2 -> SET_MODE " .. m)
                return { target = "tx", bytes = build_command_long(176, 1, mainM, subM) }
            elseif action == "px4_vtol_transition" then
                -- MAV_CMD_DO_VTOL_TRANSITION (3000): 3=MC, 4=FW
                local targetState = (tostring(value) == "FW") and 4 or 3
                bleforge.log("MAVLink v2 -> VTOL_TRANSITION " .. tostring(value))
                return { target = "tx", bytes = build_command_long(3000, targetState) }
            elseif action == "rc_left" and type(value) == "table" then
                rcState.r = tonumber(value.x) or 0
                rcState.z = tonumber(value.y) or -1
                return { target = "tx", bytes = build_manual_control() }
            elseif action == "rc_right" and type(value) == "table" then
                rcState.y = tonumber(value.x) or 0
                rcState.x = tonumber(value.y) or 0
                return { target = "tx", bytes = build_manual_control() }
            end
            return nil
        end

        function decode(alias, bytes, state)
            if #bytes < 12 or bytes[1] ~= 0xFD then return nil end
            local plen = bytes[2]
            if #bytes < 10 + plen + 2 then return nil end
            local msgid = bytes[8] | (bytes[9] << 8) | (bytes[10] << 16)

            local payloadChars = {}
            for i = 1, plen do payloadChars[i] = string.char(bytes[10 + i]) end
            local payload = table.concat(payloadChars)

            if msgid == 0 and plen >= 9 then
                -- HEARTBEAT: custom_mode(u32), type(u8), autopilot(u8), base_mode(u8)
                local custom, _, _, baseMode = string.unpack("<IBBB", payload)
                local armed = (baseMode & 0x80) ~= 0
                local mainM = (custom >> 16) & 0xFF
                local subM = (custom >> 24) & 0xFF
                local modeName = "MANUAL"
                if mainM == 2 then modeName = "ALTCTL"
                elseif mainM == 3 then modeName = "POSCTL"
                elseif mainM == 6 then modeName = "OFFBOARD"
                elseif mainM == 7 then modeName = "STABILIZED"
                elseif mainM == 4 then
                    if subM == 5 then modeName = "RTL"
                    elseif subM == 4 then modeName = "MISSION"
                    else modeName = "HOLD" end
                end
                return { armed = armed, flightMode = modeName }
            elseif msgid == 30 and plen >= 16 then
                -- ATTITUDE: time_boot_ms(u32), roll(f), pitch(f), yaw(f) in radians
                local _, r, p, y = string.unpack("<Ifff", payload)
                local rad2deg = 180.0 / math.pi
                return {
                    roll = r * rad2deg,
                    pitch = p * rad2deg,
                    yaw = y * rad2deg
                }
            elseif msgid == 1 and plen >= 16 then
                -- SYS_STATUS: voltage_battery (uint16 mV at offset 14 -> 1-based byte 15)
                local mv = string.unpack("<H", payload, 15)
                return { battery = mv / 1000.0 }
            elseif msgid == 74 and plen >= 16 then
                -- VFR_HUD: airspeed(f), groundspeed(f), alt(f), climb(f)
                local _, gs, alt = string.unpack("<fff", payload)
                return { groundspeed = gs, altitude = alt }
            end
            return nil
        end
        """
    }
}
