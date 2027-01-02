import XCTest
import SwiftSignalKit

final class ArchiveSessionTests: XCTestCase {
    func testProtectedSessionAndAccountSwitch() {
        let session = ArchiveLockSession.shared
        let firstState = ValuePipe<Bool>()
        session.bindPasswordProtection(accountId: 1001, isPasswordConfigured: firstState.signal())
        XCTAssertFalse(session.isUnlocked)
        XCTAssertFalse(session.isRevealed)
        firstState.putNext(true)
        session.reveal()
        XCTAssertTrue(session.isRevealed)
        XCTAssertFalse(session.isUnlocked, "Ten taps must not authenticate")
        session.unlock()
        XCTAssertTrue(session.isUnlocked)

        let generation = session.authorizationGeneration
        let secondState = ValuePipe<Bool>()
        session.bindPasswordProtection(accountId: 1002, isPasswordConfigured: secondState.signal())
        XCTAssertFalse(session.isUnlocked, "Account switch must invalidate authentication synchronously")
        XCTAssertFalse(session.isRevealed)
        XCTAssertNotEqual(session.authorizationGeneration, generation)
        firstState.putNext(false)
        XCTAssertTrue(session.isPasswordConfigured, "Obsolete account must not release the lock")
        secondState.putNext(true)
        XCTAssertFalse(session.isRevealed)
    }

    func testRelockInvalidatesPendingAuthenticationEvenBeforeUnlock() {
        let session = ArchiveLockSession.shared
        session.bindPasswordProtection(accountId: 2001, isPasswordConfigured: .single(true))
        let before = session.authorizationGeneration
        session.relock()
        XCTAssertNotEqual(session.authorizationGeneration, before)
        XCTAssertFalse(session.isUnlocked)
    }

    func testUnprotectedAccountRetainsStockBehavior() {
        let session = ArchiveLockSession.shared
        session.bindPasswordProtection(accountId: 3001, isPasswordConfigured: .single(false))
        XCTAssertFalse(session.isPasswordConfigured)
        XCTAssertTrue(session.isRevealed)
        let before = session.authorizationGeneration
        session.relock()
        XCTAssertTrue(session.isRevealed)
        XCTAssertNotEqual(session.authorizationGeneration, before, "Even a first-password confirmation must expire on background")
    }

    func testLockedPeerCacheIsReplacedOnAccountChange() {
        let session = ArchiveLockSession.shared
        session.bindPasswordProtection(accountId: 4001, isPasswordConfigured: .single(true))
        session.bindLockedPeerIds(accountId: 4001, lockedPeerIds: .single([EnginePeer.Id(1)]))
        XCTAssertTrue(session.isLockedArchivedPeer(EnginePeer.Id(1)))
        XCTAssertFalse(session.isLockedArchivedPeer(EnginePeer.Id(2)))
        let pending = ValuePipe<Set<EnginePeer.Id>>()
        session.bindLockedPeerIds(accountId: 4002, lockedPeerIds: pending.signal())
        XCTAssertTrue(session.isLockedArchivedPeer(EnginePeer.Id(2)), "Unknown cache must fail closed")
        pending.putNext([EnginePeer.Id(2)])
        XCTAssertFalse(session.isLockedArchivedPeer(EnginePeer.Id(1)))
        XCTAssertTrue(session.isLockedArchivedPeer(EnginePeer.Id(2)))
    }

    func testUnlockBelongsToTheAccountItWasEnteredOn() {
        let session = ArchiveLockSession.shared
        let account = EnginePeer.Id(5001)
        let other = EnginePeer.Id(5002)
        session.bindPasswordProtection(accountId: 5001, accountPeerId: account, isPasswordConfigured: .single(true))
        XCTAssertFalse(session.isUnlocked(accountPeerId: account))
        session.unlock()
        XCTAssertTrue(session.isUnlocked(accountPeerId: account), "Search inside an open Archive must see its chats")
        XCTAssertFalse(session.isUnlocked(accountPeerId: other), "An unlock does not open another account's Archive")
        session.relock()
        XCTAssertFalse(session.isUnlocked(accountPeerId: account))
        session.bindPasswordProtection(accountId: 5003, isPasswordConfigured: .single(true))
        session.unlock()
        XCTAssertFalse(session.isUnlocked(accountPeerId: account), "A rebind forgets the previous account")
    }

