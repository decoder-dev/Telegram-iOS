import Foundation
func CFAbsoluteTimeGetCurrent() -> Double { Date.timeIntervalSinceReferenceDate }

// Synthetic system clock and notification service: these never claim native Darwin/OS proof.
var uptime: Int32 = 100
func getDeviceUptimeSeconds(_ boot: inout Int32) -> Int32 { boot = 7; return uptime }
var rejectRegistration = false
var rejectCheck = false
var rejectDispatchRegistration = false
var serial: UInt64 = 0
var nextToken: Int32 = 0
var receipts: [Int32: UInt64] = [:]
var callbacks: [Int32: (Int32) -> Void] = [:]
var beforePost: (() -> Void)?
func PBShareNotifyPost(_ name: String) {
    let injected = beforePost
    beforePost = nil
    injected?()
    serial += 1
}
func PBShareNotifyRegisterCheck(_ name: String, _ out: inout Int32) -> Bool { if rejectRegistration { return false }; nextToken += 1; out = nextToken; receipts[out] = serial; return true }
func PBShareNotifyRegisterMainQueue(_ name: String, _ out: inout Int32, _ f: @escaping () -> Void) -> Bool { if rejectDispatchRegistration { return false }; nextToken += 1; out = nextToken; callbacks[out] = { _ in f() }; return true }
func PBShareNotifyCheck(_ token: Int32, _ out: inout Int32) -> Bool { guard !rejectCheck, let old = receipts[token] else { return false }; out = old == serial ? 0 : 1; receipts[token] = serial; return true }
func PBShareNotifyCancel(_ token: Int32) { receipts[token] = nil; callbacks[token] = nil }
// PRODUCTION_NOTIFY
// PRODUCTION_STORY
// PRODUCTION_LOCK

typealias PeerId = Int
struct StandaloneSendMessagesError { let peerId: Int; let reason: String? }
enum StandaloneSendMessageStatus { case progress(Float), done }
enum ShareControllerExternalStatus { case progress(Float), done }
enum ShareControllerError { case generic }
// PRODUCTION_SEND
// PRODUCTION_EXPLICIT_DONE
// PRODUCTION_PROJECTION

public enum EnginePeer { public typealias Id = Int }
public enum ApplicationSpecificPreferencesKeys { static let chatArchiveSettings = 42 }
public struct AuthorizedAccountState { let peerId: Int }
public enum Namespaces { enum PeerGroup { static let archive = 1 } }
public struct MockPeer { var isDeleted = false }
public struct MockGroup { let groupId: Int? }
public struct ChatArchiveSettings {
    var isPasswordConfigured = false, useBiometrics = false, isArchiveLocked = false, isSavedMessagesLocked = false
    var legacyLockPasswordHash: String?, passwordVerifier: String?
    var pendingCredentialRevision: String?
    var biometricsDomainState: Data?, individuallyLockedPeers: Set<Int> = []
    static let `default` = ChatArchiveSettings()
    func locksPeer(_ id: Int) -> Bool { individuallyLockedPeers.contains(id) }
}
struct ArchivePasswordKeychain { static var confirmedAbsent = true; static func definitelyAbsentForVisibleExport(peerId: Int) -> Bool { confirmedAbsent } }
public final class MockEntry { var policy: ChatArchiveSettings?; func get(_ t: ChatArchiveSettings.Type) -> ChatArchiveSettings? { policy } }
public final class Transaction {
    var state: Any? = AuthorizedAccountState(peerId: 1), raw: MockEntry?, peers = [Int:MockPeer](), groups = [Int:Int](), lookups = [Int]()
    func getFreshState() -> Any? { state }
    func getFreshPreferencesEntry(key: Int) -> MockEntry? { raw }
    func getFreshPeer(_ id: Int) -> MockPeer? { peers[id] }
    func getPeerChatListInclusion(_ id: Int, fresh: Bool) -> MockGroup { precondition(fresh); lookups.append(id); return MockGroup(groupId: groups[id]) }
}
// CANDIDATE_PREFIX// PRODUCTION_CANDIDATES

