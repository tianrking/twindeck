import Foundation
import simd

public struct RRTConnectOptions: Equatable, Sendable {
    public var maxIterations: Int
    /// Maximum step length in joint-space L2 norm (degrees).
    public var stepSizeDeg: Double
    /// Resolution for collision-checking edges between two configurations (degrees).
    public var edgeCheckStepDeg: Double
    /// Number of shortcutting iterations after finding a raw path.
    public var smoothingIterations: Int
    /// Probability `[0, 1]` of sampling directly toward the other tree's target node.
    public var goalBias: Double
    /// Deterministic RNG seed for reproducible unit tests (nil = random).
    public var seed: UInt64?

    public init(
        maxIterations: Int = 600,
        stepSizeDeg: Double = 18.0,
        edgeCheckStepDeg: Double = 6.0,
        smoothingIterations: Int = 40,
        goalBias: Double = 0.15,
        seed: UInt64? = nil
    ) {
        self.maxIterations = max(10, maxIterations)
        self.stepSizeDeg = max(1.0, stepSizeDeg)
        self.edgeCheckStepDeg = max(0.5, edgeCheckStepDeg)
        self.smoothingIterations = max(0, smoothingIterations)
        self.goalBias = max(0.0, min(1.0, goalBias))
        self.seed = seed
    }
}

public struct RRTConnectResult: Equatable, Sendable {
    public let success: Bool
    /// Ordered collision-free joint configurations from start to goal (empty on failure).
    public let path: [[Double]]
    public let iterations: Int
    public let treeSizeStart: Int
    public let treeSizeGoal: Int
    public let failureReason: String?

    /// Converts the planned joint-space path into `JointWaypoint`s ready for `TrajectoryPlanner`.
    public func toWaypoints(jointIDs: [String], segmentDurationSeconds: Double = 0.65) -> [JointWaypoint] {
        path.enumerated().map { idx, q in
            var map: [String: Double] = [:]
            for (jIdx, jID) in jointIDs.enumerated() where jIdx < q.count {
                map[jID] = q[jIdx]
            }
            let name = idx == 0 ? "Start" : (idx == path.count - 1 ? "Goal" : "RRT-\(idx)")
            return JointWaypoint(name: name, jointAnglesDeg: map, durationSeconds: segmentDurationSeconds)
        }
    }
}

/// Classic MoveIt / OMPL bidirectional **RRT-Connect** collision-free joint-space motion planner
/// (Kuffner & LaValle, ICRA 2000) with random-pair path shortcutting/smoothing.
public enum RRTConnectPlanner {
    private struct Node {
        let config: [Double]
        let parent: Int?
    }

    private struct SeededRNG {
        var state: UInt64
        init(seed: UInt64) { self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
        mutating func nextDouble() -> Double {
            // SplitMix64
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            return Double(z >> 11) / Double(1 << 53)
        }
    }

