import simd
import XCTest
@testable import BleForge

final class IKAndCustomProfileTests: XCTestCase {
    func testCCDIKRespectsLockedJointsAndMovesEndEffectorTowardTarget() {
        let specs = NvidiaRobotTemplates.frankaPandaFR3().manifest.allJointSpecs()
        let locked: Set<String> = ["j1", "j3", "j5"]
        let initial: [String: Double] = ["j1": 25, "j2": -20, "j3": 15, "j4": -90, "j5": -10, "j6": 80, "j7": 30]

        let chain = IKSolver.defaultArmChain(isSevenDOF: true, specs: specs, currentValues: initial, lockedIDs: locked)
        let beforeFK = IKSolver.forwardKinematics(joints: chain, basePosition: SIMD3<Float>(0, 0.14, 0))
        let target = beforeFK.endEffectorPosition + SIMD3<Float>(0.35, -0.25, 0.0)

        let solved = IKSolver.solveCCD(joints: chain, targetWorld: target, basePosition: SIMD3<Float>(0, 0.14, 0))
        let afterFK = IKSolver.forwardKinematics(joints: solved, basePosition: SIMD3<Float>(0, 0.14, 0))

        // Locked joints MUST NOT move at all
        for j in solved where locked.contains(j.id) {
            let orig = Float(initial[j.id] ?? 0)
            XCTAssertEqual(j.angleDeg, orig, accuracy: 1e-5, "Locked joint \(j.id) moved unexpectedly!")
        }

        // End effector must move closer to the dragged target using remaining unlocked joints
        let distBefore = simd_distance(beforeFK.endEffectorPosition, target)
        let distAfter = simd_distance(afterFK.endEffectorPosition, target)
        XCTAssertLessThan(distAfter, distBefore)
    }

    func testCustomProfileBuilderGeneratesValid3DPackageWithLua() throws {
        let pkg = CustomProfileBuilderSheet.buildCustomPackage(
            name: "测试机械狗自定义接口",
            model3D: .quadruped,
            runtime: .lua,
            jointCount: 6,
            includeJoystick: true,
            serviceUUID: "FFE0",
            txCharUUID: "FFE1",
            rxCharUUID: "FFE2",
            writeMode: .withoutResponse
        )

        try ManifestValidator.validate(pkg.manifest)
        XCTAssertEqual(pkg.manifest.model3D, .quadruped)
        XCTAssertEqual(pkg.manifest.allJointSpecs().count, 6)
        XCTAssertEqual(pkg.manifest.gatt["tx"]?.characteristic, "FFE1")

        let container = RuntimeContainer()
        if case .failure(let err) = container.hotSwap(package: pkg) {
            XCTFail("Custom generated package failed hotSwap: \(err)")
        }
        let encoded = try container.encode(action: "set_joint", value: .object(["joint": .string("j2"), "value": .double(30)]), state: [:])
        XCTAssertEqual(encoded?.bytes, [0xAA, 0x02, 0x02, 0x00, 0x1E])
    }

    func testBundledOfficialSTLMeshesLoadIntoSceneKit() {
        let requiredMeshes = [
            "panda_link0", "panda_link7", "panda_hand", "panda_finger",
            "ur10_base", "ur10_upperarm", "ur10_wrist3",
            "go2_base", "go2_thigh", "go2_calf", "go2_foot",
            "g1_pelvis", "g1_torso", "g1_head", "g1_l_hip_roll", "g1_l_hip_yaw", "g1_l_knee", "g1_l_sh_yaw", "g1_l_hand",
            "allegro_palm", "allegro_link1", "allegro_thumb0", "allegro_tip",
            "husky_base", "husky_top", "husky_wheel",
            "px4_iris", "px4_prop", "px4_plane_body", "px4_vtol_wing", "px4_typhoon_body", "px4_boat", "px4_bluerov2"
        ]
        for name in requiredMeshes {
            let node = STLMeshLoader.shared.loadBundled(name: name)
            XCTAssertNotNil(node, "Missing bundled official STL: \(name).stl")
            XCTAssertNotNil(node?.geometry, "Failed to parse geometry for \(name).stl")
        }
    }

    func testQuadrupedAnalyticalIKAndHumanoidSquatRespectLocks() {
        let lockedQuad: Set<String> = ["lf_kfe"]
        let initialQuad: [String: Double] = ["lf_kfe": -88.0]
        let solvedHigh = QuadrupedKinematics.solveWholeBodyPose(
            bodyHeightMeters: 0.34,
            pitchDeg: 5,
            rollDeg: 0,
            lockedJoints: lockedQuad,
            currentAngles: initialQuad
        )
        let solvedLow = QuadrupedKinematics.solveWholeBodyPose(
            bodyHeightMeters: 0.22,
            pitchDeg: 5,
            rollDeg: 0,
            lockedJoints: lockedQuad,
            currentAngles: initialQuad
        )
        XCTAssertEqual(solvedHigh["lf_kfe"] ?? 0, -88.0, accuracy: 1e-6)
        XCTAssertEqual(solvedLow["lf_kfe"] ?? 0, -88.0, accuracy: 1e-6)
        // Lowering body height bends unlocked knees more sharply (more negative KFE)
        XCTAssertLessThan(solvedLow["rf_kfe"] ?? 0, solvedHigh["rf_kfe"] ?? 0)

        // Humanoid squat kinematics
        let squat = HumanoidKinematics.solveSquat(squatRatio: 0.8, lockedJoints: ["r_knee"], currentAngles: ["r_knee": 12.0])
        XCTAssertEqual(squat["r_knee"] ?? 0, 12.0, accuracy: 1e-6)
        XCTAssertGreaterThan(squat["l_knee"] ?? 0, 75.0)
        XCTAssertLessThan(squat["l_hip_pitch"] ?? 0, -35.0)

        // Joint tuning parameters (limits + zero offset + inversion)
        var tuning = JointTuningParams(spec: JointAxisSpec(id: "j1", label: "J1", min: -90, max: 90))
        tuning.zeroOffsetDeg = 5.0
        tuning.inverted = true
        XCTAssertEqual(tuning.toHardwareAngle(displayAngle: 20.0), -25.0, accuracy: 1e-6)
        XCTAssertEqual(tuning.toHardwareAngle(displayAngle: 120.0), -95.0, accuracy: 1e-6) // clamped to 90 + 5 then inverted
    }
}
