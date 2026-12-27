import Foundation
import simd
import XCTest
@testable import BleForge

final class JacobianIKAndPlannerTests: XCTestCase {
    private let basePos = SIMD3<Float>(0, 0.14, 0)

    // MARK: - 1. 6-DOF Jacobian DLS / Levenberg-Marquardt IK Tests

    func testJacobianDLSSolves6DOFPoseTarget() {
        let specs = NvidiaRobotTemplates.ur10Collaborator().manifest.allJointSpecs()
        let seedValues: [String: Double] = ["j1": 10, "j2": -35, "j3": 55, "j4": -25, "j5": 30, "j6": 15]
        let goalValues: [String: Double] = ["j1": 28, "j2": -18, "j3": 38, "j4": -12, "j5": 42, "j6": -10]

        let seedChain = IKSolver.defaultArmChain(isSevenDOF: false, specs: specs, currentValues: seedValues, lockedIDs: [])
        let goalChain = IKSolver.defaultArmChain(isSevenDOF: false, specs: specs, currentValues: goalValues, lockedIDs: [])
        let targetPose = JacobianIKSolver.forwardKinematicsPose(joints: goalChain, basePosition: basePos)

        let res = JacobianIKSolver.solve(
            joints: seedChain,
            target: targetPose,
            options: JacobianIKOptions(
                maxIterations: 80,
                positionTolerance: 0.004,
                orientationTolerance: 0.03,
                basePosition: basePos,
                useCCDFallbackOnFailure: false
            )
        )

        XCTAssertLessThan(res.positionError, 0.01, "6-DOF DLS position error too large: \(res.positionError)")
        XCTAssertLessThan(res.orientationError, 0.05, "6-DOF DLS orientation error too large: \(res.orientationError)")
        XCTAssertTrue(res.converged)
    }

    func testJacobianDLSSolvesPositionOnlyTarget() {
        let specs = NvidiaRobotTemplates.frankaPandaFR3().manifest.allJointSpecs()
        let initial: [String: Double] = ["j1": 0, "j2": -30, "j3": 10, "j4": -80, "j5": 0, "j6": 60, "j7": 0]
        let chain = IKSolver.defaultArmChain(isSevenDOF: true, specs: specs, currentValues: initial, lockedIDs: [])
        let before = JacobianIKSolver.forwardKinematicsPose(joints: chain, basePosition: basePos)
        let targetPos = before.position + SIMD3<Float>(0.18, -0.10, 0.14)

        let res = JacobianIKSolver.solvePosition(
            joints: chain,
            targetPosition: targetPos,
            options: JacobianIKOptions(maxIterations: 60, positionTolerance: 0.003, basePosition: basePos)
        )

        XCTAssertLessThan(res.positionError, 0.008)
        for j in res.joints {
            XCTAssertGreaterThanOrEqual(j.angleDeg, j.minDeg - 1e-4)
            XCTAssertLessThanOrEqual(j.angleDeg, j.maxDeg + 1e-4)
        }
    }

    func testJacobianDLSStableNearSingularity() {
        let specs = NvidiaRobotTemplates.ur10Collaborator().manifest.allJointSpecs()
        // Straight outstretched arm = kinematic singularity!
        let straight: [String: Double] = ["j1": 0, "j2": 0, "j3": 0, "j4": 0, "j5": 0, "j6": 0]
        let chain = IKSolver.defaultArmChain(isSevenDOF: false, specs: specs, currentValues: straight, lockedIDs: [])
        let ee = JacobianIKSolver.forwardKinematicsPose(joints: chain, basePosition: basePos)
        // Target beyond max reach straight up
        let unreachable = KinematicPose(position: ee.position + SIMD3<Float>(0, 0.5, 0), orientation: ee.orientation)

        let opts = JacobianIKOptions(
            maxIterations: 30,
            baseDamping: 0.04,
            maxSingularityDamping: 0.45,
            singularityThreshold: 0.08,
            basePosition: basePos,
            useCCDFallbackOnFailure: false
        )
        let res = JacobianIKSolver.solve(joints: chain, target: unreachable, options: opts)

        XCTAssertGreaterThanOrEqual(res.dampingUsed, opts.baseDamping - 1e-5)
        for j in res.joints {
            XCTAssertFalse(j.angleDeg.isNaN, "NaN encountered at singularity for \(j.id)")
            XCTAssertFalse(j.angleDeg.isInfinite, "Inf encountered at singularity for \(j.id)")
            XCTAssertGreaterThanOrEqual(j.angleDeg, j.minDeg - 1e-4)
            XCTAssertLessThanOrEqual(j.angleDeg, j.maxDeg + 1e-4)
        }
    }

