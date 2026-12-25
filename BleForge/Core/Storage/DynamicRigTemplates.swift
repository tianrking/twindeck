import Foundation

/// Built-in showcase templates demonstrating TwinDeck's Universal Dynamic URDF + CustomRig Engine:
/// 1. 18-DOF Hexapod Spider Robot parsed 100% live from standard ROS URDF XML!
/// 2. Tracked Mobile Manipulator built 100% from declarative `customRig` JSON (wheels + 4-DOF arm + prismatic gripper + generic Tree CCD IK + real Husky STL)!
public enum DynamicRigTemplates {
    public static let dynamicCategory = "动态 URDF / 自定义结构"

    public static func all() -> [ProfilePackage] {
        [
            urdfHexapodSpider(),
            trackedMobileManipulator()
        ]
    }

    // MARK: - 1. Standard ROS URDF XML 18-DOF Hexapod Spider

    public static func urdfHexapodSpider() -> ProfilePackage {
        let urdfXML = buildHexapodURDFXML()

        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.dynamic.urdf.hexapod",
            name: "动态 URDF 六足蜘蛛 (18-DOF)",
            version: "1.0.0",
            category: dynamicCategory,
            model3D: .custom,
            description: "100% 由标准 ROS URDF XML 在手机端实时解析装配：6 条腿 × 3 自由度共 18 个可点击/锁定示教关节，验证任意结构免改代码热加载",
            runtime: .lua,
            deviceFilter: DeviceFilter(namePrefixes: ["Hexapod", "Spider", "TD-"], serviceUUIDs: ["FFE0"]),
            gatt: [
                "tx": GATTEndpoint(service: "FFE0", characteristic: "FFE1", writeType: .withoutResponse),
                "rx": GATTEndpoint(service: "FFE0", characteristic: "FFE2", notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "hex_ctrl",
                    title: "六足步态与关节",
                    icon: "ant.fill",
                    widgets: [
                        WidgetSpec(id: "hex_mode", type: .modePicker, title: "步态模式", span: 2, action: "set_gait", target: "tx", bindKey: "gait", modes: [
                            ModeOptionSpec(label: "三角步态 Tripod", value: "TRIPOD", style: .primary),
                            ModeOptionSpec(label: "波浪步态 Wave", value: "WAVE", style: .secondary),
                            ModeOptionSpec(label: "爬行 Crawl", value: "CRAWL", style: .success),
                            ModeOptionSpec(label: "待机 Stand", value: "STAND", style: .secondary)
                        ]),
                        WidgetSpec(id: "hex_joy", type: .joystick, title: "全向移动 (Vx / Vy)", span: 1, action: "cmd_vel_xy", target: "tx", xLabel: "Vy", yLabel: "Vx"),
                        WidgetSpec(id: "hex_rot", type: .joystick, title: "旋转 / 车身高度", span: 1, action: "cmd_vel_wz", target: "tx", xLabel: "Yaw", yLabel: "Height")
                    ]
                )
            ]
        )

        let lua = """
        function encode(action, value, state)
          if action == "set_joint" and type(value) == "table" then
            local deg = math.floor((value.value or 0) * 10)
            local hi = (deg >> 8) & 0xFF
            local lo = deg & 0xFF
            return { target = "tx", bytes = { 0xAA, 0x10, hi, lo } }
          end
          if action == "set_gait" then
            local map = { TRIPOD = 1, WAVE = 2, CRAWL = 3, STAND = 0 }
            return { target = "tx", bytes = { 0xAA, 0x11, map[value] or 0 } }
          end
          return nil
        end

        function decode(alias, bytes, state)
          return {}
        end
        """

