import Foundation
import XCTest
@testable import DualVideoMessageCamera

final class BananaRecorderReadableGeometryTests: XCTestCase {
    func testOversizedHintsAreContainedAcrossViewportSizes() {
        for width in [CGFloat(68), 120, 275, 343, 620] {
            for height in [CGFloat(52), 98, 180, 480] {
                let safe = CGRect(x: 16, y: 24, width: width, height: height)
                for requested in [CGSize(width: 90, height: 40), CGSize(width: 600, height: 450), CGSize(width: 355, height: 720)] {
                    for x in [-90.0, 0, Double(width), Double(width + 400)] {
                        let proposed = CGRect(origin: CGPoint(x: x, y: -40), size: requested)
                        let actual = BananaRecorderReadableGeometry.panel(size: requested, near: proposed, in: safe)
                        XCTAssertTrue(safe.contains(actual))
                        XCTAssertEqual(actual.width, min(width, requested.width))
                        XCTAssertEqual(actual.height, min(height, requested.height))
                    }
                }
            }
        }
    }
    func testSignRowsNeverDropBelow44pt() {
        for width in stride(from: CGFloat(68), through: 650, by: 7) {
            let n = BananaRecorderReadableGeometry.columns(width: width, count: 9)
            XCTAssertTrue((1...9).contains(n)); XCTAssertLessThanOrEqual(CGFloat(n * 44 + 24), width)
        }
    }
    func testStackedReadingAreaMaintains44ptCancellationControl() {
        for time in [CGFloat(15), 20, 34, 58, 74] {
            for instructions in [CGFloat(18), 30, 48, 110] {
                let h = BananaRecorderReadableGeometry.timerHeight(time: time, instructions: instructions, stacked: true)
                XCTAssertGreaterThanOrEqual(h - ceil(max(34, time + 10)), 44)
                XCTAssertGreaterThanOrEqual(h, instructions + time + 12)
                XCTAssertGreaterThanOrEqual(BananaRecorderReadableGeometry.timerHeight(time: time, instructions: instructions, stacked: false), 44)
            }
        }
    }
}
