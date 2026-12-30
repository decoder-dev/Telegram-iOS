from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]


def source(path):
    return (ROOT / path).read_text(encoding="utf8")


class MediaAndThemes(unittest.TestCase):
    def test_profile_chat_forwards_history_inset_to_embedded_controller(self):
        node = source("submodules/TelegramUI/Components/PeerInfo/PeerInfoChatPaneNode/Sources/PeerInfoChatPaneNode.swift")
        update = node.split("let paneLayout = peerInfoChatPaneLayout(", 1)[1]
        self.assertIn("let top = paneLayout.chatTopInset", update)
        self.assertIn("intrinsicInsets: UIEdgeInsets(top: top,", update)
        self.assertIn("safeInsets: UIEdgeInsets(top: top + 4.0,", update)
        self.assertIn("if self.chatLayoutGate.admits(layout)", update)
        self.assertIn("self.chatController.containerLayoutUpdated(layout, transition: transition)", update)


    def test_message_metadata_shares_menu_surface_and_preserves_read_state(self):
        menu = source("submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift")
        rows = menu.split("private final class ChatDeleteMessageContextItemNode", 1)[1]
        self.assertNotIn("theme.contextMenu.itemBackgroundColor", rows)
        receipt = rows.split("private final class ChatReadReportContextItemNode", 1)[1].split(
            "final class ChatRateTranscriptionContextItem", 1)[0]
        update = receipt.split("func updateStats(", 1)[1]
        self.assertLess(update.index("self.currentStats = stats"), update.index("self.validLayout"))
        self.assertNotIn("shimmer", receipt.lower())
        self.assertIn("else if self.item.hasReadReports", receipt)
        self.assertIn("Conversation_ChecksTooltip_Read", receipt)
        self.assertIn("self.item.info == nil && self.buttonNode.isUserInteractionEnabled", receipt)

    def test_russian_profile_and_receipt_fallbacks(self):
        strings = source("submodules/TelegramPresentationData/Sources/PresentationData.swift")
        self.assertIn('"PeerInfo.SavedMessagesTabTitle": "Избранное"', strings)
        self.assertIn("[Избранное]()", strings)
        for kind in ("Edit", "Seen", "Sent"):
            for when in ("Date", "TodayAt", "YesterdayAt"):
                key = f"Chat.PrivateMessage{kind}Timestamp.{when}"
                self.assertRegex(strings, '"' + re.escape(key) + '": "[А-Яа-яёЁ ]+%@"')

    def test_message_menu_has_one_heart_and_no_recording_action(self):
        from tools.simulator_interactions import check_message_menu_accessibility
        heart = {"AXIdentifier": "message-reaction.❤️", "AXLabel": "❤️",
                 "frame": {"x": 55, "y": 105, "width": 36, "height": 36}}
        check_message_menu_accessibility([heart])
        with self.assertRaisesRegex(AssertionError, "announced 2"):
            check_message_menu_accessibility([heart, dict(heart, AXIdentifier=None)])
        with self.assertRaisesRegex(AssertionError, "recording"):
            check_message_menu_accessibility([heart, {"AXLabel": "Stop Recording"}])

    def test_mini_player_requires_separate_labeled_targets(self):
        from tools.simulator_interactions import check_player_controls
        def button(name, x):
            return {"AXIdentifier": "media.header." + name, "AXLabel": name,
                    "frame": {"x": x, "y": 110, "width": 44, "height": 44}}
        play, rate, close = button("playPause", 16), button("rate", 284), button("close", 328)
        check_player_controls([play, rate, close])
        for invalid in ([], [close, close], [button("close", 327)], [dict(close, AXLabel="")],
                        [dict(close, frame=dict(close["frame"], height=43))]):
            with self.assertRaises(AssertionError):
                check_player_controls([play, rate, *invalid])

    def test_first_long_press_opens_full_menu(self):
        from unittest.mock import Mock, patch
        from tools import simulator_interactions as qa
        sim = Mock(appearance="light")
        with patch.object(qa, "open_chat", return_value={"frame": {"width": 180, "height": 50}}):
            qa.message_actions(sim)
        sim.hold_at.assert_called_once()
        sim.tap_at.assert_not_called()
        first = sim.wait.call_args_list[0].args[1]
        self.assertTrue(first({"AXLabel": "Reply"}))
        self.assertFalse(first({"AXLabel": "Copy"}))

    def test_profile_button_bounds(self):
        from tools.simulator_interactions import check_profile_targets
        call = {"AXLabel": "Call", "frame": {"x": 16, "y": 382, "width": 68, "height": 58}}
        more = {"AXLabel": "More", "frame": dict(call["frame"], x=92)}
        for changes in ({}, {"width": 40}, {"x": 80}, {"height": 70}):
            def check():
                check_profile_targets([call, dict(more, frame=dict(more["frame"], **changes))],
                                      (16, 382, 68, 58), (16, 448, 370, 44))
            if changes:
                self.assertRaises(AssertionError, check)
            else:
                check()

    def test_profile_geometry_fixture_uses_native_v2_avatar_open_path(self):
        from tools import simulator_interactions as qa
        from unittest.mock import Mock, call, patch
        sim=Mock(appearance="light")
        sim.wait.return_value={"frame":{"x":80,"y":250,"width":242,"height":44}}
        import tempfile,json
        with tempfile.TemporaryDirectory() as td:
            sim.output=Path(td)
            marker=sim.output/"ui-test-profile-route.json"
            sim.marker.return_value=marker
            def launch(screen,appearance,*args):
                marker.write_text(json.dumps(dict(screen=screen,requested="v2",controller="ProfileScreen",viewAttached=True,expandedRequested="--ui-test-profile-expanded" in args)))
            sim.launch_screen.side_effect=launch
            with patch.object(qa,"check_profile_targets"):
                qa.profile_music_and_avatar(sim)
            self.assertTrue((sim.output/"light-profile-music-expanded-target-route.json").is_file())
            wrong=json.loads(marker.read_text());wrong["controller"]="PeerInfoScreenImpl";marker.write_text(json.dumps(wrong))
            with self.assertRaises(AssertionError):
                qa.preserve_actual_profile_route(sim,marker,"wrong",True)
        self.assertEqual(sim.launch_screen.call_args_list,[
            call("chat:user:1001:profile","light","--ui-test-profile-v2"),
            call("chat:user:1001:profile","light","--ui-test-profile-v2","--ui-test-profile-expanded")])

    def test_profile_v2_music_can_be_above_action_row_but_never_overlap(self):
        from tools.simulator_interactions import check_profile_targets
        call={"AXLabel":"Call","frame":{"x":14,"y":318,"width":74,"height":73}}
        more={"AXLabel":"More","frame":{"x":314,"y":318,"width":74,"height":73}}
        check_profile_targets([call,more],(14,318,74,73),(80,268,242,44))
        with self.assertRaises(AssertionError):
            check_profile_targets([call,more],(14,318,74,73),(65,300,250,44))

    def test_connection_title_clears_both_button_groups(self):
        from tools.simulator_interactions import check_connection_title

        def element(label, x, width):
            return {"AXLabel": label, "frame": {"x": x, "y": 64, "width": width, "height": 44}}

        buttons = [element("Edit", 16, 55), element("Proxy", 254, 44), element("Add Story", 298, 44)]
        for label in ("Connecting...", "Updating...", "Waiting for network"):
            with self.subTest(label=label):
                check_connection_title(buttons + [element(label, 123, 108)])
        # Codemagic 44 exposed both the combined diagnostics button and its heading.
        combined = dict(element("Connecting...", 83.5, 147), AXUniqueId="connection.title")
        check_connection_title(buttons + [combined])
        with self.assertRaisesRegex(AssertionError, "more than once"):
            check_connection_title(buttons + [combined, element("Connecting...", 122.5, 108)])
        for x in (73, 105):
            with self.assertRaisesRegex(AssertionError, "crowded"):
                check_connection_title(buttons + [dict(element("Connecting...", x, 147), AXUniqueId="connection.title")])
        other_row = element("Updating...", 123, 108)
        other_row["frame"]["y"] = 200
        with self.assertRaisesRegex(AssertionError, "Missing header"):
            check_connection_title(buttons + [other_row])
        with self.assertRaisesRegex(AssertionError, "crowded"):
            check_connection_title(buttons[:2] + [element("Add Story", 230, 44), element("Updating...", 123, 108)])
        # QA 42 placed the final 15pt of the text inside Proxy.
        for x in (161, 98):
            with self.subTest(x=x), self.assertRaisesRegex(AssertionError, "crowded"):
                check_connection_title(buttons + [element("Connecting...", x, 108)])

    def test_connection_title_mirrors_spinner_and_actions(self):
        from tools.simulator_interactions import check_connection_title

        def element(label, x, width):
            return {"AXLabel": label, "frame": {"x": x, "y": 64, "width": width, "height": 44}}

        labels = ("تعديل", "الوكيل", "إضافة قصة")
        controls = [element(labels[0], 275, 60), element(labels[1], 70, 44), element(labels[2], 26, 44)]
        status = "جارٍ الاتصال"
        check_connection_title(controls + [element(status, 118, 120)], rtl=True, labels=labels, statuses=(status,))
        for x in (112, 130):
            with self.assertRaisesRegex(AssertionError, "crowded"):
                check_connection_title(controls + [element(status, x, 120)], rtl=True, labels=labels, statuses=(status,))

    def test_wakeup_manager_only_releases_paused_background_audio(self):
        manager = source("submodules/TelegramUI/Sources/SharedWakeupManager.swift")
        policy = manager.split("self.managedPausedInBackgroundPlayer =", 1)[1].split("mediaManager.audioSession.dropAll()", 1)[0]
        self.assertIn("mapToSignal", policy)
        self.assertIn("if !inForeground, let accountAndActive = accountAndActive, !accountAndActive.1", policy)
        self.assertIn("delay(0.5, queue: .mainQueue())", policy)
        self.assertIn("return .complete()", policy)
        self.assertEqual(manager.count("mediaManager.audioSession.dropAll()"), 1)

    def test_ai_fixture_peer_survives_postbox_round_trip(self):
        fixture = source("submodules/TelegramCore/Sources/Utils/TestOfflineFixture.swift")
        self.assertIn("photo.isEmpty ? nil : .personal(id)", fixture)
        self.assertRegex(fixture, r"fixtureUser\(1001, .*photo: profilePhoto\)")

    def test_send_animation_uses_saved_style_and_confirms_original(self):
        panel = source("submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelDictationAlwaysUse.swift")
        self.assertIn("entities: entities), chatStyle: style)", panel)
        failure = panel.split("private func failAISend", 1)[1].split("self.aiSendBypassPlainText", 1)[0]
        self.assertIn("panel.confirmOriginalAfterAIError", failure)
        self.assertLess(failure.index("self.canDeliver(aiSend, draft: aiSend.original) else"), failure.index("panel.sendButtonPressed()"))
        self.assertIn("self.alwaysAISettings == settings", failure)
        self.assertIn("defer { self.isSendingRewritten = false }", failure)

    def test_ai_send_checks_destination_and_draft_before_reveal_and_send(self):
        folder = "submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/"
        request = source(folder + "ChatTextInputPanelDictation.swift").split("final class AISend", 1)[1].split("enum RewriteError", 1)[0]
        for field in ("accountPeerId", "chatLocation", "currentSendAsPeerId", "subject",
                      "interfaceState.replyMessageSubject", "interfaceState.forwardMessageIds",
                      "interfaceState.forwardOptionsState", "interfaceState.sendMessageEffect"):
            self.assertIn("current." + field + " == ", request)
        panel = source(folder + "ChatTextInputPanelDictationAlwaysUse.swift")
        validation = panel.split("private func canDeliver", 1)[1].split("private func showRewrittenText", 1)[0]
        for condition in ("panel.view.window != nil", "request.matchesDestination(state)", "panel.inputTextState.content == draft"):
            self.assertIn(condition, validation)
        reveal, send = panel.split("private func showRewrittenText", 1)[1].split("private func sendRewritten", 1)
        self.assertLess(reveal.index("canDeliver(aiSend, draft: aiSend.original)"), reveal.index("updateTextInputStateAndMode"))
        self.assertLess(send.index("canDeliver(aiSend, draft: draft)"), send.index("panel.sendButtonPressed()"))

    def test_simulator_palettes(self):
        script = source("build-system/codemagic-sim-qa.sh")
        ui = source("submodules/TelegramUI/Sources/UITestScreens.swift")
        themes = re.search(r"for theme in ([^;]+); do", script)[1].split()
        self.assertEqual(len(set(themes)), 10)
        selector = source("submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift")
        rows = selector.split("let themeButtons:", 1)[1].split("for (builtin, title)", 1)[0]
        choices = re.findall(r'\(\.(\w+), ', rows)
        self.assertEqual(len(choices), len(set(themes)))
        self.assertEqual(set(choices), {re.search(f'case "{key}": builtin = \\.(\\w+)', ui)[1] for key in themes})
        for theme in themes:
            self.assertIn(f'case "{theme}": builtin =', ui)
        self.assertIn("trigger: .explicitNone", ui)

    def test_customization_verifies_rendered_theme_after_unforced_relaunch(self):
        from unittest.mock import Mock, patch
        from tools import simulator_interactions as qa

        self.assertIn((qa.customization, "customization"), qa.SIGNED_IN_TESTS)
        for appearance, expected in (("light", "Neutral Light"), ("dark", "Neutral Dark")):
            sim = Mock(appearance=appearance)
            with patch.object(qa.time, "sleep"):
                qa.customization(sim)
            self.assertNotIn("--ui-test-theme", sim.launch.call_args.args)
            self.assertIn("--ui-test-keep-data", sim.launch.call_args.args)
            self.assertEqual(sim.tap.call_count, 3)
            sim.input.assert_called_once()
            self.assertEqual(sim.input.call_args.args[0], "swipe")
            self.assertEqual(sim.wait.call_args_list[0].args[0], sim.wait.call_args_list[1].args[0])
            self.assertEqual([check.args[0] for check in sim.wait.call_args_list[2:]],
                             ["selected theme " + name for name in ("Classic White", "Classic Black", expected, expected)])
            for check in sim.wait.call_args_list[-2:]:
                predicate = check.args[1]
                self.assertTrue(predicate({"AXLabel": expected, "AXUniqueId": "theme.selected"}))
                self.assertFalse(predicate({"AXLabel": expected, "AXUniqueId": "theme.option"}))
                self.assertFalse(predicate({"AXLabel": "Classic", "AXUniqueId": "theme.selected"}))

    def test_ten_panel_changes_preserve_draft(self):
        from unittest.mock import Mock, patch
        from tools import simulator_interactions as qa

        sim = Mock(appearance="dark")
        sim.wait.return_value = {"frame": {"y": 200, "height": 80}}
        with patch.object(qa, "tap_composer_toggle") as toggle, patch.object(
                qa, "wait_for_keyboard", return_value={"frame": {"y": 300}}):
            # Before the keyboard appears, the field may still be at the bottom.
            from itertools import chain, repeat
            sim.wait.side_effect = chain([{"frame": {"y": 758, "height": 91}}], repeat(sim.wait.return_value))
            qa.keyboard_sticker_switch(sim)
            self.assertEqual(toggle.call_count, 10)
            self.assertEqual(sum(c.args[1] is qa.seeded_composer_draft for c in sim.wait.call_args_list), 12)
            sim.wait.side_effect = None
            sim.wait.return_value = {"frame": {"y": 230, "height": 80}}
            with self.assertRaisesRegex(AssertionError, "overlaps"):
                qa.keyboard_sticker_switch(sim)

    def test_switch_contrast(self):
        def luminance(rgb):
            values = [int(rgb[i:i+2], 16) / 255 for i in (0, 2, 4)]
            return sum(w * (v / 12.92 if v <= .04045 else ((v + .055) / 1.055)**2.4)
                       for v, w in zip(values, (.2126, .7152, .0722)))

        swift = source("submodules/TelegramPresentationData/Sources/MakePresentationTheme.swift")
        def colors(name):
            line = next(line for line in swift.splitlines() if f"let {name} = UIColor(rgb:" in line)
            return re.findall(r"0x([0-9A-Fa-f]{6})", line)

        def check(background, control):
            for pair in zip(background, control):
                low, high = sorted(map(luminance, pair))
                self.assertGreaterEqual((high + .05) / (low + .05), 3, pair)

        for name in ("surface", "highlighted", "raisedSurface", "switchTrack", "disclosure"):
            self.assertEqual(len(colors(name)), 4)
        for background in ("surface", "highlighted", "raisedSurface"):
            for control in ("switchTrack", "disclosure"):
                check(colors(background), colors(control))

        liquid = source("submodules/TelegramPresentationData/Sources/LiquidPresentationTheme.swift")
        def liquid_colors(name):
            line = next(line for line in liquid.splitlines() if f"self.{name} = UIColor(rgb:" in line)
            values = re.findall(r"0x([0-9A-Fa-f]{6})", line)
            self.assertEqual(len(values), 2)
            return values

        for background in ("surface", "groupedBackground"):
            check(liquid_colors(background), liquid_colors("controlOutline"))
        check(liquid_colors("accent"), liquid_colors("onAccent"))

    def test_player_tracks_accessibility_and_locale_changes(self):
        view = source("submodules/TelegramUI/Components/MediaPlaybackHeaderPanelComponent/Sources/MediaPlaybackHeaderPanelComponent.swift")
        for field in ("listsFontSize", "nameDisplayOrder", "dateTimeFormat", "reduceMotion"):
            self.assertIn(f"{field}: current.{field}", view)
        self.assertIn("panel.containerNode.updatePresentationData(component.presentationData)", view)
        header = source("submodules/TelegramUI/Components/MediaPlaybackHeaderPanelComponent/Sources/MediaNavigationAccessoryHeaderNode.swift")
        self.assertNotIn("self.closeButton.hitTestSlop", header)
        self.assertIn("let buttonWidth: CGFloat = 44.0", header)
        self.assertIn("x: closeX - buttonWidth", header)
        self.assertIn("let minHeight = size.height", header)

    def test_player_uses_glass_without_folder_tabs(self):
        header = source("submodules/TelegramUI/Components/HeaderPanelContainerComponent/Sources/HeaderPanelContainerComponent.swift")
        self.assertIn('hasPlayer && (style == .list || panels.count == 1) ? .floating : style', header)
        self.assertIn("UIAccessibility.isReduceTransparencyEnabled", header)
        self.assertIn("UIAccessibility.isDarkerSystemColorsEnabled", header)
        player = source("submodules/TelegramUI/Components/MediaPlaybackHeaderPanelComponent/Sources/MediaNavigationAccessoryHeaderNode.swift")
        self.assertIn("let progressInset = min(minHeight * 0.5, size.width * 0.5)", player)
        self.assertIn("size.width - progressInset * 2.0", player)

    def test_music_preview_is_transient(self):
        music = source("submodules/TelegramCore/Sources/TelegramEngine/Peers/SavedMusic.swift")
        prepare = music.split("public func preparePlayback", 1)[1].split("private func pushState", 1)[0]
        self.assertIn("self.count == nil, self.files.isEmpty, self.pendingMutations.isEmpty", prepare)
        self.assertNotIn("self.files =", prepare)
        self.assertIn("self.previewTrack = nil", music)
        manager = source("submodules/AccountContext/Sources/MediaManager.swift")
        self.assertIn("UInt32(bitPattern: messageId)", manager)

    def test_round_video_pause_uses_the_visible_player(self):
        from unittest.mock import Mock, patch
        from tools import simulator_interactions as qa

        screens = source("submodules/TelegramUI/Sources/UITestScreens.swift")
        self.assertNotIn("playlistControl(.playback(.pause)", screens)
        sim = Mock(appearance="light", output=Path("."))
        sim.wait.return_value = {"frame": {"x": 0, "y": 100, "width": 200, "height": 180}}
        with patch.object(qa, "check_playback"), patch.object(qa, "go_back"), patch.object(qa, "check_player_controls"):
            with patch.object(qa, "verify_music_output") as verify:
                qa.round_video_playback(sim)
                verify.assert_called_once_with(Path("light-round-video.stderr.log"), "round video")
        sim.wait_for_marker.assert_called_once_with(sim.marker.return_value, "chat:user:1003", 8)
        self.assertIn('case .paused = state.status.status', screens)
        self.assertIn('ui-test-paused.done', screens)
        pause = sim.tap.call_args_list[0].args[1]
        playing = {"AXIdentifier": "media.header.playPause", "AXLabel": "Pause"}
        paused = dict(playing, AXLabel="Play")
        self.assertTrue(pause(playing))
        self.assertFalse(pause(paused))
        self.assertFalse(pause(dict(playing, AXIdentifier="other")))
        checks = [call.args[1] for call in sim.wait.call_args_list if "paused" in call.args[0] and "list" not in call.args[0]]
        self.assertEqual(len(checks), 2)
        for check in checks:
            self.assertTrue(check(paused))
            self.assertFalse(check(playing))

    def test_round_video_tap_matches_upstream_fetch_and_toggle(self):
        video = source("submodules/TelegramUI/Components/Chat/ChatMessageInteractiveInstantVideoNode/Sources/ChatMessageInteractiveInstantVideoNode.swift")
        tap = video.split("private func activateVideoPlayback()", 1)[1].split("override", 1)[0]
        self.assertIn("if self.infoBackgroundNode.alpha.isZero", tap)
        self.assertIn("case .Remote = fetchStatus", tap)
        self.assertIn("fetchControl(.fetch)", tap)
        self.assertEqual(tap.count(".togglePlayPause"), 1)
        self.assertIn("openMessage", tap)

    def test_profile_defaults_respect_explicit_choices(self):
        settings = source("submodules/TelegramCore/Sources/GhostSettings.swift")
        for key in ("GhostProfileV2", "GhostProfileCover"):
            getter = settings.split(f'object(forKey: "{key}") == nil', 1)[1].split("set {", 1)[0]
            self.assertIn("return true", getter)
            self.assertIn(f'bool(forKey: "{key}")', getter)

    def test_playback_assets_and_scenarios(self):
        from tools import simulator_interactions as qa
        tests = {test.__name__ for test, _ in qa.SIGNED_IN_TESTS}
        for filename, scenario in (("profile.m4a", "profile_music_playback"), ("round.mp4", "round_video_playback")):
            self.assertIn(scenario, tests)
            media = Path(__file__).with_name(filename).read_bytes()
            self.assertIn(b"ftyp", media[:32])
            self.assertIn(b"mp4a", media)
            if filename.endswith("mp4"):
                self.assertIn(b"avc1", media)
        probe = source("submodules/TelegramUI/Sources/UITestScreens.swift")
        self.assertIn("state.status.soundEnabled && state.status.timestamp >= 0.5", probe)

    def test_failed_summary_releases_pending_message(self):
        summary = source("submodules/TelegramCore/Sources/TelegramEngine/Messages/Summarize.swift")
        self.assertNotIn("return .never()", summary)
        bubble = source("submodules/TelegramUI/Components/Chat/ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift")
        failure = bubble.split("engine.messages.summarizeMessage(", 1)[1].split("private func updateVisibility", 1)[0]
        self.assertLess(failure.index("summarizedMessageIds.remove"), failure.index("case .limitExceededPremium"))

    def test_ai_actions_are_bound_before_touch(self):
        screen = source("submodules/TelegramUI/Components/TextProcessingScreen/Sources/TextProcessingScreen.swift")
        update = screen.split("func update(component: ActionButtonsComponent,", 1)[1]
        for action in ("component.action?()", "component.sendAction?()", "component.longPressSendAction?("):
            self.assertLess(update.index("self.component = component"), update.index(action))

    def test_only_simulator_shutdown_allows_recovery(self):
        from tools.simulator_interactions import simulator_stopped
        for reason in ("phone | Shutdown | iPhone", "Current state: Shutting Down.", "is not booted"):
            self.assertTrue(simulator_stopped(reason))
        for reason in (None, "chat title did not appear", "playback paused", "tap timed out"):
            self.assertFalse(simulator_stopped(reason))

    def test_keyboard_runs_on_both_appearances_before_typing(self):
        import tempfile
        from unittest.mock import patch
        from tools import simulator_interactions as qa

        events = []
        def run(sim, test, appearance, screen=None):
            events.append((test.__name__, appearance))
            return {"passed": True}

        with tempfile.TemporaryDirectory() as output, patch.object(qa, "Simulator"), patch.object(qa, "run_test", run), patch("builtins.print"):
            with patch("sys.argv", ["qa", "--udid", "mock", "--bundle-id", "app", "--axe", "axe", "--output", output]):
                self.assertEqual(qa.main(), 0)
        self.assertEqual(len(set(events)), 2 * len(qa.SIGNED_IN_TESTS) + 1)
        for appearance in ("light", "dark"):
            for test in ("keyboard_sticker_switch", "sticker_panel_reply", "long_message_menu_with_keyboard"):
                self.assertLess(events.index((test, appearance)), events.index(("phone_entry", "light")))