        return ProfilePackage(
            manifest: manifest,
            script: lua,
            urdf: urdfXML,
            revision: "urdf-hex-1.0.0",
            source: .builtin
        )
    }

    private static func buildHexapodURDFXML() -> String {
        var xml = """
        <?xml version="1.0"?>
        <robot name="hexapod_spider_18dof">
          <material name="carbon"><color rgba="0.20 0.24 0.30 1.0"/></material>
          <material name="cyan_accent"><color rgba="0.14 0.68 0.94 1.0"/></material>
          <material name="lime_tip"><color rgba="0.50 0.80 0.08 1.0"/></material>
          <material name="titanium"><color rgba="0.76 0.80 0.86 1.0"/></material>

          <link name="base_link">
            <visual>
              <origin xyz="0 0 0.16" rpy="0 0 0"/>
              <geometry><box size="0.30 0.18 0.06"/></geometry>
              <material name="carbon"/>
            </visual>
            <visual>
              <origin xyz="0.12 0 0.20" rpy="0 0 0"/>
              <geometry><cylinder radius="0.032" length="0.04"/></geometry>
              <material name="cyan_accent"/>
            </visual>
          </link>
        """

        let legs: [(id: String, x: Double, y: Double, yaw: Double)] = [
            ("l1",  0.12,  0.09,  0.65),
            ("l2",  0.00,  0.10,  1.57),
            ("l3", -0.12,  0.09,  2.49),
            ("r1",  0.12, -0.09, -0.65),
            ("r2",  0.00, -0.10, -1.57),
            ("r3", -0.12, -0.09, -2.49)
        ]

        for leg in legs {
            xml += """
              <link name="\(leg.id)_coxa_link">
                <visual>
                  <origin xyz="0.04 0 0" rpy="0 1.5708 0"/>
                  <geometry><cylinder radius="0.018" length="0.08"/></geometry>
                  <material name="cyan_accent"/>
                </visual>
              </link>
              <joint name="\(leg.id)_coxa" label="\(leg.id.uppercased()) 髋偏航" type="revolute">
                <parent link="base_link"/>
                <child link="\(leg.id)_coxa_link"/>
                <origin xyz="\(leg.x) \(leg.y) 0.16" rpy="0 0 \(leg.yaw)"/>
                <axis xyz="0 0 1"/>
                <limit lower="-0.9" upper="0.9"/>
              </joint>

              <link name="\(leg.id)_femur_link">
                <visual>
                  <origin xyz="0.075 0 0.02" rpy="0 1.35 0"/>
                  <geometry><box size="0.026 0.024 0.15"/></geometry>
                  <material name="titanium"/>
                </visual>
              </link>
              <joint name="\(leg.id)_femur" label="\(leg.id.uppercased()) 大腿抬升" type="revolute">
                <parent link="\(leg.id)_coxa_link"/>
                <child link="\(leg.id)_femur_link"/>
                <origin xyz="0.08 0 0" rpy="0 0 0"/>
                <axis xyz="0 1 0"/>
                <limit lower="-1.1" upper="1.1"/>
              </joint>

              <link name="\(leg.id)_tibia_link">
                <visual>
                  <origin xyz="0.02 0 -0.09" rpy="0 0.22 0"/>
                  <geometry><cylinder radius="0.013" length="0.18"/></geometry>
                  <material name="carbon"/>
                </visual>
                <visual>
                  <origin xyz="0.04 0 -0.18" rpy="0 0 0"/>
                  <geometry><sphere radius="0.018"/></geometry>
                  <material name="lime_tip"/>
                </visual>
              </link>
              <joint name="\(leg.id)_tibia" label="\(leg.id.uppercased()) 小腿屈伸" type="revolute">
                <parent link="\(leg.id)_femur_link"/>
                <child link="\(leg.id)_tibia_link"/>
                <origin xyz="0.145 0 0.035" rpy="0 0 0"/>
                <axis xyz="0 1 0"/>
                <limit lower="-1.4" upper="1.2"/>
              </joint>
            """
        }

        xml += "\n</robot>"
        return xml
    }

    // MARK: - 2. Declarative CustomRig Tracked Mobile Manipulator (Rover + 4-DOF IK Arm + Prismatic Gripper)

    public static func trackedMobileManipulator() -> ProfilePackage {
        let rig = CustomRigSpec(
            name: "Mobile Manipulator (Husky + 4-DOF Arm + Prismatic)",
            upAxis: "z",
            vehicleControl: true,
            ikTipLink: "tool_tip",
            links: [
                DynamicLinkSpec(id: "chassis", visuals: [
                    DynamicVisualSpec(type: .mesh, mesh: "husky_base.stl", colorHex: "#2B313B", metalness: 0.42, roughness: 0.42),
                    DynamicVisualSpec(type: .mesh, mesh: "husky_top.stl", colorHex: "#F2B81F", metalness: 0.28, roughness: 0.34)
                ]),
                DynamicLinkSpec(id: "wheel_fl", visuals: [DynamicVisualSpec(type: .mesh, mesh: "husky_wheel.stl", colorHex: "#23262C", metalness: 0.12, roughness: 0.75)]),
                DynamicLinkSpec(id: "wheel_fr", visuals: [DynamicVisualSpec(type: .mesh, mesh: "husky_wheel.stl", colorHex: "#23262C", metalness: 0.12, roughness: 0.75)]),
                DynamicLinkSpec(id: "wheel_rl", visuals: [DynamicVisualSpec(type: .mesh, mesh: "husky_wheel.stl", colorHex: "#23262C", metalness: 0.12, roughness: 0.75)]),
                DynamicLinkSpec(id: "wheel_rr", visuals: [DynamicVisualSpec(type: .mesh, mesh: "husky_wheel.stl", colorHex: "#23262C", metalness: 0.12, roughness: 0.75)]),
                DynamicLinkSpec(id: "arm_turret", visuals: [
                    DynamicVisualSpec(type: .cylinder, radius: 0.075, length: 0.12, origin: DynamicPose3D(xyz: [0, 0, 0.06]), colorHex: "#38BDF8", metalness: 0.5, roughness: 0.3)
                ]),
                DynamicLinkSpec(id: "arm_upper", visuals: [
                    DynamicVisualSpec(type: .box, size: [0.065, 0.065, 0.34], origin: DynamicPose3D(xyz: [0, 0, 0.17]), colorHex: "#E2E8F0", metalness: 0.3, roughness: 0.3)
                ]),
                DynamicLinkSpec(id: "arm_fore", visuals: [
                    DynamicVisualSpec(type: .box, size: [0.055, 0.055, 0.28], origin: DynamicPose3D(xyz: [0, 0, 0.14]), colorHex: "#94A3B8", metalness: 0.55, roughness: 0.32)
                ]),
                DynamicLinkSpec(id: "arm_wrist", visuals: [
                    DynamicVisualSpec(type: .cylinder, radius: 0.036, length: 0.10, origin: DynamicPose3D(xyz: [0, 0, 0.05]), colorHex: "#38BDF8", metalness: 0.45, roughness: 0.28)
                ]),
                DynamicLinkSpec(id: "tool_tip", visuals: [
                    DynamicVisualSpec(type: .box, size: [0.03, 0.12, 0.03], origin: DynamicPose3D(xyz: [0, 0, 0.02]), colorHex: "#334155"),
                    DynamicVisualSpec(type: .box, size: [0.022, 0.018, 0.09], origin: DynamicPose3D(xyz: [0, -0.04, 0.07]), colorHex: "#84CC16")
                ]),
                DynamicLinkSpec(id: "jaw_slide", visuals: [
                    DynamicVisualSpec(type: .box, size: [0.022, 0.018, 0.09], origin: DynamicPose3D(xyz: [0, 0.015, 0.07]), colorHex: "#84CC16")
                ])
            ],
            joints: [
                DynamicJointSpec(id: "w_fl", type: .continuous, parent: "chassis", child: "wheel_fl", origin: DynamicPose3D(xyz: [0.256, 0.285, 0.032]), axis: [0, 1, 0], role: .wheel),
                DynamicJointSpec(id: "w_fr", type: .continuous, parent: "chassis", child: "wheel_fr", origin: DynamicPose3D(xyz: [0.256, -0.285, 0.032]), axis: [0, 1, 0], role: .wheel),
                DynamicJointSpec(id: "w_rl", type: .continuous, parent: "chassis", child: "wheel_rl", origin: DynamicPose3D(xyz: [-0.256, 0.285, 0.032]), axis: [0, 1, 0], role: .wheel),
                DynamicJointSpec(id: "w_rr", type: .continuous, parent: "chassis", child: "wheel_rr", origin: DynamicPose3D(xyz: [-0.256, -0.285, 0.032]), axis: [0, 1, 0], role: .wheel),
                DynamicJointSpec(id: "arm_j1", label: "转台偏航 J1", type: .revolute, parent: "chassis", child: "arm_turret", origin: DynamicPose3D(xyz: [0.10, 0, 0.24]), axis: [0, 0, 1], min: -180, max: 180, defaultValue: 0),
                DynamicJointSpec(id: "arm_j2", label: "大臂俯仰 J2", type: .revolute, parent: "arm_turret", child: "arm_upper", origin: DynamicPose3D(xyz: [0, 0, 0.12]), axis: [0, 1, 0], min: -85, max: 85, defaultValue: 20),
                DynamicJointSpec(id: "arm_j3", label: "小臂俯仰 J3", type: .revolute, parent: "arm_upper", child: "arm_fore", origin: DynamicPose3D(xyz: [0, 0, 0.34]), axis: [0, 1, 0], min: -120, max: 120, defaultValue: 45),
                DynamicJointSpec(id: "arm_j4", label: "腕部俯仰 J4", type: .revolute, parent: "arm_fore", child: "arm_wrist", origin: DynamicPose3D(xyz: [0, 0, 0.28]), axis: [0, 1, 0], min: -120, max: 120, defaultValue: 25),
                DynamicJointSpec(id: "tip_fixed", type: .fixed, parent: "arm_wrist", child: "tool_tip", origin: DynamicPose3D(xyz: [0, 0, 0.10])),
                DynamicJointSpec(id: "jaw_prismatic", label: "平移夹爪行程", type: .prismatic, parent: "tool_tip", child: "jaw_slide", origin: DynamicPose3D(xyz: [0, 0, 0]), axis: [0, 1, 0], min: 0.0, max: 0.055, defaultValue: 0.03, unit: "m")
            ]
        )

        let manifest = ProfileManifest(
            schemaVersion: 1,
            id: "eu.w0x7ce.dynamic.mobile-manipulator",
            name: "动态复合 移动抓取机器人 (底盘+IK臂+平移爪)",
            version: "1.0.0",
            category: dynamicCategory,
            model3D: .custom,
            customRig: rig,
            description: "声明式 JSON 连杆树：Husky STL 轮式底盘 + 4 轴串联机械臂（支持通用树 CCD IK 拖动）+ Prismatic 直线平移夹爪，同时支持底盘操控与机械臂示教",
            runtime: .lua,
            deviceFilter: DeviceFilter(namePrefixes: ["MobManip", "Husky", "TD-"], serviceUUIDs: ["FFE0"]),
            gatt: [
                "tx": GATTEndpoint(service: "FFE0", characteristic: "FFE1", writeType: .withoutResponse),
                "rx": GATTEndpoint(service: "FFE0", characteristic: "FFE2", notify: true)
            ],
            pages: [
                DashboardPage(
                    id: "mm_main",
                    title: "复合操控",
                    icon: "cpu.fill",
                    widgets: [
                        WidgetSpec(id: "mm_drive", type: .joystick, title: "底盘行进 / 转向", span: 2, action: "cmd_vel_xy", target: "tx", xLabel: "Turn", yLabel: "Speed"),
                        WidgetSpec(
                            id: "mm_arm",
                            type: .jointGroup,
                            title: "机械臂 & 直线夹爪",
                            span: 2,
                            action: "set_joint",
                            target: "tx",
                            joints: rig.autoJointAxisSpecs()
                        )
                    ]
                )
            ]
        )

        let lua = """
        function encode(action, value, state)
          if action == "set_joint" and type(value) == "table" then
            local v = math.floor((value.value or 0) * 100)
            return { target = "tx", bytes = { 0xAA, 0x20, (v >> 8) & 0xFF, v & 0xFF } }
          end
          if action == "cmd_vel_xy" and type(value) == "table" then
            local vx = math.floor((value.y or 0) * 100)
            local wz = math.floor((value.x or 0) * 100)
            return { target = "tx", bytes = { 0xAA, 0x21, vx & 0xFF, wz & 0xFF } }
          end
          return nil
        end

        function decode(alias, bytes, state)
          return {}
        end
        """

        return ProfilePackage(
            manifest: manifest,
            script: lua,
            revision: "dyn-mm-1.0.0",
            source: .builtin
        )
    }
}
