import Foundation
import XCTest
@testable import DualVideoMessageCamera

final class BananaPreviewControlGeometryTests: XCTestCase {
    func testPhysicalAndAccessibleTrimsKeepBoundsAndMinimum() {
        var checks = 0
        for width in [CGFloat(88), 146, 229, 400] {
            let minimum: CGFloat = 44
            for x in [CGFloat(-200), 0, 15, 85, 220, 500, .infinity, .nan] {
                for start in [false, true] {
                    let input: ClosedRange<CGFloat> = 0.0 ... 1.0
                    let clipped = BananaPreviewControlGeometry.limit(x, start: start, kept: input, width: width, minimum: minimum)
                    XCTAssertGreaterThanOrEqual(clipped.lowerBound, 0)
                    XCTAssertLessThanOrEqual(clipped.upperBound, 1)
                    XCTAssertGreaterThanOrEqual((clipped.upperBound - clipped.lowerBound) * width + 0.00001, minimum)
                    XCTAssertEqual(start ? clipped.upperBound : clipped.lowerBound, start ? 1 : 0)
                    if !x.isFinite { XCTAssertEqual(clipped, input) }
                    checks += 1
                }
            }
        }
        XCTAssertEqual(checks, 64)
    }

    func testTrimTargetsAreDistinctNeverOverlapSendAndKeep44Points() {
        for width in [CGFloat(88), 147, 231, 347] {
            let strip = CGRect(x: 2, y: 2, width: width, height: 36)
            for left in stride(from: strip.minX, through: strip.maxX, by: 7) {
                for right in stride(from: left, through: strip.maxX, by: 11) {
                    guard let a = BananaPreviewControlGeometry.handleTarget(start: true, in: strip, left: left, right: right),
                          let b = BananaPreviewControlGeometry.handleTarget(start: false, in: strip, left: left, right: right) else {
                        return XCTFail("Both targets must exist in a usable strip.")
                    }
                    XCTAssertEqual(a.size, CGSize(width: 44, height: 44)); XCTAssertEqual(b.size, a.size)
                    XCTAssertGreaterThanOrEqual(a.minX, strip.minX); XCTAssertLessThanOrEqual(a.maxX, b.minX)
                    XCTAssertLessThanOrEqual(b.maxX, strip.maxX)
                }
            }
        }
    }

    func testFrameNearEdgesIsInsideWindowSafeAreaAtLeast44() {
        let safe = CGRect(x: 15, y: 28, width: 290, height: 590)
        for x in stride(from: safe.minX, to: safe.maxX, by: 8) {
            for y in stride(from: safe.minY, to: safe.maxY, by: 19) {
                let target = BananaPreviewControlGeometry.safeTarget(CGRect(x: x, y: y, width: 5, height: 11), inside: safe)
                XCTAssertEqual(target.size, CGSize(width: 44, height: 44))
                XCTAssertTrue(safe.contains(target))
            }
        }
        XCTAssertEqual(BananaPreviewControlGeometry.safeTarget(.zero, inside: safe), .zero)
    }
}
