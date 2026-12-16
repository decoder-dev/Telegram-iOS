import Postbox
import XCTest
@testable import TelegramCore

final class CachedActiveCallCodingTests: XCTestCase {
    func testExistingCallKeepsDetailsAndUpdatesAccessHash() {
        let previous = CachedChannelData.ActiveCall(id: 1, accessHash: 2, title: "Weekly sync", scheduleTimestamp: 1_800_000_000, subscribedToScheduled: true, isStream: false)
        let call = CachedChannelData.ActiveCall(fullPeerCallId: 1, accessHash: 4, previous: previous)
        XCTAssertEqual(call, CachedChannelData.ActiveCall(id: 1, accessHash: 4, title: "Weekly sync", scheduleTimestamp: 1_800_000_000, subscribedToScheduled: true, isStream: false))
    }

    func testNewCallStartsWithoutPreviousDetails() {
        let previous = CachedChannelData.ActiveCall(id: 1, accessHash: 2, title: "Weekly sync", scheduleTimestamp: 1_800_000_000, subscribedToScheduled: true, isStream: true)
        let expected = CachedChannelData.ActiveCall(id: 3, accessHash: 4, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, isStream: nil)
        XCTAssertEqual(CachedChannelData.ActiveCall(fullPeerCallId: 3, accessHash: 4, previous: previous), expected)
        XCTAssertEqual(CachedChannelData.ActiveCall(fullPeerCallId: 3, accessHash: 4, previous: nil), expected)
    }

    func testStreamFlagRoundTrips() {
        for isStream in [true, false, nil] as [Bool?] {
            let call = CachedChannelData.ActiveCall(id: 1, accessHash: 2, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, isStream: isStream)
            let encoder = PostboxEncoder()
            call.encode(encoder)
            let decoded = CachedChannelData.ActiveCall(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
            XCTAssertEqual(decoded, call)
        }
    }

    func testLegacyStreamKeyCanStillBeRead() {
        let encoder = PostboxEncoder()
        encoder.encodeBool(true, forKey: "isStream_v2")
        let decoded = CachedChannelData.ActiveCall(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        XCTAssertEqual(decoded.isStream, true)
    }
}
