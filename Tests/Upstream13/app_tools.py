"""App-level tools: settings backup, GitHub update check, reset on next launch (Settings.bundle), data center latency
on Connection Check and Enhanced Power Saving. Source-text checks; the Swift is verified by the full Bazel build."""
import pathlib
import plistlib
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SETTINGS = 'submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift'
POWER = 'submodules/TelegramUIPreferences/Sources/ForkEnhancedPowerSaving.swift'
RESET = 'submodules/TelegramUIPreferences/Sources/ForkLocalDataReset.swift'
EXTRAS = 'submodules/SettingsUI/Sources/ForkExtrasController.swift'
ABOUT = 'submodules/SettingsUI/Sources/BananaAboutController.swift'
BACKUP = 'submodules/SettingsUI/Sources/BananaSettingsBackup.swift'
UPDATES = 'submodules/SettingsUI/Sources/BananaUpdateCheck.swift'
STATUS = 'submodules/SettingsUI/Sources/Data and Storage/ProxyConnectionStatusController.swift'
APP_DELEGATE = 'submodules/TelegramUI/Sources/AppDelegate.swift'
ITEM_VIEW = 'submodules/TelegramUI/Components/Chat/ChatMessageItemView/Sources/ChatMessageItemView.swift'
BUNDLE = 'Telegram/Telegram-iOS/Settings.bundle'

FIELDS = [
    ('updateCheckIncludesPrereleases', 'Bool', 'true'),
    ('updateCheckAutomatically', 'Bool', 'false'),
    ('enhancedPowerSaving', 'Bool', 'false'),
]


def read(name):
    return (ROOT / name).read_text(encoding='utf-8')


class Settings(unittest.TestCase):
    def test_fields_are_declared_defaulted_decoded_and_encoded(self):
        source = read(SETTINGS)
        for name, kind, default in FIELDS:
            with self.subTest(name=name):
                self.assertIn('    public var %s: %s\n' % (name, kind), source)
                self.assertIn('        self.%s = %s\n' % (name, default), source)
                self.assertIn('self.%s = try container.decodeIfPresent(%s.self, forKey: "%s") ?? %s' % (name, kind, name, default), source)
                self.assertIn('try container.encode(self.%s, forKey: "%s")' % (name, name), source)

    def test_snapshot_round_trips_and_a_bad_one_costs_nothing_else(self):
        source = read(SETTINGS)
        self.assertIn('    public var enhancedPowerSavingSnapshot: ForkPowerSavingSnapshot?\n', source)
        self.assertIn('        self.enhancedPowerSavingSnapshot = nil\n', source)
        self.assertIn('self.enhancedPowerSavingSnapshot = try? container.decodeIfPresent(ForkPowerSavingSnapshot.self, forKey: "enhancedPowerSavingSnapshot")', source)
        self.assertIn('try container.encodeIfPresent(self.enhancedPowerSavingSnapshot, forKey: "enhancedPowerSavingSnapshot")', source)


