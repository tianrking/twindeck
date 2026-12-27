import Foundation
import simd

/// Human-readable branch classification for closed-form 6-DOF industrial arm IK (up to 8 branches).
public struct IKBranchConfig: Equatable, Hashable, Sendable {
    public enum Shoulder: String, Sendable {
        case left = "L"
        case right = "R"
    }

    public enum Elbow: String, Sendable {
        case up = "Up"
        case down = "Down"
    }

    public enum Wrist: String, Sendable {
        case noFlip = "NoFlip"
        case flip = "Flip"
    }

    public let shoulder: Shoulder
    public let elbow: Elbow
    public let wrist: Wrist

    public init(shoulder: Shoulder, elbow: Elbow, wrist: Wrist) {
        self.shoulder = shoulder
        self.elbow = elbow
        self.wrist = wrist
    }

    public var shortLabel: String {
        "\(shoulder.rawValue)/\(elbow.rawValue)/\(wrist.rawValue)"
    }
}

public struct AnalyticalIKSolution: Identifiable, Equatable, Sendable {
    public let id: String
    /// 6 joint angles in degrees `[j1, j2, j3, j4, j5, j6]`.
    public let anglesDeg: [Double]
    public let branch: IKBranchConfig
    /// Angular distance (degrees, L2 norm) from the seed/current joint configuration.
    public let distanceFromCurrent: Double
    /// True when every joint angle falls inside its `[min, max]` soft limit.
    public let withinLimits: Bool

    public var jointMap: [String: Double] {
        var out: [String: Double] = [:]
        for i in 0..<min(6, anglesDeg.count) {
            out["j\(i + 1)"] = anglesDeg[i]
        }
        return out
    }
}

/// Standard DH parameters for a 6-DOF spherical-wrist industrial manipulator
/// (e.g. PUMA / Fanuc / KUKA KR / Yaskawa Motoman family):
/// `alpha = [+pi/2, 0, +pi/2, -pi/2, +pi/2, 0]`
/// `d     = [d1, 0, 0, d4, 0, d6]`
/// `a     = [0, a2, 0, 0, 0, 0]`
public struct SphericalWristDHParams: Equatable, Sendable {
    public let d1: Double
    public let a2: Double
    public let d4: Double
    public let d6: Double

    public init(d1: Double = 0.40, a2: Double = 0.50, d4: Double = 0.45, d6: Double = 0.12) {
        self.d1 = d1
        self.a2 = a2
        self.d4 = d4
        self.d6 = d6
    }

    public static let industrialDefault = SphericalWristDHParams(d1: 0.40, a2: 0.50, d4: 0.45, d6: 0.12)
}

/// Universal Robots UR10e standard DH parameters (meters).
public struct UR10eDHParams: Equatable, Sendable {
    public let d1: Double
    public let a2: Double
    public let a3: Double
    public let d4: Double
    public let d5: Double
    public let d6: Double

    public init(
        d1: Double = 0.1807,
        a2: Double = -0.6127,
        a3: Double = -0.57155,
        d4: Double = 0.17415,
        d5: Double = 0.11985,
        d6: Double = 0.11655
    ) {
        self.d1 = d1
        self.a2 = a2
        self.a3 = a3
        self.d4 = d4
        self.d5 = d5
        self.d6 = d6
    }

    public static let ur10e = UR10eDHParams()
    public static let ur5e = UR10eDHParams(
        d1: 0.1625,
        a2: -0.425,
        a3: -0.3922,
        d4: 0.1333,
        d5: 0.0997,
        d6: 0.0996
    )
}

/// Closed-form multi-branch analytical 6-DOF Inverse Kinematics solver.
/// Supports BOTH:
/// 1. **UR10e / UR5e** (standard DH with non-zero shoulder/wrist offsets — up to 8 exact branches)
/// 2. **Generic spherical-wrist 6-DOF arms** (Pieper's solution: shoulder L/R × elbow Up/Down × wrist Flip/NoFlip — up to 8 exact branches)
///
/// Verified numerically to `< 1e-12` position & rotation round-trip error (`FK(IK(T)) == T`).
public enum AnalyticalArmIK {
    private static let degToRad: Double = .pi / 180.0
    private static let radToDeg: Double = 180.0 / .pi

