import Foundation
import XCTest
import UIKit

/// Black-box tests against the actual app. Never use a signed-in personal account.
/// --ui-test isolates data; the first launch of each test uses a fresh offline fixture.
final class BananaGramIndependentReleaseUITests: XCTestCase {
    private let app = XCUIApplication()
    private let maria = "Мария Козлова"
    private let victor = "Виктор Кравцов"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app.terminate()
    }

    private func launch(_ screen: String, fresh: Bool = false, theme: String? = nil,
                        extra: [String] = []) {
        if app.state != .notRunning { app.terminate() }
        if fresh {
            // Seed launch returns before installing the normal signed-in root.
            // Wait for the real transaction completion (the same point as ui-test-login.done),
            // then terminate and reopen the isolated account. No sleeps or personal account.
            app.launchArguments = ["--ui-test", "--ui-test-fixture"] + extra
            app.launch()
            XCTAssertTrue(app.windows["UITestFixture.Success"].waitForExistence(timeout: 180),
                          "Offline fixture transaction did not finish")
            app.terminate()
        }
        var args = ["--ui-test", "--ui-test-keep-data",
                    "--ui-test-screen", screen, "--ui-test-language", "en",
                    "--ui-test-skip-permission-prompts"]
        if let theme { args += ["--ui-test-theme", theme] }
        app.launchArguments = args + extra
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
    }

    private func element(_ predicate: NSPredicate) -> XCUIElement {
        app.descendants(matching: .any).matching(predicate).firstMatch
    }

    private func identified(_ id: String) -> XCUIElement {
        element(NSPredicate(format: "identifier == %@", id))
    }

    private func row(_ label: String) -> XCUIElement {
        element(NSPredicate(format: "label BEGINSWITH %@", label))
    }

    private func requireChat(_ name: String) {
        XCTAssertTrue(element(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                         "chat.title", name)).waitForExistence(timeout: 60))
    }

    private func requireDraft(_ text: String) {
        let pred = NSPredicate(format: "identifier == %@ AND value == %@", "chat.input", text)
        XCTAssertTrue(element(pred).waitForExistence(timeout: 20), "Wrong active draft; expected: \(text)")
    }

    private func enterDraft(_ text: String) {
        let editor = identified("chat.input")
        if editor.exists && editor.isHittable {
            editor.tap()
        } else {
            // The native editor is created on focus. Tap the composer next to its attachment button.
            let anchor = element(NSPredicate(format: "label == %@", "Send media"))
            XCTAssertTrue(anchor.waitForExistence(timeout: 20))
            anchor.coordinate(withNormalizedOffset: CGVector(dx: 1.0, dy: 0.5))
                .withOffset(CGVector(dx: 30, dy: 0)).tap()
        }
        XCTAssertTrue(editor.waitForExistence(timeout: 20))
        app.typeText(text)
        requireDraft(text)
    }

    private func leaveChat() {
        let back = row("Back")
        XCTAssertTrue(back.waitForExistence(timeout: 20))
        back.tap()
        XCTAssertTrue(identified("search.open").waitForExistence(timeout: 30))
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testTwoUnsentDraftsStayWithTheirPeersAcrossColdRelaunch() {
        launch("chats", fresh: true, theme: "day")
        XCTAssertTrue(row(maria).waitForExistence(timeout: 120))
        let a = "qa maria draft one"
        let b = "qa victor draft two"
        row(maria).tap()
        requireChat(maria)
        enterDraft(a)
        leaveChat()
        XCTAssertTrue(row(victor).waitForExistence(timeout: 30))
        row(victor).tap()
        requireChat(victor)
        enterDraft(b)
        leaveChat()
        for (screen, peer, own, other) in [("chat:user:1001", maria, a, b),
                                          ("chat:user:1002", victor, b, a)] {
            // A new process opens the existing account without reseeding either peer or its draft.
            launch(screen)
            requireChat(peer)
            requireDraft(own)
            let sent = element(NSPredicate(format:
                "identifier BEGINSWITH %@ AND (label CONTAINS %@ OR label CONTAINS %@ OR value CONTAINS %@ OR value CONTAINS %@)",
                "message.", own, other, own, other))
            XCTAssertFalse(sent.exists, "An unsent draft appeared in the message history")
            capture("Cold launch: \(peer)")
        }
    }

    func testExplicitThemeChoiceSurvivesUnforcedColdLaunch() {
        launch("customization", fresh: true, theme: "day")
        let preferred = "Classic Black"
        let target = element(NSPredicate(format: "identifier == %@ AND label == %@", "theme.option", preferred))
        XCTAssertTrue(target.waitForExistence(timeout: 120))
        if !target.isHittable { app.swipeUp() }
        XCTAssertTrue(target.isHittable)
        target.tap()
        let checked = element(NSPredicate(format: "identifier == %@ AND label == %@", "theme.selected", preferred))
        XCTAssertTrue(checked.waitForExistence(timeout: 20))
        launch("customization") // No theme launch argument.
        XCTAssertTrue(checked.waitForExistence(timeout: 60))
        capture("Persisted theme")
    }

    @available(iOS 17.0, *)
    func testAllBuiltInAndTwoCustomFixturePalettesOnSignedInChat() throws {
        let palettes = ["day", "dayModern", "night", "nightAccent", "neutral",
                        "neutralNight", "cream", "graphite", "snow", "halloween",
                        "customLight", "customDark"]
        for (i, palette) in palettes.enumerated() {
            try XCTContext.runActivity(named: "Real chat in \(palette)") { _ in
                launch("chat:user:1001", fresh: i == 0, theme: palette)
                requireChat(maria)
                let message = element(NSPredicate(format: "identifier BEGINSWITH %@ AND (label CONTAINS %@ OR value CONTAINS %@)",
                                                  "message.", "Жду фотографий с поездки", "Жду фотографий с поездки"))
                XCTAssertTrue(message.waitForExistence(timeout: 30), "No populated chat for audit")
                capture("Chat palette: \(palette)")
                try app.performAccessibilityAudit(for: [.contrast, .textClipped, .hitRegion])
            }
        }
    }

    @available(iOS 17.0, *)
    func testChatListAtLargestTypeAfterRotation() throws {
        let original = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = original }
        XCUIDevice.shared.orientation = .portrait
        launch("chats", fresh: true, theme: "night",
               extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        for orientation in [UIDeviceOrientation.portrait, UIDeviceOrientation.landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let isLandscape = orientation == .landscapeLeft
            let rotated = expectation(for: NSPredicate(block: { _, _ in
                (self.app.frame.width > self.app.frame.height) == isLandscape
            }), evaluatedWith: app)
            wait(for: [rotated], timeout: 20)
            let search = identified("search.open")
            XCTAssertTrue(search.waitForExistence(timeout: 90))
            XCTAssertTrue(search.isHittable)
            capture("Largest type \(isLandscape ? "landscape" : "portrait")")
            try app.performAccessibilityAudit(for: [.textClipped, .dynamicType, .hitRegion])
            search.tap()
            XCTAssertTrue(identified("search.field").waitForExistence(timeout: 15))
            let cancel = identified("search.cancel")
            if cancel.exists { cancel.tap() } else { row("Cancel").tap() }
            XCTAssertTrue(search.waitForExistence(timeout: 20))
        }
    }

    @available(iOS 15.0, *)
    func testPopulatedListScrollPerformance() {
        launch("chats", fresh: true, theme: "day",
               extra: ["--ui-test-seed-archive-gestures"])
        let peers = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", "QA Scroll Chat "))
        func visible() -> Set<String> {
            Set(peers.allElementsBoundByIndex.filter { $0.isHittable && app.frame.contains($0.frame.centerPoint) }
                .map { $0.label })
        }
        XCTAssertTrue(peers.firstMatch.waitForExistence(timeout: 120))
        let first = visible()
        app.swipeUp()
        let second = visible()
        XCTAssertFalse(second.isEmpty)
        XCTAssertNotEqual(first, second, "Scroll did not expose different fixture cells")
        app.swipeDown()
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            app.swipeUp()
            app.swipeDown()
        }
        // Save .xcresult and compare against the pinned baseline on the same device/runtime.
        // A measurement without baseline/signpost samples is NOT a performance pass.
    }
}

private extension CGRect {
    var centerPoint: CGPoint { CGPoint(x: midX, y: midY) }
}
