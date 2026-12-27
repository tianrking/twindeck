import XCTest
@testable import BleForge

final class RobotHubAndOBJTests: XCTestCase {
    func testOBJMeshLoaderParsesTrianglesAndQuads() {
        let objText = """
        # Simple quad + triangle
        v 0 0 0
        v 1 0 0
        v 1 1 0
        v 0 1 0
        v 0.5 0.5 1
        f 1/1/1 2/2/2 3/3/3 4/4/4
        f 1 2 5
        """
        let data = Data(objText.utf8)
        let node = STLMeshLoader.shared.load(data: data, cacheKey: "test_quad.obj")
        XCTAssertNotNil(node)
        XCTAssertNotNil(node?.geometry)
        // 1 quad (= 2 triangles) + 1 triangle = 3 triangles
        XCTAssertEqual(node?.geometry?.elements.first?.primitiveCount, 3)
    }

    @MainActor
    func testHubMeshPathResolutionHandlesPackageURIsAndDAEStemFallback() {
        let hub = RobotModelHub.shared
        let repoPaths = [
            "Simulation/SO101/so101_new_calib.urdf",
            "Simulation/SO101/assets/base_motor_holder.stl",
            "Simulation/SO101/assets/upper_arm.obj",
            "robots/h1/meshes/torso_link.STL"
        ]
        let needed = [
            "assets/base_motor_holder.stl",
            "package://so101_desc/meshes/upper_arm.dae", // .dae should resolve to upper_arm.obj by stem!
            "package://h1_description/meshes/torso_link.stl"
        ]
        let resolved = hub.resolveMeshPaths(needed: needed, urdfDir: "Simulation/SO101", repoPaths: repoPaths)
        XCTAssertEqual(resolved["base_motor_holder.stl"], "Simulation/SO101/assets/base_motor_holder.stl")
        XCTAssertEqual(resolved["upper_arm.obj"], "Simulation/SO101/assets/upper_arm.obj")
        XCTAssertEqual(resolved["torso_link.STL"], "robots/h1/meshes/torso_link.STL")
    }

    @MainActor
    func testFeaturedCatalogAndCustomSourcesPersistence() {
        let catalog = HubFeaturedCatalog.entries()
        XCTAssertGreaterThanOrEqual(catalog.count, 20)
        XCTAssertTrue(catalog.contains(where: { $0.id == "lerobot-so101" }))
        XCTAssertTrue(catalog.contains(where: { $0.id == "nvidia-isaac-dd100" }))
        XCTAssertTrue(catalog.contains(where: { $0.id == "unitree-h1" }))

        let hub = RobotModelHub.shared
        hub.addCustomGitHubRepo(repoID: "https://github.com/myorg/my-spider-urdf", branch: "main", name: "My Custom Spider")
        XCTAssertTrue(hub.customEntries.contains(where: { $0.repoID == "myorg/my-spider-urdf" }))
        if let added = hub.customEntries.first(where: { $0.repoID == "myorg/my-spider-urdf" }) {
            hub.removeCustomEntry(added)
        }
        XCTAssertFalse(hub.customEntries.contains(where: { $0.repoID == "myorg/my-spider-urdf" }))
    }

    @MainActor
    func testDirectZeroAPIMeshCandidatesCoverROSAndRelativeAndDAE() {
        let hub = RobotModelHub.shared
        let so101 = hub.buildDirectMeshCandidates(
            rawMesh: "assets/base_so101_v2.stl",
            urdfPath: "Simulation/SO101/so101_new_calib.urdf"
        )
        XCTAssertEqual(so101.first, "Simulation/SO101/assets/base_so101_v2.stl")

        let piper = hub.buildDirectMeshCandidates(
            rawMesh: "package://piper_description/meshes/base_link.STL",
            urdfPath: "src/piper_description/urdf/piper_description.urdf"
        )
        XCTAssertEqual(piper.first, "src/piper_description/meshes/base_link.STL")

        let b2 = hub.buildDirectMeshCandidates(
            rawMesh: "package://b2_description/meshes/base_link.dae",
            urdfPath: "robots/b2_description/urdf/b2_description.urdf"
        )
        XCTAssertTrue(b2.contains("robots/b2_description/meshes/base_link.stl"))
        XCTAssertTrue(b2.contains("robots/b2_description/meshes/base_link.STL"))
    }

