import SceneKit
import simd
import UIKit

public enum GizmoReferenceFrame: String, CaseIterable, Identifiable, Sendable {
    case world = "World"
    case local = "Local"

    public var id: String { rawValue }

    public var localizedLabel: String {
        switch self {
        case .world: return L10n.bi("世界系", "World")
        case .local: return L10n.bi("末端系", "Local")
        }
    }
}

public enum GizmoHandle: String, CaseIterable, Equatable, Sendable {
    case translateX = "tx"
    case translateY = "ty"
    case translateZ = "tz"
    case rotateX = "rx"
    case rotateY = "ry"
    case rotateZ = "rz"
    case freeDrag = "center"

    public var isTranslation: Bool {
        switch self {
        case .translateX, .translateY, .translateZ, .freeDrag: return true
        case .rotateX, .rotateY, .rotateZ: return false
        }
    }

    public var isRotation: Bool {
        switch self {
        case .rotateX, .rotateY, .rotateZ: return true
        default: return false
        }
    }

    /// Unit axis vector in the gizmo's own coordinate frame.
    public var localAxis: SIMD3<Float> {
        switch self {
        case .translateX, .rotateX: return SIMD3<Float>(1, 0, 0)
        case .translateY, .rotateY: return SIMD3<Float>(0, 1, 0)
        case .translateZ, .rotateZ: return SIMD3<Float>(0, 0, 1)
        case .freeDrag: return SIMD3<Float>(0, 1, 0)
        }
    }

    public static func from(node: SCNNode?) -> GizmoHandle? {
        var cur = node
        while let n = cur {
            if let name = n.name, name.hasPrefix("gizmo:") {
                let raw = String(name.dropFirst("gizmo:".count))
                return GizmoHandle(rawValue: raw)
            }
            cur = n.parent
        }
        return nil
    }
}

/// RViz / MoveIt-style 3D Interactive Marker Gizmo rendered at the robot end-effector.
/// Provides RGB X/Y/Z translation arrows, RGB Roll/Pitch/Yaw orientation rings,
/// a center free-drag sphere, and exact 3D camera-ray constrained drag math.
public final class InteractiveMarkerGizmo {
    public let rootNode: SCNNode
    public private(set) var referenceFrame: GizmoReferenceFrame = .world
    public private(set) var activeHandle: GizmoHandle?

    private var visualNodesByHandle: [GizmoHandle: [SCNNode]] = [:]
    private var baseMaterials: [GizmoHandle: SCNMaterial] = [:]
    private var highlightMaterial: SCNMaterial

    private let shaftLength: CGFloat
    private let ringRadius: CGFloat

    public init(shaftLength: CGFloat = 0.22, ringRadius: CGFloat = 0.145) {
        self.shaftLength = shaftLength
        self.ringRadius = ringRadius
        self.rootNode = SCNNode()
        self.rootNode.name = "gizmo:root"
        self.rootNode.isHidden = true
        self.highlightMaterial = Self.makeUnlitMaterial(
            color: UIColor(red: 1.0, green: 0.88, blue: 0.18, alpha: 1.0),
            emission: UIColor(red: 0.95, green: 0.72, blue: 0.08, alpha: 1.0)
        )
        buildGeometry()
    }

