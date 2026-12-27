import Foundation
import simd

public struct KinematicJoint: Identifiable, Equatable, Sendable {
    public let id: String
    public let axis: SIMD3<Float>       // Local rotation axis (unit vector)
    public let linkOffset: SIMD3<Float> // Local translation to next joint / end effector
    public let mount: simd_quatf
    public let tool: simd_quatf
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
        isLocked: Bool = false,
        mount: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        tool: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    ) {
        self.mount = mount
        self.tool = tool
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
            rot = simd_normalize(rot * j.mount * q)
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
                    parentRot = simd_normalize(parentRot * current[k].mount * q)
                    jointOrigin += parentRot.act(current[k].linkOffset)
                }

                let fkNow = forwardKinematics(joints: current, basePosition: basePosition)
                let toEnd = fkNow.endEffectorPosition - jointOrigin
                let toTarget = targetWorld - jointOrigin

                let worldAxis = simd_normalize((parentRot * current[idx].mount).act(current[idx].axis))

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

    /// First revolute joint in the Y-up workbench, relative to the robot base.
    public static func armBase(_ seven: Bool) -> SIMD3<Float> {
        SIMD3(0, seven ? 0.333 : 0.1807, 0)
    }

    public static func defaultArmChain(
        isSevenDOF: Bool,
        specs: [JointAxisSpec],
        currentValues: [String: Double],
        lockedIDs: Set<String>
    ) -> [KinematicJoint] {
        let count = isSevenDOF ? 7 : 6
        let z = SIMD3<Float>(0, 0, 1)
        let y = SIMD3<Float>(0, 1, 0)
        let axes = isSevenDOF ? Array(repeating: z, count: 7) : [z, y, y, y, z, y]
        // Joint origins, mount rotations and tool offsets are in the CAD link frames.
        let halfPi = Float.pi / 2
        let mounts: [Float] = isSevenDOF
            ? [-halfPi, -halfPi, halfPi, halfPi, -halfPi, halfPi, halfPi]
            : [-halfPi, 0, 0, 0, 0, 0]
        let links: [SIMD3<Float>] = isSevenDOF ? [
            .zero, SIMD3(0, -0.316, 0), SIMD3(0.0825, 0, 0), SIMD3(-0.0825, 0.384, 0),
            .zero, SIMD3(0.088, 0, 0), SIMD3(0, 0, 0.107)
        ] : [
            SIMD3(0, 0.176, 0), SIMD3(0, -0.137, 0.6127), SIMD3(0, 0, 0.57155),
            SIMD3(0, 0.13515, 0), SIMD3(0, 0, 0.11985), SIMD3(0, 0.11655, 0)
        ]
        let tool = isSevenDOF ? simd_quatf(angle: -.pi / 4, axis: z)
            : simd_quatf(angle: -halfPi, axis: SIMD3(1, 0, 0))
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
                isLocked: lockedIDs.contains(id),
                mount: simd_quatf(angle: mounts[i], axis: SIMD3(1, 0, 0)),
                tool: i == count - 1 ? tool : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            ))
        }
        return result
    }

    /// Jog arm end-effector by a Cartesian delta (meters) while honoring every locked joint.
    public static func jogArmCartesian(
        isSevenDOF: Bool,
        specs: [JointAxisSpec],
        currentValues: [String: Double],
        lockedIDs: Set<String>,
        deltaMeters: SIMD3<Float>
    ) -> (joints: [KinematicJoint], endEffector: SIMD3<Float>) {
        let basePos = armBase(isSevenDOF)
        let chain = defaultArmChain(isSevenDOF: isSevenDOF, specs: specs, currentValues: currentValues, lockedIDs: lockedIDs)
        let fkBefore = forwardKinematics(joints: chain, basePosition: basePos)
        let target = fkBefore.endEffectorPosition + deltaMeters
        let solved = solveCCD(joints: chain, targetWorld: target, basePosition: basePos, iterations: 18, damping: 0.72)
        let fkAfter = forwardKinematics(joints: solved, basePosition: basePos)
        return (solved, fkAfter.endEffectorPosition)
    }
}

// MARK: - Analytical 3-DOF Quadruped Leg & Whole-Body Kinematics (Unitree Go2 / ANYmal-C)

public struct QuadrupedLegAngles: Equatable, Sendable {
    public let haaDeg: Double
    public let hfeDeg: Double
    public let kfeDeg: Double
}

public enum QuadrupedKinematics {
    /// Unitree Go2 authentic link geometry (meters)
    public static let hipOffset: Double = 0.080
    public static let thighLength: Double = 0.213
    public static let calfLength: Double = 0.213

