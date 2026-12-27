import Combine
import Foundation

public struct JointWaypoint: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    /// Joint coordinates keyed by joint ID (degrees for revolute, meters for prismatic).
    public var jointAnglesDeg: [String: Double]
    /// Optional recorded end-effector Cartesian position `[x, y, z]` in meters.
    public var endEffectorPosition: [Double]?
    /// Transition duration from the previous waypoint to this waypoint (seconds).
    public var durationSeconds: Double
    /// Optional hold/dwell duration at this waypoint before moving on (seconds).
    public var dwellSeconds: Double

    public init(
        id: UUID = UUID(),
        name: String,
        jointAnglesDeg: [String: Double],
        endEffectorPosition: [Double]? = nil,
        durationSeconds: Double = 1.5,
        dwellSeconds: Double = 0.0
    ) {
        self.id = id
        self.name = name
        self.jointAnglesDeg = jointAnglesDeg
        self.endEffectorPosition = endEffectorPosition
        self.durationSeconds = max(0.1, durationSeconds)
        self.dwellSeconds = max(0.0, dwellSeconds)
    }
}

public enum TrajectoryProfile: String, CaseIterable, Identifiable, Codable, Sendable {
    case quinticPolynomial = "quintic"
    case trapezoidalVelocity = "trapezoidal"

    public var id: String { rawValue }

    public var localizedLabel: String {
        switch self {
        case .quinticPolynomial: return L10n.bi("五次多项式", "Quintic")
        case .trapezoidalVelocity: return L10n.bi("梯形加减速", "Trapezoidal")
        }
    }
}

public struct TrajectorySample: Equatable, Sendable {
    public let time: Double
    public let positions: [String: Double]
    public let velocities: [String: Double]
    public let accelerations: [String: Double]
    public let segmentIndex: Int

    public init(
        time: Double,
        positions: [String: Double],
        velocities: [String: Double] = [:],
        accelerations: [String: Double] = [:],
        segmentIndex: Int = 0
    ) {
        self.time = time
        self.positions = positions
        self.velocities = velocities
        self.accelerations = accelerations
        self.segmentIndex = segmentIndex
    }
}

public struct PlannedTrajectory: Equatable, Sendable {
    public let profile: TrajectoryProfile
    public let jointIDs: [String]
    public let totalDuration: Double
    public let sampleRateHz: Double
    public let samples: [TrajectorySample]
    public let waypoints: [JointWaypoint]

    public func sample(at time: Double) -> TrajectorySample {
        guard let first = samples.first, let last = samples.last else {
            return TrajectorySample(time: 0, positions: [:])
        }
        if time <= 0 { return first }
        if time >= totalDuration { return last }

        // Binary search for bracketing samples
        var lo = 0
        var hi = samples.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if samples[mid].time <= time {
                lo = mid
            } else {
                hi = mid
            }
        }
        let a = samples[lo]
        let b = samples[hi]
        let dt = max(1e-9, b.time - a.time)
        let u = max(0.0, min(1.0, (time - a.time) / dt))

        var pos: [String: Double] = [:]
        var vel: [String: Double] = [:]
        var acc: [String: Double] = [:]
        for id in jointIDs {
            let p0 = a.positions[id] ?? 0
            let p1 = b.positions[id] ?? p0
            let v0 = a.velocities[id] ?? 0
            let v1 = b.velocities[id] ?? v0
            let a0 = a.accelerations[id] ?? 0
            let a1 = b.accelerations[id] ?? a0
            pos[id] = p0 + (p1 - p0) * u
            vel[id] = v0 + (v1 - v0) * u
            acc[id] = a0 + (a1 - a0) * u
        }
        return TrajectorySample(time: time, positions: pos, velocities: vel, accelerations: acc, segmentIndex: a.segmentIndex)
    }
}

