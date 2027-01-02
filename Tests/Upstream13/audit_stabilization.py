"""Stabilization audit (docs/quality/full_app_audit.md): the defects found and fixed in that pass, pinned so they don't
come back. Source-text checks; Swift builds in CI."""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
DURESS = 'submodules/TelegramUIPreferences/Sources/DuressPasscode.swift'
STORE = 'submodules/TelegramUIPreferences/Sources/MessageSavingStore.swift'
SHARED = 'submodules/TelegramUI/Sources/SharedAccountContext.swift'
SIDECAR = 'submodules/WebProxyTransport/Sources/WebProxySidecar.swift'
DOH = 'submodules/TelegramCore/Sources/State/ManagedAutomaticMtProxy.swift'
ARCHIVE_KEYCHAIN = 'submodules/TelegramUIPreferences/Sources/ArchivePasswordKeychain.swift'
OPEN_URL = 'submodules/TelegramUI/Sources/OpenUrl.swift'


def read(name):
    return (ROOT / name).read_text(encoding='utf-8')


def function_body(source, signature):
    start = source.index(signature)
    depth = 0
    for index in range(source.index('{', start), len(source)):
        if source[index] == '{':
            depth += 1
        elif source[index] == '}':
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError('unterminated ' + signature)


class DuressEraseAll(unittest.TestCase):
    def test_erase_all_also_erases_saved_messages_before_the_accounts_go(self):
        source = read(DURESS)
        body = function_body(source, 'public func performDuressPasscodeAction(')
        erase = body.index('if action == .eraseAll {\n            // Saved deleted and edited messages')
        self.assertLess(erase, body.index('MessageSavingStore.eraseEverything()'))
        self.assertLess(body.index('MessageSavingStore.eraseEverything()'), body.index('logoutFromAccount('))

    def test_erase_everything_clears_records_media_and_staging(self):
        body = function_body(read(STORE), 'public static func eraseEverything()')
        for needle in ['self.memory = []', 'self.loadFailed = false', 'self.storeGeneration += 1', 'persistNow()',
                       'MessageSavingBridge.savedAttachmentsDirectory', 'MessageSavingNotificationStaging.removeAll(rootPath: rootPath)']:
            self.assertIn(needle, body)
        # The generation is bumped before the write, so a coalesced older snapshot can't land after it.
        self.assertLess(body.index('self.storeGeneration += 1'), body.index('persistNow()'))


class LaunchPushKeepsPersistedMirrors(unittest.TestCase):
    MIRRORS = [
        'ForkKeepBannedChatsSettings.enabled = settings.keepBannedChats',
        'ForkRemovePingsSettings.enabled = settings.removePings',
        'ForkGhostScheduleSettings.enabled = settings.ghostScheduleMessages',
        'ForkGhostSilentSendSettings.enabled = settings.ghostSendWithoutSound',
    ]

    def test_mirrors_are_written_only_with_the_users_settings(self):
        source = read(SHARED)
        body = function_body(source, 'private static func pushForkExtrasToEngineStatics(')
        guarded = body[body.index('        if applyGhost {\n            ForkKeepBannedChatsSettings'):]
        guarded = guarded[:guarded.index('\n        }\n')]
        for line in self.MIRRORS:
            self.assertEqual(body.count(line), 1, line)
            self.assertIn(line, guarded)
        self.assertIn('Self.pushForkExtrasToEngineStatics(settings, applyAppearance: false, applyGhost: false)', source)
        self.assertIn('SharedAccountContextImpl.pushForkExtrasToEngineStatics(settings)\n', source)


class WebProxySidecarListener(unittest.TestCase):
    def test_mtproxy_listener_is_loopback_only(self):
        source = read(SIDECAR)
        self.assertNotIn('try NWListener(using: .tcp, on: ephemeralPort)', source)
        listener = source.index('let listener = try NWListener(using: listenerParameters)')
        self.assertLess(source.index('listenerParameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)'), listener)


class DoHProxyListFetch(unittest.TestCase):
    def test_body_is_read_only_after_the_handler_finished(self):
        body = function_body(read(DOH), 'private func fetchAutomaticMtProxyListViaDoHTXT(')
        self.assertIn('guard semaphore.wait(timeout: .now() + 9.0) == .success else {\n                    task.cancel()\n                    continue\n                }', body)
        self.assertNotIn('_ = semaphore.wait(', body)


