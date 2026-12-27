import Foundation

public enum ScriptRuntimeKind: String, Codable, CaseIterable, Sendable {
    case lua
    case js
    case none
}

public enum BLEWriteMode: String, Codable, Sendable {
    case withResponse
    case withoutResponse
}

public enum WidgetType: String, Codable, Sendable {
    case button
    case toggle
    case slider
    case dpad
    case joystick
    case attitude
    case scene3d = "scene3d"
    case jointGroup = "joint_group"
    case modePicker = "mode_picker"
    case value
    case status
    case chart
    case input
    case console
}

public enum Model3DType: String, Codable, CaseIterable, Identifiable, Sendable {
    case arm7 = "arm7"
    case arm6 = "arm6"
    case humanoid = "humanoid"
    case quadruped = "quadruped"
    case hand = "hand"
    case rover = "rover"
    case multicopter = "multicopter"
    case fixedWing = "fixed_wing"
    case vtol = "vtol"
    case helicopter = "helicopter"
    case usv = "usv"
    case uuv = "uuv"
    case custom = "custom"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .arm7: return L10n.bi("7 轴机械臂 (Franka)", "7-DOF Arm (Franka FR3)")
        case .arm6: return L10n.bi("6 轴机械臂 (UR)", "6-DOF Arm (UR10e)")
        case .humanoid: return L10n.bi("双足人形机器人", "Humanoid (Unitree G1)")
        case .quadruped: return L10n.bi("12 轴四足机器狗", "12-DOF Quadruped (Go2)")
        case .hand: return L10n.bi("五指灵巧手", "Dexterous Hand (Allegro)")
        case .rover: return L10n.bi("移动底盘 / Rover", "UGV Rover (Husky)")
        case .multicopter: return L10n.bi("PX4 多旋翼无人机", "PX4 Multicopter")
        case .fixedWing: return L10n.bi("PX4 固定翼飞机", "PX4 Fixed-Wing")
        case .vtol: return L10n.bi("PX4 垂起 VTOL", "PX4 Tiltrotor VTOL")
        case .helicopter: return L10n.bi("PX4 无人直升机", "PX4 Helicopter")
        case .usv: return L10n.bi("PX4 无人船 USV", "PX4 USV Boat")
        case .uuv: return L10n.bi("PX4 水下潜航器 UUV", "PX4 BlueROV2 UUV")
        case .custom: return L10n.t("scene3d.dynamic_urdf_badge")
        }
    }

    public var symbolName: String {
        switch self {
        case .arm7, .arm6: return "wrench.and.screwdriver.fill"
        case .humanoid: return "figure.walk"
        case .quadruped: return "pawprint.fill"
        case .hand: return "hand.raised.fingers.spread.fill"
        case .rover: return "car.fill"
        case .multicopter: return "airplane.circle.fill"
        case .fixedWing: return "airplane"
        case .vtol: return "airplane.departure"
        case .helicopter: return "fanblades.fill"
        case .usv: return "ferry.fill"
        case .uuv: return "water.waves"
        case .custom: return "cube.transparent.fill"
        }
    }
}

public enum ButtonStyleKind: String, Codable, Sendable {
    case primary
    case secondary
    case danger
    case success
}

public enum InputSendMode: String, Codable, Sendable {
    case utf8
    case hex
}

public struct DeviceFilter: Codable, Equatable, Sendable {
    public var namePrefixes: [String]
    public var serviceUUIDs: [String]

    public init(namePrefixes: [String] = [], serviceUUIDs: [String] = []) {
        self.namePrefixes = namePrefixes
        self.serviceUUIDs = serviceUUIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.namePrefixes = try c.decodeIfPresent([String].self, forKey: .namePrefixes) ?? []
        self.serviceUUIDs = try c.decodeIfPresent([String].self, forKey: .serviceUUIDs) ?? []
    }
}

public struct GATTEndpoint: Codable, Equatable, Sendable {
    public var service: String
    public var characteristic: String
    public var writeType: BLEWriteMode?
    public var notify: Bool?

    public init(
        service: String,
        characteristic: String,
        writeType: BLEWriteMode? = nil,
        notify: Bool? = nil
    ) {
        self.service = service
        self.characteristic = characteristic
        self.writeType = writeType
        self.notify = notify
    }
}

public struct ChartChannel: Codable, Equatable, Identifiable, Sendable {
    public var id: String { key }
    public var key: String
    public var label: String
    public var color: String?

    public init(key: String, label: String, color: String? = nil) {
        self.key = key
        self.label = label
        self.color = color
    }
}

