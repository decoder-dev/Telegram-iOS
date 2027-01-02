// Synthetic engine/Keychain boundaries only. The projection receipt/gate and signal
// delivery/disposal algorithms compiled with this fixture are the actual source.
import Foundation
#if os(Linux)
// Platform adapter for Apple's unfair lock. Only the lock primitive is substituted;
// the real MetaDisposable, ValuePromise, subscriber and combineLatest implementations run.
typealias os_unfair_lock = NSLock
func pthread_main_np() -> Int32 { Thread.isMainThread ? 1 : 0 }
// Foundation on Linux does not re-export this CoreFoundation timestamp function.
func CFAbsoluteTimeGetCurrent() -> Double { Date.timeIntervalSinceReferenceDate }
func os_unfair_lock_lock(_ lock: inout os_unfair_lock) { lock.lock() }
func os_unfair_lock_unlock(_ lock: inout os_unfair_lock) { lock.unlock() }
#endif
public enum EnginePeer: Equatable { public typealias Id = Int; case user(Int), secret(Int); public var id: Int { switch self {case let .user(id), let .secret(id): return id} } }
public enum EngineChatList { public enum Group { case root, archive } }
public struct ChatArchiveSettings: Equatable {
    public var isPasswordConfigured = false
    public var locksArchive = true
    public var locksSavedMessages = true
    public var individuallyLockedPeers = Set<Int>()
    public var legacyLockPasswordHash: String?; public var passwordVerifier: String?
    public var useBiometrics = false
    public var biometricsDomainState: Data?
    public var pendingCredentialRevision: String?
    public var protectionPresentationRevision: String?
    public static var `default`: Self { Self() }
}
public struct Entry: Equatable {
    let content: ChatArchiveSettings?
    func get(_ type: ChatArchiveSettings.Type) -> ChatArchiveSettings? { self.content }
}
public enum ArchivePasswordKeychain {
    static var definitelyAbsent = true
    static func definitelyAbsentForVisibleExport(peerId: Int) -> Bool { definitelyAbsent }
}
public enum ApplicationSpecificPreferencesKeys { static let chatArchiveSettings = 1 }
public final class ArchiveLockSession {
    static let shared = ArchiveLockSession()
    var record = 1 as Int64; var peer = 10; var gen = UInt64(1); var unlocked = false
    let generations = ValuePromise<UInt64>(1)
    let unlocks = ValuePromise<Bool>(false)
    var authorizationGenerationSignal: Signal<UInt64, NoError> { generations.get() }
    var unlockedSignal: Signal<Bool, NoError> { unlocks.get() }
    func authorizationGeneration(accountId: Int64, accountPeerId: Int) -> UInt64? { record == accountId && peer == accountPeerId ? gen : nil }
    func isUnlocked(accountId: Int64, accountPeerId: Int) -> Bool { record == accountId && peer == accountPeerId && unlocked }
}
public enum ArchiveProtectionPresentationFence {
    struct State: Equatable { let revision: String?; let committed: Bool }
    static let value = ValuePromise(State(revision:nil, committed:false))
    static func state(accountId: Int64, accountPeerId: Int) -> Signal<State, NoError> { value.get() }
}
public struct EngineDataList { let ids:[Int]; init(_ peers:[TelegramEngine.EngineData.Item.Peer.Peer]){self.ids=peers.map { $0.id }} }
public class ViewController {}
public struct EngineDataMap { let ids: [Int]; init(_ entries: [TelegramEngine.EngineData.Item.Messages.ChatListGroup]) { ids = entries.map { $0.id } } }
public final class TelegramEngine {
    public struct Account { struct Record { let int64: Int64 }; let id = Record(int64: 1); let peerId = 10 }
    public let account = Account()
    public let data = EngineData()
    public final class EngineData {
        let matches = ValuePromise<[String: Item.Contacts.DevicePhoneMatch]>(ignoreRepeated:false)
        var phoneQueries:[Set<String>] = []
        func subscribe(_ item:Item.Contacts.DevicePhoneMatches) -> Signal<[String: Item.Contacts.DevicePhoneMatch],NoError> {
            self.phoneQueries.append(item.numbers)
            return self.matches.get()
        }
        public enum Item {
            public enum Contacts {
                public enum DevicePhoneMatch: Equatable {case unknown, unmatched, peer(Int)}
                public struct DevicePhoneMatches {let numbers:Set<String>; init(_ numbers:Set<String>){self.numbers=numbers}}
            }
            public enum Configuration { public struct ApplicationSpecificPreference { let key: Int } }
            public enum Peer { public struct Peer {let id:Int} }
            public enum Messages { public struct ChatListGroup { let id: Int } }
        }
        struct Snapshot: Equatable { let policy: Entry?; let groups: [Int:EngineChatList.Group?] }
        let prefs = ValuePromise<Entry?>(ignoreRepeated: false)
        let snapshots = ValuePromise<Snapshot>(ignoreRepeated: false)
        let users = ValuePromise<[EnginePeer?]>(ignoreRepeated:false)
        func get(_ items:EngineDataList) -> Signal<[EnginePeer?],NoError> { self.users.get() |> take(1) }
        var observed = [Set<Int>]()
        func subscribe(_ key: Item.Configuration.ApplicationSpecificPreference) -> Signal<Entry?, NoError> { prefs.get() }
        func subscribe(_ key: Item.Configuration.ApplicationSpecificPreference, _ group: EngineDataMap) -> Signal<(Entry?,[Int:EngineChatList.Group?]), NoError> {
            observed.append(Set(group.ids))
            return snapshots.get() |> map { ($0.policy, $0.groups.filter { group.ids.contains($0.key) }) }
        }
    }
}
public enum ContactListPeerId: Hashable { case peer(Int), deviceContact(String) }
public struct ContactListPeer: Equatable { public let id: ContactListPeerId }
typealias DeviceContactStableId = String
struct EngineMessage {
    struct Id: Hashable { let peerId: Int; var sequence: Int = 0 }
    typealias Flags = Int
    let id: Id; let media: [Any]; var stableId: UInt32 = 0; var stableVersion: UInt32 = 0; var flags: Flags = 0
}
struct FixtureConference: Equatable { let otherParticipants: [Int] }
enum TelegramMediaActionType: Equatable { case conferenceCall(FixtureConference), other }
final class TelegramMediaAction {
    let action: TelegramMediaActionType
    init(_ action: TelegramMediaActionType) { self.action = action }
}
// PRODUCTION_CALL_PEERS
// PRODUCTION_SELECTION
// PRODUCTION_GATE
// PRODUCTION_BATCH