class EnhancedPowerSaving(unittest.TestCase):
    def test_on_saves_then_turns_off_and_off_restores_in_one_transaction(self):
        source = read(POWER)
        body = source[source.index('public func setForkEnhancedPowerSaving('):]
        on = body[body.index('        if enabled {'):body.index('        } else {')]
        off = body[body.index('        } else {'):body.index('        transaction.updateSharedData(')]
        # The snapshot is taken before anything is changed.
        self.assertLess(on.index('extras.enhancedPowerSavingSnapshot = ForkPowerSavingSnapshot('), on.index('media.energyUsageSettings.loopStickers = false'))
        for name in ['autoplayVideo', 'autoplayGif', 'loopStickers', 'loopEmoji', 'fullTranslucency']:
            self.assertIn('media.energyUsageSettings.%s = false' % name, on)
            self.assertIn('media.energyUsageSettings.%s = snapshot.%s' % (name, name), off)
        for name in ['snowEnabled', 'avatarGlowEnabled', 'reactionGlowEnabled']:
            self.assertIn('extras.%s = false' % name, on)
            self.assertIn('extras.%s = snapshot.%s' % (name, name), off)
        self.assertIn('theme.reduceMotion = true', on)
        self.assertIn('theme.reduceMotion = snapshot.reduceMotion', off)
        self.assertIn('extras.enhancedPowerSavingSnapshot = nil', off)
        # Turning it on twice must not overwrite the saved values with the reduced ones.
        self.assertIn('if extras.enhancedPowerSaving {\n                return\n            }', on)
        # The battery threshold is the user's: never part of the snapshot.
        self.assertNotIn('activationThreshold', body)
        for key in ['forkExtrasSettings', 'automaticMediaDownloadSettings', 'presentationThemeSettings']:
            self.assertIn('transaction.updateSharedData(ApplicationSpecificSharedDataKeys.%s' % key, body)

    def test_switch_lives_on_media_and_goes_through_the_setter(self):
        source = read(EXTRAS)
        self.assertIn('.appearanceToggle(2381, russian ? "Усиленное энергосбережение" : "Enhanced Power Saving", settings.enhancedPowerSaving, \\.enhancedPowerSaving)', source)
        media = re.search(r'\(\.media, \[(.*?)\]\),\n', source, re.S).group(1)
        self.assertIn('[2381, 2382]', media)
        self.assertIn('if keyPath == \\ForkExtrasSettings.enhancedPowerSaving {\n                updateDisposable.set(setForkEnhancedPowerSaving(accountManager: context.sharedContext.accountManager, enabled: value).start())\n                return\n            }', source)

    def test_message_effects_only_play_when_tapped(self):
        source = read(ITEM_VIEW)
        self.assertIn('if !force, let item = self.item, item.context.sharedContext.immediateForkExtrasSettings.enhancedPowerSaving {\n            return\n        }', source)
        self.assertIn('"//submodules/TelegramUIPreferences",', read('submodules/TelegramUI/Components/Chat/ChatMessageItemView/BUILD'))