/// Mini-MoveIt time-parameterized trajectory planner supporting C²-continuous quintic polynomials
/// and bounded-acceleration trapezoidal velocity profiles with optional waypoint dwell holds.
public enum TrajectoryPlanner {
    /// Evaluates normalized quintic polynomial time-scaling `s(t), s'(t), s''(t)` on `[0, duration]`.
    /// Satisfies: `s(0)=0, s(T)=1, s'(0)=s'(T)=0, s''(0)=s''(T)=0`.
    public static func quinticScaling(t: Double, duration: Double) -> (s: Double, ds: Double, dds: Double) {
        let T = max(1e-6, duration)
        let tau = max(0.0, min(1.0, t / T))
        let t2 = tau * tau
        let t3 = t2 * tau
        let t4 = t3 * tau
        let t5 = t4 * tau

        let s = 10.0 * t3 - 15.0 * t4 + 6.0 * t5
        let ds = (30.0 * t2 - 60.0 * t3 + 30.0 * t4) / T
        let dds = (60.0 * tau - 180.0 * t2 + 120.0 * t3) / (T * T)
        return (s, ds, dds)
    }

    /// Evaluates normalized symmetric trapezoidal velocity profile `s(t), s'(t), s''(t)` on `[0, duration]`.
    /// `blendFraction` is the fraction of `duration` spent accelerating (and symmetrically decelerating),
    /// clamped to `[0.05, 0.5]` (0.5 yields a triangular profile).
    public static func trapezoidalScaling(
        t: Double,
        duration: Double,
        blendFraction: Double = 0.25
    ) -> (s: Double, ds: Double, dds: Double) {
        let T = max(1e-6, duration)
        let time = max(0.0, min(T, t))
        let alpha = max(0.05, min(0.5, blendFraction))
        let tb = alpha * T
        // Area of trapezoid = v_max * (T - tb) = 1
        let vMax = 1.0 / (T - tb)
        let aMax = vMax / tb

        if time <= tb {
            let s = 0.5 * aMax * time * time
            let ds = aMax * time
            return (s, ds, aMax)
        } else if time <= T - tb {
            let s = 0.5 * aMax * tb * tb + vMax * (time - tb)
            return (s, vMax, 0.0)
        } else {
            let tr = T - time
            let s = 1.0 - 0.5 * aMax * tr * tr
            let ds = aMax * tr
            return (s, ds, -aMax)
        }
    }