    func testVisibleRowUnlockRequiresMatchingRecordAndPeer() {
        let session = ArchiveLockSession.shared
        let account = EnginePeer.Id(9001)
        session.bindPasswordProtection(accountId: 9101, accountPeerId: account, isPasswordConfigured: .single(true))
        XCTAssertFalse(session.isUnlocked(accountId: 9101, accountPeerId: account))
        session.unlock()
        XCTAssertTrue(session.isUnlocked(accountId: 9101, accountPeerId: account))
        XCTAssertFalse(session.isUnlocked(accountId: 9101, accountPeerId: EnginePeer.Id(9002)))
        XCTAssertFalse(session.isUnlocked(accountId: 9102, accountPeerId: account))
        session.bindPasswordProtection(accountId: 9102, accountPeerId: account, isPasswordConfigured: .single(true))
        XCTAssertFalse(session.isUnlocked(accountId: 9102, accountPeerId: account))
        session.unlock()
        XCTAssertFalse(session.isUnlocked(accountId: 9101, accountPeerId: account))
        XCTAssertTrue(session.isUnlocked(accountId: 9102, accountPeerId: account))
        session.relock()
        XCTAssertFalse(session.isUnlocked(accountId: 9102, accountPeerId: account))
    }

    func testDeferredAuthorizationCannotUnlockAfterRelockOrSamePeerRebind() {
        let session = ArchiveLockSession.shared
        let peer = EnginePeer.Id(9211)
        session.bindPasswordProtection(accountId: 9212, accountPeerId: peer, isPasswordConfigured: .single(true))
        let first = session.authorizationGeneration(accountId: 9212, accountPeerId: peer)!
        var generations: [UInt64] = []
        let generationDisposable = session.authorizationGenerationSignal.start(next: { generations.append($0) })
        defer { generationDisposable.dispose() }
        XCTAssertEqual(generations.last, first)
        XCTAssertNil(session.authorizationGeneration(accountId: 9212, accountPeerId: EnginePeer.Id(9213)))
        session.reveal()
        XCTAssertTrue(session.isExplicitlyRevealed(accountId: 9212, accountPeerId: peer))
        XCTAssertFalse(session.isExplicitlyRevealed(accountId: 9214, accountPeerId: peer))
        XCTAssertTrue(session.beginSuppressBackgroundRelock(accountId: 9212, accountPeerId: peer, generation: first))
        XCTAssertTrue(session.unlock(accountId: 9212, accountPeerId: peer, generation: first))
        session.relock()
        XCTAssertFalse(session.unlock(accountId: 9212, accountPeerId: peer, generation: first))
        XCTAssertFalse(session.isUnlocked)
        XCTAssertFalse(session.isExplicitlyRevealed(accountId: 9212, accountPeerId: peer))
        XCTAssertFalse(session.beginSuppressBackgroundRelock(accountId: 9212, accountPeerId: peer, generation: first))
        let second = session.authorizationGeneration(accountId: 9212, accountPeerId: peer)!
        XCTAssertEqual(generations.last, second)
        session.bindLockedPeerIds(accountId: 9212, lockedPeerIds: .single([EnginePeer.Id(100)]))
        XCTAssertEqual(session.currentLockedPeerIds(accountId: 9212, accountPeerId: peer), Set([EnginePeer.Id(100)]))
        session.bindPasswordProtection(accountId: 9214, accountPeerId: peer, isPasswordConfigured: .single(true))
        // Password binding switches first; old resolved membership cannot be borrowed.
        XCTAssertNil(session.currentLockedPeerIds(accountId: 9214, accountPeerId: peer))
        XCTAssertNil(session.authorizationGeneration(accountId: 9212, accountPeerId: peer))
        XCTAssertFalse(session.unlock(accountId: 9212, accountPeerId: peer, generation: second))
        XCTAssertFalse(session.isUnlocked)
        session.bindPasswordProtection(accountId: 9212, accountPeerId: peer, isPasswordConfigured: .single(true))
        XCTAssertFalse(session.unlock(accountId: 9212, accountPeerId: peer, generation: second))
        XCTAssertFalse(session.isUnlocked, "A→B→A must not resume an earlier deferred action")
        let beforeLockedRelock = session.authorizationGeneration
        session.relock()
        XCTAssertNotEqual(generations.last, beforeLockedRelock, "Already-locked relock must invalidate pending callbacks too")
        XCTAssertEqual(generations.last, session.authorizationGeneration)
    }