class NoDuressTell(unittest.TestCase):
    def test_pbkdf2_timing_is_not_logged_in_release(self):
        body = function_body(read(ARCHIVE_KEYCHAIN), 'private func pbkdf2HexHash(password: String, salt: Data,')
        self.assertNotIn('NSLog(', body)


class FilterListImport(unittest.TestCase):
    def test_fetch_uses_an_ephemeral_session_that_is_invalidated(self):
        source = read(OPEN_URL)
        self.assertIn('let session = URLSession(configuration: .ephemeral)\n    let task = session.dataTask(with: request) { data, _, _ in', source)
        self.assertIn('    task.resume()\n    session.finishTasksAndInvalidate()\n}', source)
        self.assertIsNone(re.search(r'URLSession\.shared\.dataTask\(with: request\) \{ data, _, _ in\n        Queue\.mainQueue\(\)\.async \{\n            statusController\.dismiss\(\)', source))



class TitleStickerFollowsLargeTitle(unittest.TestCase):
    NAV = 'submodules/TelegramUI/Components/ChatListHeaderComponent/Sources/ChatListNavigationBar.swift'
    TITLE = 'submodules/TelegramUI/Components/ChatListTitleView/Sources/ChatListTitleView.swift'
    STORIES = 'submodules/TelegramUI/Components/Stories/StoryPeerListComponent/Sources/StoryPeerListComponent.swift'

    def test_small_title_sticker_fades_with_the_title(self):
        title = read(self.TITLE)
        self.assertIn('self.titleCredibilityIconView?.alpha = (self.title.activity ? 0.0 : 1.0) * self.titleTextAlpha', title)
        self.assertIn('titleCredibilityIconView.alpha = (self.title.activity ? 0.0 : 1.0) * self.titleTextAlpha', title)
        stories = read(self.STORIES)
        self.assertIn('self.titleIconView?.view?.alpha = self.titleIconFractionAlpha * newValue', stories)
        self.assertIn('titleIconView.alpha = titleIconAlpha * self.titleTextContainer.alpha', stories)

    def test_large_title_shows_the_sticker_beside_it(self):
        nav = read(self.NAV)
        body = function_body(nav, 'private func updateLargeTitleStatus(')
        self.assertIn('component.primaryContent?.chatListTitle?.peerStatus', body)
        self.assertIn('self.largeTitleContainer.addSubview(view)', body)
        self.assertIn('self?.openEmojiStatusSetup()', body)
        self.assertIn('self.updateLargeTitleStatus(component: component, labelFrame: largeTitleLabelFrame, transition: transition)', nav)
        self.assertIn('"//submodules/TelegramUI/Components/EmojiStatusComponent"', read('submodules/TelegramUI/Components/ChatListHeaderComponent/BUILD'))


class SystemTranslatorReplaces(unittest.TestCase):
    def test_composer_translation_gets_the_replace_button(self):
        source = read('submodules/TranslateUI/Sources/TranslateScreen.swift')
        self.assertIn('presentSystemTranslateScreen(context: context, text: text, replaceText: replaceText)', source)
        self.assertIn('replaceText(translated, [])', source)
        self.assertIn('TranslateScreenHostingView(text: text, replacementAction: replacement,', source)
        self.assertIn('text: text,\n                replacementAction: replacementAction\n            )', source)


