import XCTest
@testable import BleForge

final class StoreManagerTests: XCTestCase {
    func testProductIDsFollowReverseDomainRule() {
        for item in TwinDeckProductID.allCases {
            XCTAssertTrue(item.rawValue.hasPrefix("eu.w0x7ce.twindeck."), "IAP product ID must use eu.w0x7ce.twindeck.* prefix: \(item.rawValue)")
            XCTAssertFalse(item.rawValue.hasPrefix("com."))
        }
        XCTAssertEqual(TwinDeckProductID.allCases.count, 3)
    }

    @MainActor
    func testStoreManagerInitializesCleanly() {
        let mgr = StoreManager.shared
        XCTAssertFalse(mgr.activePlanSummary.isEmpty)
        XCTAssertTrue(TwinDeckProductID.proYearly.isRecommended)
        XCTAssertNotNil(TwinDeckProductID.proYearly.badgeText)
        XCTAssertNotNil(TwinDeckProductID.proLifetime.badgeText)
    }
}
