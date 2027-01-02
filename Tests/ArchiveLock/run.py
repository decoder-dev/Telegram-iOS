"""Compile the production session state machine in isolation from the iOS app."""
import pathlib
import subprocess
import sys
import tempfile
import json

root = pathlib.Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift').read_text()
session = source[source.index('public enum ArchiveFolderPresentation'):source.index('public func updateChatArchiveSettings')]
settings = source[source.index('public struct ArchivePendingCredential'):source.index('public enum ArchiveFolderPresentation')]
coding_key = (root / 'submodules/TelegramCore/Sources/TelegramEngine/Utils/StringCodingKey.swift').read_text()
# The background relock in the session also closes the hidden accounts, so their session is compiled with it.
hidden_source = (root / 'submodules/TelegramUIPreferences/Sources/HiddenAccountsSession.swift').read_text()
hidden = hidden_source[hidden_source.index('/// Which accounts are hidden, and by whom'):]
with tempfile.TemporaryDirectory(prefix='archive-session-') as directory:
    package = pathlib.Path(directory)
    tests = package / 'Tests/ArchiveSessionTests'
    tests.mkdir(parents=True)
    dependency = json.dumps(str(root / 'submodules/SSignalKit'))
    (package / 'Package.swift').write_text('''// swift-tools-version:5.5
import PackageDescription
let package = Package(name: "ArchiveSessionTests", platforms: [.macOS(.v10_15)], dependencies: [.package(path: PATH)], targets: [.testTarget(name: "ArchiveSessionTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")])])
'''.replace('PATH', dependency))
    (tests / 'Session.swift').write_text('''import Foundation
import SwiftSignalKit
public enum EnginePeer {
    public struct Id: Hashable {
        let value: Int64
        public init(_ value: Int64) { self.value = value }
        public func toInt64() -> Int64 { value }
    }
}
''' + session + settings + hidden + coding_key + '''
// The session fixture has no Postbox or Darwin notify service. Record
// requests to the production boundary's external invalidation seam; do not
// claim cross-process revocation is exercised by this state-machine harness.
enum SharePresentationBoundary {
    static private(set) var invalidationCount = 0
    static func invalidate() { invalidationCount += 1 }
}
// Hashing is outside this settings serialization test; legacy-hash fixtures bypass this stub.
func archivePasswordHash(_ value: String) -> String { value }
// The duress reveal block is kept in the Keychain beside the duress passcode; here it is kept in memory.
enum DuressPasscodeKeychain { static var storedRevealBlocked = false; static func isRevealBlocked() -> Bool { storedRevealBlocked }; static func setRevealBlocked(_ value: Bool) { storedRevealBlocked = value } }
''')
    (tests / 'SessionTests.swift').write_text((root / 'Tests/ArchiveLock/SessionTests.swift').read_text())
    (tests / 'SettingsTests.swift').write_text((root / 'Tests/ArchiveLock/SettingsTests.swift').read_text())
    (tests / 'HiddenAccountsTests.swift').write_text((root / 'Tests/ArchiveLock/HiddenAccountsTests.swift').read_text())
    # Compile the real row source resolver with only the node/account types stubbed.
    row = (root / 'submodules/ChatListUI/Sources/Node/ChatListItem.swift').read_text()
    start = row.index('    public static func currentPreviewItem(')
    end = row.index('\n    }', start) + len('\n    }')
    fixture = (root / 'Tests/ArchiveLock/RowPreviewSourceTests.swift').read_text()
    assert fixture.count('    // INSERT_PRODUCTION_RESOLVER') == 1
    (tests / 'RowPreviewSourceTests.swift').write_text(fixture.replace('    // INSERT_PRODUCTION_RESOLVER', row[start:end]))
    subprocess.run(['swift', 'test', '--package-path', directory], check=True)

# Do not substitute the fixture for the production session/row tests above.
subprocess.run([sys.executable, str(root / 'Tests/ArchiveLock/candidate_lists.py')], check=True)
subprocess.run([sys.executable, str(root / 'Tests/ArchiveLock/phone_import.py')], check=True)

# The real invitation writer is tested with a held storage transaction and no actual sends.
subprocess.run([sys.executable, str(root / 'Tests/ArchiveLock/call_effects.py')], check=True)
subprocess.run([sys.executable, str(root / 'Tests/ArchiveLock/contact_parent_chrome.py')], check=True)
subprocess.run([sys.executable, str(root / 'Tests/ArchiveLock/picker_parent_privacy.py')], check=True)
subprocess.run([sys.executable, str(root / 'Tests/ArchiveLock/contact_selection_handoff.py')], check=True)
subprocess.run([sys.executable, str(root / 'Tests/ArchiveLock/contact_hydrated_vcard.py')], check=True)

# Scoped native contact and checkout terminal tests use synthetic storage and transport.
subprocess.run([sys.executable, str(root / 'Tests/ArchiveLock/selected_contact_consumers.py')], check=True)
subprocess.run([sys.executable, str(root / 'Tests/ArchiveLock/selected_contact_terminal.py')], check=True)