public struct JointAxisSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var min: Double
    public var max: Double
    public var step: Double?
    public var defaultValue: Double?
    public var unit: String?
    public var bindKey: String?

    public init(
        id: String,
        label: String,
        min: Double = -180,
        max: Double = 180,
        step: Double? = 1,
        defaultValue: Double? = 0,
        unit: String? = "°",
        bindKey: String? = nil
    ) {
        self.id = id
        self.label = label
        self.min = min
        self.max = max
        self.step = step
        self.defaultValue = defaultValue
        self.unit = unit
        self.bindKey = bindKey
    }
}

public struct ModeOptionSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: String { value }
    public var label: String
    public var value: String
    public var icon: String?
    public var style: ButtonStyleKind?

    public init(label: String, value: String, icon: String? = nil, style: ButtonStyleKind? = nil) {
        self.label = label
        self.value = value
        self.icon = icon
        self.style = style
    }
}

public struct WidgetSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var type: WidgetType
    public var title: String
    public var subtitle: String?
    public var icon: String?
    public var span: Int?

    // Action & BLE target
    public var action: String?
    public var target: String?
    public var payloadHex: String?
    public var payloadUtf8: String?

    // Binding & display
    public var bindKey: String?
    public var unit: String?
    public var precision: Int?
    public var trueLabel: String?
    public var falseLabel: String?

    // Slider
    public var min: Double?
    public var max: Double?
    public var step: Double?
    public var defaultValue: Double?

    // Button / Input / Chart / Console
    public var style: ButtonStyleKind?
    public var placeholder: String?
    public var inputMode: InputSendMode?
    public var channels: [ChartChannel]?
    public var maxPoints: Int?
    public var maxLines: Int?

    // Robotics & PX4 Advanced Widgets (joystick / attitude / joint_group / mode_picker)
    public var xLabel: String?
    public var yLabel: String?
    public var autoCenterX: Bool?
    public var autoCenterY: Bool?
    public var pitchKey: String?
    public var rollKey: String?
    public var yawKey: String?
    public var altitudeKey: String?
    public var joints: [JointAxisSpec]?
    public var modes: [ModeOptionSpec]?
    public var model3D: Model3DType?

    public init(
        id: String,
        type: WidgetType,
        title: String,
        subtitle: String? = nil,
        icon: String? = nil,
        span: Int? = nil,
        action: String? = nil,
        target: String? = nil,
        payloadHex: String? = nil,
        payloadUtf8: String? = nil,
        bindKey: String? = nil,
        unit: String? = nil,
        precision: Int? = nil,
        trueLabel: String? = nil,
        falseLabel: String? = nil,
        min: Double? = nil,
        max: Double? = nil,
        step: Double? = nil,
        defaultValue: Double? = nil,
        style: ButtonStyleKind? = nil,
        placeholder: String? = nil,
        inputMode: InputSendMode? = nil,
        channels: [ChartChannel]? = nil,
        maxPoints: Int? = nil,
        maxLines: Int? = nil,
        xLabel: String? = nil,
        yLabel: String? = nil,
        autoCenterX: Bool? = nil,
        autoCenterY: Bool? = nil,
        pitchKey: String? = nil,
        rollKey: String? = nil,
        yawKey: String? = nil,
        altitudeKey: String? = nil,
        joints: [JointAxisSpec]? = nil,
        modes: [ModeOptionSpec]? = nil,
        model3D: Model3DType? = nil
    ) {
        self.id = id
        self.type = type
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.span = span
        self.action = action
        self.target = target
        self.payloadHex = payloadHex
        self.payloadUtf8 = payloadUtf8
        self.bindKey = bindKey
        self.unit = unit
        self.precision = precision
        self.trueLabel = trueLabel
        self.falseLabel = falseLabel
        self.min = min
        self.max = max
        self.step = step
        self.defaultValue = defaultValue
        self.style = style
        self.placeholder = placeholder
        self.inputMode = inputMode
        self.channels = channels
        self.maxPoints = maxPoints
        self.maxLines = maxLines
        self.xLabel = xLabel
        self.yLabel = yLabel
        self.autoCenterX = autoCenterX
        self.autoCenterY = autoCenterY
        self.pitchKey = pitchKey
        self.rollKey = rollKey
        self.yawKey = yawKey
        self.altitudeKey = altitudeKey
        self.joints = joints
        self.modes = modes
        self.model3D = model3D
    }
}

public struct DashboardPage: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var icon: String?
    public var widgets: [WidgetSpec]

    public init(id: String, title: String, icon: String? = nil, widgets: [WidgetSpec]) {
        self.id = id
        self.title = title
        self.icon = icon
        self.widgets = widgets
    }
}

