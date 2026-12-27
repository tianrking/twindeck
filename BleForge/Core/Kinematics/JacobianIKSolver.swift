import Accelerate
import Foundation
import simd

/// Full 6-DOF Cartesian pose (position in meters, unit quaternion orientation).
public struct KinematicPose: Equatable, Sendable {
    public var position: SIMD3<Float>
    public var orientation: simd_quatf

    public init(
        position: SIMD3<Float> = .zero,
        orientation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    ) {
        self.position = position
        self.orientation = simd_length_squared(orientation.vector) > 1e-12
            ? simd_normalize(orientation)
            : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    }

    /// Shortest-path SO(3) orientation error vector ω such that exp([ω]) * current ≈ target.
    public static func orientationError(from current: simd_quatf, to target: simd_quatf) -> SIMD3<Float> {
        var qErr = target * current.inverse
        if qErr.real < 0 {
            qErr = simd_quatf(vector: -qErr.vector)
        }
        let imag = qErr.imag
        let sinHalf = simd_length(imag)
        if sinHalf < 1e-6 {
            // Small-angle approximation: 2 * imag ≈ axis * angle
            return 2.0 * imag
        }
        let cosHalf = max(-1.0 as Float, min(1.0 as Float, qErr.real))
        let angle = 2.0 * atan2(sinHalf, cosHalf)
        return (angle / sinHalf) * imag
    }
}

/// General joint descriptor supporting arbitrary URDF/customRig chains (revolute, continuous, prismatic)
/// with full 3D mount transforms (`origin.xyz` + `origin.rpy`).
public struct GeneralKinematicJoint: Identifiable, Equatable, Sendable {
    public let id: String
    public let isPrismatic: Bool
    public let originPosition: SIMD3<Float>
    public let originOrientation: simd_quatf
    public let axis: SIMD3<Float>
    /// Minimum limit (degrees for revolute/continuous, meters for prismatic).
    public let minValue: Float
    /// Maximum limit (degrees for revolute/continuous, meters for prismatic).
    public let maxValue: Float
    /// Current joint coordinate (degrees for revolute/continuous, meters for prismatic).
    public var value: Float
    public var isLocked: Bool

    public init(
        id: String,
        isPrismatic: Bool = false,
        originPosition: SIMD3<Float> = .zero,
        originOrientation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        axis: SIMD3<Float>,
        minValue: Float,
        maxValue: Float,
        value: Float = 0,
        isLocked: Bool = false
    ) {
        self.id = id
        self.isPrismatic = isPrismatic
        self.originPosition = originPosition
        self.originOrientation = simd_length_squared(originOrientation.vector) > 1e-12
            ? simd_normalize(originOrientation)
            : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        self.axis = simd_length_squared(axis) > 1e-12
            ? simd_normalize(axis)
            : SIMD3<Float>(0, 0, 1)
        self.minValue = minValue
        self.maxValue = maxValue
        self.value = value
        self.isLocked = isLocked
    }
}

public struct JacobianIKOptions: Equatable, Sendable {
    public var maxIterations: Int
    public var positionTolerance: Float
    public var orientationTolerance: Float
    public var positionOnly: Bool
    /// Base Levenberg-Marquardt damping λ₀ (meters-scale).
    public var baseDamping: Float
    /// Maximum additional damping λ_max injected near singularities.
    public var maxSingularityDamping: Float
    /// Minimum singular value σ_min threshold below which adaptive damping ramps up.
    public var singularityThreshold: Float
    /// Maximum per-iteration joint step for revolute joints (degrees).
    public var maxRevoluteStepDeg: Float
    /// Maximum per-iteration joint step for prismatic joints (meters).
    public var maxPrismaticStepMeters: Float
    /// Relative weight on orientation error (radians → meters-equivalent).
    public var orientationWeight: Float
    /// Gain for redundant-arm null-space posture optimization (0 disables).
    public var nullSpaceGain: Float
    /// Optional desired joint posture map (`jointID -> targetDegOrMeters`) for null-space attraction.
    public var preferredPosture: [String: Float]?
    public var basePosition: SIMD3<Float>
    public var baseOrientation: simd_quatf
    /// If true and Jacobian DLS fails to reduce error significantly, runs CCD as a fast fallback.
    public var useCCDFallbackOnFailure: Bool