    func testJacobianDLSPreservesLockedJoints() {
        let specs = NvidiaRobotTemplates.frankaPandaFR3().manifest.allJointSpecs()
        let locked: Set<String> = ["j1", "j3", "j5"]
        let initial: [String: Double] = ["j1": 20, "j2": -25, "j3": 15, "j4": -85, "j5": -10, "j6": 75, "j7": 25]
        let chain = IKSolver.defaultArmChain(isSevenDOF: true, specs: specs, currentValues: initial, lockedIDs: locked)
        let startPose = JacobianIKSolver.forwardKinematicsPose(joints: chain, basePosition: basePos)
        let targetPos = startPose.position + SIMD3<Float>(0.15, -0.12, 0.0)

        let res = JacobianIKSolver.solvePosition(
            joints: chain,
            targetPosition: targetPos,
            options: JacobianIKOptions(maxIterations: 45, basePosition: basePos)
        )

        for j in res.joints where locked.contains(j.id) {
            XCTAssertEqual(j.angleDeg, Float(initial[j.id] ?? 0), accuracy: 1e-5, "Locked joint \(j.id) drifted!")
        }
        XCTAssertLessThan(res.positionError, simd_distance(startPose.position, targetPos))
    }

    func testJacobianDLS7DOFNullSpaceOptimization() {
        let specs = NvidiaRobotTemplates.frankaPandaFR3().manifest.allJointSpecs()
        let initial: [String: Double] = ["j1": 0, "j2": -20, "j3": 0, "j4": -90, "j5": 0, "j6": 60, "j7": 0]
        let chain = IKSolver.defaultArmChain(isSevenDOF: true, specs: specs, currentValues: initial, lockedIDs: [])
        let startPose = JacobianIKSolver.forwardKinematicsPose(joints: chain, basePosition: basePos)
        let targetPose = KinematicPose(
            position: startPose.position + SIMD3<Float>(0.10, -0.05, 0.06),
            orientation: startPose.orientation
        )

        let preferred: [String: Float] = ["j1": 35, "j3": -35, "j5": 25, "j7": 40]
        let noNull = JacobianIKSolver.solve(
            joints: chain,
            target: targetPose,
            options: JacobianIKOptions(maxIterations: 60, nullSpaceGain: 0.0, preferredPosture: preferred, basePosition: basePos, useCCDFallbackOnFailure: false)
        )
        let withNull = JacobianIKSolver.solve(
            joints: chain,
            target: targetPose,
            options: JacobianIKOptions(maxIterations: 60, nullSpaceGain: 0.35, preferredPosture: preferred, basePosition: basePos, useCCDFallbackOnFailure: false)
        )

        func postureDist(_ joints: [KinematicJoint]) -> Float {
            var sumSq: Float = 0
            for j in joints {
                if let p = preferred[j.id] {
                    let d = j.angleDeg - p
                    sumSq += d * d
                }
            }
            return sqrt(sumSq)
        }

        XCTAssertLessThan(withNull.positionError, 0.015)
        XCTAssertLessThan(postureDist(withNull.joints), postureDist(noNull.joints), "Null-space optimization should move posture closer to preferred angles")
    }