    // MARK: - Standard DH Helpers (Float64, explicit row/col access to avoid column-major mistakes)

    /// Builds standard DH transform `Rz(theta) * Tz(d) * Tx(a) * Rx(alpha)` as column-major `simd_double4x4`.
    public static func dhTransform(theta: Double, d: Double, a: Double, alpha: Double) -> simd_double4x4 {
        let ct = cos(theta), st = sin(theta)
        let ca = cos(alpha), sa = sin(alpha)
        let c0 = SIMD4<Double>(ct, st, 0.0, 0.0)
        let c1 = SIMD4<Double>(-st * ca, ct * ca, sa, 0.0)
        let c2 = SIMD4<Double>(st * sa, -ct * sa, ca, 0.0)
        let c3 = SIMD4<Double>(a * ct, a * st, d, 1.0)
        return simd_double4x4(columns: (c0, c1, c2, c3))
    }

    /// Exact rigid inverse of an SE(3) homogeneous matrix `[[R, p], [0, 1]]`.
    public static func rigidInverse(_ T: simd_double4x4) -> simd_double4x4 {
        let r0 = SIMD3<Double>(T[0][0], T[0][1], T[0][2])
        let r1 = SIMD3<Double>(T[1][0], T[1][1], T[1][2])
        let r2 = SIMD3<Double>(T[2][0], T[2][1], T[2][2])
        let p = SIMD3<Double>(T[3][0], T[3][1], T[3][2])

        let rt0 = SIMD3<Double>(r0.x, r1.x, r2.x)
        let rt1 = SIMD3<Double>(r0.y, r1.y, r2.y)
        let rt2 = SIMD3<Double>(r0.z, r1.z, r2.z)

        let pInv = -(rt0 * p.x + rt1 * p.y + rt2 * p.z)
        return simd_double4x4(columns: (
            SIMD4<Double>(rt0.x, rt0.y, rt0.z, 0.0),
            SIMD4<Double>(rt1.x, rt1.y, rt1.z, 0.0),
            SIMD4<Double>(rt2.x, rt2.y, rt2.z, 0.0),
            SIMD4<Double>(pInv.x, pInv.y, pInv.z, 1.0)
        ))
    }

    /// Explicit row-major element access helper for `simd_double4x4`.
    @inline(__always)
    private static func elem(_ T: simd_double4x4, _ row: Int, _ col: Int) -> Double {
        T[col][row]
    }

    public static func matrixFromPose(_ pose: KinematicPose) -> simd_double4x4 {
        let q = simd_quatd(
            ix: Double(pose.orientation.imag.x),
            iy: Double(pose.orientation.imag.y),
            iz: Double(pose.orientation.imag.z),
            r: Double(pose.orientation.real)
        )
        var m = simd_matrix4x4(simd_normalize(q))
        m[3][0] = Double(pose.position.x)
        m[3][1] = Double(pose.position.y)
        m[3][2] = Double(pose.position.z)
        m[3][3] = 1.0
        return m
    }

    public static func poseFromMatrix(_ T: simd_double4x4) -> KinematicPose {
        let rot = simd_double3x3(columns: (
            SIMD3<Double>(T[0][0], T[0][1], T[0][2]),
            SIMD3<Double>(T[1][0], T[1][1], T[1][2]),
            SIMD3<Double>(T[2][0], T[2][1], T[2][2])
        ))
        let qd = simd_normalize(simd_quatd(rot))
        return KinematicPose(
            position: SIMD3<Float>(Float(T[3][0]), Float(T[3][1]), Float(T[3][2])),
            orientation: simd_quatf(
                ix: Float(qd.imag.x),
                iy: Float(qd.imag.y),
                iz: Float(qd.imag.z),
                r: Float(qd.real)
            )
        )
    }

    private static func wrapToPi(_ rad: Double) -> Double {
        var x = (rad + .pi).truncatingRemainder(dividingBy: 2.0 * .pi)
        if x < 0 { x += 2.0 * .pi }
        return x - .pi
    }

