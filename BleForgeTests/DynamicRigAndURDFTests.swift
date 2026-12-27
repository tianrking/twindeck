import simd
import XCTest
@testable import BleForge

final class DynamicRigAndURDFTests: XCTestCase {
    func testURDFHexapodParsesAll18JointsAndBuildsSceneKitRig() throws {
        let pkg = DynamicRigTemplates.urdfHexapodSpider()
        try ManifestValidator.validate(pkg.manifest)

        let rigSpec = try XCTUnwrap(pkg.resolvedCustomRig())
        XCTAssertEqual(rigSpec.name, "hexapod_spider_18dof")
        XCTAssertEqual(rigSpec.links.count, 19) // base_link + 6 * 3 leg links
        XCTAssertEqual(rigSpec.joints.count, 18)

        let autoSpecs = pkg.effectiveJointSpecs()
        XCTAssertEqual(autoSpecs.count, 18)

        let sceneRig = Robot3DSceneRig(modelType: .custom, customRig: rigSpec, assets: pkg.assets ?? [:], rigSignature: pkg.rigSignature)
        XCTAssertEqual(sceneRig.jointNodes.count, 18)
        XCTAssertEqual(sceneRig.jointIndicators.count, 18)
    }

    func testCustomRigMobileManipulatorSupportsWheelsPrismaticAndGenericTreeCCDIK() throws {
        let pkg = DynamicRigTemplates.trackedMobileManipulator()
        try ManifestValidator.validate(pkg.manifest)

        let rigSpec = try XCTUnwrap(pkg.resolvedCustomRig())
        let sceneRig = Robot3DSceneRig(modelType: .custom, customRig: rigSpec, assets: [:], rigSignature: pkg.rigSignature)

        // 4 rolling Husky wheels + 7 real Franka Panda revolute arm joints + 1 prismatic linear gripper
        XCTAssertEqual(sceneRig.rollingWheelNodes.count, 4)
        XCTAssertEqual(sceneRig.jointNodes.count, 8)
        XCTAssertTrue(sceneRig.isDynamicVehicle)
        XCTAssertEqual(sceneRig.dynamicIKChainJointIDs, ["arm_j1", "arm_j2", "arm_j3", "arm_j4", "arm_j5", "arm_j6", "arm_j7"])
        XCTAssertTrue(sceneRig.missingMeshNames.isEmpty, "Mobile Manipulator missing real STL meshes: \(sceneRig.missingMeshNames)")
        XCTAssertGreaterThanOrEqual(sceneRig.loadedMeshCount, 12)

        // Test prismatic joint translates linearly along Y axis
        let jawNode = try XCTUnwrap(sceneRig.jointNodes["jaw_prismatic"])
        let baseY = jawNode.simdPosition.y
        sceneRig.setJointAngleImmediate(id: "jaw_prismatic", degrees: 0.045)
        XCTAssertEqual(jawNode.simdPosition.y - baseY, 0.045, accuracy: 1e-4)

        // Test generic SceneKit-tree CCD IK moves tip closer to target while locking arm_j1
        let beforeTip = try XCTUnwrap(sceneRig.currentDynamicTipWorldPosition())
        let target = beforeTip + SIMD3<Float>(0.18, -0.14, 0.0)
        let initialAngles: [String: Double] = ["arm_j1": 15, "arm_j2": -20, "arm_j3": 10, "arm_j4": -90, "arm_j5": 0, "arm_j6": 75, "arm_j7": 0]
        let locked: Set<String> = ["arm_j1"]
        let solved = sceneRig.solveDynamicTreeCCD(
            targetWorld: target,
            lockedJointIDs: locked,
            currentAngles: initialAngles,
            specs: pkg.effectiveJointSpecs()
        )
        let afterTip = try XCTUnwrap(sceneRig.currentDynamicTipWorldPosition())

        XCTAssertEqual(solved["arm_j1"] ?? 0, 15.0, accuracy: 1e-6)
        XCTAssertLessThan(simd_distance(afterTip, target), simd_distance(beforeTip, target))
    }

    func testEmbeddedCustomBinarySTLGzipRoundTripAndInMemoryLoading() throws {
        // Generate a valid 1-triangle binary STL (84 + 50 = 134 bytes) in memory
        var stl = Data(repeating: 0, count: 80)
        var count: UInt32 = 1
        withUnsafeBytes(of: &count) { stl.append(contentsOf: $0) }
        let floats: [Float] = [
            0, 0, 1,       // normal
            0, 0, 0,       // v0
            0.2, 0, 0,     // v1
            0, 0.2, 0      // v2
        ]
        for f in floats {
            var val = f
            withUnsafeBytes(of: &val) { stl.append(contentsOf: $0) }
        }
        stl.append(contentsOf: [0, 0]) // attribute byte count
        XCTAssertEqual(stl.count, 134)

        let urdf = """
        <robot name="embedded_stl_bot" vehicle_control="true">
          <link name="base">
            <visual>
              <geometry><mesh filename="package://custom/meshes/triangle.stl"/></geometry>
            </visual>
          </link>
          <link name="rotor_1">
            <visual><geometry><cylinder radius="0.05" length="0.01"/></geometry></visual>
          </link>
          <joint name="front_rotor" type="continuous">
            <parent link="base"/>
            <child link="rotor_1"/>
            <origin xyz="0.1 0 0.05" rpy="0 0 0"/>
            <axis xyz="0 0 1"/>
          </joint>
        </robot>
        """

        let manifest = ProfileManifest(
            id: "eu.w0x7ce.test.embedded-stl",
            name: "Embedded STL Test",
            model3D: .custom,
            runtime: .none,
            pages: [DashboardPage(id: "p1", title: "Main", widgets: [WidgetSpec(id: "w1", type: .value, title: "Alt", bindKey: "altitude")])]
        )
        let original = ProfilePackage(manifest: manifest, urdf: urdf, assets: ["triangle.stl": stl], source: .lan)

        // GZIP binary round-trip
        let binary = try original.encodeBinary(compressed: true)
        let decoded = try ProfilePackage.decodeBinary(binary, overrideSource: .lan)

        XCTAssertEqual(decoded.urdf, urdf)
        XCTAssertEqual(decoded.assets?["triangle.stl"], stl)

        let rigSpec = try XCTUnwrap(decoded.resolvedCustomRig())
        XCTAssertEqual(rigSpec.vehicleControl, true)
        let sceneRig = Robot3DSceneRig(modelType: .custom, customRig: rigSpec, assets: decoded.assets ?? [:], rigSignature: decoded.rigSignature)
        XCTAssertEqual(sceneRig.spinningRotorNodes.count, 1)
    }
}