    /// Generates a smooth, uniformly sampled multi-waypoint trajectory.
    public static func plan(
        waypoints: [JointWaypoint],
        profile: TrajectoryProfile = .quinticPolynomial,
        sampleRateHz: Double = 30.0,
        jointIDs: [String]? = nil,
        trapezoidalBlendFraction: Double = 0.25
    ) -> PlannedTrajectory? {
        guard waypoints.count >= 2 else { return nil }
        let hz = max(5.0, min(120.0, sampleRateHz))
        let dt = 1.0 / hz

        let resolvedJointIDs: [String]
        if let jointIDs, !jointIDs.isEmpty {
            resolvedJointIDs = jointIDs
        } else {
            var set = Set<String>()
            for wp in waypoints {
                set.formUnion(wp.jointAnglesDeg.keys)
            }
            resolvedJointIDs = set.sorted()
        }

        // Build segment timeline: initial dwell + (transition_i, dwell_i)
        struct Segment {
            let index: Int
            let startTime: Double
            let duration: Double
            let startPos: [String: Double]
            let endPos: [String: Double]
            let isDwell: Bool
        }

        var segments: [Segment] = []
        var cursorTime = 0.0

        if waypoints[0].dwellSeconds > 1e-6 {
            segments.append(Segment(
                index: 0,
                startTime: cursorTime,
                duration: waypoints[0].dwellSeconds,
                startPos: waypoints[0].jointAnglesDeg,
                endPos: waypoints[0].jointAnglesDeg,
                isDwell: true
            ))
            cursorTime += waypoints[0].dwellSeconds
        }

        for i in 1..<waypoints.count {
            let prev = waypoints[i - 1]
            let cur = waypoints[i]
            let segDur = max(0.1, cur.durationSeconds)
            segments.append(Segment(
                index: i - 1,
                startTime: cursorTime,
                duration: segDur,
                startPos: prev.jointAnglesDeg,
                endPos: cur.jointAnglesDeg,
                isDwell: false
            ))
            cursorTime += segDur

            if cur.dwellSeconds > 1e-6 {
                segments.append(Segment(
                    index: i,
                    startTime: cursorTime,
                    duration: cur.dwellSeconds,
                    startPos: cur.jointAnglesDeg,
                    endPos: cur.jointAnglesDeg,
                    isDwell: true
                ))
                cursorTime += cur.dwellSeconds
            }
        }

        let totalDuration = cursorTime
        guard totalDuration.isFinite, totalDuration > 1e-6, hz.isFinite,
              totalDuration * hz <= 36_000,
              totalDuration * hz * Double(resolvedJointIDs.count) <= 600_000 else { return nil }

        let sampleCount = max(2, Int(ceil(totalDuration / dt)) + 1)
        var samples: [TrajectorySample] = []
        samples.reserveCapacity(sampleCount)

        for k in 0..<sampleCount {
            let t = min(totalDuration, Double(k) * dt)
            let seg = segments.last(where: { t >= $0.startTime - 1e-9 }) ?? segments[0]
            let localT = max(0.0, min(seg.duration, t - seg.startTime))

            var pos: [String: Double] = [:]
            var vel: [String: Double] = [:]
            var acc: [String: Double] = [:]

            if seg.isDwell {
                for id in resolvedJointIDs {
                    pos[id] = seg.startPos[id] ?? 0
                    vel[id] = 0
                    acc[id] = 0
                }
            } else {
                let scaling: (s: Double, ds: Double, dds: Double)
                switch profile {
                case .quinticPolynomial:
                    scaling = quinticScaling(t: localT, duration: seg.duration)
                case .trapezoidalVelocity:
                    scaling = trapezoidalScaling(t: localT, duration: seg.duration, blendFraction: trapezoidalBlendFraction)
                }

                for id in resolvedJointIDs {
                    let q0 = seg.startPos[id] ?? 0
                    let q1 = seg.endPos[id] ?? q0
                    let dq = q1 - q0
                    pos[id] = q0 + dq * scaling.s
                    vel[id] = dq * scaling.ds
                    acc[id] = dq * scaling.dds
                }
            }

            samples.append(TrajectorySample(
                time: t,
                positions: pos,
                velocities: vel,
                accelerations: acc,
                segmentIndex: seg.index
            ))
        }

        // Guarantee exact final waypoint coordinate
        if let lastSample = samples.last, let lastWP = waypoints.last, lastSample.time < totalDuration - 1e-9 {
            samples.append(TrajectorySample(
                time: totalDuration,
                positions: lastWP.jointAnglesDeg,
                velocities: Dictionary(resolvedJointIDs.map { ($0, 0.0) }, uniquingKeysWith: { first, _ in first }),
                accelerations: Dictionary(resolvedJointIDs.map { ($0, 0.0) }, uniquingKeysWith: { first, _ in first }),
                segmentIndex: max(0, waypoints.count - 2)
            ))
        }

        return PlannedTrajectory(
            profile: profile,
            jointIDs: resolvedJointIDs,
            totalDuration: totalDuration,
            sampleRateHz: hz,
            samples: samples,
            waypoints: waypoints
        )
    }

    // MARK: - Waypoint Sequence Manipulation Helpers

    public static func reorder(_ waypoints: [JointWaypoint], from index: Int, to destination: Int) -> [JointWaypoint] {
        guard waypoints.indices.contains(index), waypoints.indices.contains(destination), index != destination else {
            return waypoints
        }
        var copy = waypoints
        let item = copy.remove(at: index)
        copy.insert(item, at: destination)
        return copy
    }

    public static func moveUp(_ waypoints: [JointWaypoint], id: UUID) -> [JointWaypoint] {
        guard let idx = waypoints.firstIndex(where: { $0.id == id }), idx > 0 else { return waypoints }
        return reorder(waypoints, from: idx, to: idx - 1)
    }

