import Foundation
import XCTest
import TelegramUIPreferences

final class ProfileV2PreferencesTests: XCTestCase {
    func testNewAndLegacyPreferencesDefaultToV2() throws {
        XCTAssertTrue(ExperimentalUISettings.defaultSettings.profileV2)
        let oldSettings = try JSONDecoder().decode(
            ExperimentalUISettings.self,
            from: Data(#"{"concurrentAudioSession":false}"#.utf8)
        )
        XCTAssertTrue(oldSettings.profileV2)
        XCTAssertFalse(oldSettings.concurrentAudioSession)
    }

    func testExplicitProfileChoiceSurvivesDecodeAndRoundTrip() throws {
        for enabled in [false, true] {
            let data = try JSONSerialization.data(withJSONObject: ["profileV2": enabled])
            let settings = try JSONDecoder().decode(ExperimentalUISettings.self, from: data)
            XCTAssertEqual(settings.profileV2, enabled)
            let roundTrip = try JSONDecoder().decode(
                ExperimentalUISettings.self, from: JSONEncoder().encode(settings)
            )
            XCTAssertEqual(roundTrip.profileV2, enabled)
        }
    }
}