var assertions = 0
func check(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message); assertions += 1
}
rejectRegistration = true
check(PostboxSharePresentationBoundary.Observation(onInvalidation: {}) == nil,"cannot register must fail closed")
rejectRegistration = false
rejectCheck = true
check(PostboxSharePresentationBoundary.Observation(onInvalidation: {}) == nil, "initial check failure must deny")
check(receipts.isEmpty && callbacks.isEmpty, "partially registered initial-check failure cancels token")
rejectCheck = false
rejectDispatchRegistration = true
check(PostboxSharePresentationBoundary.Observation(onInvalidation: {}) == nil, "callback-registration failure must deny")
check(receipts.isEmpty && callbacks.isEmpty, "partially registered callback failure cancels token")
rejectDispatchRegistration = false
var invalidations = 0
var observed = PostboxSharePresentationBoundary.Observation { invalidations += 1 }
check(observed?.isCurrent == true,"new subscription")
PostboxSharePresentationBoundary.invalidate()
check(invalidations == 0 && observed?.isCurrent == false,"stale during queued main callback")
check(observed?.isCurrent == false,"old receipt cannot reopen")
for (token, f) in callbacks { f(token) }
check(invalidations == 1,"covers full extension on delivery")
observed = nil
check(receipts.isEmpty && callbacks.isEmpty,"both tokens cancelled")
observed = PostboxSharePresentationBoundary.Observation(onInvalidation: {})
check(observed?.isCurrent == true,"new explicit launch")
observed?.revokeLocally()
check(observed?.isCurrent == false,"host background revokes queued actions")
let lock = try ShareExtensionLockSnapshot.readable(JSONEncoder().encode(LockState(autolockTimeout:10, applicationActivityTimestamp:MonotonicTimestamp(bootTimestamp:7,uptime:99))))
check(lock.remainingUntilAutomaticLock == 9,"one exact expiry timer")
uptime = 109
check(lock.permitsWithoutChallenge(hasPasscode:true) == false,"deadline reached")
let invalid = ShareExtensionLockSnapshot.readable(Data("invalid".utf8))
check(!invalid.permitsWithoutChallenge(hasPasscode:false),"unreadable lock")
check(!invalid.matchesVerifiedChallenge(original:invalid,hasPasscode:true),"no local proof on damaged state")
check(!ShareExtensionLockSnapshot.missing.permitsWithoutChallenge(hasPasscode:true),"missing lock with credential")
check(ShareExtensionLockSnapshot.missing.matchesVerifiedChallenge(original:.missing,hasPasscode:true),"real matching challenge")

let tx = Transaction()
check(shareArchiveCandidatePolicy(transaction:tx,accountPeerId:2) == nil,"other account")
check(shareArchiveCandidatePolicy(transaction:tx,accountPeerId:1) != nil,"absent confirmed")
ArchivePasswordKeychain.confirmedAbsent = false
check(shareArchiveCandidatePolicy(transaction:tx,accountPeerId:1) == nil,"unreadable or existing credential")
ArchivePasswordKeychain.confirmedAbsent = true
let entry = MockEntry()
tx.raw = entry
check(shareArchiveCandidatePolicy(transaction:tx,accountPeerId:1) == nil,"malformed persisted policy")
var pendingPolicy = ChatArchiveSettings(); pendingPolicy.pendingCredentialRevision = "opaque-fixture"
entry.policy = pendingPolicy
check(shareArchiveCandidatePolicy(transaction:tx,accountPeerId:1) == nil,"mid-enrollment even with no shared credential")
check(shareArchiveCandidateIds(transaction:tx,accountPeerId:1,policy:pendingPolicy,candidates:[1,2]).isEmpty,"defensive direct invocation")
var contradictory = ChatArchiveSettings(); contradictory.individuallyLockedPeers = [2]
entry.policy = contradictory
check(shareArchiveCandidatePolicy(transaction:tx,accountPeerId:1) == nil,"contradictory protection")
for historical in [true,false] {
    var mismatched = ChatArchiveSettings()
    if historical { mismatched.legacyLockPasswordHash = "synthetic-retained-legacy" } else { mismatched.passwordVerifier = "synthetic-retained-backup" }
    entry.policy = mismatched
    check(shareArchiveCandidatePolicy(transaction:tx,accountPeerId:1) == nil,"in-memory inconsistent config cannot override credential evidence")
}
var protected = ChatArchiveSettings(); protected.individuallyLockedPeers=[2]; protected.isPasswordConfigured=true; protected.isSavedMessagesLocked=true; protected.isArchiveLocked=true
entry.policy = protected; tx.peers=[1:.init(),2:.init(),3:.init(),4:.init(),5:.init(isDeleted:true)]; tx.groups=[3:1,4:0]
check(shareArchiveCandidateIds(transaction:tx,accountPeerId:1,policy:protected,candidates:[1,2,3,4,5,6]) == [4],"saved, individual, deep archive, deleted, missing hidden")
check(Set(tx.lookups) == [3,4],"only outstanding real candidates read, fresh")
tx.groups[4]=1;tx.groups[3]=0
check(shareArchiveCandidateIds(transaction:tx,accountPeerId:1,policy:protected,candidates:[3,4]) == [3],"membership revocation")
check(sharePresentationProjection(["a","bot","secret","topic"], identities:[[1],[4],[4,2],[4,3]], visible:[1,4]) == ["a","bot"],"all alias ids must be visible")
check(sharePresentationProjection(["bad"], identities:[Set<Int>()],visible:[1]) == [],"empty identity")
check(sharePresentationProjection(["bad"], identities:[],visible:[1]) == [],"incomplete candidate mapping")