class Backup(unittest.TestCase):
    def test_secrets_and_device_bound_values_never_travel(self):
        source = read(BACKUP)
        for key in ['localVerificationBadges', 'localVerificationBadgesIds', 'localVerificationBadgesValues', 'duressPasscodeAction', 'duressLogOutAccountIds', 'enhancedPowerSaving', 'enhancedPowerSavingSnapshot', 'sessionKeychainBackup']:
            self.assertIn('"%s",' % key, source)
        self.assertIn('lowercased.contains("apikey") || lowercased.contains("token") || lowercased.contains("password")', source)
        # Excluded both when writing and when reading.
        self.assertIn('for key in object.keys where isExcluded(key)', source)
        self.assertIn('return values.filter { !isExcluded($0.key) }', source)

    def test_nothing_that_looks_secret_is_exported(self):
        # A key, a token or a password added to the settings later is caught by name; the switches named so are plain settings.
        excluded = {'localVerificationBadges', 'localVerificationBadgesIds', 'localVerificationBadgesValues', 'duressPasscodeAction', 'duressLogOutAccountIds', 'enhancedPowerSaving', 'enhancedPowerSavingSnapshot', 'sessionKeychainBackup'}
        for key in set(re.findall(r'forKey: "(\w+)"', read(SETTINGS))):
            lower = key.lower()
            if key in ('allowSecretScreenshots', 'sendWithReturnKey') or not any(word in lower for word in ['key', 'secret', 'token', 'password']):
                continue
            with self.subTest(key=key):
                self.assertTrue(key in excluded or 'apikey' in lower or 'token' in lower or 'password' in lower, key)

    def test_header_and_tolerant_import(self):
        source = read(BACKUP)
        for key in ['"app": appName', '"version":', '"build":', '"exportedAt":', '"settings": object']:
            self.assertIn(key, source)
        self.assertIn('known.contains(key) && !isExcluded(key) && (includingProtective || !isProtective(key))', source)
        self.assertLess(source.index('if let updated = settings(from: merged)'), source.index('var candidate = object'))
        self.assertIn('options: [.prettyPrinted, .sortedKeys]', source)

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift toolchain required')
    def test_local_appearance_backup_canonical_and_explicit(self):
        # Compile the actual backup implementation with a minimal Codable model mirroring the production
        # setting's old alias/new canonical serialization. The full model is additionally covered by XCTest.
        settings = read(SETTINGS)
        self.assertIn('self.disableCustomBackgrounds = try container.decodeIfPresent(Bool.self, forKey: "localChatAppearanceV1") ?? true', settings)
        self.assertIn('try container.encode(self.disableCustomBackgrounds, forKey: "disableCustomBackgrounds")', settings)
        self.assertIn('try container.encode(self.disableCustomBackgrounds, forKey: "localChatAppearanceV1")', settings)
        with tempfile.TemporaryDirectory() as work:
            path = pathlib.Path(work)
            (path / 'Backup.swift').write_text(read(BACKUP).replace('import TelegramUIPreferences\n', ''), encoding='utf-8')
            (path / 'main.swift').write_text(r'''import Foundation
struct ForkExtrasSettings: Codable {
    static var decodeCount = 0
    var disableCustomBackgrounds: Bool = true
    var updateCheckAutomatically: Bool = false
    enum CodingKeys: String, CodingKey {
        case disableCustomBackgrounds, localChatAppearanceV1, updateCheckAutomatically
    }
    init() {}
    init(from decoder: Decoder) throws {
        Self.decodeCount += 1
        let container = try decoder.container(keyedBy: CodingKeys.self)
        disableCustomBackgrounds = try container.decodeIfPresent(Bool.self, forKey: .localChatAppearanceV1) ?? true
        updateCheckAutomatically = try container.decodeIfPresent(Bool.self, forKey: .updateCheckAutomatically) ?? false
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(disableCustomBackgrounds, forKey: .disableCustomBackgrounds)
        try container.encode(disableCustomBackgrounds, forKey: .localChatAppearanceV1)
        try container.encode(updateCheckAutomatically, forKey: .updateCheckAutomatically)
    }
}
let current = ForkExtrasSettings()
let old = BananaSettingsBackup.apply(["disableCustomBackgrounds": false], to: current)
precondition(old.disableCustomBackgrounds)
let values: [String: Any] = ["disableCustomBackgrounds": true, "localChatAppearanceV1": false, "updateCheckAutomatically": true]
ForkExtrasSettings.decodeCount = 0
let preview = BananaSettingsBackup.apply(values, to: current)
precondition(ForkExtrasSettings.decodeCount == 1, "Valid backups should need only one decode")
precondition(!preview.disableCustomBackgrounds && preview.updateCheckAutomatically)
precondition(BananaSettingsBackup.changeCount(from: current, to: preview) == 2)
precondition(BananaSettingsBackup.protectiveChangeCount(from: current, to: preview) == 1)
let ordinary = BananaSettingsBackup.apply(values, to: current, includingProtective: false)
precondition(ordinary.disableCustomBackgrounds && ordinary.updateCheckAutomatically)
let malformed = BananaSettingsBackup.apply(["updateCheckAutomatically": "invalid", "localChatAppearanceV1": false], to: current)
precondition(!malformed.disableCustomBackgrounds && !malformed.updateCheckAutomatically)
let confirmed = BananaSettingsBackup.valuesForConfirmedPreview(values, from: current, to: preview)
precondition(!BananaSettingsBackup.apply(confirmed, to: current).disableCustomBackgrounds)
let data = BananaSettingsBackup.exportData(preview)!
let file = try JSONSerialization.jsonObject(with: data) as! [String: Any]
let encoded = file["settings"] as! [String: Any]
precondition(encoded["disableCustomBackgrounds"] == nil)
precondition(encoded["localChatAppearanceV1"] as? Bool == false)
let imported = BananaSettingsBackup.importedValues(from: data)!
precondition(!BananaSettingsBackup.apply(imported, to: current).disableCustomBackgrounds)
print("Canonical appearance, explicit opt-in, export and round trip passed")
''', encoding='utf-8')
            subprocess.run(['swiftc', str(path / 'Backup.swift'), str(path / 'main.swift'), '-o', str(path / 'check')], check=True)
            subprocess.run([str(path / 'check')], check=True)

    def test_import_previews_and_applies_through_the_shared_settings(self):
        source = read(ABOUT)
        self.assertIn('BananaAboutStrings.changeCount(count)', source)
        self.assertRegex(source, re.escape('updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in') + r'\s+' + re.escape('return BananaSettingsBackup.apply(values, to: current, includingProtective: includingProtective)'))
        # A file that changes protective switches says so, and keeping them is the default action.
        self.assertIn('BananaSettingsBackup.valuesForConfirmedPreview(values, from: current, to: $0)', source)
        self.assertIn('guard let values = confirmedValues else', source)
        zero, consent = source.split('if protectiveCount == 0 {', 1)[1].split('// The protective switches change only when', 1)
        self.assertIn('importValues(includingProtective: false)', zero)
        self.assertNotIn('importValues(includingProtective: true)', zero)
        self.assertRegex(consent, r'BananaAboutStrings\.importAll, action: \{\s+importValues\(includingProtective: true\)')
        self.assertRegex(source, re.escape('TextAlertAction(type: .defaultAction, title: BananaAboutStrings.importWithoutProtective, action: {') + r'\s+' + re.escape('importValues(includingProtective: false)'))
        self.assertIn('forkExtrasPresentNativeController(activity, context: context)', source)


    def test_backup_io_stays_off_main_and_picker_cancel_is_quiet(self):
        source = read(ABOUT)
        load = source.split('func confirmImport(_ url: URL, ticket: UUID)', 1)[1].split('let arguments =', 1)[0]
        self.assertLess(load.index('DispatchQueue.global(qos: .userInitiated).async'), load.index('data = try BananaSettingsBackupIO.read(url)'))
        self.assertIn('backupOwner.perform(ticket) { presentText(tooLarge ? BananaAboutStrings.importTooLarge : BananaAboutStrings.importReadFailed) }', load)
        export = source.split('        exportSettings: {', 1)[1].split('        importSettings: {', 1)[0]
        self.assertLess(export.index('DispatchQueue.global(qos: .userInitiated).async'), export.index('BananaSettingsBackup.exportData(snapshot)'))
        self.assertIn('DispatchQueue.main.async { backupOwner.perform(ticket) { presentShareImpl?(file) } }', export)
        picker = source.split('        importSettings: {', 1)[1].split('        updateResetCache:', 1)[0]
        self.assertIn('backupOwner.pickerReturned(ticket, action: nil)', picker)
        self.assertIn('backupOwner.pickerReturned(ticket) { confirmImport(url, ticket: ticket) }', picker)
        self.assertIn('map { $0.primary === context }', source)
        self.assertIn('navigation.topViewController === controller', source)
        self.assertIn('controller.didDisappear = { _ in backupOwner.disappeared() }', source)
        self.assertIn('backupOwner.perform(ticket) { presentText(BananaAboutStrings.imported) }', source)
        self.assertNotIn('Data(contentsOf:', picker)
        share = source.split('presentShareImpl = { [weak controller]', 1)[1]
        self.assertIn('controller.view.window != nil', share)
        self.assertIn('activityItems: [file.url]', share)
        self.assertIn('activity.completionWithItemsHandler = { _, _, _, _ in file.discard() }', share)

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift toolchain required')
    def test_concurrent_shares_do_not_overwrite_or_remove_each_other(self):
        with tempfile.TemporaryDirectory() as work:
            directory = pathlib.Path(work)
            harness = directory / 'main.swift'
            harness.write_text(r'''import Foundation
let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let date = Date(timeIntervalSince1970: 1_700_000_000)
let bytesA = Data([1, 2]), bytesB = Data([3, 4])
let first = try BananaSettingsShareFile.create(data: bytesA, in: base, date: date)
let second = try BananaSettingsShareFile.create(data: bytesB, in: base, date: date)
precondition(first.url != second.url && first.url.lastPathComponent == second.url.lastPathComponent)
let a = try Data(contentsOf: first.url), b = try Data(contentsOf: second.url)
precondition(a == bytesA && b == bytesB)
first.discard()
first.discard()
precondition(!FileManager.default.fileExists(atPath: first.url.deletingLastPathComponent().path))
let stillB = try Data(contentsOf: second.url)
precondition(stillB == bytesB)
func droppedShare() throws -> URL {
    let file = try BananaSettingsShareFile.create(data: bytesA, in: base, date: date)
    return file.url.deletingLastPathComponent()
}
let dropped = try droppedShare()
precondition(!FileManager.default.fileExists(atPath: dropped.path))
second.discard()
let remaining = try FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)
precondition(remaining.isEmpty)
// The file itself stays untouched on rejection. Short reads and growth are checked against
// bytes actually received rather than trusting the initial metadata.
let input = base.appendingPathComponent("fixture.json")
try Data(repeating: 7, count: 32).write(to: input)
let exact = try BananaSettingsBackupIO.read(input, limit: 32)
precondition(exact.count == 32)
try Data(repeating: 9, count: 33).write(to: input)
do { _ = try BananaSettingsBackupIO.read(input, limit: 32); fatalError("oversized file accepted") }
catch BananaSettingsBackupIO.Failure.tooLarge {}
let untouched = try Data(contentsOf: input)
precondition(untouched.count == 33)
try FileManager.default.removeItem(at: input)
var chunks = [Data([1]), Data([2, 3]), Data([4])]
do {
    _ = try BananaSettingsBackupIO.boundedRead(limit: 3) { request in
        precondition(request > 0 && request <= 3)
        return chunks.isEmpty ? nil : chunks.removeFirst()
    }
    fatalError("growth was accepted")
} catch BananaSettingsBackupIO.Failure.tooLarge {}
try BananaSettingsBackupIO.checkSize(BananaSettingsBackupIO.maximumBytes)
do {
    _ = try BananaSettingsShareFile.create(data: Data(repeating: 1, count: BananaSettingsBackupIO.maximumBytes + 1), in: base)
    fatalError("unrestorable export emitted")
} catch BananaSettingsBackupIO.Failure.tooLarge {}
let leftovers = try FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)
precondition(leftovers.isEmpty)

// A legitimate full-screen document picker may obscure its owner. Actual dismissal,
// account changes (including away and back), cancellation, and supersession invalidate.
var state = BananaSettingsBackupOwner.ScreenState.visible
let gate = BananaSettingsBackupOwner()
gate.screenState = { state }
var hits = 0
let firstPick = gate.begin(picking: true)
state = .covered; gate.disappeared()
gate.pickerReturned(firstPick) { hits += 1 }
precondition(hits == 0)
gate.accountChanged(matches: true)
precondition(hits == 0)
state = .visible; gate.appeared()
precondition(hits == 1)
gate.perform(firstPick) { hits += 1 }
precondition(hits == 2)
let superseded = gate.begin()
let current = gate.begin()
gate.perform(superseded) { fatalError("superseded") }
gate.perform(current) { hits += 1 }
gate.accountChanged(matches: false); gate.accountChanged(matches: true)
gate.perform(current) { fatalError("stale account") }
let detached = gate.begin()
state = .detached; gate.disappeared()
state = .visible; gate.appeared()
gate.perform(detached) { fatalError("stale screen") }
let cancel = gate.begin(picking: true)
gate.pickerReturned(cancel, action: nil)
gate.perform(cancel) { fatalError("cancelled") }
precondition(hits == 3)
let popover = gate.begin(picking: true)
gate.pickerReturned(popover) { hits += 1 }
gate.perform(popover) { hits += 1 }
precondition(hits == 5)
gate.accountChanged(matches: false)
let inactive = gate.begin()
gate.accountChanged(matches: true)
gate.perform(inactive) { fatalError("operation started for an inactive account") }
let pending = gate.begin(picking: true)
state = .covered; gate.disappeared()
gate.pickerReturned(pending) { fatalError("stale deferred picker") }
gate.accountChanged(matches: false); gate.accountChanged(matches: true)
state = .visible; gate.appeared()
precondition(hits == 5)
''')
            output = directory / 'verify'
            exports = directory / 'exports'
            exports.mkdir()
            subprocess.run(['swiftc', str(ROOT / 'submodules/SettingsUI/Sources/BananaSettingsShareFile.swift'), str(harness), '-o', str(output)], check=True)
            subprocess.run([str(output), str(exports)], check=True)


