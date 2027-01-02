"""Compile extracted production policies; structural checks also run on Windows."""
import pathlib
import re
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def declaration(path, marker):
    text = read(path)
    start = text.index(marker)
    return text[start:text.index("\n}", start) + 2]


class WiringTests(unittest.TestCase):
    def test_russian_interface_matches_catalogue(self):
        source = read("submodules/TelegramPresentationData/Sources/PresentationData.swift")
        pairs = re.findall(r'^    "([^"]+)": "([^"]+)",', source.split("private let russianInterfaceFallback:", 1)[1].split("\n]", 1)[0], re.M)
        english = dict(re.findall(r'^"([^"]+)" = "(.*)";', read("Telegram/Telegram-iOS/en.lproj/Localizable.strings"), re.M))
        self.assertEqual(len(pairs), len(dict(pairs)))
        for key, translation in pairs:
            self.assertIn(key, english)
            placeholders = r"%(?:\d+\$)?\S"
            self.assertCountEqual(re.findall(placeholders, translation), re.findall(placeholders, english[key]), key)
        self.assertEqual(dict(pairs)["Date.ChatDateHeaderYear"], "%2$@ %1$@ %3$@")
        self.assertEqual({key for key, _ in pairs if key.startswith("ChatList.Search.Filter")},
                         {key for key in english if key.startswith("ChatList.Search.Filter")})

    def test_search_reopens_without_a_fixed_timeout(self):
        legacy = read("submodules/ChatListUI/Sources/ChatListController.swift")
        current = read("submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2ScreenSearch.swift")
        for source in (legacy, current):
            self.assertNotIn("previousSearchToggleTimestamp", source)
        self.assertIn("guard !self.isActivatingSearch", legacy)
        # Legacy screen also binds deferred cleanup to the privacy epoch:
        # invalidation can reset the flag before an old Task resumes.
        legacy_activation = legacy.split("    func activateSearch(filter: ChatListSearchFilter = .chats", 1)[1].split("    public func deactivateSearch", 1)[0]
        self.assertIn("let privacyEpoch = self.archivePrivacySearchEpoch", legacy_activation)
        self.assertIn("guard let self, self.archivePrivacySearchEpoch == privacyEpoch", legacy_activation)
        self.assertIn("defer {\n                if self.archivePrivacySearchEpoch == privacyEpoch { self.isActivatingSearch = false }", legacy_activation)
        self.assertGreaterEqual(legacy_activation.count("guard self.archivePrivacySearchEpoch == privacyEpoch"), 3)
        legacy_retire = legacy.split("public func retireArchivePrivacyTransientContent()", 1)[1].split("\n    }", 1)[0]
        self.assertLess(legacy_retire.index("self.archivePrivacySearchEpoch &+= 1"), legacy_retire.index("self.isActivatingSearch = false"))
        # V2 guards the in-flight task with both an activation ID and the
        # archive authorization generation. A stale completion must not
        # clear the flag belonging to a newer activation.
        self.assertIn("guard let self, !self.isActivatingSearch, !self.scopeContentBlocked", current)
        activation = current.split("func activateSearch(filter: ChatListSearchFilter, query: String?, searchContentNode:", 1)[1].split("public func deactivateSearch", 1)[0]
        self.assertLess(activation.index("self.searchActivationId &+= 1"), activation.index("self.isActivatingSearch = true"))
        self.assertIn("defer {\n                if self.searchActivationId == activation {\n                    self.isActivatingSearch = false", activation)
        self.assertIn("self.searchActivationId == activation && !self.scopeContentBlocked", activation)
        self.assertIn("authorizationGeneration(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) == generation", activation)
        self.assertGreaterEqual(activation.count("guard isCurrentSearch()"), 3)
        dismiss = current.split("public func deactivateSearch(animated: Bool)", 1)[1]
        self.assertLess(dismiss.index("self.searchActivationId &+= 1"), dismiss.index("self.isActivatingSearch = false"))
        self.assertLess(dismiss.index("self.isActivatingSearch = false"), dismiss.index("guard let v2SearchDisplayController"))
        bar = read("submodules/SearchBarNode/Sources/SearchBarNode.swift")
        self.assertIn("takenSearchPlaceholderContentView?.superview === owner", bar)

    def test_dismissal_stops_search_activity_before_removing_views(self):
        source = read("submodules/SearchUI/Sources/SearchDisplayController.swift")
        dismissal = source[source.index("public func deactivate("):]
        for action in ["self.isSearchingDisposable?.dispose()", "self.searchBar?.activity = false"]:
            self.assertLess(dismissal.index(action), dismissal.index("searchBar.deactivate("))
        self.assertIn("guard let self, !self.isDeactivating", source)

    def test_recording_responds_to_layout_and_preferences(self):
        root = "submodules/TelegramUI/Components/"
        camera = read(root + "VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift")
        self.assertNotIn("if !self.animatingIn", camera)
        self.assertIn("self.previewContainerView.layer.animatePosition", camera)
        dot = declaration(root + "Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift", "class RecordingDotView:")
        self.assertIn("NSProcessInfoPowerStateDidChange", dot)
        self.assertIn("reduceMotionStatusDidChangeNotification", dot)
        self.assertIn("guard self.recordingVisible, self.window != nil", dot)

    def test_story_header_forwards_offline_state_and_shares_diagnostics(self):
        root = "submodules/TelegramUI/Components/"
        header = read(root + "ChatListHeaderComponent/Sources/ChatListHeaderComponent.swift")
        stories = read(root + "Stories/StoryPeerListComponent/Sources/StoryPeerListComponent.swift")
        indicator = read(root + "Stories/StoryPeerListComponent/Sources/TitleActivityIndicatorComponent.swift")
        self.assertIn("chatListTitle?.waitingForNetwork", header)
        self.assertIn("lhs.waitingForNetwork != rhs.waitingForNetwork", stories)
        self.assertIn("self.indicatorIsOffline = component.waitingForNetwork", stories)
        self.assertIn("waitingForNetwork: self.indicatorIsOffline", stories)
        self.assertIn("self.indicator.isHidden = component.waitingForNetwork", indicator)
        self.assertIn("self.offlineIcon.isHidden = !component.waitingForNetwork", indicator)
        for source in [stories, read(root + "ChatListTitleView/Sources/ChatListTitleView.swift")]:
            self.assertIn("ChatListConnectionButton(frame:", source)
            self.assertIn("self.connectionButton.update(", source)

    def test_connection_hint_refreshes_on_language_change(self):
        title = read("submodules/TelegramUI/Components/ChatListTitleView/Sources/ChatListTitleView.swift")
        strings = title.split("public var strings: PresentationStrings {", 1)[1].split("\n    }", 1)[0]
        self.assertIn("self.updateConnectionAccessibility()", strings)

    def test_round_permission_and_single_selection(self):
        source = read("submodules/MediaPickerUI/Sources/LegacyMediaPickerGallery.swift")
        picker = read("submodules/MediaPickerUI/Sources/MediaPickerScreen.swift")
        chat = read("submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift")
        self.assertIn("CachedUserData)?.voiceMessagesAvailable", source)
        self.assertIn("voiceMessagesAvailable, let roundVideoAction", source)
        self.assertIn("selected.count == 1", picker)
        self.assertIn(".banSendInstantVideos", chat)
        self.assertIn("interaction.editingState.price(for: item) == nil", picker)
        self.assertIn("state.voiceMessagesAvailable", chat)
        # The old direct send is replaced by an in-gallery explicit preview, not
        # another action sheet behind the legacy gallery window.
        self.assertNotIn("ActionSheetController(presentationData", source)
        action = source.split("sendAsRoundVideo = {", 1)[1].split("if let sourceView", 1)[0]
        self.assertIn("roundVideoAction(id, legacyController.view)", action)
        self.assertNotIn("send()", action)
        self.assertNotIn("setAdjustments", action)

    def test_round_metadata_matches_conversion(self):
        source = read("submodules/LegacyMediaPickerUI/Sources/LegacyMediaPickers.swift")
        self.assertIn("isRoundVideo ? [.instantRoundVideo] : [.supportsStreaming]", source)
        self.assertIn("localGroupingKey: isRoundVideo ? nil : item.groupedId", source)
        self.assertIn("videoCover: isRoundVideo ? nil : videoCover", source)
        self.assertIn("videoMessageDimensions(for: adjustments.cropRect.size)", source)
        self.assertIn("finalDuration = min(finalDuration, 60.0)", source)

    def test_stable_appearance_ids_are_unique(self):
        source = read("submodules/SettingsUI/Sources/ForkExtrasController.swift")
        ids = re.findall(r"\.appearanceToggle\((\d+),", source)
        ids += re.findall(r"case \.callsTab: return (\d+)", source)
        ids += re.findall(r"\.tabPreview\((\d+),", source)
        self.assertEqual(len(ids), len(set(ids)), "Duplicate item IDs break list diffs")

    def test_audio_rows_follow_stable_merge_order(self):
        source = read("submodules/SettingsUI/Sources/Data and Storage/DataAndStorageSettingsController.swift")
        rows = ["saveEditedPhotos", "pauseMusicOnRecording", "pauseMusicOnVoiceRecording", "pauseMusicOnVoicePlayback", "raiseToListen", "raiseToListenInfo", "sensitiveContent", "sensitiveContentInfo", "connectionHeader", "connectionProxy"]
        ids = [int(re.search(r"case \." + row + r":\s+return (\d+)", source).group(1)) for row in rows]
        self.assertEqual(ids, sorted(set(ids)), "Stable merge requires ordered, distinct row IDs")
        extras = read("submodules/SettingsUI/Sources/ForkExtrasController.swift")
        groups = extras[extras.index("private static let regroupedCategories"):extras.index("    case hubNinja")]
        self.assertIn("1508", groups, "Forward count belongs in an explicit appearance group")

    def test_settings_link_localization_symbols_exist(self):
        catalog = read("Telegram/Telegram-iOS/en.lproj/Localizable.strings")
        symbols = {key.replace(".", "_") for key in re.findall(r'^"([^"\n]+)"\s*=', catalog, re.MULTILINE)}
        source = read("submodules/SettingsUI/Sources/BananaSettingsLinks.swift")
        references = set(re.findall(r"\bstrings\.([A-Za-z_][A-Za-z_0-9]*)", source))
        self.assertTrue(references, "Expected localized menu labels")
        self.assertFalse(references - symbols, "Unknown PresentationStrings symbols: " + str(sorted(references - symbols)))

    def test_link_is_navigation_only(self):
        source = read("submodules/SettingsUI/Sources/BananaSettingsLinks.swift")
        self.assertNotIn("updateForkExtrasSettings", source)
        self.assertIn("current is UIControl", source)
        self.assertIn("current is UITextField", source)
        routing = read("submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift")
        self.assertIn("focus: focus, focusItemId: itemId", routing)

    def test_live_counter_refresh_and_missing_attribute(self):
        source = read("submodules/TelegramUI/Sources/ChatHistoryListNode.swift")
        self.assertIn("showChannelForwardCount: settings.showChannelForwardCount", source)
        core = read("submodules/TelegramCore/Sources/State/AccountViewTracker.swift")
        self.assertIn("if !foundForwards, let forwards", core)

    def test_audio_paths_have_independent_policy(self):
        self.assertIn("!BananaAudioPolicy.current.pauseMusicOnVoiceRecording", read("submodules/TelegramUI/Sources/ManagedAudioRecorder.swift"))
        self.assertIn("!BananaAudioPolicy.current.pauseMusicOnVoicePlayback", read("submodules/TelegramUI/Sources/SharedMediaPlayer.swift"))
        self.assertIn("self.videoRecorderValue != nil ? settings.pauseMusicOnRecording : settings.pauseMusicOnVoiceRecording", read("submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift"))


