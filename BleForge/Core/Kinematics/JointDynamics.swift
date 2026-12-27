import Foundation

public struct JointServoParams: Equatable, Sendable {
    public var kp: Double
    public var kd: Double
    public var damping: Double
    public var inertia: Double
    public var maxVelocityDegPerSec: Double
    public var maxTorqueNm: Double
    public var gravityTorqueNm: Double

    public init(
        kp: Double = 32.0,
        kd: Double = 6.5,
        damping: Double = 1.2,
        inertia: Double = 0.8,
        maxVelocityDegPerSec: Double = 180.0,
        maxTorqueNm: Double = 120.0,
        gravityTorqueNm: Double = 0.0
    ) {
        self.kp = kp
        self.kd = kd
        self.damping = damping
        self.inertia = max(0.05, inertia)
        self.maxVelocityDegPerSec = max(1.0, maxVelocityDegPerSec)
        self.maxTorqueNm = max(0.1, maxTorqueNm)
        self.gravityTorqueNm = gravityTorqueNm
    }
}

public struct JointDynamicState: Equatable, Sendable {
    public var positionDeg: Double
    public var velocityDegPerSec: Double
    public var effortNm: Double

    public init(positionDeg: Double = 0, velocityDegPerSec: Double = 0, effortNm: Double = 0) {
        self.positionDeg = positionDeg
        self.velocityDegPerSec = velocityDegPerSec
        self.effortNm = effortNm
    }
}

/// Classic Gazebo-style second-order joint servo dynamics (`ros_control` effort/PID + viscous damping + gravity compensation).
public enum JointDynamics {
    /// Computes clamped PD + gravity-compensation torque `τ = Kp*(q_d - q) + Kd*(qd_d - qd) + g(q)`.
    public static func computePDTorque(
        state: JointDynamicState,
        targetPositionDeg: Double,
        targetVelocityDegPerSec: Double = 0.0,
        params: JointServoParams = JointServoParams()
    ) -> Double {
        let degToRad = Double.pi / 180.0
        let posErrRad = (targetPositionDeg - state.positionDeg) * degToRad
        let velErrRad = (targetVelocityDegPerSec - state.velocityDegPerSec) * degToRad
        let rawTorque = params.kp * posErrRad + params.kd * velErrRad + params.gravityTorqueNm
        return max(-params.maxTorqueNm, min(params.maxTorqueNm, rawTorque))
    }

    /// Advances joint state by `dt` seconds using semi-implicit Euler integration with joint limit & velocity clamping.
    public static func step(
        state: JointDynamicState,
        targetPositionDeg: Double,
        targetVelocityDegPerSec: Double = 0.0,
        minDeg: Double,
        maxDeg: Double,
        dt: Double,
        params: JointServoParams = JointServoParams()
    ) -> JointDynamicState {
        let safeDt = max(1e-4, min(0.05, dt))
        let degToRad = Double.pi / 180.0
        let radToDeg = 180.0 / Double.pi

        let torque = computePDTorque(
            state: state,
            targetPositionDeg: targetPositionDeg,
            targetVelocityDegPerSec: targetVelocityDegPerSec,
            params: params
        )
        let velRad = state.velocityDegPerSec * degToRad
        let netTorque = torque - params.damping * velRad - params.gravityTorqueNm
        let accelRad = netTorque / params.inertia

        var nextVelDeg = state.velocityDegPerSec + accelRad * radToDeg * safeDt
        nextVelDeg = max(-params.maxVelocityDegPerSec, min(params.maxVelocityDegPerSec, nextVelDeg))
        var nextPosDeg = state.positionDeg + nextVelDeg * safeDt

        if nextPosDeg < minDeg {
            nextPosDeg = minDeg
            if nextVelDeg < 0 { nextVelDeg = 0 }
        } else if nextPosDeg > maxDeg {
            nextPosDeg = maxDeg
            if nextVelDeg > 0 { nextVelDeg = 0 }
        }

        return JointDynamicState(positionDeg: nextPosDeg, velocityDegPerSec: nextVelDeg, effortNm: torque)
    }
}
