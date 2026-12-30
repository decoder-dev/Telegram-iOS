import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, call, patch

from tools.simulator_interactions import Simulator, gallery_photo, select_gallery_photo, visible_keyboard_key, seeded_composer_draft


class SimulatorInputTests(unittest.TestCase):
    def test_switch_waits_for_scroll_and_checks_the_result_of_one_tap(self):
        from tools import simulator_interactions as qa
        def row(y, value="Off"):
            return {"AXLabel": "Message Bookmarks with Tags", "AXValue": value,
                    "frame": {"x": 16, "y": y, "width": 370, "height": 52}}
        sim = Mock()
        sim.screen.side_effect = [[row(756)], [row(501, "On")]]
        samples = iter([row(620), row(501), row(501), row(501, "On")])
        def wait(description, predicate):
            sample = next(samples)
            self.assertTrue(predicate(sample), description)
            return sample
        sim.wait.side_effect = wait
        with patch.object(qa, "ux_next_viewport", return_value=(0, 0, 402, 874)), patch.object(qa.time, "sleep"):
            self.assertFalse(qa.ux_next_toggle(sim, "Message Bookmarks with Tags", True, hit="control"))
        sim.tap_at.assert_called_once_with(339.5, 527)
        self.assertEqual(sim.wait.call_count, 4)

    def test_switch_never_taps_a_moving_target(self):
        from tools import simulator_interactions as qa
        sim = Mock()
        def row(y):
            return {"AXLabel": "Simple Settings", "AXValue": "Off",
                    "frame": {"x": 16, "y": y, "width": 370, "height": 102}}
        sim.screen.return_value = [row(138)]
        sim.wait.side_effect = [row(y) for y in range(139, 145)]
        with patch.object(qa, "ux_next_viewport", return_value=(0, 0, 402, 874)), patch.object(qa.time, "sleep"):
            with self.assertRaisesRegex(AssertionError, "did not settle"):
                qa.ux_next_toggle(sim, "Simple Settings", True)
        sim.tap_at.assert_not_called()

    def test_qa96_switch_uses_actual_control_and_scrolls_past_home_indicator(self):
        from tools.simulator_interactions import switch_control_point
        top={"frame": {"x":16,"y":138,"width":370,"height":102}}
        low={"frame": {"x":16,"y":817,"width":370,"height":52}}
        self.assertEqual(switch_control_point(top,402,874),(339.5,189))
        self.assertEqual(switch_control_point(top,402,874,hit="body"),(201,189))
        self.assertIsNone(switch_control_point(low,402,874))
        self.assertIsNone(switch_control_point(low,402,874,hit="body"))

    def test_qa98_switch_body_and_control_each_use_one_physical_touch_and_stable_state(self):
        from tools import simulator_interactions as qa
        def node(value):
            return {"type":"Button","AXLabel":"Simple Settings","AXValue":value,"frame":{"x":16,"y":138,"width":370,"height":102}}
        for hit,before,after,point in (("body","Off","On",(201,189)),("control","On","Off",(339.5,189))):
            with self.subTest(hit=hit):
                sim=Mock()
                sim.screen.side_effect=[[node(before)],[node(after)]]
                sim.wait.side_effect=[node(before),node(after)]
                with patch.object(qa,"ux_next_viewport",return_value=(0,0,402,874)),patch("time.sleep"):
                    self.assertEqual(qa.ux_next_toggle(sim,"Simple Settings",after=="On",hit=hit),before=="On")
                sim.tap_at.assert_called_once_with(*point)
                self.assertEqual(sim.screen.call_count,2)

    def test_qa98_switch_does_not_retry_missing_or_reverted_semantic_state(self):
        from tools import simulator_interactions as qa
        node={"type":"Button","AXLabel":"Simple Settings","AXValue":"Off","frame":{"x":16,"y":138,"width":370,"height":102}}
        for timeout in (True,False):
            with self.subTest(timeout=timeout):
                sim=Mock()
                sim.screen.side_effect=[[node],[node]]
                if timeout:
                    sim.wait.side_effect=[node,AssertionError("confirmation timed out")]
                else:
                    sim.wait.side_effect=[node,dict(node,AXValue="On")]
                with patch.object(qa,"ux_next_viewport",return_value=(0,0,402,874)),patch("time.sleep"):
                    with self.assertRaises(AssertionError):
                        qa.ux_next_toggle(sim,"Simple Settings",True,hit="body")
                sim.tap_at.assert_called_once_with(201,189)

    def test_qa96_folder_menu_rejects_clipped_action_and_accepts_safe_44pt_rows(self):
        from tools.simulator_interactions import folder_menu_target
        def node(name,y): return {"type":"Button","AXLabel":name,"frame":{"x":166,"y":y,"width":220,"height":44}}
        tree=[node("Dismiss Context Menu",-242),node("Mute All",-38),node("Show Unread",6),node("Remove",50),node("Reorder Tabs",114)]
        self.assertIsNone(folder_menu_target(tree,402,874,64))
        for row in tree[1:]: row["frame"]["y"]+=130
        self.assertEqual(folder_menu_target(tree,402,874,64)["AXLabel"],"Show Unread")

    def test_qa96_first_reply_later_marker_only_retries_with_independent_capture_failure(self):
        import subprocess
        from contextlib import nullcontext
        from tools import simulator_interactions as qa
        for data, capture, disposable, attempts in ((b"",True,True,2),(b"x",True,True,1),(b"",False,True,1),(b"",True,False,1)):
            with self.subTest(data=data,capture=capture,disposable=disposable), tempfile.TemporaryDirectory() as directory:
                output=Path(directory)
                sim=Mock(output=output)
                sim.recording.return_value=nullcontext()
                sim.launch_screen.side_effect=RuntimeError("ui-test-screen.started did not confirm extras:messagesMore")
                (output/"dark-reply-later-preserves-draft.mp4").write_bytes(data)
                if capture: sim.snapshot.side_effect=subprocess.TimeoutExpired(["simctl","screenshot"],60)
                with patch("builtins.print"):
                    result=qa.run_signed_in(sim,qa.reply_later_preserves_draft,"dark","extras:messagesMore",disposable,output)
                self.assertFalse(result["passed"])
                self.assertEqual(sim.launch_screen.call_count,attempts)
                self.assertEqual(sim.seed.call_count,attempts-1)

    def test_phone_entry_restarts_only_after_disposable_simulator_shutdown(self):
        from tools import simulator_interactions as qa
        for disposable, failure, attempts in (
            (True, "axe describe-ui | Shutting Down | iPhone is not booted", 2),
            (False, "is not booted", 1),
            (True, "country code input missing", 1),
            (True, "axe describe-ui timed out", 1),
        ):
            with self.subTest(failure=failure, disposable=disposable), tempfile.TemporaryDirectory() as directory:
                sim = Mock()
                first = dict(scenario="light-phone-entry", passed=False, failure=failure)
                second = dict(first, failure="is not booted")
                with patch.object(qa, "run_test", side_effect=[first, second]) as run:
                    result = qa.run_signed_in(sim, qa.phone_entry, "light", None, disposable, Path(directory))
                self.assertIs(result, second if attempts == 2 else first)
                self.assertEqual(run.call_count, attempts)
                self.assertEqual(sim.ensure_ready.call_count, attempts - 1)
                sim.seed.assert_not_called()

    def test_archive_recording_retry_requires_empty_video_and_disposable_device(self):
        from tools import simulator_interactions as qa
        name = "light-archive-gestures"
        empty = f"{name}.mp4 is empty"
        for disposable, video, failure, attempts in (
            (True, b"", empty, 2), (False, b"", empty, 1),
            (True, b"recorded", empty, 1), (True, b"", "archive missing", 1),
        ):
            with self.subTest(disposable=disposable, failure=failure, video=video), tempfile.TemporaryDirectory() as directory:
                sim = Mock()
                output = Path(directory)
                (output / f"{name}.mp4").write_bytes(video)
                first = dict(scenario=name, passed=False, failure=failure)
                second = dict(first, failure="gesture failed")
                with patch.object(qa, "run_test", side_effect=[first, second]) as run:
                    result = qa.run_signed_in(sim, qa.archive_gestures, "light", "chats", disposable, output)
                self.assertIs(result, second if attempts == 2 else first)
                self.assertEqual(run.call_count, attempts)
                self.assertEqual(sim.seed.call_count, attempts - 1)

    def test_screenshot_timeout_restarts_complete_disposable_scenario(self):
        import subprocess
        from contextlib import nullcontext
        from tools import simulator_interactions as qa
        with tempfile.TemporaryDirectory() as directory:
            sim = Mock()
            sim.recording.return_value = nullcontext()
            sim.snapshot.side_effect = [subprocess.TimeoutExpired(["simctl", "screenshot"], 60), None]
            test = Mock(__name__="chat_profile_and_back")
            with patch("builtins.print"):
                result = qa.run_signed_in(sim, test, "light", "chats", True, Path(directory))
            self.assertTrue(result["passed"])
            self.assertEqual(test.call_count, 2)
            sim.ensure_ready.assert_called_once_with("light")
            self.assertTrue(Path(directory, "light-chat-profile-and-back-interruption.json").exists())

    def test_core_simulator_server_death_is_an_interruption(self):
        from tools.simulator_interactions import simulator_stopped
        self.assertTrue(simulator_stopped("domain=NSMachErrorDomain, code=-308: (ipc/mig) server died"))
        self.assertFalse(simulator_stopped("missing decoded PCM"))

    def test_interrupted_phone_restarts_scenario_but_does_not_mask_a_failure(self):
        from tools import simulator_interactions as qa

        for test in ("tabs_and_archive", "composer_paste", "chat_profile_and_back"):
            for failure, attempts in (("Device is not booted", 2), ("chat | Shutdown | iPhone", 2), ("unexpected title", 1)):
                name = "dark-" + test.replace("_", "-")
                first = {"scenario": name, "passed": False, "failure": failure}
                with self.subTest(test=test, failure=failure), tempfile.TemporaryDirectory() as output:
                    args = ["qa", "--udid", "qa-device", "--bundle-id", "app", "--axe", "axe",
                            "--output", output, "--appearance", "dark", "--scenarios", test]
                    with patch.dict("os.environ", BANANA_QA_CREATED_UDID="qa-device"), patch("sys.argv", args), \
                            patch.object(qa, "Simulator") as sim, patch.object(qa, "run_test", return_value=first) as run, \
                            patch("builtins.print"):
                        self.assertEqual(qa.main(), 1)
                        self.assertEqual(run.call_count, attempts)
                        self.assertEqual(Path(output, name + "-interruption.json").exists(), attempts == 2)
                        if attempts == 2:
                            sim.return_value.seed.assert_called_with(archive_gestures=False)

    def test_recovery_restores_media_lock_and_archive_fixtures(self):
        from tools import simulator_interactions as qa

        for test, seed in ((qa.profile_music_playback, {"media": True}), (qa.round_video_playback, {"media": True}),
                           (qa.news_feed, {"news": True}), (qa.news_hidden_without_premium, {"free_news": True}),
                           (qa.individual_chat_lock, {}),
                           (qa.tab_bar_scroll, {"archive_gestures": True}), (qa.chat_profile_and_back, {"archive_gestures": False})):
            with self.subTest(test=test), tempfile.TemporaryDirectory() as directory:
                sim = Mock()
                scenario = "light-" + test.__name__.replace("_", "-")
                first = dict(scenario=scenario, passed=False, failure="QA | Shutting Down | iPhone 17")
                second = dict(scenario=scenario, passed=True, failure=None)
                with patch.object(qa, "run_test", side_effect=[first, second]) as run:
                    Path(directory, scenario + ".mp4").touch()
                    result = qa.run_signed_in(sim, test, "light", "chats", True, Path(directory))
                self.assertEqual(result, second)
                self.assertEqual(run.call_args_list, [call(sim, test, "light", "chats")] * 2)
                self.assertTrue(Path(directory, scenario + ".interrupted").exists())
                sim.ensure_ready.assert_called_once_with("light")
                sim.seed.assert_called_once_with(**seed)
                self.assertEqual(sim.reset_test_keychain.call_count, int(test is qa.individual_chat_lock))

    def test_stalled_launch_requires_an_independent_simulator_timeout(self):
        import subprocess
        from contextlib import nullcontext
        from tools import simulator_interactions as qa
        for disposable, command, attempts in ((True, "screenshot", 2), (False, "screenshot", 1),
                                               (True, "describe-ui", 1), (True, None, 1)):
            with self.subTest(disposable=disposable, command=command), tempfile.TemporaryDirectory() as directory:
                sim = Mock()
                sim.recording.return_value = nullcontext()
                sim.launch_screen.side_effect = RuntimeError("ui-test-screen.started did not confirm chats")
                if command:
                    sim.snapshot.side_effect = subprocess.TimeoutExpired(["xcrun", "simctl", "io", "qa", command], 60)
                test = Mock(__name__="sticker_panel_reply")
                with patch("builtins.print"):
                    result = qa.run_signed_in(sim, test, "light", "chats", disposable, Path(directory))
                self.assertFalse(result["passed"])
                self.assertEqual(sim.launch_screen.call_count, attempts)
                self.assertEqual(sim.seed.call_count, attempts - 1)
                test.assert_not_called()

    def test_playback_marker_timeout_needs_failed_video_and_screenshot(self):
        import subprocess
        from contextlib import nullcontext
        from tools import simulator_interactions as qa
        for movie, timeout, attempts in ((b"", True, 2), (b"video", True, 1), (b"", False, 1)):
            with self.subTest(movie=movie, timeout=timeout), tempfile.TemporaryDirectory() as directory:
                sim = Mock(output=Path(directory))
                sim.recording.return_value = nullcontext()
                sim.wait.return_value = {"frame": {"x": 0, "y": 400, "width": 300, "height": 200}}
                sim.wait_for_marker.side_effect = RuntimeError("ui-test-playback.done did not confirm chat:user:1003")
                sim.marker.return_value = Path(directory, "ui-test-playback.done")
                Path(directory, "dark-round-video-playback.mp4").write_bytes(movie)
                if timeout:
                    def fail_final_capture(name):
                        if name.endswith("-round-video-playback"):
                            raise subprocess.TimeoutExpired(["simctl", "io", "qa", "screenshot"], 60)
                    sim.snapshot.side_effect = fail_final_capture
                with patch("builtins.print"):
                    result = qa.run_signed_in(sim, qa.round_video_playback, "dark", None, True, Path(directory))
                self.assertFalse(result["passed"])
                self.assertEqual(sim.launch_screen.call_count, attempts)
                if attempts == 2:
                    sim.seed.assert_called_once_with(media=True)

    def test_no_retry_on_playback_failure_or_personal_phone(self):
        from tools import simulator_interactions as qa
        for disposable, error in ((True, "missing decoded PCM"), (False, "device is not booted")):
            with self.subTest(error=error), tempfile.TemporaryDirectory() as directory:
                sim = Mock()
                first = dict(scenario="light-profile-music-playback", passed=False, failure=error)
                with patch.object(qa, "run_test", return_value=first) as run:
                    result = qa.run_signed_in(sim, qa.profile_music_playback, "light", None, disposable, Path(directory))
                self.assertEqual(result, first)
                run.assert_called_once()
                sim.seed.assert_not_called()
                sim.reset_test_keychain.assert_not_called()

    def test_long_press_waits_for_a_stationary_chat(self):
        from tools import simulator_interactions as qa
        sim = Simulator("device", "bundle", "axe", Path("."))
        sim.screen = Mock(side_effect=[{"frame": dict(x=x, y=140, width=320, height=80)}
                                       for x in (45, 0, 0)])
        sim.input = Mock()
        with patch.object(qa, "MARIA", return_value=True), patch("time.sleep"):
            qa.hold_seeded_chat(sim, lambda _: True)
        self.assertEqual(sim.screen.call_count, 3)
        sim.input.assert_called_once_with("touch", "-x", "160", "-y", "180", "--down", "--up", "--delay", "1.35")

    def test_shutdown_is_not_retried_as_a_missing_control(self):
        sim = Simulator("device", "bundle", "axe", Path("."))
        sim.screen = Mock(side_effect=[RuntimeError("Current state: Shutdown"), {"frame": dict(width=10, height=10)}])
        with self.assertRaisesRegex(RuntimeError, "Shutdown"):
            sim.wait("menu", lambda _: True)
        sim.screen.assert_called_once()

    def test_round_output_needs_pcm_and_active_clock(self):
        from tools.simulator_interactions import verify_music_output
        with tempfile.TemporaryDirectory() as output:
            log = Path(output, "round.stderr.log")
            for frames, clock in ((0, 0.52), (22049, 0.52), (22050, 0.0)):
                log.write_text(f"[SimulatorRound] renderedPCM={frames} hz=44100 clock={clock}")
                with patch("time.monotonic", side_effect=[0, 4]), self.assertRaises(AssertionError):
                    verify_music_output(log, "round video")
            log.write_text("[SimulatorRound] renderedPCM=23000 hz=44100 clock=0.51")
            verify_music_output(log, "round video")
            with patch("time.monotonic", side_effect=[0, 4]), self.assertRaises(AssertionError):
                verify_music_output(log)

    def test_release_runs_everything_except_round_video(self):
        from tools import simulator_interactions as qa
        def collect(options):
            events = []
            def run(sim, test, appearance, screen=None):
                events.append((test.__name__, appearance))
                return {"passed": True}
            with tempfile.TemporaryDirectory() as output, patch.object(qa, "Simulator"), patch.object(qa, "run_test", run), patch("builtins.print"):
                with patch("sys.argv", ["qa", "--udid", "mock", "--bundle-id", "app", "--axe", "axe", "--output", output] + options):
                    self.assertEqual(qa.main(), 0)
            return events
        release = collect(["--skip-round-video"])
        diagnostics = collect(["--scenarios", "round_video_playback"])
        self.assertEqual(diagnostics, [("round_video_playback", "light"), ("round_video_playback", "dark")])
        self.assertCountEqual(release + diagnostics, collect([]))

    def test_music_requires_pcm_and_rendering_clock_from_current_launch(self):
        from tools.simulator_interactions import verify_music_output
        first = "[SimulatorMusic] first PCM pts=0.0 frames=1024\n"
        clock = "[SimulatorMusic] clock=0.52 status=1\n"
        with tempfile.TemporaryDirectory() as output:
            log = Path(output, "music.stderr.log")
            for trace in (first, clock, first + clock.replace("0.52", "0.02"),
                          first + clock.replace("status=1", "status=2"), first.replace("1024", "0") + clock):
                log.write_text(trace)
                with patch("time.monotonic", side_effect=[0, 4]), self.assertRaises(AssertionError):
                    verify_music_output(log)
            log.write_text(first + clock)
            verify_music_output(log)

    def test_draft_requires_both_lines_in_the_composer(self):
        value = "A short draft\nA second line for the composer."
        self.assertTrue(seeded_composer_draft({"AXUniqueId": "chat.input", "AXValue": value}))
        for text in (value.splitlines()[0], value.replace("\n", " "), value + value):
            self.assertFalse(seeded_composer_draft({"AXUniqueId": "chat.input", "AXValue": text}))
        self.assertFalse(seeded_composer_draft({"AXUniqueId": "message.1", "AXValue": value}))

    def test_disconnect_only_restarts_a_complete_isolated_scenario(self):
        from tools.simulator_interactions import simulator_stopped
        self.assertTrue(simulator_stopped("axe swipe: Error: Mach port invalid, device disconnected"))
        self.assertFalse(simulator_stopped("expected swipe did not appear"))
        self.assertFalse(simulator_stopped("playback marker timed out"))

    def test_free_account_requires_live_tab_bar_in_same_snapshot(self):
        from tools import simulator_interactions as qa
        sim = Simulator("device", "bundle", "axe", Path("."))
        def tab(name):
            return {"AXLabel": name, "frame": {"width": 50, "height": 44}}
        with patch.object(qa, "MARIA", return_value=True), patch("time.sleep"):
            sim.screen = Mock(side_effect=[[tab("Chats")], [tab("Settings")], [tab("Chats")]])
            qa.news_hidden_without_premium(sim)
            self.assertEqual(sim.screen.call_count, 3)
        for tree in ([tab("News"), tab("Chats")], [tab("Settings")], []):
            sim.screen = Mock(return_value=tree)
            with self.assertRaises(AssertionError):
                sim.wait("News", qa.has_label("News"), absent=True, required=qa.has_label("Chats"), timeout=0)

    def test_round_video_is_first_audio_fixture(self):
        from tools import simulator_interactions as qa
        tests = [test for test, _ in qa.SIGNED_IN_TESTS]
        self.assertLess(tests.index(qa.round_video_playback), tests.index(qa.profile_music_playback))

    def test_playback_diagnostics_are_scoped_to_the_fixture(self):
        sim = Simulator("device", "bundle", "axe", Path("."))
        sim.run = Mock(return_value="bundle: 1234")
        sim.launch("--ui-test-screen", "chat:user:1001:profile", "--ui-test-playback")
        args = sim.run.call_args.args[0]
        self.assertTrue(any(arg.startswith("--stderr=") and arg.endswith("light-profile-music.stderr.log") for arg in args))
        sim.sample_playback_failure("round-video")
        self.assertEqual(sim.run.call_args.args[0][:2], ["/usr/bin/sample", "1234"])
        sim.launch("--ui-test-screen", "chats")
        self.assertIsNone(sim.playback_pid)
        self.assertFalse(any(arg.startswith("--stderr=") for arg in sim.run.call_args.args[0]))

    def test_audio_logs_follow_only_the_current_playback_launch(self):
        with tempfile.TemporaryDirectory() as directory:
            sim = Simulator("device", "bundle", "axe", Path(directory))
            sim.run = Mock(side_effect=["bundle: 4321", "audio events", RuntimeError("launch failed")])
            sim.launch("--ui-test-playback")
            sim.save_audio_diagnostics("round")
            args = sim.run.call_args.args[0]
            self.assertIn("processID == 4321 AND", args[args.index("--predicate") + 1])
            self.assertEqual(Path(directory, "round.coreaudio.log").read_text(), "audio events")
            with self.assertRaises(RuntimeError):
                sim.launch("--ui-test-playback")
            sim.save_audio_diagnostics("next")
            self.assertEqual(sim.run.call_count, 3)
            self.assertFalse(Path(directory, "next.coreaudio.log").exists())

    def test_keyboard_geometry_and_shift(self):
        for label, y, visible in [("q", 600, True), ("Q", 600, True), ("Q", 959, False),
                                  ("q", 850, False), ("w", 610, False)]:
            with self.subTest(label=label, y=y):
                self.assertEqual(visible_keyboard_key(
                    {"AXLabel": label, "frame": {"y": y, "height": 54}}, 874), visible)

    def test_reset_boots_before_applying_dark_appearance(self):
        sim = Simulator("device", "bundle", "axe", Path("."))
        sim.simctl = Mock()
        sim.reset_test_keychain("dark")
        self.assertEqual(sim.simctl.call_args_list, [
            call("terminate", "bundle", check=False, timeout=15),
            call("keychain", "reset"),
            call("bootstatus", "-b", timeout=150),
            call("ui", "appearance", "dark"),
        ])

    def test_boot_failure_prevents_followup_input(self):
        sim = Simulator("device", "bundle", "axe", Path("."))
        sim.simctl = Mock(side_effect=RuntimeError("device unavailable"))
        with self.assertRaisesRegex(RuntimeError, "device unavailable"):
            sim.ensure_ready("dark")
        sim.simctl.assert_called_once_with("bootstatus", "-b", timeout=150)

    def test_gallery_toggle_in_both_grids(self):
        for node, size, point in [
            ({"AXLabel": "Photo"}, 130, (117.5, 374.5)),
            ({"AXUniqueId": "attachments.select-item"}, 29, (19.5, 371.5)),
        ]:
            node["frame"] = dict(x=5, y=357, width=size, height=size)
            self.assertTrue(gallery_photo(node))
            sim = Mock()
            sim.wait.return_value = node
            select_gallery_photo(sim)
            sim.tap_at.assert_called_once_with(*point)
        self.assertFalse(gallery_photo({"AXLabel": "Photo", "frame": dict(width=30, height=30)}))
        self.assertFalse(gallery_photo({"AXLabel": "Video", "frame": dict(width=130, height=130)}))

    def test_clears_quarantine_and_retries_once(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            quarantine = Path(temporary_directory) / "axe.sock.quarantine.json"
            quarantine.write_text("{}", encoding="utf-8")
            simulator = Simulator("device", "bundle", "axe", Path(temporary_directory))
            error = RuntimeError(
                "Device input is quarantined; nothing was sent. Check the simulator, then delete "
                f"{quarantine} to allow input again."
            )
            with patch.object(Simulator, "run", side_effect=[error, "sent"]) as run:
                result = simulator.input("tap", "-x", "10", "-y", "20")
            self.assertEqual(result, "sent")
            self.assertEqual(run.call_count, 2)
            self.assertFalse(quarantine.exists())

    def test_does_not_repeat_input_that_may_have_been_sent(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            simulator = Simulator("device", "bundle", "axe", Path(temporary_directory))
            error = RuntimeError("Input stopped. Some input may have been sent; it was not repeated.")
            with patch.object(Simulator, "run", side_effect=error) as run:
                result = simulator.input("tap", "-x", "10", "-y", "20")
            self.assertEqual(result, "")
            run.assert_called_once()

    def test_continues_from_a_verified_partial_text_prefix(self):
        simulator = Simulator("device", "bundle", "axe", Path("."))
        observations = ({"AXValue": "start "}, {"AXValue": "start Reply "},
                        AssertionError("remaining keystrokes"), {"AXValue": "start Reply "},
                        {"AXValue": "start Reply draft"})
        with patch.object(simulator, "wait", side_effect=observations), patch.object(simulator, "input") as send:
            simulator.type_append(lambda node: True, "Reply draft")
        self.assertEqual([invocation.args for invocation in send.call_args_list], [
            ("type", "Reply draft"), ("type", "draft"),
        ])

    def test_delayed_keyboard_events_do_not_duplicate_a_suffix(self):
        simulator = Simulator("device", "bundle", "axe", Path("."))
        observations = ({"AXValue": ""}, {"AXValue": "Sec"}, {"AXValue": "Second line"})
        with patch.object(simulator, "wait", side_effect=observations), patch.object(simulator, "input") as send:
            simulator.type_append(lambda node: True, "Second line")
        send.assert_called_once_with("type", "Second line")

    def test_does_not_repeat_text_when_the_observed_input_is_not_a_prefix(self):
        simulator = Simulator("device", "bundle", "axe", Path("."))
        observations = ({"AXValue": "start"}, {"AXValue": "other"}, AssertionError("unexpected text"))
        with patch.object(simulator, "wait", side_effect=observations), patch.object(simulator, "input") as send:
            with self.assertRaisesRegex(AssertionError, "unexpected text"):
                simulator.type_append(lambda node: True, "Reply draft")
        send.assert_called_once_with("type", "Reply draft")

    def test_ui_test_launch_skips_system_permission_prompts(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            simulator = Simulator("device", "bundle", "axe", Path(temporary_directory))
            with patch.object(Simulator, "run", return_value="") as run:
                simulator.launch("--ui-test-keep-data", "--ui-test-screen", "chats")
            command = run.call_args.args[0]
            self.assertIn("--ui-test-skip-permission-prompts", command)


if __name__ == "__main__":
    unittest.main()
