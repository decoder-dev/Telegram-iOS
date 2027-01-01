import UIKit
import XCTest
import DualRoundVideoModel
@testable import DualVideoMessageCamera

@available(iOS 17.0, *)
final class BananaShapeAccessibilityTests: XCTestCase {
    @MainActor
    func testChoicesReachTheSameLiveLockAndOwnerChecksWithoutGestureOrSend() {
        let p = ShapePickerView(title: "Form", names: [.circle: "Circle", .heart: "Heart", .hexagon: "Hexagon", .squircle: "Squircle"], lockedValue: "Premium")
        XCTAssertTrue(p.isAccessibilityElement)
        XCTAssertTrue(p.accessibilityTraits.contains(.button))
        XCTAssertEqual(p.accessibilityCustomActions?.count, 4)
        XCTAssertEqual(p.accessibilityValue, "Circle")
        XCTAssertGreaterThanOrEqual(ShapePickerView.minimumLength, CGFloat(4 * 44))
        var activated = 0
        p.showSystemChoices = { activated += 1; return true }
        XCTAssertTrue(p.accessibilityActivate())
        XCTAssertEqual(activated, 1)
        var selected: [DualRoundVideoShape] = []
        var offered: [DualRoundVideoShape] = []
        p.onSelect = { selected.append($0) }
        p.onLockedShape = { offered.append($0) }
        p.setLocked(true, except: .circle, animated: false)
        XCTAssertEqual(p.choiceTitle(.heart), "Heart, Premium")
        XCTAssertTrue(p.chooseFromSystem(.heart))
        XCTAssertEqual(offered, [.heart])
        XCTAssertTrue(selected.isEmpty)
        XCTAssertEqual(p.selected, .circle)
        p.setLocked(false, except: .circle, animated: false)
        for shape in DualRoundVideoShape.allCases {
            XCTAssertTrue(p.chooseFromSystem(shape))
        }
        XCTAssertEqual(selected, Array(DualRoundVideoShape.allCases.filter { $0 != .circle }))
        XCTAssertEqual(p.accessibilityValue, p.choiceTitle(p.selected))
        p.canChoose = { false }
        XCTAssertFalse(p.chooseFromSystem(.heart))
        XCTAssertFalse(p.accessibilityActivate())
        XCTAssertEqual(activated, 1)
        XCTAssertEqual(offered, [.heart])
    }
}
