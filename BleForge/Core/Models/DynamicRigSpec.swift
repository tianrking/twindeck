import Foundation
import simd

public enum DynamicJointKind: String, Codable, Equatable, Sendable {
    case revolute
    case continuous
    case prismatic
    case fixed
}

public enum DynamicNodeRole: String, Codable, Equatable, Sendable {
    case body
    case rotor
    case wheel
    case tiltPod = "tilt_pod"
    case gripperLeft = "gripper_left"
    case gripperRight = "gripper_right"
}

public enum DynamicGeometryType: String, Codable, Equatable, Sendable {
    case mesh
    case box
    case cylinder
    case sphere
}

public struct DynamicPose3D: Codable, Equatable, Sendable {
    /// Position in meters [x, y, z]
    public var xyz: [Double]
    /// Roll, Pitch, Yaw in radians [r, p, y] (URDF intrinsic XYZ / extrinsic ZYX convention)
    public var rpy: [Double]

    public init(xyz: [Double] = [0, 0, 0], rpy: [Double] = [0, 0, 0]) {
        self.xyz = xyz
        self.rpy = rpy
    }

    public var simdPosition: SIMD3<Float> {
        SIMD3<Float>(
            Float(xyz.count > 0 ? xyz[0] : 0),
            Float(xyz.count > 1 ? xyz[1] : 0),
            Float(xyz.count > 2 ? xyz[2] : 0)
        )
    }

    /// Standard URDF orientation: Rz(yaw) * Ry(pitch) * Rx(roll)
    public var simdOrientation: simd_quatf {
        let r = Float(rpy.count > 0 ? rpy[0] : 0)
        let p = Float(rpy.count > 1 ? rpy[1] : 0)
        let y = Float(rpy.count > 2 ? rpy[2] : 0)
        let qx = simd_quatf(angle: r, axis: SIMD3<Float>(1, 0, 0))
        let qy = simd_quatf(angle: p, axis: SIMD3<Float>(0, 1, 0))
        let qz = simd_quatf(angle: y, axis: SIMD3<Float>(0, 0, 1))
        return simd_normalize(qz * qy * qx)
    }
}

public struct DynamicVisualSpec: Codable, Equatable, Sendable {
    public var type: DynamicGeometryType
    /// Filename or bundled mesh name when type == .mesh (e.g. "base.stl" or "package://my_bot/meshes/arm.stl")
    public var mesh: String?
    /// Box dimensions [x, y, z] in meters
    public var size: [Double]?
    /// Cylinder/Sphere radius in meters
    public var radius: Double?
    /// Cylinder length in meters
    public var length: Double?
    /// Mesh scale [sx, sy, sz]
    public var scale: [Double]?
    public var origin: DynamicPose3D?
    public var colorHex: String?
    public var metalness: Double?
    public var roughness: Double?
    public var role: DynamicNodeRole?

    public init(
        type: DynamicGeometryType,
        mesh: String? = nil,
        size: [Double]? = nil,
        radius: Double? = nil,
        length: Double? = nil,
        scale: [Double]? = nil,
        origin: DynamicPose3D? = nil,
        colorHex: String? = nil,
        metalness: Double? = nil,
        roughness: Double? = nil,
        role: DynamicNodeRole? = nil
    ) {
        self.type = type
        self.mesh = mesh
        self.size = size
        self.radius = radius
        self.length = length
        self.scale = scale
        self.origin = origin
        self.colorHex = colorHex
        self.metalness = metalness
        self.roughness = roughness
        self.role = role
    }
}

public struct DynamicInertialSpec: Codable, Equatable, Sendable {
    public var mass: Double
    public var origin: DynamicPose3D?
    public var ixx: Double
    public var iyy: Double
    public var izz: Double
    public var ixy: Double
    public var ixz: Double
    public var iyz: Double

    public init(
        mass: Double = 0,
        origin: DynamicPose3D? = nil,
        ixx: Double = 0,
        iyy: Double = 0,
        izz: Double = 0,
        ixy: Double = 0,
        ixz: Double = 0,
        iyz: Double = 0
    ) {
        self.mass = mass
        self.origin = origin
        self.ixx = ixx
        self.iyy = iyy
        self.izz = izz
        self.ixy = ixy
        self.ixz = ixz
        self.iyz = iyz
    }
}