    func testJacobianDLSCustomRigWithPrismaticJoint() {
        let rig = CustomRigSpec(
            name: "HybridArm",
            upAxis: "y",
            links: [
                DynamicLinkSpec(id: "base"),
                DynamicLinkSpec(id: "l1", visuals: [DynamicVisualSpec(type: .cylinder, radius: 0.04, length: 0.3)]),
                DynamicLinkSpec(id: "l2", visuals: [DynamicVisualSpec(type: .box, size: [0.05, 0.3, 0.05])]),
                DynamicLinkSpec(id: "tip")
            ],
            joints: [
                DynamicJointSpec(id: "j1", type: .revolute, parent: "base", child: "l1", origin: DynamicPose3D(xyz: [0, 0.1, 0]), axis: [0, 1, 0], min: -170, max: 170),
                DynamicJointSpec(id: "j2", type: .prismatic, parent: "l1", child: "l2", origin: DynamicPose3D(xyz: [0, 0.25, 0]), axis: [0, 1, 0], min: 0.0, max: 0.25),
                DynamicJointSpec(id: "j3", type: .revolute, parent: "l2", child: "tip", origin: DynamicPose3D(xyz: [0.25, 0.1, 0]), axis: [0, 0, 1], min: -120, max: 120)
            ]
        )
        let specs = rig.autoJointAxisSpecs()
        let startAngles: [String: Double] = ["j1": 0, "j2": 0.05, "j3": 0]
        let built = JacobianIKSolver.buildGeneralChain(from: rig, currentValues: startAngles, specs: specs, lockedIDs: [])
        XCTAssertNotNil(built)
        let fk0 = JacobianIKSolver.forwardKinematicsGeneral(
            chain: built!.chain,
            tipLocalPosition: built!.tipLocalPosition,
            tipLocalOrientation: built!.tipLocalOrientation,
            baseOrientation: built!.rootOrientation
        )
        let target = KinematicPose(position: fk0.endEffectorPose.position + SIMD3<Float>(0, 0.12, 0), orientation: fk0.endEffectorPose.orientation)
        let solved = JacobianIKSolver.solveCustomRig(
            rig: rig,
            target: target,
            currentValues: startAngles,
            specs: specs,
            lockedIDs: [],
            options: JacobianIKOptions(maxIterations: 40, positionOnly: true)
        )
        XCTAssertNotNil(solved)
        XCTAssertLessThan(solved!.result.positionError, 0.02)
        let j2Val = solved!.angles["j2"] ?? -1
        XCTAssertGreaterThanOrEqual(j2Val, 0.0 - 1e-4)
        XCTAssertLessThanOrEqual(j2Val, 0.25 + 1e-4)
    }

    // MARK: - 2. Analytical 6-DOF Closed-Form IK Round-Trip Tests

    func testAnalyticalUR10eIKRoundTripFKMatchesIK() {
        let testPoses: [[Double]] = [
            [15, -60, 85, -110, -90, 20],
            [-45, -110, 70, -50, 90, -35],
            [120, -45, -75, 30, 60, 15]
        ]

        for gt in testPoses {
            let tTarget = AnalyticalArmIK.forwardKinematicsUR10e(anglesDeg: gt)
            let solutions = AnalyticalArmIK.solveUR10e(targetTransform: tTarget, currentAnglesDeg: gt)
            XCTAssertGreaterThanOrEqual(solutions.count, 2, "Expected multiple analytical UR10e branches")

            for sol in solutions {
                let tCheck = AnalyticalArmIK.forwardKinematicsUR10e(anglesDeg: sol.anglesDeg)
                let pErr = hypot(hypot(tCheck[3][0] - tTarget[3][0], tCheck[3][1] - tTarget[3][1]), tCheck[3][2] - tTarget[3][2])
                XCTAssertLessThan(pErr, 1e-4, "UR10e FK==IK position mismatch for branch \(sol.branch.shortLabel): \(pErr)")

                let poseT = AnalyticalArmIK.poseFromMatrix(tTarget)
                let poseC = AnalyticalArmIK.poseFromMatrix(tCheck)
                let rErr = simd_length(KinematicPose.orientationError(from: poseC.orientation, to: poseT.orientation))
                XCTAssertLessThan(rErr, 1e-3, "UR10e FK==IK orientation mismatch for branch \(sol.branch.shortLabel): \(rErr)")
            }

            if let closest = AnalyticalArmIK.selectClosestSolution(from: solutions) {
                XCTAssertLessThan(closest.distanceFromCurrent, 1e-2)
            }
            if solutions.count >= 2 {
                let cycled = AnalyticalArmIK.cycleBranch(solutions: solutions, currentIndex: 0)
                XCTAssertEqual(cycled?.index, 1)
            }
        }
    }

