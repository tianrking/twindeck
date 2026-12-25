import Foundation

/// Full suite of NVIDIA Isaac Lab / Isaac Sim / Project GR00T open-source robot models
/// with authentic joint names, joint limits, gait/policy selectors, and Lua 5.4 CRC-16 protocol codecs.
public enum NvidiaRobotTemplates {
    public static let category = "NVIDIA 开源机器人"

    public static func all() -> [ProfilePackage] {
        [
            frankaPandaFR3(),
            ur10Collaborator(),
            grootUnitreeG1Humanoid(),
            anymalGo2Quadruped12DOF(),
            shadowAllegroDexterousHand(),
            novaCarterKayaAMR()
        ]
    }

    // MARK: - 1. NVIDIA Isaac Franka Emika Panda / FR3 (7-DOF + Parallel Gripper)

    public static func frankaPandaFR3() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.nvidia.franka-panda",
            name: "Franka Emika Panda / FR3 (7-DOF)",
            version: "1.0.0",
            category: category,
            model3D: .arm7,
            description: "NVIDIA Isaac 标准 7 轴冗余机械臂：panda_joint1~7 真实关节限位、平行夹爪 (0~80mm)、笛卡尔/关节模式与阻抗示教",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-Arm", "Franka", "Panda", "FR3"],
                serviceUUIDs: [BleForgeUUIDs.armService]
            ),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.armService, characteristic: BleForgeUUIDs.armTX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.armService, characteristic: BleForgeUUIDs.armRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "panda_joints",
                    title: "7 轴关节",
                    icon: "wrench.and.screwdriver.fill",
                    widgets: [
                        WidgetSpec(id: "st_panda_t", type: .status, title: "力矩伺服", bindKey: "torqueOn", trueLabel: "TORQUE ON", falseLabel: "GUIDING"),
                        WidgetSpec(id: "val_panda_c", type: .value, title: "总线电流", bindKey: "busCurrent", unit: "A", precision: 2),
                        WidgetSpec(id: "tgl_panda_t", type: .toggle, title: "伺服使能（关=零力拖动示教）", span: 2, action: "set_torque", target: "tx", bindKey: "torqueOn"),
                        WidgetSpec(
                            id: "mode_panda",
                            type: .modePicker,
                            title: "Franka 预设姿态 / 控制器",
                            span: 2,
                            action: "goto_pose",
                            target: "tx",
                            bindKey: "pose",
                            modes: [
                                ModeOptionSpec(label: "READY 标准位", value: "ready", icon: "checkmark.seal.fill", style: .primary),
                                ModeOptionSpec(label: "HOME 零位", value: "home", icon: "house.fill", style: .secondary),
                                ModeOptionSpec(label: "PICK 抓取位", value: "pick", icon: "arrow.down.to.line", style: .success),
                                ModeOptionSpec(label: "ISAAC_RL 策略", value: "rl_policy", icon: "cpu.fill", style: .primary),
                                ModeOptionSpec(label: "E-STOP 急停", value: "estop", icon: "octagon.fill", style: .danger)
                            ]
                        ),
                        WidgetSpec(
                            id: "jg_panda7",
                            type: .jointGroup,
                            title: "panda_joint1 ~ panda_joint7 (真实限位)",
                            span: 2,
                            action: "set_joint",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "j1", label: "panda_joint1 (底座)", min: -166, max: 166, step: 1, defaultValue: 0, unit: "°", bindKey: "j1"),
                                JointAxisSpec(id: "j2", label: "panda_joint2 (肩俯仰)", min: -101, max: 101, step: 1, defaultValue: -32, unit: "°", bindKey: "j2"),
                                JointAxisSpec(id: "j3", label: "panda_joint3 (臂旋转)", min: -166, max: 166, step: 1, defaultValue: 0, unit: "°", bindKey: "j3"),
                                JointAxisSpec(id: "j4", label: "panda_joint4 (肘关节)", min: -176, max: -4, step: 1, defaultValue: -120, unit: "°", bindKey: "j4"),
                                JointAxisSpec(id: "j5", label: "panda_joint5 (前臂转)", min: -166, max: 166, step: 1, defaultValue: 0, unit: "°", bindKey: "j5"),
                                JointAxisSpec(id: "j6", label: "panda_joint6 (腕俯仰)", min: -1, max: 215, step: 1, defaultValue: 90, unit: "°", bindKey: "j6"),
                                JointAxisSpec(id: "j7", label: "panda_joint7 (法兰转)", min: -166, max: 166, step: 1, defaultValue: 45, unit: "°", bindKey: "j7")
                            ]
                        ),
                        WidgetSpec(id: "sld_panda_grip", type: .slider, title: "panda_finger 平行夹爪开口", span: 2, action: "set_gripper", target: "tx", bindKey: "gripper", unit: "mm", min: 0, max: 80, step: 2, defaultValue: 40)
                    ]
                ),
                DashboardPage(
                    id: "panda_scope",
                    title: "轨迹波形",
                    icon: "waveform.path.ecg",
                    widgets: [
                        WidgetSpec(
                            id: "cht_panda",
                            type: .chart,
                            title: "J1 / J2 / J4 关节跟踪曲线",
                            span: 2,
                            unit: "°",
                            channels: [
                                ChartChannel(key: "j1", label: "J1", color: "#38BDF8"),
                                ChartChannel(key: "j2", label: "J2", color: "#F59E0B"),
                                ChartChannel(key: "j4", label: "J4", color: "#10B981")
                            ],
                            maxPoints: 90
                        ),
                        WidgetSpec(id: "log_panda", type: .console, title: "Franka 报文日志", span: 2, maxLines: 100)
                    ]
                )
            ]
        )

        return ProfilePackage(manifest: manifest, script: sharedMultiJointArmLuaScript(), revision: "nvidia-1.0.0", source: .builtin)
    }

    // MARK: - 2. NVIDIA Isaac Universal Robots UR10 / UR5e (6-DOF Industrial Arm)

    public static func ur10Collaborator() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.nvidia.ur10-arm",
            name: "Universal Robots UR10 / UR5e (6-DOF)",
            version: "1.0.0",
            category: category,
            model3D: .arm6,
            description: "NVIDIA Isaac Sim 工业协作臂：shoulder_pan/lift/elbow/wrist_1~3 (±360°)、真空吸盘/夹爪与 Freedrive 示教",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-Arm", "UR10", "UR5e"],
                serviceUUIDs: [BleForgeUUIDs.armService]
            ),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.armService, characteristic: BleForgeUUIDs.armTX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.armService, characteristic: BleForgeUUIDs.armRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "ur_joints",
                    title: "UR 关节",
                    icon: "gearshape.2.fill",
                    widgets: [
                        WidgetSpec(id: "st_ur_t", type: .status, title: "UR 控制柜", bindKey: "torqueOn", trueLabel: "RUNNING", falseLabel: "FREEDRIVE"),
                        WidgetSpec(id: "val_ur_c", type: .value, title: "伺服电流", bindKey: "busCurrent", unit: "A", precision: 2),
                        WidgetSpec(id: "tgl_ur_t", type: .toggle, title: "伺服上电（关=Freedrive 自由示教）", span: 2, action: "set_torque", target: "tx", bindKey: "torqueOn"),
                        WidgetSpec(
                            id: "mode_ur",
                            type: .modePicker,
                            title: "UR 快捷姿态",
                            span: 2,
                            action: "goto_pose",
                            target: "tx",
                            modes: [
                                ModeOptionSpec(label: "HOME 竖直", value: "home", style: .primary),
                                ModeOptionSpec(label: "READY 工作位", value: "ready", style: .success),
                                ModeOptionSpec(label: "PALLET 码垛位", value: "pick", style: .secondary),
                                ModeOptionSpec(label: "保护急停", value: "estop", style: .danger)
                            ]
                        ),
                        WidgetSpec(
                            id: "jg_ur6",
                            type: .jointGroup,
                            title: "UR10 / UR5e 六关节 (±360°)",
                            span: 2,
                            action: "set_joint",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "j1", label: "shoulder_pan_joint", min: -360, max: 360, step: 1, defaultValue: 0, bindKey: "j1"),
                                JointAxisSpec(id: "j2", label: "shoulder_lift_joint", min: -360, max: 360, step: 1, defaultValue: -90, bindKey: "j2"),
                                JointAxisSpec(id: "j3", label: "elbow_joint", min: -360, max: 360, step: 1, defaultValue: 90, bindKey: "j3"),
                                JointAxisSpec(id: "j4", label: "wrist_1_joint", min: -360, max: 360, step: 1, defaultValue: -90, bindKey: "j4"),
                                JointAxisSpec(id: "j5", label: "wrist_2_joint", min: -360, max: 360, step: 1, defaultValue: -90, bindKey: "j5"),
                                JointAxisSpec(id: "j6", label: "wrist_3_joint", min: -360, max: 360, step: 1, defaultValue: 0, bindKey: "j6")
                            ]
                        ),
                        WidgetSpec(id: "sld_ur_grip", type: .slider, title: "Robotiq 夹爪 / 吸盘力度", span: 2, action: "set_gripper", target: "tx", bindKey: "gripper", unit: "%", min: 0, max: 100, step: 5, defaultValue: 50)
                    ]
                )
            ]
        )

        return ProfilePackage(manifest: manifest, script: sharedMultiJointArmLuaScript(), revision: "nvidia-1.0.0", source: .builtin)
    }

    // MARK: - 3. NVIDIA Project GR00T / Unitree G1 & H1 Full-Body Humanoid

    public static func grootUnitreeG1Humanoid() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.nvidia.groot-g1-humanoid",
            name: "GR00T / Unitree G1 & H1 人形机器人",
            version: "1.0.0",
            category: category,
            model3D: .humanoid,
            description: "NVIDIA Project GR00T & Isaac Lab 标准双足人形：全身上/下肢关节控制、VLA 策略切换、双摇杆运控与躯干平衡仪",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-Robot", "GR00T", "G1", "H1", "Unitree"],
                serviceUUIDs: [BleForgeUUIDs.robotService]
            ),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.robotService, characteristic: BleForgeUUIDs.robotTX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.robotService, characteristic: BleForgeUUIDs.robotRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "g1_loco",
                    title: "步态与策略",
                    icon: "figure.walk",
                    widgets: [
                        WidgetSpec(id: "st_g1", type: .status, title: "全身运控", bindKey: "armed", trueLabel: "RL ACTIVE", falseLabel: "DAMPING"),
                        WidgetSpec(id: "val_g1_b", type: .value, title: "电池电压", bindKey: "battery", unit: "V", precision: 2),
                        WidgetSpec(
                            id: "mode_g1",
                            type: .modePicker,
                            title: "GR00T / Isaac Lab 步态与策略模式",
                            span: 2,
                            action: "set_gait",
                            target: "tx",
                            bindKey: "gait",
                            modes: [
                                ModeOptionSpec(label: "STAND 站立", value: "stand", icon: "figure.stand", style: .primary),
                                ModeOptionSpec(label: "WALK 行走", value: "walk", icon: "figure.walk", style: .success),
                                ModeOptionSpec(label: "RUN 奔跑", value: "run", icon: "figure.run", style: .success),
                                ModeOptionSpec(label: "SQUAT 蹲起", value: "squat", style: .secondary),
                                ModeOptionSpec(label: "GR00T VLA", value: "groot_vla", icon: "brain.head.profile", style: .primary),
                                ModeOptionSpec(label: "DAMP 阻尼", value: "damp", icon: "octagon.fill", style: .danger)
                            ]
                        ),
                        WidgetSpec(id: "joy_g1_l", type: .joystick, title: "平面速度 (Vx / Vy)", span: 1, action: "vel_xy", target: "tx", xLabel: "Vy", yLabel: "Vx"),
                        WidgetSpec(id: "joy_g1_r", type: .joystick, title: "偏航 Yaw / 质心高度", span: 1, action: "yaw_height", target: "tx", xLabel: "Yaw", yLabel: "Z+"),
                        WidgetSpec(id: "att_g1", type: .attitude, title: "骨盆 / 躯干 IMU 姿态", span: 2, pitchKey: "pitch", rollKey: "roll", yawKey: "yaw")
                    ]
                ),
                DashboardPage(
                    id: "g1_upper",
                    title: "上肢与腰部",
                    icon: "figure.arms.open",
                    widgets: [
                        WidgetSpec(
                            id: "jg_g1_upper",
                            type: .jointGroup,
                            title: "G1/H1 腰部与双臂关节",
                            span: 2,
                            action: "set_body_joint",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "waist_yaw", label: "waist_yaw_joint", min: -150, max: 150, defaultValue: 0, bindKey: "waist_yaw"),
                                JointAxisSpec(id: "waist_pitch", label: "waist_pitch_joint", min: -30, max: 30, defaultValue: 0, bindKey: "waist_pitch"),
                                JointAxisSpec(id: "l_sh_pitch", label: "left_shoulder_pitch", min: -170, max: 150, defaultValue: 10, bindKey: "l_sh_pitch"),
                                JointAxisSpec(id: "l_sh_roll", label: "left_shoulder_roll", min: -15, max: 130, defaultValue: 15, bindKey: "l_sh_roll"),
                                JointAxisSpec(id: "l_elbow", label: "left_elbow_joint", min: -60, max: 120, defaultValue: 30, bindKey: "l_elbow"),
                                JointAxisSpec(id: "r_sh_pitch", label: "right_shoulder_pitch", min: -170, max: 150, defaultValue: 10, bindKey: "r_sh_pitch"),
                                JointAxisSpec(id: "r_sh_roll", label: "right_shoulder_roll", min: -130, max: 15, defaultValue: -15, bindKey: "r_sh_roll"),
                                JointAxisSpec(id: "r_elbow", label: "right_elbow_joint", min: -60, max: 120, defaultValue: 30, bindKey: "r_elbow")
                            ]
                        )
                    ]
                ),
                DashboardPage(
                    id: "g1_lower",
                    title: "双腿关节",
                    icon: "figure.step.training",
                    widgets: [
                        WidgetSpec(
                            id: "jg_g1_lower",
                            type: .jointGroup,
                            title: "G1/H1 左右下肢 (Hip / Knee / Ankle)",
                            span: 2,
                            action: "set_body_joint",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "l_hip_pitch", label: "left_hip_pitch_joint", min: -145, max: 145, defaultValue: -15, bindKey: "l_hip_pitch"),
                                JointAxisSpec(id: "l_hip_roll", label: "left_hip_roll_joint", min: -30, max: 120, defaultValue: 0, bindKey: "l_hip_roll"),
                                JointAxisSpec(id: "l_knee", label: "left_knee_joint", min: -5, max: 165, defaultValue: 30, bindKey: "l_knee"),
                                JointAxisSpec(id: "l_ankle_pitch", label: "left_ankle_pitch_joint", min: -50, max: 30, defaultValue: -15, bindKey: "l_ankle_pitch"),
                                JointAxisSpec(id: "r_hip_pitch", label: "right_hip_pitch_joint", min: -145, max: 145, defaultValue: -15, bindKey: "r_hip_pitch"),
                                JointAxisSpec(id: "r_hip_roll", label: "right_hip_roll_joint", min: -120, max: 30, defaultValue: 0, bindKey: "r_hip_roll"),
                                JointAxisSpec(id: "r_knee", label: "right_knee_joint", min: -5, max: 165, defaultValue: 30, bindKey: "r_knee"),
                                JointAxisSpec(id: "r_ankle_pitch", label: "right_ankle_pitch_joint", min: -50, max: 30, defaultValue: -15, bindKey: "r_ankle_pitch")
                            ]
                        ),
                        WidgetSpec(id: "log_g1", type: .console, title: "人形运控报文", span: 2, maxLines: 80)
                    ]
                )
            ]
        )

        let script = """
        local function pack_crc(f)
            local c = bleforge.crc16(f)
            table.insert(f, c & 0xFF); table.insert(f, (c >> 8) & 0xFF)
            return f
        end
        local function i8(v) local n = math.max(-127, math.min(127, math.floor(v))); return n < 0 and n + 256 or n end
        local jointID = {
            waist_yaw=1, waist_pitch=2, l_sh_pitch=3, l_sh_roll=4, l_elbow=5,
            r_sh_pitch=6, r_sh_roll=7, r_elbow=8, l_hip_pitch=9, l_hip_roll=10,
            l_knee=11, l_ankle_pitch=12, r_hip_pitch=13, r_hip_roll=14, r_knee=15, r_ankle_pitch=16
        }

        function encode(action, value, state)
            if action == "set_gait" then
                local m = { damp=0, stand=1, walk=2, run=3, squat=4, groot_vla=5 }
                bleforge.log("G1/GR00T 策略模式 -> " .. tostring(value))
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x10, m[tostring(value)] or 0 }) }
            elseif action == "vel_xy" and type(value) == "table" then
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x11, i8((value.y or 0) * 100), i8((value.x or 0) * 100) }) }
            elseif action == "yaw_height" and type(value) == "table" then
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x12, i8((value.x or 0) * 100), i8((value.y or 0) * 100) }) }
            elseif action == "set_body_joint" and type(value) == "table" then
                local id = jointID[tostring(value.joint)] or 1
                local deg10 = math.floor((tonumber(value.value) or 0) * 10)
                if deg10 < 0 then deg10 = deg10 + 65536 end
                bleforge.log(string.format("G1 Joint %s -> %.1f°", tostring(value.joint), tonumber(value.value) or 0))
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x13, id, (deg10 >> 8) & 0xFF, deg10 & 0xFF }) }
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

        return ProfilePackage(manifest: manifest, script: script, revision: "nvidia-1.0.0", source: .builtin)
    }

    // MARK: - 4. NVIDIA Isaac ANYmal-C / Unitree Go2 / Spot (Full 12-DOF Quadruped)

    public static func anymalGo2Quadruped12DOF() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.nvidia.quadruped-12dof",
            name: "ANYmal-C / Go2 / Spot 四足 (12-DOF)",
            version: "1.0.0",
            category: category,
            model3D: .quadruped,
            description: "NVIDIA Isaac Lab 全 12 自由度四足（LF/RF/LH/RH × HAA/HFE/KFE）、RL 越障/爬楼策略、全向双摇杆与车身高度",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-Robot", "ANYmal", "Go2", "Spot"],
                serviceUUIDs: [BleForgeUUIDs.robotService]
            ),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.robotService, characteristic: BleForgeUUIDs.robotTX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.robotService, characteristic: BleForgeUUIDs.robotRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "quad_ctrl",
                    title: "步态遥控",
                    icon: "pawprint.fill",
                    widgets: [
                        WidgetSpec(
                            id: "mode_anymal",
                            type: .modePicker,
                            title: "Isaac Lab 四足步态 / RL 策略",
                            span: 2,
                            action: "dog_gait",
                            target: "tx",
                            bindKey: "dogGait",
                            modes: [
                                ModeOptionSpec(label: "STAND 站立", value: "stand", style: .primary),
                                ModeOptionSpec(label: "TROT 小跑", value: "trot", style: .success),
                                ModeOptionSpec(label: "CLIMB 爬楼梯", value: "climb", style: .success),
                                ModeOptionSpec(label: "RL_ROUGH 崎岖", value: "rl_rough", icon: "cpu.fill", style: .primary),
                                ModeOptionSpec(label: "SIT 坐姿", value: "sit", style: .secondary),
                                ModeOptionSpec(label: "DAMP 急停", value: "damp", style: .danger)
                            ]
                        ),
                        WidgetSpec(id: "joy_q_l", type: .joystick, title: "线速度 (Vx / Vy)", span: 1, action: "dog_vel", target: "tx", xLabel: "Vy", yLabel: "Vx"),
                        WidgetSpec(id: "joy_q_r", type: .joystick, title: "偏航 Yaw / 俯仰", span: 1, action: "dog_att", target: "tx", xLabel: "Yaw", yLabel: "Pitch"),
                        WidgetSpec(id: "sld_q_h", type: .slider, title: "机身离地高度", span: 2, action: "dog_height", target: "tx", bindKey: "bodyHeight", unit: "cm", min: 15, max: 48, step: 1, defaultValue: 32),
                        WidgetSpec(id: "att_q", type: .attitude, title: "四足机身姿态仪", span: 2, pitchKey: "pitch", rollKey: "roll", yawKey: "yaw")
                    ]
                ),
                DashboardPage(
                    id: "quad_front",
                    title: "前腿 6 轴",
                    icon: "slider.horizontal.3",
                    widgets: [
                        WidgetSpec(
                            id: "jg_q_front",
                            type: .jointGroup,
                            title: "左前 LF / 右前 RF (HAA · HFE · KFE)",
                            span: 2,
                            action: "leg_joint",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "lf_haa", label: "LF_HAA (左前髋侧展)", min: -48, max: 48, defaultValue: 0, bindKey: "lf_haa"),
                                JointAxisSpec(id: "lf_hfe", label: "LF_HFE (左前大腿)", min: -60, max: 120, defaultValue: 45, bindKey: "lf_hfe"),
                                JointAxisSpec(id: "lf_kfe", label: "LF_KFE (左前小腿)", min: -155, max: -25, defaultValue: -90, bindKey: "lf_kfe"),
                                JointAxisSpec(id: "rf_haa", label: "RF_HAA (右前髋侧展)", min: -48, max: 48, defaultValue: 0, bindKey: "rf_haa"),
                                JointAxisSpec(id: "rf_hfe", label: "RF_HFE (右前大腿)", min: -60, max: 120, defaultValue: 45, bindKey: "rf_hfe"),
                                JointAxisSpec(id: "rf_kfe", label: "RF_KFE (右前小腿)", min: -155, max: -25, defaultValue: -90, bindKey: "rf_kfe")
                            ]
                        )
                    ]
                ),
                DashboardPage(
                    id: "quad_hind",
                    title: "后腿 6 轴",
                    icon: "slider.horizontal.3",
                    widgets: [
                        WidgetSpec(
                            id: "jg_q_hind",
                            type: .jointGroup,
                            title: "左后 LH / 右后 RH (HAA · HFE · KFE)",
                            span: 2,
                            action: "leg_joint",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "lh_haa", label: "LH_HAA (左后髋侧展)", min: -48, max: 48, defaultValue: 0, bindKey: "lh_haa"),
                                JointAxisSpec(id: "lh_hfe", label: "LH_HFE (左后大腿)", min: -60, max: 120, defaultValue: 45, bindKey: "lh_hfe"),
                                JointAxisSpec(id: "lh_kfe", label: "LH_KFE (左后小腿)", min: -155, max: -25, defaultValue: -90, bindKey: "lh_kfe"),
                                JointAxisSpec(id: "rh_haa", label: "RH_HAA (右后髋侧展)", min: -48, max: 48, defaultValue: 0, bindKey: "rh_haa"),
                                JointAxisSpec(id: "rh_hfe", label: "RH_HFE (右后大腿)", min: -60, max: 120, defaultValue: 45, bindKey: "rh_hfe"),
                                JointAxisSpec(id: "rh_kfe", label: "RH_KFE (右后小腿)", min: -155, max: -25, defaultValue: -90, bindKey: "rh_kfe")
                            ]
                        )
                    ]
                )
            ]
        )

        let script = """
        local function pack_crc(f)
            local c = bleforge.crc16(f)
            table.insert(f, c & 0xFF); table.insert(f, (c >> 8) & 0xFF)
            return f
        end
        local function i8(v) local n = math.max(-127, math.min(127, math.floor(v))); return n < 0 and n + 256 or n end
        local legMap = {
            lf_haa=1, lf_hfe=2, lf_kfe=3, rf_haa=4, rf_hfe=5, rf_kfe=6,
            lh_haa=7, lh_hfe=8, lh_kfe=9, rh_haa=10, rh_hfe=11, rh_kfe=12
        }

        function encode(action, value, state)
            if action == "dog_gait" then
                local m = { damp=0, stand=1, trot=2, climb=3, rl_rough=4, sit=5 }
                bleforge.log("四足策略 -> " .. tostring(value))
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x20, m[tostring(value)] or 0 }) }
            elseif action == "dog_vel" and type(value) == "table" then
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x21, i8((value.y or 0) * 100), i8((value.x or 0) * 100) }) }
            elseif action == "dog_att" and type(value) == "table" then
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x22, i8((value.x or 0) * 100), i8((value.y or 0) * 100) }) }
            elseif action == "dog_height" then
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x23, math.floor(tonumber(value) or 32) }) }
            elseif action == "leg_joint" and type(value) == "table" then
                local idx = legMap[tostring(value.joint)] or 1
                local deg10 = math.floor((tonumber(value.value) or 0) * 10)
                if deg10 < 0 then deg10 = deg10 + 65536 end
                bleforge.log(string.format("12-DOF %s -> %.1f°", tostring(value.joint), tonumber(value.value) or 0))
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x24, idx, (deg10 >> 8) & 0xFF, deg10 & 0xFF }) }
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

        return ProfilePackage(manifest: manifest, script: script, revision: "nvidia-1.0.0", source: .builtin)
    }

    // MARK: - 5. NVIDIA Isaac Shadow Hand / Allegro Dexterous Hand

    public static func shadowAllegroDexterousHand() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.nvidia.dexterous-hand",
            name: "Shadow / Allegro 灵巧手 (Dexterous)",
            version: "1.0.0",
            category: category,
            model3D: .hand,
            description: "NVIDIA Isaac 灵巧手控制：五指关节协同弯曲/外展控制 + OPEN / POWER / PINCH / IN-HAND 预设抓握手势",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-Arm", "ShadowHand", "Allegro", "LeapHand", "DexHand"],
                serviceUUIDs: [BleForgeUUIDs.armService]
            ),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.armService, characteristic: BleForgeUUIDs.armTX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.armService, characteristic: BleForgeUUIDs.armRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "hand_ctrl",
                    title: "灵巧手控制",
                    icon: "hand.raised.fingers.spread.fill",
                    widgets: [
                        WidgetSpec(id: "st_hand", type: .status, title: "灵巧手伺服", bindKey: "torqueOn", trueLabel: "ACTIVE", falseLabel: "RELEASED"),
                        WidgetSpec(id: "val_hand_c", type: .value, title: "手指总电流", bindKey: "busCurrent", unit: "A", precision: 2),
                        WidgetSpec(
                            id: "mode_hand",
                            type: .modePicker,
                            title: "抓握与操作手势预设",
                            span: 2,
                            action: "goto_pose",
                            target: "tx",
                            modes: [
                                ModeOptionSpec(label: "OPEN 展开", value: "home", icon: "hand.raised.fill", style: .primary),
                                ModeOptionSpec(label: "POWER 强力握", value: "ready", icon: "hand.point.up.braille.fill", style: .success),
                                ModeOptionSpec(label: "PINCH 捏取", value: "pick", style: .secondary),
                                ModeOptionSpec(label: "IN-HAND 魔方", value: "rl_policy", icon: "cube.fill", style: .primary),
                                ModeOptionSpec(label: "松开急停", value: "estop", style: .danger)
                            ]
                        ),
                        WidgetSpec(
                            id: "jg_hand",
                            type: .jointGroup,
                            title: "五指核心关节 (Thumb / Index / Middle / Ring / Little)",
                            span: 2,
                            action: "set_joint",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "j1", label: "Thumb 拇指外展 (THJ4)", min: 0, max: 90, defaultValue: 20, bindKey: "j1"),
                                JointAxisSpec(id: "j2", label: "Thumb 拇指弯曲 (THJ2)", min: 0, max: 90, defaultValue: 15, bindKey: "j2"),
                                JointAxisSpec(id: "j3", label: "Index 食指弯曲 (FFJ3)", min: 0, max: 110, defaultValue: 10, bindKey: "j3"),
                                JointAxisSpec(id: "j4", label: "Middle 中指弯曲 (MFJ3)", min: 0, max: 110, defaultValue: 10, bindKey: "j4"),
                                JointAxisSpec(id: "j5", label: "Ring 无名指弯曲 (RFJ3)", min: 0, max: 110, defaultValue: 10, bindKey: "j5"),
                                JointAxisSpec(id: "j6", label: "Little 小指弯曲 (LFJ3)", min: 0, max: 110, defaultValue: 10, bindKey: "j6")
                            ]
                        ),
                        WidgetSpec(id: "sld_hand_force", type: .slider, title: "全域抓握力限制", span: 2, action: "set_gripper", target: "tx", bindKey: "gripper", unit: "%", min: 5, max: 100, step: 5, defaultValue: 40)
                    ]
                )
            ]
        )

        return ProfilePackage(manifest: manifest, script: sharedMultiJointArmLuaScript(), revision: "nvidia-1.0.0", source: .builtin)
    }

    // MARK: - 6. NVIDIA Nova Carter / Kaya / JetBot AMR (Holonomic & Diff-Drive)

    public static func novaCarterKayaAMR() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.nvidia.nova-carter-amr",
            name: "Nova Carter / Kaya / JetBot AMR",
            version: "1.0.0",
            category: category,
            model3D: .rover,
            description: "NVIDIA Isaac ROS / Nav2 移动机器人：全向/差速 cmd_vel 双摇杆、Nav2 自动导航/建图模式与底盘姿态遥测",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-Robot", "Carter", "Kaya", "JetBot", "IsaacROS"],
                serviceUUIDs: [BleForgeUUIDs.robotService]
            ),
            gatt: [
                "tx": GATTEndpoint(service: BleForgeUUIDs.robotService, characteristic: BleForgeUUIDs.robotTX, writeType: .withoutResponse),
                "rx": GATTEndpoint(service: BleForgeUUIDs.robotService, characteristic: BleForgeUUIDs.robotRX, notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "amr_nav",
                    title: "AMR 遥控",
                    icon: "shippingbox.and.arrow.backward.fill",
                    widgets: [
                        WidgetSpec(id: "st_amr", type: .status, title: "底盘驱动", bindKey: "armed", trueLabel: "ENABLED", falseLabel: "E-STOPPED"),
                        WidgetSpec(id: "val_amr_b", type: .value, title: "电池电压", bindKey: "battery", unit: "V", precision: 2),
                        WidgetSpec(
                            id: "mode_amr",
                            type: .modePicker,
                            title: "Isaac ROS / Nav2 工作模式",
                            span: 2,
                            action: "amr_mode",
                            target: "tx",
                            bindKey: "amrMode",
                            modes: [
                                ModeOptionSpec(label: "TELEOP 遥控", value: "teleop", style: .primary),
                                ModeOptionSpec(label: "NAV2 导航", value: "nav2", icon: "location.north.line.fill", style: .success),
                                ModeOptionSpec(label: "VSLAM 建图", value: "vslam", icon: "map.fill", style: .secondary),
                                ModeOptionSpec(label: "DOCK 回充", value: "dock", icon: "bolt.batteryblock.fill", style: .secondary),
                                ModeOptionSpec(label: "E-STOP 急停", value: "estop", style: .danger)
                            ]
                        ),
                        WidgetSpec(id: "joy_amr_l", type: .joystick, title: "全向平移 (Vx / Vy)", span: 1, action: "cmd_vel_xy", target: "tx", xLabel: "Vy", yLabel: "Vx"),
                        WidgetSpec(id: "joy_amr_r", type: .joystick, title: "角速度 ω / 云台", span: 1, action: "cmd_vel_wz", target: "tx", xLabel: "Wz", yLabel: "Tilt"),
                        WidgetSpec(id: "sld_amr_max", type: .slider, title: "限速上限", span: 2, action: "set_speed", target: "tx", bindKey: "targetSpeed", unit: "cm/s", min: 10, max: 200, step: 10, defaultValue: 60),
                        WidgetSpec(id: "log_amr", type: .console, title: "cmd_vel 通信日志", span: 2, maxLines: 80)
                    ]
                )
            ]
        )

        let script = """
        local function pack_crc(f)
            local c = bleforge.crc16(f)
            table.insert(f, c & 0xFF); table.insert(f, (c >> 8) & 0xFF)
            return f
        end
        local function i8(v) local n = math.max(-127, math.min(127, math.floor(v))); return n < 0 and n + 256 or n end

        function encode(action, value, state)
            if action == "amr_mode" then
                local m = { estop=0, teleop=1, nav2=2, vslam=3, dock=4 }
                bleforge.log("Isaac ROS 模式 -> " .. tostring(value))
                if tostring(value) == "estop" then
                    return { target = "tx", bytes = pack_crc({ 0xAA, 0xFF, 0x00 }) }
                end
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x01, 1 }) }
            elseif action == "set_speed" then
                local spd = math.floor(tonumber(value) or 60)
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x02, (spd >> 8) & 0xFF, spd & 0xFF }) }
            elseif action == "cmd_vel_xy" and type(value) == "table" then
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x31, i8((value.y or 0) * 100), i8((value.x or 0) * 100) }) }
            elseif action == "cmd_vel_wz" and type(value) == "table" then
                return { target = "tx", bytes = pack_crc({ 0xAA, 0x32, i8((value.x or 0) * 100), i8((value.y or 0) * 100) }) }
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
                    roll = s16(bytes[7], bytes[8]) / 100.0,
                    targetSpeed = (bytes[9] << 8) | bytes[10]
                }
            end
            return nil
        end
        """

        return ProfilePackage(manifest: manifest, script: script, revision: "nvidia-1.0.0", source: .builtin)
    }

    // MARK: - Shared Multi-Joint Arm / Hand CRC-16 Lua Script (Supports up to 7 joints)

    public static func sharedMultiJointArmLuaScript() -> String {
        """
        local jointIndex = { j1=1, j2=2, j3=3, j4=4, j5=5, j6=6, j7=7 }
        local function frame_crc16(f)
            local crc = bleforge.crc16(f)
            table.insert(f, crc & 0xFF); table.insert(f, (crc >> 8) & 0xFF)
            return f
        end
        local function to_int16(hi, lo)
            local v = (hi << 8) | lo
            return v >= 32768 and v - 65536 or v
        end

        function encode(action, value, state)
            if action == "set_torque" then
                return { target = "tx", bytes = frame_crc16({ 0xAB, 0x01, value and 1 or 0 }) }
            elseif action == "set_joint" and type(value) == "table" then
                local idx = jointIndex[tostring(value.joint)] or 1
                local deg10 = math.floor((tonumber(value.value) or 0) * 10)
                if deg10 < 0 then deg10 = deg10 + 65536 end
                bleforge.log(string.format("Joint %s (#%d) -> %.1f°", tostring(value.joint), idx, tonumber(value.value) or 0))
                return { target = "tx", bytes = frame_crc16({ 0xAB, 0x02, idx, (deg10 >> 8) & 0xFF, deg10 & 0xFF }) }
            elseif action == "set_gripper" then
                local v = math.max(0, math.min(255, math.floor(tonumber(value) or 0)))
                return { target = "tx", bytes = frame_crc16({ 0xAB, 0x03, v }) }
            elseif action == "goto_pose" then
                local pmap = { home=0, ready=1, pick=2, rl_policy=3, estop=255 }
                bleforge.log("切换姿态/策略 -> " .. tostring(value))
                return { target = "tx", bytes = frame_crc16({ 0xAB, 0x04, pmap[tostring(value)] or 0 }) }
            end
            return nil
        end

        function decode(alias, bytes, state)
            if #bytes < 19 or bytes[1] ~= 0xBA then return nil end
            local body = {}
            for i = 1, 17 do body[i] = bytes[i] end
            if bleforge.crc16(body) ~= (bytes[18] | (bytes[19] << 8)) then return nil end
            return {
                torqueOn = (bytes[2] == 1),
                busCurrent = ((bytes[3] << 8) | bytes[4]) / 100.0,
                j1 = to_int16(bytes[5], bytes[6]) / 10.0,
                j2 = to_int16(bytes[7], bytes[8]) / 10.0,
                j3 = to_int16(bytes[9], bytes[10]) / 10.0,
                j4 = to_int16(bytes[11], bytes[12]) / 10.0,
                j5 = to_int16(bytes[13], bytes[14]) / 10.0,
                j6 = to_int16(bytes[15], bytes[16]) / 10.0,
                j7 = to_int16(bytes[15], bytes[16]) / 10.0,
                gripper = bytes[17]
            }
        end
        """
    }
}