    public static func moveDown(_ waypoints: [JointWaypoint], id: UUID) -> [JointWaypoint] {
        guard let idx = waypoints.firstIndex(where: { $0.id == id }), idx + 1 < waypoints.count else { return waypoints }
        return reorder(waypoints, from: idx, to: idx + 1)
    }

    public static func delete(_ waypoints: [JointWaypoint], id: UUID) -> [JointWaypoint] {
        waypoints.filter { $0.id != id }
    }
}

/// Live 30Hz playback engine that drives SceneKit 3D + BLE/Wi-Fi/ROS hardware outputs from a `PlannedTrajectory`.
@MainActor
public final class TrajectoryPlaybackController: ObservableObject {
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var currentTime: Double = 0.0
    @Published public private(set) var totalDuration: Double = 0.0
    @Published public private(set) var activeSegmentIndex: Int = 0
    @Published public private(set) var loopEnabled: Bool = false

    public var progress: Double {
        guard totalDuration > 1e-6 else { return 0 }
        return max(0, min(1, currentTime / totalDuration))
    }

    private var timer: Timer?
    private var activeTrajectory: PlannedTrajectory?
    private var startWallTime: TimeInterval?
    private var baseOffsetTime: Double = 0
    private var onSampleCallback: ((TrajectorySample, Bool) -> Void)?
    private var onCompleteCallback: (() -> Void)?

    public init() {}

    public func setLoop(_ enabled: Bool) {
        loopEnabled = enabled
    }

    public func play(
        trajectory: PlannedTrajectory,
        onSample: @escaping (TrajectorySample, Bool) -> Void,
        onComplete: (() -> Void)? = nil
    ) {
        stopTimerOnly()
        activeTrajectory = trajectory
        totalDuration = trajectory.totalDuration
        onSampleCallback = onSample
        onCompleteCallback = onComplete
        if currentTime >= totalDuration - 1e-3 {
            currentTime = 0
        }
        baseOffsetTime = currentTime
        startWallTime = ProcessInfo.processInfo.systemUptime
        isPlaying = true

        let interval = 1.0 / max(10.0, min(60.0, trajectory.sampleRateHz))
        let clock = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.tick()
            }
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    public func pause() {
        stopTimerOnly()
        isPlaying = false
    }

    public func stop() {
        stopTimerOnly()
        isPlaying = false
        currentTime = 0
        activeSegmentIndex = 0
    }

    public func seek(to progress: Double, trajectory: PlannedTrajectory, onSample: @escaping (TrajectorySample, Bool) -> Void) {
        activeTrajectory = trajectory
        totalDuration = trajectory.totalDuration
        let clamped = max(0, min(1, progress))
        currentTime = clamped * trajectory.totalDuration
        baseOffsetTime = currentTime
        startWallTime = ProcessInfo.processInfo.systemUptime
        let sample = trajectory.sample(at: currentTime)
        activeSegmentIndex = sample.segmentIndex
        onSample(sample, !isPlaying)
    }

    private func tick() {
        guard let traj = activeTrajectory, let start = startWallTime else {
            pause()
            return
        }
        var elapsed = baseOffsetTime + (ProcessInfo.processInfo.systemUptime - start)
        if elapsed >= traj.totalDuration {
            if loopEnabled {
                elapsed = elapsed.truncatingRemainder(dividingBy: max(1e-6, traj.totalDuration))
                baseOffsetTime = elapsed
                startWallTime = ProcessInfo.processInfo.systemUptime
            } else {
                currentTime = traj.totalDuration
                let finalSample = traj.sample(at: traj.totalDuration)
                activeSegmentIndex = finalSample.segmentIndex
                onSampleCallback?(finalSample, true)
                let completion = onCompleteCallback
                stopTimerOnly()
                isPlaying = false
                completion?()
                return
            }
        }
        currentTime = elapsed
        let sample = traj.sample(at: elapsed)
        activeSegmentIndex = sample.segmentIndex
        onSampleCallback?(sample, false)
    }

    private func stopTimerOnly() {
        timer?.invalidate()
        timer = nil
        activeTrajectory = nil
        onSampleCallback = nil
        onCompleteCallback = nil
    }
}
