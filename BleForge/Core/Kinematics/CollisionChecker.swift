import Foundation
import simd

/// Capsule collision primitive attached to a robot link in that link's local frame.
public struct CapsulePrimitive: Equatable, Sendable {
    public let linkID: String
    public let localStart: SIMD3<Float>
    public let localEnd: SIMD3<Float>
    public let radius: Float

    public init(linkID: String, localStart: SIMD3<Float>, localEnd: SIMD3<Float>, radius: Float) {
        self.linkID = linkID
        self.localStart = localStart
        self.localEnd = localEnd
        self.radius = max(0.005, radius)
    }
}

/// Sphere collision primitive attached to a robot link in that link's local frame.
public struct SpherePrimitive: Equatable, Sendable {
    public let linkID: String
    public let localCenter: SIMD3<Float>
    public let radius: Float

    public init(linkID: String, localCenter: SIMD3<Float> = .zero, radius: Float) {
        self.linkID = linkID
        self.localCenter = localCenter
        self.radius = max(0.005, radius)
    }

    public func asCapsule() -> CapsulePrimitive {
        CapsulePrimitive(linkID: linkID, localStart: localCenter, localEnd: localCenter, radius: radius)
    }
}

/// World-space transformed capsule ready for real-time intersection testing.
public struct WorldCapsule: Equatable, Sendable {
    public let linkID: String
    public let start: SIMD3<Float>
    public let end: SIMD3<Float>
    public let radius: Float

    public init(linkID: String, start: SIMD3<Float>, end: SIMD3<Float>, radius: Float) {
        self.linkID = linkID
        self.start = start
        self.end = end
        self.radius = max(0.005, radius)
    }
}

public struct LinkPairKey: Hashable, Sendable {
    public let a: String
    public let b: String

    public init(_ link1: String, _ link2: String) {
        if link1 <= link2 {
            self.a = link1
            self.b = link2
        } else {
            self.a = link2
            self.b = link1
        }
    }
}

public struct CollisionPair: Identifiable, Equatable, Sendable {
    public var id: String { "\(linkA)<->\(linkB)" }
    public let linkA: String
    public let linkB: String
    public let penetrationDepth: Float
    public let contactPoint: SIMD3<Float>
    public let isFloorCollision: Bool

    public init(
        linkA: String,
        linkB: String,
        penetrationDepth: Float,
        contactPoint: SIMD3<Float>,
        isFloorCollision: Bool
    ) {
        self.linkA = linkA
        self.linkB = linkB
        self.penetrationDepth = penetrationDepth
        self.contactPoint = contactPoint
        self.isFloorCollision = isFloorCollision
    }
}

public struct CollisionReport: Equatable, Sendable {
    public static let floorLinkID = "__floor__"

    public let pairs: [CollisionPair]
    public let collidingLinks: Set<String>
    public var hasCollision: Bool { !pairs.isEmpty }
    public var maxPenetration: Float { pairs.map(\.penetrationDepth).max() ?? 0 }

    public init(pairs: [CollisionPair]) {
        self.pairs = pairs.sorted { $0.penetrationDepth > $1.penetrationDepth }
        var links = Set<String>()
        for p in pairs {
            if p.linkA != Self.floorLinkID { links.insert(p.linkA) }
            if p.linkB != Self.floorLinkID { links.insert(p.linkB) }
        }
        self.collidingLinks = links
    }

    public static let clear = CollisionReport(pairs: [])
}

/// Real-time capsule/sphere self-collision and floor-plane collision checker.
/// Auto-generates collision primitives directly from URDF/`CustomRigSpec` links or built-in arm rigs.
public enum CollisionChecker {
    // MARK: - Exact Segment-to-Segment Distance (Ericson, Real-Time Collision Detection §5.1.9)