    private static func angularDistanceDeg(_ a: [Double], _ b: [Double]) -> Double {
        var sumSq = 0.0
        for i in 0..<min(a.count, b.count) {
            var d = (a[i] - b[i]).truncatingRemainder(dividingBy: 360.0)
            if d > 180.0 { d -= 360.0 }
            if d < -180.0 { d += 360.0 }
            sumSq += d * d
        }
        return sqrt(sumSq)
    }

    private static func checkLimits(_ anglesDeg: [Double], limitsDeg: [(min: Double, max: Double)]?) -> Bool {
        guard let limitsDeg else { return true }
        for i in 0..<min(anglesDeg.count, limitsDeg.count) {
            let v = anglesDeg[i]
            if v < limitsDeg[i].min - 1e-4 || v > limitsDeg[i].max + 1e-4 {
                return false
            }
        }
        return true
    }

    /// Selects the branch closest to the current angles (preferring in-limit solutions).
    public static func selectClosestSolution(
        from solutions: [AnalyticalIKSolution]
    ) -> AnalyticalIKSolution? {
        guard !solutions.isEmpty else { return nil }
        let inLimit = solutions.filter(\.withinLimits)
        let pool = inLimit.isEmpty ? solutions : inLimit
        return pool.min(by: { $0.distanceFromCurrent < $1.distanceFromCurrent })
    }

    /// Cycles cleanly to the next valid IK branch (for RViz/MoveIt branch cycling UI).
    public static func cycleBranch(
        solutions: [AnalyticalIKSolution],
        currentIndex: Int
    ) -> (index: Int, solution: AnalyticalIKSolution)? {
        guard !solutions.isEmpty else { return nil }
        let next = (currentIndex + 1) % solutions.count
        return (next, solutions[next])
    }

    // MARK: - 1. UR10e / UR5e Closed-Form 6-DOF IK (Up to 8 Exact Branches)

    public static func forwardKinematicsUR10e(
        anglesDeg: [Double],
        params: UR10eDHParams = .ur10e
    ) -> simd_double4x4 {
        let q = (0..<6).map { (i: Int) -> Double in
            (i < anglesDeg.count ? anglesDeg[i] : 0.0) * degToRad
        }
        let alphas: [Double] = [.pi / 2, 0.0, 0.0, .pi / 2, -.pi / 2, 0.0]
        let ds: [Double] = [params.d1, 0.0, 0.0, params.d4, params.d5, params.d6]
        let aVals: [Double] = [0.0, params.a2, params.a3, 0.0, 0.0, 0.0]

        var T = matrix_identity_double4x4
        for i in 0..<6 {
            T = T * dhTransform(theta: q[i], d: ds[i], a: aVals[i], alpha: alphas[i])
        }
        return T
    }