    func testAnalyticalSphericalWristIKRoundTripEightBranches() {
        let gt: [Double] = [30, 42, -35, 55, 48, -20]
        let tTarget = AnalyticalArmIK.forwardKinematicsSphericalWrist(anglesDeg: gt)
        let solutions = AnalyticalArmIK.solveSphericalWrist(targetTransform: tTarget, currentAnglesDeg: gt)

        XCTAssertEqual(solutions.count, 8, "Expected all 8 Pieper closed-form branches")

        for sol in solutions {
            let tCheck = AnalyticalArmIK.forwardKinematicsSphericalWrist(anglesDeg: sol.anglesDeg)
            let pErr = hypot(hypot(tCheck[3][0] - tTarget[3][0], tCheck[3][1] - tTarget[3][1]), tCheck[3][2] - tTarget[3][2])
            XCTAssertLessThan(pErr, 1e-4, "Spherical-wrist position mismatch for \(sol.branch.shortLabel): \(pErr)")

            let poseT = AnalyticalArmIK.poseFromMatrix(tTarget)
            let poseC = AnalyticalArmIK.poseFromMatrix(tCheck)
            let rErr = simd_length(KinematicPose.orientationError(from: poseC.orientation, to: poseT.orientation))
            XCTAssertLessThan(rErr, 1e-3, "Spherical-wrist orientation mismatch for \(sol.branch.shortLabel): \(rErr)")
        }
    }

    // MARK: - 3. Waypoint Trajectory Planner Tests

    func testQuinticTrajectoryContinuityAndBoundaryConditions() {
        let s0 = TrajectoryPlanner.quinticScaling(t: 0, duration: 2.0)
        let s1 = TrajectoryPlanner.quinticScaling(t: 2.0, duration: 2.0)
        let sMid = TrajectoryPlanner.quinticScaling(t: 1.0, duration: 2.0)

        XCTAssertEqual(s0.s, 0.0, accuracy: 1e-9)
        XCTAssertEqual(s0.ds, 0.0, accuracy: 1e-9)
        XCTAssertEqual(s0.dds, 0.0, accuracy: 1e-9)
        XCTAssertEqual(s1.s, 1.0, accuracy: 1e-9)
        XCTAssertEqual(s1.ds, 0.0, accuracy: 1e-9)
        XCTAssertEqual(s1.dds, 0.0, accuracy: 1e-9)
        XCTAssertEqual(sMid.s, 0.5, accuracy: 1e-9)

        let wps = [
            JointWaypoint(name: "Start", jointAnglesDeg: ["j1": 0, "j2": -30], durationSeconds: 1.0),
            JointWaypoint(name: "Mid", jointAnglesDeg: ["j1": 90, "j2": 30], durationSeconds: 1.0),
            JointWaypoint(name: "End", jointAnglesDeg: ["j1": -45, "j2": 0], durationSeconds: 1.0)
        ]
        guard let traj = TrajectoryPlanner.plan(waypoints: wps, profile: .quinticPolynomial, sampleRateHz: 50) else {
            return XCTFail("Failed to plan quintic trajectory")
        }

        XCTAssertEqual(traj.totalDuration, 2.0, accuracy: 1e-6)
        XCTAssertEqual(traj.sample(at: 0.0).positions["j1"] ?? -999, 0.0, accuracy: 1e-3)
        XCTAssertEqual(traj.sample(at: 1.0).positions["j1"] ?? -999, 90.0, accuracy: 0.5)
        XCTAssertEqual(traj.sample(at: 2.0).positions["j1"] ?? -999, -45.0, accuracy: 1e-3)

        // Verify waypoint reordering & deletion
        let moved = TrajectoryPlanner.moveUp(wps, id: wps[2].id)
        XCTAssertEqual(moved[1].name, "End")
        let deleted = TrajectoryPlanner.delete(moved, id: wps[0].id)
        XCTAssertEqual(deleted.count, 2)
    }

