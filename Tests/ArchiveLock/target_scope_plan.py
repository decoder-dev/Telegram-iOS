"""Run the exact production scope plan, target normalization and write gate."""
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
source = (root / "submodules/ChatListUI/Sources/ArchiveLockHelpers.swift").read_text()
a = source.index("private struct ArchiveTargetScopePlan")
b = source.index("private func writeArchiveTargetScope(", a)
logic = source[a:b]
settings = (root / "submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift").read_text()
a = settings.index("    public func withUpdatedLockTargets(")
b = settings.index("    public func withUpdatedIndividualLock(", a)
normalizer = settings[a:b].replace("public func", "func", 1)
atomic = (root / "submodules/SSignalKit/SwiftSignalKit2/Source/Atomic.swift").read_text()
fixtures = '''
import Foundation
struct ChatArchiveSettings {
    var pendingCredentialRevision: String? = nil
    var isPasswordConfigured: Bool
    var locksArchive: Bool
    var locksSavedMessages: Bool
    var individuallyLockedPeers: Set<Int64>
''' + normalizer + '\n}\n'
tests = '''
var cases = 0
for configured in [false, true] {
    for currentArchive in [false, true] {
        for currentSaved in [false, true] {
            for individual in [false, true] {
                let current = ChatArchiveSettings(isPasswordConfigured: configured, locksArchive: currentArchive, locksSavedMessages: currentSaved, individuallyLockedPeers: individual ? [3] : [])
                for targetArchive in [false, true] {
                    for targetSaved in [false, true] {
                        let planned = archiveTargetScopePlan(current: current, archive: targetArchive, savedMessages: targetSaved)
                        if !configured || (!targetArchive && !targetSaved && !individual) {
                            precondition(planned == nil)
                        } else {
                            precondition(planned?.archive == targetArchive && planned?.savedMessages == targetSaved)
                            precondition(planned?.expands == ((!currentArchive && targetArchive) || (!currentSaved && targetSaved)))
                            precondition(planned?.weakens == ((currentArchive && !targetArchive) || (currentSaved && !targetSaved)))
                        }
                        cases += 1
                    }
                }
            }
        }
    }
}
var pending = ChatArchiveSettings(isPasswordConfigured:true, locksArchive:true, locksSavedMessages:false, individuallyLockedPeers:[])
pending.pendingCredentialRevision = "fixture-pending"
precondition(archiveTargetScopePlan(current: pending, archive: true, savedMessages: true) == nil)
precondition(archiveTargetScopePlan(current: pending, archive: false, savedMessages: true) == nil)
for _ in 0..<256 {
    let gate = ArchiveTargetScopeWriteGate()
    let outcomes = Atomic<[Bool]>(value: [])
    DispatchQueue.concurrentPerform(iterations: 2) { index in
        let won = index == 0 ? gate.claim() : gate.cancelBeforeBegin()
        _ = outcomes.modify { $0 + [won] }
    }
    precondition(outcomes.with { $0.filter { $0 }.count } == 1)
    precondition(!gate.claim() && !gate.cancelBeforeBegin())
}
print("Archive target exact plan:", cases, "scope combinations; 256 racing one-write/cancel gates passed")
'''
with tempfile.TemporaryDirectory(prefix="archive-target-scope-") as directory:
    path = pathlib.Path(directory) / "main.swift"
    path.write_text(atomic + fixtures + logic + tests)
    subprocess.run(["swift", str(path)], check=True)