class AIEditorPutsTheResultInTheField(unittest.TestCase):
    NODE = 'submodules/TelegramUI/Sources/ChatControllerNode.swift'

    def test_apply_and_send_go_through_the_field(self):
        source = read(self.NODE)
        compose = function_body(source, 'func openAICompose()')
        # Apply, Send, long-press Send and Schedule: all four put the result in the field, none only in the chat's copy.
        self.assertEqual(compose.count('self.applyAIComposeResult(text, activateInput: '), 4)
        self.assertNotIn('withUpdatedEffectiveInputState(chatTextInputState(fromComposedRichMessage: text))', compose)
        self.assertEqual(compose.count('guard claimDraft()'), 4)
        self.assertEqual(compose.count('guard claimDraft(), self.applyAIComposeResult(text, activateInput: false) else { return }'), 3)
        self.assertIn('self.textInputPanelNode?.inputTextState.content == effectiveInputContent', compose)
        self.assertIn('!consumed', compose)
        self.assertIn('consumed = true', compose)
        self.assertIn('self.sendCurrentMessage()', compose)
        destination = function_body(source, 'private static func sameAIComposeDestination(')
        for field in ('accountPeerId', 'chatLocation', 'subject', 'currentSendAsPeerId', 'editMessage?.messageId',
                      'replyMessageSubject', 'forwardMessageIds', 'forwardOptionsState', 'sendMessageEffect',
                      'mediaDraftState', 'postSuggestionState'):
            self.assertIn('.' + field + ' == ', destination)
        apply = function_body(source, 'func applyAIComposeResult(')
        self.assertIn('interfaceInteraction.updateTextInputStateAndMode', apply)
        self.assertIn('self.syncAIComposeResultIntoEditor(state)', apply)
        # The late re-apply only replaces the untouched original, never what the user typed since.
        self.assertIn('self.textInputPanelNode?.inputTextState.content == previousContent', apply)
        sync = function_body(source, 'private func syncAIComposeResultIntoEditor(')
        self.assertIn('textInputPanelNode.updateInputTextState(state)', sync)