class DiagnosticPrivacy(unittest.TestCase):
    def test_skip_duplicate_without_message_or_channel_in_logs(self):
        source = read("submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter+Channels.swift")
        duplicate = source.split("mutating func applyNewChannelMessage", 1)[1].split("} else if previousState.pts", 1)[0]
        self.assertNotIn("Logger.shared.log", duplicate)
        self.assertNotIn("?.title", source)
        self.assertNotIn("peer.debugDisplayTitle", read("submodules/TelegramCore/Sources/State/Sync/SyncSnapshot.swift"))

    def test_chat_lifecycle_does_not_dump_subject_or_lock_details(self):
        chat = read("submodules/TelegramUI/Sources/ChatControllerNode.swift")
        for action in ("opened", "closed"):
            self.assertIn('Logger.shared.log("Chat", "' + action + r' live=\(liveCount)")', chat)
        lock = read("submodules/ChatListUI/Sources/ArchiveLockHelpers.swift")
        for line in lock.splitlines():
            if 'Logger.shared.log("ArchiveLock"' in line:
                self.assertNotIn("ArchivePasswordKeychain.", line)
                self.assertNotIn(r"\(peerId)", line)


class Updates(unittest.TestCase):
    def test_build_number_comes_from_the_tag_and_cfbundleversion(self):
        source = read(UPDATES)
        self.assertIn('https://api.github.com/repos/decoder-dev/Telegram-iOS/releases', source)
        self.assertIn('Bundle.main.infoDictionary?["CFBundleVersion"]', source)
        self.assertIn('return tag.split(separator: "-").reversed().compactMap({ Int($0) }).first', source)
        self.assertIn('if !includePrereleases && release["prerelease"] as? Bool == true', source)
        self.assertIn('"SHA256SUMS.txt"', source)
        self.assertIn('URLSessionConfiguration.ephemeral', source)
        self.assertIn('"User-Agent": "BananaGram"', source)
        # The workflow still tags releases with the build number CFBundleVersion gets.
        workflow = read('.github/workflows/build.yml')
        self.assertIn('TAG="v${APP_VERSION}-${BUILD_NUMBER}-pre"', workflow)
        self.assertIn('--buildNumber="$BUILD_NUMBER"', workflow)
        self.assertIn('sha256sum "$IPA_NAME" > SHA256SUMS.txt', workflow)

    @unittest.skipUnless(shutil.which("swiftc"), "Swift toolchain required")
    def test_release_checksum_formats(self):
        code = read(UPDATES)
        helpers = code[code.index("private func bananaChecksumAsset"):code.index("/// The newest published release")]
        program = r"""
let ipa = "BananaGram-13.1.2-4715-sideload.ipa"
let digest = "d0ba5f160c54500cfc1a637bbd8d195461a78d34b0e105f8bdb5c5f9a8085717"
for name in ["BananaGram-13.1.2-4715-sideload.sha256", ipa + ".sha256", "SHA256SUMS.txt"] {
    let assets = [["name": ipa], ["name": name, "browser_download_url": "https://example.com/" + name]]
    precondition(bananaChecksumAsset(assets: assets)?.url.lastPathComponent == name)
    precondition(bananaChecksumAsset(assets: assets + [["name": "other.ipa"]]) == nil)
}
for prefix in ["  ./", "  ", " *"] {
    precondition(bananaIpaSha256(sums: digest.uppercased() + prefix + ipa + "\r\n", ipa: ipa) == digest)
}
precondition(bananaIpaSha256(sums: digest + "  other.ipa", ipa: ipa) == nil)
precondition(bananaIpaSha256(sums: String(repeating: "z", count: 64) + "  " + ipa, ipa: ipa) == nil)
"""
        with tempfile.TemporaryDirectory() as folder:
            path = pathlib.Path(folder) / "main.swift"
            path.write_text("import Foundation\n" + helpers + program, encoding="utf8")
            binary = path.with_suffix(".exe")
            subprocess.run(["swiftc", str(path), "-o", str(binary)], check=True)
            subprocess.run([str(binary)], check=True)

    def test_tag_parsing(self):
        def build(tag):
            for part in reversed(tag.split('-')):
                if part.isdigit():
                    return int(part)
            return None
        self.assertEqual(build('v13.1.2-4511-pre'), 4511)
        self.assertEqual(build('v13.1.2-4511'), 4511)
        self.assertIsNone(build('v13.1.2'))

    def test_automatic_check_is_daily_and_off_by_default(self):
        source = read(UPDATES)
        self.assertIn('guard settings.updateCheckAutomatically else', source)
        self.assertIn('now < lastCheck + 24.0 * 60.0 * 60.0', source)
        self.assertIn('bananaCheckForUpdatesAutomatically(sharedContext: sharedApplicationContext.sharedContext)', read(APP_DELEGATE))

    def test_about_is_reachable_from_the_hub(self):
        source = read(EXTRAS)
        self.assertIn('.destination(2380, ForkPresentationLanguage.prefersRussianStrings ? "О BananaGram" : "About BananaGram", .about)', source)
        self.assertIn('case .about: pushControllerImpl?(bananaAboutController(context: context))', source)
        about = read(ABOUT)
        ids = [int(value) for value in re.findall(r'case \.\w+: return (\d+)', about)]
        self.assertTrue(ids and all(2380 <= value <= 2419 for value in ids))
        self.assertEqual(ids, sorted(ids))