    func testTrapezoidalTrajectoryAndDwellHold() {
        let wps = [
            JointWaypoint(name: "A", jointAnglesDeg: ["j1": 0], durationSeconds: 1.0, dwellSeconds: 0.0),
            JointWaypoint(name: "B", jointAnglesDeg: ["j1": 100], durationSeconds: 1.0, dwellSeconds: 0.5)
        ]
        guard let traj = TrajectoryPlanner.plan(waypoints: wps, profile: .trapezoidalVelocity, sampleRateHz: 40) else {
            return XCTFail("Failed to plan trapezoidal trajectory")
        }

        XCTAssertEqual(traj.totalDuration, 1.5, accuracy: 1e-6)
        XCTAssertEqual(traj.sample(at: 0.0).positions["j1"] ?? -1, 0.0, accuracy: 1e-3)
        XCTAssertEqual(traj.sample(at: 1.0).positions["j1"] ?? -1, 100.0, accuracy: 0.5)
        // Inside dwell window [1.0, 1.5], position must hold steady with zero velocity
        let dwell = traj.sample(at: 1.25)
        XCTAssertEqual(dwell.positions["j1"] ?? -1, 100.0, accuracy: 1e-3)
        XCTAssertEqual(dwell.velocities["j1"] ?? -1, 0.0, accuracy: 1e-3)
    }

    // MARK: - 4. Capsule Self & Floor Collision Detection Tests

    func testCapsuleSelfCollisionAndClearState() {
        let c1 = WorldCapsule(linkID: "l1", start: SIMD3<Float>(0, 0.5, 0), end: SIMD3<Float>(0.4, 0.5, 0), radius: 0.05)
        let c2Overlap = WorldCapsule(linkID: "l4", start: SIMD3<Float>(0.2, 0.55, 0), end: SIMD3<Float>(0.2, 0.9, 0), radius: 0.05)
        let c2Clear = WorldCapsule(linkID: "l4", start: SIMD3<Float>(0.2, 0.85, 0), end: SIMD3<Float>(0.2, 1.2, 0), radius: 0.05)

        let hit = CollisionChecker.checkWorldCapsules([c1, c2Overlap], floorY: 0.0)
        XCTAssertTrue(hit.hasCollision)
        XCTAssertTrue(hit.collidingLinks.contains("l1"))
        XCTAssertTrue(hit.collidingLinks.contains("l4"))
        XCTAssertGreaterThan(hit.pairs[0].penetrationDepth, 0.04)

        let clear = CollisionChecker.checkWorldCapsules([c1, c2Clear], floorY: 0.0)
        XCTAssertFalse(clear.hasCollision)
        XCTAssertTrue(clear.collidingLinks.isEmpty)
    }

    func testFloorPlaneCollisionAndURDFPrimitiveGeneration() throws {
        let floorCap = WorldCapsule(linkID: "wrist", start: SIMD3<Float>(0, 0.02, 0), end: SIMD3<Float>(0.2, 0.1, 0), radius: 0.05)
        let rep = CollisionChecker.checkWorldCapsules([floorCap], floorY: 0.0)
        XCTAssertTrue(rep.hasCollision)
        XCTAssertTrue(rep.pairs.contains(where: { $0.isFloorCollision && $0.linkA == "wrist" }))

        let urdf = """
        <robot name="test_bot">
          <link name="base_link"><visual><geometry><box size="0.2 0.2 0.1"/></geometry></visual></link>
          <link name="arm_link"><visual><geometry><cylinder radius="0.04" length="0.4"/></geometry></visual></link>
          <link name="tip_link"><visual><geometry><sphere radius="0.05"/></geometry></visual></link>
          <joint name="j1" type="revolute">
            <parent link="base_link"/><child link="arm_link"/>
            <origin xyz="0 0 0.1"/><axis xyz="0 0 1"/><limit lower="-2" upper="2"/>
          </joint>
          <joint name="j2" type="revolute">
            <parent link="arm_link"/><child link="tip_link"/>
            <origin xyz="0 0 0.4"/><axis xyz="0 1 0"/><limit lower="-2" upper="2"/>
          </joint>
        </robot>
        """
        let rig = try URDFParser.parse(xmlString: urdf)
        let model = CollisionChecker.generatePrimitives(from: rig)
        XCTAssertEqual(model.primitivesByLink.count, 3)
        XCTAssertTrue(model.adjacentPairs.contains(LinkPairKey("base_link", "arm_link")))
        XCTAssertTrue(model.adjacentPairs.contains(LinkPairKey("arm_link", "tip_link")))
    }