    /// Returns `(distance, closestPointOnA, closestPointOnB)` between segments `p1-q1` and `p2-q2`.
    public static func closestPointsBetweenSegments(
        p1: SIMD3<Float>, q1: SIMD3<Float>,
        p2: SIMD3<Float>, q2: SIMD3<Float>
    ) -> (distance: Float, c1: SIMD3<Float>, c2: SIMD3<Float>) {
        let eps: Float = 1e-6
        let d1 = q1 - p1
        let d2 = q2 - p2
        let r = p1 - p2
        let a = simd_dot(d1, d1)
        let e = simd_dot(d2, d2)
        let f = simd_dot(d2, r)

        var s: Float = 0
        var t: Float = 0

        if a <= eps && e <= eps {
            return (simd_distance(p1, p2), p1, p2)
        }
        if a <= eps {
            s = 0
            t = max(0, min(1, f / e))
        } else {
            let c = simd_dot(d1, r)
            if e <= eps {
                t = 0
                s = max(0, min(1, -c / a))
            } else {
                let b = simd_dot(d1, d2)
                let denom = a * e - b * b
                if denom != 0 {
                    s = max(0, min(1, (b * f - c * e) / denom))
                } else {
                    s = 0
                }
                t = (b * s + f) / e
                if t < 0 {
                    t = 0
                    s = max(0, min(1, -c / a))
                } else if t > 1 {
                    t = 1
                    s = max(0, min(1, (b - c) / a))
                }
            }
        }

        let c1 = p1 + d1 * s
        let c2 = p2 + d2 * t
        return (simd_distance(c1, c2), c1, c2)
    }

    // MARK: - World-Space Collision Testing

    public static func checkWorldCapsules(
        _ capsules: [WorldCapsule],
        floorY: Float? = 0.0,
        ignoredPairs: Set<LinkPairKey> = [],
        floorIgnoredLinks: Set<String> = []
    ) -> CollisionReport {
        var pairs: [CollisionPair] = []

        // 1. Self-collision checks (capsule vs capsule)
        if capsules.count >= 2 {
            for i in 0..<(capsules.count - 1) {
                let a = capsules[i]
                for j in (i + 1)..<capsules.count {
                    let b = capsules[j]
                    if a.linkID == b.linkID { continue }
                    if ignoredPairs.contains(LinkPairKey(a.linkID, b.linkID)) { continue }

                    let res = closestPointsBetweenSegments(p1: a.start, q1: a.end, p2: b.start, q2: b.end)
                    let minAllowed = a.radius + b.radius
                    let penetration = minAllowed - res.distance
                    if penetration > 0 {
                        let contact = 0.5 * (res.c1 + res.c2)
                        pairs.append(CollisionPair(
                            linkA: a.linkID,
                            linkB: b.linkID,
                            penetrationDepth: penetration,
                            contactPoint: contact,
                            isFloorCollision: false
                        ))
                    }
                }
            }
        }

        // 2. Floor-plane collision check (y >= floorY)
        if let floorY {
            for cap in capsules where !floorIgnoredLinks.contains(cap.linkID) {
                let minEndY = min(cap.start.y, cap.end.y)
                let lowestPointY = minEndY - cap.radius
                let penetration = floorY - lowestPointY
                if penetration > 0 {
                    let lowPt = cap.start.y <= cap.end.y ? cap.start : cap.end
                    pairs.append(CollisionPair(
                        linkA: cap.linkID,
                        linkB: CollisionReport.floorLinkID,
                        penetrationDepth: penetration,
                        contactPoint: SIMD3<Float>(lowPt.x, floorY, lowPt.z),
                        isFloorCollision: true
                    ))
                }
            }
        }

        return CollisionReport(pairs: pairs)
    }

    // MARK: - Auto-Generation of Collision Primitives from URDF / CustomRigSpec

    public struct RigCollisionModel: Sendable {
        public let primitivesByLink: [String: [CapsulePrimitive]]
        /// Parent-child and grandparent-skip pairs that naturally touch at joints.
        public let adjacentPairs: Set<LinkPairKey>
        /// Root link ID exempted from floor collision.
        public let rootLinkID: String?
    }