class LocalDataReset(unittest.TestCase):
    def test_settings_bundle_switches_match_the_launch_keys(self):
        plist = plistlib.loads((ROOT / BUNDLE / 'Root.plist').read_bytes())
        keys = [item.get('Key') for item in plist['PreferenceSpecifiers'] if item['Type'] == 'PSToggleSwitchSpecifier']
        self.assertEqual(keys, ['BananaResetCacheOnNextLaunch', 'BananaResetDatabaseOnNextLaunch'])
        source = read(RESET)
        self.assertIn('public static let resetCacheKey = "BananaResetCacheOnNextLaunch"', source)
        self.assertIn('public static let resetDatabaseKey = "BananaResetDatabaseOnNextLaunch"', source)
        for language in ['en', 'ru']:
            strings = (ROOT / BUNDLE / ('%s.lproj' % language) / 'Root.strings').read_text(encoding='utf-8')
            for item in plist['PreferenceSpecifiers']:
                self.assertIn('"%s" =' % item['Title'], strings)

    def test_bundle_is_part_of_the_app(self):
        build = read('Telegram/BUILD')
        self.assertIn('bundle_imports = glob(["Telegram-iOS/Settings.bundle/**"]),', build)
        self.assertIn('settings_bundle = ":SettingsBundle",', build)
        self.assertIn('"apple_bundle_import",', build)

    def test_flags_are_cleared_first_and_only_cache_and_db_go(self):
        source = read(RESET)
        body = source[source.index('public static func performIfRequested('):]
        self.assertLess(body.index('self.isDatabaseResetRequested = false'), body.index('removeItem'))
        removed = re.findall(r'removeItem\(atPath: postboxPath \+ "(/\w+)"\)', body)
        self.assertEqual(sorted(removed), ['/db', '/media'])
        self.assertIn('if resetDatabase && record.hasKeys {', body)
        self.assertNotIn('accounts-metadata"', body)

    def test_reset_runs_before_any_postbox_opens(self):
        source = read(APP_DELEGATE)
        reset = source.index('ForkLocalDataReset.performIfRequested(accountManager: accountManager, rootPath: rootPath)')
        self.assertLess(source.index('let accountManager: AccountManager<TelegramAccountManagerTypes> = setupAccountManager('), reset)
        self.assertLess(reset, source.index('let sharedContext = SharedAccountContextImpl('))


class DatacenterLatency(unittest.TestCase):
    def test_connection_check_pings_each_datacenter_with_mtproto(self):
        source = read(STATUS)
        self.assertIn('MTProxyConnectivity.pingProxy(with: network.context, datacenterId: datacenterId, settings: network.context.apiEnvironment.socksProxySettings)', source)
        self.assertIn('let ids = network.context.isTestingEnvironment ? [1, 2, 3] : [1, 2, 3, 4, 5]', source)
        self.assertIn('if case .web = proxySettings.effectiveActiveServer?.connection {', source)
        self.assertIn('network: context.account.network))', read(EXTRAS))
        self.assertIn('connectionStatus: network.connectionStatus, network: network))', read('submodules/SettingsUI/Sources/Data and Storage/ProxyListSettingsController.swift'))


if __name__ == '__main__':
    unittest.main()
