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
}