    /// Auto-generates capsule/sphere collision primitives from any `CustomRigSpec` or parsed URDF.
    public static func generatePrimitives(from rig: CustomRigSpec) -> RigCollisionModel {
        var primitives: [String: [CapsulePrimitive]] = [:]
        var outgoing: [String: [DynamicJointSpec]] = [:]
        var adjacent = Set<LinkPairKey>()

        for j in rig.joints {
            outgoing[j.parent, default: []].append(j)
            adjacent.insert(LinkPairKey(j.parent, j.child))
        }

        // Also ignore links sharing a common parent (e.g. sibling gripper fingers / dual wheels)
        for (_, children) in outgoing where children.count > 1 {
            for i in 0..<(children.count - 1) {
                for k in (i + 1)..<children.count {
                    adjacent.insert(LinkPairKey(children[i].child, children[k].child))
                }
            }
        }

        for link in rig.links {
            var caps: [CapsulePrimitive] = []
            for vis in (link.collisions?.isEmpty == false ? link.collisions ?? [] : link.visuals) {
                let originPos = vis.origin?.simdPosition ?? .zero
                let originRot = vis.origin?.simdOrientation ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

                switch vis.type {
                case .cylinder:
                    let r = Float(max(0.01, vis.radius ?? 0.035))
                    let len = Float(max(0.02, vis.length ?? 0.16))
                    let halfZ = SIMD3<Float>(0, 0, len * 0.5)
                    let p0 = originPos + originRot.act(-halfZ)
                    let p1 = originPos + originRot.act(halfZ)
                    caps.append(CapsulePrimitive(linkID: link.id, localStart: p0, localEnd: p1, radius: r))

                case .sphere:
                    let r = Float(max(0.01, vis.radius ?? 0.045))
                    caps.append(SpherePrimitive(linkID: link.id, localCenter: originPos, radius: r).asCapsule())

                case .box:
                    let s = vis.size ?? [0.1, 0.1, 0.1]
                    let sx = Float(s.count > 0 ? s[0] : 0.1)
                    let sy = Float(s.count > 1 ? s[1] : 0.1)
                    let sz = Float(s.count > 2 ? s[2] : 0.1)
                    // Align capsule along longest dimension of the box
                    let maxDim = max(sx, max(sy, sz))
                    let axis: SIMD3<Float>
                    let radius: Float
                    if sx >= sy && sx >= sz {
                        axis = SIMD3<Float>(sx * 0.5, 0, 0)
                        radius = 0.5 * max(sy, sz)
                    } else if sy >= sx && sy >= sz {
                        axis = SIMD3<Float>(0, sy * 0.5, 0)
                        radius = 0.5 * max(sx, sz)
                    } else {
                        axis = SIMD3<Float>(0, 0, sz * 0.5)
                        radius = 0.5 * max(sx, sy)
                    }
                    let shrink = max(0.0, 1.0 - radius / max(maxDim, 1e-4))
                    let halfAxis = axis * shrink
                    caps.append(CapsulePrimitive(
                        linkID: link.id,
                        localStart: originPos + originRot.act(-halfAxis),
                        localEnd: originPos + originRot.act(halfAxis),
                        radius: max(0.01, radius * 0.88)
                    ))

                case .mesh:
                    // Estimate capsule from child joint offsets if available, otherwise fallback sphere
                    let childOffsets = (outgoing[link.id] ?? []).map { ($0.origin ?? DynamicPose3D()).simdPosition }
                    if let farthest = childOffsets.max(by: { simd_length_squared($0) < simd_length_squared($1) }),
                       simd_length(farthest) > 0.04 {
                        let len = simd_length(farthest)
                        let estRadius = max(0.025, min(0.075, len * 0.14))
                        caps.append(CapsulePrimitive(linkID: link.id, localStart: .zero, localEnd: farthest, radius: estRadius))
                    } else {
                        let scale = Float(vis.scale?.prefix(3).map(abs).max() ?? 1)
                        caps.append(SpherePrimitive(linkID: link.id, localCenter: originPos, radius: max(0.03, 0.045 * scale)).asCapsule())
                    }
                }
            }

            if caps.isEmpty {
                // Ensure pure kinematic frame links with child joints still participate as structural capsules
                if let child = (outgoing[link.id] ?? []).first {
                    let end = (child.origin ?? DynamicPose3D()).simdPosition
                    if simd_length(end) > 0.04 {
                        caps.append(CapsulePrimitive(linkID: link.id, localStart: .zero, localEnd: end, radius: 0.035))
                    }
                }
            }

            if !caps.isEmpty {
                primitives[link.id] = caps
            }
        }

        // Ignore direct parent->grandchild pairs for short wrist segments to avoid false positives
        for j1 in rig.joints {
            for j2 in outgoing[j1.child] ?? [] {
                let len = simd_length((j2.origin ?? DynamicPose3D()).simdPosition)
                if len < 0.12 {
                    adjacent.insert(LinkPairKey(j1.parent, j2.child))
                }
            }
        }

        return RigCollisionModel(
            primitivesByLink: primitives,
            adjacentPairs: adjacent,
            rootLinkID: rig.rootLinkID()
        )
    }

