"""Compile the actual direct-route scope classifier, independent of UIKit."""
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
source = (root / "submodules/ChatListUI/Sources/ArchiveExternalPresentationPermit.swift").read_text()
a = source.index("private struct ExternalArchivePolicy:")
b = source.index("/// Strict, read-only policy", a)
classifier = source[a:b]
fixtures = '''
struct EnginePeer { typealias Id = Int64 }
struct ChatArchiveSettings {
    var pendingCredentialRevision: String? = nil
    var isPasswordConfigured = false
    var passwordVerifier: String? = nil
    var legacyLockPasswordHash: String? = nil
    var useBiometrics = false
    var biometricsDomainState: String? = nil
    var locksArchive = true
    var locksSavedMessages = true
    var individuallyLockedPeers: Set<Int64> = []
    var protectionPresentationRevision: String? = nil
}
'''
tests = '''
func check(_ settings: ChatArchiveSettings?, _ target: Int64, _ archive: Bool, _ absent: Bool, _ expected: Bool?) {
    let value = externalArchivePolicyForScope(settings: settings, accountPeerId: 1, peerId: target, inArchive: archive, credentialDefinitelyAbsent: absent)
    precondition(value?.protected == expected)
}
var cases = 0
for configured in [false, true] {
    for locksArchive in [false, true] {
        for locksSaved in [false, true] {
            for individual in [false, true] {
                for target in [Int64(1), Int64(2), Int64(3)] {
                    for archive in [false, true] {
                        for absent in [false, true] {
                            var settings = ChatArchiveSettings()
                            settings.isPasswordConfigured = configured
                            settings.locksArchive = locksArchive
                            settings.locksSavedMessages = locksSaved
                            settings.individuallyLockedPeers = individual ? [2] : []
                            settings.protectionPresentationRevision = "opaque"
                            let covered = (individual && target == 2) || (target == 1 ? locksSaved : locksArchive && archive)
                            let expected: Bool? = !configured && (!absent || individual) ? nil : covered && configured
                            check(settings, target, archive, absent, expected)
                            cases += 1
                        }
                    }
                }
            }
        }
    }
}
check(nil, 2, false, true, nil) // malformed is never a default
var legacy = ChatArchiveSettings()
legacy.legacyLockPasswordHash = "fixture"
check(legacy, 2, true, false, true)
legacy.legacyLockPasswordHash = nil
legacy.passwordVerifier = "fixture"
check(legacy, 1, false, false, true)
private let initial = externalArchivePolicyForScope(settings: legacy, accountPeerId: 1, peerId: 2, inArchive: false, credentialDefinitelyAbsent: false)
private let newlyArchived = externalArchivePolicyForScope(settings: legacy, accountPeerId: 1, peerId: 2, inArchive: true, credentialDefinitelyAbsent: false)
precondition(initial != newlyArchived)
var pending = ChatArchiveSettings()
pending.pendingCredentialRevision = "fixture-pending"
check(pending, 1, false, true, nil)
check(pending, 2, true, false, nil)
pending.isPasswordConfigured = true
check(pending, 2, false, false, nil)
var contradictory = ChatArchiveSettings()
contradictory.useBiometrics = true
check(contradictory, 2, false, true, nil)
contradictory.useBiometrics = false
contradictory.biometricsDomainState = "fixture"
check(contradictory, 2, false, true, nil)
print("External direct-route scope classifier:", cases + 9, "checks passed")
'''
with tempfile.TemporaryDirectory(prefix="archive-external-scope-") as directory:
    path = pathlib.Path(directory) / "main.swift"
    path.write_text(fixtures + classifier + tests)
    subprocess.run(["swift", str(path)], check=True)