final class FixtureContactsManager {
    typealias Cards = ArchiveCandidateCardEvidence
    var requests: [Set<String>] = []
    var updates: [Set<String>:ValuePromise<Cards>] = [:]
    func archiveCandidateContacts(for ids: Set<String>) -> Signal<Cards,NoError> {
        requests.append(ids)
        let signal = ValuePromise<Cards>(.unavailable)
        updates[ids] = signal
        return signal.get()
    }
}
public final class AccountContext {
    let engine: TelegramEngine
    struct Services { let contactDataManager: FixtureContactsManager? }
    let sharedContext: Services
    init(_ manager: FixtureContactsManager?, engine:TelegramEngine = TelegramEngine()) { self.engine=engine; self.sharedContext = Services(contactDataManager:manager) }
}
// PRODUCTION_CALL_ROUTE
// PRODUCTION_RAW_PHONE
// PRODUCTION_LOOKUP
final class FixtureParentCover {
    let archiveGate: ArchiveCandidateListGate
    init(_ gate: ArchiveCandidateListGate) { self.archiveGate = gate }
    // PRODUCTION_PARENT_COVER
    func selectionChanged() { self.updateArchiveSelectionCover(true) }
    func painted() { self.updateArchiveSelectionCover(false) }
    func gateRevoked() { self.updateArchiveSelectionCover(true,peerGateRevoked:true) }
}

