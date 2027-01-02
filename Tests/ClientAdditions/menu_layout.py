"""Check the real Extras entry factory and legacy routes after menu consolidation."""
import pathlib
import re
import subprocess
import sys
import tempfile
import unittest
ROOT = pathlib.Path(__file__).resolve().parents[2]
EXTRAS = 'submodules/SettingsUI/Sources/ForkExtrasController.swift'
def read(name): return (ROOT/name).read_text(encoding='utf-8')
def declaration(text, marker):
    start=text.index(marker)
    return text[start:text.index('\n}',start)+2]
class Placement(unittest.TestCase):
    def test_main_menu_has_one_fork_entry(self):
        source=read('submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift')
        self.assertEqual(source.count('interaction.openSettings(.forkExtras)'),1)
        # Appearance and Developer Mode are rows of the main menu; Extras holds feature switches only.
        self.assertEqual(source.count('interaction.openSettings(.appearance)'),1)
        self.assertEqual(source.count('interaction.openSettings(.debug)'),1)
        extras=read(EXTRAS)
        self.assertIn('makeProxySettingsController(context: context)',extras)
        for destination in ['.customization','makeDebugSettingsController(','archiveSettingsController(']:
            self.assertNotIn(destination,extras)
    def test_no_duplicate_controls(self):
        data=read('submodules/SettingsUI/Sources/Data and Storage/DataAndStorageSettingsController.swift')
        for row in ['pauseMusicOnRecording','pauseMusicOnVoiceRecording','pauseMusicOnVoicePlayback','sensitiveContent','connectionProxy']:
            self.assertNotIn('entries.append(.'+row+'(',data)
        theme=read('submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift')
        self.assertNotIn('entries.append(.useRecentEmojiInReactions(',theme)
        factory=declaration(read(EXTRAS),'private func forkExtrasControllerEntries(')
        self.assertNotIn('.brandTheme(',factory)
        self.assertNotIn('.autoFetchMtProxy(',factory)
        self.assertEqual(factory.count('settings.useRecentEmojiInReactions'),1)
    def test_legacy_links_and_search_point_at_visible_rows(self):
        data=read('submodules/SettingsUI/Sources/Data and Storage/DataAndStorageSettingsController.swift')
        for tag,item in [('pauseMusicOnRecording',2001),('pauseMusicOnVoiceRecording',2002),('pauseMusicOnVoicePlayback',2003),('sensitiveContent',147)]:
            self.assertRegex(data,r'case \.'+tag+r'\?: return forkExtrasController\([^\n]+focusItemId: '+str(item)+r'\)')
        theme=read('submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift')
        self.assertIn('focus: .messages, focusItemId: 1521',theme)
        search=read('submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift')
        for item in [2001,2002,2003,147,1521]:
            self.assertIn('focusItemId: '+str(item),search)
        self.assertIn('focus == .network && focusItemId == 142',read(EXTRAS))
    def test_music_reads_and_writes_original_store(self):
        source=read(EXTRAS)
        self.assertIn('ApplicationSpecificSharedDataKeys.mediaInputSettings',source)
        self.assertIn('?.get(MediaInputSettings.self) ?? .defaultSettings',source)
        self.assertIn('updateMediaInputSettingsInteractively(',source)
        self.assertIn('case 2002: return current.withUpdatedVoiceMusicPolicy(recording: value)',source)
        self.assertIn('case 2003: return current.withUpdatedVoiceMusicPolicy(playback: value)',source)