# The UI no longer imports or reaches into Postbox. Exercise the actual engine
# boundary with a disposable synchronous transaction fixture, including exact
# owner, absent versus unreadable preference, and evaluator transaction lifetime.
engine = (root / "submodules/TelegramCore/Sources/TelegramEngine/Preferences/TelegramEnginePreferences.swift").read_text()
assert "import Postbox" not in source and "context.account.postbox" not in source
assert "context.engine.preferences.readAuthorizedArchivePeerPreference(" in source
assert "value ?? .default" in source and "ArchivePasswordKeychain.definitelyAbsentForVisibleExport" in source
a = engine.index("        public func readAuthorizedArchivePeerPreference")
b = engine.index("        public func update(", a)
reader = engine[a:b].replace("public func", "func")
raw_a = engine.index("public func _internal_readAuthorizedArchivePeerPreference")
raw_b = engine.index("public extension TelegramEngine", raw_a)
raw_reader = engine[raw_a:raw_b].replace("public func", "func")
boundary_fixture = '''
struct EnginePeer { typealias Id = Int64 }
typealias ValueBoxKey = Int
enum Namespaces { enum PeerGroup { static let archive = 9 } }
enum NoError: Error {}
struct Signal<Value, Failure> {
    let value: Value
    static func single(_ value: Value) -> Signal<Value, Failure> { Signal(value: value) }
}
struct AuthorizedAccountState { let peerId: Int64 }
struct Settings: Codable { let configured: Bool }
struct Peer { let isDeleted: Bool }
struct Inclusion { let groupId: Int? }
struct Entry {
    let decoded: Settings?
    func get<Value: Decodable>(_ type: Value.Type) -> Value? { decoded as? Value }
}
final class Transaction {
    var state: Any? = AuthorizedAccountState(peerId: 1)
    var entry: Entry?
    var peer: Peer? = Peer(isDeleted: false)
    var groupId: Int? = nil
    var active = false
    var preferenceReads = 0
    // Cached getters simulate another process's old ordinary, indexed snapshot.
    func getState() -> Any? { fatalError("stale owner getter") }
    func getPreferencesEntry(key: ValueBoxKey) -> Entry? { fatalError("stale preference getter") }
    func getPeerChatListIndex(_ id: Int64) -> (Int, Int)? { fatalError("index may be absent for archive membership") }
    func getFreshState() -> Any? { precondition(active); return state }
    func getFreshPeer(_ id: Int64) -> Peer? { precondition(active && id == 2); return peer }
    func getFreshPreferencesEntry(key: ValueBoxKey) -> Entry? { precondition(active && key == 5); preferenceReads += 1; return entry }
    func getPeerChatListInclusion(_ id: Int64, fresh: Bool) -> Inclusion { precondition(active && id == 2 && fresh); return Inclusion(groupId: groupId) }
}
final class Postbox {
    let value = Transaction()
    var count = 0
    func transaction<R>(_ body: (Transaction) -> R) -> Signal<R, NoError> {
        count += 1
        precondition(!value.active)
        value.active = true
        defer { value.active = false }
        return .single(body(value))
    }
}
struct Record { let int64: Int64 }
final class Account { let id = Record(int64: 11); let peerId: Int64 = 1; let postbox = Postbox() }
RAW_READER
final class Preferences {
    let account = Account()
READER
}
let preferences = Preferences()
let transaction = preferences.account.postbox.value
var evaluations = 0
func read(record: Int64 = 11, owner: Int64 = 1) -> String? {
    preferences.readAuthorizedArchivePeerPreference(id: 5, accountId: record, accountPeerId: owner, peerId: 2, as: Settings.self, evaluate: { value, inArchive -> String? in
        precondition(transaction.active, "credential classifier runs inside same transaction")
        evaluations += 1
        return "\\(value?.configured.description ?? "absent")-\\(inArchive)"
    }).value
}
precondition(read(record: 99) == nil && read(owner: 9) == nil)
precondition(preferences.account.postbox.count == 0 && evaluations == 0)
transaction.state = nil
precondition(read() == nil && evaluations == 0 && transaction.preferenceReads == 0)
transaction.state = AuthorizedAccountState(peerId: 99)
precondition(read() == nil && evaluations == 0 && transaction.preferenceReads == 0)
transaction.state = AuthorizedAccountState(peerId: 1)
transaction.peer = nil
precondition(read() == nil && evaluations == 0 && transaction.preferenceReads == 0)
transaction.peer = Peer(isDeleted: true)
precondition(read() == nil && evaluations == 0 && transaction.preferenceReads == 0)
transaction.peer = Peer(isDeleted: false)
transaction.entry = Entry(decoded: nil)
precondition(read() == nil && evaluations == 0, "malformed entry never reaches default/evaluator")
transaction.entry = nil
precondition(read() == "absent-false" && evaluations == 1)
transaction.entry = Entry(decoded: Settings(configured: true))
transaction.groupId = Namespaces.PeerGroup.archive
precondition(read() == "true-true" && evaluations == 2, "fresh raw archive group without list index")
transaction.groupId = nil
precondition(read() == "true-false" && evaluations == 3)
precondition(!transaction.active)
print("Authorized archive engine boundary: exact record/fresh owner, live peer, malformed/absent, raw membership and same-transaction classifier passed")
'''.replace("RAW_READER", raw_reader).replace("READER", reader)
with tempfile.TemporaryDirectory(prefix="archive-external-engine-") as directory:
    path = pathlib.Path(directory) / "main.swift"
    path.write_text(boundary_fixture)
    subprocess.run(["swift", path.as_posix()], check=True)
