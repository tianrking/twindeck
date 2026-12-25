import Foundation
import simd

public struct KinematicJoint: Identifiable, Equatable, Sendable {
    public let id: String
    public let axis: SIMD3<Float>       // Local rotation axis (unit vector)
    public let linkOffset: SIMD3<Float> // Local translation to next joint / end effector
    public let minDeg: Float
    public let maxDeg: Float
    public var angleDeg: Float
    public var isLocked: Bool

    public init(
        id: String,
        axis: SIMD3<Float>,
        linkOffset: SIMD3<Float>,
        minDeg: Float,
        maxDeg: Float,
        angleDeg: Float = 0,
        isLocked: Bool = false
    ) {
        self.id = id
        self.axis = simd_normalize(axis)
        self.linkOffset = linkOffset
        self.minDeg = minDeg
        self.maxDeg = maxDeg
        self.angleDeg = angleDeg
        self.isLocked = isLocked
    }
}

public struct ForwardKinematicsResult: Sendable {
    public let jointPositions: [SIMD3<Float>] // Base -> each joint origin
    public let endEffectorPosition: SIMD3<Float>
}

/// Lightweight real-time Cyclic Coordinate Descent (CCD) Inverse Kinematics solver
/// with per-joint lock pinning and physical angle limit clamping.
public enum IKSolver {
    public static func forwardKinematics(joints: [KinematicJoint], basePosition: SIMD3<Float> = .zero) -> ForwardKinematicsResult {
        var pos = basePosition
        var rot = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        var positions: [SIMD3<Float>] = []
        positions.reserveCapacity(joints.count)

        for j in joints {
            positions.append(pos)
            let q = simd_quatf(angle: j.angleDeg * .pi / 180.0, axis: j.axis)
            rot = simd_normalize(rot * q)
            pos += rot.act(j.linkOffset)
        }
        return ForwardKinematicsResult(jointPositions: positions, endEffectorPosition: pos)
    }

    /// Runs constrained CCD IK toward `targetWorld` while strictly preserving every joint where `isLocked == true`.
    public static func solveCCD(
        joints: [KinematicJoint],
        targetWorld: SIMD3<Float>,
        basePosition: SIMD3<Float> = .zero,
        iterations: Int = 14,
        damping: Float = 0.65,
        tolerance: Float = 0.015
    ) -> [KinematicJoint] {
        guard !joints.isEmpty else { return joints }
        var current = joints

        for _ in 0..<iterations {
            let fkCheck = forwardKinematics(joints: current, basePosition: basePosition)
            if simd_distance(fkCheck.endEffectorPosition, targetWorld) < tolerance {
                break
            }

            // Traverse from distal joint back to proximal base joint
            for idx in stride(from: current.count - 1, through: 0, by: -1) {
                if current[idx].isLocked { continue }

                // Compute joint world transform & current end-effector position
                var jointOrigin = basePosition
                var parentRot = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
                for k in 0..<idx {
                    let q = simd_quatf(angle: current[k].angleDeg * .pi / 180.0, axis: current[k].axis)
                    parentRot = simd_normalize(parentRot * q)
                    jointOrigin += parentRot.act(current[k].linkOffset)
                }

                let fkNow = forwardKinematics(joints: current, basePosition: basePosition)
                let toEnd = fkNow.endEffectorPosition - jointOrigin
                let toTarget = targetWorld - jointOrigin

                let worldAxis = simd_normalize(parentRot.act(current[idx].axis))

                // Project both vectors onto the plane perpendicular to worldAxis
                let projEnd = toEnd - simd_dot(toEnd, worldAxis) * worldAxis
                let projTarget = toTarget - simd_dot(toTarget, worldAxis) * worldAxis

                let lenEnd = simd_length(projEnd)
                let lenTarget = simd_length(projTarget)
                guard lenEnd > 1e-4, lenTarget > 1e-4 else { continue }

                let v1 = projEnd / lenEnd
                let v2 = projTarget / lenTarget
                let cosA = max(-1.0 as Float, min(1.0 as Float, simd_dot(v1, v2)))
                let sinA = simd_dot(simd_cross(v1, v2), worldAxis)
                let deltaRad = atan2(sinA, cosA) * damping
                let deltaDeg = deltaRad * 180.0 / .pi

                let updated = current[idx].angleDeg + deltaDeg
                current[idx].angleDeg = max(current[idx].minDeg, min(current[idx].maxDeg, updated))
            }
        }
        return current
    }

    /// Standard 6/7-DOF manipulator kinematic chain matching our SceneKit arm proportions.
    public static func defaultArmChain(
        isSevenDOF: Bool,
        specs: [JointAxisSpec],
        currentValues: [String: Double],
        lockedIDs: Set<String>
    ) -> [KinematicJoint] {
        let count = isSevenDOF ? 7 : 6
        let axes: [SIMD3<Float>] = [
            SIMD3<Float>(0, 1, 0), // J1 base yaw
            SIMD3<Float>(0, 0, 1), // J2 shoulder pitch
            isSevenDOF ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(0, 0, 1), // J3 roll (7DOF) or elbow pitch (6DOF)
            SIMD3<Float>(0, 0, 1), // J4 elbow / wrist1
            SIMD3<Float>(0, 1, 0), // J5 forearm / wrist2
            SIMD3<Float>(0, 0, 1), // J6 wrist pitch
            SIMD3<Float>(0, 1, 0)  // J7 flange roll
        ]
        let links: [SIMD3<Float>] = [
            SIMD3<Float>(0, 0.34, 0),
            SIMD3<Float>(0, 0.52, 0),
            isSevenDOF ? SIMD3<Float>(0, 0.32, 0) : SIMD3<Float>(0, 0.46, 0),
            SIMD3<Float>(0, 0.38, 0),
            SIMD3<Float>(0, 0.24, 0),
            SIMD3<Float>(0, 0.18, 0),
            SIMD3<Float>(0, 0.14, 0)
        ]

        var result: [KinematicJoint] = []
        for i in 0..<count {
            let id = "j\(i + 1)"
            let spec = specs.first(where: { $0.id == id })
            let minD = Float(spec?.min ?? -170)
            let maxD = Float(spec?.max ?? 170)
            let val = Float(currentValues[id] ?? spec?.defaultValue ?? 0)
            result.append(KinematicJoint(
                id: id,
                axis: axes[i],
                linkOffset: links[i],
                minDeg: minD,
                maxDeg: maxD,
                angleDeg: val,
                isLocked: lockedIDs.contains(id)
            ))
        }
        return result
    }
}
