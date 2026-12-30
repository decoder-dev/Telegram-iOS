import Foundation
import XCTest
import UIKit

/// Identical source is run on baseline and candidate, on matched Apple test devices.
/// These tests collect real app metrics. Their presence is not evidence of execution.
final class BananaGramUXPerformanceUITests: XCTestCase {
    private let app = XCUIApplication()
    private let draft = "A short draft\nA second line for the composer."

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app.terminate()
    }

    private func seed(_ extra: [String] = []) {
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["--ui-test", "--ui-test-fixture"] + extra
        app.launch()
        XCTAssertTrue(app.windows["UITestFixture.Success"].waitForExistence(timeout: 180))
        app.terminate()
    }

    private func configure(_ screen: String) {
        app.launchArguments = ["--ui-test", "--ui-test-keep-data", "--ui-test-screen", screen,
                               "--ui-test-theme", "day", "--ui-test-language", "en",
                               "--ui-test-skip-permission-prompts"]
    }

    private func id(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@",name)).firstMatch
    }

    private func options(manual: Bool = false) -> XCTMeasureOptions {
        let value = XCTMeasureOptions()
        value.iterationCount = 5
        if manual { value.invocationOptions = [.manuallyStart, .manuallyStop] }
        return value
    }

    private func appMetrics() -> [XCTMetric] {
        [XCTClockMetric(), XCTCPUMetric(application: app), XCTMemoryMetric(application: app)]
    }

    @available(iOS 14.0, *)
    func testResponsiveColdLaunch() {
        seed()
        configure("chats")
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: options(manual: true)) {
            if app.state != .notRunning { app.terminate() }
            startMeasuring()
            app.launch()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
            stopMeasuring()
            // The measured launch must also open the actual populated app fixture,
            // not a blank screen that makes the launch score look good.
            XCTAssertTrue(id("search.open").waitForExistence(timeout: 90))
            XCTAssertTrue(app.descendants(matching: .any).matching(
                NSPredicate(format:"label BEGINSWITH %@", "Мария Козлова")).firstMatch.waitForExistence(timeout: 30))
        }
    }

    @available(iOS 15.0, *)
    func testScrollAppMetrics() {
        seed(["--ui-test-seed-archive-gestures"])
        configure("chats")
        app.launch()
        XCTAssertTrue(id("search.open").waitForExistence(timeout: 90))
        let scrollPeers = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", "QA Scroll Chat "))
        func visiblePeers() -> Set<String> {
            Set(scrollPeers.allElementsBoundByIndex.filter { $0.isHittable }.map { $0.label })
        }
        // Start each iteration at equivalent top-most content, record actual motion,
        // and verify that the drag revealed real list cells. No invented frames.
        measure(metrics: appMetrics() + [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options(manual: true)) {
            app.swipeDown()
            app.swipeDown()
            let before = visiblePeers()
            startMeasuring()
            app.swipeUp()
            app.swipeUp()
            stopMeasuring()
            let after = visiblePeers()
            XCTAssertFalse(after.isEmpty)
            XCTAssertNotEqual(before, after)
            app.swipeDown()
            app.swipeDown()
        }
    }

    func testTypingAppMetrics() {
        seed()
        configure("chat:user:1001:keyboard")
        app.launchArguments += ["--ui-test-rich-input-mode", "1"]
        app.launch()
        let editor = id("chat.input")
        let expected = NSPredicate(format: "value == %@", draft)
        let inserted = NSPredicate(format: "value == %@", draft + "x")
        XCTAssertTrue(editor.waitForExistence(timeout:90))
        XCTAssertTrue(expected.evaluate(with:editor), "Seed draft must be the complete two-line value")
        // Move to the end without typing text into a different field.
        editor.tap()
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.8)).tap()
        measure(metrics: appMetrics(), options: options(manual: true)) {
            startMeasuring()
            app.typeText("x")
            stopMeasuring()
            XCTAssertTrue(inserted.evaluate(with: editor), "Typing must extend this draft exactly")
            app.typeText(XCUIKeyboardKey.delete.rawValue)
            XCTAssertTrue(expected.evaluate(with: editor), "Reset must preserve identical initial draft")
        }
    }

    func testSearchAppMetrics() {
        seed()
        configure("chats")
        app.launch()
        let open = id("search.open")
        XCTAssertTrue(open.waitForExistence(timeout: 90))
        let field = id("search.field")
        let result = app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@", "Команда BananaGram")).firstMatch
        measure(metrics: appMetrics(), options: options(manual: true)) {
            startMeasuring()
            open.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText("bananagram")
            XCTAssertTrue(result.waitForExistence(timeout: 20), "Measure a real result, not just text insertion")
            stopMeasuring()
            XCTAssertEqual(field.value as? String,"bananagram")
            let cancel = id("search.cancel")
            if cancel.exists {
                cancel.tap()
            } else {
                let labelCancel = app.buttons["Cancel"]
                XCTAssertTrue(labelCancel.waitForExistence(timeout:10))
                labelCancel.tap()
            }
            XCTAssertTrue(open.waitForExistence(timeout:20))
        }
    }

    func testIdleForegroundAppMetrics() {
        seed()
        configure("chats")
        app.launch()
        XCTAssertTrue(id("search.open").waitForExistence(timeout:90))
        // Five observable idle windows; compare against baseline, plus real
        // Instruments trace for timer/network/model work. CPU metric alone
        // is not a battery measurement.
        measure(metrics: [XCTCPUMetric(application: app), XCTMemoryMetric(application: app)], options: options()) {
            Thread.sleep(forTimeInterval:60)
        }
    }
}