    @MainActor
    func testLiveDownloadSO101AndLoadInto3DWorkbench() async throws {
        let hub = RobotModelHub.shared
        let so101 = try XCTUnwrap(hub.featuredEntries.first(where: { $0.id == "lerobot-so101" }))
        let pkg = try await hub.downloadFromGitHub(so101)

        try ManifestValidator.validate(pkg.manifest)
        let rigSpec = try XCTUnwrap(pkg.resolvedCustomRig())
        XCTAssertGreaterThanOrEqual(rigSpec.links.count, 6)
        XCTAssertGreaterThanOrEqual(pkg.effectiveJointSpecs().count, 5)
        XCTAssertGreaterThanOrEqual(pkg.assets?.count ?? 0, 5, "Should download real SO-101 STL meshes via jsDelivr")

        let sceneRig = Robot3DSceneRig(
            modelType: .custom,
            customRig: rigSpec,
            assets: pkg.assets ?? [:],
            rigSignature: pkg.rigSignature
        )
        XCTAssertTrue(sceneRig.missingMeshNames.isEmpty)
        XCTAssertEqual(sceneRig.loadedMeshCount, rigSpec.links.flatMap(\.visuals).filter { $0.type == .mesh }.count)
        XCTAssertGreaterThanOrEqual(sceneRig.jointNodes.count, 5)

        let coordinator = AppCoordinator()
        try coordinator.saveAndRegisterHubPackage(pkg)
        let res = coordinator.applyHotReload(pkg, silentBanner: true, persist: false)
        if case .failure(let err) = res {
            XCTFail("Failed to activate downloaded SO-101: \(err)")
        }
        XCTAssertEqual(coordinator.activePackage.manifest.id, pkg.manifest.id)
    }

    @MainActor
    func testRobotDescriptions102RegistryAndNVIDIAIsaacZoneLoadAndDownloadIiwa7() async throws {
        let registry = HubFeaturedCatalog.loadRobotDescriptionsRegistry()
        XCTAssertGreaterThanOrEqual(registry.count, 100, "Bundled robot-descriptions registry must contain 100+ verified robots")

        let expectedIDs = ["rd-iiwa7", "rd-yumi", "rd-baxter", "rd-anymal-c", "rd-cassie", "rd-ability-hand", "rd-cf2", "rd-skydio-x2", "rd-fetch", "rd-tiago", "rd-talos", "rd-gr1"]
        let idSet = Set(registry.map(\.id))
        for expected in expectedIDs {
            XCTAssertTrue(idSet.contains(expected), "Missing iconic robot-descriptions entry: \(expected)")
        }

        let nvidiaZone = HubFeaturedCatalog.nvidiaIsaacAndPhysicalAIEntries()
        XCTAssertGreaterThanOrEqual(nvidiaZone.count, 25, "NVIDIA Isaac / PhysicalAI zone should contain 25+ entries")

        // Live download KUKA iiwa 7 from pinned robot-descriptions commit via jsDelivr
        let iiwa7 = try XCTUnwrap(registry.first(where: { $0.id == "rd-iiwa7" }))
        let pkg = try await RobotModelHub.shared.downloadFromGitHub(iiwa7)
        try ManifestValidator.validate(pkg.manifest)
        let rig = try XCTUnwrap(pkg.resolvedCustomRig())
        XCTAssertGreaterThanOrEqual(pkg.effectiveJointSpecs().count, 7)
        let sceneRig = Robot3DSceneRig(modelType: .custom, customRig: rig, assets: pkg.assets ?? [:], rigSignature: pkg.rigSignature)
        XCTAssertTrue(sceneRig.missingMeshNames.isEmpty)
        XCTAssertEqual(sceneRig.loadedMeshCount, 8)
        XCTAssertEqual(pkg.assets?.count, 8)
        XCTAssertGreaterThanOrEqual(sceneRig.jointNodes.count, 7)
    }