    public init(
        maxIterations: Int = 60,
        positionTolerance: Float = 0.002,
        orientationTolerance: Float = 0.015,
        positionOnly: Bool = false,
        baseDamping: Float = 0.04,
        maxSingularityDamping: Float = 0.45,
        singularityThreshold: Float = 0.05,
        maxRevoluteStepDeg: Float = 15.0,
        maxPrismaticStepMeters: Float = 0.05,
        orientationWeight: Float = 0.55,
        nullSpaceGain: Float = 0.18,
        preferredPosture: [String: Float]? = nil,
        basePosition: SIMD3<Float> = .zero,
        baseOrientation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        useCCDFallbackOnFailure: Bool = true
    ) {
        self.maxIterations = maxIterations
        self.positionTolerance = positionTolerance
        self.orientationTolerance = orientationTolerance
        self.positionOnly = positionOnly
        self.baseDamping = baseDamping
        self.maxSingularityDamping = maxSingularityDamping
        self.singularityThreshold = singularityThreshold
        self.maxRevoluteStepDeg = maxRevoluteStepDeg
        self.maxPrismaticStepMeters = maxPrismaticStepMeters
        self.orientationWeight = orientationWeight
        self.nullSpaceGain = nullSpaceGain
        self.preferredPosture = preferredPosture
        self.basePosition = basePosition
        self.baseOrientation = simd_length_squared(baseOrientation.vector) > 1e-12
            ? simd_normalize(baseOrientation)
            : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        self.useCCDFallbackOnFailure = useCCDFallbackOnFailure
    }
}

public struct GeneralJacobianIKResult: Sendable {
    public let chain: [GeneralKinematicJoint]
    public let endEffectorPose: KinematicPose
    public let positionError: Float
    public let orientationError: Float
    public let iterations: Int
    public let converged: Bool
    /// Yoshikawa manipulability index sqrt(det(J J^T)).
    public let manipulability: Float
    /// Smallest singular value σ_min of the task Jacobian.
    public let minSingularValue: Float
    /// Effective damping λ used on the final iteration.
    public let dampingUsed: Float
    public let usedCCDFallback: Bool
}

public struct JacobianIKResult: Sendable {
    public let joints: [KinematicJoint]
    public let endEffectorPose: KinematicPose
    public let positionError: Float
    public let orientationError: Float
    public let iterations: Int
    public let converged: Bool
    public let manipulability: Float
    public let minSingularValue: Float
    public let dampingUsed: Float
    public let usedCCDFallback: Bool
}

public struct GeneralForwardKinematicsResult: Sendable {
    public let jointPositions: [SIMD3<Float>]
    public let jointAxesWorld: [SIMD3<Float>]
    public let endEffectorPose: KinematicPose
}

/// Pure Swift + `simd` + `Accelerate` 6-DOF Damped Least Squares (DLS) / Levenberg-Marquardt
/// numerical IK solver with:
/// - Full 6-DOF pose (position + quaternion orientation) and 3-DOF position-only targets
/// - Strict per-joint soft limits `[min, max]` and `isLocked` joint pinning
/// - Adaptive singularity damping via exact symmetric eigendecomposition of `J J^T`
/// - Redundant-arm (7-DOF+) null-space posture optimization `dq = J# e + (I - J# J) q0`
/// - Built-in arm rigs AND arbitrary dynamic URDF / `customRig` chains (revolute + prismatic)
/// - Fast CCD fallback when a target is strongly out of reach or stalled
public enum JacobianIKSolver {
    private static let degToRad: Double = .pi / 180.0
    private static let radToDeg: Double = 180.0 / .pi

    // MARK: - Forward Kinematics

    /// Exact pose FK matching `IKSolver.forwardKinematics` (with orientation output).
    public static func forwardKinematicsPose(
        joints: [KinematicJoint],
        basePosition: SIMD3<Float> = .zero,
        baseOrientation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    ) -> KinematicPose {
        var pos = basePosition
        var rot = simd_normalize(baseOrientation)
        for j in joints {
            let q = simd_quatf(angle: j.angleDeg * .pi / 180.0, axis: j.axis)
            rot = simd_normalize(rot * j.mount * q)
            pos += rot.act(j.linkOffset)
            rot = simd_normalize(rot * j.tool)
        }
        return KinematicPose(position: pos, orientation: rot)
    }

    public static func forwardKinematicsGeneral(
        chain: [GeneralKinematicJoint],
        tipLocalPosition: SIMD3<Float> = .zero,
        tipLocalOrientation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        basePosition: SIMD3<Float> = .zero,
        baseOrientation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    ) -> GeneralForwardKinematicsResult {
        var pos = basePosition
        var rot = simd_normalize(baseOrientation)
        var origins: [SIMD3<Float>] = []
        var axesWorld: [SIMD3<Float>] = []
        origins.reserveCapacity(chain.count)
        axesWorld.reserveCapacity(chain.count)

        for j in chain {
            // Apply fixed joint mount transform
            pos += rot.act(j.originPosition)
            rot = simd_normalize(rot * j.originOrientation)

            let worldAxis = simd_normalize(rot.act(j.axis))
            origins.append(pos)
            axesWorld.append(worldAxis)

            // Apply movable joint coordinate
            if j.isPrismatic {
                pos += rot.act(j.axis * j.value)
            } else {
                let rad = j.value * .pi / 180.0
                rot = simd_normalize(rot * simd_quatf(angle: rad, axis: j.axis))
            }
        }

        // Apply trailing tip transform (from collapsed fixed joints / EE offset)
        pos += rot.act(tipLocalPosition)
        rot = simd_normalize(rot * tipLocalOrientation)

        return GeneralForwardKinematicsResult(
            jointPositions: origins,
            jointAxesWorld: axesWorld,
            endEffectorPose: KinematicPose(position: pos, orientation: rot)
        )
    }