public struct DynamicLinkSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String?
    public var visuals: [DynamicVisualSpec]
    public var collisions: [DynamicVisualSpec]?
    public var inertial: DynamicInertialSpec?

    public init(
        id: String,
        name: String? = nil,
        visuals: [DynamicVisualSpec] = [],
        collisions: [DynamicVisualSpec]? = nil,
        inertial: DynamicInertialSpec? = nil
    ) {
        self.id = id
        self.name = name
        self.visuals = visuals
        self.collisions = collisions
        self.inertial = inertial
    }
}

public struct DynamicJointSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String?
    public var type: DynamicJointKind
    public var parent: String
    public var child: String
    public var origin: DynamicPose3D?
    /// Rotation or translation axis [x, y, z]
    public var axis: [Double]?
    /// Lower limit (degrees for revolute/continuous, meters for prismatic)
    public var min: Double?
    /// Upper limit (degrees for revolute/continuous, meters for prismatic)
    public var max: Double?
    public var defaultValue: Double?
    public var unit: String?
    public var bindKey: String?
    public var role: DynamicNodeRole?

    public init(
        id: String,
        label: String? = nil,
        type: DynamicJointKind,
        parent: String,
        child: String,
        origin: DynamicPose3D? = nil,
        axis: [Double]? = [0, 0, 1],
        min: Double? = nil,
        max: Double? = nil,
        defaultValue: Double? = nil,
        unit: String? = nil,
        bindKey: String? = nil,
        role: DynamicNodeRole? = nil
    ) {
        self.id = id
        self.label = label
        self.type = type
        self.parent = parent
        self.child = child
        self.origin = origin
        self.axis = axis
        self.min = min
        self.max = max
        self.defaultValue = defaultValue
        self.unit = unit
        self.bindKey = bindKey
        self.role = role
    }

    public var simdAxis: SIMD3<Float> {
        let v = SIMD3<Float>(
            Float(axis?.count ?? 0 > 0 ? axis![0] : 0),
            Float(axis?.count ?? 0 > 1 ? axis![1] : 0),
            Float(axis?.count ?? 0 > 2 ? axis![2] : 1)
        )
        return simd_length_squared(v) > 1e-6 ? simd_normalize(v) : SIMD3<Float>(0, 0, 1)
    }

    public var isMovable: Bool {
        type != .fixed
    }
}

/// Declarative universal kinematic rig specification.
/// Can be authored directly as JSON inside `manifest.customRig` OR parsed automatically from standard ROS URDF XML.
public struct CustomRigSpec: Codable, Equatable, Sendable {
    public var name: String
    /// "z" (ROS / URDF default) or "y" (SceneKit native)
    public var upAxis: String?
    /// Enables 3D direct vehicle attitude/yaw/speed dragging and inline vehicle simulation panel
    public var vehicleControl: Bool?
    /// Optional explicit end-effector link ID for generic CCD IK
    public var ikTipLink: String?
    public var links: [DynamicLinkSpec]
    public var joints: [DynamicJointSpec]

    public init(
        name: String,
        upAxis: String? = "z",
        vehicleControl: Bool? = nil,
        ikTipLink: String? = nil,
        links: [DynamicLinkSpec],
        joints: [DynamicJointSpec]
    ) {
        self.name = name
        self.upAxis = upAxis
        self.vehicleControl = vehicleControl
        self.ikTipLink = ikTipLink
        self.links = links
        self.joints = joints
    }

