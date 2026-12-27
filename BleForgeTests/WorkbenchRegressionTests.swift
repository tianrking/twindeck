import XCTest
import SceneKit
@testable import BleForge

final class WorkbenchRegressionTests: XCTestCase {
    func testCADJointOriginsAndToolMatchSolverAcrossModelSwitches() throws {
        for cycle in 0..<12 {
            try autoreleasepool {
                let seven = cycle % 2 == 1
                let rig = Robot3DSceneRig(modelType: seven ? .arm7 : .arm6)
                defer { rig.teardown() }
                let values: [String: Double] = ["j1": Double(cycle * 9), "j2": -35, "j3": 55,
                                                "j4": -25, "j5": 30, "j6": 15, "j7": 32]
                let chain = IKSolver.defaultArmChain(isSevenDOF: seven, specs: [], currentValues: values, lockedIDs: [])
                let base = IKSolver.armBase(seven)
                let fk = IKSolver.forwardKinematics(joints: chain, basePosition: base)
                let pose = JacobianIKSolver.forwardKinematicsPose(joints: chain, basePosition: base)
                rig.applyTelemetryAndJoints(jointAngles: values, telemetry: [:], selectedJointID: "j3", lockedJointIDs: [])
                for (index, joint) in chain.enumerated() {
                    let node = try XCTUnwrap(rig.jointNodes[joint.id])
                    XCTAssertLessThan(simd_distance(node.simdWorldPosition, fk.jointPositions[index]), 1e-5)
                }
                let scenePose = rig.currentEndEffectorWorldPose(isSevenDOF: seven, specs: [], currentValues: values, lockedIDs: [])
                XCTAssertLessThan(simd_distance(scenePose.position, pose.position), 1e-5)
                XCTAssertLessThan(simd_length(KinematicPose.orientationError(from: scenePose.orientation, to: pose.orientation)), 1e-5)
                if !seven {
                    let solutions = AnalyticalArmIK.solveWorkbenchUR10e(target: pose, chain: chain)
                    XCTAssertLessThan(try XCTUnwrap(solutions.first).distanceFromCurrent, 0.01)
                    for sol in solutions {
                        let solved = IKSolver.defaultArmChain(isSevenDOF: false, specs: [], currentValues: sol.jointMap, lockedIDs: [])
                        let check = JacobianIKSolver.forwardKinematicsPose(joints: solved, basePosition: base)
                        XCTAssertLessThan(simd_distance(check.position, pose.position), 1e-4)
                    }
                }
                rig.setTFOverlayVisible(true)
                rig.applyCollisionHighlights(collidingLinks: ["j1", "j3"])
                rig.applyCollisionHighlights(collidingLinks: [])
            }
        }
    }

    func testMeshCacheSeparatesSameSizedRevisions() throws {
        func mesh(_ x: Int) throws -> Float {
            let data = Data("v 0 0 0\nv \(x) 0 0\nv 0 1 0\nf 1 2 3".utf8)
            return try XCTUnwrap(STLMeshLoader.shared.load(data: data, cacheKey: "base.obj")).boundingBox.max.x
        }
        XCTAssertEqual(try mesh(1), 1)
        XCTAssertEqual(try mesh(2), 2)
    }

    func testInvalidOrMissingGeometryCannotBecomeAnOfflineDownload() async throws {
        let rig = try URDFParser.parse(xmlString: """
        <robot name="arm"><link name="a"><visual><geometry><mesh filename="base.obj"/></geometry></visual></link></robot>
        """)
        for assets: [String: Data] in [[:], ["base.obj": Data("<html>404</html>".utf8)],
                                      ["base.obj": Data("version https://git-lfs.github.com/spec/v1".utf8)]] {
            do {
                try await RobotModelHub.validateMeshes(rig, assets: assets)
                XCTFail("Expected invalid mesh to be rejected")
            } catch { XCTAssertTrue(error.localizedDescription.contains("base.obj")) }
        }
    }

