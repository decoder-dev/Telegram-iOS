import Foundation
import XCTest
import MosaicLayout

final class MosaicLayoutTests: XCTestCase {
    func testSingleItemFillsRowWithFiniteHeight() {
        let limit = CGSize(width: 240, height: 300)
        let examples: [(CGSize, CGFloat)] = [
            (CGSize(width: 180, height: 180), 240),
            (CGSize(width: 800, height: 100), 30),
            (CGSize(width: 100, height: 800), 300),
            (CGSize(width: 0, height: 350), 300),
            (CGSize(width: .infinity as CGFloat, height: 100), 300)
        ]
        for (size, height) in examples {
            let (frames, result) = chatMessageBubbleMosaicLayout(maxSize: limit, itemSizes: [size])
            XCTAssertEqual(result, CGSize(width: 240, height: height))
            XCTAssertEqual(frames.map { $0.0 }, [CGRect(x: 0, y: 0, width: 240, height: height)])
            XCTAssertEqual(frames.map { $0.1 }, [[.top, .bottom, .left, .right]])
        }
    }

    func testTwoSquareItemsShareRow() {
        let (frames, result) = chatMessageBubbleMosaicLayout(
            maxSize: CGSize(width: 240, height: 300),
            itemSizes: [CGSize(width: 180, height: 180), CGSize(width: 200, height: 200)],
            spacing: 2
        )
        XCTAssertEqual(result, CGSize(width: 240, height: 119))
        XCTAssertEqual(frames.map { $0.0 }, [CGRect(x: 0, y: 0, width: 119, height: 119), CGRect(x: 121, y: 0, width: 119, height: 119)])
    }
}