class InteractionFixtures(unittest.TestCase):
    def run_fixture(self, helpers, checks):
        import shutil
        import subprocess
        import tempfile

        swift = shutil.which("swiftc")
        if not swift:
            self.skipTest("Swift compiler unavailable")
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp, "main.swift")
            path.write_text("import Foundation\n#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\n" + "\n".join(helpers) + "\n" + checks, encoding="utf8")
            executable = path.with_name("scope.exe")
            subprocess.run([swift, str(path), "-o", str(executable)], check=True, cwd=tmp)
            subprocess.run([str(executable)], check=True, cwd=tmp)



    def test_sweep_only_removes_notifications_for_the_selected_account(self):
        source = read("submodules/ChatListUI/Sources/ArchiveLockHelpers.swift")
        self.assertIn("accountId: context.account.id.int64", function_body(source, "public func clearStaleArchiveNotifications("))
        helpers = [function_body(source, "private func " + name + "(") for name in
                   ("notificationPeerIdValue", "notificationAccountId", "shouldClearLockedNotification")]
        checks = """
func remove(_ info: [AnyHashable: Any]) -> Bool {
    return shouldClearLockedNotification(info, accountId: 42, peerIds: [71])
}
precondition(remove(["accountId": "42", "peerId": "71"]))
precondition(remove(["accountId": NSNumber(value: 42), "peerId": 71]))
precondition(!remove(["accountId": "43", "peerId": "71"]))
precondition(!remove(["accountId": NSNumber(value: 43), "peerId": 71]))
precondition(!remove(["accountId": "42", "peerId": "72"]))
precondition(!remove(["accountId": "42"]))
precondition(remove(["peerId": "71"]))
"""
        self.run_fixture(helpers, checks)

    def test_microphone_interruptions_never_unmute_or_activate_other_actions(self):
        source = read("submodules/TelegramUI/Components/Calls/VideoChatMicButtonComponent/Sources/VideoChatMicButtonComponent.swift")
        helpers = [function_body(source, name) for name in
                   ("public enum ScheduledState", "public enum Content", "enum Activation", "static func activation(")]
        checks = """
let muted = Content.muted(forced: false)
let live = Content.unmuted(pushToTalk: true)
let connected = Content.unmuted(pushToTalk: false)
let hand = Content.raiseHand(isRaised: false)
let reminder = Content.scheduled(state: .toggleSubscription(isSubscribed: false))
for current in [muted, live, connected, hand, reminder, .connecting, .muted(forced: true)] {
    precondition(activation(start: muted, current: current, cancelled: true, duration: 0.02) == .mute)
    precondition(activation(start: muted, current: current, cancelled: false, duration: 0.5) == .mute)
    if current != muted {
        precondition(activation(start: current, current: current, cancelled: true, duration: 0.1) == .none)
    }
}
precondition(activation(start: muted, current: live, cancelled: false, duration: 0.05) == .unmute)
precondition(activation(start: muted, current: muted, cancelled: false, duration: 0) == .unmute)
precondition(activation(start: hand, current: reminder, cancelled: false, duration: 0) == .none)
precondition(activation(start: hand, current: hand, cancelled: false, duration: 0) == .raiseHand)
precondition(activation(start: reminder, current: reminder, cancelled: false, duration: 0) == .schedule)
precondition(activation(start: connected, current: connected, cancelled: false, duration: 0) == .mute)
"""
        self.run_fixture(["struct Mic {", *helpers, "static func check() {", checks, "}}"], "Mic.check()")

    def test_marquee_clamps_cached_and_initial_measurements(self):
        source = read("submodules/TelegramUI/Components/MarqueeComponent/Sources/MarqueeComponent.swift")
        measurement = function_body(source, "private final class MeasureState")
        update = function_body(source, "public func update(component: MarqueeComponent")
        self.assertNotIn("return measureState.size", update)
        self.assertIn("min(availableSize.width, maxWidth)", update)
        self.assertIn("UIAccessibility.isReduceMotionEnabled", source)
        self.run_fixture([measurement], """
for width in [0.0, 44.0, 240.0, 640.0] {
    let m = MeasureState(attributedText: NSAttributedString(string: "track"),
                         availableSize: CGSize(width: width, height: 44),
                         size: CGSize(width: 500, height: 20))
    precondition(m.visibleSize == CGSize(width: min(500, width), height: 20))
}
""")

    def test_long_press_opens_actions_before_selecting_words(self):
        bubble = (ROOT / "submodules/TelegramUI/Components/Chat/ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift").read_text(encoding="utf8")
        self.assertNotIn("textSelectionContentNode(at:", bubble)
        self.assertIn("openMessageContextMenu(tapMessage, openContextMenu.selectAll, strongSelf, openContextMenu.subFrame, gesture, nil)", bubble)
        menu = (ROOT / "submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift").read_text(encoding="utf8")
        self.assertNotIn("tip = .textSelection", menu)
        self.assertIn("tip = .messageCopyProtection", menu)

    def test_pin_controls_and_large_rtl_titles_fit(self):
        pin = read("submodules/TelegramUI/Sources/ChatPinnedMessageTitlePanelNode.swift")
        action = read("submodules/ChatPresentationInterfaceState/Sources/ChatPinnedPanelActionButton.swift")
        self.run_fixture([
            function_body(pin, "private func pinnedControlFrame("),
            function_body(action, "public struct ChatPinnedPanelActionButtonLayout"),
            "func floorToScreenPixels(_ value: CGFloat) -> CGFloat { floor(value * 3) / 3 }",
            function_body(action, "public func chatPinnedPanelActionButtonLayout("),
        ], """
for (width, safe) in [(CGFloat(320), CGFloat(0)), (390, 0), (844, 59)] {
    let side = pinnedControlFrame(width: width, height: 50, safeRight: safe, actionWidth: nil)
    precondition(side.width >= 44 && side.height >= 44 && side.maxX <= width - safe)
    for rtl in [true, false] {
        for h: CGFloat in [18, 24, 32] {
            let layout = chatPinnedPanelActionButtonLayout(titleSize: CGSize(width: 96, height: h), titleHasRTL: rtl, hasIcon: true)
            let frame = pinnedControlFrame(width: width, height: 2 * h + 14, safeRight: safe, actionWidth: layout.size.width)
            let icon = layout.iconFrame!
            precondition(frame.width >= 44 && frame.height >= layout.size.height)
            precondition(frame.minX > safe + 100 && frame.maxX <= width - safe)
            precondition(layout.titleFrame.minY >= 4 && layout.titleFrame.maxY <= layout.size.height - 4)
            precondition(rtl ? icon.minX > layout.titleFrame.maxX : icon.maxX < layout.titleFrame.minX)
        }
    }
}
""")

    def test_pin_and_player_voiceover(self):
        pin = read("submodules/TelegramUI/Sources/ChatPinnedMessageTitlePanelNode.swift")
        self.assertIn("hasTextSpoiler || !textLayout.spoilers.isEmpty ? strings.TextFormat_Spoiler", pin)
        self.assertIn("animation: reduceMotion ? nil : messageUpdatedAnimation", pin)
        player = read("submodules/TelegramUI/Components/MediaPlaybackHeaderPanelComponent/Sources/MediaNavigationAccessoryHeaderNode.swift")
        for direction, index in [("previous", 1), ("next", 2)]:
            method = function_body(player, "private func " + direction + "Track(")
            self.assertIn(f"guard self.playbackItems?.{index} != nil", method)
            self.assertIn("VoiceOver_Media_" + direction.title() + "Track", player)
        self.assertIn("self.accessibilityAreaNode.accessibilityCustomActions = actions", player)

    def test_pin_grows_with_both_lines(self):
        source = read("submodules/TelegramUI/Sources/ChatPinnedMessageTitlePanelNode.swift")
        helper = function_body(source, "private static func panelHeight(")
        self.run_fixture(["struct Pin {", helper, "static func check() {"], """
precondition(panelHeight(lineHeight: 18) == 50)
for line in [18.0, 20.5, 22.0, 26.5, 32.0] {
    let height = panelHeight(lineHeight: line)
    let titleEnd = 6.0 + ceil(line)
    let textStart = max(23, titleEnd - 1)
    precondition(textStart + 2 > titleEnd)
    precondition(textStart + ceil(line) + 4 <= height)
}
}}
Pin.check()
""")

    def test_ai_destination_changes(self):
        source = read("submodules/TelegramUI/Sources/ChatControllerNode.swift")
        helper = function_body(source, "private static func sameAIComposeDestination(")
        fields = ("accountPeerId", "chatLocation", "subject", "currentSendAsPeerId")
        state = ("replyMessageSubject", "forwardMessageIds", "forwardOptionsState", "sendMessageEffect",
                 "mediaDraftState", "postSuggestionState")
        model = ["struct Edit { var messageId = 1 }", "struct State { var editMessage: Edit? = Edit()"]
        model.extend("var " + field + " = 1" for field in state)
        model.append("}\nstruct ChatPresentationInterfaceState { var interfaceState = State()")
        model.extend("var " + field + " = 1" for field in fields)
        model.extend(["}", "struct Editor {", helper, "static func check() {",
                      "let original = ChatPresentationInterfaceState()",
                      "precondition(sameAIComposeDestination(original, original))"])
        for field in list(fields) + ["interfaceState." + f for f in (*state, "editMessage?.messageId")]:
            model.append("do { var current = original; current." + field +
                         " = 2; precondition(!sameAIComposeDestination(current, original)) }")
        self.run_fixture(model + ["}}"], "Editor.check()")