    /// Validate before building recursive SceneKit, collision and solver trees.
    public func validateTree() throws {
        let ids = Set(links.map(\.id))
        guard !links.isEmpty, ids.count == links.count, !ids.contains(""), links.count <= 1024,
              Set(joints.map(\.id)).count == joints.count else {
            throw URDFParseError.malformedXML("Invalid or duplicate link/joint IDs")
        }
        func valid(_ values: [Double]?) -> Bool {
            values?.allSatisfy { $0.isFinite && abs($0) <= 1_000_000 } ?? true
        }
        var parents = [String: String]()
        for joint in joints {
            guard !joint.id.isEmpty, ids.contains(joint.parent), ids.contains(joint.child),
                  parents.updateValue(joint.parent, forKey: joint.child) == nil,
                  valid(joint.axis), valid(joint.origin?.xyz), valid(joint.origin?.rpy),
                  valid([joint.min, joint.max, joint.defaultValue].compactMap { $0 }),
                  (joint.min ?? -.infinity) <= (joint.max ?? .infinity) else {
                throw URDFParseError.malformedXML("Invalid joint \(joint.id)")
            }
        }
        for link in links {
            var cursor = link.id
            var depth = 0
            while let parent = parents[cursor] {
                depth += 1
                guard depth <= 128 else { throw URDFParseError.malformedXML("Cyclic or too deep: \(link.id)") }
                cursor = parent
            }
            for shape in link.visuals + (link.collisions ?? []) {
                guard valid(shape.origin?.xyz), valid(shape.origin?.rpy), valid(shape.size), valid(shape.scale),
                      valid([shape.radius, shape.length].compactMap { $0 }) else {
                    throw URDFParseError.malformedXML("Invalid geometry on \(link.id)")
                }
            }
        }
        guard ids.count == parents.count + 1, ikTipLink.map(ids.contains) ?? true else {
            throw URDFParseError.malformedXML("Disconnected robot or unknown tip")
        }
    }

    /// Root link = link that never appears as a joint child.
    public func rootLinkID() -> String? {
        let children = Set(joints.map(\.child))
        return links.first(where: { !children.contains($0.id) })?.id ?? links.first?.id
    }

    /// Returns all unique mesh filenames/paths referenced across all link visuals.
    public func referencedMeshPaths() -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for link in links {
            for vis in link.visuals where vis.type == .mesh {
                if let m = vis.mesh, !m.isEmpty, seen.insert(m).inserted {
                    result.append(m)
                }
            }
        }
        return result
    }

    /// Automatically converts every movable joint (excluding passive spinning rotors/wheels) into teach-pendant specs.
    public func autoJointAxisSpecs() -> [JointAxisSpec] {
        joints.compactMap { j in
            guard j.isMovable else { return nil }
            if j.role == .rotor || j.role == .wheel { return nil }
            let defaultMin: Double = (j.type == .prismatic) ? -0.15 : -180
            let defaultMax: Double = (j.type == .prismatic) ? 0.15 : 180
            let defaultUnit: String = (j.type == .prismatic) ? "m" : "°"
            return JointAxisSpec(
                id: j.id,
                label: j.label ?? j.id,
                min: j.min ?? defaultMin,
                max: j.max ?? defaultMax,
                defaultValue: max(j.min ?? defaultMin, min(j.max ?? defaultMax, j.defaultValue ?? 0)),
                unit: j.unit ?? defaultUnit,
                bindKey: j.bindKey ?? j.id
            )
        }
    }

    /// Finds the primary serial kinematic chain of movable joints from root to either `ikTipLink`
    /// or the deepest movable leaf link, enabling automatic multi-axis IK for any custom robot arm.
    public func primaryIKChain() -> (jointIDs: [String], tipLinkID: String?) {
        guard let root = rootLinkID() else { return ([], nil) }
        var outgoing: [String: [DynamicJointSpec]] = [:]
        for j in joints {
            outgoing[j.parent, default: []].append(j)
        }

        var bestChain: [String] = []
        var bestTip: String? = nil

        func dfs(linkID: String, chain: [String], visited: Set<String>) {
            guard !visited.contains(linkID) else { return }
            let nextVisited = visited.union([linkID])
            if let explicitTip = ikTipLink, linkID == explicitTip {
                bestChain = chain
                bestTip = linkID
                return
            }
            let children = outgoing[linkID] ?? []
            if children.isEmpty {
                if ikTipLink == nil && chain.count > bestChain.count {
                    bestChain = chain
                    bestTip = linkID
                }
                return
            }
            for j in children where !nextVisited.contains(j.child) {
                var next = chain
                if j.isMovable && j.role != .wheel && j.role != .rotor && j.role != .tiltPod {
                    next.append(j.id)
                }
                dfs(linkID: j.child, chain: next, visited: nextVisited)
            }
        }

        dfs(linkID: root, chain: [], visited: [])
        return (bestChain, bestTip)
    }
}