var starts: [Int] = [], allows=true
func op(_ id: Int) -> Signal<Int,StandaloneSendMessagesError> {
    return standaloneAuthorizedOperation(peerId:id,authorize:{ .single(allows) }) { starts.append(id); return .single(id) }
}
let chain = op(1) |> afterNext { _ in allows=false } |> then(op(2))
check(starts.isEmpty,"no eager operations")
var errorId: Int?, finished=false
let _ = chain.start(next:{_ in},error:{ errorId=$0.peerId },completed:{finished=true})
check(starts == [1] && errorId == 2 && !finished,"cannot send next batch after policy change")
let transient = Promise<Bool>()
let pending = standaloneAuthorizedOperation(peerId:3,authorize:{ transient.get() }) { starts.append(3); return Signal<Int,StandaloneSendMessagesError>.single(3) }
let cancelled = pending.start(); cancelled.dispose();transient.set(.single(true))
check(!starts.contains(3),"cancelled async authorization cannot enqueue")
for source: Signal<Bool,NoError> in [.complete(), .single(false)] {
    errorId=nil
    let op = standaloneAuthorizedOperation(peerId:4,authorize:{source}) { starts.append(4); return Signal<Int,StandaloneSendMessagesError>.single(4) }
    let _ = op.start(error:{ errorId=$0.peerId })
    check(errorId==4 && !starts.contains(4),"empty/denied authorization")
}
let _ = standaloneAuthorizedOperation(peerId:5,authorize:nil) { starts.append(5); return Signal<Int,StandaloneSendMessagesError>.single(5) }.start()
check(starts.last == 5,"ordinary in-app caller")
var finalPermit = true, requestStarts = 0
let delayedRequest = Signal<Int, StandaloneSendMessagesError> { subscriber in
    requestStarts += 1; subscriber.putNext(1); subscriber.putCompletion(); return EmptyDisposable
}
let guarded = standaloneCurrentEffect(isCurrent: { finalPermit }, denied: StandaloneSendMessagesError(peerId: 16, reason: nil), delayedRequest)
finalPermit = false
var invalidPeer: Int?
let _ = guarded.start(error: { invalidPeer = $0.peerId })
check(invalidPeer == 16 && requestStarts == 0, "revocation after transaction but before actual RPC blocks request subscription")
finalPermit = true
let _ = guarded.start()
check(requestStarts == 1, "permitted request subscribes once")
var observedProgress: [Float] = []
let progressSource = Signal<StandaloneSendMessageStatus,StandaloneSendMessagesError> { subscriber in
    for item: StandaloneSendMessageStatus in [.progress(0.7),.progress(0.4),.progress(1),.done] { subscriber.putNext(item) }
    subscriber.putCompletion()
    return EmptyDisposable
}
let _ = confirmedShareRecipient(peerId:24,progressSource).start(next:{ observedProgress.append($0) })
check(observedProgress == [0.7,0.7,0.99,1], "upload progress does not regress or imply delivered before .done")
for (source,good): (Signal<StandaloneSendMessageStatus,StandaloneSendMessagesError>,Bool) in [(.complete(),false),(.single(.progress(1)),false),(.fail(.init(peerId:8,reason:nil)),false),(.single(.done),true)] {
    var failed=false, done=false
    let _=confirmedShareRecipient(peerId:8,source).start(error:{_ in failed=true},completed:{done=true})
    check(done == good && failed == !good,"real recipient must produce explicit .done")
}
for (source,good): (Signal<ShareControllerExternalStatus,ShareControllerError>,Bool) in [(.complete(),false),(.single(.progress(1)),false),(.single(.done),true)] {
    var failed=false, done=false
    let _=requireExplicitShareDone(source).start(error:{_ in failed=true},completed:{done=true})
    check(done == good && failed == !good,"outer completion cannot synthesize success")
}
// Production one-time filesystem receipt. Only disposable synthetic account/peer/session IDs.
func checkStoryHandoff() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("story-handoff-" + UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let d = root.appendingPathComponent("44")
    try fm.createDirectory(at: d, withIntermediateDirectories: true)
    let now = Date(timeIntervalSince1970: 1000)
    let metadata = root.appendingPathComponent("accounts-metadata")
    try fm.createDirectory(at: metadata, withIntermediateDirectories: false)
    let path = metadata.path
    check(PostboxSharePresentationBoundary.storyGeneration(metadataPath:path,create:true) == nil,"unregistered root cannot issue an epoch")
    PostboxSharePresentationBoundary.registerStoryMetadataRoot(path)
    check(PostboxSharePresentationBoundary.storyGeneration(metadataPath:path) == nil,"no generation before first story")
    let epoch = PostboxSharePresentationBoundary.storyGeneration(metadataPath:path,create:true)!
    check(PostboxSharePresentationBoundary.storyGeneration(metadataPath:path,create:true) == epoch,"parallel issuers cannot replace existing epoch")
    let handoff = ShareStoryHandoff(account: 1, peer: 8, session: 44, epoch: epoch, now: now)
    func claim(_ a: Int64, _ p: Int64, _ s: Int64, _ elapsed: Double = 0, dir: URL? = nil) -> Bool {
        return ShareStoryHandoff.claim(directory: dir ?? d, account: a, peer: p, session: s, epoch: epoch, now: now.addingTimeInterval(elapsed))
    }
    check(!claim(1,8,44), "no URL-only claim")
    try handoff.write(directory: d)
    check(!claim(2,8,44), "another account cannot claim")
    check(!claim(1,9,44), "another signed-in peer cannot claim")
    check(!claim(1,8,45), "different session cannot claim")
    check(!claim(1,8,44,-1), "future handoff denied")
    check(!claim(1,8,44,601), "expired handoff denied")
    check(claim(1,8,44,600), "exact owner claims within window")
    check(!claim(1,8,44), "replay denied")
    PostboxSharePresentationBoundary.invalidate()
    check(PostboxSharePresentationBoundary.storyGeneration(metadataPath:path) != epoch,"policy transition replaces unclaimed epoch across launches")
    let nextEpoch = PostboxSharePresentationBoundary.storyGeneration(metadataPath:path,create:true)!
    check(nextEpoch != epoch,"later return to original account cannot recreate old epoch")
    try handoff.write(directory:d)
    check(!ShareStoryHandoff.claim(directory:d,account:1,peer:8,session:44,epoch:nextEpoch,now:now),"ABA cannot claim old receipt")
    let marker = d.appendingPathComponent(".owner.json")
    try Data("bad".utf8).write(to: marker)
    check(!claim(1,8,44), "corrupt marker denied")
    try Data(repeating: 65, count: 1025).write(to:marker)
    check(!claim(1,8,44), "oversize marker denied")
    try fm.removeItem(at:marker)
    let other = root.appendingPathComponent("other")
    try fm.createDirectory(at: other, withIntermediateDirectories: true)
    try handoff.write(directory: other)
    try fm.createSymbolicLink(at:marker, withDestinationURL:other.appendingPathComponent(".owner.json"))
    check(!claim(1,8,44), "symbolic owner-file denied")
    let alias = root.appendingPathComponent("alias")
    try fm.createSymbolicLink(at:alias, withDestinationURL:other)
    check(!claim(1,8,44,dir:alias), "symbolic directory denied")
}
try checkStoryHandoff()
// Exercise the real invalidation method with a source writer scheduled at the exact
// boundary before Darwin increments its token. A fresh receiving process observes
// a fresh token after the update and must still reject the now-obsolete disk receipt.
do {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("share-epoch-interleave-" + UUID().uuidString)
    let metadata = root.appendingPathComponent("accounts-metadata")
    let contents = root.appendingPathComponent("story")
    try fm.createDirectory(at: metadata, withIntermediateDirectories: true)
    try fm.createDirectory(at: contents, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    PostboxSharePresentationBoundary.registerStoryMetadataRoot(metadata.path)
    let oldEpoch = PostboxSharePresentationBoundary.storyGeneration(metadataPath: metadata.path, create: true)!
    let source = PostboxSharePresentationBoundary.Observation(onInvalidation: {})!
    let now = Date()
    var sourceWritten = false
    beforePost = {
        guard source.isCurrent,
              let epoch = PostboxSharePresentationBoundary.storyGeneration(metadataPath: metadata.path, create: true),
              source.isCurrent else { return }
        try! ShareStoryHandoff(account: 1, peer: 2, session: 3, epoch: epoch, now: now).write(directory: contents)
        sourceWritten = source.isCurrent
    }
    PostboxSharePresentationBoundary.invalidate()
    check(sourceWritten, "writer was admitted before notification delivery")
    check(!source.isCurrent, "old source revoked after notification")
    let coldReceiver = PostboxSharePresentationBoundary.Observation(onInvalidation: {})!
    check(coldReceiver.isCurrent, "cold receiver starts after event")
    let current = PostboxSharePresentationBoundary.storyGeneration(metadataPath: metadata.path)
    let accepted = current.map { ShareStoryHandoff.claim(directory: contents, account: 1, peer: 2, session: 3, epoch: $0, now: now) } ?? false
    check(!accepted, "cold receiver rejects stale writer during epoch invalidation")
    _ = oldEpoch
}
print("PASS \(assertions) source-extracted Swift checks; OS notifications/transport/store synthetic; no native release claim")
