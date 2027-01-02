import XCTest
import UIKit
import AnimatedCountLabelNode
@testable import StoryFooterPanelComponent

final class StoryFooterCountSegmentTests: XCTestCase {
    private func text(_ count: Int) -> String {
        guard case let .number(value, string) = storyFooterCountSegment(count) else {
            XCTFail("expected a number segment")
            return ""
        }
        XCTAssertEqual(value, count)
        return string.string
    }

    func testSmallCountsReadInFull() {
        XCTAssertEqual(self.text(1), "1")
        XCTAssertEqual(self.text(999), "999")
    }

    // Issue #246: the likes beside "160.9K" views read "151140".
    func testThousandsAreCompact() {
        XCTAssertEqual(self.text(160936), "160.9K")
        XCTAssertEqual(self.text(151140), "151.1K")
        XCTAssertEqual(self.text(10000), "10K")
    }

    func testMillionsAreCompact() {
        XCTAssertEqual(self.text(1234567), "1.2M")
        XCTAssertEqual(self.text(3000000), "3M")
    }

    func testCompactCountsRespectResolvedFontSize() throws {
        guard case let .number(value, string) = storyFooterCountSegment(151140, fontSize: 34.0) else {
            XCTFail("expected a number segment")
            return
        }
        XCTAssertEqual(value, 151140)
        XCTAssertEqual(string.string, "151.1K")
        let font = try XCTUnwrap(string.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertEqual(font.pointSize, 30.0)
    }

    func testChannelViewCounterRemainsAccessibleWithoutTextSuffix() {
        XCTAssertTrue(storyFooterShowsViewStats(displayViews: true, isPending: false, isChannel: true, hasViewLabel: false))
        XCTAssertTrue(storyFooterShowsViewStats(displayViews: true, isPending: false, isChannel: false, hasViewLabel: true))
        XCTAssertFalse(storyFooterShowsViewStats(displayViews: true, isPending: false, isChannel: false, hasViewLabel: false))
        XCTAssertFalse(storyFooterShowsViewStats(displayViews: false, isPending: false, isChannel: true, hasViewLabel: false))
        XCTAssertFalse(storyFooterShowsViewStats(displayViews: true, isPending: true, isChannel: true, hasViewLabel: false))
    }

}
