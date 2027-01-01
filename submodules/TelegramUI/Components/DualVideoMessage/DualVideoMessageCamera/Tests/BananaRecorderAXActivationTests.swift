import UIKit
import XCTest
@testable import DualVideoMessageCamera

@available(iOS 17.0, *)
@MainActor
final class BananaRecorderAXActivationTests: XCTestCase {
    func testDetachedOrRevokedControlsCannotActivateEvenFromOldAXReference() {
        let root = UIView()
        root.bounds = CGRect(x: 0, y: 0, width: 100, height: 52)
        var allowed = true, sends = 0, edits = 0
        let e = BananaRecorderAXElement(container: root, rect: { root.bounds }, title: { "Clip" }, enabled: { allowed },
            activate: { sends += 1; return true }, adjust: { _ in edits += 1 })
        _ = e.accessibilityLabel; _ = e.accessibilityValue; _ = e.accessibilityFrame
        XCTAssertFalse(e.isAccessibilityElement)
        XCTAssertFalse(e.accessibilityActivate())
        e.accessibilityIncrement()
        allowed = false
        _ = e.accessibilityLabel; _ = e.accessibilityFrame
        XCTAssertFalse(e.accessibilityActivate())
        e.accessibilityDecrement()
        XCTAssertEqual(sends, 0); XCTAssertEqual(edits, 0)
    }
}