    public static func plan(
        start: [Double],
        goal: [Double],
        lowerBounds: [Double],
        upperBounds: [Double],
        isStateValid: ([Double]) -> Bool,
        options: RRTConnectOptions = RRTConnectOptions()
    ) -> RRTConnectResult {
        let dim = start.count
        guard dim > 0, goal.count == dim, lowerBounds.count == dim, upperBounds.count == dim else {
            return RRTConnectResult(success: false, path: [], iterations: 0, treeSizeStart: 0, treeSizeGoal: 0, failureReason: "Dimension mismatch")
        }

        guard options.maxIterations > 0, options.stepSizeDeg > 0, options.edgeCheckStepDeg > 0,
              (0..<dim).allSatisfy({ start[$0].isFinite && goal[$0].isFinite &&
                  lowerBounds[$0].isFinite && upperBounds[$0].isFinite && lowerBounds[$0] <= upperBounds[$0] }) else {
            return RRTConnectResult(success: false, path: [], iterations: 0, treeSizeStart: 0, treeSizeGoal: 0, failureReason: "Invalid joint range or planner options")
        }
        let clampedStart = clamp(start, lo: lowerBounds, hi: upperBounds)
        let clampedGoal = clamp(goal, lo: lowerBounds, hi: upperBounds)

        guard isStateValid(clampedStart) else {
            return RRTConnectResult(success: false, path: [], iterations: 0, treeSizeStart: 0, treeSizeGoal: 0, failureReason: "Start configuration is in collision")
        }
        guard isStateValid(clampedGoal) else {
            return RRTConnectResult(success: false, path: [], iterations: 0, treeSizeStart: 0, treeSizeGoal: 0, failureReason: "Goal configuration is in collision")
        }

        // Fast path: direct straight-line connection in joint space
        if isEdgeValid(from: clampedStart, to: clampedGoal, stepDeg: options.edgeCheckStepDeg, isStateValid: isStateValid) {
            return RRTConnectResult(
                success: true,
                path: [clampedStart, clampedGoal],
                iterations: 0,
                treeSizeStart: 1,
                treeSizeGoal: 1,
                failureReason: nil
            )
        }

        var rng = SeededRNG(seed: options.seed ?? UInt64.random(in: 1...UInt64.max))
        var treeA = [Node(config: clampedStart, parent: nil)]
        var treeB = [Node(config: clampedGoal, parent: nil)]
        var swapped = false

        for iter in 1...options.maxIterations {
            let sample: [Double]
            if rng.nextDouble() < options.goalBias {
                sample = treeB.last?.config ?? clampedGoal
            } else {
                sample = (0..<dim).map { i in
                    lowerBounds[i] + rng.nextDouble() * max(0.0, upperBounds[i] - lowerBounds[i])
                }
            }

            guard let (extIdx, extStatus) = extend(
                tree: &treeA,
                toward: sample,
                stepSize: options.stepSizeDeg,
                edgeStep: options.edgeCheckStepDeg,
                lo: lowerBounds,
                hi: upperBounds,
                isStateValid: isStateValid
            ), extStatus != .trapped else {
                swap(&treeA, &treeB)
                swapped.toggle()
                continue
            }

            let targetConfig = treeA[extIdx].config
            if let connectIdx = connect(
                tree: &treeB,
                toward: targetConfig,
                stepSize: options.stepSizeDeg,
                edgeStep: options.edgeCheckStepDeg,
                lo: lowerBounds,
                hi: upperBounds,
                isStateValid: isStateValid
            ) {
                let pathA = extractPath(from: treeA, nodeIndex: extIdx)
                let pathB = extractPath(from: treeB, nodeIndex: connectIdx)
                let combined: [[Double]]
                if !swapped {
                    combined = pathA + pathB.reversed().dropFirst()
                } else {
                    combined = pathB + pathA.reversed().dropFirst()
                }
                let smoothed = shortcutSmooth(
                    path: combined,
                    iterations: options.smoothingIterations,
                    edgeStep: options.edgeCheckStepDeg,
                    isStateValid: isStateValid,
                    rng: &rng
                )
                return RRTConnectResult(
                    success: true,
                    path: smoothed,
                    iterations: iter,
                    treeSizeStart: swapped ? treeB.count : treeA.count,
                    treeSizeGoal: swapped ? treeA.count : treeB.count,
                    failureReason: nil
                )
            }

            swap(&treeA, &treeB)
            swapped.toggle()
        }

        return RRTConnectResult(
            success: false,
            path: [],
            iterations: options.maxIterations,
            treeSizeStart: swapped ? treeB.count : treeA.count,
            treeSizeGoal: swapped ? treeA.count : treeB.count,
            failureReason: "Exceeded max iterations without finding collision-free path"
        )
    }

    /// Use a common planning scale (1 mm per degree-equivalent) for mixed
    /// prismatic and rotary chains. Collision tests and results use native coordinates.
    public static func planRig(
        _ rig: CustomRigSpec, specs: [JointAxisSpec], start: [String: Double],
        goal: [String: Double], lockedIDs: Set<String>, options: RRTConnectOptions = RRTConnectOptions()
    ) -> RRTConnectResult {
        let model = CollisionChecker.generatePrimitives(from: rig)
        let scale = specs.map { $0.unit == "m" ? 1000.0 : 1.0 }
        let q0 = specs.indices.map { (start[specs[$0].id] ?? specs[$0].defaultValue ?? 0) * scale[$0] }
        let q1 = specs.indices.map { i in
            lockedIDs.contains(specs[i].id) ? q0[i] : goal[specs[i].id].map { $0 * scale[i] } ?? q0[i]
        }
        let lo = specs.indices.map { lockedIDs.contains(specs[$0].id) ? q0[$0] : specs[$0].min * scale[$0] }
        let hi = specs.indices.map { lockedIDs.contains(specs[$0].id) ? q0[$0] : specs[$0].max * scale[$0] }
        let result = plan(start: q0, goal: q1, lowerBounds: lo, upperBounds: hi, isStateValid: { q in
            var values = start
            for i in specs.indices { values[specs[i].id] = q[i] / scale[i] }
            return !CollisionChecker.checkCustomRig(rig, jointValues: values, collisionModel: model).hasCollision
        }, options: options)
        let path = result.path.map { zip($0, scale).map(/) }
        return RRTConnectResult(success: result.success, path: path, iterations: result.iterations,
                                treeSizeStart: result.treeSizeStart, treeSizeGoal: result.treeSizeGoal,
                                failureReason: result.failureReason)
    }

    /// Convenience helper wiring `RRTConnectPlanner` directly to `CollisionChecker.checkArmChain`.
    public static func planArmChain(
        joints: [KinematicJoint],
        goalAnglesDeg: [String: Double],
        lockedIDs: Set<String> = [],
        basePosition: SIMD3<Float> = SIMD3<Float>(0, 0.14, 0),
        floorY: Float? = 0.0,
        options: RRTConnectOptions = RRTConnectOptions()
    ) -> RRTConnectResult {
        let start = joints.map { Double($0.angleDeg) }
        let goal = joints.map { j -> Double in
            lockedIDs.contains(j.id) ? Double(j.angleDeg) : (goalAnglesDeg[j.id] ?? Double(j.angleDeg))
        }
        let lo = joints.map { j -> Double in
            lockedIDs.contains(j.id) ? Double(j.angleDeg) : Double(j.minDeg)
        }
        let hi = joints.map { j -> Double in
            lockedIDs.contains(j.id) ? Double(j.angleDeg) : Double(j.maxDeg)
        }

        return plan(
            start: start,
            goal: goal,
            lowerBounds: lo,
            upperBounds: hi,
            isStateValid: { q in
                var test = joints
                for i in 0..<test.count { test[i].angleDeg = Float(q[i]) }
                return !CollisionChecker.checkArmChain(joints: test, basePosition: basePosition, floorY: floorY).hasCollision
            },
            options: options
        )
    }