    func testColladaTransformsScaleAndMeshValidation() throws {
        let xml = """
        <COLLADA><asset><unit meter="0.001"/><up_axis>Y_UP</up_axis></asset>
        <library_geometries><geometry id="g"><mesh>
        <source id="xyz"><float_array>0 0 0 1000 0 0 1000 1000 0 0 1000 0</float_array>
        <technique_common><accessor stride="3"/></technique_common></source>
        <vertices id="v"><input semantic="POSITION" source="#xyz"/></vertices>
        <polylist count="1"><input semantic="VERTEX" source="#v" offset="1"/>
        <vcount>4</vcount><p>0 0 0 1 0 2 0 3</p></polylist></mesh></geometry></library_geometries>
        <library_visual_scenes><visual_scene><node><translate>1000 0 0</translate>
        <node><matrix>1 0 0 0 0 1 0 0 0 0 1 2000 0 0 0 1</matrix>
        <instance_geometry url="#g"/></node></node></visual_scene></library_visual_scenes></COLLADA>
        """
        let data = Data(xml.utf8)
        let (points, normals) = try XCTUnwrap(ColladaMesh.triangles(data))
        XCTAssertEqual(points.count, 6)
        XCTAssertEqual(points[2], SIMD3<Float>(2, -2, 1))
        XCTAssertEqual(normals[0], SIMD3<Float>(0, -1, 0))
        let mesh = try XCTUnwrap(STLMeshLoader.shared.load(data: data, cacheKey: "part.DAE"))
        XCTAssertEqual(mesh.geometry?.elements.first?.primitiveCount, 2)
        for bad in ["999999999999999999999", "-1", "4"] {
            let corrupt = xml.replacingOccurrences(of: "0 3</p>", with: "0 \(bad)</p>")
            XCTAssertNil(STLMeshLoader.shared.load(data: Data(corrupt.utf8), cacheKey: "part.DAE"))
        }
    }

    func testPassiveWheelAndAnchoredBaseDoNotExposeSentinelLimits() throws {
        let rig = try URDFParser.parse(xmlString: """
        <robot name="rover"><link name="world"/><link name="base"/><link name="tire"/>
        <joint type="floating" name="root"><parent link="world"/><child link="base"/>
        <limit lower="-1000000" upper="1000000"/></joint>
        <joint type="revolute" name="wheel_L_Joint"><parent link="base"/><child link="tire"/>
        <limit lower="-1000000" upper="1000000"/></joint></robot>
        """)
        XCTAssertTrue(rig.autoJointAxisSpecs().isEmpty)
        XCTAssertEqual(rig.links.count, 3)
    }

    @MainActor
    func testLiveKinovaAndCrazyflieVisualGeometry() async throws {
        let hub = RobotModelHub.shared
        let entries = hub.featuredEntries + HubFeaturedCatalog.loadRobotDescriptionsRegistry()
        for (id, count) in [("rd-cf2", 1), ("kinova-gen3-7dof", 8)] {
            let entry = try XCTUnwrap(entries.first { $0.id == id })
            let pkg = try await hub.downloadFromGitHub(entry)
            try ManifestValidator.validate(pkg.manifest)
            let rig = try XCTUnwrap(pkg.resolvedCustomRig())
            let scene = Robot3DSceneRig(modelType: .custom, customRig: rig,
                                        assets: pkg.assets ?? [:], rigSignature: pkg.rigSignature)
            XCTAssertTrue(scene.missingMeshNames.isEmpty)
            XCTAssertEqual(scene.loadedMeshCount, count)
            XCTAssertEqual(pkg.assets?.count, count)
            if id == "rd-cf2" {
                XCTAssertTrue(ColladaMesh.hasHeader(try XCTUnwrap(pkg.assets?.values.first)))
            } else {
                XCTAssertEqual(rig.autoJointAxisSpecs().count, 7)
            }
        }
    }
}