    func testAtoBtoADoesNotCarryTheUnlockOfAnIdenticalPeerId() {
        let session = ArchiveLockSession.shared
        let peer = EnginePeer.Id(77001)
        let original = ValuePipe<Set<EnginePeer.Id>>()
        session.bindPasswordProtection(accountId: 77010, isPasswordConfigured: .single(true))
        session.bindLockedPeerIds(accountId: 77010, lockedPeerIds: original.signal())
        original.putNext([peer])
        XCTAssertTrue(session.isLockedArchivedPeer(peer))
        session.unlock()
        XCTAssertFalse(session.isLockedArchivedPeer(peer))
        session.bindPasswordProtection(accountId: 77020, isPasswordConfigured: .single(true))
        session.bindLockedPeerIds(accountId: 77020, lockedPeerIds: .single([peer]))
        XCTAssertTrue(session.isLockedArchivedPeer(peer), "Account B never authorized this chat")
        session.unlock()
        session.bindPasswordProtection(accountId: 77010, isPasswordConfigured: .single(true))
        let restored = ValuePipe<Set<EnginePeer.Id>>()
        session.bindLockedPeerIds(accountId: 77010, lockedPeerIds: restored.signal())
        original.putNext([]) // Stale callback from the previous lifetime of A.
        XCTAssertTrue(session.isLockedArchivedPeer(peer), "Unknown cache must remain closed")
        restored.putNext([peer])
        XCTAssertTrue(session.isLockedArchivedPeer(peer), "Neither the old A nor B unlock survives the switch")
        session.relock()
    }