    // MARK: - Converters

    /// Converts a legacy `KinematicJoint` array into an equivalent `GeneralKinematicJoint` chain.
    public static func toGeneralChain(_ joints: [KinematicJoint]) -> (
        chain: [GeneralKinematicJoint],
        tipLocalPosition: SIMD3<Float>,
        tipLocalOrientation: simd_quatf
    ) {
        var out: [GeneralKinematicJoint] = []
        out.reserveCapacity(joints.count)
        var prevOffset: SIMD3<Float> = .zero
        for j in joints {
            out.append(GeneralKinematicJoint(
                id: j.id,
                isPrismatic: false,
                originPosition: prevOffset,
                originOrientation: j.mount,
                axis: j.axis,
                minValue: j.minDeg,
                maxValue: j.maxDeg,
                value: j.angleDeg,
                isLocked: j.isLocked
            ))
            prevOffset = j.linkOffset
        }
        return (out, prevOffset, joints.last?.tool ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
    }

    /// Extracts the primary serial chain from any `CustomRigSpec` / URDF, collapsing fixed joints
    /// cleanly into the subsequent movable joint's origin (or trailing tip offset).
    public static func buildGeneralChain(
        from rig: CustomRigSpec,
        currentValues: [String: Double],
        specs: [JointAxisSpec],
        lockedIDs: Set<String>
    ) -> (
        chain: [GeneralKinematicJoint],
        tipLocalPosition: SIMD3<Float>,
        tipLocalOrientation: simd_quatf,
        rootOrientation: simd_quatf
    )? {
        guard let rootID = rig.rootLinkID() else { return nil }
        let specMap = Dictionary(specs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var outgoing: [String: [DynamicJointSpec]] = [:]
        for j in rig.joints {
            outgoing[j.parent, default: []].append(j)
        }

        // Find the joint path from root to either explicit ikTipLink or deepest movable leaf (cycle-safe!)
        let explicitTip = rig.ikTipLink
        var bestPath: [DynamicJointSpec] = []
        var bestMovableCount = -1

        func dfs(linkID: String, path: [DynamicJointSpec], movableCount: Int, visited: Set<String>) {
            guard !visited.contains(linkID) else { return }
            let nextVisited = visited.union([linkID])
            if let tip = explicitTip, linkID == tip {
                bestPath = path
                bestMovableCount = movableCount
                return
            }
            let children = outgoing[linkID] ?? []
            if children.isEmpty {
                if explicitTip == nil && movableCount > bestMovableCount {
                    bestPath = path
                    bestMovableCount = movableCount
                }
                return
            }
            for j in children where !nextVisited.contains(j.child) {
                let countsAsMovable = j.isMovable && j.role != .wheel && j.role != .rotor && j.role != .tiltPod
                dfs(linkID: j.child, path: path + [j], movableCount: movableCount + (countsAsMovable ? 1 : 0), visited: nextVisited)
            }
        }
        dfs(linkID: rootID, path: [], movableCount: 0, visited: [])
        guard bestMovableCount > 0 else { return nil }

        // Collapse fixed/passive joints into the accumulated local frame before each movable joint
        var chain: [GeneralKinematicJoint] = []
        var accPos: SIMD3<Float> = .zero
        var accRot = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

        for j in bestPath {
            let origin = j.origin ?? DynamicPose3D()
            accPos += accRot.act(origin.simdPosition)
            accRot = simd_normalize(accRot * origin.simdOrientation)

            let isActive = j.isMovable && j.role != .wheel && j.role != .rotor && j.role != .tiltPod
            if isActive {
                let s = specMap[j.id]
                let isPris = (j.type == .prismatic)
                let lo = Float(s?.min ?? j.min ?? (isPris ? -0.15 : -180))
                let hi = Float(s?.max ?? j.max ?? (isPris ? 0.15 : 180))
                let rawVal = Float(currentValues[j.id] ?? s?.defaultValue ?? j.defaultValue ?? 0)
                let clampedVal = max(lo, min(hi, rawVal))
                chain.append(GeneralKinematicJoint(
                    id: j.id,
                    isPrismatic: isPris,
                    originPosition: accPos,
                    originOrientation: accRot,
                    axis: j.simdAxis,
                    minValue: lo,
                    maxValue: hi,
                    value: clampedVal,
                    isLocked: lockedIDs.contains(j.id)
                ))
                accPos = .zero
                accRot = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            }
        }

        let isZUp = (rig.upAxis ?? "z").lowercased() != "y"
        let rootRot = isZUp
            ? simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
            : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

        return (chain, accPos, accRot, rootRot)
    }

    // MARK: - High-Level Public Solve APIs

    /// Solves full 6-DOF pose (or 3-DOF position-only) IK for built-in `KinematicJoint` arm chains.
    public static func solve(
        joints: [KinematicJoint],
        target: KinematicPose,
        options: JacobianIKOptions = JacobianIKOptions()
    ) -> JacobianIKResult {
        guard !joints.isEmpty else {
            return JacobianIKResult(
                joints: joints,
                endEffectorPose: KinematicPose(position: options.basePosition, orientation: options.baseOrientation),
                positionError: simd_distance(options.basePosition, target.position),
                orientationError: simd_length(KinematicPose.orientationError(from: options.baseOrientation, to: target.orientation)),
                iterations: 0,
                converged: false,
                manipulability: 0,
                minSingularValue: 0,
                dampingUsed: options.baseDamping,
                usedCCDFallback: false
            )
        }

        let converted = toGeneralChain(joints)
        let res = solveGeneral(
            chain: converted.chain,
            tipLocalPosition: converted.tipLocalPosition,
            tipLocalOrientation: converted.tipLocalOrientation,
            target: target,
            options: options
        )

        var usedFallback = false
        var outJoints = joints
        for i in 0..<joints.count {
            outJoints[i].angleDeg = res.chain[i].value
        }

        // Fast CCD fallback when requested and DLS stalled with large position error
        if options.useCCDFallbackOnFailure && !res.converged {
            let initPose = forwardKinematicsPose(joints: joints, basePosition: options.basePosition, baseOrientation: options.baseOrientation)
            let initErr = simd_distance(initPose.position, target.position)
            if res.positionError > initErr * 0.98 && initErr > options.positionTolerance * 4.0 {
                let ccdJoints = IKSolver.solveCCD(
                    joints: joints,
                    targetWorld: target.position,
                    basePosition: options.basePosition,
                    iterations: 20,
                    damping: 0.68,
                    tolerance: max(0.005, options.positionTolerance)
                )
                let ccdPose = forwardKinematicsPose(joints: ccdJoints, basePosition: options.basePosition, baseOrientation: options.baseOrientation)
                let ccdErr = simd_distance(ccdPose.position, target.position)
                if ccdErr < res.positionError {
                    outJoints = ccdJoints
                    usedFallback = true
                    let orientErr = simd_length(KinematicPose.orientationError(from: ccdPose.orientation, to: target.orientation))
                    return JacobianIKResult(
                        joints: outJoints,
                        endEffectorPose: ccdPose,
                        positionError: ccdErr,
                        orientationError: orientErr,
                        iterations: res.iterations,
                        converged: ccdErr <= options.positionTolerance && (options.positionOnly || orientErr <= options.orientationTolerance),
                        manipulability: res.manipulability,
                        minSingularValue: res.minSingularValue,
                        dampingUsed: res.dampingUsed,
                        usedCCDFallback: usedFallback
                    )
                }
            }
        }

        // Ensure locked joints stay bit-exact
        for i in 0..<joints.count where joints[i].isLocked {
            outJoints[i].angleDeg = joints[i].angleDeg
        }

        return JacobianIKResult(
            joints: outJoints,
            endEffectorPose: res.endEffectorPose,
            positionError: res.positionError,
            orientationError: res.orientationError,
            iterations: res.iterations,
            converged: res.converged,
            manipulability: res.manipulability,
            minSingularValue: res.minSingularValue,
            dampingUsed: res.dampingUsed,
            usedCCDFallback: usedFallback
        )
    }

    /// Convenience 3-DOF position-only DLS solve.
    public static func solvePosition(
        joints: [KinematicJoint],
        targetPosition: SIMD3<Float>,
        options: JacobianIKOptions = JacobianIKOptions()
    ) -> JacobianIKResult {
        var opts = options
        opts.positionOnly = true
        return solve(joints: joints, target: KinematicPose(position: targetPosition), options: opts)
    }

    /// Solves 6-DOF pose (or 3-DOF position-only) IK for any dynamic URDF / `customRig` model.
    public static func solveCustomRig(
        rig: CustomRigSpec,
        target: KinematicPose,
        currentValues: [String: Double],
        specs: [JointAxisSpec],
        lockedIDs: Set<String>,
        options: JacobianIKOptions = JacobianIKOptions()
    ) -> (angles: [String: Double], result: GeneralJacobianIKResult)? {
        guard let built = buildGeneralChain(from: rig, currentValues: currentValues, specs: specs, lockedIDs: lockedIDs) else {
            return nil
        }
        var opts = options
        // Respect caller's baseOrientation if non-identity; otherwise apply rig's Z-up-to-Y-up root rotation
        let isDefaultBase = abs(opts.baseOrientation.real - 1.0) < 1e-5
            && simd_length_squared(opts.baseOrientation.imag) < 1e-10
        if isDefaultBase {
            opts.baseOrientation = built.rootOrientation
        }

        let res = solveGeneral(
            chain: built.chain,
            tipLocalPosition: built.tipLocalPosition,
            tipLocalOrientation: built.tipLocalOrientation,
            target: target,
            options: opts
        )
        var outAngles = currentValues
        for j in res.chain where !j.isLocked {
            outAngles[j.id] = Double(j.value)
        }
        return (outAngles, res)
    }

    /// Classic MoveIt `computeCartesianPath`: interpolates a straight-line SE(3) path (linear + `simd_slerp`)
    /// from the current pose through `waypoints`, solving 6-DOF Jacobian DLS at every step.
    /// Returns the achieved joint configurations and completion fraction in `[0, 1]`.
    public static func computeCartesianPath(
        joints: [KinematicJoint],
        targetPose: KinematicPose,
        eefStepMeters: Float = 0.02,
        options: JacobianIKOptions = JacobianIKOptions()
    ) -> (configurations: [[KinematicJoint]], endEffectorTrail: [SIMD3<Float>], fraction: Float) {
        let startPose = forwardKinematicsPose(joints: joints, basePosition: options.basePosition, baseOrientation: options.baseOrientation)
        let dist = simd_distance(startPose.position, targetPose.position)
        let rotAngle = simd_length(KinematicPose.orientationError(from: startPose.orientation, to: targetPose.orientation))
        guard dist.isFinite, rotAngle.isFinite, eefStepMeters.isFinite,
              dist / max(0.005, eefStepMeters) <= 10_000 else { return ([joints], [startPose.position], 0) }
        let posSteps = Int(ceil(dist / max(0.005, eefStepMeters)))
        let rotSteps = Int(ceil(rotAngle / 0.12))
        let steps = max(1, max(posSteps, rotSteps))

        var configs: [[KinematicJoint]] = [joints]
        var trail: [SIMD3<Float>] = [startPose.position]
        var current = joints
        var achieved = 0

        for k in 1...steps {
            let t = Float(k) / Float(steps)
            let p = simd_mix(startPose.position, targetPose.position, SIMD3<Float>(repeating: t))
            let q = simd_normalize(simd_slerp(startPose.orientation, targetPose.orientation, t))
            let stepOpts = JacobianIKOptions(
                maxIterations: max(20, options.maxIterations),
                positionTolerance: options.positionTolerance,
                orientationTolerance: options.orientationTolerance,
                positionOnly: options.positionOnly,
                baseDamping: options.baseDamping,
                maxSingularityDamping: options.maxSingularityDamping,
                singularityThreshold: options.singularityThreshold,
                maxRevoluteStepDeg: options.maxRevoluteStepDeg,
                maxPrismaticStepMeters: options.maxPrismaticStepMeters,
                orientationWeight: options.orientationWeight,
                nullSpaceGain: options.nullSpaceGain,
                preferredPosture: options.preferredPosture,
                basePosition: options.basePosition,
                baseOrientation: options.baseOrientation,
                useCCDFallbackOnFailure: false
            )
            let res = solve(joints: current, target: KinematicPose(position: p, orientation: q), options: stepOpts)
            if !res.converged {
                break
            }
            current = res.joints
            configs.append(current)
            trail.append(res.endEffectorPose.position)
            achieved = k
        }

        return (configs, trail, Float(achieved) / Float(steps))
    }

    // MARK: - Core DLS / Levenberg-Marquardt + Null-Space Engine

    public static func solveGeneral(
        chain: [GeneralKinematicJoint],
        tipLocalPosition: SIMD3<Float> = .zero,
        tipLocalOrientation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        target: KinematicPose,
        options: JacobianIKOptions = JacobianIKOptions()
    ) -> GeneralJacobianIKResult {
        var current = chain
        let activeIndices = current.indices.filter { !current[$0].isLocked }
        let m = options.positionOnly ? 3 : 6
        let k = activeIndices.count

        // Record original locked values to guarantee exact invariance
        let lockedSnapshot: [(Int, Float)] = current.indices
            .filter { current[$0].isLocked }
            .map { ($0, current[$0].value) }

        var fk = forwardKinematicsGeneral(
            chain: current,
            tipLocalPosition: tipLocalPosition,
            tipLocalOrientation: tipLocalOrientation,
            basePosition: options.basePosition,
            baseOrientation: options.baseOrientation
        )

        var posErrVec = target.position - fk.endEffectorPose.position
        var rotErrVec = KinematicPose.orientationError(from: fk.endEffectorPose.orientation, to: target.orientation)
        var posErr = simd_length(posErrVec)
        var rotErr = options.positionOnly ? 0 : simd_length(rotErrVec)

        guard k > 0 else {
            return GeneralJacobianIKResult(
                chain: current,
                endEffectorPose: fk.endEffectorPose,
                positionError: posErr,
                orientationError: rotErr,
                iterations: 0,
                converged: posErr <= options.positionTolerance && (options.positionOnly || rotErr <= options.orientationTolerance),
                manipulability: 0,
                minSingularValue: 0,
                dampingUsed: options.baseDamping,
                usedCCDFallback: false
            )
        }

        let wO = Double(options.orientationWeight)
        var lmFactor: Double = 1.0
        var lastManip: Double = 0
        var lastMinSigma: Double = 0
        var lastLambda: Double = Double(options.baseDamping)
        var iterationsDone = 0
        var converged = false

        // Precompute desired posture for redundant-arm null-space optimization (when k > m)
        let isRedundant = (k > m) && options.nullSpaceGain > 1e-5
        var qPreferred = [Double](repeating: 0, count: k)
        if isRedundant {
            for col in 0..<k {
                let j = current[activeIndices[col]]
                if let explicit = options.preferredPosture?[j.id] {
                    qPreferred[col] = Double(explicit)
                } else {
                    // Default comfortable mid-range posture (e.g. Franka Panda / 7-DOF elbow preference)
                    let mid = 0.5 * (Double(j.minValue) + Double(j.maxValue))
                    qPreferred[col] = mid
                }
            }
        }

        for iter in 1...max(1, options.maxIterations) {
            iterationsDone = iter

            if posErr <= options.positionTolerance && (options.positionOnly || rotErr <= options.orientationTolerance) {
                converged = true
                break
            }

            // Build task error vector `e` (size m) in Double precision
            var e = [Double](repeating: 0, count: m)
            e[0] = Double(posErrVec.x)
            e[1] = Double(posErrVec.y)
            e[2] = Double(posErrVec.z)
            if m == 6 {
                e[3] = wO * Double(rotErrVec.x)
                e[4] = wO * Double(rotErrVec.y)
                e[5] = wO * Double(rotErrVec.z)
            }
            let currentCost = weightedCost(posErrVec: posErrVec, rotErrVec: rotErrVec, positionOnly: options.positionOnly, orientationWeight: wO)

            // Build task Jacobian `J` (m x k, row-major)
            var J = [Double](repeating: 0, count: m * k)
            let eePos = fk.endEffectorPose.position
            for col in 0..<k {
                let idx = activeIndices[col]
                let j = current[idx]
                let axis = fk.jointAxesWorld[idx]
                if j.isPrismatic {
                    J[0 * k + col] = Double(axis.x)
                    J[1 * k + col] = Double(axis.y)
                    J[2 * k + col] = Double(axis.z)
                    // Prismatic joints do not contribute to angular velocity
                } else {
                    let r = eePos - fk.jointPositions[idx]
                    let v = simd_cross(axis, r)
                    J[0 * k + col] = Double(v.x)
                    J[1 * k + col] = Double(v.y)
                    J[2 * k + col] = Double(v.z)
                    if m == 6 {
                        J[3 * k + col] = wO * Double(axis.x)
                        J[4 * k + col] = wO * Double(axis.y)
                        J[5 * k + col] = wO * Double(axis.z)
                    }
                }
            }

            // Compute J^T (k x m) and J J^T (m x m) using Accelerate vDSP
            var Jt = [Double](repeating: 0, count: k * m)
            for row in 0..<m {
                for col in 0..<k {
                    Jt[col * m + row] = J[row * k + col]
                }
            }
            var JJT = [Double](repeating: 0, count: m * m)
            vDSP_mmulD(J, 1, Jt, 1, &JJT, 1, vDSP_Length(m), vDSP_Length(m), vDSP_Length(k))

            // Exact symmetric eigenvalues of J J^T for singularity detection & manipulability
            let eigVals = symmetricEigenvalues(matrix: JJT, n: m)
            let minEig = max(0.0, eigVals.min() ?? 0.0)
            let minSigma = sqrt(minEig)
            var prodEig = 1.0
            for ev in eigVals { prodEig *= max(0.0, ev) }
            let manipulability = sqrt(prodEig)
            lastManip = manipulability
            lastMinSigma = minSigma

            // Adaptive singularity damping (Nakamura / Sugihara region)
            let baseLam = Double(options.baseDamping)
            let maxLam = Double(options.maxSingularityDamping)
            let thresh = max(1e-5, Double(options.singularityThreshold))
            let singRatio = minSigma < thresh ? (1.0 - (minSigma / thresh) * (minSigma / thresh)) : 0.0
            let lambdaSq = (baseLam * baseLam + maxLam * maxLam * singRatio) * lmFactor
            lastLambda = sqrt(max(0.0, lambdaSq))

            // Form damped normal matrix A = J J^T + λ² I_m
            var A = JJT
            for i in 0..<m {
                A[i * m + i] += lambdaSq
            }

            // Solve for A^{-1} (m x m) so we can compute both J# e and null-space projection (I - J# J)
            guard let Ainv = invertSymmetricPositiveDefinite(A, n: m) else {
                lmFactor = min(lmFactor * 4.0, 256.0)
                continue
            }

            // Compute J# = J^T * A^{-1} (k x m)
            var Jsharp = [Double](repeating: 0, count: k * m)
            vDSP_mmulD(Jt, 1, Ainv, 1, &Jsharp, 1, vDSP_Length(k), vDSP_Length(m), vDSP_Length(m))

            // Primary task step: dq_primary = J# * e (size k)
            var dq = [Double](repeating: 0, count: k)
            vDSP_mmulD(Jsharp, 1, e, 1, &dq, 1, vDSP_Length(k), 1, vDSP_Length(m))

            // Secondary null-space posture optimization for redundant arms (7-DOF+)
            if isRedundant {
                var qBias = [Double](repeating: 0, count: k)
                let gain = Double(options.nullSpaceGain)
                for col in 0..<k {
                    let j = current[activeIndices[col]]
                    let diff = qPreferred[col] - Double(j.value)
                    let diffUnit = j.isPrismatic ? diff : diff * degToRad
                    qBias[col] = gain * max(-0.5, min(0.5, diffUnit))
                }
                // Compute J * qBias (m x 1)
                var JqBias = [Double](repeating: 0, count: m)
                vDSP_mmulD(J, 1, qBias, 1, &JqBias, 1, vDSP_Length(m), 1, vDSP_Length(k))
                // Compute J# * (J * qBias) (k x 1)
                var projBias = [Double](repeating: 0, count: k)
                vDSP_mmulD(Jsharp, 1, JqBias, 1, &projBias, 1, vDSP_Length(k), 1, vDSP_Length(m))
                for col in 0..<k {
                    dq[col] += (qBias[col] - projBias[col])
                }
            }

            // Clamp per-iteration joint step magnitude to prevent jumps near singularities
            let maxRevRad = Double(options.maxRevoluteStepDeg) * degToRad
            let maxPris = Double(options.maxPrismaticStepMeters)
            var scale = 1.0
            for col in 0..<k {
                let isPris = current[activeIndices[col]].isPrismatic
                let limit = isPris ? maxPris : maxRevRad
                let mag = abs(dq[col])
                if mag > limit && mag > 1e-12 {
                    scale = min(scale, limit / mag)
                }
            }

            // Trial update with strict joint-limit clamping
            var candidate = current
            var anyMoved = false
            for col in 0..<k {
                let idx = activeIndices[col]
                let step = dq[col] * scale
                let deltaUnit = candidate[idx].isPrismatic ? Float(step) : Float(step * radToDeg)
                let nextVal = max(candidate[idx].minValue, min(candidate[idx].maxValue, candidate[idx].value + deltaUnit))
                if abs(nextVal - candidate[idx].value) > 1e-6 {
                    anyMoved = true
                }
                candidate[idx].value = nextVal
            }

            // Recompute locked invariance safeguard
            for (idx, val) in lockedSnapshot {
                candidate[idx].value = val
            }

            let candFK = forwardKinematicsGeneral(
                chain: candidate,
                tipLocalPosition: tipLocalPosition,
                tipLocalOrientation: tipLocalOrientation,
                basePosition: options.basePosition,
                baseOrientation: options.baseOrientation
            )
            let candPosErrVec = target.position - candFK.endEffectorPose.position
            let candRotErrVec = KinematicPose.orientationError(from: candFK.endEffectorPose.orientation, to: target.orientation)
            let candCost = weightedCost(posErrVec: candPosErrVec, rotErrVec: candRotErrVec, positionOnly: options.positionOnly, orientationWeight: wO)

            if candCost <= currentCost || (isRedundant && candCost <= currentCost + 1e-5) {
                current = candidate
                fk = candFK
                posErrVec = candPosErrVec
                rotErrVec = candRotErrVec
                posErr = simd_length(posErrVec)
                rotErr = options.positionOnly ? 0 : simd_length(rotErrVec)
                // Reward progress by relaxing LM damping back toward base
                lmFactor = max(0.25, lmFactor * 0.6)
                if !anyMoved && !isRedundant {
                    break
                }
            } else {
                // Step worsened error → increase LM damping and retry smaller step
                lmFactor = min(256.0, lmFactor * 2.5)
                if lmFactor >= 256.0 {
                    break
                }
            }
        }

        // Final check in case the last iteration hit tolerance
        if posErr <= options.positionTolerance && (options.positionOnly || rotErr <= options.orientationTolerance) {
            converged = true
        }

        // Guarantee zero drift on locked joints
        for (idx, val) in lockedSnapshot {
            current[idx].value = val
        }

        return GeneralJacobianIKResult(
            chain: current,
            endEffectorPose: fk.endEffectorPose,
            positionError: posErr,
            orientationError: rotErr,
            iterations: iterationsDone,
            converged: converged,
            manipulability: Float(lastManip),
            minSingularValue: Float(lastMinSigma),
            dampingUsed: Float(lastLambda),
            usedCCDFallback: false
        )
    }

    // MARK: - Numerical Linear Algebra Helpers (Float64, Accelerate vDSP)

    private static func weightedCost(
        posErrVec: SIMD3<Float>,
        rotErrVec: SIMD3<Float>,
        positionOnly: Bool,
        orientationWeight: Double
    ) -> Double {
        let pSq = Double(simd_length_squared(posErrVec))
        if positionOnly { return pSq }
        let rSq = Double(simd_length_squared(rotErrVec))
        return pSq + orientationWeight * orientationWeight * rSq
    }

    /// Computes eigenvalues of a small real symmetric `n x n` matrix (`n <= 6`) via cyclic Jacobi rotations.
    static func symmetricEigenvalues(matrix: [Double], n: Int, maxSweeps: Int = 24) -> [Double] {
        guard n > 0, matrix.count == n * n else { return [] }
        if n == 1 { return [matrix[0]] }
        var A = matrix

        for _ in 0..<maxSweeps {
            var offDiagMax = 0.0
            for p in 0..<(n - 1) {
                for q in (p + 1)..<n {
                    let v = abs(A[p * n + q])
                    if v > offDiagMax { offDiagMax = v }
                }
            }
            if offDiagMax < 1e-12 { break }

            for p in 0..<(n - 1) {
                for q in (p + 1)..<n {
                    let apq = A[p * n + q]
                    if abs(apq) < 1e-14 { continue }
                    let app = A[p * n + p]
                    let aqq = A[q * n + q]
                    let tau = (aqq - app) / (2.0 * apq)
                    let t = (tau >= 0 ? 1.0 : -1.0) / (abs(tau) + sqrt(1.0 + tau * tau))
                    let c = 1.0 / sqrt(1.0 + t * t)
                    let s = t * c

                    A[p * n + p] = app - t * apq
                    A[q * n + q] = aqq + t * apq
                    A[p * n + q] = 0.0
                    A[q * n + p] = 0.0

                    for r in 0..<n where r != p && r != q {
                        let arp = A[r * n + p]
                        let arq = A[r * n + q]
                        A[r * n + p] = c * arp - s * arq
                        A[p * n + r] = A[r * n + p]
                        A[r * n + q] = s * arp + c * arq
                        A[q * n + r] = A[r * n + q]
                    }
                }
            }
        }

        return (0..<n).map { A[$0 * n + $0] }
    }

    /// Inverts a symmetric positive-definite `n x n` matrix via Cholesky decomposition (`L L^T = A`).
    private static func invertSymmetricPositiveDefinite(_ A: [Double], n: Int) -> [Double]? {
        var L = [Double](repeating: 0, count: n * n)
        for i in 0..<n {
            for j in 0...i {
                var sum = A[i * n + j]
                for k in 0..<j {
                    sum -= L[i * n + k] * L[j * n + k]
                }
                if i == j {
                    guard sum > 1e-14 else { return nil }
                    L[i * n + j] = sqrt(sum)
                } else {
                    L[i * n + j] = sum / L[j * n + j]
                }
            }
        }

        // Solve L L^T x = e_col for each basis vector col in 0..<n
        var inv = [Double](repeating: 0, count: n * n)
        var y = [Double](repeating: 0, count: n)
        var x = [Double](repeating: 0, count: n)
        for col in 0..<n {
            // Forward substitution: L y = e_col
            for i in 0..<n {
                var sum = (i == col) ? 1.0 : 0.0
                for k in 0..<i {
                    sum -= L[i * n + k] * y[k]
                }
                y[i] = sum / L[i * n + i]
            }
            // Backward substitution: L^T x = y
            for i in stride(from: n - 1, through: 0, by: -1) {
                var sum = y[i]
                for k in (i + 1)..<n {
                    sum -= L[k * n + i] * x[k]
                }
                x[i] = sum / L[i * n + i]
            }
            for i in 0..<n {
                inv[i * n + col] = x[i]
            }
        }
        return inv
    }
}