    /// Closed-form analytical 3-DOF leg IK from foot position relative to hip joint (X forward, Y up, Z right).
    public static func solveLegIK(footLocal: SIMD3<Double>, isRightLeg: Bool) -> QuadrupedLegAngles {
        let x = footLocal.x
        let y = footLocal.y // typically negative (below hip)
        let z = isRightLeg ? footLocal.z : -footLocal.z

        // 1. HAA (Hip Abduction/Adduction) in Y-Z plane
        let dYZ = hypot(y, z)
        let safeDYZ = max(dYZ, hipOffset + 0.01)
        let lLegPlane = sqrt(max(1e-6, safeDYZ * safeDYZ - hipOffset * hipOffset))
        let haaRad = atan2(z, -y) - atan2(hipOffset, lLegPlane)
        let haaDeg = (isRightLeg ? 1.0 : -1.0) * (haaRad * 180.0 / .pi)

        // 2. Planar 2-link IK (HFE + KFE) in leg sagittal plane (x, -lLegPlane)
        let maxReach = thighLength + calfLength - 0.005
        let minReach = abs(thighLength - calfLength) + 0.03
        let r = max(minReach, min(maxReach, hypot(x, lLegPlane)))

        let cosKnee = max(-1.0, min(1.0, (thighLength * thighLength + calfLength * calfLength - r * r) / (2.0 * thighLength * calfLength)))
        let kneeInterior = acos(cosKnee)
        let kfeRad = -(Double.pi - kneeInterior) // negative bend backward

        let alpha = atan2(x, lLegPlane)
        let cosBeta = max(-1.0, min(1.0, (thighLength * thighLength + r * r - calfLength * calfLength) / (2.0 * thighLength * r)))
        let beta = acos(cosBeta)
        let hfeRad = alpha + beta

        return QuadrupedLegAngles(
            haaDeg: max(-48, min(48, haaDeg)),
            hfeDeg: max(-60, min(120, hfeRad * 180.0 / .pi)),
            kfeDeg: max(-155, min(-25, kfeRad * 180.0 / .pi))
        )
    }

    /// Computes all 12 leg joint angles so all 4 feet remain planted while body height/pitch/roll change.
    public static func solveWholeBodyPose(
        bodyHeightMeters: Double,
        pitchDeg: Double,
        rollDeg: Double,
        lockedJoints: Set<String>,
        currentAngles: [String: Double]
    ) -> [String: Double] {
        let h = max(0.16, min(0.39, bodyHeightMeters))
        let pRad = pitchDeg * .pi / 180.0
        let rRad = rollDeg * .pi / 180.0
        let halfL = 0.193
        let halfW = 0.047

        let legs: [(prefix: String, sx: Double, sz: Double, isRight: Bool)] = [
            ("lf",  1, -1, false),
            ("rf",  1,  1, true),
            ("lh", -1, -1, false),
            ("rh", -1,  1, true)
        ]

        var out = currentAngles
        for leg in legs {
            let dzPitch = -leg.sx * halfL * sin(pRad)
            let dzRoll = leg.sz * halfW * sin(rRad)
            let legHeight = max(0.14, min(0.39, h + dzPitch + dzRoll))
            let foot = SIMD3<Double>(0.0, -legHeight, leg.isRight ? hipOffset : -hipOffset)
            let sol = solveLegIK(footLocal: foot, isRightLeg: leg.isRight)

            let kHAA = "\(leg.prefix)_haa"
            let kHFE = "\(leg.prefix)_hfe"
            let kKFE = "\(leg.prefix)_kfe"
            if !lockedJoints.contains(kHAA) { out[kHAA] = sol.haaDeg }
            if !lockedJoints.contains(kHFE) { out[kHFE] = sol.hfeDeg }
            if !lockedJoints.contains(kKFE) { out[kKFE] = sol.kfeDeg }
        }
        return out
    }
}

// MARK: - Humanoid Bipedal Squat & Posture Kinematics (Unitree G1 / H1)

public enum HumanoidKinematics {
    /// Solves symmetric bipedal squat with flat feet (thigh=0.31m, shin=0.315m).
    /// `squatRatio` in 0.0 (upright standing) ... 1.0 (deep squat).
    public static func solveSquat(
        squatRatio: Double,
        lockedJoints: Set<String>,
        currentAngles: [String: Double]
    ) -> [String: Double] {
        let t = max(0.0, min(1.0, squatRatio))
        let kneeDeg = 8.0 + t * 102.0
        let hipPitchDeg = -(kneeDeg * 0.52)
        let anklePitchDeg = -(kneeDeg * 0.48)

        let pairs: [(String, Double)] = [
            ("l_hip_pitch", hipPitchDeg),
            ("r_hip_pitch", hipPitchDeg),
            ("l_knee", kneeDeg),
            ("r_knee", kneeDeg),
            ("l_ankle_pitch", anklePitchDeg),
            ("r_ankle_pitch", anklePitchDeg)
        ]
        var out = currentAngles
        for (k, v) in pairs where !lockedJoints.contains(k) {
            out[k] = v
        }
        return out
    }
}

// MARK: - Per-Joint Runtime Calibration / Soft-Limit Parameters

public struct JointTuningParams: Codable, Equatable, Sendable {
    public var minLimit: Double
    public var maxLimit: Double
    public var stepDeg: Double
    public var zeroOffsetDeg: Double
    public var inverted: Bool

    public init(spec: JointAxisSpec) {
        self.minLimit = spec.min
        self.maxLimit = spec.max
        self.stepDeg = spec.step ?? 1.0
        self.zeroOffsetDeg = 0
        self.inverted = false
    }

    public func toHardwareAngle(displayAngle: Double) -> Double {
        let clamped = max(minLimit, min(maxLimit, displayAngle))
        let adjusted = clamped + zeroOffsetDeg
        return inverted ? -adjusted : adjusted
    }
}
