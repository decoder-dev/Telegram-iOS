import Foundation
import UIKit
import XCTest
import Display
import SwiftSignalKit
import TelegramUIPreferences
import TelegramPresentationData

final class SystemTextSizeTests: XCTestCase {
    func testEverySystemContentSizeCategoryKeepsItsBodyPointSize() {
        let categories: [(UIContentSizeCategory, PresentationFontSize)] = [
            (.extraSmall, .extraSmall), (.small, .small), (.medium, .medium), (.large, .regular),
            (.extraLarge, .large), (.extraExtraLarge, .systemExtraExtraLarge), (.extraExtraExtraLarge, .extraLarge),
            (.accessibilityMedium, .accessibilityMedium), (.accessibilityLarge, .accessibilityLarge),
            (.accessibilityExtraLarge, .accessibilityExtraLarge), (.accessibilityExtraExtraLarge, .accessibilityExtraExtraLarge),
            (.accessibilityExtraExtraExtraLarge, .accessibilityExtraExtraExtraLarge)
        ]
        var previousSize: CGFloat = 0.0
        for (category, expected) in categories {
            let pointSize = UIFont.preferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: category)).pointSize
            let step = PresentationFontSize(systemFontSize: pointSize)
            XCTAssertEqual(step, expected, "\(category.rawValue)")
            XCTAssertEqual(step.baseDisplaySize, pointSize, "\(category.rawValue) must not be rounded down")
            XCTAssertGreaterThan(pointSize, previousSize)
            previousSize = pointSize
        }
        XCTAssertEqual(PresentationFontSize(systemFontSize: .nan), .regular)
        XCTAssertEqual(PresentationFontSize(systemFontSize: .infinity), .regular)
        XCTAssertEqual(PresentationFontSize(systemFontSize: 0.0), .regular)
    }

    func testManualFontSettingsKeepTheirSevenPersistedValues() {
        XCTAssertEqual(PresentationFontSize.manualSizes.map(\.rawValue), [0, 1, 6, 2, 3, 4, 5])
        XCTAssertEqual(PresentationFontSize.manualSizes.map(\.baseDisplaySize), [14.0, 15.0, 16.0, 17.0, 19.0, 23.0, 26.0])
        for size in PresentationFontSize.allCases {
            XCTAssertEqual(PresentationFontSize(manualRawValue: size.rawValue), size.isSystemOnly ? nil : size)
            XCTAssertFalse(size.manualSelection.isSystemOnly)
        }
        XCTAssertNil(PresentationFontSize(manualRawValue: -1))
        XCTAssertNil(PresentationFontSize(manualRawValue: Int32.max))

        let settings = PresentationThemeSettings.defaultSettings.withUpdatedFontSizes(fontSize: .systemExtraExtraLarge, listsFontSize: .accessibilityExtraExtraExtraLarge)
        XCTAssertEqual(settings.fontSize, .large)
        XCTAssertEqual(settings.listsFontSize, .extraLargeX2)
    }

    func testFontChangesAreDeliveredAndStopAfterDisposal() {
        let changed = self.expectation(description: "Initial font and changed font")
        changed.expectedFulfillmentCount = 2
        var received: [CGFloat] = []
        var expectedSize: CGFloat?
        let disposable = systemBodyFontSize().start(next: { size in
            received.append(size)
            changed.fulfill()
        })
        defer { disposable.dispose() }

        DispatchQueue.main.async {
            let currentSize = UIFont.preferredFont(forTextStyle: .body).pointSize
            let smallTraits = UITraitCollection(preferredContentSizeCategory: .extraSmall)
            let smallSize = UIFont.preferredFont(forTextStyle: .body, compatibleWith: smallTraits).pointSize
            let category: UIContentSizeCategory = currentSize == smallSize ? .accessibilityExtraExtraExtraLarge : .extraSmall
            expectedSize = UIFont.preferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: category)).pointSize
            NotificationCenter.default.post(name: UIContentSizeCategory.didChangeNotification, object: nil, userInfo: [UIContentSizeCategory.newValueUserInfoKey: category.rawValue])
        }
        self.wait(for: [changed], timeout: 2.0)
        XCTAssertEqual(received.count, 2)
        XCTAssertEqual(received.last, expectedSize)

        disposable.dispose()
        let disposed = self.expectation(description: "Notification after disposal")
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: UIContentSizeCategory.didChangeNotification, object: nil, userInfo: [UIContentSizeCategory.newValueUserInfoKey: UIContentSizeCategory.large.rawValue])
            disposed.fulfill()
        }
        self.wait(for: [disposed], timeout: 2.0)
        XCTAssertEqual(received.count, 2)
    }
}
