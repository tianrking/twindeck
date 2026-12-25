import XCTest
@testable import BleForge

final class Channel3StoreTests: XCTestCase {
    func testProfileStoreSaveLoadExportImportDelete() throws {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("BleForgeStoreTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = ProfileStore(baseDirectory: tmpDir)
        var pkg = BuiltinTemplates.robotChassisLua()
        pkg.manifest.id = "eu.w0x7ce.custom.arm-bot"
        pkg.manifest.name = "机械臂调试台"
        pkg.revision = "store-v1"
        pkg.source = .lan

        try store.save(pkg, syncToICloud: false)
        let loaded = store.loadAll()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.manifest.id, "eu.w0x7ce.custom.arm-bot")
        XCTAssertEqual(loaded.first?.revision, "store-v1")

        // Export to temporary .blepkg and import into a second store (simulating AirDrop / Files handoff)
        let exportedURL = try store.exportToTemporaryFile(pkg)
        XCTAssertEqual(exportedURL.pathExtension, "blepkg")

        let tmpDir2 = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("BleForgeStoreTest2-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir2) }

        let store2 = ProfileStore(baseDirectory: tmpDir2)
        let imported = try store2.importFile(at: exportedURL)
        XCTAssertEqual(imported.source, .file)
        XCTAssertEqual(imported.manifest.name, "机械臂调试台")
        XCTAssertEqual(store2.loadAll().count, 1)

        store2.delete(profileID: imported.manifest.id)
        XCTAssertTrue(store2.loadAll().isEmpty)
    }
}