class DraftSavedFromTheInputField(unittest.TestCase):
    def test_leaving_the_chat_saves_what_the_field_shows(self):
        body = function_body(read('submodules/TelegramUI/Sources/ChatController.swift'), 'func saveInterfaceState(includeScrollState: Bool = true)')
        merge = body.index('interfaceState = interfaceState.withUpdatedEffectiveInputState(textInputPanelNode.inputTextState)')
        self.assertLess(merge, body.index('ChatInterfaceState.update(engine: self.context.engine, peerId: peerId, threadId: threadId'))



class ComposerFrameWork(unittest.TestCase):
    """Source-level frame-work invariants; Foundation Unicode gets native XCTest."""
    PANEL = "submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift"
    HELPER = "submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPrecedingComposedCharacter.swift"

    def assert_local_emoji_geometry(self, panel, helper):
        body = function_body(panel, "private func updateInputField(")
        self.assertNotIn("attributedText.attributedSubstring(", body)
        for needle in (
            "let selection = richTextInputNode.selectedRange",
            "!(self.dictationStorage?.isRewritingToSend ?? false), selection.length == 0, selection.location > 0",
            "chatTextInputPrecedingComposedCharacter(in: attributedText.string as NSString, caretOffset: min(attributedText.length, selection.location))",
            "candidate.value.isSingleEmoji",
            "attributedText.attribute(ChatTextInputAttributes.customEmoji, at: candidate.range.location, effectiveRange: nil) == nil",
            "let characterRange = candidate.range",
            "firstSelectionRect(forCharacterRange: characterRange)",
            "EmojiSuggestionPosition(range: characterRange, value: candidate.value)",
            "query: candidate.value",
        ):
            self.assertIn(needle, body)
        for needle in (
            "min(string.length, max(0, caretOffset))",
            "let composed = string.rangeOfComposedCharacterSequence(at: end - 1)",
            "guard NSMaxRange(composed) == end else",
            "string.substring(with: composed).last",
            "NSRange(location: end - length, length: length)",
        ):
            self.assertIn(needle, helper)
        self.assertNotIn("substring(to:", helper)
        self.assertNotIn("substring(from:", helper)

    def assert_counter_and_accessibility_dedup(self, panel):
        body = function_body(panel, "private func updateCounterTextNode(")
        lookup = "if let cached = self.counterTextLayout, cached.text == counterText, cached.color == counterColor, cached.theme === theme"
        self.assertIn(lookup, body)
        cache = body[body.index(lookup):]
        self.assertRegex(cache, r"counterSize = cached.size\s*} else \{")
        for needle in (
            "self.counterTextNode.attributedText = NSAttributedString",
            "counterSize = self.counterTextNode.updateLayout(CGSize(width: 40.0, height: 40.0))",
            "self.counterTextLayout = (counterText, counterColor, theme, counterSize)",
        ):
            self.assertEqual(panel.count(needle), 1)
            self.assertIn(needle, cache[cache.index("} else {"):cache.index("let counterFrame")])
        self.assertIn("transition.updateFrame(node: self.counterTextNode, frame: counterFrame)", cache)
        self.assertIn("transition.updateAlpha(node: self.counterTextNode, alpha: backgroundSize.height > 50.0 ? 1.0 : 0.0)", cache)
        ax = function_body(panel, "private func configureChatInputAccessibility(")
        for needle in (
            "let input = node.inputAccessibilityView",
            "if !input.isAccessibilityElement",
            'if input.accessibilityIdentifier != "chat.input"',
            "if input.accessibilityLabel != label",
            "if input.accessibilityRespondsToUserInteraction != node.inputIsUserInteractionEnabled",
        ):
            self.assertIn(needle, ax)

    def test_emoji_layout_uses_complete_local_glyph_and_original_attributes(self):
        panel, helper = read(self.PANEL), read(self.HELPER)
        self.assert_local_emoji_geometry(panel, helper)
        for old, new in (
            ("let selection = richTextInputNode.selectedRange", "let selectedSubstring = attributedText.attributedSubstring(from: prefix)"),
            ("at: candidate.range.location, effectiveRange: nil", "at: 0, effectiveRange: nil"),
            ("candidate.value.isSingleEmoji", "true"),
            ("selection.length == 0", "true"),
            ("firstSelectionRect(forCharacterRange: characterRange)", "frame"),
            ("query: candidate.value", 'query: ""'),
        ):
            mutated = panel.replace(old, new, 1)
            self.assertNotEqual(mutated, panel)
            with self.assertRaises(AssertionError):
                self.assert_local_emoji_geometry(mutated, helper)
        for old, new in (
            ("guard NSMaxRange(composed) == end else", "guard true else"),
            ("string.substring(with: composed).last", "string.substring(to: end).last"),
            ("location: end - length", "location: 0"),
        ):
            mutated = helper.replace(old, new, 1)
            self.assertNotEqual(mutated, helper)
            with self.assertRaises(AssertionError):
                self.assert_local_emoji_geometry(panel, mutated)

    def test_counter_and_ax_updates_only_when_their_actual_content_changes(self):
        panel = read(self.PANEL)
        self.assert_counter_and_accessibility_dedup(panel)
        for old, new in (
            ("cached.text == counterText", "true"),
            ("cached.color == counterColor", "true"),
            ("cached.theme === theme", "true"),
            ("counterSize = cached.size", "counterSize = self.counterTextNode.updateLayout(CGSize(width: 40.0, height: 40.0))"),
            ("if input.accessibilityLabel != label", "if true"),
            ("if input.accessibilityRespondsToUserInteraction != node.inputIsUserInteractionEnabled", "if true"),
            ("transition.updateFrame(node: self.counterTextNode, frame: counterFrame)", "pass"),
            ("transition.updateAlpha(node: self.counterTextNode, alpha: backgroundSize.height > 50.0 ? 1.0 : 0.0)", "pass"),
        ):
            mutated = panel.replace(old, new, 1)
            self.assertNotEqual(mutated, panel)
            with self.assertRaises(AssertionError):
                self.assert_counter_and_accessibility_dedup(mutated)


if __name__ == '__main__':
    unittest.main()
