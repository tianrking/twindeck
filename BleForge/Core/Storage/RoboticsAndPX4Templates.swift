import Foundation

/// Complete PX4 Autopilot classic vehicle airframe suite (all 7 official vehicle categories)
/// backed by authentic MAVLink v2 (STX=0xFD + X.25 CRC16 with CRC_EXTRA) Lua 5.4 scripting.
public enum RoboticsAndPX4Templates {
    public static let px4Category = "PX4 经典载具"

    public static func all() -> [ProfilePackage] {
        [
            px4Multicopter(),
            px4FixedWing(),
            px4VTOLAndTiltrotor(),
            px4Helicopter(),
            px4Rover(),
            px4USVBoat(),
            px4UUVSubmarine()
        ]
    }

    // Backwards-compatible helper pointing to NVIDIA Franka / UR multi-joint arm for tests & mock devices
    public static func roboticArm6DOF() -> ProfilePackage {
        NvidiaRobotTemplates.frankaPandaFR3()
    }

    // MARK: - 1. PX4 Multicopter (Quad / Hexa / Octo / Coaxial)

    public static func px4Multicopter() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.px4.multicopter",
            name: "PX4 多旋翼 (Quad / Hexa / Octo)",
            version: "1.0.0",
            category: px4Category,
            model3D: .multicopter,
            description: "PX4 多旋翼飞控调试台：人工地平线、Mode 2 双摇杆、飞行模式切换、ARM/起飞/降落与真实 MAVLink v2 协议",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-PX4", "PX4", "MAVLink", "FMU"],
                serviceUUIDs: [BleForgeUUIDs.mavlinkService]
            ),
            gatt: mavlinkGATT(),
            pages: [
                DashboardPage(
                    id: "px4_mc_flight",
                    title: "多旋翼飞控",
                    icon: "airplane.circle.fill",
                    widgets: [
                        WidgetSpec(id: "st_mc_arm", type: .status, title: "飞控解锁", bindKey: "armed", trueLabel: "ARMED 已解锁", falseLabel: "DISARMED 上锁"),
                        WidgetSpec(id: "val_mc_batt", type: .value, title: "电池电压", bindKey: "battery", unit: "V", precision: 2),
                        WidgetSpec(id: "att_mc", type: .attitude, title: "PX4 航空姿态仪 (ATTITUDE)", span: 2, pitchKey: "pitch", rollKey: "roll", yawKey: "yaw", altitudeKey: "altitude"),
                        WidgetSpec(
                            id: "mode_mc",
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
                        WidgetSpec(id: "btn_mc_arm", type: .button, title: "ARM 解锁", icon: "lock.open.fill", action: "px4_arm", target: "tx", style: .success),
                        WidgetSpec(id: "btn_mc_disarm", type: .button, title: "DISARM 上锁", icon: "lock.fill", action: "px4_disarm", target: "tx", style: .danger),
                        WidgetSpec(id: "btn_mc_takeoff", type: .button, title: "起飞 (5m)", icon: "arrow.up.circle.fill", action: "px4_takeoff", target: "tx", style: .primary),
                        WidgetSpec(id: "btn_mc_land", type: .button, title: "降落", icon: "arrow.down.circle.fill", action: "px4_land", target: "tx", style: .secondary),
                        WidgetSpec(id: "joy_mc_l", type: .joystick, title: "左杆: 油门 / 偏航", span: 1, action: "rc_left", target: "tx", defaultValue: -1.0, xLabel: "Yaw", yLabel: "Thr", autoCenterX: true, autoCenterY: false),
                        WidgetSpec(id: "joy_mc_r", type: .joystick, title: "右杆: 俯仰 / 横滚", span: 1, action: "rc_right", target: "tx", xLabel: "Roll", yLabel: "Pitch")
                    ]
                ),
                mavlinkTelemetryPage(prefix: "mc")
            ]
        )
        return ProfilePackage(manifest: manifest, script: sharedPX4MavlinkLuaScript(), revision: "px4-1.0.0", source: .builtin)
    }

    // MARK: - 2. PX4 Fixed-Wing (Plane / Flying Wing + Control Surface Trim Group)

    public static func px4FixedWing() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.px4.fixed-wing",
            name: "PX4 经典固定翼 (Plane / Flying Wing)",
            version: "1.0.0",
            category: px4Category,
            model3D: .fixedWing,
            description: "PX4 固定翼/飞翼飞控：副翼/升降舵/方向舵/襟翼舵面微调组、空速/高度监控、盘旋/返航与 MAVLink v2",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-PX4", "PX4-FW", "PX4-Plane"],
                serviceUUIDs: [BleForgeUUIDs.mavlinkService]
            ),
            gatt: mavlinkGATT(),
            pages: [
                DashboardPage(
                    id: "px4_fw_flight",
                    title: "固定翼操控",
                    icon: "airplane",
                    widgets: [
                        WidgetSpec(id: "st_fw_arm", type: .status, title: "飞控状态", bindKey: "armed", trueLabel: "ARMED", falseLabel: "DISARMED"),
                        WidgetSpec(id: "val_fw_spd", type: .value, title: "空速/地速", bindKey: "groundspeed", unit: "m/s", precision: 1),
                        WidgetSpec(id: "att_fw", type: .attitude, title: "固定翼姿态仪", span: 2, pitchKey: "pitch", rollKey: "roll", yawKey: "yaw", altitudeKey: "altitude"),
                        WidgetSpec(
                            id: "mode_fw_sel",
                            type: .modePicker,
                            title: "固定翼飞行模式",
                            span: 2,
                            action: "px4_mode",
                            target: "tx",
                            bindKey: "flightMode",
                            modes: [
                                ModeOptionSpec(label: "MANUAL", value: "MANUAL", style: .secondary),
                                ModeOptionSpec(label: "STABILIZED", value: "STABILIZED", style: .primary),
                                ModeOptionSpec(label: "ALTCTL", value: "ALTCTL", style: .primary),
                                ModeOptionSpec(label: "POSCTL", value: "POSCTL", style: .primary),
                                ModeOptionSpec(label: "MISSION", value: "MISSION", style: .success),
                                ModeOptionSpec(label: "RTL 盘旋返航", value: "RTL", style: .danger)
                            ]
                        ),
                        WidgetSpec(id: "btn_fw_arm", type: .button, title: "ARM 解锁", action: "px4_arm", target: "tx", style: .success),
                        WidgetSpec(id: "btn_fw_disarm", type: .button, title: "DISARM 上锁", action: "px4_disarm", target: "tx", style: .danger),
                        WidgetSpec(id: "joy_fw_l", type: .joystick, title: "油门 / 方向舵", span: 1, action: "rc_left", target: "tx", defaultValue: -1.0, xLabel: "Rud", yLabel: "Thr", autoCenterX: true, autoCenterY: false),
                        WidgetSpec(id: "joy_fw_r", type: .joystick, title: "升降舵 / 副翼", span: 1, action: "rc_right", target: "tx", xLabel: "Ail", yLabel: "Elev")
                    ]
                ),
                DashboardPage(
                    id: "px4_fw_surfaces",
                    title: "舵面调试",
                    icon: "slider.horizontal.3",
                    widgets: [
                        WidgetSpec(
                            id: "jg_fw_servo",
                            type: .jointGroup,
                            title: "固定翼舵面 Actuator 测试 (MAV_CMD_DO_SET_SERVO)",
                            span: 2,
                            action: "px4_servo",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "s1", label: "CH1 左副翼 Aileron L", min: 1000, max: 2000, step: 10, defaultValue: 1500, unit: "µs"),
                                JointAxisSpec(id: "s2", label: "CH2 右副翼 Aileron R", min: 1000, max: 2000, step: 10, defaultValue: 1500, unit: "µs"),
                                JointAxisSpec(id: "s3", label: "CH3 升降舵 Elevator", min: 1000, max: 2000, step: 10, defaultValue: 1500, unit: "µs"),
                                JointAxisSpec(id: "s4", label: "CH4 方向舵 Rudder", min: 1000, max: 2000, step: 10, defaultValue: 1500, unit: "µs"),
                                JointAxisSpec(id: "s5", label: "CH5 襟翼 Flaps", min: 1000, max: 2000, step: 10, defaultValue: 1000, unit: "µs")
                            ]
                        ),
                        WidgetSpec(id: "log_fw", type: .console, title: "MAVLink 舵面日志", span: 2, maxLines: 80)
                    ]
                )
            ]
        )
        return ProfilePackage(manifest: manifest, script: sharedPX4MavlinkLuaScript(), revision: "px4-1.0.0", source: .builtin)
    }

    // MARK: - 3. PX4 VTOL (Standard VTOL / Tailsitter / Tiltrotor)

    public static func px4VTOLAndTiltrotor() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.px4.vtol",
            name: "PX4 垂起 VTOL / 倾转旋翼",
            version: "1.0.0",
            category: px4Category,
            model3D: .vtol,
            description: "PX4 Standard VTOL / Tailsitter / Tiltrotor：旋翼 ↔ 固定翼一键过渡 (DO_VTOL_TRANSITION)、倾转舵调试与姿态仪",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-PX4", "PX4-VTOL", "Tiltrotor"],
                serviceUUIDs: [BleForgeUUIDs.mavlinkService]
            ),
            gatt: mavlinkGATT(),
            pages: [
                DashboardPage(
                    id: "vtol_main",
                    title: "VTOL 飞控",
                    icon: "airplane.departure",
                    widgets: [
                        WidgetSpec(id: "st_vtol_arm", type: .status, title: "飞控状态", bindKey: "armed", trueLabel: "ARMED", falseLabel: "DISARMED"),
                        WidgetSpec(id: "val_vtol_spd", type: .value, title: "空速/地速", bindKey: "groundspeed", unit: "m/s", precision: 1),
                        WidgetSpec(id: "att_vtol", type: .attitude, title: "VTOL 航空姿态仪", span: 2, pitchKey: "pitch", rollKey: "roll", yawKey: "yaw", altitudeKey: "altitude"),
                        WidgetSpec(
                            id: "mode_vtol_trans",
                            type: .modePicker,
                            title: "VTOL 构型转换 (MAV_CMD_DO_VTOL_TRANSITION)",
                            span: 2,
                            action: "px4_vtol_transition",
                            target: "tx",
                            bindKey: "vtolState",
                            modes: [
                                ModeOptionSpec(label: "MC 多旋翼悬停", value: "MC", icon: "helicopter", style: .primary),
                                ModeOptionSpec(label: "FW 固定翼前飞", value: "FW", icon: "airplane", style: .success)
                            ]
                        ),
                        WidgetSpec(
                            id: "mode_vtol_fm",
                            type: .modePicker,
                            title: "PX4 飞行模式",
                            span: 2,
                            action: "px4_mode",
                            target: "tx",
                            bindKey: "flightMode",
                            modes: [
                                ModeOptionSpec(label: "MANUAL", value: "MANUAL", style: .secondary),
                                ModeOptionSpec(label: "POSCTL", value: "POSCTL", style: .primary),
                                ModeOptionSpec(label: "OFFBOARD", value: "OFFBOARD", style: .success),
                                ModeOptionSpec(label: "MISSION", value: "MISSION", style: .success),
                                ModeOptionSpec(label: "RTL 返航", value: "RTL", style: .danger)
                            ]
                        ),
                        WidgetSpec(id: "btn_vtol_arm", type: .button, title: "ARM 解锁", action: "px4_arm", target: "tx", style: .success),
                        WidgetSpec(id: "btn_vtol_disarm", type: .button, title: "DISARM 上锁", action: "px4_disarm", target: "tx", style: .danger),
                        WidgetSpec(id: "joy_vtol_l", type: .joystick, title: "油门 / 偏航", span: 1, action: "rc_left", target: "tx", defaultValue: -1.0, xLabel: "Yaw", yLabel: "Thr", autoCenterX: true, autoCenterY: false),
                        WidgetSpec(id: "joy_vtol_r", type: .joystick, title: "俯仰 / 横滚", span: 1, action: "rc_right", target: "tx", xLabel: "Roll", yLabel: "Pitch")
                    ]
                ),
                mavlinkTelemetryPage(prefix: "vtol")
            ]
        )
        return ProfilePackage(manifest: manifest, script: sharedPX4MavlinkLuaScript(), revision: "px4-1.0.0", source: .builtin)
    }

    // MARK: - 4. PX4 Helicopter (Collective Pitch + Main Rotor RPM + Swashplate Servos)

    public static func px4Helicopter() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.px4.helicopter",
            name: "PX4 无人直升机 (Helicopter)",
            version: "1.0.0",
            category: px4Category,
            model3D: .helicopter,
            description: "PX4 单旋翼直升机飞控：总距/周期变距双摇杆、十字盘 3 舵机 + 尾舵微调、姿态仪与 MAVLink v2",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-PX4", "PX4-Heli"],
                serviceUUIDs: [BleForgeUUIDs.mavlinkService]
            ),
            gatt: mavlinkGATT(),
            pages: [
                DashboardPage(
                    id: "heli_flight",
                    title: "直升机飞控",
                    icon: "fanblades.fill",
                    widgets: [
                        WidgetSpec(id: "st_heli_arm", type: .status, title: "主旋翼解锁", bindKey: "armed", trueLabel: "SPOOLING", falseLabel: "DISARMED"),
                        WidgetSpec(id: "val_heli_batt", type: .value, title: "主电池", bindKey: "battery", unit: "V", precision: 2),
                        WidgetSpec(id: "att_heli", type: .attitude, title: "直升机姿态仪", span: 2, pitchKey: "pitch", rollKey: "roll", yawKey: "yaw", altitudeKey: "altitude"),
                        WidgetSpec(
                            id: "mode_heli",
                            type: .modePicker,
                            title: "直升机模式",
                            span: 2,
                            action: "px4_mode",
                            target: "tx",
                            bindKey: "flightMode",
                            modes: [
                                ModeOptionSpec(label: "MANUAL", value: "MANUAL", style: .secondary),
                                ModeOptionSpec(label: "STABILIZED", value: "STABILIZED", style: .primary),
                                ModeOptionSpec(label: "ALTCTL", value: "ALTCTL", style: .primary),
                                ModeOptionSpec(label: "POSCTL", value: "POSCTL", style: .success),
                                ModeOptionSpec(label: "RTL 返航", value: "RTL", style: .danger)
                            ]
                        ),
                        WidgetSpec(id: "btn_heli_arm", type: .button, title: "ARM 启动旋翼", action: "px4_arm", target: "tx", style: .success),
                        WidgetSpec(id: "btn_heli_disarm", type: .button, title: "紧急熄火上锁", action: "px4_disarm", target: "tx", style: .danger),
                        WidgetSpec(id: "joy_heli_l", type: .joystick, title: "总距 / 尾舵偏航", span: 1, action: "rc_left", target: "tx", defaultValue: -1.0, xLabel: "Tail", yLabel: "Coll", autoCenterX: true, autoCenterY: false),
                        WidgetSpec(id: "joy_heli_r", type: .joystick, title: "周期变距 (Pitch/Roll)", span: 1, action: "rc_right", target: "tx", xLabel: "Roll", yLabel: "Pitch"),
                        WidgetSpec(
                            id: "jg_heli_swash",
                            type: .jointGroup,
                            title: "十字盘 (Swashplate) 与尾舵标定",
                            span: 2,
                            action: "px4_servo",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "s1", label: "Swash Servo 1 (前)", min: 1000, max: 2000, step: 10, defaultValue: 1500, unit: "µs"),
                                JointAxisSpec(id: "s2", label: "Swash Servo 2 (左后)", min: 1000, max: 2000, step: 10, defaultValue: 1500, unit: "µs"),
                                JointAxisSpec(id: "s3", label: "Swash Servo 3 (右后)", min: 1000, max: 2000, step: 10, defaultValue: 1500, unit: "µs"),
                                JointAxisSpec(id: "s4", label: "Tail Rotor 尾舵", min: 1000, max: 2000, step: 10, defaultValue: 1500, unit: "µs")
                            ]
                        )
                    ]
                )
            ]
        )
        return ProfilePackage(manifest: manifest, script: sharedPX4MavlinkLuaScript(), revision: "px4-1.0.0", source: .builtin)
    }

    // MARK: - 5. PX4 UGV Rover (Ackermann / Differential / Mecanum)

    public static func px4Rover() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.px4.rover",
            name: "PX4 无人车 (UGV Rover)",
            version: "1.0.0",
            category: px4Category,
            model3D: .rover,
            description: "PX4 阿克曼/差速/麦轮无人车：油门转向摇杆、航点/定速/返航模式与 MAVLink v2 协议",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-PX4", "PX4-Rover", "UGV"],
                serviceUUIDs: [BleForgeUUIDs.mavlinkService]
            ),
            gatt: mavlinkGATT(),
            pages: [
                DashboardPage(
                    id: "rover_main",
                    title: "Rover 遥控",
                    icon: "car.fill",
                    widgets: [
                        WidgetSpec(id: "st_rov_arm", type: .status, title: "载具解锁", bindKey: "armed", trueLabel: "ARMED", falseLabel: "DISARMED"),
                        WidgetSpec(id: "val_rov_spd", type: .value, title: "地速", bindKey: "groundspeed", unit: "m/s", precision: 1),
                        WidgetSpec(id: "val_rov_hdg", type: .value, title: "磁航向", bindKey: "yaw", unit: "°", precision: 0),
                        WidgetSpec(id: "val_rov_batt", type: .value, title: "电池电压", bindKey: "battery", unit: "V", precision: 2),
                        WidgetSpec(
                            id: "mode_rover",
                            type: .modePicker,
                            title: "PX4 Rover 模式",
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
        return ProfilePackage(manifest: manifest, script: sharedPX4MavlinkLuaScript(), revision: "px4-1.0.0", source: .builtin)
    }

    // MARK: - 6. PX4 USV Boat (Unmanned Surface Vehicle)

    public static func px4USVBoat() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.px4.usv-boat",
            name: "PX4 无人船 (USV Boat)",
            version: "1.0.0",
            category: px4Category,
            model3D: .usv,
            description: "PX4 水面无人艇：双推进器差速/舵机控制、航向与横摇监控、定泊 Loiter / 自动测绘航线 / 返航",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-PX4", "PX4-USV", "PX4-Boat"],
                serviceUUIDs: [BleForgeUUIDs.mavlinkService]
            ),
            gatt: mavlinkGATT(),
            pages: [
                DashboardPage(
                    id: "usv_main",
                    title: "USV 驾驶台",
                    icon: "ferry.fill",
                    widgets: [
                        WidgetSpec(id: "st_usv_arm", type: .status, title: "推进器状态", bindKey: "armed", trueLabel: "ARMED", falseLabel: "SAFE"),
                        WidgetSpec(id: "val_usv_spd", type: .value, title: "对地航速", bindKey: "groundspeed", unit: "m/s", precision: 1),
                        WidgetSpec(id: "att_usv", type: .attitude, title: "船体摇摆与航向罗盘", span: 2, pitchKey: "pitch", rollKey: "roll", yawKey: "yaw"),
                        WidgetSpec(
                            id: "mode_usv",
                            type: .modePicker,
                            title: "USV 航行模式",
                            span: 2,
                            action: "px4_mode",
                            target: "tx",
                            bindKey: "flightMode",
                            modes: [
                                ModeOptionSpec(label: "MANUAL 手操", value: "MANUAL", style: .primary),
                                ModeOptionSpec(label: "HOLD 定点锚泊", value: "HOLD", style: .primary),
                                ModeOptionSpec(label: "MISSION 测绘", value: "MISSION", style: .success),
                                ModeOptionSpec(label: "OFFBOARD", value: "OFFBOARD", style: .secondary),
                                ModeOptionSpec(label: "RTL 返港", value: "RTL", style: .danger)
                            ]
                        ),
                        WidgetSpec(id: "joy_usv", type: .joystick, title: "推进油门 / 转向舵", span: 2, action: "rc_right", target: "tx", xLabel: "Rudder", yLabel: "Thrust"),
                        WidgetSpec(id: "btn_usv_arm", type: .button, title: "ARM 解锁推进器", action: "px4_arm", target: "tx", style: .success),
                        WidgetSpec(id: "btn_usv_disarm", type: .button, title: "DISARM 停桨", action: "px4_disarm", target: "tx", style: .danger)
                    ]
                )
            ]
        )
        return ProfilePackage(manifest: manifest, script: sharedPX4MavlinkLuaScript(), revision: "px4-1.0.0", source: .builtin)
    }

    // MARK: - 7. PX4 UUV / BlueROV2 Submarine (6-DOF Underwater Vehicle)

    public static func px4UUVSubmarine() -> ProfilePackage {
        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.px4.uuv-bluerov2",
            name: "PX4 水下潜航器 (UUV / BlueROV2)",
            version: "1.0.0",
            category: px4Category,
            model3D: .uuv,
            description: "PX4 6-DOF 水下机器人：潜浮/偏航与前后/横移双摇杆、定深模式、水下照明灯 PWM、机械抓手与深度姿态仪",
            runtime: .lua,
            deviceFilter: DeviceFilter(
                namePrefixes: ["BF-PX4", "BlueROV", "PX4-UUV", "Sub"],
                serviceUUIDs: [BleForgeUUIDs.mavlinkService]
            ),
            gatt: mavlinkGATT(),
            pages: [
                DashboardPage(
                    id: "uuv_main",
                    title: "水下潜航",
                    icon: "water.waves",
                    widgets: [
                        WidgetSpec(id: "st_uuv_arm", type: .status, title: "水下推进器", bindKey: "armed", trueLabel: "ARMED", falseLabel: "SAFE"),
                        WidgetSpec(id: "val_uuv_dep", type: .value, title: "当前深度/高度", bindKey: "altitude", unit: "m", precision: 2),
                        WidgetSpec(id: "att_uuv", type: .attitude, title: "潜航器 3D 姿态与航向", span: 2, pitchKey: "pitch", rollKey: "roll", yawKey: "yaw", altitudeKey: "altitude"),
                        WidgetSpec(
                            id: "mode_uuv",
                            type: .modePicker,
                            title: "UUV / BlueROV2 潜航模式",
                            span: 2,
                            action: "px4_mode",
                            target: "tx",
                            bindKey: "flightMode",
                            modes: [
                                ModeOptionSpec(label: "MANUAL 6-DOF", value: "MANUAL", style: .secondary),
                                ModeOptionSpec(label: "STABILIZED 稳姿", value: "STABILIZED", style: .primary),
                                ModeOptionSpec(label: "ALTCTL 定深", value: "ALTCTL", style: .success),
                                ModeOptionSpec(label: "POSCTL 悬停", value: "POSCTL", style: .primary),
                                ModeOptionSpec(label: "OFFBOARD", value: "OFFBOARD", style: .secondary)
                            ]
                        ),
                        WidgetSpec(id: "btn_uuv_arm", type: .button, title: "ARM 解锁推进器", action: "px4_arm", target: "tx", style: .success),
                        WidgetSpec(id: "btn_uuv_disarm", type: .button, title: "DISARM 安全停机", action: "px4_disarm", target: "tx", style: .danger),
                        WidgetSpec(id: "joy_uuv_l", type: .joystick, title: "潜浮 (Heave) / 偏航", span: 1, action: "rc_left", target: "tx", defaultValue: 0.0, xLabel: "Yaw", yLabel: "Dive", autoCenterX: true, autoCenterY: true),
                        WidgetSpec(id: "joy_uuv_r", type: .joystick, title: "进退 (Surge) / 横移", span: 1, action: "rc_right", target: "tx", xLabel: "Sway", yLabel: "Surge"),
                        WidgetSpec(
                            id: "jg_uuv_aux",
                            type: .jointGroup,
                            title: "水下负载 (照明灯 / 摄像云台 / 水下抓手)",
                            span: 2,
                            action: "px4_servo",
                            target: "tx",
                            joints: [
                                JointAxisSpec(id: "s7", label: "水下照明灯 Lights (CH7)", min: 1100, max: 1900, step: 50, defaultValue: 1100, unit: "µs"),
                                JointAxisSpec(id: "s8", label: "摄像云台俯仰 Tilt (CH8)", min: 1100, max: 1900, step: 25, defaultValue: 1500, unit: "µs"),
                                JointAxisSpec(id: "s9", label: "水下机械爪 Gripper (CH9)", min: 1100, max: 1900, step: 50, defaultValue: 1500, unit: "µs")
                            ]
                        )
                    ]
                ),
                mavlinkTelemetryPage(prefix: "uuv")
            ]
        )
        return ProfilePackage(manifest: manifest, script: sharedPX4MavlinkLuaScript(), revision: "px4-1.0.0", source: .builtin)
    }

    // MARK: - Shared Helpers & Authentic MAVLink v2 Lua Script

    private static func mavlinkGATT() -> [String: GATTEndpoint] {
        [
            "tx": GATTEndpoint(service: BleForgeUUIDs.mavlinkService, characteristic: BleForgeUUIDs.mavlinkTX, writeType: .withoutResponse),
            "rx": GATTEndpoint(service: BleForgeUUIDs.mavlinkService, characteristic: BleForgeUUIDs.mavlinkRX, notify: true)
        ]
    }

    private static func mavlinkTelemetryPage(prefix: String) -> DashboardPage {
        DashboardPage(
            id: "\(prefix)_tel",
            title: "MAVLink 遥测",
            icon: "waveform.path.ecg",
            widgets: [
                WidgetSpec(id: "val_\(prefix)_alt", type: .value, title: "高度/深度", bindKey: "altitude", unit: "m", precision: 2),
                WidgetSpec(id: "val_\(prefix)_gs", type: .value, title: "地速/空速", bindKey: "groundspeed", unit: "m/s", precision: 1),
                WidgetSpec(
                    id: "cht_\(prefix)_att",
                    type: .chart,
                    title: "姿态与高度实时曲线",
                    span: 2,
                    unit: "°",
                    channels: [
                        ChartChannel(key: "pitch", label: "Pitch", color: "#38BDF8"),
                        ChartChannel(key: "roll", label: "Roll", color: "#F59E0B"),
                        ChartChannel(key: "altitude", label: "Alt(m)", color: "#10B981")
                    ],
                    maxPoints: 90
                ),
                WidgetSpec(id: "log_\(prefix)", type: .console, title: "MAVLink v2 日志", span: 2, maxLines: 100)
            ]
        )
    }

    public static func sharedPX4MavlinkLuaScript() -> String {
        """
        -- 真实 PX4 MAVLink v2 (STX=0xFD, X.25 CRC16 with CRC_EXTRA) Lua 5.4 编解码器
        -- 支持 COMMAND_LONG (76): ARM/DISARM(400), TAKEOFF(22), LAND(21), SET_MODE(176), DO_SET_SERVO(183), DO_VTOL_TRANSITION(3000)
        -- 支持 MANUAL_CONTROL (69) 与 HEARTBEAT(0) / SYS_STATUS(1) / ATTITUDE(30) / VFR_HUD(74)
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
            local hdr = string.pack("<BBBBBBB", plen, 0, 0, seq, 255, 190, msgid & 0xFF)
                .. string.pack("<BB", (msgid >> 8) & 0xFF, (msgid >> 16) & 0xFF)
            local crc = bleforge.crc16Mavlink(str_to_bytes(hdr .. payload_str), crc_extra)
            return str_to_bytes(string.char(0xFD) .. hdr .. payload_str .. string.pack("<H", crc))
        end

        local function build_command_long(command_id, p1, p2, p3, p4, p5, p6, p7)
            local payload = string.pack("<fffffffHBBB",
                p1 or 0, p2 or 0, p3 or 0, p4 or 0, p5 or 0, p6 or 0, p7 or 0,
                command_id, 1, 1, 0
            )
            return build_mavlink_v2(76, 152, payload)
        end

        local function build_manual_control()
            local x = math.max(-1000, math.min(1000, math.floor(rcState.x * 1000)))
            local y = math.max(-1000, math.min(1000, math.floor(rcState.y * 1000)))
            local z = math.max(0, math.min(1000, math.floor((rcState.z + 1.0) * 500)))
            local r = math.max(-1000, math.min(1000, math.floor(rcState.r * 1000)))
            return build_mavlink_v2(69, 243, string.pack("<hhhhHB", x, y, z, r, 0, 1))
        end

        local px4MainMode = {
            MANUAL = 1, ALTCTL = 2, POSCTL = 3, MISSION = 4,
            HOLD = 4, RTL = 4, OFFBOARD = 6, STABILIZED = 7
        }
        local px4SubMode = { HOLD = 3, MISSION = 4, RTL = 5 }

        function encode(action, value, state)
            if action == "px4_arm" then
                bleforge.log("MAVLink v2 -> ARM (400)")
                return { target = "tx", bytes = build_command_long(400, 1, 0) }
            elseif action == "px4_disarm" then
                bleforge.log("MAVLink v2 -> DISARM (400)")
                return { target = "tx", bytes = build_command_long(400, 0, 0) }
            elseif action == "px4_takeoff" then
                bleforge.log("MAVLink v2 -> NAV_TAKEOFF 5m (22)")
                return { target = "tx", bytes = build_command_long(22, 0, 0, 0, 0, 0, 0, 5.0) }
            elseif action == "px4_land" then
                bleforge.log("MAVLink v2 -> NAV_LAND (21)")
                return { target = "tx", bytes = build_command_long(21) }
            elseif action == "px4_mode" then
                local m = tostring(value)
                bleforge.log("MAVLink v2 -> SET_MODE " .. m)
                return { target = "tx", bytes = build_command_long(176, 1, px4MainMode[m] or 1, px4SubMode[m] or 0) }
            elseif action == "px4_vtol_transition" then
                local st = (tostring(value) == "FW") and 4 or 3
                bleforge.log("MAVLink v2 -> VTOL_TRANSITION " .. tostring(value))
                return { target = "tx", bytes = build_command_long(3000, st) }
            elseif action == "px4_servo" and type(value) == "table" then
                -- MAV_CMD_DO_SET_SERVO (183): param1=instance (1..16), param2=PWM (us)
                local ch = tonumber(string.match(tostring(value.joint), "%d+")) or 1
                local pwm = tonumber(value.value) or 1500
                bleforge.log(string.format("MAVLink v2 -> DO_SET_SERVO CH%d=%dµs", ch, math.floor(pwm)))
                return { target = "tx", bytes = build_command_long(183, ch, pwm) }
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
            local chars = {}
            for i = 1, plen do chars[i] = string.char(bytes[10 + i]) end
            local payload = table.concat(chars)

            if msgid == 0 and plen >= 9 then
                local custom, _, _, baseMode = string.unpack("<IBBB", payload)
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
                return { armed = (baseMode & 0x80) ~= 0, flightMode = modeName }
            elseif msgid == 30 and plen >= 16 then
                local _, r, p, y = string.unpack("<Ifff", payload)
                local k = 180.0 / math.pi
                return { roll = r * k, pitch = p * k, yaw = y * k }
            elseif msgid == 1 and plen >= 16 then
                return { battery = string.unpack("<H", payload, 15) / 1000.0 }
            elseif msgid == 74 and plen >= 16 then
                local _, gs, alt = string.unpack("<fff", payload)
                return { groundspeed = gs, altitude = alt }
            end
            return nil
        end
        """
    }
}