    // MARK: - Built-in Arm Chain Collision Checking

    /// Checks self-collision and floor collision on a standard `KinematicJoint` arm chain.
    public static func checkArmChain(
        joints: [KinematicJoint],
        basePosition: SIMD3<Float> = SIMD3<Float>(0, 0.14, 0),
        baseOrientation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        linkRadii: [Float]? = nil,
        floorY: Float? = 0.0
    ) -> CollisionReport {
        var capsules: [WorldCapsule] = []
        var adjacent = Set<LinkPairKey>()
        var floorIgnored = Set<String>()

        var pos = basePosition
        var rot = simd_normalize(baseOrientation)
        for (i, j) in joints.enumerated() {
            let start = pos
            let q = simd_quatf(angle: j.angleDeg * .pi / 180.0, axis: j.axis)
            rot = simd_normalize(rot * j.mount * q)
            pos += rot.act(j.linkOffset)
            let defaultR: Float = max(0.03, 0.062 - Float(i) * 0.004)
            let r = (linkRadii != nil && i < linkRadii!.count) ? linkRadii![i] : defaultR
            capsules.append(WorldCapsule(linkID: j.id, start: start, end: pos, radius: r))

            if i > 0 {
                adjacent.insert(LinkPairKey(joints[i - 1].id, j.id))
            }
            // Co-located Panda axes share a housing even across the zero-length spacer.
            if i > 1 && simd_length(joints[i - 1].linkOffset) < 0.00001 {
                adjacent.insert(LinkPairKey(joints[i - 2].id, j.id))
            }
            if i == 0 {
                floorIgnored.insert(j.id)
            }
        }

        return checkWorldCapsules(
            capsules,
            floorY: floorY,
            ignoredPairs: adjacent,
            floorIgnoredLinks: floorIgnored
        )
    }

    /// Evaluates forward kinematics for a `CustomRigSpec` and checks self/floor collisions on all auto-generated capsules.
    public static func checkCustomRig(
        _ rig: CustomRigSpec,
        jointValues: [String: Double],
        floorY: Float? = 0.0,
        collisionModel: RigCollisionModel? = nil
    ) -> CollisionReport {
        let model = collisionModel ?? generatePrimitives(from: rig)
        guard let rootID = rig.rootLinkID() else { return .clear }

        var outgoing: [String: [DynamicJointSpec]] = [:]
        for j in rig.joints {
            outgoing[j.parent, default: []].append(j)
        }

        let isZUp = (rig.upAxis ?? "z").lowercased() != "y"
        let rootRot = isZUp
            ? simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
            : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

        var worldCapsules: [WorldCapsule] = []
        var visited = Set<String>()

        func traverse(linkID: String, pos: SIMD3<Float>, rot: simd_quatf) {
            guard visited.insert(linkID).inserted else { return }
            if let caps = model.primitivesByLink[linkID] {
                for c in caps {
                    worldCapsules.append(WorldCapsule(
                        linkID: c.linkID,
                        start: pos + rot.act(c.localStart),
                        end: pos + rot.act(c.localEnd),
                        radius: c.radius
                    ))
                }
            }
            for j in outgoing[linkID] ?? [] where !visited.contains(j.child) {
                let origin = j.origin ?? DynamicPose3D()
                var jPos = pos + rot.act(origin.simdPosition)
                var jRot = simd_normalize(rot * origin.simdOrientation)
                let val = Float(jointValues[j.id] ?? j.defaultValue ?? 0)
                if j.type == .prismatic {
                    jPos += jRot.act(j.simdAxis * val)
                } else if j.type == .revolute || j.type == .continuous {
                    jRot = simd_normalize(jRot * simd_quatf(angle: val * .pi / 180.0, axis: j.simdAxis))
                }
                traverse(linkID: j.child, pos: jPos, rot: jRot)
            }
        }

        traverse(linkID: rootID, pos: .zero, rot: rootRot)

        var floorIgnored = Set<String>()
        floorIgnored.insert(rootID)
        return checkWorldCapsules(
            worldCapsules,
            floorY: floorY,
            ignoredPairs: model.adjacentPairs,
            floorIgnoredLinks: floorIgnored
        )
    }
}