def swift_tests():
    source=read(EXTRAS)
    prefs=read('submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift')
    prefs=prefs[:prefs.index('/// Last opened chat-list folder.')]
    for module in ['TelegramCore','SwiftSignalKit','Postbox']:
        prefs=prefs.replace('import '+module+'\n','')
    media=declaration(read('submodules/TelegramUIPreferences/Sources/MediaInputSettings.swift'),'public struct MediaInputSettings:')
    entry=source[source.index('private enum ForkExtrasEntry:'):source.index('    func item(presentationData:',source.index('private enum ForkExtrasEntry:'))]+'}\n'
    entry=entry.replace(': ItemListNodeEntry {',': Equatable, Comparable {',1)
    factory=declaration(source,'private func forkExtrasControllerEntries(')
    focus=declaration(source,'public enum ForkExtrasControllerFocus {')
    localized=set(re.findall(r'ForkExtrasLocalizedString\.([A-Za-z_]+)',factory+focus+entry))-{'string'}
    stubs="""
import Foundation
public struct StringCodingKey: CodingKey, ExpressibleByStringLiteral {
 public var stringValue: String; public var intValue: Int? { nil }
 public init(stringValue: String) { self.stringValue=stringValue }
 public init?(intValue: Int) { return nil }
 public init(stringLiteral value: String) { self.stringValue=value }
}
public enum MessageSavingBridge { public static let defaultDeletedMark="deleted" }
enum ForkPresentationLanguage { static var prefersRussianStrings=false }
struct PresentationStrings { var Calls_TabTitle="Calls" }
typealias ItemListSectionId=Int32
class UIDevice { enum Idiom { case phone,pad }; static let current=UIDevice(); var userInterfaceIdiom=Idiom.phone }
struct BananaTabBarLayout: Equatable { let hidden: Bool; let contacts: Bool; let calls: Bool; let wide: Bool; let integratedSearch: Bool; let searchOnLeft: Bool }
enum ForkExtrasHotFlags { static func hidesTabBar(_ value: Bool,isPad: Bool) -> Bool { value && !isPad } }
enum ForkRegexMessageFilters { static func unusablePatternCount(_ patterns: [String]) -> Int { 0 } }
enum BananaSecurityStrings { static var title="Security" }
enum ForkTranslationAPIKeys { enum Service: Equatable { case deepl, yandex }; static func key(_ service: Service) -> String { "" } }
"""
    stubs+='enum ForkExtrasLocalizedString { static func string(forKey key: String) -> String { key }\n'+'\n'.join('static let '+name+'="'+name+'"' for name in sorted(localized))+'\n}\n'
    badge=declaration(read('submodules/TelegramCore/Sources/Arena/BananaIdentityBadges.swift'),'public enum BananaLocalVerificationBadge:')
    profile_settings=declaration(read('submodules/TelegramCore/Sources/GhostSettings.swift'),'public enum GhostSettings {')
    defs='\n'.join([badge,profile_settings,declaration(source,'private enum ForkExtrasDestination:'),declaration(source,'private enum ForkExtrasSection:'),focus,entry,declaration(source,'public struct ForkExtrasSearchVisibility:'),declaration(source,'public func forkExtrasSearchableRows('),*[declaration(source,'private func '+name+'(') for name in ['forkVisualLabelOptions','forkLocalVerificationOptions','forkStickerShapeOptions','forkDoubleTapSeekOptions','forkDoubleTapActionOptions','forkSendFormattingOptions','forkVideoQualityOptions','forkVoiceChangerPresetOptions','forkVoiceChangerPitchOptions','forkVoiceChangerAmountOptions','forkEqualizerGainOptions','forkIntChoiceLabel']],factory])
    tests=r"""
for russian in [false,true] {
 ForkPresentationLanguage.prefersRussianStrings=russian
 for idiom in [UIDevice.Idiom.phone,.pad] {
  UIDevice.current.userInterfaceIdiom=idiom
  for filters in [false,true] {
   var settings=ForkExtrasSettings.defaultSettings
   settings.regexMessageFiltersEnabled=filters; settings.hideTabBar=true
   for mask in 0..<8 {
    let media=MediaInputSettings(enableRaiseToSpeak: false,pauseMusicOnRecording: mask & 1 != 0,pauseMusicOnVoiceRecording: mask & 2 != 0,pauseMusicOnVoicePlayback: mask & 4 != 0)
    for category in [ForkExtrasControllerFocus.top,.appearance,.ninja,.ghost,.privacy,.chatList,.tabBar,.messages,.messagesMore,.messageSending,.messageActions,.voiceAndRound,.media,.profile,.profileMore,.network,.messageSaving,.messageFilters] {
     let entries=forkExtrasControllerEntries(settings: settings,autoFetchPublicMtProxy: false,showCallsTab: true,mediaInputSettings: media,focus: category)
     let ids=entries.map { $0.stableId }
     precondition(Set(ids).count == ids.count,"Duplicate IDs")
     for (a,b) in zip(entries,entries.dropFirst()) { precondition(a < b,"Incorrect stable order: \(category): \(a.stableId)/\(b.stableId)") }
     if category != .top {
      let titled=entries.compactMap { $0.searchTitle() }
      precondition(!titled.isEmpty && !titled.contains(""),"No searchable titles: \(category)")
      if category == .tabBar { precondition(titled.contains(ForkPresentationLanguage.prefersRussianStrings ? "Вкладка «Звонки»" : "Calls Tab")) }
     }
     if category == .top {
      // Preserve every existing row; add the presentation-only switch and Focus Queue.
      precondition(ids == [2701,1998,1540,3,7,23,2100,1997,2,1,1995,1999,2702,4,0,8,5,2380])
      let simple = forkExtrasControllerEntries(settings: settings,autoFetchPublicMtProxy: false,showCallsTab: true,mediaInputSettings: media,focus: .top,simpleMode: true)
      precondition(simple.map { $0.stableId } == [2701,1998,1540,3,1997,2,1995,1999,2702,4,8,5,2380])
     }
     if category == .media {
      var values: [Int32:Bool]=[:]
      for entry in entries { if case let .musicPolicy(id,_,value)=entry { values[id]=value } }
      precondition(values == [2001:media.pauseMusicOnRecording,2002:media.pauseMusicOnVoiceRecording,2003:media.pauseMusicOnVoicePlayback])
     }
     if category == .messages { precondition(ids.contains(1521) && ids.contains(85) && !ids.contains(63) && ids.contains(2200) && ids.contains(2201)) }
     if category == .messageSending { precondition(ids.contains(1850) && ids.contains(81) && ids.contains(98)) }
     if category == .voiceAndRound { precondition(ids.contains(1559) && ids.contains(1612) && !ids.contains(2110) && !ids.contains(2448)) }
     if category == .media { precondition(ids.contains(2202) && !ids.contains(2110)) }
     if category == .messageActions { precondition(ids.contains(1802) && ids.contains(92) && ids.contains(1911)) }
     if category == .tabBar { precondition(ids.contains(63) == (idiom == .phone) && ids.contains(1507)) }
     if category == .profile { precondition(ids.contains(55) && ids.contains(2044) && !ids.contains(140) && !ids.contains(1500)) }
     if category == .profileMore { precondition(ids.contains(140) && ids.contains(1500) && ids.contains(1740)) }
     if category == .messagesMore { precondition(ids.contains(1940) && ids.contains(1721) && ids.contains(1607) && !ids.contains(2200)) }
     if category == .chatList { precondition(ids.contains(50) && ids.contains(59) && ids.contains(1499)) }
     // A regrouped row appears on exactly the screen that owns it.
     for id in ids { if let owner=ForkExtrasEntry.regroupedOwner(of: id) { precondition(owner == category.resolvedCategory,"\(id) shown on \(category), owned by \(owner)") } }
     if category == .network { precondition(ids.contains(138) && ids.contains(2501)); precondition(!ids.contains(142) && !ids.contains(140) && ids.contains(146)) }
     if category == .privacy { precondition(!ids.contains(44) && !ids.contains(36)) }
    }
   }
  }
 }
}
// Ads, the proxy sponsor, tracking parameters and statistics are fixed defaults: no screen offers a switch for them.
for russian in [false, true] {
 ForkPresentationLanguage.prefersRussianStrings = russian
 for focus in [ForkExtrasControllerFocus.privacy, .network, .messageFilters] {
  let ids = forkExtrasControllerEntries(settings: ForkExtrasSettings.defaultSettings, autoFetchPublicMtProxy: false, showCallsTab: true, mediaInputSettings: MediaInputSettings(enableRaiseToSpeak: false, pauseMusicOnRecording: true), focus: focus).map { $0.stableId }
  for removed in [Int32(130), 131, 1530, 2030, 2031, 2105] { precondition(!ids.contains(removed), "\(removed) is a fixed default and has no row") }
 }
}
ForkPresentationLanguage.prefersRussianStrings=false
for (accountId, value, label) in [(Int64(101), Int32(1), "SCAM"), (Int64(202), Int32(4), "BOT"), (Int64(303), Int32(0), "None")] {
 var settings=ForkExtrasSettings.defaultSettings
 settings.visualLabels=[101:1,202:4]
 let entries=forkExtrasControllerEntries(settings: settings,autoFetchPublicMtProxy: false,showCallsTab: true,mediaInputSettings: MediaInputSettings(enableRaiseToSpeak: false,pauseMusicOnRecording: true),focus: .profile,accountPeerId: accountId)
 var found=false
 for entry in entries {
  if case let .intChoice(id,_,text)=entry, id == 1981 { precondition(text == label); found=true }
 }
 precondition(found)
 precondition((settings.visualLabels[accountId] ?? 0) == value)
}
for russian in [false,true] {
 ForkPresentationLanguage.prefersRussianStrings=russian
 for isPad in [false,true] {
  var settings=ForkExtrasSettings.defaultSettings
  func searchableIDs(_ current: ForkExtrasSettings) -> Set<Int32> {
   let rows = forkExtrasSearchableRows(visibility: ForkExtrasSearchVisibility(settings: current), isPad: isPad)
   precondition(rows.allSatisfy { !$0.title.isEmpty })
   precondition(Set(rows.map { $0.id }).count == rows.count)
   return Set(rows.map { $0.id })
  }
  let baseline=searchableIDs(settings)
  precondition(baseline.contains(63) == !isPad)
  precondition(baseline.contains(1716) && baseline.contains(2703))
  precondition(baseline.isDisjoint(with: Set<Int32>([135,136,2300,2301,2442,2443,2444,2445,2452,2462,2463,2464,2465,2466,2467])))
  settings.voiceChangerInCallsEnabled=true
  precondition(searchableIDs(settings).subtracting(baseline) == Set<Int32>([2442]))
  settings.voiceChangerPreset=5
  settings.equalizerEnabled=true
  settings.regexMessageFiltersEnabled=true
  let enabled=searchableIDs(settings)
  precondition(enabled.subtracting(baseline)==Set<Int32>([135,2442,2443,2444,2445,2462,2463,2464,2465,2466,2467]))
  let visibility=ForkExtrasSearchVisibility(settings: settings)
  settings.regexMessageFilterPatterns=["sensitive-synthetic-pattern"]
  settings.translationBackend = .deepl
  settings.translationFallback = true
  precondition(ForkExtrasSearchVisibility(settings: settings)==visibility)
  precondition(searchableIDs(settings)==enabled)
  settings.voiceChangerInCallsEnabled=false
  settings.equalizerEnabled=false
  settings.regexMessageFiltersEnabled=false
  let disabled=ForkExtrasSearchVisibility(settings: settings)
  precondition(searchableIDs(settings)==baseline)
  precondition(disabled.visibleTarget(for:2444,isPad:isPad)==2441)
  precondition(disabled.visibleTarget(for:2465,isPad:isPad)==2461)
  precondition(disabled.visibleTarget(for:2467,isPad:isPad)==2461)
  precondition(disabled.visibleTarget(for:135,isPad:isPad)==134)
 }
}
print("Actual Extras factory: 576 preference/device/language combinations, unique ordered IDs, destinations, persisted audio values and conditional search visibility passed")
"""
    with tempfile.TemporaryDirectory(prefix='banana-menus-') as temp:
        path=pathlib.Path(temp)/'main.swift';path.write_text(stubs+prefs+'\n'+media+'\n'+read('submodules/TelegramUIPreferences/Sources/BananaSimpleMode.swift')+'\n'+defs+'\n'+tests,encoding='utf-8')
        subprocess.run(['swift','-swift-version','5',str(path)],check=True,timeout=120)
        for name in [EXTRAS,'submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift','submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift','submodules/SettingsUI/Sources/Data and Storage/DataAndStorageSettingsController.swift','submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift']:
            subprocess.run(['swiftc','-frontend','-parse',str(ROOT/name)],check=True,timeout=120)
if __name__ == '__main__':
    result=unittest.TextTestRunner().run(unittest.defaultTestLoader.loadTestsFromTestCase(Placement))
    if not result.wasSuccessful(): sys.exit(1)
    if '--structural-only' not in sys.argv: swift_tests()
