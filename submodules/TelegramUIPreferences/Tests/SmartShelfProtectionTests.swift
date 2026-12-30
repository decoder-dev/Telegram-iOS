import XCTest
import TelegramCore
import TelegramUIPreferences

/// Actual Telegram cached-user flags, not a mock view or fake network response.
final class SmartShelfProtectionTests: XCTestCase {
    func testCachedRestrictionTransitionsFailClosed() {
        let initial = CachedUserData()
        XCTAssertTrue(bananaFocusPrivateUserIsRestricted(nil))
        XCTAssertFalse(bananaFocusPrivateUserIsRestricted(initial))
        let receivedRestriction = initial.withUpdatedFlags([.copyProtectionEnabled])
        XCTAssertTrue(bananaFocusPrivateUserIsRestricted(receivedRestriction))
        let sentRestriction = receivedRestriction.withUpdatedFlags([.myCopyProtectionEnabled])
        XCTAssertTrue(bananaFocusPrivateUserIsRestricted(sentRestriction))
        let both = sentRestriction.withUpdatedFlags([.copyProtectionEnabled, .myCopyProtectionEnabled])
        XCTAssertTrue(bananaFocusPrivateUserIsRestricted(both))
        let unprotected = both.withUpdatedFlags([])
        XCTAssertFalse(bananaFocusPrivateUserIsRestricted(unprotected))
    }
}