// MARK: - Standard ROS URDF XML Parser

public enum URDFParseError: LocalizedError {
    case invalidUTF8
    case malformedXML(String)
    case emptyRobot

    public var errorDescription: String? {
        switch self {
        case .invalidUTF8: return "URDF 文件不是有效的 UTF-8 文本"
        case .malformedXML(let msg): return "URDF XML 解析失败: \(msg)"
        case .emptyRobot: return "URDF 中未找到任何 <link> 定义"
        }
    }
}

public enum URDFParser {
    public static func parse(xmlString: String) throws -> CustomRigSpec {
        guard let data = xmlString.data(using: .utf8) else {
            throw URDFParseError.invalidUTF8
        }
        return try parse(data: data)
    }

    public static func parse(data: Data) throws -> CustomRigSpec {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw URDFParseError.malformedXML(parser.parserError?.localizedDescription ?? "Unknown XML error")
        }
        guard !delegate.links.isEmpty else {
            throw URDFParseError.emptyRobot
        }

        // Resolve named materials referenced inside links
        var resolvedLinks = delegate.links
        for i in 0..<resolvedLinks.count {
            for v in 0..<resolvedLinks[i].visuals.count {
                if resolvedLinks[i].visuals[v].colorHex == nil,
                   let matName = delegate.visualMaterialRefs["\(resolvedLinks[i].id)#\(v)"],
                   let hex = delegate.namedMaterialColors[matName] {
                    resolvedLinks[i].visuals[v].colorHex = hex
                }
            }
        }

        let hasVehicleHint = delegate.explicitVehicleControl ?? (
            delegate.joints.contains(where: { $0.role == .rotor || $0.role == .wheel })
            && !delegate.joints.contains(where: { $0.type == .revolute && $0.role == nil })
        )

        let rig = CustomRigSpec(
            name: delegate.robotName.isEmpty ? "Custom URDF Robot" : delegate.robotName,
            upAxis: "z",
            vehicleControl: hasVehicleHint,
            ikTipLink: delegate.explicitIKTip,
            links: resolvedLinks,
            joints: delegate.joints
        )
        try rig.validateTree()
        return rig
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var robotName = ""
        var explicitVehicleControl: Bool?
        var explicitIKTip: String?
        var links: [DynamicLinkSpec] = []
        var joints: [DynamicJointSpec] = []
        var namedMaterialColors: [String: String] = [:]
        var visualMaterialRefs: [String: String] = [:]

        private var elementStack: [String] = []
        private var currentLink: DynamicLinkSpec?
        private var currentVisual: DynamicVisualSpec?
        private var currentVisualOrigin: DynamicPose3D?
        private var currentVisualColor: String?
        private var currentVisualMaterialName: String?
        private var currentTopMaterialName: String?
        private var currentCollision: DynamicVisualSpec?
        private var currentCollisionOrigin: DynamicPose3D?
        private var currentInertial: DynamicInertialSpec?