    // MARK: - 5. Wi-Fi Direct Transport Codec Tests (MAVLink v2 + ROSBridge v2)

    func testMAVLinkV2CodecParsesHeartbeatAndAttitude() {
        var buffer = Data()

        // Build HEARTBEAT (msgID=0, armed flag = 0x80 at byte 6)
        let hbPayload = Data([0, 0, 0, 0, 2, 12, 0x80, 4, 3])
        buffer.append(MAVLinkV2Codec.encodeFrame(seq: 1, sysID: 1, compID: 1, msgID: 0, payload: hbPayload, crcExtra: 50))

        // Build ATTITUDE (msgID=30, roll=+0.5 rad, pitch=-0.25 rad, yaw=+1.0 rad)
        var attPayload = Data(count: 28)
        func writeFloat(_ f: Float, at offset: Int) {
            var bits = f.bitPattern.littleEndian
            attPayload.replaceSubrange(offset..<(offset + 4), with: Data(bytes: &bits, count: 4))
        }
        writeFloat(0.5, at: 4)
        writeFloat(-0.25, at: 8)
        writeFloat(1.0, at: 12)
        buffer.append(MAVLinkV2Codec.encodeFrame(seq: 2, sysID: 1, compID: 1, msgID: 30, payload: attPayload, crcExtra: 39))

        let frames = MAVLinkV2Codec.parseFrames(from: &buffer)
        XCTAssertEqual(frames.count, 2)
        XCTAssertTrue(buffer.isEmpty)

        let hbTelem = MAVLinkV2Codec.decodeTelemetry(from: frames[0])
        XCTAssertEqual(hbTelem["armed"]?.boolValue, true)

        let attTelem = MAVLinkV2Codec.decodeTelemetry(from: frames[1])
        XCTAssertEqual(attTelem["roll"]?.doubleValue ?? 0, 0.5 * 180.0 / .pi, accuracy: 0.05)
        XCTAssertEqual(attTelem["pitch"]?.doubleValue ?? 0, -0.25 * 180.0 / .pi, accuracy: 0.05)
        XCTAssertEqual(attTelem["yaw"]?.doubleValue ?? 0, 1.0 * 180.0 / .pi, accuracy: 0.05)
    }

    func testROSBridgeProtocolEncodeAndDecodeJointStates() {
        let sub = ROSBridgeProtocol.encodeSubscribe(topic: "/joint_states")
        XCTAssertNotNil(sub)
        XCTAssertTrue(sub!.contains("/joint_states"))

        let incomingJSON = """
        {"op":"publish","topic":"/joint_states","msg":{"name":["panda_joint1","panda_joint2"],"position":[0.5235987756,-0.7853981634]}}
        """
        guard let decoded = ROSBridgeProtocol.decodeJointState(from: incomingJSON) else {
            return XCTFail("Failed to decode ROSBridge JointState")
        }
        let map = decoded.toJointMap()
        XCTAssertEqual(map["panda_joint1"] ?? 0, 30.0, accuracy: 0.05)
        XCTAssertEqual(map["j1"] ?? 0, 30.0, accuracy: 0.05)
        XCTAssertEqual(map["j2"] ?? 0, -45.0, accuracy: 0.05)

        let cmdJSON = ROSBridgeProtocol.encodeJointStatePublish(topic: "/joint_commands", jointsDeg: ["j1": 90.0])
        XCTAssertNotNil(cmdJSON)
        XCTAssertTrue(cmdJSON!.contains("1.5707"))

        let twistJSON = ROSBridgeProtocol.encodeTwistPublish(topic: "/cmd_vel", linearX: 0.5, angularZ: -0.3)
        XCTAssertNotNil(twistJSON)
        XCTAssertTrue(twistJSON!.contains("/cmd_vel"))

        let wps = [
            JointWaypoint(name: "A", jointAnglesDeg: ["j1": 0], durationSeconds: 1.0),
            JointWaypoint(name: "B", jointAnglesDeg: ["j1": 90], durationSeconds: 1.0)
        ]
        if let traj = TrajectoryPlanner.plan(waypoints: wps, sampleRateHz: 10) {
            let trajJSON = ROSBridgeProtocol.encodeJointTrajectoryPublish(topic: "/joint_trajectory", trajectory: traj)
            XCTAssertNotNil(trajJSON)
            XCTAssertTrue(trajJSON!.contains("joint_names"))
        } else {
            XCTFail("Expected valid trajectory")
        }
    }