    func testIndividualChatRelocksWithoutRequiringArchiveProtection() {
        let session = ArchiveLockSession.shared
        let peer = EnginePeer.Id(6001)
        session.bindPasswordProtection(accountId: 6001, isPasswordConfigured: .single(false))
        session.bindLockedPeerIds(accountId: 6001, lockedPeerIds: .single([peer]))
        XCTAssertFalse(session.isPasswordConfigured)
        XCTAssertTrue(session.isLockActive)
        XCTAssertTrue(session.isLockedArchivedPeer(peer))
        session.unlock()
        XCTAssertFalse(session.isLockedArchivedPeer(peer))
        session.relock()
        XCTAssertTrue(session.isLockedArchivedPeer(peer))
        session.bindPasswordProtection(accountId: 6002, isPasswordConfigured: .single(false))
        XCTAssertFalse(session.isLockActive)
        XCTAssertFalse(session.isLockedArchivedPeer(peer))
    }
    func testPresentationFenceIsSynchronousAndScopedToExactLogin() {
        let session = ArchiveLockSession.shared
        let peer = EnginePeer.Id(81001)
        let other = EnginePeer.Id(81002)
        session.bindPasswordProtection(accountId: 81010, accountPeerId: peer, isPasswordConfigured: .single(false))
        let generation = session.authorizationGeneration
        var actual: String?
        var state: ArchiveProtectionPresentationFence.State?
        var wrongPeer: String?
        var wrongAccount: String?
        let a = ArchiveProtectionPresentationFence.requiredRevision(accountId: 81010, accountPeerId: peer).startStrict(next: { actual = $0 })
        let b = ArchiveProtectionPresentationFence.requiredRevision(accountId: 81010, accountPeerId: other).startStrict(next: { wrongPeer = $0 })
        let c = ArchiveProtectionPresentationFence.requiredRevision(accountId: 81020, accountPeerId: peer).startStrict(next: { wrongAccount = $0 })
        let d = ArchiveProtectionPresentationFence.state(accountId: 81010, accountPeerId: peer).startStrict(next: { state = $0 })
        defer { a.dispose(); b.dispose(); c.dispose(); d.dispose() }
        XCTAssertNil(actual)
        XCTAssertNil(ArchiveProtectionPresentationFence.begin(accountId: 81010, accountPeerId: other, generation: generation))
        XCTAssertNil(ArchiveProtectionPresentationFence.begin(accountId: 81020, accountPeerId: peer, generation: generation))
        guard let first = ArchiveProtectionPresentationFence.begin(accountId: 81010, accountPeerId: peer, generation: generation),
              let second = ArchiveProtectionPresentationFence.begin(accountId: 81010, accountPeerId: peer, generation: generation) else { return XCTFail("Missing valid fence") }
        XCTAssertEqual(actual, second.revision, "Must already be covered synchronously")
        XCTAssertNotEqual(first.revision, second.revision)
        XCTAssertNil(wrongPeer)
        XCTAssertNil(wrongAccount)
        XCTAssertNil(state?.presentedRevision(stored: second.revision), "The durable observer alone is not enough until completion")
        ArchiveProtectionPresentationFence.rollbackFailedWrite(first)
        XCTAssertEqual(actual, second.revision, "Old failure cannot erase newer accepted protection")
        ArchiveProtectionPresentationFence.markDurablyCommitted(first)
        XCTAssertNil(state?.presentedRevision(stored: second.revision), "An old receipt cannot release the latest fence")
        ArchiveProtectionPresentationFence.markDurablyCommitted(second)
        XCTAssertEqual(state?.presentedRevision(stored: second.revision), second.revision)
        XCTAssertNil(state?.presentedRevision(stored: first.revision))
        ArchiveProtectionPresentationFence.rollbackFailedWrite(second)
        XCTAssertEqual(actual, second.revision, "A committed receipt may never be rolled back")
        session.relock()
        XCTAssertNil(ArchiveProtectionPresentationFence.begin(accountId: 81010, accountPeerId: peer, generation: generation))
        guard let third = ArchiveProtectionPresentationFence.begin(accountId: 81010, accountPeerId: peer, generation: session.authorizationGeneration) else { return XCTFail("Missing fresh fence") }
        session.bindPasswordProtection(accountId: 81020, accountPeerId: peer, isPasswordConfigured: .single(false))
        XCTAssertEqual(actual, third.revision)
        XCTAssertNil(wrongAccount)
        var retained: String?
        let late = ArchiveProtectionPresentationFence.requiredRevision(accountId: 81010, accountPeerId: peer).startStrict(next: { retained = $0 })
        XCTAssertEqual(retained, third.revision, "A retained/nonvisible page has the same barrier")
        ArchiveProtectionPresentationFence.rollbackFailedWrite(third)
        XCTAssertEqual(actual, second.revision)
        XCTAssertEqual(retained, second.revision)
        XCTAssertEqual(state?.presentedRevision(stored: second.revision), second.revision)
        late.dispose()
    }