def swift_tests():
    panel = "submodules/AttachmentTextInputPanelNode/Sources/AttachmentTextInputPanelNode.swift"
    send_action = declaration("submodules/AttachmentTextInputPanelNode/Sources/AttachmentTextInputActionButtonsNode.swift", "enum AttachmentButtonAction {")
    caption_widths = declaration(panel, "func attachmentTextWidths(")
    panel_source = read(panel)
    validation = panel_source[panel_source.index("    private func validateSend()"):panel_source.index("    @objc func sendButtonPressed()")]
    modes = declaration("submodules/AccountContext/Sources/PeerSelectionController.swift", "public enum AttachmentTextInputPanelSendMode")
    tabs_path = "submodules/TelegramUI/Components/HorizontalTabsComponent/Sources/HorizontalTabsComponent.swift"
    fill_slots = declaration(tabs_path, "func horizontalTabsFillSlotWidths(")
    search_slots = declaration(tabs_path, "func searchFilterSlotWidths(")
    accessory = declaration("submodules/TelegramUI/Components/Chat/ChatInputAccessoryPanel/Sources/ChatInputAccessoryPanel.swift", "func chatAccessoryHeight(")
    swipe = declaration("submodules/TelegramUI/Components/Chat/ChatMessageSwipeToReplyNode/Sources/ChatMessageSwipeToReplyNode.swift", "func chatReplyThresholdReached(")
    sheet = declaration("submodules/Components/ResizableSheetComponent/Sources/ResizableSheetComponent.swift", "func shouldDismissSheet(")
    title_layout = declaration("submodules/TelegramUI/Components/ChatListHeaderComponent/Sources/ChatListNavigationBar.swift", "func largeTitleLayout(")
    media = declaration("submodules/TelegramUI/Components/MediaPlaybackHeaderPanelComponent/Sources/MediaNavigationAccessoryHeaderNode.swift", "func mediaHeaderTextLayout(")
    search = declaration("submodules/SearchBarNode/Sources/SearchBarNode.swift", "func searchCancelWidthLimit(")
    composer = declaration("submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputFontMetrics.swift", "func chatInputHeightLimit(")
    prefs = declaration("submodules/TelegramUIPreferences/Sources/MediaInputSettings.swift", "public struct MediaInputSettings:")
    key = read("submodules/TelegramCore/Sources/TelegramEngine/Utils/StringCodingKey.swift")
    geometry = declaration("submodules/MediaPickerUI/Sources/LegacyMediaPickerGallery.swift", "func bananaRoundVideoGeometry(")
    parser = declaration("submodules/SettingsUI/Sources/BananaSettingsLinks.swift", "func bananaSettingsLinkTarget(")
    page = declaration("submodules/SettingsUI/Sources/BananaSettingsLinks.swift", "func bananaSettingsPage(")
    fixture = r'''
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
enum ForkExtrasControllerFocus: Equatable {
    case top, ninja, ghost, privacy, appearance, chatList, tabBar, tabSearch, messages, messageSending, messageActions, messagesMore, voiceAndRound, media, profile, profileMore, network, messageSaving, messageFilters
    var resolvedCategory: Self { switch self { case .messageSaving, .messageFilters: return .ninja; default: return self } }
}
'''
    presentation = read("submodules/TelegramPresentationData/Sources/PresentationData.swift")
    fixture += '''
typealias Localization = [String: String]
func dictFromLocalization(_ value: Localization) -> Localization { value }
''' + presentation[presentation.index("private let russianInterfaceFallback:"):presentation.index("private let presentationFallbackStrings:")] + '''
let downloaded = ["Common.Edit": "Правка"]
let russian = primaryStringsDictionary(downloaded, languageCode: "ru")
precondition(russian["Common.Edit"] == "Правка" && russian["ChatList.Search.FilterTopics"] == "Темы")
precondition(primaryStringsDictionary(downloaded, languageCode: "fr") == downloaded)
'''
    container = read("submodules/ChatListUI/Sources/ChatListSearchContainerNode.swift")
    handler = container[container.index("    private func currentPaneUpdated("):container.index("    public func search(filter:")]
    picker_input = container[container.index("    private func changePickerInput()"):container.index("    public func pickerPaintedRow(")]
    fixture += '''
enum ChatListSearchFilterEntry: Equatable { case filter(Int) }
struct ChatListSearchPaneKey { let filter: Int }
enum ContainedViewLayoutTransition { case immediate }
enum SelectionUpdate { case single(ChatListSearchFilterEntry?) }
final class SearchHarness {
    var selectedFilter: ChatListSearchFilterEntry? = .filter(0)
    var selectedFilterPromise: SearchHarness { self }
    var filterContainerNode: SearchHarness { self }
    var validLayout: (Int, Int)? = (1, 2)
    var displaySearchFilters = true
    var transitionFraction: CGFloat = 0
    var events = 0, layouts = 0, moves = 0
    var pickerInputRevision: UInt64 = 0
    var pickerInputInvalidated: (() -> Void)?
    func set(_ value: SelectionUpdate) { events += 1 }
    func filterContainerFrame(layout: Int, navigationBarHeight: Int) -> CGRect { .zero }
    func updateFilterContainerNode(size: CGSize, transition: ContainedViewLayoutTransition) { layouts += 1 }
    func updateSwipe(fraction: CGFloat, transition: ContainedViewLayoutTransition) { moves += 1 }
''' + picker_input + handler + '''
    func check() {
        var invalidations = 0
        pickerInputInvalidated = { invalidations += 1 }
        for step in 1...120 {
            for _ in 0..<2 {
                currentPaneUpdated(.init(filter: 0), transitionFraction: CGFloat(step) / 120, transition: .immediate)
            }
        }
        precondition(events == 0 && layouts == 0 && moves == 120)
        precondition(pickerInputRevision == 0 && invalidations == 0)
        currentPaneUpdated(.init(filter: 1), transition: .immediate)
        precondition(events == 1 && layouts == 1 && transitionFraction == 0)
        precondition(pickerInputRevision == 1 && invalidations == 1)
        currentPaneUpdated(.init(filter: 1), transition: .immediate)
        precondition(pickerInputRevision == 1 && invalidations == 1)
    }
}
SearchHarness().check()
'''
    tests = r'''
for scheduled in [true, false] {
    let editing = AttachmentButtonAction(editing: true, scheduled: scheduled)
    precondition(editing == .apply && editing.price(perMessage: 3, count: 2) == nil)
    let action = AttachmentButtonAction(editing: false, scheduled: scheduled)
    precondition(action == (scheduled ? .schedule : .send))
    precondition(action.price(perMessage: 0, count: 1) == nil)
    precondition(action.price(perMessage: 5, count: 3) == 15)
    precondition(action.price(perMessage: nil, count: 0) == nil)
}
for width: CGFloat in [280, 320, 393, 430] {
    for price: CGFloat in [0, 40, 100] {
        let field = attachmentTextWidths(base: width - 16, fieldInsets: 53 + 6, paidInset: price, internalInsets: 26)
        precondition(field.container == width - 75 - price)
        precondition(field.text == field.container - 26)
    }
}
precondition(attachmentTextWidths(base: 44, fieldInsets: 53, paidInset: 52, internalInsets: 26).text == 1)
enum UIAccessibility { static var isReduceMotionEnabled = false }
enum ChatSendMessageActionSheetController { typealias SendParameters = Int }
final class CaptionHarness {
    var isUserInteractionEnabled = true
    var actionButtons: CaptionHarness { self }
    var textInputNode: CaptionHarness? { self }
    var textView: CaptionHarness { self }
    var layer: CaptionHarness { self }
    var hapticFeedback: CaptionHarness { self }
    var maxCaptionLength: Int32? = 2
    var text = "🇷🇺👍🏽"
    var shakes = 0, errors = 0, sent = 0
    func error() { errors += 1 }
    func addShakeAnimation() { shakes += 1 }
    func onSendMessage(_ mode: AttachmentTextInputPanelSendMode, _ parameters: Int?) {
        precondition(parameters == 42)
        sent += 1
    }
''' + validation + r'''
}
for mode: AttachmentTextInputPanelSendMode in [.generic, .silent, .schedule, .whenOnline] {
    let harness = CaptionHarness()
    harness.isUserInteractionEnabled = false
    harness.sendMessage(mode, 42)
    precondition(harness.sent == 0)
    harness.isUserInteractionEnabled = true
    harness.sendMessage(mode, 42)
    precondition(harness.sent == 1)
    harness.text += "!"
    for reduced in [false, true] {
        UIAccessibility.isReduceMotionEnabled = reduced
        harness.sendMessage(mode, 42)
    }
    precondition(harness.sent == 1 && harness.shakes == 1 && harness.errors == 2)
}
print("Attachment width, disabled selection and four send modes passed")
// Chats, channels, apps, posts + NEW, then media and files.
let filters: [CGFloat] = [72, 89, 128, 113, 81, 85]
let slots = searchFilterSlotWidths(itemWidths: filters, availableWidth: 362, compact: false)!
precondition(slots.prefix(4).reduce(0, +) == 362)
precondition(slots.suffix(2) == filters.suffix(2))
precondition(searchFilterSlotWidths(itemWidths: filters, availableWidth: 362, compact: true)!.prefix(3).reduce(0, +) == 362)
precondition(searchFilterSlotWidths(itemWidths: [420, 50], availableWidth: 320, compact: false) == nil)
precondition(searchFilterSlotWidths(itemWidths: [], availableWidth: 0, compact: false) == nil)
for viewport in 260...520 {
    let widths = searchFilterSlotWidths(itemWidths: filters, availableWidth: CGFloat(viewport), compact: false)!
    precondition(widths.count == filters.count)
    var edge: CGFloat = 0
    var aligned = false
    for (width, original) in zip(widths, filters) {
        precondition(width >= original - 13)
        edge += width
        if edge == CGFloat(viewport) { aligned = true }
    }
    precondition(aligned)
}
for threshold: CGFloat in [45, 60] {
    precondition(!chatReplyThresholdReached(translation: -threshold + 0.01, threshold: threshold, bothDirections: false))
    precondition(chatReplyThresholdReached(translation: -threshold, threshold: threshold, bothDirections: false))
    precondition(!chatReplyThresholdReached(translation: threshold, threshold: threshold, bothDirections: false))
    precondition(chatReplyThresholdReached(translation: threshold, threshold: threshold, bothDirections: true))
}
precondition(!shouldDismissSheet(ended: false, offset: 320, velocity: 1500, height: 640))
precondition(!shouldDismissSheet(ended: true, offset: 160, velocity: 1000, height: 640))
precondition(shouldDismissSheet(ended: true, offset: 161, velocity: 0, height: 640))
precondition(shouldDismissSheet(ended: true, offset: 12, velocity: 1001, height: 840))
precondition(shouldDismissSheet(ended: true, offset: 181, velocity: 0, height: 1024))
precondition(!shouldDismissSheet(ended: true, offset: 181, velocity: 0, height: 0))
precondition(chatAccessoryHeight(lineHeight: 17) == 52)
for line in 17...40 {
    let height = chatAccessoryHeight(lineHeight: CGFloat(line) + 0.5)
    precondition(height >= CGFloat(2 * (line + 1) + 17))
    let field = chatInputHeightLimit(minimum: 36, available: 180 - height, lineHeight: CGFloat(line))
    precondition(field + height <= 180)
}
for width in 64...440 {
    let frame = CGRect(x: 16, y: 0, width: width, height: 50)
    for textWidth: CGFloat in [12, 57.5, 800] {
        let left = largeTitleLayout(frame: frame, textWidth: textWidth, iconWidth: 36, rtl: false)
        let right = largeTitleLayout(frame: frame, textWidth: textWidth, iconWidth: 36, rtl: true)
        precondition(left.label.width == right.label.width && left.label.width > 0)
        precondition(left.iconX + 36 <= frame.maxX && right.iconX >= frame.minX)
        precondition(left.iconX - frame.minX == frame.maxX - right.iconX - 36)
        precondition(left.iconX - left.label.minX >= min(textWidth, left.label.width) + 6)
    }
}
print("Reply thresholds, accessory height, sheet dismissal and bidirectional title layout passed")
for height in [40, 44, 49, 56, 68] {
    let trackTop = CGFloat(height - 5)
    let available = trackTop - 2
    for title in 10...32 {
        for subtitle in 0...26 {
            let layout = mediaHeaderTextLayout(height: CGFloat(height), titleHeight: CGFloat(title), subtitleHeight: CGFloat(subtitle))
            precondition(layout.showSubtitle == (subtitle > 0 && CGFloat(title + 1 + subtitle) <= available))
            let visible = CGFloat(title + (layout.showSubtitle ? 1 + subtitle : 0))
            precondition(layout.titleY >= 0 && layout.titleY + visible <= trackTop - 2)
            precondition(abs(2 * layout.titleY + visible - available) <= 1)
        }
    }
}
precondition(searchCancelWidthLimit(contentWidth: 160, minimum: 44) == 44)
precondition(searchCancelWidthLimit(contentWidth: 200, minimum: 44) == 56)
precondition(searchCancelWidthLimit(contentWidth: 320, minimum: 44) == 128)
for height in 0...900 {
    let limit = chatInputHeightLimit(minimum: 47, available: CGFloat(height), lineHeight: 32)
    precondition(limit >= 47 && limit <= max(47, CGFloat(height)))
    precondition((limit - 47).truncatingRemainder(dividingBy: 32) == 0)
    precondition(limit == min(399, 47 + CGFloat(max(0, height - 47) / 32) * 32))
}
for mask in 0..<8 {
    let saved = MediaInputSettings(enableRaiseToSpeak: false, pauseMusicOnRecording: mask & 1 != 0, pauseMusicOnVoiceRecording: mask & 2 != 0, pauseMusicOnVoicePlayback: mask & 4 != 0)
    let encoded = try JSONEncoder().encode(saved)
    let decoded = try JSONDecoder().decode(MediaInputSettings.self, from: encoded)
    precondition(decoded == saved)
    let updated = saved.withUpdatedEnableRaiseToSpeak(true)
    precondition(updated.pauseMusicOnRecording == saved.pauseMusicOnRecording)
    precondition(updated.pauseMusicOnVoiceRecording == saved.pauseMusicOnVoiceRecording)
    precondition(updated.pauseMusicOnVoicePlayback == saved.pauseMusicOnVoicePlayback)
    precondition(saved.withUpdatedPauseMusicOnRecording(true).pauseMusicOnVoicePlayback == saved.pauseMusicOnVoicePlayback)
    precondition(saved.withUpdatedVoiceMusicPolicy(recording: true).pauseMusicOnRecording == saved.pauseMusicOnRecording)
    precondition(saved.withUpdatedVoiceMusicPolicy(playback: false).pauseMusicOnVoiceRecording == saved.pauseMusicOnVoiceRecording)
}
let old = try JSONDecoder().decode(MediaInputSettings.self, from: Data(#"{"enableRaiseToSpeak":1,"pauseMusicOnRecording_v2":0}"#.utf8))
precondition(!old.pauseMusicOnRecording && !old.pauseMusicOnVoiceRecording && old.pauseMusicOnVoicePlayback)
let oldOn = try JSONDecoder().decode(MediaInputSettings.self, from: Data(#"{"enableRaiseToSpeak":1,"pauseMusicOnRecording_v2":1}"#.utf8))
precondition(oldOn.pauseMusicOnRecording && oldOn.pauseMusicOnVoiceRecording && oldOn.pauseMusicOnVoicePlayback)
for focus in [ForkExtrasControllerFocus.top, .ninja, .ghost, .privacy, .chatList, .tabBar, .tabSearch, .messages, .messageSending, .messageActions, .messagesMore, .voiceAndRound, .media, .profile, .profileMore, .network] {
    let page = bananaSettingsPage(focus)
    let parsed = bananaSettingsLinkTarget("bananagram/" + page + "/1508")!
    precondition(parsed.0 == focus && parsed.1 == 1508)
    precondition(bananaSettingsLinkTarget("bananagram/" + page)!.1 == nil)
}
for path in ["", "bananagram", "bananagram/unknown", "bananagram/appearance/", "bananagram/appearance/-1", "bananagram/appearance/999999999999999", "bananagram/appearance/1/2", "bananagram/appearance/1?value=true", "bananagram/appearance/١", "other/appearance/1"] {
    precondition(bananaSettingsLinkTarget(path) == nil, path)
}
let wide = bananaRoundVideoGeometry(size: CGSize(width: 1920, height: 1080), crop: nil, duration: 120, trimStart: 10, trimEnd: 100)!
precondition(wide.0 == CGRect(x: 420, y: 0, width: 1080, height: 1080))
precondition(wide.1 == 10 && wide.2 == 70)
let tall = bananaRoundVideoGeometry(size: CGSize(width: 1080, height: 1920), crop: nil, duration: 30, trimStart: 0, trimEnd: 0)!
precondition(tall.0 == CGRect(x: 0, y: 420, width: 1080, height: 1080) && tall.2 == 30)
let selected = bananaRoundVideoGeometry(size: CGSize(width: 1920, height: 1080), crop: CGRect(x: 100, y: 200, width: 800, height: 400), duration: 80, trimStart: 20, trimEnd: 35)!
precondition(selected.0 == CGRect(x: 300, y: 200, width: 400, height: 400) && selected.2 == 35)
for invalid in [Double.nan, .infinity, -.infinity] {
    precondition(bananaRoundVideoGeometry(size: CGSize(width: 100, height: 100), crop: nil, duration: invalid, trimStart: 0, trimEnd: 0) == nil)
    precondition(bananaRoundVideoGeometry(size: CGSize(width: 100, height: 100), crop: nil, duration: 30, trimStart: invalid, trimEnd: 0) == nil)
}
precondition(bananaRoundVideoGeometry(size: CGSize(width: 10, height: 10), crop: nil, duration: 30, trimStart: 0, trimEnd: 0) == nil)
precondition(bananaRoundVideoGeometry(size: CGSize(width: 100, height: 100), crop: CGRect(x: 500, y: 500, width: 100, height: 100), duration: 30, trimStart: 0, trimEnd: 0) == nil)
precondition(bananaRoundVideoGeometry(size: CGSize(width: 100, height: 100), crop: nil, duration: 30, trimStart: 35, trimEnd: 0) == nil)
print("Audio settings migration/round trips, navigation-only links, round video crops/trims passed")
'''
    with tempfile.TemporaryDirectory(prefix="banana-additions-") as tmp:
        path = pathlib.Path(tmp) / "main.swift"
        path.write_text("\n\n".join([fixture, send_action, caption_widths, modes, fill_slots, search_slots, accessory, swipe, sheet, title_layout, media, search, composer, key, prefs, geometry, parser, page, tests]), encoding="utf-8")
        subprocess.run(["swift", str(path)], check=True)
        for source in [
            "submodules/SettingsUI/Sources/BananaSettingsLinks.swift",
            "submodules/SettingsUI/Sources/ForkExtrasController.swift",
            "submodules/SettingsUI/Sources/Data and Storage/DataAndStorageSettingsController.swift",
            "submodules/MediaPickerUI/Sources/LegacyMediaPickerGallery.swift",
            "submodules/LegacyMediaPickerUI/Sources/LegacyMediaPickers.swift",
            "submodules/LegacyMediaPickerUI/Sources/LegacyPaintStickersContext.swift",
            "submodules/TelegramAudio/Sources/ManagedAudioSession.swift",
            "submodules/MediaPlayer/Sources/MediaPlayerAudioRenderer.swift",
        ]:
            subprocess.run(["swiftc", "-frontend", "-parse", str(ROOT / source)], check=True)


if __name__ == "__main__":
    result = unittest.TextTestRunner().run(unittest.defaultTestLoader.loadTestsFromTestCase(WiringTests))
    if not result.wasSuccessful():
        sys.exit(1)
    if "--structural-only" not in sys.argv:
        swift_tests()
