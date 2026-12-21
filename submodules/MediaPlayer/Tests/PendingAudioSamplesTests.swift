import Foundation
import XCTest
@testable import UniversalMediaPlayer

final class PendingAudioSamplesTests: XCTestCase {
    func testSplitAcrossRefillsPreservesEveryByteAndTimestamp() throws {
        let data = Data(0 ..< 64)
        var samples = try XCTUnwrap(PendingAudioSamples(data: data, sampleIndex: -2))
        var played = Data()
        for capacity in [6, 13, 20, 100] {
            XCTAssertTrue(samples.drain(capacity: capacity) { bytes, count in
                XCTAssertTrue(count.isMultiple(of: 4))
                XCTAssertLessThanOrEqual(count, capacity)
                played.append(Data(bytes: bytes, count: count))
                return true
            })
            XCTAssertEqual(samples.nextSampleIndex, Int64(played.count / 4) - 2)
        }
        XCTAssertTrue(samples.isEmpty)
        XCTAssertEqual(played, data)
        XCTAssertFalse(samples.drain(capacity: 100) { _, _ in XCTFail(); return true })
    }

    func testFailedOrShortWriteDoesNotSkipAudio() throws {
        var samples = try XCTUnwrap(PendingAudioSamples(data: Data(repeating: 1, count: 8), sampleIndex: 123))
        for capacity in [-1, 0, 3] {
            XCTAssertFalse(samples.drain(capacity: capacity) { _, _ in XCTFail(); return true })
        }
        XCTAssertFalse(samples.drain(capacity: 8) { _, _ in false })
        XCTAssertEqual(samples.nextSampleIndex, 123)
        XCTAssertTrue(samples.drain(capacity: 8) { _, count in count == 8 })
        XCTAssertEqual(samples.nextSampleIndex, 125)
    }

    func testInvalidPCMAndOverflow() throws {
        XCTAssertNil(PendingAudioSamples(data: Data(), sampleIndex: 0))
        XCTAssertNil(PendingAudioSamples(data: Data(count: 7), sampleIndex: 1))
        XCTAssertNil(PendingAudioSamples(data: Data(count: 8), sampleIndex: Int64.max - 1))
        var samples = try XCTUnwrap(PendingAudioSamples(data: Data(count: 8), sampleIndex: Int64.max - 2))
        XCTAssertTrue(samples.drain(capacity: Int.max) { _, _ in true })
        XCTAssertEqual(samples.nextSampleIndex, Int64.max)
    }
}