    private static func makeUnlitMaterial(color: UIColor, emission: UIColor? = nil, alpha: CGFloat = 0.96) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color.withAlphaComponent(alpha)
        if let emission {
            m.emission.contents = emission
        }
        m.isDoubleSided = true
        m.readsFromDepthBuffer = false // Render crisp over robot body like RViz interactive markers
        m.writesToDepthBuffer = false
        return m
    }

    private static func makeHitHelperMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.transparency = 0.015
        m.readsFromDepthBuffer = false
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        return m
    }

    private func buildGeometry() {
        let red = UIColor(red: 0.98, green: 0.26, blue: 0.26, alpha: 1.0)
        let green = UIColor(red: 0.22, green: 0.88, blue: 0.36, alpha: 1.0)
        let blue = UIColor(red: 0.22, green: 0.56, blue: 1.0, alpha: 1.0)
        let centerColor = UIColor(red: 0.92, green: 0.96, blue: 1.0, alpha: 0.92)

        buildArrow(handle: .translateX, color: red, euler: SCNVector3(0, 0, -Float.pi / 2))
        buildArrow(handle: .translateY, color: green, euler: SCNVector3(0, 0, 0))
        buildArrow(handle: .translateZ, color: blue, euler: SCNVector3(Float.pi / 2, 0, 0))

        // SCNTorus lies in the X-Z plane with normal along +Y by default
        buildRing(handle: .rotateX, color: red, euler: SCNVector3(0, 0, Float.pi / 2))
        buildRing(handle: .rotateY, color: green, euler: SCNVector3(0, 0, 0))
        buildRing(handle: .rotateZ, color: blue, euler: SCNVector3(Float.pi / 2, 0, 0))

        let sphere = SCNSphere(radius: max(0.016, shaftLength * 0.095))
        let mat = Self.makeUnlitMaterial(color: centerColor, alpha: 0.85)
        sphere.materials = [mat]
        let centerNode = SCNNode(geometry: sphere)
        centerNode.name = "gizmo:\(GizmoHandle.freeDrag.rawValue)"
        centerNode.renderingOrder = 220
        rootNode.addChildNode(centerNode)
        baseMaterials[.freeDrag] = mat
        visualNodesByHandle[.freeDrag] = [centerNode]
    }

    private func buildArrow(handle: GizmoHandle, color: UIColor, euler: SCNVector3) {
        let holder = SCNNode()
        holder.name = "gizmo:\(handle.rawValue)"
        holder.eulerAngles = euler

        let mat = Self.makeUnlitMaterial(color: color)
        baseMaterials[handle] = mat

        let shaftRadius = max(0.0045, shaftLength * 0.025)
        let shaft = SCNCylinder(radius: shaftRadius, height: shaftLength)
        shaft.materials = [mat]
        let shaftNode = SCNNode(geometry: shaft)
        shaftNode.position = SCNVector3(0, Float(shaftLength * 0.5), 0)
        shaftNode.name = "gizmo:\(handle.rawValue)"
        shaftNode.renderingOrder = 200
        holder.addChildNode(shaftNode)

        let coneHeight = max(0.036, shaftLength * 0.22)
        let cone = SCNCone(topRadius: 0.0, bottomRadius: shaftRadius * 2.9, height: coneHeight)
        cone.materials = [mat]
        let coneNode = SCNNode(geometry: cone)
        coneNode.position = SCNVector3(0, Float(shaftLength + coneHeight * 0.45), 0)
        coneNode.name = "gizmo:\(handle.rawValue)"
        coneNode.renderingOrder = 205
        holder.addChildNode(coneNode)

        // Generous invisible touch target cylinder for effortless finger dragging on iPhone
        let hitCyl = SCNCylinder(radius: max(0.022, shaftLength * 0.11), height: shaftLength + coneHeight)
        hitCyl.materials = [Self.makeHitHelperMaterial()]
        let hitNode = SCNNode(geometry: hitCyl)
        hitNode.position = SCNVector3(0, Float((shaftLength + coneHeight) * 0.5), 0)
        hitNode.name = "gizmo:\(handle.rawValue)"
        hitNode.renderingOrder = 230
        holder.addChildNode(hitNode)

        rootNode.addChildNode(holder)
        visualNodesByHandle[handle] = [shaftNode, coneNode]
    }

    private func buildRing(handle: GizmoHandle, color: UIColor, euler: SCNVector3) {
        let holder = SCNNode()
        holder.name = "gizmo:\(handle.rawValue)"
        holder.eulerAngles = euler

        let mat = Self.makeUnlitMaterial(color: color, alpha: 0.88)
        baseMaterials[handle] = mat

        let pipe = max(0.0042, ringRadius * 0.034)
        let torus = SCNTorus(ringRadius: ringRadius, pipeRadius: pipe)
        torus.ringSegmentCount = 48
        torus.pipeSegmentCount = 12
        torus.materials = [mat]
        let ringNode = SCNNode(geometry: torus)
        ringNode.name = "gizmo:\(handle.rawValue)"
        ringNode.renderingOrder = 195
        holder.addChildNode(ringNode)

        // Slightly thicker invisible touch target torus for comfortable rotation ring selection
        let hitTorus = SCNTorus(ringRadius: ringRadius, pipeRadius: max(0.018, ringRadius * 0.12))
        hitTorus.ringSegmentCount = 32
        hitTorus.pipeSegmentCount = 8
        hitTorus.materials = [Self.makeHitHelperMaterial()]
        let hitNode = SCNNode(geometry: hitTorus)
        hitNode.name = "gizmo:\(handle.rawValue)"
        hitNode.renderingOrder = 228
        holder.addChildNode(hitNode)

        rootNode.addChildNode(holder)
        visualNodesByHandle[handle] = [ringNode]
    }

    // MARK: - Presentation & Highlight

    public func update(
        visible: Bool,
        pose: KinematicPose,
        frame: GizmoReferenceFrame,
        scaleFactor: Float = 1.0
    ) {
        rootNode.isHidden = !visible
        referenceFrame = frame
        guard visible else { return }

        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.0
        rootNode.simdPosition = pose.position
        rootNode.simdOrientation = (frame == .local)
            ? pose.orientation
            : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        let s = max(0.5, min(2.2, scaleFactor))
        rootNode.simdScale = SIMD3<Float>(repeating: s)
        SCNTransaction.commit()
    }

    public func setHighlighted(_ handle: GizmoHandle?) {
        activeHandle = handle
        for (h, nodes) in visualNodesByHandle {
            let mat = (h == handle) ? highlightMaterial : (baseMaterials[h] ?? highlightMaterial)
            for n in nodes {
                n.geometry?.firstMaterial = mat
            }
        }
    }

    /// Resolves a gizmo handle's unit axis in world space given the active reference frame.
    public func worldAxis(for handle: GizmoHandle, endEffectorOrientation: simd_quatf) -> SIMD3<Float> {
        let local = handle.localAxis
        if referenceFrame == .local {
            return simd_normalize(endEffectorOrientation.act(local))
        }
        return local
    }

    // MARK: - Exact 3D Camera-Ray Constrained Drag Math

    /// Computes a world-space camera ray `(origin, unitDirection)` through a 2D view touch point.
    public static func cameraRay(at point: CGPoint, in view: SCNView) -> (origin: SIMD3<Float>, direction: SIMD3<Float>)? {
        let near = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 0.0))
        let far = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 1.0))
        let p0 = SIMD3<Float>(near.x, near.y, near.z)
        let p1 = SIMD3<Float>(far.x, far.y, far.z)
        let diff = p1 - p0
        let len = simd_length(diff)
        guard len > 1e-6 else { return nil }
        return (p0, diff / len)
    }

    /// Returns signed coordinate `t` along axis line `(axisOrigin, unitAxis)` closest to camera ray `(rayOrigin, rayDir)`.
    public static func projectRayOntoAxis(
        rayOrigin: SIMD3<Float>,
        rayDir: SIMD3<Float>,
        axisOrigin: SIMD3<Float>,
        unitAxis: SIMD3<Float>
    ) -> Float? {
        let w0 = rayOrigin - axisOrigin
        let b = simd_dot(rayDir, unitAxis)
        let d = simd_dot(rayDir, w0)
        let e = simd_dot(unitAxis, w0)
        let denom = 1.0 - b * b
        guard abs(denom) > 1e-4 else { return nil }
        return (e - b * d) / denom
    }

    /// Intersects camera ray with plane `(planeOrigin, unitNormal)`.
    public static func intersectRayWithPlane(
        rayOrigin: SIMD3<Float>,
        rayDir: SIMD3<Float>,
        planeOrigin: SIMD3<Float>,
        unitNormal: SIMD3<Float>
    ) -> SIMD3<Float>? {
        let denom = simd_dot(rayDir, unitNormal)
        guard abs(denom) > 1e-4 else { return nil }
        let s = simd_dot(planeOrigin - rayOrigin, unitNormal) / denom
        guard s >= 0 else { return nil }
        return rayOrigin + s * rayDir
    }

    /// Signed rotation angle (radians) around `unitNormal` from `startPoint` to `currentPoint` on the plane centered at `origin`.
    public static func signedRingAngle(
        origin: SIMD3<Float>,
        unitNormal: SIMD3<Float>,
        startPoint: SIMD3<Float>,
        currentPoint: SIMD3<Float>
    ) -> Float? {
        let v0 = startPoint - origin
        let v1 = currentPoint - origin
        let l0 = simd_length(v0)
        let l1 = simd_length(v1)
        guard l0 > 1e-4, l1 > 1e-4 else { return nil }
        let n0 = v0 / l0
        let n1 = v1 / l1
        let cosA = max(-1.0 as Float, min(1.0 as Float, simd_dot(n0, n1)))
        let sinA = simd_dot(unitNormal, simd_cross(n0, n1))
        return atan2(sinA, cosA)
    }
}