    func testDurableLockedReceiptCannotRelockOrUnmaskANewerEpoch() {
        let session = ArchiveLockSession.shared
        let peer = EnginePeer.Id(91001)
        let other = EnginePeer.Id(91002)
        let accountId: Int64 = 91010
        session.bindPasswordProtection(accountId: accountId, accountPeerId: peer, isPasswordConfigured: .single(true))
        let original = session.authorizationGeneration
        var state: ArchiveProtectionPresentationFence.State?
        let observation = ArchiveProtectionPresentationFence.state(accountId: accountId, accountPeerId: peer).startStrict(next: { state = $0 })
        defer { observation.dispose() }
        XCTAssertTrue(session.unlock(accountId: accountId, accountPeerId: peer, generation: original))
        guard let unlocked = ArchiveProtectionPresentationFence.begin(accountId: accountId, accountPeerId: peer, generation: original, requiresLocked: true) else { return XCTFail("Missing fence") }
        XCTAssertFalse(ArchiveProtectionPresentationFence.markDurablyCommitted(unlocked))
        XCTAssertTrue(state?.durable == true)
        XCTAssertFalse(state?.committed == true)
        XCTAssertNil(state?.presentedRevision(stored: unlocked.revision))
        XCTAssertTrue(session.isUnlocked(accountId: accountId, accountPeerId: peer), "The durable callback must NOT relock the prompt epoch")
        XCTAssertEqual(session.authorizationGeneration, original)
        session.relock()
        let locked = session.authorizationGeneration
        XCTAssertFalse(ArchiveProtectionPresentationFence.revalidateDurableLockedReceipt(accountId: accountId, accountPeerId: peer, generation: original, storedRevision: unlocked.revision))
        XCTAssertFalse(ArchiveProtectionPresentationFence.revalidateDurableLockedReceipt(accountId: accountId, accountPeerId: peer, generation: locked, storedRevision: "wrong"))
        XCTAssertTrue(ArchiveProtectionPresentationFence.revalidateDurableLockedReceipt(accountId: accountId, accountPeerId: peer, generation: locked, storedRevision: unlocked.revision))
        XCTAssertTrue(ArchiveProtectionPresentationFence.isRenderableLockedReceipt(accountId: accountId, accountPeerId: peer, generation: locked, revision: unlocked.revision))
        guard let stale = ArchiveProtectionPresentationFence.begin(accountId: accountId, accountPeerId: peer, generation: locked, requiresLocked: true) else { return XCTFail("Missing stale fence") }
        session.bindPasswordProtection(accountId: 91020, accountPeerId: other, isPasswordConfigured: .single(true))
        session.bindPasswordProtection(accountId: accountId, accountPeerId: peer, isPasswordConfigured: .single(true))
        let renewed = session.authorizationGeneration
        XCTAssertNotEqual(renewed, locked)
        XCTAssertTrue(session.unlock(accountId: accountId, accountPeerId: peer, generation: renewed))
        XCTAssertFalse(ArchiveProtectionPresentationFence.markDurablyCommitted(stale))
        XCTAssertTrue(state?.durable == true)
        XCTAssertNil(state?.presentedRevision(stored: stale.revision))
        XCTAssertTrue(session.isUnlocked(accountId: accountId, accountPeerId: peer))
        XCTAssertEqual(session.authorizationGeneration, renewed, "A→B→A stale write may not relock the new epoch")
        XCTAssertFalse(ArchiveProtectionPresentationFence.revalidateDurableLockedReceipt(accountId: accountId, accountPeerId: peer, generation: renewed, storedRevision: stale.revision))
        session.relock()
        let fresh = session.authorizationGeneration
        XCTAssertTrue(ArchiveProtectionPresentationFence.revalidateDurableLockedReceipt(accountId: accountId, accountPeerId: peer, generation: fresh, storedRevision: stale.revision))
        XCTAssertTrue(ArchiveProtectionPresentationFence.isRenderableLockedReceipt(accountId: accountId, accountPeerId: peer, generation: fresh, revision: stale.revision))
    }

}
