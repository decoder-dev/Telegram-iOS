import XCTest
import SettingsUI
import TelegramUIPreferences

final class ForkExtrasSearchVisibilityTests: XCTestCase {
    private func rows(_ settings: ForkExtrasSettings, isPad: Bool = false) -> [(id: Int32, title: String, focus: ForkExtrasControllerFocus)] {
        return forkExtrasSearchableRows(visibility: ForkExtrasSearchVisibility(settings: settings), isPad: isPad)
    }

    private func ids(_ settings: ForkExtrasSettings, isPad: Bool = false) -> Set<Int32> {
        return Set(self.rows(settings, isPad: isPad).map { $0.id })
    }

    func testDefaultSearchDoesNotAdvertiseDisabledChildren() {
        let settings = ForkExtrasSettings.defaultSettings
        let rows = self.rows(settings)
        let ids = Set(rows.map { $0.id })
        XCTAssertEqual(ids.count, rows.count)
        XCTAssertTrue(rows.allSatisfy { !$0.title.isEmpty })
        XCTAssertTrue(Set<Int32>([134, 2441, 2447, 2461, 1716, 2703]).isSubset(of: ids))
        XCTAssertTrue(Set<Int32>([135, 136, 2300, 2301, 2442, 2443, 2444, 2445, 2462, 2463, 2464, 2465, 2466, 2467]).isDisjoint(with: ids))
        XCTAssertTrue(rows.contains { $0.id == 1716 && $0.focus == .appearance })
        XCTAssertTrue(rows.contains { $0.id == 2703 && $0.focus == .chatList })
    }

    func testVoiceConditionUsesEitherModeAndCustomPreset() {
        var settings = ForkExtrasSettings.defaultSettings
        let baseline = self.ids(settings)
        settings.voiceChangerInCallsEnabled = true
        XCTAssertEqual(self.ids(settings).subtracting(baseline), [2442])
        settings.voiceChangerPreset = 5
        let customIds = self.ids(settings)
        XCTAssertEqual(customIds.subtracting(baseline), [2442, 2443, 2444, 2445])
        XCTAssertTrue(self.rows(settings).filter { [2442, 2443, 2444, 2445].contains($0.id) }.allSatisfy { $0.focus == .voiceAndRound })
        settings.voiceChangerEnabled = true
        settings.voiceChangerInCallsEnabled = false
        XCTAssertEqual(self.ids(settings), customIds)
        settings.voiceChangerEnabled = false
        XCTAssertEqual(self.ids(settings), baseline)
    }

    func testEqualizerRegexAndDeviceConditionsMatchActualPages() {
        var settings = ForkExtrasSettings.defaultSettings
        let baseline = self.ids(settings)
        settings.equalizerEnabled = true
        settings.regexMessageFiltersEnabled = true
        let rows = self.rows(settings)
        XCTAssertEqual(Set(rows.map { $0.id }).subtracting(baseline), [135, 2462, 2463, 2464, 2465, 2466, 2467])
        XCTAssertTrue(rows.contains { $0.id == 135 && $0.focus == .ninja })
        XCTAssertTrue(rows.filter { (2462...2467).contains($0.id) }.allSatisfy { $0.focus == .voiceAndRound })
        XCTAssertEqual(self.ids(settings).subtracting(self.ids(settings, isPad: true)), [63])
        XCTAssertTrue(self.ids(settings, isPad: true).subtracting(self.ids(settings)).isEmpty)
    }

    func testPrivateValuesAreNotPartOfSearchVisibilityOrTitles() {
        var settings = ForkExtrasSettings.defaultSettings
        settings.regexMessageFiltersEnabled = true
        let originalVisibility = ForkExtrasSearchVisibility(settings: settings)
        let originalRows = self.rows(settings).map { "\($0.id):\($0.title)" }
        settings.regexMessageFilterPatterns = ["very-private-synthetic-pattern"]
        settings.textReplacementRules = ["never-index-synthetic-private-replacement"]
        settings.translationBackend = .deepl
        settings.translationFallback = true
        XCTAssertEqual(ForkExtrasSearchVisibility(settings: settings), originalVisibility)
        let updatedRows = self.rows(settings).map { "\($0.id):\($0.title)" }
        XCTAssertEqual(updatedRows, originalRows)
        XCTAssertTrue(updatedRows.allSatisfy { !$0.contains("synthetic-private") && !$0.contains("very-private") })
        XCTAssertTrue(self.ids(settings).isDisjoint(with: [136, 2300, 2301, 2452]))
    }

    func testStaleRoutesOpenAlreadyVisibleParentWithoutEnablingFeature() {
        var settings = ForkExtrasSettings.defaultSettings
        let disabled = ForkExtrasSearchVisibility(settings: settings)
        XCTAssertEqual(disabled.visibleTarget(for: 2442, isPad: false), 2441)
        XCTAssertEqual(disabled.visibleTarget(for: 2444, isPad: false), 2441)
        XCTAssertEqual(disabled.visibleTarget(for: 2465, isPad: false), 2461)
        XCTAssertEqual(disabled.visibleTarget(for: 2467, isPad: false), 2461)
        XCTAssertEqual(disabled.visibleTarget(for: 135, isPad: false), 134)
        XCTAssertNil(disabled.visibleTarget(for: 63, isPad: true))
        XCTAssertEqual(disabled.visibleTarget(for: 1716, isPad: false), 1716)
        settings.voiceChangerEnabled = true
        let standardVoice = ForkExtrasSearchVisibility(settings: settings)
        XCTAssertEqual(standardVoice.visibleTarget(for: 2444, isPad: false), 2442)
        settings.voiceChangerPreset = 5
        settings.equalizerEnabled = true
        settings.regexMessageFiltersEnabled = true
        let enabled = ForkExtrasSearchVisibility(settings: settings)
        let visibleIds: [Int32] = [135, 2442, 2443, 2444, 2445, 2462, 2463, 2464, 2465, 2466, 2467]
        for id in visibleIds {
            XCTAssertEqual(enabled.visibleTarget(for: id, isPad: false), id)
        }
        XCTAssertEqual(enabled.visibleTarget(for: 63, isPad: false), 63)
    }
}