        private var currentJoint: DynamicJointSpec?

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attrs: [String: String] = [:]
        ) {
            let parentElem = elementStack.last
            elementStack.append(elementName)

            switch elementName {
            case "robot":
                robotName = attrs["name"] ?? "URDF Robot"
                if let vc = attrs["vehicle_control"]?.lowercased() {
                    explicitVehicleControl = (vc == "true" || vc == "1")
                }
                if let tip = attrs["ik_tip"] {
                    explicitIKTip = tip
                }

            case "material":
                if parentElem == "robot" {
                    currentTopMaterialName = attrs["name"]
                } else if parentElem == "visual" {
                    currentVisualMaterialName = attrs["name"]
                }

            case "color":
                if let rgba = attrs["rgba"], let hex = Self.rgbaStringToHex(rgba) {
                    if elementStack.contains("visual") {
                        currentVisualColor = hex
                        if let name = currentVisualMaterialName {
                            namedMaterialColors[name] = hex
                        }
                    } else if let topMat = currentTopMaterialName {
                        namedMaterialColors[topMat] = hex
                    }
                }

            case "link":
                if let name = attrs["name"] {
                    currentLink = DynamicLinkSpec(id: name, name: name, visuals: [])
                }

            case "visual":
                if currentLink != nil {
                    currentVisual = nil
                    currentVisualOrigin = nil
                    currentVisualColor = nil
                    currentVisualMaterialName = nil
                }

            case "collision":
                if currentLink != nil {
                    currentCollision = nil
                    currentCollisionOrigin = nil
                }

            case "inertial":
                if currentLink != nil {
                    currentInertial = DynamicInertialSpec()
                }

            case "mass":
                if elementStack.contains("inertial"), let m = attrs["value"].flatMap(Double.init) {
                    currentInertial?.mass = m
                }

            case "inertia":
                if elementStack.contains("inertial") {
                    currentInertial?.ixx = attrs["ixx"].flatMap(Double.init) ?? 0
                    currentInertial?.iyy = attrs["iyy"].flatMap(Double.init) ?? 0
                    currentInertial?.izz = attrs["izz"].flatMap(Double.init) ?? 0
                    currentInertial?.ixy = attrs["ixy"].flatMap(Double.init) ?? 0
                    currentInertial?.ixz = attrs["ixz"].flatMap(Double.init) ?? 0
                    currentInertial?.iyz = attrs["iyz"].flatMap(Double.init) ?? 0
                }

            case "origin":
                let pose = DynamicPose3D(
                    xyz: Self.parseVector3(attrs["xyz"], defaultValue: [0, 0, 0]),
                    rpy: Self.parseVector3(attrs["rpy"], defaultValue: [0, 0, 0])
                )
                if elementStack.contains("visual") {
                    currentVisualOrigin = pose
                } else if elementStack.contains("collision") {
                    currentCollisionOrigin = pose
                } else if elementStack.contains("inertial") {
                    currentInertial?.origin = pose
                } else if currentJoint != nil {
                    currentJoint?.origin = pose
                }

            case "mesh":
                if let filename = attrs["filename"] {
                    let scale = attrs["scale"].map { Self.parseVector3($0, defaultValue: [1, 1, 1]) }
                    let spec = DynamicVisualSpec(type: .mesh, mesh: filename, scale: scale)
                    if elementStack.contains("visual") {
                        currentVisual = spec
                    } else if elementStack.contains("collision") {
                        currentCollision = spec
                    }
                }

            case "box":
                let size = Self.parseVector3(attrs["size"], defaultValue: [0.1, 0.1, 0.1])
                let spec = DynamicVisualSpec(type: .box, size: size)
                if elementStack.contains("visual") {
                    currentVisual = spec
                } else if elementStack.contains("collision") {
                    currentCollision = spec
                }

            case "cylinder":
                let r = Double(attrs["radius"] ?? "0.05") ?? 0.05
                let l = Double(attrs["length"] ?? "0.2") ?? 0.2
                let spec = DynamicVisualSpec(type: .cylinder, radius: r, length: l)
                if elementStack.contains("visual") {
                    currentVisual = spec
                } else if elementStack.contains("collision") {
                    currentCollision = spec
                }

            case "sphere":
                let r = Double(attrs["radius"] ?? "0.05") ?? 0.05
                let spec = DynamicVisualSpec(type: .sphere, radius: r)
                if elementStack.contains("visual") {
                    currentVisual = spec
                } else if elementStack.contains("collision") {
                    currentCollision = spec
                }

            case "joint":
                if let name = attrs["name"] {
                    let rawType = (attrs["type"] ?? "fixed").lowercased()
                    let kind = DynamicJointKind(rawValue: rawType) ?? .fixed
                    let lower = name.lowercased()
                    let inferredRole: DynamicNodeRole?
                    if let explicitRole = attrs["role"], let parsed = DynamicNodeRole(rawValue: explicitRole) {
                        inferredRole = parsed
                    } else if lower.contains("rotor") || lower.contains("prop") {
                        inferredRole = .rotor
                    } else if lower.contains("wheel") || lower.contains("tire") {
                        inferredRole = .wheel
                    } else if lower.contains("tilt_pod") || lower.contains("nacelle") {
                        inferredRole = .tiltPod
                    } else {
                        inferredRole = nil
                    }
                    currentJoint = DynamicJointSpec(
                        id: name,
                        label: attrs["label"] ?? name,
                        type: kind,
                        parent: "",
                        child: "",
                        origin: DynamicPose3D(),
                        axis: [1, 0, 0],
                        role: inferredRole
                    )
                }

            case "parent":
                if currentJoint != nil, let link = attrs["link"] {
                    currentJoint?.parent = link
                }

            case "child":
                if currentJoint != nil, let link = attrs["link"] {
                    currentJoint?.child = link
                }

            case "axis":
                if currentJoint != nil {
                    currentJoint?.axis = Self.parseVector3(attrs["xyz"], defaultValue: [1, 0, 0])
                }

            case "limit":
                // Floating bases are anchored. Passive wheels and rotors often use
                // sentinel limits of ±1e6 rad which are not teachable ranges.
                if var j = currentJoint, j.isMovable, j.type != .continuous,
                   j.role != .wheel, j.role != .rotor {
                    let lo = attrs["lower"].flatMap(Double.init)
                    let hi = attrs["upper"].flatMap(Double.init)
                    if j.type == .prismatic {
                        j.min = lo ?? -0.15
                        j.max = hi ?? 0.15
                        j.unit = "m"
                    } else {
                        // URDF revolute limits are in radians -> convert to degrees for UI teach-pendant
                        j.min = (lo ?? -.pi) * 180.0 / .pi
                        j.max = (hi ?? .pi) * 180.0 / .pi
                        j.unit = "°"
                    }
                    currentJoint = j
                }

            default:
                break
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            defer {
                if !elementStack.isEmpty { elementStack.removeLast() }
            }

            switch elementName {
            case "visual":
                if var link = currentLink, var vis = currentVisual {
                    vis.origin = currentVisualOrigin
                    vis.colorHex = currentVisualColor
                    let idx = link.visuals.count
                    if vis.colorHex == nil, let matName = currentVisualMaterialName {
                        visualMaterialRefs["\(link.id)#\(idx)"] = matName
                    }
                    link.visuals.append(vis)
                    currentLink = link
                }
                currentVisual = nil
                currentVisualOrigin = nil
                currentVisualColor = nil
                currentVisualMaterialName = nil

            case "collision":
                if var link = currentLink, var col = currentCollision {
                    col.origin = currentCollisionOrigin
                    var list = link.collisions ?? []
                    list.append(col)
                    link.collisions = list
                    currentLink = link
                }
                currentCollision = nil
                currentCollisionOrigin = nil

            case "inertial":
                if var link = currentLink, let inr = currentInertial {
                    link.inertial = inr
                    currentLink = link
                }
                currentInertial = nil

            case "link":
                if let link = currentLink {
                    links.append(link)
                }
                currentLink = nil

            case "joint":
                if let joint = currentJoint, !joint.parent.isEmpty, !joint.child.isEmpty {
                    joints.append(joint)
                }
                currentJoint = nil

            case "material":
                if elementStack.count == 2 { // <robot><material>
                    currentTopMaterialName = nil
                }

            default:
                break
            }
        }

        private static func parseVector3(_ text: String?, defaultValue: [Double]) -> [Double] {
            guard let text else { return defaultValue }
            let nums = text.split(whereSeparator: { $0.isWhitespace }).compactMap { Double($0) }
            guard nums.count >= 3 else { return defaultValue }
            return Array(nums.prefix(3))
        }

        private static func rgbaStringToHex(_ text: String) -> String? {
            let nums = text.split(whereSeparator: { $0.isWhitespace }).compactMap { Double($0) }
            guard nums.count >= 3, nums.prefix(3).allSatisfy(\.isFinite) else { return nil }
            let r = Int(max(0, min(1, nums[0])) * 255.0)
            let g = Int(max(0, min(1, nums[1])) * 255.0)
            let b = Int(max(0, min(1, nums[2])) * 255.0)
            return String(format: "#%02X%02X%02X", r, g, b)
        }
    }
}