let engine = TelegramEngine()
let session = ArchiveLockSession.shared
let gate = ArchiveCandidateListGate(engine: engine)
var covered = false
gate.setCovered = { covered = $0 }
gate.start()
let ids: Set<Int> = [10,42,1449,50]
var receipts: [ArchiveCandidateListGate.Receipt] = []
let subscription = gate.decisions(for: ids).start(next: { receipts.append($0) })
var assertions = 0
func check(_ yes: @autoclosure () -> Bool, _ why: String) {
    assertions += 1
    precondition(yes(), why)
}
check(covered && receipts.isEmpty, "no preference receipt yet: omit")
func mark() -> ArchiveCandidateListGate.Receipt {
    let receipt = receipts.last!
    check(gate.didPaint(receipt), "exact receipt")
    return receipt
}
engine.data.prefs.set(nil)
let open = mark()
check(gate.permits(42) && gate.permits(10) && !covered, "absent preference and Keychain; normal contacts")
check(engine.data.observed.isEmpty, "unprotected list never requests archive membership")
engine.data.prefs.set(Entry(content:nil))
check(covered && !gate.didPaint(open) && !gate.permits(42), "malformed existing preference is not unlocked")
ArchivePasswordKeychain.definitelyAbsent = false
engine.data.prefs.set(nil)
check(covered && !gate.permits(42), "Keychain present/inaccessible cannot prove ordinary policy")
var cfg = ChatArchiveSettings()
cfg.isPasswordConfigured = true
cfg.individuallyLockedPeers = [42]
engine.data.prefs.set(Entry(content: cfg))
check(covered && engine.data.observed.last == [1449,50], "only candidate IDs not already individually/Saved locked")
func snap(_ groups: [Int: EngineChatList.Group?], policy: ChatArchiveSettings? = nil) {
    engine.data.snapshots.set(.init(policy: Entry(content:policy ?? cfg), groups:groups))
}
snap([1449:.root,50:nil]); let first = mark()
check(first.hidden == [10,42] && gate.permits(50) && gate.permits(1449), "root and no existing chat group remain usable")
let oldTap = gate.actionValidation(for: 1449)!
snap([1449:.archive,50:nil])
check(covered && !oldTap() && !gate.didPaint(first), "move beyond hypothetical top-100 immediately revokes older result")
let pendingDeep = receipts.last!
var installedRows = false
var installedBeforeShow = false
gate.setCovered = { next in
    covered = next
    if !next { installedBeforeShow = installedRows }
}
check(gate.didPaint(pendingDeep) { installedRows = true }, "exact call membership receipt installs its displayed row index")
check(installedBeforeShow, "actual row admission updates before the privacy wrapper reopens")
var staleInstalled = false
check(!gate.didPaint(first) { staleInstalled = true } && !staleInstalled, "stale completions cannot overwrite newer displayed call membership")
gate.setCovered = { covered = $0 }
let deep = mark()
check(deep.hidden == [10,42,1449] && !gate.permits(1449) && gate.permits(50), "deep archived member excluded")
snap([1449:.root])
check(covered && !gate.didPaint(deep), "incomplete CombinedView cannot authorize an omitted key")
var changed = cfg
changed.individuallyLockedPeers = [50]
snap([1449:.root,50:nil],policy:changed)
check(covered && !gate.permits(42), "torn policy/group view denied before policy notification")
cfg = changed
engine.data.prefs.set(Entry(content:cfg))
snap([42:.root,1449:.archive])
let changedReceipt = mark()
check(changedReceipt.hidden == [10,50,1449] && gate.permits(42), "configured stays true while individual targets change")
ArchiveProtectionPresentationFence.value.set(.init(revision:"opaque-seed",committed:false))
check(covered && !gate.didPaint(changedReceipt), "enrollment fence covers the old list before completion")
ArchiveProtectionPresentationFence.value.set(.init(revision:"opaque-seed",committed:true))
check(covered, "fence commit by itself is not the matching persisted scope")
cfg.protectionPresentationRevision = "opaque-seed"
engine.data.prefs.set(Entry(content:cfg))
snap([42:.root,1449:.archive]); _ = mark()
session.unlocked = true; session.unlocks.set(true)
let unlocked = mark()
check(unlocked.hidden.isEmpty && gate.permits(1449), "exact bound account unlock")
let late = gate.actionValidation(for:1449)!
session.gen += 1; session.record = 2
// Even before the asynchronous consumer is notified, stale completion/navigation must fail.
check(!gate.permits(1449) && !gate.didPaint(unlocked) && !late(), "same peer, other login record")
session.generations.set(session.gen)
check(covered, "stale retained account visually redacted on generation notification")
session.record = 1; session.gen += 1; session.unlocked = false; session.generations.set(session.gen)
snap([42:.root,1449:.archive]); _ = mark()
gate.beginReplacement()
check(covered && !gate.acceptsRenderedActions, "new search invalidates old rows immediately")
var nextReceipt: ArchiveCandidateListGate.Receipt?
let replacement = gate.decisions(for:[42]).start(next: { nextReceipt = $0 })
snap([42:.root])
check(nextReceipt != nil && gate.didPaint(nextReceipt!) && gate.permits(42) && !gate.permits(1449), "only replacement query candidates can route")
check(!gate.didPaint(unlocked) && !late(), "delayed previous generation cannot reopen the surface")
let oldPushedCount = receipts.count
var swapped: ArchiveCandidateListGate.Receipt?
let nativeEpoch = ArchiveCandidateSourceEpoch()
func evidence(_ cards:[String:ArchiveCandidateCard]) -> ArchiveCandidateCardEvidence { .init(cards: cards, stamp: nativeEpoch.advance()) }
let aliasSubscription = gate.decisions(for: ids, cardEvidence:evidence(["localA":ArchiveCandidateCard(peerIds:[42]),"localB":ArchiveCandidateCard(peerIds:[50])])).start(next: { swapped = $0 })
snap([42:.root,1449:.archive])
check(swapped != nil && gate.didPaint(swapped!), "fresh device aliases")
let aliasReceipt = swapped!
let aliasTap = gate.renderedActionValidation()!
let newAliases = gate.decisions(for: ids, cardEvidence:evidence(["localA":ArchiveCandidateCard(peerIds:[50]),"localB":ArchiveCandidateCard(peerIds:[42])])).start(next: { swapped = $0 })
snap([42:.root,1449:.archive])
check(!gate.didPaint(aliasReceipt) && !aliasTap(), "same peer candidates but changed device owner invalidates vCard")
check(swapped != nil && gate.didPaint(swapped!), "new mapping admits only its own receipt")
check(receipts.count == oldPushedCount, "abandoned earlier search must not consume a later identical candidate set")
let kept = ContactListPeer(id: .peer(42))
let locked = ContactListPeer(id: .peer(50))
let device = ContactListPeer(id: .deviceContact("localA"))
let ordinaryDevice = ContactListPeer(id: .deviceContact("localUnlinked"))
var chosen = ContactListNodeGroupSelectionState().withFoundPeers([locked,kept,device,ordinaryDevice])
for item in [locked,kept,device,ordinaryDevice] { chosen = chosen.withToggledPeerId(item.id) }
chosen = chosen.withSelectedPeerMap(Dictionary(uniqueKeysWithValues:[locked,kept,device,ordinaryDevice].map { ($0.id,$0) }))
check(chosen.archiveCandidateIds == [locked.id,kept.id,device.id,ordinaryDevice.id], "all selection sources become candidates")
let redacted = chosen.archiveFiltered { $0 != locked.id && $0 != device.id }
check(redacted.foundPeers == [kept,ordinaryDevice] && redacted.selectedPeerMap.count == 2 && redacted.selectedPeerIndices.count == 2, "hidden found peers, selected token metadata and action count removed together")
check(redacted.selectedPeerIndices[kept.id] == chosen.selectedPeerIndices[kept.id] && redacted.nextSelectionIndex == chosen.nextSelectionIndex, "unaffected selections and ordering preserved")
let requested = Set((0..<151).map(String.init))
var batches: [Int] = []
let cards = archiveCandidateContactBatch(requested, current:{true}, read:{ chunk in
    batches.append(chunk.count)
    var rows: [(String,ArchiveCandidateCard)] = []
    for id in chunk where id != "17" {
        if id == "4" {
            rows.append((id,ArchiveCandidateCard(peerIds:[42])))
            rows.append((id,ArchiveCandidateCard(peerIds:[50])))
        } else if id == "5" { rows.append((id,ArchiveCandidateCard(peerIds:[42,50]))) }
        else if id == "6" { rows.append((id,ArchiveCandidateCard(unresolvedTelegramURL:true))) }
        else { rows.append((id,ArchiveCandidateCard())) }
    }
    rows.append(("unknown-unified-identifier",ArchiveCandidateCard()))
    return rows
})
check(batches.sorted() == [7,48,48,48] && cards?.count == 150, "native lookup never requests more than 48 candidate cards or admits unrelated stable IDs")
check(cards?["4"]?.peerIds == [42,50] && cards?["5"]?.peerIds == [42,50], "all aliases preserved even for multiple cards sharing the same reference")
check(cards?["4"]?.permits(hidden:[50],protectedPolicy:true) == false, "one protected alias blocks entire unified card")
check(cards?["6"]?.permits(hidden:[],protectedPolicy:true) == false && cards?["6"]?.permits(hidden:[],protectedPolicy:false) == true, "unverified username withheld under lock; ordinary cases preserved")
check(cards?["17"] == nil && cards?["8"]?.permits(hidden:[50],protectedPolicy:true) == true, "unreadable/deleted distinct from verified genuine unlinked")
let cancelled = archiveCandidateContactBatch(requested,current:{false},read:{_ in preconditionFailure("cancelled requests may not touch Contacts")})
check(cancelled == nil, "stale native lookup never emits an old membership")
enum FixtureError: Error { case unreadable }
check(archiveCandidateContactBatch(requested,current:{true},read:{_ in throw FixtureError.unreadable}) == nil, "OS read failure distinct from unlocked or locally unlinked")
let provider = FixtureContactsManager()
let accountContext = AccountContext(provider)
let lookup = ArchiveDeviceCandidateLookup()
var observedCards: [[String:ArchiveCandidateCard]?] = []
let lookupA = lookup.observe(context:accountContext,ids:["A"]).start(next:{ observedCards.append($0.cards) })
check(observedCards.count == 1 && observedCards[0] == nil, "native card is not ordinary while still hydrating")
provider.updates[["A"]]?.set(.init(cards:["A":ArchiveCandidateCard(peerIds:[42,50])],stamp:ArchiveCandidateSourceEpoch().advance()))
let firstLookupCount = observedCards.count
let lookupSame = lookup.observe(context:accountContext,ids:["A"]).start(next:{_ in})
check(provider.requests.count == 1, "same card set retains one native subscription across presentation changes")
var observedReplacement: [[String:ArchiveCandidateCard]?] = []
let lookupB = lookup.observe(context:accountContext,ids:["B"]).start(next:{ observedReplacement.append($0.cards) })
provider.updates[["A"]]?.set(.init(cards:["A":ArchiveCandidateCard()],stamp:ArchiveCandidateSourceEpoch().advance()))
check(observedReplacement.count == 1 && observedReplacement[0] == nil && observedCards.count == firstLookupCount, "old native/delayed query cannot update a replacement")
provider.updates[["B"]]?.set(.init(cards:["B":ArchiveCandidateCard(peerIds:[50])],stamp:ArchiveCandidateSourceEpoch().advance()))
check(observedReplacement.last??["B"]?.peerIds == [50] && observedCards.count == firstLookupCount, "hydration receipt only reaches the correct recipient")
lookupA.dispose(); lookupSame.dispose(); lookupB.dispose()
let parent = FixtureParentCover(gate)
var coverEvents: [Bool] = []
parent.archiveSelectionPrivacyChanged = { coverEvents.append($0) }
parent.painted()
let parentAction = parent.archiveSelectionValidation()
check(parentAction?() == true, "actual mounted selection receipt permits current action")
parent.selectionChanged()
check(parent.archiveSelectionCovered && parentAction?() == false, "raw selection revocation blocks before publication")
let peerValidation = parent.archivePeerActionValidation(for:42)
check(peerValidation?() == true, "raw selection pending does not claim to revoke the underlying peer receipt")
gate.setCovered = { covered in if covered { parent.gateRevoked() } }
parent.archiveSelectionPrivacyChanged = { state in
    coverEvents.append(state)
    if state { check(peerValidation?() == false, "parent notified only after the peer receipt no longer authorizes") }
}
gate.beginReplacement()
check(coverEvents == [false,true,true], "already-covered parent still retires outstanding peer preview/action on actual scope revocation")
func callFixture(_ peer: Int, _ participants: [Int] = []) -> EngineMessage {
    return EngineMessage(id:.init(peerId:peer),media:participants.isEmpty ? [] : [TelegramMediaAction(.conferenceCall(.init(otherParticipants:participants)))])
}
let mixed = archiveCallRowPeers(top:callFixture(42,[50]), messages:[callFixture(42),callFixture(77,[10,50,88])])
check(mixed == [10,42,50,77,88], "inspect all media, not just the group headline/primary peer")
check(!mixed.isDisjoint(with:[50]) && !mixed.isDisjoint(with:[88]), "primary is ordinary but protected conference attendee name/avatar declines entire row")
check(archiveCallRowPeers(top:callFixture(42),messages:[callFixture(42)]).isDisjoint(with:[50]), "ordinary one-to-one history is preserved")
// Keep the real main run loop blocked until the source callback completes. No main
// notification, lookup result, or row transition has delivered when these assertions run.
func backgroundAndWait(_ work: @escaping () -> Void) {
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { work(); done.signal() }
    done.wait()
}
let checks = TelegramEngine()
let asyncGate = ArchiveCandidateListGate(engine: checks)
session.unlocked = false
ArchiveProtectionPresentationFence.value.set(.init(revision:nil,committed:false))
checks.data.prefs.set(Entry(content:cfg))
checks.data.snapshots.set(.init(policy:Entry(content:cfg),groups:[42:.root,1449:.root]))
asyncGate.start()
let source = ArchiveCandidateSourceEpoch()
let content = ArchiveCandidateSourceEpoch()
var latestAsync: ArchiveCandidateListGate.Receipt?
let q = asyncGate.decisions(for:[42,50,1449],cardEvidence:.init(cards:["A":ArchiveCandidateCard(peerIds:[42])],stamp:source.advance()),contentStamp:content.advance()).start(next:{ latestAsync = $0 })
check(latestAsync != nil && asyncGate.didPaint(latestAsync!), "hydrated native card and grouped call candidate actually rendered")
let original = latestAsync!
let cardAction = asyncGate.renderedActionValidation()!
let offmainCard = asyncGate.renderedSourceValidation()!
var cardValidOffMain = false
backgroundAndWait {cardValidOffMain=offmainCard()}
check(cardValidOffMain, "actual source validator admits a still-painted grant off main, without UI access")
backgroundAndWait { source.advance(); cardValidOffMain=offmainCard() }
check(!cardValidOffMain, "off-main card update immediately revokes an outstanding device write")
check(!cardAction() && !asyncGate.permits(42) && !asyncGate.didPaint(original), "source-queue CN modification revokes captured actions and stale layout before main repaint")
let rowStamp = content.advance()
let q2 = asyncGate.decisions(for:[42,50,1449],contentStamp:rowStamp).start(next:{ latestAsync = $0 })
check(asyncGate.didPaint(latestAsync!), "replacement clean call scope")
let priorRow = latestAsync!
check(asyncGate.unrestrictedActionValidation() == nil, "partial list must never clear the entire account history")
let tapped = asyncGate.renderedActionValidation()!
backgroundAndWait { content.advance() }
check(!tapped() && !asyncGate.didPaint(priorRow), "same-candidate call source replacement invalidates previous delayed invitation before a repaint")
let q3 = asyncGate.decisions(for:[42,50,1449],contentStamp:content.advance()).start(next:{ latestAsync = $0 })
check(asyncGate.didPaint(latestAsync!), "fresh changed call list")
let beforeGroup = latestAsync!
let oldGroup = asyncGate.actionValidation(for:42)!
backgroundAndWait { checks.data.snapshots.set(.init(policy:Entry(content:cfg),groups:[42:.archive,1449:.root])) }
check(!oldGroup() && !asyncGate.permits(42) && !asyncGate.didPaint(beforeGroup), "Postbox group source revokes old action before delayed main-queue projection")
session.unlocked = true; session.unlocks.set(true)
check(asyncGate.didPaint(latestAsync!) && asyncGate.permits(50), "currently unlocked account before pending credential")
let oldUnlocked = latestAsync!
let priorPolicy = asyncGate.actionValidation(for:50)!
let oldBulk = asyncGate.unrestrictedActionValidation()!
let bulkEffect = asyncGate.unrestrictedSourceValidation()!
var admittedBulk=false; backgroundAndWait {admittedBulk=bulkEffect()}
check(admittedBulk,"current unrestricted receipt usable from source queue")
check(oldBulk(), "global clear available in confirmed unrestricted session")
var pendingConfig = cfg
pendingConfig.pendingCredentialRevision = UUID().uuidString
backgroundAndWait { checks.data.prefs.set(Entry(content:pendingConfig)) }
backgroundAndWait {admittedBulk=bulkEffect()}; check(!admittedBulk,"pending credential denies already scheduled global clear")
check(!oldBulk() && asyncGate.unrestrictedActionValidation() == nil, "an already-open bulk chooser cannot delete hidden history after lock/revision")
check(!priorPolicy() && !asyncGate.permits(50) && !asyncGate.didPaint(oldUnlocked), "persisted pending marker denies even an unlocked session before main receives the update")
let cleanHead = callFixture(42)
let staleHead = callFixture(42,[50]); let currentHead = callFixture(42,[1449])
let oldRow = ArchiveCallRowIdentity(top:staleHead,messages:[staleHead,cleanHead])
let freshRow = ArchiveCallRowIdentity(top:currentHead,messages:[currentHead,cleanHead])
let displayed = [currentHead.id:freshRow]
check(!oldRow.isAllowed(in:displayed,permits:{_ in true}), "retained message with same ID/version yet different participants rejected from the new render")
check(!freshRow.isAllowed(in:displayed,permits:{$0 != 1449}), "full attendee gate is checked again at effect dispatch")
check(freshRow.isAllowed(in:displayed,permits:{_ in true}), "ordinary exact grouped row admitted")
check(!ArchiveCallRowIdentity(top:currentHead,messages:[cleanHead,currentHead]).isAllowed(in:displayed,permits:{_ in true}), "stale group order/contents cannot drive openInfo/delete")
var changedVersion = currentHead; changedVersion.stableVersion += 1
check(!ArchiveCallRowIdentity(top:changedVersion,messages:[currentHead,cleanHead]).isAllowed(in:displayed,permits:{_ in true}), "stale revision rejected even when participants unaffected")
let location = ArchiveCandidateSourceEpoch()
let priorLocation = ArchiveCandidateSourceEpoch(boundTo:location.advance())
let currentLocation = ArchiveCandidateSourceEpoch(boundTo:location.advance())
let liveLocation = currentLocation.advance()
let obsoleteDelivery = priorLocation.advance()
check(!obsoleteDelivery.isCurrent && liveLocation.isCurrent, "obsolete view callback cannot supersede or reopen the replacement call scope")
q.dispose(); q2.dispose(); q3.dispose()
subscription.dispose()
replacement.dispose()
aliasSubscription.dispose()
newAliases.dispose()
let recovered = TelegramEngine()
recovered.data.prefs.set(Entry(content:cfg))
recovered.data.snapshots.set(.init(policy:Entry(content:cfg),groups:[42:.root,1449:.root]))
session.unlocked=false; session.unlocks.set(false)
let routeContext=AccountContext(nil,engine:recovered)
var stillRow=true, stillPicker=true, mounts=0
let origin=CallHistoryRouteAdmission(isCurrent:{stillRow},register:{_,_ in mounts += 1},refresh:{})
var admitted:CallHistoryRouteAdmission?; var resultCount=0
origin.confirmRecipients(context:routeContext, ids:[42],pickerIsCurrent:{stillPicker}, completed:{admitted=$0; resultCount += 1})
stillRow=false
recovered.data.users.set([.user(42)])
check(resultCount==1 && admitted==nil, "stale originating history row rejects async peer loading before picker-to-call handoff")
stillRow=true;stillPicker=false
origin.confirmRecipients(context:routeContext, ids:[42],pickerIsCurrent:{stillPicker}, completed:{admitted=$0;resultCount+=1})
check(resultCount==2 && admitted==nil, "invalidated raw picker selection cannot authorize a queued call")
stillPicker=true
origin.confirmRecipients(context:routeContext, ids:[42],pickerIsCurrent:{stillPicker}, completed:{admitted=$0;resultCount+=1})
check(resultCount==3 && admitted?.isCurrent()==true, "only exact still-current user and allowed selected membership admitted")
stillPicker=false
check(admitted?.isCurrent()==true, "bounded independently held membership survives legitimate picker dismissal")
final class InviteFixture:ViewController,CallHistoryInviteAdmissionConsumer { var callHistoryAdmission:CallHistoryRouteAdmission? }
let recipientScreen=InviteFixture()
check(admitted?.mountInvite(recipientScreen)==true && recipientScreen.callHistoryAdmission?.isCurrent()==true && mounts==1, "actual pushed invite screen receives the bound side-effect admission")
check(admitted?.mountInvite(ViewController())==false, "a substitute invite screen cannot silently discard the admission")
backgroundAndWait { recovered.data.snapshots.set(.init(policy:Entry(content:cfg),groups:[42:.archive,1449:.root])) }
check(recipientScreen.callHistoryAdmission?.isCurrent()==false && admitted?.mount(ViewController())==false, "post-picker recipient now archived revokes before any next main delivery")
stillPicker=true
recovered.data.users.set([.secret(42)])
origin.confirmRecipients(context:routeContext,ids:[42],pickerIsCurrent:{true},completed:{admitted=$0})
check(admitted==nil, "secret-chat/non-user ID cannot be treated as the selected callable user")
let localEngine=TelegramEngine()
localEngine.data.prefs.set(Entry(content:cfg))
localEngine.data.snapshots.set(.init(policy:Entry(content:cfg),groups:[42:.root,1449:.root]))
let cn=FixtureContactsManager()
let localContext=AccountContext(cn,engine:localEngine)
let cnState=ArchiveDeviceCandidateLookup()
let cloudEvidence=ArchiveCandidateRawPhoneTracker()
let cnNativeEpoch=ArchiveCandidateSourceEpoch()
let raw = "555 01 22"
let nativeIdentity=ArchiveCandidateCardIdentity(givenName:"Fixture",familyName:"Contact",numbers:[raw],labels:["mobile"])
var phoneOnly=ArchiveCandidateCard();phoneOnly.identity=nativeIdentity
var mountedCards:ArchiveCandidateCardEvidence?
let h=cnState.observe(context:localContext,ids:["phone-card"]).start(next:{ mountedCards=$0 })
cn.updates[["phone-card"]]?.set(.init(cards:["phone-card":phoneOnly],stamp:cnNativeEpoch.advance()))
check(localEngine.data.phoneQueries==[[raw]],"only exact native raw phone strings become indexed local queries")
check(mountedCards?.cards?["phone-card"]?.permits(hidden:[50],protectedPolicy:true)==false,"unresolved import never exposes a phone-only protected alias")
check(mountedCards?.cards?["phone-card"]?.permits(hidden:[50],protectedPolicy:false)==true,"ordinary unprotected Cards remain available")
localEngine.data.matches.set([raw:.peer(42)])
let owned=mountedCards!
check(owned.cards?["phone-card"]?.peerIds==[42],"verified current indexed owner added for cloud peer absent from search results")
var rawSources=ArchiveCandidateRawPhones()
rawSources.owners["5550122"]=[50]
rawSources.displayed["phone-card"]=[nativeIdentity]
let rendering=cloudEvidence.snapshot(rawSources)
let merged=rendering.0.merging(owned,normalize:{$0.filter { $0.isNumber }})
check(merged.cards?["phone-card"]?.peerIds==[42,50] && merged.cards?["phone-card"]?.permits(hidden:[50],protectedPolicy:true)==false,"raw known protected cloud row cannot reappear as phone-only alias after filtering")
let constant=cloudEvidence.snapshot(rawSources)
check(constant.1==rendering.1,"presence/theme updates with same cloud and displayed contact identity do not rotate phone proof")
let shownAsDifferent=ArchiveCandidateCardIdentity(givenName:"Stale",familyName:"Identity",numbers:[raw],labels:["mobile"])
rawSources.displayed["phone-card"]=[shownAsDifferent]
let replaced=cloudEvidence.snapshot(rawSources)
check(!rendering.1.isCurrent && replaced.0.merging(owned,normalize:{$0}).cards?["phone-card"]==nil,"stale native payload name cannot paint under a new alias proof for the same stable contact ID")
backgroundAndWait { localEngine.data.matches.set([raw:.peer(50)]) }
check(owned.stamp?.isCurrent==false && merged.stamp?.isCurrent==false,"account import reassignment revokes old native/merged stamps at source before main queue")
localEngine.data.matches.set([raw:.unmatched])
check(mountedCards?.cards?["phone-card"]?.permits(hidden:[],protectedPolicy:true)==false,"unmatched past import not proof that a numbered card is unrelated today")
let rawSignals = ValuePromise<ArchiveCandidateRawPhones>(rawSources)
let incomingRawTracker = ArchiveCandidateRawPhoneTracker()
let displayQ = Queue(name:"fixture.held-candidate")
let blocked=DispatchSemaphore(value:0), releaseQ=DispatchSemaphore(value:0)
displayQ.async { blocked.signal(); releaseQ.wait() }
blocked.wait()
let initialSource = incomingRawTracker.snapshot(rawSources)
let rawSub = (rawSignals.get() |> map { incomingRawTracker.snapshot($0) } |> deliverOn(displayQ)).start(next:{_ in})
var rawReassigned=rawSources;rawReassigned.owners["5550122"]=[1449]
backgroundAndWait { rawSignals.set(rawReassigned) }
check(!initialSource.1.isCurrent,"producer-side cloud phone reassignment revokes old comparison before candidate queue or main can run")
releaseQ.signal();rawSub.dispose()
let identityEngine=TelegramEngine()
identityEngine.data.prefs.set(Entry(content:cfg))
identityEngine.data.snapshots.set(.init(policy:Entry(content:cfg),groups:[42:.root,1449:.archive]))
let identityContext=AccountContext(nil,engine:identityEngine)
let joinScope=CallHistoryRouteAdmission(isCurrent:{true},register:{_,_ in},refresh:{})
let terminalJoin=joinScope.isCurrent
var identityChoices=Set<Int>()
joinScope.visibleJoinIdentities(context:identityContext,ids:[42,50,1449],completed:{identityChoices=$0})
check(identityChoices==[42] && terminalJoin(),"actual Join As excludes protected/archived aliases, retained terminal grant still valid")
backgroundAndWait { identityEngine.data.snapshots.set(.init(policy:Entry(content:cfg),groups:[42:.archive,1449:.archive])) }
check(!terminalJoin(),"the same captured manager predicate observes a stricter, subsequently invalidated Join As receipt")
var offMainAllowed:Bool?
let backgroundAdmission=CallHistoryRouteAdmission(isCurrent:{true},register:{_,_ in},refresh:{})
backgroundAndWait { offMainAllowed=backgroundAdmission.isCurrent() }
check(offMainAllowed == false,"history rendering must not be read on a background permission/callback queue")
let g1=ArchiveCandidateSourceEpoch(), g2=ArchiveCandidateSourceEpoch()
let combinedGroup=ArchiveCandidateSourceEpoch(boundTo:g1.advance(),also:g2.advance()).advance()
check(combinedGroup.isCurrent,"fresh group and immutable history content source")
g2.advance()
check(!combinedGroup.isCurrent,"active group removal revokes old row with same peer still visible in history")
for address in ["http://t.me/hidden", "  HTTPS://WWW.Telegram.Dog./example ", "Telegram.me/alice", "tg:resolve?domain=example", "//www.t.me/alice"] {
    check(archiveCandidateIsTelegramLink(address,label:"Homepage"),"unresolved Telegram link alias must not reveal card")
}
check(!archiveCandidateIsTelegramLink("https://example.com/t.me/ordinary",label:"Homepage"),"unrelated ordinary card URL is not a Telegram alias")
check(!archiveCandidateIsTelegramLink("https://t.me.example.com/ordinary",label:nil),"only the real host matches")
let materialized = TelegramEngine()
materialized.data.prefs.set(nil)
ArchivePasswordKeychain.definitelyAbsent=true
let independent = ArchiveCandidateListGate(engine:materialized)
independent.start()
let c = ArchiveCandidateCardIdentity(givenName:"Local",familyName:"Fixture",numbers:[],labels:[])
var ordinaryCard=ArchiveCandidateCard();ordinaryCard.identity=c
let cardSource=ArchiveCandidateSourceEpoch()
var independentReceipt:ArchiveCandidateListGate.Receipt?
let copyDir=independent.decisions(for:[],cardEvidence:.init(cards:["one":ordinaryCard],stamp:cardSource.advance())).start(next:{independentReceipt=$0})
let ir=independentReceipt!
let nativeConfirmed=independent.confirmedDeviceAction(ir,cardId:"one")
check(nativeConfirmed?()==true && independent.renderedCard("one")==nil,"real unlinked device alone can transfer but not impersonate an already painted row")
check(independent.confirmedDeviceAction(ir,cardId:"absent")==nil,"no helper grant for missing or denied native identifier")
check(independent.didPaint(ir) && independent.renderedCard("one")?.identity==c,"painted snapshot carries checked complete identity")
cardSource.advance()
check(nativeConfirmed?()==false && independent.renderedCard("one")==nil,"reassigned card and rendered identity void immediately")
copyDir.dispose()
let events=ValuePipe<Void>()
var currentOrigin=true, revoked=0
let lease=CallHistoryRouteAdmission(isCurrent:{currentOrigin},sourceIsCurrent:{true},changes:events.signal(),register:{_,_ in},refresh:{})
let pending=lease.revocation.start(next:{revoked+=1})
events.putNext(())
check(revoked==0,"a paint event without any loss must not stop an ordinary pending call")
currentOrigin=false;events.putNext(()); events.putNext(())
check(revoked==1,"an actual origin event retires stale pre-admission presentation exactly once")
let lateObserver=lease.revocation.start(next:{revoked+=1})
check(revoked==2,"revocation before a pending manager subscribed is observed synchronously")
pending.dispose();lateObserver.dispose()
h.dispose()
print("PASS \(assertions) assertions: actual receipt and signal code, synthetic account, policy, memberships, fence, query and interaction")
