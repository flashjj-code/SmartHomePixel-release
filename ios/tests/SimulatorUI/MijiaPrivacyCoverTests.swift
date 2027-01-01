import UIKit
import XCTest

final class MijiaPrivacyCoverTests: XCTestCase {
    @MainActor func testCoverAndAccessibilityFollowAppActivity() {
        let page = UIView()
        let cover = UIView()
        page.addSubview(cover)

        MijiaControlBridge.applyPrivacyCover(cover, to: page, appIsActive: false)
        XCTAssertFalse(cover.isHidden)
        XCTAssertTrue(page.accessibilityElementsHidden)

        MijiaControlBridge.applyPrivacyCover(cover, to: page, appIsActive: true)
        XCTAssertTrue(cover.isHidden)
        XCTAssertFalse(page.accessibilityElementsHidden)

        MijiaControlBridge.applyPrivacyCover(cover, to: page, appIsActive: false)
        XCTAssertFalse(cover.isHidden)
        XCTAssertTrue(page.accessibilityElementsHidden)
    }
}
