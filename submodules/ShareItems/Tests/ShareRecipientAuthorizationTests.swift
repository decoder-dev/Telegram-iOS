import XCTest
import TelegramCore
import SwiftSignalKit
@testable import ShareItems

/// The actual per-recipient subscription gate. No live message or account.
final class ShareRecipientAuthorizationTests: XCTestCase {
    func testEmptyAuthorizationCannotSkipRecipientAndReportSuccess() {
        let peer = EnginePeer.Id(1)
        var called = false
        var denied: EnginePeer.Id?
        var completed = false
        let operation: Signal<Int, StandaloneSendMessagesError> = authorizedShareRecipient(peerId: peer, authorizePeer: { _ in .complete() }, start: {
            called = true
            return .single(1)
        })
        let disposable = operation.start(next: { _ in XCTFail("No authorized operation") }, error: { denied = $0.peerId }, completed: { completed = true })
        XCTAssertFalse(called)
        XCTAssertEqual(denied, peer)
        XCTAssertFalse(completed)
        disposable.dispose()
    }

    func testLaterRecipientIsReauthorizedAfterEarlierOperation() {
        let first = EnginePeer.Id(1)
        let second = EnginePeer.Id(2)
        for revoke in [false, true] {
            var checks: [EnginePeer.Id] = []
            var starts: [EnginePeer.Id] = []
            var secondAllowed = true
            let authorize: (EnginePeer.Id) -> Signal<Bool, NoError> = { id in
                checks.append(id)
                return .single(id == first || secondAllowed)
            }
            let firstOperation: Signal<Int, StandaloneSendMessagesError> = authorizedShareRecipient(peerId: first, authorizePeer: authorize, start: {
                starts.append(first)
                secondAllowed = !revoke
                return .single(1)
            })
            let nextOperation: Signal<Int, StandaloneSendMessagesError> = authorizedShareRecipient(peerId: second, authorizePeer: authorize, start: {
                starts.append(second)
                return .single(2)
            })
            let chain = firstOperation |> then(nextOperation)
            XCTAssertTrue(checks.isEmpty)
            XCTAssertTrue(starts.isEmpty)
            var values: [Int] = []
            var denied: EnginePeer.Id?
            var completed = false
            let disposable = chain.start(next: { values.append($0) }, error: { denied = $0.peerId }, completed: { completed = true })
            XCTAssertEqual(checks, [first, second])
            XCTAssertEqual(starts, revoke ? [first] : [first, second])
            XCTAssertEqual(values, revoke ? [1] : [1, 2])
            XCTAssertEqual(denied, revoke ? second : nil)
            XCTAssertEqual(completed, !revoke)
            disposable.dispose()
        }
    }

    func testOnlyAnActualSendDoneCounts() {
        let id = EnginePeer.Id(5)
        let operations: [(Signal<StandaloneSendMessageStatus, StandaloneSendMessagesError>, Bool)] = [
            (.complete(), false), (.single(.progress(1)), false), (.single(.done), true)
        ]
        for (source, expected) in operations {
            var failed = false, completed = false
            let d = confirmedShareRecipient(peerId: id, source).start(error: { _ in failed = true }, completed: { completed = true })
            XCTAssertEqual(completed, expected)
            XCTAssertEqual(failed, !expected)
            d.dispose()
        }
    }
}