    // MARK: - 6. MoveIt RRT-Connect, Cartesian Path, RViz TF2 & Gazebo Dynamics Tests

    func testRRTConnectPlansAroundObstacleAndRespectsValidity() {
        // 2D joint space with a vertical wall blocking the direct line at q0 in [-15, 15], q1 in [-80, 60]
        func isValid(_ q: [Double]) -> Bool {
            let hitsWall = (q[0] > -15 && q[0] < 15 && q[1] > -80 && q[1] < 60)
            return !hitsWall
        }

        let res = RRTConnectPlanner.plan(
            start: [-50, -20],
            goal: [50, -20],
            lowerBounds: [-100, -100],
            upperBounds: [100, 100],
            isStateValid: isValid,
            options: RRTConnectOptions(maxIterations: 800, stepSizeDeg: 14, edgeCheckStepDeg: 4, smoothingIterations: 30, seed: 42)
        )

        XCTAssertTrue(res.success, "RRT-Connect should find a detour around the obstacle")
        XCTAssertGreaterThanOrEqual(res.path.count, 3)
        for q in res.path {
            XCTAssertTrue(isValid(q), "RRT-Connect produced colliding state: \(q)")
        }
        let wps = res.toWaypoints(jointIDs: ["j1", "j2"])
        XCTAssertEqual(wps.count, res.path.count)
    }

    func testMoveItCartesianStraightLinePath() {
        let specs = NvidiaRobotTemplates.ur10Collaborator().manifest.allJointSpecs()
        let startAngles: [String: Double] = ["j1": 10, "j2": -35, "j3": 55, "j4": -25, "j5": 30, "j6": 15]
        let chain = IKSolver.defaultArmChain(isSevenDOF: false, specs: specs, currentValues: startAngles, lockedIDs: [])
        let startPose = JacobianIKSolver.forwardKinematicsPose(joints: chain, basePosition: basePos)
        let goalPose = KinematicPose(
            position: startPose.position + SIMD3<Float>(0.10, -0.06, 0.05),
            orientation: simd_normalize(simd_quatf(angle: 0.15, axis: SIMD3<Float>(0, 1, 0)) * startPose.orientation)
        )

        // The previous synthetic arm could reach this pose, the CAD chain cannot.
        let partial = JacobianIKSolver.computeCartesianPath(joints: chain, targetPose: goalPose,
            options: JacobianIKOptions(maxIterations: 30, basePosition: basePos))
        XCTAssertLessThan(partial.fraction, 1)
        let reachable = KinematicPose(position: startPose.position + SIMD3<Float>(0.06, -0.08, 0),
                                       orientation: startPose.orientation)
        let out = JacobianIKSolver.computeCartesianPath(
            joints: chain,
            targetPose: reachable,
            eefStepMeters: 0.02,
            options: JacobianIKOptions(maxIterations: 30, basePosition: basePos)
        )
        XCTAssertEqual(out.fraction, 1.0, accuracy: 1e-4)
        XCTAssertGreaterThanOrEqual(out.endEffectorTrail.count, 4)
        XCTAssertLessThan(simd_distance(out.endEffectorTrail.last ?? .zero, reachable.position), 0.004)
    }