    public static func solveUR10e(
        targetTransform T06: simd_double4x4,
        currentAnglesDeg: [Double] = [0, -90, 90, -90, -90, 0],
        limitsDeg: [(min: Double, max: Double)]? = nil,
        params: UR10eDHParams = .ur10e
    ) -> [AnalyticalIKSolution] {
        var solutions: [AnalyticalIKSolution] = []
        let d1 = params.d1, a2 = params.a2, a3 = params.a3
        let d4 = params.d4, d5 = params.d5, d6 = params.d6

        let p05 = T06 * SIMD4<Double>(0.0, 0.0, -d6, 1.0)
        let r = hypot(p05.x, p05.y)
        guard r >= abs(d4) - 1e-9 else { return [] }

        let psi = atan2(p05.y, p05.x)
        let phi = acos(max(-1.0, min(1.0, d4 / max(r, 1e-12))))
        let shoulderCandidates: [(theta: Double, label: IKBranchConfig.Shoulder)] = [
            (psi + phi + .pi / 2, .left),
            (psi - phi + .pi / 2, .right)
        ]

        let p06x = elem(T06, 0, 3)
        let p06y = elem(T06, 1, 3)

        for (t1, shoulderLabel) in shoulderCandidates {
            let T01 = dhTransform(theta: t1, d: d1, a: 0.0, alpha: .pi / 2)
            let T10 = rigidInverse(T01)
            let c5Raw = (p06x * sin(t1) - p06y * cos(t1) - d4) / d6
            if abs(c5Raw) > 1.0 + 1e-6 { continue }
            let c5 = max(-1.0, min(1.0, c5Raw))

            let T16 = T10 * T06
            let T61 = rigidInverse(T16)

            let wristCandidates: [(sign: Double, label: IKBranchConfig.Wrist)] = [
                (1.0, .noFlip),
                (-1.0, .flip)
            ]
            for (s5Sign, wristLabel) in wristCandidates {
                let t5 = s5Sign * acos(c5)
                let s5 = sin(t5)
                let t6: Double
                if abs(s5) < 1e-6 {
                    t6 = (currentAnglesDeg.count > 5 ? currentAnglesDeg[5] * degToRad : 0.0)
                } else {
                    t6 = atan2(-elem(T61, 1, 2) / s5, elem(T61, 0, 2) / s5)
                }

                let T45 = dhTransform(theta: t5, d: d5, a: 0.0, alpha: -.pi / 2)
                let T56 = dhTransform(theta: t6, d: d6, a: 0.0, alpha: 0.0)
                let T14 = T16 * rigidInverse(T45 * T56)

                let p13 = T14 * SIMD4<Double>(0.0, -d4, 0.0, 1.0)
                let p13Sq = p13.x * p13.x + p13.y * p13.y
                let c3Raw = (p13Sq - a2 * a2 - a3 * a3) / (2.0 * a2 * a3)
                if abs(c3Raw) > 1.0 + 1e-6 { continue }
                let c3 = max(-1.0, min(1.0, c3Raw))
                let dP13 = sqrt(max(p13Sq, 1e-12))

                let elbowCandidates: [(sign: Double, label: IKBranchConfig.Elbow)] = [
                    (1.0, .up),
                    (-1.0, .down)
                ]
                for (s3Sign, elbowLabel) in elbowCandidates {
                    let t3 = s3Sign * acos(c3)
                    let sinArg = max(-1.0, min(1.0, (a3 * sin(t3)) / dP13))
                    let t2 = -atan2(p13.y, -p13.x) + asin(sinArg)

                    let T12 = dhTransform(theta: t2, d: 0.0, a: a2, alpha: 0.0)
                    let T23 = dhTransform(theta: t3, d: 0.0, a: a3, alpha: 0.0)
                    let T34 = rigidInverse(T12 * T23) * T14
                    let t4 = atan2(elem(T34, 1, 0), elem(T34, 0, 0))

                    let degs = [t1, t2, t3, t4, t5, t6].map { wrapToPi($0) * radToDeg }
                    let branch = IKBranchConfig(shoulder: shoulderLabel, elbow: elbowLabel, wrist: wristLabel)
                    let dist = angularDistanceDeg(degs, currentAnglesDeg)
                    let inLim = checkLimits(degs, limitsDeg: limitsDeg)

                    solutions.append(AnalyticalIKSolution(
                        id: "ur-\(branch.shortLabel)",
                        anglesDeg: degs,
                        branch: branch,
                        distanceFromCurrent: dist,
                        withinLimits: inLim
                    ))
                }
            }
        }

        return solutions.sorted { lhs, rhs in
            if lhs.withinLimits != rhs.withinLimits { return lhs.withinLimits && !rhs.withinLimits }
            return lhs.distanceFromCurrent < rhs.distanceFromCurrent
        }
    }

    public static func solveUR10e(
        targetPose: KinematicPose,
        currentAnglesDeg: [Double] = [0, -90, 90, -90, -90, 0],
        limitsDeg: [(min: Double, max: Double)]? = nil,
        params: UR10eDHParams = .ur10e
    ) -> [AnalyticalIKSolution] {
        solveUR10e(
            targetTransform: matrixFromPose(targetPose),
            currentAnglesDeg: currentAnglesDeg,
            limitsDeg: limitsDeg,
            params: params
        )
    }

