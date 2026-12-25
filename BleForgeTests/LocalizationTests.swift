import XCTest
@testable import BleForge

final class LocalizationTests: XCTestCase {
    func testAllEightLanguageBundlesLoadAndResolveCoreKeys() {
        let mgr = LocalizationManager.shared
        let original = mgr.selectedLanguage
        defer { mgr.selectedLanguage = original }

        let requiredKeys = [
            "tab.dashboard",
            "tab.hub",
            "tab.monitor",
            "tab.devices",
            "tab.library",
            "scene3d.mode.orbit",
            "scene3d.mode.drag_vehicle",
            "settings.title",
            "paywall.headline",
            "paywall.purchase_btn",
            "paywall.restore"
        ]

        for lang in AppLanguage.concreteLanguages {
            for key in requiredKeys {
                let value = mgr.string(forLanguage: lang.rawValue, key: key)
                XCTAssertNotNil(value, "Missing key '\(key)' in \(lang.rawValue).lproj")
                XCTAssertFalse(value?.isEmpty ?? true, "Empty value for '\(key)' in \(lang.rawValue).lproj")
            }
        }

        // Verify live switching updates L10n.t immediately
        mgr.selectedLanguage = .en
        XCTAssertEqual(L10n.t("tab.dashboard"), "Workbench")
        mgr.selectedLanguage = .ja
        XCTAssertEqual(L10n.t("tab.dashboard"), "ワークベンチ")
        mgr.selectedLanguage = .de
        XCTAssertEqual(L10n.t("tab.dashboard"), "Werkbank")
        mgr.selectedLanguage = .zhHans
        XCTAssertEqual(L10n.t("tab.dashboard"), "工作台")
    }
}
