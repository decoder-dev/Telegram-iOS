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
                            let expected: Bool? = !configured && !absent ? nil : covered && configured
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
print("External direct-route scope classifier:", cases + 7, "checks passed")
'''
with tempfile.TemporaryDirectory(prefix="archive-external-scope-") as directory:
    path = pathlib.Path(directory) / "main.swift"
    path.write_text(fixtures + classifier + tests)
    subprocess.run(["swift", str(path)], check=True)