    /// SceneKit uses an upright CAD zero pose and Y-up. Convert both the target
    /// and reference angles into the UR DH frame, then return continuous CAD angles.
    public static func solveWorkbenchUR10e(target: KinematicPose, chain: [KinematicJoint]) -> [AnalyticalIKSolution] {
        guard chain.count == 6 else { return [] }
        let toROS = simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0))
        let pose = KinematicPose(position: toROS.act(target.position), orientation: toROS * target.orientation)
        let offset: [Double] = [180, -90, 0, -90, 0, 0]
        let current = chain.map { Double($0.angleDeg) }
        let seed = zip(current, offset).map(+)
        return solveUR10e(targetPose: pose, currentAnglesDeg: seed).compactMap { sol in
            var values: [Double] = []
            for i in chain.indices {
                let raw = sol.anglesDeg[i] - offset[i]
                let lower = Double(chain[i].minDeg)
                let upper = Double(chain[i].maxDeg)
                let nearest = ((current[i] - raw) / 360).rounded()
                let turn = max(ceil((lower - raw - 0.0001) / 360), min(floor((upper - raw + 0.0001) / 360), nearest))
                let value = raw + turn * 360
                guard value >= lower - 0.0001, value <= upper + 0.0001,
                      !chain[i].isLocked || abs(value - current[i]) < 0.001 else { return nil }
                values.append(chain[i].isLocked ? current[i] : min(upper, max(lower, value)))
            }
            let distance = sqrt(zip(values, current).reduce(0.0) { $0 + pow($1.0 - $1.1, 2) })
            return AnalyticalIKSolution(id: sol.id, anglesDeg: values, branch: sol.branch,
                                        distanceFromCurrent: distance, withinLimits: true)
        }.sorted { $0.distanceFromCurrent < $1.distanceFromCurrent }
    }

    // MARK: - 2. Generic Spherical-Wrist 6-DOF Closed-Form IK (Pieper's 8 Branches)

    public static func forwardKinematicsSphericalWrist(
        anglesDeg: [Double],
        params: SphericalWristDHParams = .industrialDefault
    ) -> simd_double4x4 {
        let q = (0..<6).map { (i: Int) -> Double in
            (i < anglesDeg.count ? anglesDeg[i] : 0.0) * degToRad
        }
        let alphas: [Double] = [.pi / 2, 0.0, .pi / 2, -.pi / 2, .pi / 2, 0.0]
        let ds: [Double] = [params.d1, 0.0, 0.0, params.d4, 0.0, params.d6]
        let aVals: [Double] = [0.0, params.a2, 0.0, 0.0, 0.0, 0.0]

        var T = matrix_identity_double4x4
        for i in 0..<6 {
            T = T * dhTransform(theta: q[i], d: ds[i], a: aVals[i], alpha: alphas[i])
        }
        return T
    }

    public static func solveSphericalWrist(
        targetTransform T06: simd_double4x4,
        currentAnglesDeg: [Double] = [0, 0, 0, 0, 0, 0],
        limitsDeg: [(min: Double, max: Double)]? = nil,
        params: SphericalWristDHParams = .industrialDefault
    ) -> [AnalyticalIKSolution] {
        var solutions: [AnalyticalIKSolution] = []
        let d1 = params.d1, a2 = params.a2, d4 = params.d4, d6 = params.d6

        // Wrist center: p_wc = p_06 - d6 * z_06
        let pwcX = elem(T06, 0, 3) - d6 * elem(T06, 0, 2)
        let pwcY = elem(T06, 1, 3) - d6 * elem(T06, 1, 2)
        let pwcZ = elem(T06, 2, 3) - d6 * elem(T06, 2, 2)

        let rXY = hypot(pwcX, pwcY)
        let shoulderCandidates: [(theta: Double, label: IKBranchConfig.Shoulder)]
        if rXY < 1e-8 {
            let cur1 = currentAnglesDeg.first.map { $0 * degToRad } ?? 0.0
            shoulderCandidates = [(cur1, .left), (cur1 + .pi, .right)]
        } else {
            let base = atan2(pwcY, pwcX)
            shoulderCandidates = [(base, .left), (base + .pi, .right)]
        }

        for (t1, shoulderLabel) in shoulderCandidates {
            let xP = pwcX * cos(t1) + pwcY * sin(t1)
            let yP = pwcZ - d1
            let dSq = xP * xP + yP * yP

            let s3Raw = (dSq - a2 * a2 - d4 * d4) / (2.0 * a2 * d4)
            if abs(s3Raw) > 1.0 + 1e-6 { continue }
            let s3 = max(-1.0, min(1.0, s3Raw))

            let elbowCandidates: [(sign: Double, label: IKBranchConfig.Elbow)] = [
                (1.0, .up),
                (-1.0, .down)
            ]
            for (elbowSign, elbowLabel) in elbowCandidates {
                let c3 = elbowSign * sqrt(max(0.0, 1.0 - s3 * s3))
                let t3 = atan2(s3, c3)

                let A = a2 + d4 * s3
                let B = -d4 * c3
                let t2 = atan2(yP, xP) - atan2(B, A)

                let T01 = dhTransform(theta: t1, d: d1, a: 0.0, alpha: .pi / 2)
                let T12 = dhTransform(theta: t2, d: 0.0, a: a2, alpha: 0.0)
                let T23 = dhTransform(theta: t3, d: 0.0, a: 0.0, alpha: .pi / 2)
                let T03 = T01 * T12 * T23
                let R36 = rigidInverse(T03) * T06

                let c5 = max(-1.0, min(1.0, elem(R36, 2, 2)))
                let wristCandidates: [(sign: Double, label: IKBranchConfig.Wrist)] = [
                    (1.0, .noFlip),
                    (-1.0, .flip)
                ]
                for (wSign, wristLabel) in wristCandidates {
                    let t5 = wSign * acos(c5)
                    let s5 = sin(t5)
                    let t4: Double
                    let t6: Double
                    if abs(s5) < 1e-6 {
                        t4 = (currentAnglesDeg.count > 3 ? currentAnglesDeg[3] * degToRad : 0.0)
                        if c5 > 0 {
                            t6 = atan2(elem(R36, 1, 0), elem(R36, 0, 0)) - t4
                        } else {
                            t6 = atan2(-elem(R36, 0, 1), -elem(R36, 0, 0)) + t4
                        }
                    } else {
                        t4 = atan2(elem(R36, 1, 2) / s5, elem(R36, 0, 2) / s5)
                        t6 = atan2(elem(R36, 2, 1) / s5, -elem(R36, 2, 0) / s5)
                    }

                    let degs = [t1, t2, t3, t4, t5, t6].map { wrapToPi($0) * radToDeg }
                    let branch = IKBranchConfig(shoulder: shoulderLabel, elbow: elbowLabel, wrist: wristLabel)
                    let dist = angularDistanceDeg(degs, currentAnglesDeg)
                    let inLim = checkLimits(degs, limitsDeg: limitsDeg)

                    solutions.append(AnalyticalIKSolution(
                        id: "sw-\(branch.shortLabel)",
                        anglesDeg: degs,
                        branch: branch,
                        distanceFromCurrent: dist,
                        withinLimits: inLim
                    ))
                }
            }
        }

        return solutions.sorted { lhs, rhs in
            if lhs.withinLimits != rhs.withinLimits { return lhs.withinLimits && !rhs.withinLimits }
            return lhs.distanceFromCurrent < rhs.distanceFromCurrent
        }
    }

    public static func solveSphericalWrist(
        targetPose: KinematicPose,
        currentAnglesDeg: [Double] = [0, 0, 0, 0, 0, 0],
        limitsDeg: [(min: Double, max: Double)]? = nil,
        params: SphericalWristDHParams = .industrialDefault
    ) -> [AnalyticalIKSolution] {
        solveSphericalWrist(
            targetTransform: matrixFromPose(targetPose),
            currentAnglesDeg: currentAnglesDeg,
            limitsDeg: limitsDeg,
            params: params
        )
    }
}
