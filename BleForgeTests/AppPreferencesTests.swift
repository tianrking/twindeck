import XCTest
@testable import BleForge

final class AppPreferencesTests: XCTestCase {
    @MainActor
    func testPreferencesPersistAndResetCleanly() {
        let suiteName = "eu.w0x7ce.twindeck.tests.prefs.\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: suiteName)!
        defer { ud.removePersistentDomain(forName: suiteName) }

        let prefs = AppPreferences(defaults: ud)
        XCTAssertEqual(prefs.appearanceMode, .system)
        XCTAssertTrue(prefs.hapticsEnabled)
        XCTAssertEqual(prefs.bleCommandRateHz, 20)
        XCTAssertEqual(prefs.bleCommandMinInterval, 0.05, accuracy: 1e-6)
        XCTAssertEqual(prefs.hubMirrorPolicy, .auto)

        prefs.appearanceMode = .dark
        prefs.hapticsEnabled = false
        prefs.show3DFloorGrid = false
        prefs.bleCommandRateHz = 30
        prefs.hubMirrorPolicy = .chinaAccelerated

        // Reload from same UserDefaults suite and verify persistence
        let reloaded = AppPreferences(defaults: ud)
        XCTAssertEqual(reloaded.appearanceMode, .dark)
        XCTAssertEqual(reloaded.preferredColorScheme, .dark)
        XCTAssertFalse(reloaded.hapticsEnabled)
        XCTAssertFalse(reloaded.show3DFloorGrid)
        XCTAssertEqual(reloaded.bleCommandRateHz, 30)
        XCTAssertEqual(reloaded.bleCommandMinInterval, 1.0 / 30.0, accuracy: 1e-6)
        XCTAssertEqual(reloaded.hubMirrorPolicy, .chinaAccelerated)

        reloaded.resetToDefaults()
        XCTAssertEqual(reloaded.appearanceMode, .system)
        XCTAssertTrue(reloaded.hapticsEnabled)
        XCTAssertEqual(reloaded.bleCommandRateHz, 20)
    }
}
