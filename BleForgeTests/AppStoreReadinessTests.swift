import XCTest
@testable import BleForge

final class AppStoreReadinessTests: XCTestCase {
    func testPrivacyManifestIsBundledAndValid() throws {
        let url = try XCTUnwrap(
            Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
            "PrivacyInfo.xcprivacy must be bundled for App Store submission"
        )
        let data = try Data(contentsOf: url)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false)
        let apiTypes = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let categories = apiTypes.compactMap { $0["NSPrivacyAccessedAPIType"] as? String }
        XCTAssertTrue(categories.contains("NSPrivacyAccessedAPICategoryUserDefaults"))
        XCTAssertTrue(categories.contains("NSPrivacyAccessedAPICategoryFileTimestamp"))
    }

    func testInfoPlistContainsRequiredAppStoreComplianceKeys() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(info["ITSAppUsesNonExemptEncryption"] as? Bool, false)
        XCTAssertNotNil(info["NSBluetoothAlwaysUsageDescription"] as? String)
        XCTAssertNotNil(info["NSLocalNetworkUsageDescription"] as? String)
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, "eu.w0x7ce.twindeck")
        XCTAssertEqual(info["CFBundleShortVersionString"] as? String, "1.1.0")
    }
}