    func testTF2FrameTreeAndURDFInertialCollisionParsing() throws {
        let urdf = """
        <robot name="tf_bot">
          <link name="base_link">
            <inertial><origin xyz="0 0 0.05"/><mass value="10.0"/><inertia ixx="0.1" iyy="0.1" izz="0.1"/></inertial>
            <collision><geometry><box size="0.3 0.3 0.1"/></geometry></collision>
          </link>
          <link name="link1">
            <inertial><origin xyz="0 0 0.25"/><mass value="2.0"/><inertia ixx="0.02" iyy="0.02" izz="0.02"/></inertial>
            <collision><geometry><cylinder radius="0.04" length="0.5"/></geometry></collision>
          </link>
          <joint name="j1" type="revolute">
            <parent link="base_link"/><child link="link1"/>
            <origin xyz="0 0 0.1"/><axis xyz="0 0 1"/><limit lower="-3.14" upper="3.14"/>
          </joint>
        </robot>
        """
        let rig = try URDFParser.parse(xmlString: urdf)
        XCTAssertEqual(rig.links[0].collisions?.count, 1)
        XCTAssertEqual(rig.links[0].inertial?.mass ?? 0, 10.0, accuracy: 1e-6)

        let frames = TF2FrameTree.computeTransforms(rig: rig, jointValues: ["j1": 90], applyZUpToYUp: false)
        let rel = TF2FrameTree.lookupTransform(from: "link1", to: "base_link", in: frames)
        XCTAssertNotNil(rel)
        XCTAssertEqual(rel!.position.z, 0.1, accuracy: 1e-4)

        let massProps = TF2FrameTree.computeMassProperties(rig: rig, jointValues: ["j1": 0], applyZUpToYUp: false)
        XCTAssertEqual(massProps.totalMassKg, 12.0, accuracy: 1e-6)
        XCTAssertGreaterThan(massProps.centerOfMassWorld.z, 0.05)
    }

    func testJointDynamicsSettlesSmoothlyWithinLimits() {
        var state = JointDynamicState(positionDeg: 0, velocityDegPerSec: 0, effortNm: 0)
        let params = JointServoParams(kp: 40, kd: 10, damping: 1.5, inertia: 0.6, maxVelocityDegPerSec: 120, maxTorqueNm: 80)
        for _ in 0..<400 {
            state = JointDynamics.step(state: state, targetPositionDeg: 45, minDeg: -90, maxDeg: 90, dt: 0.01, params: params)
            XCTAssertLessThanOrEqual(abs(state.velocityDegPerSec), params.maxVelocityDegPerSec + 1e-6)
            XCTAssertLessThanOrEqual(abs(state.effortNm), params.maxTorqueNm + 1e-6)
        }
        XCTAssertEqual(state.positionDeg, 45.0, accuracy: 1.5)
    }

    func testAllBuiltinModelsBuildAndTeardownSafelyWithoutCrashing() {
        let all = BuiltinTemplates.all()
        XCTAssertGreaterThanOrEqual(all.count, 15)
        for pkg in all {
            let rig = pkg.resolvedCustomRig()
            guard let modelType = pkg.manifest.model3D ?? (rig != nil ? .custom : nil) else { continue }
            let sceneRig = Robot3DSceneRig(modelType: modelType, customRig: rig, assets: pkg.assets ?? [:], rigSignature: pkg.rigSignature)
            sceneRig.setTFOverlayVisible(true)
            sceneRig.setTFOverlayVisible(false)
            sceneRig.applyCollisionHighlights(collidingLinks: ["j2"])
            sceneRig.applyCollisionHighlights(collidingLinks: [])
            sceneRig.teardown()
        }

        // Cyclic malformed URDF MUST NOT hang or crash
        let cyclic = CustomRigSpec(
            name: "Cyclic",
            links: [DynamicLinkSpec(id: "a"), DynamicLinkSpec(id: "b")],
            joints: [
                DynamicJointSpec(id: "j1", type: .revolute, parent: "a", child: "b"),
                DynamicJointSpec(id: "j2", type: .revolute, parent: "b", child: "a")
            ]
        )
        let cycRig = Robot3DSceneRig(modelType: .custom, customRig: cyclic)
        _ = cyclic.primaryIKChain()
        _ = CollisionChecker.checkCustomRig(cyclic, jointValues: [:])
        _ = TF2FrameTree.computeTransforms(rig: cyclic, jointValues: [:])
        cycRig.teardown()
    }
}
