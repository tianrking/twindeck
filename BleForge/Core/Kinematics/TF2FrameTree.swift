import Foundation
import simd

/// Classic ROS / RViz TF2 coordinate transform tree + Gazebo inertial Center-of-Mass calculator.
public struct TF2FrameTransform: Equatable, Sendable {
    public let frameID: String
    public let parentFrameID: String?
    public let position: SIMD3<Float>
    public let orientation: simd_quatf

    public init(frameID: String, parentFrameID: String?, position: SIMD3<Float>, orientation: simd_quatf) {
        self.frameID = frameID
        self.parentFrameID = parentFrameID
        self.position = position
        self.orientation = simd_normalize(orientation)
    }
}

public struct MassPropertiesSummary: Equatable, Sendable {
    public let totalMassKg: Double
    public let centerOfMassWorld: SIMD3<Float>
}

public enum TF2FrameTree {
    /// Computes world/root-frame transforms for every link in a `CustomRigSpec` / URDF (cycle-safe).
    public static func computeTransforms(
        rig: CustomRigSpec,
        jointValues: [String: Double],
        applyZUpToYUp: Bool = true
    ) -> [String: TF2FrameTransform] {
        guard let rootID = rig.rootLinkID() else { return [:] }
        var outgoing: [String: [DynamicJointSpec]] = [:]
        for j in rig.joints {
            outgoing[j.parent, default: []].append(j)
        }

        let isZUp = applyZUpToYUp && (rig.upAxis ?? "z").lowercased() != "y"
        let rootRot = isZUp
            ? simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
            : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

        var frames: [String: TF2FrameTransform] = [:]
        var visited = Set<String>()

        func traverse(linkID: String, parentID: String?, pos: SIMD3<Float>, rot: simd_quatf) {
            guard visited.insert(linkID).inserted else { return }
            frames[linkID] = TF2FrameTransform(
                frameID: linkID,
                parentFrameID: parentID,
                position: pos,
                orientation: rot
            )
            for j in outgoing[linkID] ?? [] where !visited.contains(j.child) {
                let origin = j.origin ?? DynamicPose3D()
                var nextPos = pos + rot.act(origin.simdPosition)
                var nextRot = simd_normalize(rot * origin.simdOrientation)
                let val = Float(jointValues[j.id] ?? j.defaultValue ?? 0)
                if j.type == .prismatic {
                    nextPos += nextRot.act(j.simdAxis * val)
                } else if j.type == .revolute || j.type == .continuous {
                    nextRot = simd_normalize(nextRot * simd_quatf(angle: val * .pi / 180.0, axis: j.simdAxis))
                }
                traverse(linkID: j.child, parentID: linkID, pos: nextPos, rot: nextRot)
            }
        }

        traverse(linkID: rootID, parentID: nil, pos: .zero, rot: rootRot)
        return frames
    }

    /// Computes relative transform `T_{target <- source}` equivalent to `tf2_ros::Buffer::lookupTransform`.
    public static func lookupTransform(
        from sourceFrame: String,
        to targetFrame: String,
        in frames: [String: TF2FrameTransform]
    ) -> KinematicPose? {
        guard let src = frames[sourceFrame], let dst = frames[targetFrame] else { return nil }
        let invDstRot = dst.orientation.inverse
        let relPos = invDstRot.act(src.position - dst.position)
        let relRot = simd_normalize(invDstRot * src.orientation)
        return KinematicPose(position: relPos, orientation: relRot)
    }

    /// Computes total mass & whole-robot Center of Mass (CoM) from parsed URDF `<inertial>` blocks (Gazebo style).
    public static func computeMassProperties(
        rig: CustomRigSpec,
        jointValues: [String: Double],
        applyZUpToYUp: Bool = true
    ) -> MassPropertiesSummary {
        let frames = computeTransforms(rig: rig, jointValues: jointValues, applyZUpToYUp: applyZUpToYUp)
        var totalMass = 0.0
        var weightedPos = SIMD3<Double>.zero

        for link in rig.links {
            guard let inertial = link.inertial, inertial.mass > 0, let frame = frames[link.id] else { continue }
            let localCoM = inertial.origin?.simdPosition ?? .zero
            let worldCoM = frame.position + frame.orientation.act(localCoM)
            totalMass += inertial.mass
            weightedPos += SIMD3<Double>(Double(worldCoM.x), Double(worldCoM.y), Double(worldCoM.z)) * inertial.mass
        }

        guard totalMass > 1e-9 else {
            return MassPropertiesSummary(totalMassKg: 0, centerOfMassWorld: .zero)
        }
        let com = weightedPos / totalMass
        return MassPropertiesSummary(
            totalMassKg: totalMass,
            centerOfMassWorld: SIMD3<Float>(Float(com.x), Float(com.y), Float(com.z))
        )
    }
}