    private enum ExtendStatus {
        case reached
        case advanced
        case trapped
    }

    private static func extend(
        tree: inout [Node],
        toward target: [Double],
        stepSize: Double,
        edgeStep: Double,
        lo: [Double],
        hi: [Double],
        isStateValid: ([Double]) -> Bool
    ) -> (index: Int, status: ExtendStatus)? {
        let nearestIdx = nearestIndex(in: tree, to: target)
        let nearest = tree[nearestIdx].config
        let dist = distance(nearest, target)
        if dist < 1e-6 { return (nearestIdx, .reached) }

        let next: [Double]
        let status: ExtendStatus
        if dist <= stepSize {
            next = clamp(target, lo: lo, hi: hi)
            status = .reached
        } else {
            let ratio = stepSize / dist
            next = clamp(zip(nearest, target).map { $0 + ($1 - $0) * ratio }, lo: lo, hi: hi)
            status = .advanced
        }

        guard isEdgeValid(from: nearest, to: next, stepDeg: edgeStep, isStateValid: isStateValid) else {
            return (nearestIdx, .trapped)
        }
        tree.append(Node(config: next, parent: nearestIdx))
        return (tree.count - 1, status)
    }

    private static func connect(
        tree: inout [Node],
        toward target: [Double],
        stepSize: Double,
        edgeStep: Double,
        lo: [Double],
        hi: [Double],
        isStateValid: ([Double]) -> Bool
    ) -> Int? {
        for _ in 0..<64 {
            guard let (idx, status) = extend(
                tree: &tree,
                toward: target,
                stepSize: stepSize,
                edgeStep: edgeStep,
                lo: lo,
                hi: hi,
                isStateValid: isStateValid
            ) else { return nil }
            switch status {
            case .reached: return idx
            case .trapped: return nil
            case .advanced: continue
            }
        }
        return nil
    }

    private static func shortcutSmooth(
        path: [[Double]],
        iterations: Int,
        edgeStep: Double,
        isStateValid: ([Double]) -> Bool,
        rng: inout SeededRNG
    ) -> [[Double]] {
        var current = path
        guard current.count >= 3, iterations > 0 else { return current }
        for _ in 0..<iterations {
            guard current.count >= 3 else { break }
            let i = Int(rng.nextDouble() * Double(current.count - 2))
            let j = i + 2 + Int(rng.nextDouble() * Double(current.count - 2 - i))
            guard j < current.count else { continue }
            if isEdgeValid(from: current[i], to: current[j], stepDeg: edgeStep, isStateValid: isStateValid) {
                current.removeSubrange((i + 1)..<j)
            }
        }
        return current
    }

    private static func isEdgeValid(
        from a: [Double],
        to b: [Double],
        stepDeg: Double,
        isStateValid: ([Double]) -> Bool
    ) -> Bool {
        let d = distance(a, b)
        guard d.isFinite, d / stepDeg <= 100_000 else { return false }
        let steps = max(1, Int(ceil(d / stepDeg)))
        for k in 1...steps {
            let t = Double(k) / Double(steps)
            let q = zip(a, b).map { $0 + ($1 - $0) * t }
            if !isStateValid(q) { return false }
        }
        return true
    }

    private static func extractPath(from tree: [Node], nodeIndex: Int) -> [[Double]] {
        var out: [[Double]] = []
        var cur: Int? = nodeIndex
        while let idx = cur {
            out.append(tree[idx].config)
            cur = tree[idx].parent
        }
        return out.reversed()
    }

    private static func nearestIndex(in tree: [Node], to q: [Double]) -> Int {
        var bestIdx = 0
        var bestDistSq = Double.greatestFiniteMagnitude
        for (i, n) in tree.enumerated() {
            var sumSq = 0.0
            for k in 0..<q.count {
                let d = n.config[k] - q[k]
                sumSq += d * d
            }
            if sumSq < bestDistSq {
                bestDistSq = sumSq
                bestIdx = i
            }
        }
        return bestIdx
    }

    private static func distance(_ a: [Double], _ b: [Double]) -> Double {
        var sumSq = 0.0
        for i in 0..<min(a.count, b.count) {
            let d = a[i] - b[i]
            sumSq += d * d
        }
        return sqrt(sumSq)
    }

    private static func clamp(_ q: [Double], lo: [Double], hi: [Double]) -> [Double] {
        (0..<q.count).map { max(lo[$0], min(hi[$0], q[$0])) }
    }
}
