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
}