    func testRotatedSlideAndLockedJointPlanning() throws {
        let spec = try URDFParser.parse(xmlString: """
        <robot name="slider">
          <link name="base"/><link name="pivot"/><link name="tool"/>
          <joint name="turn" type="revolute"><parent link="base"/><child link="pivot"/>
            <origin xyz="0 0 1"/><axis xyz="0 0 1"/></joint>
          <joint name="slide" type="prismatic"><parent link="pivot"/><child link="tool"/>
            <origin rpy="0 0 1.57079632679"/><limit lower="0" upper="0.12"/></joint>
        </robot>
        """)
        XCTAssertEqual(spec.primaryIKChain().jointIDs, ["turn", "slide"])
        let scene = Robot3DSceneRig(modelType: .custom, customRig: spec)
        let node = try XCTUnwrap(scene.jointNodes["slide"])
        scene.setJointAngleImmediate(id: "slide", degrees: 0.08)
        XCTAssertEqual(node.simdPosition.y, 0.08, accuracy: 0.00001)
        scene.applyTelemetryAndJoints(jointAngles: ["slide": 0.05], telemetry: [:], selectedJointID: nil, lockedJointIDs: [])
        XCTAssertEqual(node.simdPosition.y, 0.05, accuracy: 0.00001)
        let result = RRTConnectPlanner.planRig(spec, specs: spec.autoJointAxisSpecs(), start: ["turn": 15],
            goal: ["turn": -20, "slide": 0.1], lockedIDs: ["turn"])
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.path.last, [15, 0.1])
    }

    func testInvalidTreeAndNumericLimitsCannotReplaceGoodModel() throws {
        let container = RuntimeContainer()
        let initial = NvidiaRobotTemplates.ur10Collaborator()
        _ = try container.hotSwap(package: initial).get()
        for invalid in ["<limit lower='nan' upper='1'/>", "<limit lower='3' upper='1'/>"] {
            var bad = initial
            bad.urdf = "<robot><link name='a'/><link name='b'/><joint name='j' type='revolute'><parent link='a'/><child link='b'/>\(invalid)</joint></robot>"
            XCTAssertThrowsError(try container.hotSwap(package: bad).get())
            XCTAssertNil(container.activePackage?.urdf)
        }
        XCTAssertThrowsError(try URDFParser.parse(xmlString: "<robot><link name='a'/><joint name='j'><parent link='a'/><child link='a'/></joint></robot>"))
        let link = DynamicLinkSpec(id: "root", visuals: [DynamicVisualSpec(type: .mesh, mesh: "base.stl", scale: [])])
        let model = CollisionChecker.generatePrimitives(from: CustomRigSpec(name: "bad-scale", links: [link], joints: []))
        XCTAssertEqual(model.primitivesByLink["root"]?.count, 1)
    }

    func testROSTrajectoryKeepsMetersAndFinalSample() throws {
        let waypoints = [JointWaypoint(name: "A", jointAnglesDeg: ["angle": 0, "slide": 0]),
                         JointWaypoint(name: "B", jointAnglesDeg: ["angle": 90, "slide": 0.08], durationSeconds: 2)]
        let plan = try XCTUnwrap(TrajectoryPlanner.plan(waypoints: waypoints, sampleRateHz: 60))
        let json = try XCTUnwrap(ROSBridgeProtocol.encodeJointTrajectoryPublish(topic: "/path", trajectory: plan,
                                                                               maxPoints: 7, linearIDs: ["slide"]))
        let packet = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let msg = try XCTUnwrap(packet["msg"] as? [String: Any])
        let points = try XCTUnwrap(msg["points"] as? [[String: Any]])
        XCTAssertEqual(points.count, 7)
        let end = try XCTUnwrap(points.last?["positions"] as? [Double])
        XCTAssertEqual(end[0], .pi / 2, accuracy: 1e-6)
        XCTAssertEqual(end[1], 0.08, accuracy: 1e-6)
    }

    @MainActor
    func testCleanLaunchAndSwitchEveryBuiltInModel() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let app = AppCoordinator(store: ProfileStore(baseDirectory: temp))
        XCTAssertEqual(app.activePackage.manifest.model3D, .arm6)
        for pkg in BuiltinTemplates.all() {
            _ = try app.applyHotReload(pkg, silentBanner: true, persist: false).get()
            guard let model = pkg.manifest.model3D else { continue }
            autoreleasepool {
                let scene = Robot3DSceneRig(modelType: model, customRig: app.activeRig, assets: pkg.assets ?? [:],
                                            initialAngles: app.liveJointAngles)
                XCTAssertTrue(scene.missingMeshNames.isEmpty, "\(pkg.manifest.name): \(scene.missingMeshNames)")
                scene.teardown()
            }
        }
    }
}