public struct ProfileManifest: Codable, Equatable, Identifiable, Sendable {
    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var version: String
    public var category: String?
    public var model3D: Model3DType?
    /// Optional declarative universal kinematic tree for arbitrary custom 3D robots/vehicles
    public var customRig: CustomRigSpec?
    public var description: String?
    public var runtime: ScriptRuntimeKind
    public var deviceFilter: DeviceFilter?
    public var gatt: [String: GATTEndpoint]
    public var pages: [DashboardPage]

    public init(
        schemaVersion: Int = 1,
        id: String,
        name: String,
        version: String = "1.0.0",
        category: String? = nil,
        model3D: Model3DType? = nil,
        customRig: CustomRigSpec? = nil,
        description: String? = nil,
        runtime: ScriptRuntimeKind = .lua,
        deviceFilter: DeviceFilter? = nil,
        gatt: [String: GATTEndpoint] = [:],
        pages: [DashboardPage]
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.version = version
        self.category = category
        self.model3D = model3D
        self.customRig = customRig
        self.description = description
        self.runtime = runtime
        self.deviceFilter = deviceFilter
        self.gatt = gatt
        self.pages = pages
    }

    /// Aggregates all joint axis definitions across pages so the 3D digital twin viewport
    /// can synchronize and lock every articulated joint automatically.
    public func allJointSpecs() -> [JointAxisSpec] {
        var seen = Set<String>()
        var specs: [JointAxisSpec] = []
        for p in pages {
            for w in p.widgets where w.type == .jointGroup {
                for j in (w.joints ?? []) where seen.insert(j.id).inserted {
                    specs.append(j)
                }
            }
        }
        return specs
    }

    public func primaryJointActionAndTarget() -> (action: String, target: String) {
        for p in pages {
            for w in p.widgets where w.type == .jointGroup {
                return (w.action ?? "set_joint", w.target ?? "tx")
            }
        }
        return ("set_joint", "tx")
    }
}

public enum ManifestValidationError: LocalizedError, Equatable {
    case unsupportedSchemaVersion(Int)
    case emptyField(String)
    case emptyPages
    case duplicatePageID(String)
    case duplicateWidgetID(String)
    case invalidSliderRange(String)
    case missingChartChannels(String)
    case unknownGATTTarget(widgetID: String, target: String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let v):
            return "不支持的 schemaVersion: \(v)（当前仅支持 1）"
        case .emptyField(let name):
            return "清单必填字段缺失或为空: \(name)"
        case .emptyPages:
            return "清单至少需要包含一个页面 (pages)"
        case .duplicatePageID(let id):
            return "存在重复的页面 ID: \(id)"
        case .duplicateWidgetID(let id):
            return "存在重复的组件 ID: \(id)"
        case .invalidSliderRange(let id):
            return "滑块组件 \(id) 的 min 必须小于 max"
        case .missingChartChannels(let id):
            return "波形图组件 \(id) 至少需要配置一个通道 (channels)"
        case .unknownGATTTarget(let widgetID, let target):
            return "组件 \(widgetID) 引用了未定义的 GATT 端点别名: \(target)"
        }
    }
}

public enum ManifestValidator {
    public static func validate(_ manifest: ProfileManifest) throws {
        guard manifest.schemaVersion == 1 else {
            throw ManifestValidationError.unsupportedSchemaVersion(manifest.schemaVersion)
        }
        guard !manifest.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManifestValidationError.emptyField("id")
        }
        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManifestValidationError.emptyField("name")
        }
        guard !manifest.pages.isEmpty else {
            throw ManifestValidationError.emptyPages
        }

        var seenPages = Set<String>()
        var seenWidgets = Set<String>()

        for page in manifest.pages {
            if !seenPages.insert(page.id).inserted {
                throw ManifestValidationError.duplicatePageID(page.id)
            }
            for widget in page.widgets {
                if !seenWidgets.insert(widget.id).inserted {
                    throw ManifestValidationError.duplicateWidgetID(widget.id)
                }
                for joint in widget.joints ?? [] {
                    guard abs(joint.min) <= 1_000_000, abs(joint.max) <= 1_000_000, joint.min <= joint.max,
                          (joint.step ?? 1) >= 1e-9 else {
                        throw ManifestValidationError.invalidSliderRange(joint.id)
                    }
                }
                if widget.type == .slider {
                    let lo = widget.min ?? 0
                    let hi = widget.max ?? 100
                    if lo >= hi {
                        throw ManifestValidationError.invalidSliderRange(widget.id)
                    }
                }
                if widget.type == .chart {
                    if (widget.channels ?? []).isEmpty {
                        throw ManifestValidationError.missingChartChannels(widget.id)
                    }
                }
                if let target = widget.target, !target.isEmpty, manifest.gatt[target] == nil {
                    throw ManifestValidationError.unknownGATTTarget(widgetID: widget.id, target: target)
                }
            }
        }
    }
}
