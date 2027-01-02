"""Exercise the installed Telegram app with simulator touches and accessibility assertions."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import time
# Keep both direct script invocation and the workflow's tools.* imports working.
if __package__:
    from .signature_profile_accessibility import verify_gallery_scope, verify_profile_surface
else:
    from signature_profile_accessibility import verify_gallery_scope, verify_profile_surface


def descendants(tree):
    if isinstance(tree, list):
        for node in tree:
            yield from descendants(node)
    elif isinstance(tree, dict):
        if tree.get("hidden") is not True:
            yield tree
            yield from descendants(tree.get("children", []))


def has_id(identifier):
    return lambda node: identifier in (node.get("AXUniqueId"), node.get("AXIdentifier"))


def has_label(label, *, prefix=False):
    return lambda node: (node.get("AXLabel") or "").startswith(label) if prefix else node.get("AXLabel") == label


def has_text(text):
    return lambda node: any(text in str(node.get(key, "")) for key in ("AXLabel", "AXValue", "title"))


def frame(node):
    rect = node.get("frame") or {}
    return tuple(rect.get(key, 0) for key in ("x", "y", "width", "height"))


def check_message_menu_accessibility(tree):
    nodes = list(descendants(tree))
    if any(has_label("Stop Recording")(n) for n in nodes):
        raise AssertionError("Message menu announces an unrelated recording action")
    heart = [n for n in nodes if has_id("message-reaction.❤️")(n)]
    if len(heart) != 1:
        raise AssertionError("Expected one accessible Heart action")
    x, y, w, h = frame(heart[0])
    matches = 0
    for node in nodes:
        if (node.get("AXLabel") or "").replace("\ufe0f", "") == "❤":
            a, b, width, height = frame(node)
            if a <= x + w / 2 <= a + width and b <= y + h / 2 <= b + height:
                matches += 1
    if matches != 1:
        raise AssertionError(f"Heart announced {matches} times")


def check_profile_targets(tree, call_frame, music_frame):
    buttons = sorted(frame(n) for n in descendants(tree)
                     if n.get("AXLabel") in ("Call", "Video", "Mute", "Unmute", "Search", "More")
                     and abs(frame(n)[1] - call_frame[1]) < 2)
    if call_frame not in buttons:
        raise AssertionError("Call disappeared from the profile action row")
    right = 0
    for x, y, width, height in buttons:
        mx,my,mw,mh=music_frame
        overlap = min(x+width,mx+mw)>max(x,mx)+0.5 and min(y+height,my+mh)>max(y,my)+0.5
        if min(width, height) < 44 or x < right - 0.5 or overlap:
            raise AssertionError(f"Profile action too small or overlapping: {buttons}, music {music_frame}")
        right = x + width


class Simulator:
    def __init__(self, udid, bundle_id, axe, output):
        self.udid = udid
        self.bundle_id = bundle_id
        self.axe = str(axe)
        self.output = output
        self.appearance = "light"

    @staticmethod
    def run(command, *, check=True, timeout=60):
        result = subprocess.run(command, capture_output=True, text=True, timeout=timeout, encoding="utf-8")
        if check and result.returncode:
            raise RuntimeError(f"{' '.join(command)}: {result.stderr.strip() or result.stdout.strip()}")
        return result.stdout.strip()

    def simctl(self, name, *args, check=True, timeout=60):
        return self.run(["xcrun", "simctl", name, self.udid, *args], check=check, timeout=timeout)

    def input(self, *args, timeout=60):
        for attempt in range(3):
            try:
                return self.run([self.axe, *args, "--udid", self.udid], timeout=timeout)
            except RuntimeError as error:
                message = str(error)
                if "Input stopped. Some input may have been sent" in message:
                    # The next accessibility assertion checks an input that may have arrived.
                    print(message, flush=True)
                    return ""
                quarantine = re.search(r"delete (.+?\.sock\.quarantine\.json) to allow input again", message)
                if quarantine is not None and attempt < 2:
                    quarantine_path = Path(quarantine.group(1))
                    if quarantine_path.is_file():
                        quarantine_path.unlink()
                        print(f"Cleared AXe's stale simulator-input quarantine: {quarantine_path}", flush=True)
                        time.sleep(0.7)
                        continue
                if attempt >= 2 or "The input was refused. No input was sent." not in message:
                    raise
                time.sleep(0.7)

    def ensure_ready(self, appearance):
        # A keychain reset or a CoreSimulator service restart can leave the
        # disposable phone shut down. Never retry a partially delivered gesture.
        self.simctl("bootstatus", "-b", timeout=150)
        if appearance != self.appearance:
            self.simctl("ui", "appearance", "dark" if appearance in ("dark", "graphite", "halloween") else "light")
        self.appearance = appearance

    def reset_test_keychain(self, appearance):
        self.stop()
        self.simctl("keychain", "reset")
        self.appearance = None
        self.ensure_ready(appearance)

    def stop(self):
        try:
            self.simctl("terminate", self.bundle_id, check=False, timeout=15)
        except subprocess.TimeoutExpired as error:
            print(f"Simulator cleanup timed out: {error}", flush=True)

    def launch(self, *args):
        self.playback_pid = None
        diagnostics = []
        if "--ui-test-playback" in args:
            kind = "profile-music" if "chat:user:1001:profile" in args else "round-video"
            stderr = self.output.resolve() / f"{self.appearance}-{kind}.stderr.log"
            stderr.unlink(missing_ok=True)
            diagnostics = [f"--stderr={stderr}"]
        launch_output = self.run([
            "xcrun", "simctl", "launch", "--terminate-running-process", *diagnostics,
            self.udid, self.bundle_id, "--ui-test", *args, "--ui-test-skip-permission-prompts",
        ])

        match = re.fullmatch(re.escape(self.bundle_id) + r":\s*([1-9]\d*)", launch_output) if isinstance(launch_output, str) else None
        self.playback_pid = int(match[1]) if diagnostics and match else None

    def save_audio_diagnostics(self, name):
        # Collect the same Core Audio events for a passing track and a stalled
        # video. Limit the query to the current playback fixture on this Mac.
        pid = getattr(self, "playback_pid", None)
        if not pid:
            return
        predicate = (f'processID == {pid} AND (subsystem BEGINSWITH "com.apple.audio" '
                     'OR subsystem BEGINSWITH "com.apple.coremedia" OR senderImagePath ENDSWITH "/CoreAudio")')
        try:
            events = self.run(["/usr/bin/log", "show", "--style", "compact", "--info",
                               "--last", "90s", "--predicate", predicate], timeout=12)
            (self.output / f"{name}.coreaudio.log").write_text(events[-256000:], encoding="utf-8")
        except (OSError, RuntimeError, subprocess.TimeoutExpired, UnicodeError) as error:
            print(f"Audio diagnostics unavailable: {error}", flush=True)

    def sample_playback_failure(self, name):
        # Only sample our own launched simulator process. Diagnostics are optional.
        pid = getattr(self, "playback_pid", None)
        if not pid:
            return
        try:
            self.run(["/usr/bin/sample", str(pid), "2", "-file", str(self.output / f"{name}.sample.txt")],
                     timeout=12)
        except (OSError, RuntimeError, subprocess.TimeoutExpired) as error:
            print(f"Player sample unavailable: {error}", flush=True)

    def marker(self, name):
        data = Path(self.simctl("get_app_container", self.bundle_id, "data"))
        marker = data / "Documents" / name
        marker.unlink(missing_ok=True)
        return marker

    @staticmethod
    def wait_for_marker(marker, expected, timeout):
        deadline = time.monotonic() + timeout
        while not marker.is_file() or marker.read_text(encoding="utf-8") != expected:
            if time.monotonic() >= deadline:
                raise RuntimeError(f"{marker.name} did not confirm {expected}")
            time.sleep(1)

    def seed(self, *, news=False, free_news=False, archive_gestures=False, media=False, signature_motion=False):
        marker = self.marker("ui-test-login.done")
        arguments = ["--ui-test-fixture"]
        if signature_motion:
            arguments.append("--ui-test-signature-motion")
        if media:
            arguments.append("--ui-test-media")
            fixtures = Path(__file__).resolve().parents[1] / "Tests" / "SimulatorInteractions"
            for name in ("profile.m4a", "round.mp4"):
                (marker.parent / name).write_bytes((fixtures / name).read_bytes())
        if news:
            arguments.append("--ui-test-seed-news")
        elif free_news:
            arguments.append("--ui-test-seed-free-news")
        if archive_gestures:
            arguments.append("--ui-test-seed-archive-gestures")
        self.launch(*arguments)
        self.wait_for_marker(marker, "ok", 180)

    def launch_screen(self, screen, appearance, *launch_arguments):
        self.appearance = appearance
        marker = self.marker("ui-test-screen.started")
        theme = {"light": "day", "dark": "night"}.get(appearance, appearance)
        extra_arguments = ["--ui-test-reactions"] if screen == "chat:user:1001:keyboard" else []
        if screen == "chat:user:1001:keyboard":
            # The report log shows the server forcing the rich composer for the affected account.
            # Keep that path reproducible even when the QA fixture's server config omits the flag.
            extra_arguments.extend(["--ui-test-rich-input-mode", "1"])
        if screen == "chat:user:1001:ai-composer":
            extra_arguments.append("--ui-test-ai-composer")
        if screen == "change-phone-payment-required":
            extra_arguments.append("--ui-test-phone-payment-required")
        self.launch("--ui-test-keep-data", "--ui-test-theme", theme, "--ui-test-language", "en", "--ui-test-screen", screen,
                    *extra_arguments, *launch_arguments)
        self.wait_for_marker(marker, screen, 70)

    def screen(self, timeout=30):
        return json.loads(self.input("describe-ui", "--minimal-keys", timeout=timeout))

    def wait(self, description, predicate, *, absent=False, bottom=False, timeout=40, required=None, observe_read=None):
        deadline = time.monotonic() + timeout
        last_error = None
        while True:
            try:
                # A nonempty tree distinguishes disappearance from a failed accessibility read.
                remaining = max(1.0, deadline - time.monotonic())
                tree = self.screen(timeout=min(30.0, remaining))
                if observe_read is not None:
                    observe_read(tree)
                nodes = list(descendants(tree))
                candidates = [node for node in nodes if predicate(node) and frame(node)[2] > 0 and frame(node)[3] > 0]
                if not absent and candidates:
                    return max(candidates, key=lambda node: frame(node)[1]) if bottom else candidates[0]
                if absent and nodes and not candidates and (required is None or any(
                        required(node) and frame(node)[2] > 0 and frame(node)[3] > 0 for node in nodes)):
                    return None
            except (RuntimeError, ValueError, subprocess.TimeoutExpired) as error:
                if simulator_stopped(str(error)):
                    raise
                last_error = error
            if time.monotonic() >= deadline:
                expected = "disappear" if absent else "appear"
                raise AssertionError(f"{description} did not {expected}" + (f": {last_error}" if last_error else ""))
            time.sleep(0.7)

    def tap(self, description, predicate, *, bottom=False):
        x, y, width, height = frame(self.wait(description, predicate, bottom=bottom))
        self.tap_at(x + width / 2, y + height / 2)

    def tap_at(self, x, y):
        self.input("tap", "-x", str(round(x)), "-y", str(round(y)), "--tap-style", "simulator")

    def type_append(self, input_field, text):
        before = self.wait("focused input field", input_field).get("AXValue") or ""
        expected = before + text
        self.input("type", text)
        # AXe may have sent a prefix before reporting an interrupted input. Only
        # send a suffix after reading what was actually inserted in the editor.
        current = self.wait("text insertion", lambda node: input_field(node)
                            and (node.get("AXValue") or "") != before, timeout=40).get("AXValue") or ""
        if current != expected and current.startswith(before) and expected.startswith(current):
            # A successful AXe call can still be draining keyboard events.
            # Never duplicate the suffix while the accessibility value advances.
            try:
                self.wait("remaining keystrokes", lambda node: input_field(node)
                          and node.get("AXValue") == expected, timeout=3)
                return
            except AssertionError:
                observed = self.wait("settled input field", input_field).get("AXValue") or ""
                if observed == current:
                    self.input("type", expected[len(current):])
        self.wait("complete typed text", lambda node: input_field(node) and node.get("AXValue") == expected)

    def hold_at(self, x, y, *, duration=0.72):
        self.input("touch", "-x", str(round(x)), "-y", str(round(y)), "--down", "--up", "--delay", str(duration))

    def swipe_back(self, y):
        self.input("swipe", "--start-x", "4", "--start-y", str(round(y)), "--end-x", "275",
                   "--end-y", str(round(y)), "--duration", "0.35")

    def snapshot(self, name):
        target = self.output / f"{name}.png"
        for attempt in range(2):
            try:
                self.simctl("io", "screenshot", str(target))
                break
            except subprocess.TimeoutExpired:
                if attempt:
                    raise
                time.sleep(2)
        try:
            tree = self.screen()
        except (RuntimeError, ValueError, subprocess.TimeoutExpired) as error:
            (self.output / f"{name}.ax-error.txt").write_text(str(error), encoding="utf-8")
        else:
            (self.output / f"{name}.json").write_text(
                json.dumps(tree, ensure_ascii=False, indent=2), encoding="utf-8",
            )

    @contextmanager
    def recording(self, name):
        movie = self.output / f"{name}.mp4"
        log_path = self.output / f"{name}.recording.log"
        def stop(process):
            if process.poll() is None:
                process.send_signal(signal.SIGINT)
            try:
                process.wait(timeout=20)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()

        for _ in range(2):
            with log_path.open("wb") as log:
                process = subprocess.Popen(
                    ["xcrun", "simctl", "io", self.udid, "recordVideo", "--codec", "h264", "--force", str(movie)],
                    stdout=log,
                    stderr=subprocess.STDOUT,
                )
            deadline = time.monotonic() + 30
            while process.poll() is None and time.monotonic() < deadline:
                if b"Recording started" in log_path.read_bytes():
                    break
                time.sleep(0.15)
            else:
                stop(process)
                continue
            break
        else:
            raise RuntimeError(f"Recording did not start. See {log_path.name}")

        self.active_recording = name
        self.recording_started_monotonic = time.monotonic()
        try:
            yield
        finally:
            stop(process)
            self.active_recording = None
        if not movie.is_file() or movie.stat().st_size == 0:
            raise AssertionError(f"{movie.name} is empty")


SEARCH_OPEN = has_id("search.open")
SEARCH_FIELD = has_id("search.field")
INPUT = has_id("chat.input")
TITLE = has_id("chat.title")
ACCESSORY_CLOSE = has_id("chat.input.accessory.close")
ATTACHMENT = has_label("Send media")
FILE_TAB = has_label("File")
ALLOW_PHOTOS = has_label("Allow Full Access")
MARIA = has_label("Мария Козлова", prefix=True)
PHONE = has_id("Auth.PhoneEntry.PhoneNumberField")


def fixture_message(node):
    return (node.get("AXUniqueId") or "").startswith("message.") and has_text("Жду фотографий с поездки")(node)


def open_chat(sim):
    sim.tap("chat with Мария Козлова", MARIA)
    sim.wait("chat title", TITLE)
    sim.wait("chat attachment control", ATTACHMENT)
    return sim.wait("seeded incoming message", fixture_message)


def go_back(sim):
    sim.tap("Back navigation control", has_label("Back", prefix=True))


def phone_entry(sim):
    sim.launch()
    sim.wait("country code input", has_id("Auth.PhoneEntry.CountryCodeField"), timeout=45)
    sim.tap("phone number input", PHONE)
    sim.input("type", "415")
    sim.wait("phone number typed", lambda node: PHONE(node) and has_text("415")(node))
    sim.input("key", "42")  # USB keyboard Backspace
    sim.wait("phone number corrected", lambda node: PHONE(node) and has_text("41")(node) and not has_text("415")(node))


def tabs_and_archive(sim):
    sim.tap("Contacts tab", has_label("Contacts"), bottom=True)
    sim.wait("Invite Friends in the Contacts tab", has_label("Invite Friends"))
    sim.wait("contact Мария Козлова", MARIA)
    sim.tap("Settings tab", has_label("Settings"), bottom=True)
    sim.wait("Settings Devices row", has_label("Devices"))
    sim.tap("Chats tab", has_label("Chats"), bottom=True)
    sim.tap("Archived Chats", has_label("Archived Chats", prefix=True))
    archived_conversation = has_label("Заметки о поездке", prefix=True)
    dismiss_intro = has_label("Got it")
    archive = sim.wait("archive or first-visit tutorial", lambda node: archived_conversation(node) or dismiss_intro(node))
    if dismiss_intro(archive):
        sim.tap("dismiss the archive tutorial", dismiss_intro)
    sim.wait("archived fixture conversation", archived_conversation)
    go_back(sim)
    sim.wait("main chat list after archive", MARIA)


def archived_peer_search(sim):
    # A non-contact with only an archived conversation. No server is available
    # to rescue the search if the local index wrongly drops archived users.
    open_chat_list_search(sim,"open global search")
    sim.tap("focus search", SEARCH_FIELD)
    result = has_label("Robin Park", prefix=True)
    for query in ("robin", "tripfixture"):
        sim.type_append(SEARCH_FIELD, query)
        sim.wait("unlocked archived user for " + query, result)
        if query == "robin":
            sim.tap("clear archived name", has_id("search.clear"))
            sim.wait("previous archived result removed", result, absent=True)
    sim.tap("open archived chat from username search", result)
    sim.wait("archived conversation opened", lambda node: TITLE(node) and has_text("Robin Park")(node))
    sim.wait("archived history available", has_text("Offline search fixture"))


def search(sim):
    open_chat_list_search(sim,"search at the top of the chat list")
    field = sim.wait("active search field", SEARCH_FIELD)
    _, y, _, _ = frame(field)
    if not 0 < y < 180:
        raise AssertionError(f"Search is outside the top navigation: y={y}")
    sim.tap("active search field", SEARCH_FIELD)
    sim.type_append(SEARCH_FIELD, "bananagram")
    sim.wait("query typed in search field", lambda node: SEARCH_FIELD(node) and has_text("bananagram")(node))
    sim.wait("local BananaGram result", has_label("Команда BananaGram", prefix=True))
    sim.tap("clear search", has_id("search.clear"))
    sim.wait("query cleared", lambda node: SEARCH_FIELD(node) and not has_text("bananagram")(node))
    sim.tap("close search", lambda node: has_id("search.cancel")(node) or has_label("Cancel")(node))
    sim.wait("active search field after closing", SEARCH_FIELD, absent=True)
    reveal_chat_list_search(sim,"top search placeholder restored")


def chat_list_overscroll(sim):
    chat = frame(sim.wait("first-page fixture chat", MARIA))
    x, y = chat[0] + chat[2] / 2, chat[1] + chat[3] / 2
    sim.input("swipe", "--start-x", str(round(x)), "--start-y", str(round(y)),
              "--end-x", str(round(x)), "--end-y", str(round(y + 150)), "--duration", "0.5")
    edit = frame(sim.wait("chat list Edit button after pulling down", has_label("Edit")))
    bottom = edit[1] + edit[3]
    sim.wait("search close to the chat list title after the pull",
             lambda node: SEARCH_OPEN(node) and bottom - 8 <= frame(node)[1] <= bottom + 32)


def direct_sticker_playback(sim):
    sim.wait("Lottie advances, stays paused and resumes", has_label("Lottie playback verified"))
    sim.wait("Lottie never advances while paused", has_label("Lottie changed while paused"), absent=True)


def change_phone_payment_required(sim):
    sim.wait("SMS fee warning", has_label("SMS Fee"))
    sim.wait("session preserved explanation", has_text("Your current number and session are still active"))
    sim.simctl("io", "screenshot", str(sim.output / "sms-fee-alert.png"))
    sim.tap("cancel paid verification", has_label("Cancel"))
    sim.wait("existing account still shows its chats", MARIA)


def check_connection_title(tree, *, rtl=False, labels=("Edit", "Proxy", "Add Story"), statuses=("Connecting...", "Updating...", "Waiting for network")):
    # This offline fixture has three trailing buttons. Measure the title and
    # button targets in the same snapshot, including room for the 22pt spinner.
    nodes = list(descendants(tree))

    def header_frame(*labels, row=None):
        for node in nodes:
            x, y, width, height = frame(node)
            if node.get("AXLabel") not in labels or width <= 0 or height <= 0:
                continue
            if row is None or y <= row <= y + height:
                return x, y, width, height
        raise AssertionError(f"Missing header element {' or '.join(labels)}")

    edit = header_frame(labels[0])
    row = edit[1] + edit[3] / 2
    actions = [header_frame(label, row=row) for label in labels[1:]]
    x, _, width, _ = header_frame(*statuses, row=row)
    titles = [node for node in nodes if node.get("AXLabel") in statuses
              and frame(node)[2] > 0 and frame(node)[3] > 0
              and frame(node)[1] <= row <= frame(node)[1] + frame(node)[3]]
    if len(titles) != 1:
        raise AssertionError("Connection status exposed more than once to VoiceOver")
    left_group, right_group = (actions, [edit]) if rtl else ([edit], actions)
    left = x - max(button[0] + button[2] for button in left_group)
    right = min(button[0] for button in right_group) - (x + width)
    # Once diagnostics become available the single button frame includes
    # both the text and the 44 pt indicator target. A plain heading does not.
    if not has_id("connection.title")(titles[0]):
        if rtl:
            right -= 22 + 6
        else:
            left -= 22 + 6
    if min(left, right) < 3:
        raise AssertionError(f"Connection title crowded by buttons (left {left:.1f}pt, right {right:.1f}pt)")


def tab_bar_scroll(sim):
    chats = has_label("Chats")
    _, top, _, height = frame(sim.wait("Chats tab", chats, bottom=True))
    def drag(start, end):
        sim.input("swipe", "--start-x", "180", "--start-y", str(start),
                  "--end-x", "180", "--end-y", str(end), "--duration", "0.55")
    drag(570, 180)
    sim.wait("compact tab with a 44pt target",
             lambda node: chats(node) and frame(node)[1] >= top - 8 and 44 <= frame(node)[3] < height)
    time.sleep(0.6)
    drag(200, 590)
    sim.wait("full tab restored on reverse scroll",
             lambda node: chats(node) and abs(frame(node)[1] - top) <= 1 and frame(node)[3] == height)
    check_connection_title(sim.screen())


def archive_gestures(sim):
    archive = has_label("Archived Chats", prefix=True)
    victor = has_label("Виктор Кравцов", prefix=True)
    edit = frame(sim.wait("chat list Edit button", has_label("Edit")))
    top = edit[1] + edit[3]

    def visible(predicate):
        return lambda node: predicate(node) and top < frame(node)[1] < top + 630

    def swipe(start_x, start_y, end_x, end_y, duration):
        sim.input("swipe", "--start-x", str(round(start_x)), "--start-y", str(round(start_y)),
                  "--end-x", str(round(end_x)), "--end-y", str(round(end_y)), "--duration", str(duration))

    # Start inside the avatar and the camera's activation zone while the list is stationary.
    x, y, width, height = frame(sim.wait("visible first chat", visible(MARIA)))
    time.sleep(0.7)
    avatar_x, avatar_y = x + 38, y + height / 2
    swipe(avatar_x, avatar_y, avatar_x, avatar_y - 125, 0.55)
    sim.wait("list moved upward from the avatar",
             lambda node: MARIA(node) and frame(node)[1] < y - 36)

    # Return using a vertical drag starting inside the list even when the
    # first conversation has already scrolled above the navigation bar.
    return_y = top + 220
    swipe(x + width / 2, return_y, x + width / 2, return_y + 330, 0.32)
    sim.wait("archive returned to the top", visible(archive))

    # A full swipe commits the trailing Archive action without assuming it is exposed in AX.
    x, y, width, height = frame(sim.wait("conversation to archive", visible(victor)))
    swipe(x + width - 34, y + height / 2, x + 14, y + height / 2, 0.6)
    sim.wait("archived conversation leaves the main list", visible(victor), absent=True)
    sim.tap("open archive to verify the conversation moved", visible(archive))
    archive_contents = lambda node: victor(node) or has_label("Got it")(node)
    if has_label("Got it")(sim.wait("archived chat or archive introduction", archive_contents)):
        sim.tap("dismiss the archive introduction", has_label("Got it"))
    sim.wait("conversation present in the archive", victor)
    go_back(sim)

    x, y, width, height = frame(sim.wait("archive row to hide", visible(archive)))
    swipe(x + width - 34, y + height / 2, x + 14, y + height / 2, 0.6)
    sim.wait("archive row hidden by its swipe action", visible(archive), absent=True)
    x, y, width, height = frame(sim.wait("first chat with archive hidden", visible(MARIA)))
    swipe(x + width / 2, y + height / 2, x + width / 2, y + height / 2 + 200, 0.6)
    sim.wait("hidden archive revealed by pulling down", visible(archive))
    swipe(x + width / 2, y + height / 2 + 170, x + width / 2, max(top + 10, y - 22), 0.6)
    sim.wait("temporarily revealed archive hides on scrolling up", visible(archive), absent=True)


def chat_profile_and_back(sim):
    message = open_chat(sim)
    _, y, _, height = frame(message)
    sim.snapshot(f"{sim.appearance}-chat-title-before-profile")
    sim.tap("chat title opens profile", TITLE)
    sim.wait("Profile call action", has_label("Call", prefix=True))
    go_back(sim)
    sim.wait("chat attachment control after returning from profile", ATTACHMENT)
    sim.wait("chat title restored after returning from profile", TITLE)
    sim.snapshot(f"{sim.appearance}-chat-title-after-profile")
    sim.swipe_back(min(y + height / 2, 650))
    sim.wait("main chat list after swipe back", MARIA)
    sim.wait("chat title after swipe back", TITLE, absent=True)


def preserve_actual_profile_route(sim,marker,stem,expanded):
    deadline=time.monotonic()+16
    while not marker.is_file():
        if time.monotonic()>=deadline:
            raise AssertionError("Actual visible V2 profile route marker absent")
        time.sleep(.25)
    proof=json.loads(marker.read_text(encoding="utf-8"))
    expected={"screen":"chat:user:1001:profile","requested":"v2","controller":"ProfileScreen","viewAttached":True,"expandedRequested":expanded}
    if proof!=expected or proof.get("viewAttached") is not True or proof.get("expandedRequested") is not expanded:
        raise AssertionError("Wrong actual visible V2 profile route provenance")
    (sim.output/f"{stem}-route.json").write_text(json.dumps(proof),encoding="utf-8")


def profile_music_and_avatar(sim):
    appearance = sim.appearance
    music = has_label("Simulator Profile Track QA Artist")
    call = has_label("Call")

    # Force the actual V2 production route, and request its real avatar-open
    # parameter for the expanded variant. Legacy GhostProfileCover is not read by V2.
    for expanded in (False, True):
        extra=("--ui-test-profile-v2","--ui-test-profile-expanded") if expanded else ("--ui-test-profile-v2",)
        route_marker=sim.marker("ui-test-profile-route.json")
        sim.launch_screen("chat:user:1001:profile",appearance,*extra)
        identifier = "PeerInfo.ProfileMusic.Expanded" if expanded else "PeerInfo.ProfileMusic"
        variant = has_id(identifier)
        music_frame = frame(sim.wait(f"music in {identifier}", lambda node: music(node) and variant(node), timeout=85))
        if min(music_frame[2:]) < 44:
            raise AssertionError(f"Music control is smaller than 44pt in {identifier}: {music_frame}")
        call_frame = frame(sim.wait("profile call button", call))
        check_profile_targets(sim.screen(), call_frame, music_frame)
        stem=f"{appearance}-profile-music-{'expanded' if expanded else 'compact'}-target"
        preserve_actual_profile_route(sim,route_marker,stem,expanded)
        sim.snapshot(stem)

    # Both actual expanded appearances must keep readable nav controls at the
    # largest accessibility text size + Increase Contrast. Disposable only.
    if appearance in ("light","dark") and os.environ.get("BANANA_QA_CREATED_UDID")==sim.udid:
        capture_expanded_profile_xl_contrast(sim)


def capture_expanded_profile_xl_contrast(sim):
    appearance=sim.appearance
    name=f"{appearance}-profile-music-expanded-xl-contrast"
    # The workflow explicitly sets large/disabled before the interaction suite.
    # Restore both even if launch, geometry, trait or screenshot asserts fail.
    try:
        sim.simctl("ui","content_size","accessibility-extra-extra-extra-large")
        sim.simctl("ui","increase_contrast","enabled")
        marker=sim.marker("ui-test-traits.json")
        route_marker=sim.marker("ui-test-profile-route.json")
        sim.launch_screen("chat:user:1001:profile",appearance,"--ui-test-profile-v2","--ui-test-profile-expanded")
        traits=json.loads(marker.read_text(encoding="utf-8"))
        if (traits.get("screen")!="chat:user:1001:profile"
                or traits.get("largestText") is not True or traits.get("highContrast") is not True):
            raise AssertionError("Expanded profile did not render with actual largest text + contrast traits")
        (sim.output/f"{name}-traits.json").write_text(json.dumps(traits),encoding="utf-8")
        music=sim.wait("actual expanded profile music under XL + contrast",
                       lambda n: has_id("PeerInfo.ProfileMusic.Expanded")(n) and has_label("Simulator Profile Track QA Artist")(n),timeout=45)
        music_frame=frame(music)
        if min(music_frame[2:])<44:
            raise AssertionError(f"Expanded XL profile music target below 44pt: {music_frame}")
        check_profile_targets(sim.screen(),frame(sim.wait("XL profile call action",has_label("Call"))),music_frame)
        preserve_actual_profile_route(sim,route_marker,name,True)
        sim.snapshot(name)
    finally:
        try:
            sim.simctl("ui","content_size","large")
        finally:
            sim.simctl("ui","increase_contrast","disabled")


def check_playback(sim, marker, screen, name):
    try:
        sim.wait_for_marker(marker, screen, 20)
    finally:
        trace = marker.with_name("ui-test-player-events.log")
        if trace.exists():
            (sim.output / f"{sim.appearance}-{name}.events.log").write_bytes(trace.read_bytes())
            trace.unlink()
        log = marker.with_name("ui-test-player.log")
        if log.exists():
            (sim.output / f"{sim.appearance}-{name}.playback.log").write_bytes(log.read_bytes())


def verify_music_output(log, name="profile music"):
    # A running player clock alone can come from a silent synchronizer.
    deadline = time.monotonic() + 3
    while True:
        lines = log.read_text(encoding="utf-8", errors="replace") if log.exists() else ""
        pcm = re.search(r"\[SimulatorMusic\] first PCM pts=\S+ frames=[1-9]\d*\b", lines)
        clock = re.search(r"\[SimulatorMusic\] clock=([0-9]+(?:\.[0-9]+)?) status=1\b", lines)
        if name == "round video":
            output = re.search(r"\[SimulatorRound\] renderedPCM=(\d+) hz=44100 clock=([0-9]+(?:\.[0-9]+)?)\b", lines)
            if output and int(output.group(1)) >= 22050 and float(output.group(2)) >= 0.5:
                return
        if pcm and clock and float(clock.group(1)) >= 0.5:
            return
        if time.monotonic() >= deadline:
            raise AssertionError(f"{name} missing decoded PCM or advancing audio output")
        time.sleep(0.1)


def profile_music_playback(sim):
    screen = "chat:user:1001:profile"
    sim.launch_screen(screen, sim.appearance, "--ui-test-playback")
    marker = sim.marker("ui-test-playback.done")
    track = has_label("Simulator Profile Track QA Artist")
    sim.wait("profile track before avatar expansion settles", track)
    time.sleep(1.0)
    sim.tap("play the synthetic profile track", track)
    check_playback(sim, marker, screen, "profile-music")
    verify_music_output(sim.output / f"{sim.appearance}-profile-music.stderr.log")


def check_player_controls(tree):
    nodes = list(descendants(tree))
    controls = []
    for name in ("playPause", "rate", "close"):
        matches = [n for n in nodes if has_id("media.header." + name)(n) and frame(n)[2] > 0]
        if len(matches) != 1:
            raise AssertionError(f"Expected one visible {name} control, got {len(matches)}")
        target = matches[0]
        x, y, width, height = frame(target)
        if min(width, height) < 44 or not (target.get("AXLabel") or "").strip():
            raise AssertionError(f"Small or unlabeled {name} control: {frame(target)}")
        if any(min(x + width, a + w) > max(x, a) and min(y + height, b + h) > max(y, b)
               for a, b, w, h in controls):
            raise AssertionError(f"Overlapping player controls: {controls} and {frame(target)}")
        controls.append(frame(target))


def round_video_playback(sim):
    screen = "chat:user:1003"
    sim.launch_screen(screen, sim.appearance, "--ui-test-playback")
    marker = sim.marker("ui-test-playback.done")
    pause_marker = sim.marker("ui-test-paused.done")
    def incoming_video(node):
        return (node.get("AXUniqueId") or "").startswith("message.") and frame(node)[3] > 100

    sim.wait("incoming round video", incoming_video)
    # Capture the muted preview separately from the audible tap and re-read
    # its bounds after the initial chat transition.
    sim.wait("mini-player before tapping the muted preview", has_id("media.header.playPause"), absent=True)
    sim.snapshot(f"{sim.appearance}-round-video-preview")
    x, y, width, height = frame(sim.wait("round video after chat transition", incoming_video))
    sim.tap_at(x + min(width / 2, height / 2 + 12), y + height / 2)
    check_playback(sim, marker, screen, "round-video")
    toggle = has_id("media.header.playPause")
    sim.tap("pause the playing round video", lambda node: toggle(node) and has_label("Pause")(node))
    paused = lambda node: toggle(node) and has_label("Play")(node)
    sim.wait_for_marker(pause_marker, screen, 8)
    verify_music_output(sim.output / f"{sim.appearance}-round-video.stderr.log", "round video")
    sim.wait("round video paused in the chat", paused)
    sim.snapshot(f"{sim.appearance}-round-video-paused")
    go_back(sim)
    sim.wait("chat list while the recording is paused", MARIA)
    close = has_id("media.header.close")
    sim.wait("mini-player after leaving the chat", close)
    sim.wait("mini-player remains paused", paused)
    time.sleep(0.5)
    check_player_controls(sim.screen())
    sim.snapshot(f"{sim.appearance}-mini-player")
    sim.tap("close only the mini-player", close)
    sim.wait("mini-player closed", close, absent=True)
    sim.wait("chat list remains available", MARIA)
    sim.snapshot(f"{sim.appearance}-mini-player-closed")


def saved_chats_and_links(sim):
    back = frame(sim.wait("Back in the Saved Messages navigation", has_label("Back", prefix=True)))
    chats_tab = lambda node: has_label("Chats")(node) and frame(node)[1] < 200
    links_tab = has_label("Links")
    links = frame(sim.wait("Links tab in Saved Messages", links_tab))
    if back[1] + back[3] > links[1] + 8:
        raise AssertionError(f"Saved Messages navigation overlaps the tabs: {back} and {links}")
    # The neighboring pane can stay loaded one screen-width to the left.
    visible_chat = lambda node: MARIA(node) and frame(node)[0] + frame(node)[2] > 0
    sim.wait("saved chat from Мария Козлова", visible_chat)
    sim.tap("switch Saved Messages to Links", links_tab)
    sim.wait("saved chat row leaves view in Links", visible_chat, absent=True)
    sim.tap("switch Saved Messages to Chats", chats_tab)
    sim.wait("saved chat appears again", visible_chat)
    go_back(sim)
    sim.wait("regular chat list after leaving Saved Messages", has_label("Edit"))


def without_vpn_settings(sim):
    status = frame(sim.wait("connection status", has_label("Connection Status"), timeout=85))
    switch = sim.wait("Connect Without VPN switch", has_label("Connect Without VPN"))
    switch_frame = frame(switch)
    if (switch.get("AXValue") or "").lower() != "off":
        raise AssertionError("Connect Without VPN must be off before the user opts in")
    if switch_frame[1] < status[1] + status[3] - 2:
        raise AssertionError(f"Connect Without VPN overlaps the connection status: {switch_frame} vs {status}")
    manual_proxy = frame(sim.wait("manual proxy switch", has_label("Use Proxy")))
    if manual_proxy[1] < switch_frame[1] + switch_frame[3]:
        raise AssertionError("The automatic connection switch must be above the manual proxy controls")


def extras_navigation(sim):
    previous_bottom = 0
    for title in ("Appearance", "Chat List and Folders", "Tab Bar", "Profile and Effects", "Account Order"):
        row = frame(sim.wait(title, has_label(title, prefix=True)))
        if row[1] < previous_bottom - 1 or row[3] < 44:
            raise AssertionError(f"Invalid settings row for {title}: {row} after {previous_bottom}")
        previous_bottom = row[1] + row[3]
    sim.tap("Tab Bar preferences", has_label("Tab Bar", prefix=True))
    sim.wait("Calls Tab preference", has_label("Calls Tab", prefix=True))
    go_back(sim)
    sim.wait("returned to the extras menu", has_label("Chat List and Folders", prefix=True))


def favorite_settings(sim):
    # Use the label side, never the switch. An interrupted run may have already pinned it.
    calls = has_label("Calls Tab", prefix=True)
    def menu():
        x, y, w, h = frame(sim.wait("Calls Tab row", calls))
        sim.hold_at(x + w * 0.22, y + h / 2, duration=0.9)
        return sim.wait("favorite action", lambda n: n.get("AXLabel") in ("Add to Favorites", "Remove from Favorites"))

    sim.tap("Tab Bar preferences", has_label("Tab Bar", prefix=True))
    before = sim.wait("current Calls Tab switch", calls).get("AXValue")
    action = menu()
    if has_label("Remove from Favorites")(action):
        sim.tap("clear interrupted pin", has_label("Remove from Favorites"))
        sim.wait("dismissed favorite menu", has_label("Remove from Favorites"), absent=True, required=calls)
        menu()
    sim.tap("pin Calls Tab", has_label("Add to Favorites"))
    sim.wait("closed favorite menu", has_label("Add to Favorites"), absent=True, required=calls)
    go_back(sim)
    sim.tap("open favorite settings", has_label("Favorites"))
    sim.wait("pinned setting", has_label("Calls Tab"))
    sim.snapshot(f"{sim.appearance}-favorite-settings-menu")
    sim.tap("jump to pinned setting", has_label("Calls Tab"))
    sim.wait("tab page opened", has_label("Contacts Tab", prefix=True))
    if sim.wait("unchanged Calls Tab switch", calls).get("AXValue") != before:
        raise AssertionError("Pinning changed the Calls Tab preference")
    menu()
    sim.tap("unpin Calls Tab", has_label("Remove from Favorites"))
    sim.wait("dismissed unpin menu", has_label("Remove from Favorites"), absent=True, required=calls)
    go_back(sim)
    sim.tap("reopen favorite settings", has_label("Favorites"))
    sim.wait("empty favorites help", has_label("Touch and hold a BananaGram setting", prefix=True))
    sim.tap("close favorites", has_label("Cancel"))


def settings_and_saved_messages(sim):
    sim.wait("Devices in the Settings group", has_label("Devices"))
    sim.tap("Saved Messages in Settings", has_label("Saved Messages"))
    sim.wait("Saved Messages opens from Settings", lambda node: (
        has_id("chat.title")(node) and has_label("Saved Messages")(node)
    ) or has_label("Links")(node))
    go_back(sim)
    sim.wait("Settings group after returning", has_label("Devices"))


def reply_and_cancel(sim):
    x, y, width, height = frame(open_chat(sim))
    sim.hold_at(x + width - 28, y + height * 0.62)
    sim.tap("Reply in the message actions menu", has_label("Reply"))
    close = frame(sim.wait("close button on the reply row", ACCESSORY_CLOSE))
    editor = frame(sim.wait("editor beneath the reply row", INPUT))
    if min(close[2:]) < 44:
        raise AssertionError(f"Reply close target smaller than 44 pt: {close}")
    if close[1] + close[3] > editor[1] + 8:
        raise AssertionError(f"Reply row overlaps the editor: {close} and {editor}")
    sim.tap("reply editor", INPUT)
    sim.type_append(INPUT, "reply draft")
    draft = lambda node: INPUT(node) and has_text("reply draft")(node)
    sim.wait("reply draft typed", draft)
    sim.tap("clear the reply", ACCESSORY_CLOSE)
    sim.wait("reply row disappeared", ACCESSORY_CLOSE, absent=True)
    sim.wait("draft survives clearing the reply", draft)


def composer(sim):
    open_chat(sim)
    # The editor view is created lazily when the empty input field gets focus.
    x, y, width, height = frame(sim.wait("attachment control beside the empty input", ATTACHMENT))
    sim.tap_at(x + width + 30, y + height / 2)
    sim.type_append(INPUT, "simulator qaz")
    sim.wait("first typed draft", lambda node: INPUT(node) and has_text("simulator qaz")(node))
    sim.input("key", "42")  # USB keyboard Backspace
    # Simulator hardware Shift+Return can send the message instead of inserting
    # a newline. Paste the newline through the same UI used by the user.
    subprocess.run(["xcrun", "simctl", "pbcopy", sim.udid], input="\nsecond line", text=True, check=True, timeout=15)
    x, y, width, height = frame(sim.wait("focused composer", INPUT))
    sim.hold_at(x + min(width - 8, 100), y + height / 2)
    sim.tap("paste multiline suffix", has_label("Paste"))
    draft = lambda node: INPUT(node) and has_text("simulator qa\nsecond line")(node)
    sim.wait("edited multiline draft", draft)
    go_back(sim)
    sim.wait("chat list after saving draft", MARIA)
    open_chat(sim)
    sim.wait("draft restored on reopening the chat", draft)


def cold_peer_drafts(sim):
    """Real UI writes, two independent peers, no sends, process restart, no reseeding."""
    peers = (("Мария Козлова", 1001, "qa draft for maria"), ("Виктор Кравцов", 1002, "qa draft for victor"))
    for peer, _, draft in peers:
        sim.tap("open " + peer, has_label(peer, prefix=True))
        sim.wait("verified draft destination", lambda n: TITLE(n) and has_text(peer)(n))
        x, y, width, height = frame(sim.wait("attachment control", ATTACHMENT))
        sim.tap_at(x + width + 30, y + height / 2)
        sim.type_append(INPUT, draft)
        sim.wait("only this peer's draft", lambda n: INPUT(n) and n.get("AXValue") == draft)
        go_back(sim)
        reveal_chat_list_search(sim,"returned to chats")
    for peer, peer_id, draft in peers:
        sim.launch_screen(f"chat:user:{peer_id}", sim.appearance)
        sim.wait("correct peer after restart", lambda n: TITLE(n) and has_text(peer)(n))
        exact = lambda n: INPUT(n) and n.get("AXValue") == draft
        sim.wait("exact persisted draft", exact)
        sent = lambda n: str(n.get("AXUniqueId") or n.get("AXIdentifier") or "").startswith("message.") and any(
            has_text(text)(n) for _, _, text in peers)
        sim.wait("draft not committed to history", sent, absent=True, required=exact)
        sim.snapshot(f"{sim.appearance}-cold-draft-{peer_id}")


def automatic_ai_composer(sim):
    editor = has_id("chat.ai-editor")
    fix = has_label("Fix")
    enable = has_label("Always use in this chat", prefix=True)
    def always_use(value):
        return lambda node: enable(node) and str(node.get("AXValue")).lower() in (("1", "on") if value else ("0", "off"))

    def change_style(enabled):
        sim.wait("automatic editing switch before toggling", always_use(not enabled))
        # The section slides up when the result arrives. Tap the settled row.
        time.sleep(0.8)
        sim.tap("toggle automatic editing", always_use(not enabled))
        sim.wait("automatic editing switch reflects the new setting", always_use(enabled))

    send = has_label("Send")
    attachment = sim.wait("chat attachment control", ATTACHMENT)
    x, y, width, height = frame(attachment)
    sim.tap_at(x + width + 30, y + height / 2)
    detail = " the simulator checks that editing and sending preserve the entire text, including this longer sentence that wraps across three lines."
    first_draft = "ai first draft." + detail
    sim.type_append(INPUT, first_draft)
    sim.tap("AI Editor", editor)
    sim.tap("Fix grammar", fix)
    change_style(True)
    sim.snapshot(f"{sim.appearance}-automatic-ai-style-enabled")
    sim.tap("Apply edited draft", has_label("Apply"))
    sim.wait("AI output was applied to the composer", lambda node: INPUT(node) and node.get("AXValue") == "Edited: " + first_draft)
    sim.tap("Send manually edited draft", send, bottom=True)
    sim.wait("manual AI result sent exactly once", lambda node: not INPUT(node) and has_text("Edited: ai first draft")(node))
    sim.wait("manual result was not edited again", has_text("Edited: Edited: ai first draft"), absent=True)

    def type_draft(text):
        x, y, width, height = frame(sim.wait("attachment control", ATTACHMENT))
        sim.tap_at(x + width + 30, y + height / 2)
        sim.type_append(INPUT, text)

    def message(text):
        return lambda node: (node.get("AXUniqueId") or "").startswith("message.") and has_text(text)(node)

    type_draft("ai automatic draft")
    sim.tap("Send new draft", send, bottom=True)
    try:
        sim.wait("automatically edited message", message("Edited: ai automatic draft"))
    finally:
        data = Path(sim.simctl("get_app_container", sim.bundle_id, "data"))
        flags = data / "Documents" / "ui-test-ai.log"
        if flags.exists():
            (sim.output / f"{sim.appearance}-automatic-ai.log").write_bytes(flags.read_bytes())
    type_draft("ai offline failure")
    sim.tap("Send with offline AI", send, bottom=True)
    original = has_label("Send Original")
    sim.wait("offline confirmation", original)
    sim.wait("offline draft was not sent", message("ai offline failure"), absent=True)
    sim.snapshot(f"{sim.appearance}-automatic-ai-offline")
    sim.tap("Cancel sending original", has_label("Cancel"))
    sim.wait("original draft remains", lambda node: INPUT(node) and has_text("ai offline failure")(node))
    sim.tap("Retry with offline AI", send, bottom=True)
    sim.tap("Send original explicitly", original)
    sim.wait("original was sent", message("ai offline failure"))

    type_draft("ai editing disabled." + detail)
    sim.tap("Reopen AI Editor", editor)
    change_style(False)
    sim.tap("Close the editor without applying", has_label("Close"))
    sim.tap("Send with automatic editing disabled", send, bottom=True)
    sim.wait("message after disabling auto AI", message("ai editing disabled"))
    sim.wait("no AI output after disabling", message("Edited: ai editing disabled"), absent=True)


def visible_keyboard_key(node, screen_height):
    # iOS retains offscreen keys in the accessibility tree during dismissal.
    _, y, _, height = frame(node)
    return (node.get("AXLabel") or "").lower() == "q" and 0 < y < y + height <= screen_height


def wait_for_keyboard(sim, description):
    def key_in_window(node):
        return visible_keyboard_key(node, screen_height)
    tree = sim.screen()
    screen_height = max((frame(n)[3] for n in descendants(tree)
                         if n.get("type") == "Application"), default=0)
    if not screen_height:
        raise AssertionError("Missing application bounds for keyboard check")
    return sim.wait(description, key_in_window)


def tap_composer_toggle(sim, description, predicate):
    # AX publishes the final frame before the keyboard finishes its slide.
    # Wait for the button to settle, then tap once at its live position.
    first = frame(sim.wait(description, predicate, bottom=True))
    time.sleep(0.55)
    current = frame(sim.wait(description, predicate, bottom=True))
    if abs(current[1] - first[1]) > 1:
        time.sleep(0.4)
    sim.tap(description, predicate, bottom=True)


def sticker_panel_reply(sim):
    stickers = has_label("Stickers")
    keyboard = has_label("Keyboard")
    pack = has_label("QA Pack ", prefix=True)

    def visible_pack(node):
        x, y, width, height = frame(node)
        return pack(node) and 24 <= x <= 300 and y > 0 and width > 0 and height > 0

    def wait_for_message_above(description, control):
        boundary = frame(sim.wait(description, control, bottom=True))[1]
        sim.wait("last message above the composer", lambda node: fixture_message(node)
                 and frame(node)[1] >= 0 and frame(node)[1] + frame(node)[3] <= boundary + 6)

    open_chat(sim)
    tap_composer_toggle(sim, "open stickers from the composer", stickers)
    sim.wait("keyboard toggle while stickers are showing", keyboard, bottom=True)
    sim.wait("compact sticker pack thumbnails", lambda node: visible_pack(node) and frame(node)[3] <= 30)
    wait_for_message_above("visible attachment control", ATTACHMENT)
    tap_composer_toggle(sim, "return to the text keyboard", keyboard)

    x, y, width, height = frame(sim.wait("incoming message after switching back", fixture_message))
    sim.hold_at(x + width - 28, y + height * 0.62)
    sim.tap("Reply in the message actions menu", has_label("Reply"))
    sim.wait("reply is in the composer", ACCESSORY_CLOSE)
    tap_composer_toggle(sim, "open stickers while replying", stickers)
    _, toggle_y, _, toggle_height = frame(sim.wait("keyboard toggle while replying", keyboard, bottom=True))
    wait_for_message_above("reply strip above the sticker panel", ACCESSORY_CLOSE)

    _, compact_y, _, compact_height = frame(sim.wait("compact pack row while replying", visible_pack))
    pack_y = str(round(compact_y + compact_height / 2))
    composer_bottom = toggle_y + toggle_height
    # The row collapses shortly after a swipe. Read accessibility while the finger is moving.
    with ThreadPoolExecutor(max_workers=1) as gestures:
        swipe = gestures.submit(
            sim.input, "swipe", "--start-x", "270", "--start-y", pack_y,
            "--end-x", "82", "--end-y", pack_y, "--duration", "8", "--delta", "8",
        )
        sim.wait("expanded pack thumbnails below the composer", lambda node: visible_pack(node)
                 and frame(node)[3] >= 55 and frame(node)[1] >= composer_bottom - 2, timeout=18)
        swipe.result()
    sim.wait("keyboard toggle after browsing packs", keyboard, bottom=True)
    wait_for_message_above("reply strip after browsing packs", ACCESSORY_CLOSE)
    sim.wait("pack row returns to its compact height", lambda node: visible_pack(node) and frame(node)[3] <= 30)
    tap_composer_toggle(sim, "return to text input with the reply active", keyboard)
    sim.wait("reply stays active after the keyboard switch", ACCESSORY_CLOSE)
    key = wait_for_keyboard(sim, "keyboard restored before closing the reply")
    reply = sim.wait("reply still present after keyboard settles", ACCESSORY_CLOSE)
    if frame(reply)[1] + frame(reply)[3] > frame(key)[1]:
        raise AssertionError("Keyboard covers the reply close button")
    sim.tap("close the reply", ACCESSORY_CLOSE)
    sim.wait("reply closed", ACCESSORY_CLOSE, absent=True)
    tap_composer_toggle(sim, "reopen stickers after closing the reply", stickers)
    sim.wait("compact sticker packs after closing the reply", visible_pack)


def composer_paste(sim):
    open_chat(sim)
    value = "Simulator paste check"
    subprocess.run(["xcrun", "simctl", "pbcopy", sim.udid], input=value, text=True, check=True, timeout=15)
    x, y, width, height = frame(sim.wait("attachment control beside the empty composer", ATTACHMENT))
    sim.tap_at(x + width + 30, y + height / 2)
    input_x, input_y, input_width, input_height = frame(sim.wait("focused composer", INPUT))
    sim.hold_at(input_x + min(35, input_width / 2), input_y + input_height / 2)
    sim.wait("Paste action above the empty composer", has_label("Paste"))
    sim.tap("paste into the composer", has_label("Paste"))
    sim.wait("pasted text in the composer", lambda node: INPUT(node) and has_text(value)(node))


def local_channel_news(sim):
    team = has_label("Команда BananaGram")
    design = has_label("Дизайн-сообщество")
    first = sim.wait("latest channel post and VoiceOver preview",
                     lambda node: team(node) and has_text("Алексей: макеты обновлены")(node))
    second = sim.wait("second subscribed channel", design)
    if frame(first)[1] >= frame(second)[1]:
        raise AssertionError("Subscriptions are not ordered by latest post")
    sim.wait("archived channel excluded from local news", has_text("Заметки о поездке"), absent=True)
    sim.wait("private conversation excluded from local news", MARIA, absent=True)
    sim.tap("open local post", design)
    sim.wait("selected channel message", has_text("Новые идеи для интерфейса"))
    go_back(sim)
    sim.wait("local feed restored after navigation", team)


def news_hidden_without_premium(sim):
    sim.wait("free account chat list loaded", MARIA)
    # A slow AX read or a blank tree must never pass as an absent Premium tab.
    sim.wait("News tab on a free account", has_label("News"), absent=True, required=has_label("Chats"))


def news_feed(sim):
    news_tab = has_label("News")
    deny_permission = has_label("Don’t Allow")
    for _ in range(3):
        control = sim.wait("News tab or first-launch permission prompt", lambda node: news_tab(node) or deny_permission(node))
        if news_tab(control):
            break
        x, y, width, height = frame(control)
        sim.tap_at(x + width / 2, y + height / 2)
    sim.tap("open News from the tab bar", news_tab, bottom=True)
    recommended_post = has_text("Сегодня созвон в 11:00.")
    sim.wait("For you opens with the recommended post", recommended_post)
    sim.wait("sample update announcement is absent", has_text("Новости BananaGram"), absent=True)
    sim.tap("open the Added feed", has_label("Added"))
    sim.wait("Added shows the subscribed channel post", has_text("Новые идеи для интерфейса"))
    sim.tap("return to For you", has_label("For you"))
    sim.wait("recommended post is visible again", recommended_post)

    sim.tap("return to Chats", has_label("Chats"), bottom=True)
    sim.wait("chat list restored before reopening News", MARIA)
    sim.tap("reopen the preloaded News tab", news_tab, bottom=True)
    sim.wait("recommended post stays available after reopening News", recommended_post)


def chat_list_edit(sim):
    sim.tap("start editing the chat list", has_label("Edit"))
    sim.wait("Done in selection mode", has_label("Done"))
    sim.tap("finish editing the chat list", has_label("Done"))
    sim.wait("Edit after closing selection mode", has_label("Edit"))


def message_actions(sim):
    message = open_chat(sim)
    x, y, width, height = frame(message)
    sim.hold_at(x + width / 2, y + height / 2)
    # A hold on text must enter message actions directly. Copy also
    # exists in the old quick-selection bar and cannot distinguish them.
    sim.wait("Reply after holding message text", has_label("Reply"))
    sim.wait("Copy alongside the message actions", has_label("Copy"))
    sim.wait("Select in the message actions menu", has_label("Select"))
    sim.snapshot(f"{sim.appearance}-message-actions-on-text")
    sim.tap("Select the message", has_label("Select"))
    sim.wait("message action menu closed", has_label("Copy"), absent=True)
    sim.wait("attachment control replaced by selection toolbar", ATTACHMENT, absent=True)


def forward_to_user(sim):
    # A single recipient tap must open the target with a loaded forward.
    # Never press Send or retry a gesture if a transition is slow.
    message_actions(sim)
    sim.tap("forward the selected message", has_label("Forward"), bottom=True)
    target = has_label("Виктор Кравцов", prefix=True)
    sim.tap("choose the recipient once", target)
    sim.wait("recipient chat title", lambda node: TITLE(node) and target(node))
    sim.wait("loaded single-message forward", has_label("Forward Message"))
    sim.wait("dismissible forward preview", ACCESSORY_CLOSE)
    sim.snapshot(f"{sim.appearance}-first-forward-preview")
    sim.tap("discard the unsent forward", ACCESSORY_CLOSE)
    sim.tap("confirm cancellation of the forward", has_label("Cancel Forwarding"))
    sim.wait("forward preview dismissed", ACCESSORY_CLOSE, absent=True)


def attachment_picker(sim):
    open_chat(sim)
    sim.tap("attachment button", ATTACHMENT)
    def file_source(node):
        return (node.get("AXLabel") or "").casefold() == "select from files"

    def select_file_tab():
        choice = sim.wait("File tab or system photo access prompt", lambda node: FILE_TAB(node) or ALLOW_PHOTOS(node))
        if ALLOW_PHOTOS(choice):
            grant_photo_access(sim)
            choice = sim.wait("File tab after granting photo access", FILE_TAB)
        x, y, width, height = frame(choice)
        sim.tap_at(x + width / 2, y + height / 2)

    select_file_tab()
    result = sim.wait("file picker source or system photo access prompt", lambda node: file_source(node) or ALLOW_PHOTOS(node))
    if ALLOW_PHOTOS(result):
        grant_photo_access(sim)
        select_file_tab()
    sim.wait("file picker source", file_source)


def gallery_photo(node):
    # MediaGrid exposes one VoiceOver button per photo, while the legacy
    # picker exposes the checkmark itself. Exclude the small toolbar icons.
    _, _, width, height = frame(node)
    return has_id("attachments.select-item")(node) or (
        has_label("Photo")(node) and min(width, height) >= 44 and abs(width - height) <= 2
    )


def select_gallery_photo(sim):
    candidate = sim.wait("photo selection control or photo access prompt",
                         lambda node: gallery_photo(node) or ALLOW_PHOTOS(node))
    if ALLOW_PHOTOS(candidate):
        grant_photo_access(sim)
    photo = sim.wait("selectable gallery photo", gallery_photo)
    x, y, width, height = frame(photo)
    if has_id("attachments.select-item")(photo):
        sim.tap_at(x + width / 2, y + height / 2)
    else:
        # MediaPickerGridCellLayer.checkFrame is 29pt square with a 3pt inset.
        # A center tap opens the preview instead of selecting the photo.
        sim.tap_at(x + width - 17.5, y + 17.5)


def gallery_selection(sim):
    open_chat(sim)
    sim.tap("show the attachment gallery", ATTACHMENT)
    select_gallery_photo(sim)
    counter = has_id("attachments.selected")
    count_button = frame(sim.wait("gallery counter reads one selected photo",
                                  lambda node: counter(node) and has_label("1 Selected")(node)))
    close_button = frame(sim.wait("close attachment gallery", has_label("Close")))
    if close_button[0] + close_button[2] > count_button[0]:
        raise AssertionError(f"Gallery counter overlaps Close: {close_button} and {count_button}")
    send = frame(sim.wait("gallery send button", has_label("Send")))
    emoji = frame(sim.wait("caption emoji switch", has_label("Emoji")))
    if min(*send[2:], *emoji[2:]) < 44 or emoji[0] + emoji[2] > send[0]:
        raise AssertionError(f"Caption buttons too small or overlapping: {emoji}, {send}")


def long_message_menu_with_keyboard(sim):
    sim.wait("focused editor with the seeded draft", lambda node: INPUT(node) and has_text("A short draft")(node))
    wait_for_keyboard(sim, "keyboard visible before opening message actions")
    def edited_message():
        return frame(sim.wait("outgoing edited fixture message",
                              lambda node: (node.get("AXUniqueId") or "").startswith("message.") and
                              has_text("Как идёт работа над новым дизайном")(node)))

    def open_edited_menu():
        x, y, width, height = edited_message()
        sim.hold_at(x + width - 28, y + height * 0.62)
        return frame(sim.wait("message actions above the keyboard", has_label("Reply")))

    x, y, width, height = edited_message()
    sim.hold_at(x + width * 0.35, y + height * 0.34)
    reply = frame(sim.wait("Reply after a hold on text with keyboard open", has_label("Reply")))
    sim.wait("Copy in the full message menu", has_label("Copy"))
    sim.snapshot(f"{sim.appearance}-message-actions-keyboard")
    sim.wait("message actions contain editing", has_label("Edit"))
    heart = has_id("message-reaction.❤️")
    reaction = frame(sim.wait("heart in the classic reaction strip", heart))
    check_message_menu_accessibility(sim.screen())
    if reaction[1] + reaction[3] > reply[1]:
        raise AssertionError(f"Reaction strip overlaps Reply: {reaction} and {reply}")
    sim.tap("select Heart from the offline reaction fixture", heart)
    sim.wait("reaction tap dismissed the message actions", has_label("Reply"), absent=True)

    reply = open_edited_menu()
    x = reply[0] + reply[2] / 2
    y = reply[1] + reply[3] / 2
    sim.input("swipe", "--start-x", str(round(x)), "--start-y", str(round(y)),
              "--end-x", str(round(x)), "--end-y", str(round(max(95, y - 180))), "--duration", "0.5")
    sim.wait("Select remains reachable in the tall message menu", has_label("Select"))


def seeded_composer_draft(node):
    return INPUT(node) and node.get("AXValue") == "A short draft\nA second line for the composer."


def keyboard_sticker_switch(sim):
    editor = seeded_composer_draft
    # The first AXe read after boot can consume an entire 30 s subprocess timeout.
    # Allow a second complete read before any gesture, without relaxing draft checks.
    def check_clearance(field, key):
        if frame(field)[1] + frame(field)[3] > frame(key)[1]:
            raise AssertionError("Draft overlaps the first row of keys")

    sim.wait("native composer with the seeded draft", editor, timeout=75)
    key = wait_for_keyboard(sim, "keyboard is visible before switching panels")
    # The first snapshot can precede keyboard presentation. Measure the editor
    # after the keys appear, just as we do on each subsequent return.
    check_clearance(sim.wait("draft above the presented keyboard", editor), key)
    stickers = has_label("Stickers")
    keyboard = has_label("Keyboard")
    for index in range(5):
        tap_composer_toggle(sim, "switch to sticker panel", stickers)
        sim.wait("toggle for returning to keyboard", keyboard, bottom=True)
        sim.wait("both lines preserved in sticker mode", editor)
        if index == 0:
            sim.snapshot(f"{sim.appearance}-draft-stickers")
        tap_composer_toggle(sim, "restore the system keyboard", keyboard)
        key = wait_for_keyboard(sim, "visible first keyboard row")
        field = sim.wait("unchanged draft after switch", editor)
        check_clearance(field, key)
    sim.snapshot(f"{sim.appearance}-keyboard-sticker-switch")


def customization(sim):
    # AXe minimal trees omit UIAccessibilityTraits.selected. Check the same
    # row that displays the tick, including after a launch without a theme override.
    def selected(label):
        sim.wait(f"selected theme {label}", lambda node: has_id("theme.selected")(node) and has_label(label)(node))

    initial = "Classic" if sim.appearance == "light" else "Classic Black"
    selected(initial)
    sim.input("swipe", "--start-x", "180", "--start-y", "300", "--end-x", "180", "--end-y", "540", "--duration", "0.35")
    time.sleep(0.7)
    selected(initial)
    target = "Neutral Light" if sim.appearance == "light" else "Neutral Dark"
    for label in ("Classic White", "Classic Black", target):
        sim.tap(label, has_label(label))
        selected(label)
    time.sleep(0.6)
    marker = sim.marker("ui-test-screen.started")
    sim.launch("--ui-test-keep-data", "--ui-test-language", "en", "--ui-test-screen", "customization")
    sim.wait_for_marker(marker, "customization", 70)
    selected(target)


def chat_folders(sim):
    sim.wait("channel in the All folder", has_label("Команда BananaGram", prefix=True))
    sim.tap("select the Contacts folder", has_label("QA Contacts"))
    sim.wait("contact in its folder", MARIA)
    sim.wait("channel excluded from the Contacts folder", has_label("Команда BananaGram", prefix=True), absent=True)
    sim.tap("return to all chats", has_label("All", prefix=True))
    sim.wait("channel back in All chats", has_label("Команда BananaGram", prefix=True))

def folder_menu_target(tree,width,height,safe_top):
    nodes = list(descendants(tree))
    if not any(has_label("Dismiss Context Menu")(n) for n in nodes):
        return None
    buttons = [n for n in nodes if n.get("type")=="Button" and n.get("AXLabel")
               and not has_label("Dismiss Context Menu")(n)]
    matches = [n for n in buttons if has_label("Show Unread")(n)]
    if len(matches)!=1 or not any(has_label("Remove")(n) for n in buttons):
        return None
    # Every actionable item in the physical menu must fit, not just target center.
    for n in buttons:
        x,y,w,h=frame(n)
        if min(w,h)<44 or x<0 or y<safe_top or x+w>width or y+h>height-34:
            return None
    return matches[0]


def wait_safe_folder_menu(sim,width,height,safe_top):
    deadline=time.monotonic()+12
    previous=None
    while time.monotonic()<deadline:
        node=folder_menu_target(sim.screen(),width,height,safe_top)
        if node is not None:
            current=frame(node)
            if current==previous:
                return node
            previous=current
        else:
            previous=None
        time.sleep(0.35)
    raise AssertionError("Folder context menu actions not entirely inside safe area or stable")


def unread_folder_search_navigation(sim):
    """Unread filter is a mode of the selected folder; search/back must not mutate it."""
    contacts = has_label("QA Contacts", prefix=True)
    all_tab = has_label("All", prefix=True)
    victor = has_label("Виктор Кравцов", prefix=True)
    team = has_label("Команда BananaGram", prefix=True)
    clear_unread = has_label("Show All Chats")
    sim.tap("Contacts folder", contacts)
    sim.wait("read contact in unfiltered folder", victor)
    sim.wait("unread contact", MARIA)
    sim.wait("channel not in Contacts", team, absent=True, required=MARIA)
    x, y, w, h = frame(sim.wait("Contacts folder menu", contacts))
    _, _, width, height = ux_next_viewport(sim)
    # Derive the top inset from the actually rendered navigation control.
    safe_top = frame(sim.wait("top navigation Edit",has_label("Edit")))[1]
    sim.hold_at(x + w / 2, y + h / 2, duration=0.9)
    target=wait_safe_folder_menu(sim,width,height,safe_top)
    sim.snapshot(f"{sim.appearance}-unread-menu-safe")
    x,y,w,h=frame(target)
    sim.tap_at(x+w/2,y+h/2)
    sim.wait("clear unread mode control", clear_unread)
    sim.wait("read contact excluded", victor, absent=True, required=MARIA)
    sim.wait("only contact membership respected", team, absent=True, required=MARIA)
    open_chat_list_search(sim,"search within unread Contacts")
    sim.tap("focus search", SEARCH_FIELD)
    subprocess.run(["xcrun", "simctl", "pbcopy", sim.udid], input="Мария", text=True, check=True, timeout=15)
    fx, fy, fw, fh = frame(sim.wait("focused search field", SEARCH_FIELD))
    sim.hold_at(fx + min(60, fw / 2), fy + fh / 2)
    sim.tap("paste exact Cyrillic query", has_label("Paste"))
    sim.wait("search shows typed query", lambda n: SEARCH_FIELD(n) and has_text("Мария")(n))
    sim.wait("find contact via search", MARIA)
    sim.tap("cancel search, not unread mode", lambda n: has_id("search.cancel")(n) or has_label("Cancel")(n))
    sim.wait("unread mode after exiting search", clear_unread)
    sim.wait("read peer stays excluded", victor, absent=True, required=MARIA)
    sim.snapshot(f"{sim.appearance}-unread-contacts")
    sim.tap("All folder", all_tab)
    sim.wait("unread mode survives folder change", clear_unread)
    sim.wait("unread channel visible in All", team)
    sim.wait("read contact remains hidden", victor, absent=True, required=team)
    sim.tap("exit Show Unread mode", clear_unread)
    sim.wait("mode closed", clear_unread, absent=True, required=team)
    sim.wait("normal read history restored", victor)


def bookmark_facets_and_jump(sim):
    """Search actual bookmark UI; every facet excludes a different fixture row."""
    sim.launch_screen("bookmarks", sim.appearance, "--ui-test-bookmark-facets")
    first = has_text("Сегодня созвон в 11:00.")
    wrong_state = has_text("Новый набор экранов готов.")
    wrong_tag = has_text("Посмотрите список чатов и настройки.")
    wrong_query = has_text("Жду фотографий с поездки")
    search_box = has_label("Search Bookmarks")
    status = has_label("Status")
    tags = has_label("Tags")

    def choose(row, option):
        sim.tap("open independent bookmark facet", row)
        sim.tap("choose " + option, has_label(option))
        sim.wait("sheet option removed", has_label(option), absent=True, required=row)

    for row in (first, wrong_state, wrong_tag, wrong_query):
        sim.wait("initial seeded bookmark", row)
    choose(status, "Later")
    sim.wait("done bookmark filtered", wrong_state, absent=True, required=first)
    sim.wait("unrelated-tag later bookmark still shown", wrong_tag)
    choose(tags, "#qa-call")
    sim.wait("wrong tag filtered", wrong_tag, absent=True, required=first)
    sim.wait("wrong query still present before typing", wrong_query)
    # AXe hardware typing on some iOS runtimes changes letter case or loses
    # characters. Paste the literal mixed-case query and still assert exact
    # input value; the result must demonstrate the same AND behavior.
    query = "BananaGram qa-work"
    subprocess.run(["xcrun", "simctl", "pbcopy", sim.udid], input=query, text=True, check=True, timeout=15)
    sim.tap("bookmark query field", search_box)
    x, y, w, h = frame(sim.wait("focused bookmark query", search_box))
    sim.hold_at(x + min(35, w / 2), y + h / 2)
    sim.wait("Paste above bookmark query", has_label("Paste"))
    sim.tap("paste literal mixed-case bookmark query", has_label("Paste"))
    sim.wait("exact pasted multiword query", lambda n: search_box(n) and n.get("AXValue") == query)
    sim.wait("multiword AND match", first)
    for row in (wrong_state, wrong_tag, wrong_query):
        sim.wait("nonmatching bookmark excluded", row, absent=True, required=first)
    sim.snapshot(f"{sim.appearance}-bookmark-facets-intersection")
    sim.tap("open only matching bookmark", first)
    sim.tap("go to exact seeded message", has_label("Go to message"))
    sim.wait("actual destination channel", lambda n: TITLE(n) and has_text("Команда BananaGram")(n))
    view_height = max((frame(n)[3] for n in descendants(sim.screen()) if n.get("type") == "Application"), default=0)
    if view_height <= 0:
        raise AssertionError("Missing app viewport for bookmark jump")
    sim.wait("actual destination message visible", lambda n: str(n.get("AXIdentifier") or n.get("AXUniqueId") or "").startswith("message.") and first(n)
             and 0 <= frame(n)[1] + frame(n)[3] / 2 <= view_height)
    sim.snapshot(f"{sim.appearance}-bookmark-jump-target")


def ux_next_viewport(sim):
    tree = sim.screen()
    bounds = [frame(n) for n in descendants(tree) if n.get("type") == "Application"]
    if not bounds:
        raise AssertionError("Missing application viewport")
    return max(bounds, key=lambda b: b[2] * b[3])


def ux_next_visible(sim, predicate):
    _, _, width, height = ux_next_viewport(sim)
    return lambda n: predicate(n) and 0 < frame(n)[0] + frame(n)[2] / 2 < width and 0 < frame(n)[1] + frame(n)[3] / 2 < height


def switch_control_point(node,width,height,*,hit="control"):
    # ItemListSwitchItem's AX element is the whole row; actual UISwitch is
    # right inset 15pt, width ~63pt on the recorded iOS 26 glass layout.
    x,y,w,h=frame(node)
    if w<100 or h<44 or x<0 or x+w>width or y<100 or y+h>height-44:
        return None
    if hit=="body":
        # Row body is distinct from the switch track and actual 44pt+ target.
        return (x+w/2,y+h/2)
    if hit!="control":
        raise ValueError("unknown physical switch hit target")
    return (x+w-46.5,y+h/2)


def ux_next_toggle(sim, title, desired=None, *, hit="body"):
    """State must be exposed as a semantic AXValue, never inferred from a screenshot."""
    selector = has_label(title, prefix=True)
    def state(node):
        value = str(node.get("AXValue") or "").lower()
        if value not in ("1", "0", "on", "off", "true", "false"):
            raise AssertionError(f"Missing switch state for {title}: {value!r}")
        return value in ("1", "on", "true")
    for i in range(6):
        _, _, width, height = ux_next_viewport(sim)
        nodes=list(descendants(sim.screen()))
        current=next((n for n in nodes if selector(n) and frame(n)[2]>0 and frame(n)[3]>0),None)
        point=switch_control_point(current,width,height,hit=hit) if current is not None else None
        if point is not None:
            break
        if i==5:
            raise AssertionError("Switch control not entirely within usable viewport: "+title)
        # A partially visible row at the bottom cannot be tapped through the
        # home-indicator area. Scroll the entire switch target into safe space.
        above=current is not None and frame(current)[1]<100
        start_y,end_y=(height*.3,height*.75) if above else (height*.75,height*.3)
        sim.input("swipe","--start-x",str(round(width*.45)),"--start-y",str(round(start_y)),
                  "--end-x",str(round(width*.45)),"--end-y",str(round(end_y)),"--duration","0.45")
        time.sleep(0.45)
    # AX may already report the final frame during a push or inertial scroll.
    # Wait for the physical switch to settle before sending exactly one tap.
    for _ in range(6):
        time.sleep(0.8)
        settled = sim.wait("settled switch " + title, selector)
        settled_point = switch_control_point(settled, width, height, hit=hit)
        if settled_point is not None and settled_point == point and state(settled) == state(current):
            break
        current, point = settled, settled_point
    else:
        raise AssertionError("Switch did not settle in the usable viewport: " + title)
    before = state(settled)
    if desired is not None and before != desired:
        # Exactly one physical touch. Do not replay a toggle that may already
        # have been delivered, and do not proceed until the AX state is correct.
        sim.tap_at(*settled_point)
        sim.wait("confirmed switch " + title + " via " + hit,lambda n: selector(n) and state(n)==desired)
        time.sleep(0.35)
        settled=[n for n in descendants(sim.screen()) if selector(n) and frame(n)[2]>0 and frame(n)[3]>0]
        if len(settled)!=1 or state(settled[0])!=desired:
            raise AssertionError("Switch state was not stable after one physical "+hit+" tap: "+title)
    return before


def simple_settings_roundtrip(sim):
    sim.launch_screen("extras:tabBar", sim.appearance)
    before = ux_next_toggle(sim, "Calls Tab")
    sim.launch_screen("extras", sim.appearance)
    ux_next_toggle(sim, "Simple Settings", False)
    sim.wait("normal advanced Tab Bar destination", has_label("Tab Bar", prefix=True))
    ux_next_toggle(sim, "Simple Settings", True, hit="body")
    core = has_label("Appearance", prefix=True)
    sim.wait("appearance remains reachable", core)
    sim.wait("chat list and folders remain reachable", has_label("Chat List and Folders", prefix=True))
    sim.wait("advanced Tab Bar is disclosed only in full mode", has_label("Tab Bar", prefix=True), absent=True, required=core)
    sim.snapshot(f"{sim.appearance}-simple-settings-hub")
    sim.launch_screen("extras:tabBar", sim.appearance)
    if ux_next_toggle(sim, "Calls Tab") != before:
        raise AssertionError("Simple Settings changed the underlying Calls Tab preference")
    sim.launch_screen("extras", sim.appearance)
    if not ux_next_toggle(sim, "Simple Settings"):
        raise AssertionError("Simple Settings did not survive cold launch")
    ux_next_toggle(sim, "Simple Settings", False, hit="control")
    sim.wait("advanced Tab Bar restored", has_label("Tab Bar", prefix=True))
    sim.snapshot(f"{sim.appearance}-simple-settings-switch-off")
    sim.launch_screen("extras:tabBar", sim.appearance)
    if ux_next_toggle(sim, "Calls Tab") != before:
        raise AssertionError("Turning Simple Settings off lost an unrelated preference")
    sim.snapshot(f"{sim.appearance}-simple-settings-restored")


def ux_next_require_exact_draft(sim, text):
    exact = lambda n: INPUT(n) and n.get("AXValue") == text
    sim.wait("exact existing draft retained", exact)
    sent = lambda n: str(n.get("AXIdentifier") or n.get("AXUniqueId") or "").startswith("message.") and has_text(text)(n)
    sim.wait("draft was not sent", sent, absent=True, required=exact)


def ux_next_open_message_menu(sim, text):
    msg = lambda n: str(n.get("AXIdentifier") or n.get("AXUniqueId") or "").startswith("message.") and has_text(text)(n)
    x, y, w, h = frame(sim.wait("visible exact fixture message", ux_next_visible(sim,msg)))
    sim.hold_at(x + w/2, y + h/2)
    sim.wait("actual message menu", has_label("Reply"))
    return msg


def ux_next_menu_action(sim, title):
    target = ux_next_visible(sim,has_label(title))
    _, _, width, height = ux_next_viewport(sim)
    for i in range(4):
        try:
            row = sim.wait("visible menu action " + title, target, timeout=7)
            x, y, w, h = frame(row)
            sim.tap_at(x+w/2,y+h/2)
            return
        except AssertionError:
            if i == 3:
                raise
            # Move inside the action menu, which must expose a real row, rather
            # than scrolling an arbitrary underlying chat. Never tap a different action.
            anchor = sim.wait("action menu still present", ux_next_visible(sim,has_label("Copy")))
            x, y, w, h = frame(anchor)
            start_y = min(height-50, y+h/2+60)
            end_y = max(80,start_y-200)
            sim.input("swipe","--start-x",str(round(x+w/2)),"--start-y",str(round(start_y)),
                      "--end-x",str(round(x+w/2)),"--end-y",str(round(end_y)),"--duration","0.4")


def ux_next_reminder_roundtrip(sim, row):
    """Schedule/cancel a 1h OS notification only within the workflow-created disposable fixture."""
    if os.environ.get("BANANA_QA_CREATED_UDID") != sim.udid:
        raise AssertionError("Reminder scenario requires explicit workflow-created disposable simulator")
    remind=has_label("Remind Me")
    change=has_label("Change Reminder")
    cancel=has_label("Cancel Reminder")
    scheduled=has_text("Reminder Scheduled.")
    failed=has_text("Could not schedule reminder")
    allow=has_label("Allow")
    def select_row():
        sim.tap("open exact Reply Later bookmark for reminder",row)
        return sim.wait("reminder state on that bookmark",lambda n: remind(n) or change(n))
    try:
        if change(select_row()):
            # An infrastructure retry can leave a prior synthetic reminder.
            # Cancel only the fixture's explicitly selected bookmark.
            sim.tap("cancel interrupted fixture reminder",cancel)
            sim.wait("fixture bookmark restored",row)
            if not remind(select_row()):
                raise AssertionError("Interrupted fixture reminder was not canceled")
        sim.tap("explicitly choose Remind Me",remind)
        sim.tap("choose 1 hour without waiting or firing",has_label("In 1 Hour"))
        item=sim.wait("OS authorization or schedule result",lambda n: scheduled(n) or failed(n) or allow(n),timeout=60)
        if allow(item):
            nodes=list(descendants(sim.screen()))
            if not any(has_text("Notifications")(n) for n in nodes):
                raise AssertionError("Refusing to allow an unrelated permission")
            sim.tap("allow notifications on this disposable simulator only",allow)
            item=sim.wait("actual OS add completion",lambda n: scheduled(n) or failed(n),timeout=60)
        if not scheduled(item):
            raise AssertionError("OS did not accept the explicit fixture reminder")
        sim.snapshot(f"{sim.appearance}-reply-later-reminder-scheduled")
        sim.tap("acknowledge OS result",has_label("OK"))
        sim.wait("bookmark after scheduling",row)
        if not change(select_row()):
            raise AssertionError("Accepted reminder not shown as active")
        sim.wait("active reminder can be cancelled",cancel)
        sim.wait("active reminder displays actual scheduled local date",lambda n: has_text("Reminder: ")(n) and any(ch.isdigit() for ch in str(n.get("AXLabel") or n.get("AXValue") or n.get("title") or "")))
        sim.snapshot(f"{sim.appearance}-reply-later-reminder-date")
        sim.tap("cancel exact fixture reminder",cancel)
        sim.wait("bookmark after cancel",row)
        if not remind(select_row()):
            raise AssertionError("Canceled reminder still active")
        sim.wait("no stale Cancel Reminder action",cancel,absent=True,required=remind)
        sim.wait("no stale scheduled date",has_text("Reminder: "),absent=True,required=remind)
        sim.snapshot(f"{sim.appearance}-reply-later-reminder-canceled")
        # Keep the exact bookmark action sheet open for the subsequent
        # original-message jump and Done assertions.
    except Exception:
        # Best-effort local cleanup, never mask the original assertion/OS error.
        # If simulator is shut down the workflow still destroys the disposable device.
        try:
            sim.launch_screen("bookmarks",sim.appearance)
            sim.tap("cleanup Later filter",has_label("Status"))
            sim.tap("cleanup filter Later",has_label("Later"))
            sim.wait("cleanup synthetic bookmark",row)
            state=select_row()
            if change(state):
                sim.tap("cleanup exact fixture pending reminder",cancel)
            else:
                sim.tap("dismiss cleanup reminder menu",has_label("Cancel"))
        except (AssertionError,RuntimeError,subprocess.TimeoutExpired) as cleanup:
            print(f"Fixture reminder cleanup interrupted: {cleanup}",flush=True)
        raise


def reply_later_preserves_draft(sim):
    # Registry owns this first, pre-mutation launch so an independent recording
    # and screenshot failure can be classified as a simulator interruption.
    sim.reply_later_first_bookmarks_launch = False
    restore = getattr(sim, "reply_later_restore_preference", None)
    if type(restore) is bool:
        # A full infrastructure retry may retain the interrupted fixture's
        # persisted preference. Restore the original via its actual UI before
        # taking new evidence, then exercise both real transitions again.
        ux_next_toggle(sim,"Message Bookmarks with Tags",restore,hit="control")
    before = ux_next_toggle(sim,"Message Bookmarks with Tags")
    if type(restore) is bool and before != restore:
        raise AssertionError("Original bookmark preference was not restored before complete retry")
    sim.reply_later_original_preference = before
    sim.snapshot(f"{sim.appearance}-reply-later-setting-before")
    if before:
        # A reseeded disposable fixture may have retained this preference.
        # Exercise both real transitions, without losing its original value.
        ux_next_toggle(sim,"Message Bookmarks with Tags",False,hit="control")
    ux_next_toggle(sim,"Message Bookmarks with Tags",True,hit="body")
    sim.snapshot(f"{sim.appearance}-reply-later-setting-enabled")
    sim.launch_screen("chats", sim.appearance)
    open_chat(sim)
    draft = "reply later independent draft"
    x, y, w, h = frame(sim.wait("attachment anchor", ATTACHMENT))
    sim.tap_at(x+w+30,y+h/2)
    sim.type_append(INPUT,draft)
    ux_next_require_exact_draft(sim,draft)
    # Save through a real back gesture before cold-opening the same account/chat,
    # not by racing the test-only seeded draft's asynchronous persistence.
    go_back(sim)
    sim.wait("chat list after draft",MARIA)
    sim.launch_screen("chat:user:1001",sim.appearance)
    ux_next_require_exact_draft(sim,draft)
    snippet = "Как идёт работа над новым дизайном" if sim.appearance=="light" else "Отлично, почти готово."
    ux_next_open_message_menu(sim,snippet)
    # A disposable infrastructure retry can retain UserDefaults even when the
    # synthetic Postbox account is reseeded. Reset only this fixture bookmark.
    option=sim.wait("Reply Later or previously interrupted mark",
                    lambda n: has_label("Reply Later")(n) or has_label("Mark Done")(n))
    if has_label("Mark Done")(option):
        ux_next_menu_action(sim,"Mark Done")
        ux_next_open_message_menu(sim,snippet)
    ux_next_menu_action(sim,"Reply Later")
    ux_next_require_exact_draft(sim,draft)
    # This is the only post-mutation marker eligible for the narrowly scoped
    # QA171 recovery: no bookmark reminder has been selected or scheduled.
    sim.reply_later_first_bookmarks_launch = True
    sim.launch_screen("bookmarks", sim.appearance)
    sim.reply_later_first_bookmarks_launch = False
    status = has_label("Status")
    sim.tap("bookmark status", status)
    sim.tap("select Later", has_label("Later"))
    row = lambda n: has_label("Мария Козлова",prefix=True)(n) and has_text(snippet)(n)
    sim.wait("exact marked bookmark in Later",row)
    sim.snapshot(f"{sim.appearance}-reply-later-bookmark")
    ux_next_reminder_roundtrip(sim,row)
    sim.tap("go to original",has_label("Go to message"))
    sim.wait("correct destination",lambda n: TITLE(n) and has_text("Мария Козлова")(n))
    ux_next_require_exact_draft(sim,draft)
    ux_next_open_message_menu(sim,snippet)
    ux_next_menu_action(sim,"Mark Done")
    ux_next_require_exact_draft(sim,draft)
    sim.launch_screen("bookmarks",sim.appearance)
    sim.tap("bookmark status",status)
    sim.tap("filter Later again",has_label("Later"))
    sim.wait("Done bookmark not in Later",row,absent=True,required=status)
    sim.snapshot(f"{sim.appearance}-reply-later-done")
    sim.launch_screen("extras:messagesMore",sim.appearance)
    ux_next_toggle(sim,"Message Bookmarks with Tags",before,hit="control")
    sim.snapshot(f"{sim.appearance}-reply-later-setting-restored")


def quick_reply_draft_only(sim):
    """Two distinct same-prefix templates: full AX/preview, cancel, exact insertion and deletion."""
    sim.launch_screen("chats",sim.appearance)
    open_chat(sim)
    prefix = "quick reply base draft"
    common = "qa shared template " + "same prefix " * 6
    first = common + "first " + sim.appearance
    second = common + "second " + sim.appearance
    assert len(common)>80 and first[:80]==second[:80] and first!=second
    x, y, w, h = frame(sim.wait("attachment anchor", ATTACHMENT))
    sim.tap_at(x+w+30,y+h/2)
    sim.type_append(INPUT,prefix)
    ux_next_require_exact_draft(sim,prefix)
    go_back(sim)
    sim.wait("chat list after draft",MARIA)
    sim.launch_screen("chat:user:1001",sim.appearance)
    ux_next_require_exact_draft(sim,prefix)
    snippet = "Как идёт работа над новым дизайном"
    new_template = has_label("New Template")
    def open_templates():
        ux_next_open_message_menu(sim,snippet)
        ux_next_menu_action(sim,"Insert Saved Reply")
        sim.wait("explicit draft-only explanation",has_text("Insert a saved reply into the draft. Nothing is sent."))
    def template_row(text):
        return lambda n: bool(re.fullmatch(r"\d+\. "+re.escape(text), n.get("AXLabel") or ""))
    def no_sent_template(text):
        return lambda n: str(n.get("AXIdentifier") or n.get("AXUniqueId") or "").startswith("message.") and has_text(text)(n)
    def assert_draft(value):
        ux_next_require_exact_draft(sim,value)
        exact=lambda n: INPUT(n) and n.get("AXValue")==value
        for text in (first,second):
            sim.wait("template never appears in sent history",no_sent_template(text),absent=True,required=exact)
    def save_and_append(template,base):
        open_templates()
        sim.tap("create local template",new_template)
        sim.wait("real native save-and-insert prompt",has_text("Save and Insert Template"))
        field = lambda n: n.get("type")=="TextArea" and has_id("prompt.input")(n) and has_label("Template text")(n)
        subprocess.run(["xcrun","simctl","pbcopy",sim.udid],input=template,text=True,check=True,timeout=15)
        sim.tap("focus template field",field)
        x,y,w,h=frame(sim.wait("actual focused template field",field))
        sim.hold_at(x+min(35,w/2),y+h/2)
        sim.tap("paste local template",has_label("Paste"))
        sim.wait("exact template text",lambda n: field(n) and n.get("AXValue")==template)
        sim.tap("only Done (save and insert)",has_label("Done"))
        # The separator must preserve the complete previous draft byte for byte.
        expected=base+"\n"+template
        assert_draft(expected)
        return expected
    observed=save_and_append(first,prefix)
    observed=save_and_append(second,observed)
    sim.snapshot(f"{sim.appearance}-quick-reply-draft")
    go_back(sim)
    sim.wait("chat list after local template insertion",MARIA)
    sim.launch_screen("chat:user:1001",sim.appearance)
    assert_draft(observed)
    def distinct_rows():
        a=sim.wait("first numbered full accessibility label",template_row(first))
        b=sim.wait("second numbered full accessibility label",template_row(second))
        if a.get("AXLabel").split(". ",1)[0] == b.get("AXLabel").split(". ",1)[0]:
            raise AssertionError("Identical template prefix did not expose distinct numbered rows")
    def review_insert(text):
        sim.tap("select exact numbered long template",template_row(text))
        sim.wait("long template confirmation title",has_text("Insert this template into the draft?"))
        sim.wait("full exact template preview",has_label(text))
    open_templates()
    distinct_rows()
    sim.snapshot(f"{sim.appearance}-quick-reply-distinct")
    review_insert(first)
    sim.snapshot(f"{sim.appearance}-quick-reply-full-preview")
    sim.tap("cancel long template insertion",has_label("Cancel"))
    assert_draft(observed)
    open_templates()
    review_insert(second)
    sim.tap("confirm exact second template, not send",has_label("Insert Template"))
    observed+="\n"+second
    assert_draft(observed)
    if observed.count(first)!=1 or observed.count(second)!=2:
        raise AssertionError("Wrong same-prefix identity or repeated insertion")
    def review_delete(text):
        sim.tap("open template management",has_label("Manage Templates"))
        sim.wait("explicit review-and-delete prompt",has_text("Choose a template to review and delete."))
        sim.tap("select exactly one numbered template",template_row(text))
        sim.wait("delete confirmation",has_text("Delete this template?"))
        sim.wait("full exact text in delete confirmation",has_label(text))
    open_templates()
    review_delete(first)
    sim.tap("cancel template deletion",has_label("Cancel"))
    assert_draft(observed)
    open_templates()
    distinct_rows()
    review_delete(first)
    sim.snapshot(f"{sim.appearance}-quick-reply-delete-preview")
    sim.tap("delete only first confirmed identity",has_label("Delete Template"))
    assert_draft(observed)
    open_templates()
    sim.wait("first removed, second still saved",template_row(first),absent=True,required=template_row(second))
    review_delete(second)
    sim.tap("clean up only second synthetic template",has_label("Delete Template"))
    assert_draft(observed)
    open_templates()
    for text in (first,second):
        sim.wait("removed fixture template no longer offered",template_row(text),absent=True,required=new_template)
    sim.snapshot(f"{sim.appearance}-quick-reply-removed")
    sim.tap("close template sheet",has_label("Cancel"))
    assert_draft(observed)


def focus_queue_filters(sim):
    sim.launch_screen("chats",sim.appearance)
    victor=has_label("Виктор Кравцов",prefix=True)
    team=has_label("Команда BananaGram",prefix=True)
    sim.tap("open read fixture Victor",victor)
    sim.wait("Victor chat",lambda n: TITLE(n) and has_text("Виктор Кравцов")(n))
    draft="focus queue draft"
    x,y,w,h=frame(sim.wait("draft attachment anchor",ATTACHMENT))
    sim.tap_at(x+w+30,y+h/2)
    sim.type_append(INPUT,draft)
    ux_next_require_exact_draft(sim,draft)
    go_back(sim)
    sim.wait("chat list with saved draft",victor)
    sim.launch_screen("extras",sim.appearance)
    sim.tap("open Focus Queue",has_label("Focus Queue"))
    show=has_label("Show")
    tip=has_text("Tip: Touch and hold a message to mark it Reply Later.")
    got_it=has_label("Got It")
    refresh=has_label("Refresh")
    sim.wait("actual Focus Queue header",show)
    # Require the fresh light fixture to demonstrate explicit dismissal. A shared
    # fixture account may already have persisted that dismissal in the dark pass.
    if sim.appearance == "light" or any(got_it(n) for n in descendants(sim.screen())):
        sim.wait("visible contextual tip",tip)
        sim.wait("explicit acknowledgement action",got_it)
        sim.snapshot(f"{sim.appearance}-focus-tip")
        sim.tap("explicitly dismiss contextual tip",got_it)
        sim.wait("tip removed after acknowledgement",tip,absent=True,required=show)
    else:
        sim.wait("previously dismissed fixture tip stays absent",tip,absent=True,required=show)
        sim.snapshot(f"{sim.appearance}-focus-tip")
    sim.launch_screen("extras",sim.appearance)
    sim.tap("reopen Focus Queue after cold launch",has_label("Focus Queue"))
    sim.wait("tip dismissal persisted across cold launch",tip,absent=True,required=show)
    sim.wait("acknowledgement action also gone",got_it,absent=True,required=show)
    sim.snapshot(f"{sim.appearance}-focus-tip-dismissed")
    sim.tap("choose metadata filter",show)
    sim.tap("only unread",has_label("Unread"))
    sim.wait("unread fixture channel",team)
    sim.wait("read Victor excluded from Unread",victor,absent=True,required=team)
    sim.snapshot(f"{sim.appearance}-focus-unread")
    # Open the previously unread fixture channel, then request a fresh bounded
    # snapshot on the same Focus controller. Maria remains an unread control.
    sim.tap("open unread fixture channel",team)
    sim.wait("actual channel reached",lambda n: TITLE(n) and has_text("Команда BananaGram")(n))
    go_back(sim)
    sim.wait("back to same Focus Queue",refresh)
    sim.tap("refresh current Unread filter",refresh)
    sim.wait("fresh unread metadata result",MARIA)
    sim.wait("read channel removed after refresh",team,absent=True,required=MARIA)
    sim.wait("Unread still selected",lambda n: show(n) and has_text("Unread")(n))
    sim.snapshot(f"{sim.appearance}-focus-refreshed")
    sim.tap("change to drafts",show)
    sim.tap("drafts filter",has_label("Drafts"))
    sim.wait("Victor with unsent draft",victor)
    sim.wait("unrelated channel without draft excluded",team,absent=True,required=victor)
    sim.snapshot(f"{sim.appearance}-focus-drafts")
    sim.tap("open exact draft peer from Focus Queue",victor)
    sim.wait("correct Victor destination",lambda n: TITLE(n) and has_text("Виктор Кравцов")(n))
    ux_next_require_exact_draft(sim,draft)


def banana_search_explicit_filter(sim):
    open_chat_list_search(sim,"open chat search")
    sim.tap("edit local query", SEARCH_FIELD)
    query="show files report"
    sim.type_append(SEARCH_FIELD,query)
    sim.wait("literal query untouched before user choice",lambda n: SEARCH_FIELD(n) and n.get("AXValue")==query)
    sim.snapshot(f"{sim.appearance}-banana-search-literal")
    sim.tap("explicit Files suggestion",ux_next_visible(sim,has_label("Files")))
    sim.wait("only residual typed query after explicit filter choice",lambda n: SEARCH_FIELD(n) and n.get("AXValue")=="report")
    sim.snapshot(f"{sim.appearance}-banana-search-filtered")
    sim.tap("intentional cancel",lambda n: has_id("search.cancel")(n) or has_label("Cancel")(n))
    reveal_chat_list_search(sim,"original chat list reachable")


def grant_photo_access(sim):
    # iOS presents this prompt in SpringBoard, outside Telegram's own window.
    x, y, width, height = frame(sim.wait("system photo access prompt", ALLOW_PHOTOS))
    sim.input("touch", "-x", str(round(x + width / 2)), "-y", str(round(y + height / 2)),
              "--down", "--up", "--delay", "0.05")
    sim.wait("system photo access prompt dismissed", ALLOW_PHOTOS, absent=True)


def mini_app_navigation(sim):
    more = lambda node: has_label("More")(node) and frame(node)[1] > 150
    sim.wait("local mini app title", has_label("QA Mini App"))
    sim.tap("open mini app More", more)
    reload_page = has_label("Reload Page")
    sim.tap("reload local mini app page", reload_page)
    sim.wait("options close after reloading", reload_page, absent=True)
    sim.tap("close the mini app", has_label("Close"))
    sim.wait("mini app closes", more, absent=True)
    sim.wait("chat attachment control after closing the mini app", ATTACHMENT)


def file_sheet(sim):
    first = has_label("Photo or Video")
    sim.wait("file options sheet", first)
    sim.wait("iCloud Drive option", has_label("iCloud Drive"))
    sim.tap("cancel file options", has_label("Cancel"))
    sim.wait("file options sheet closed", first, absent=True)
    sim.wait("attachment control after cancelling file options", ATTACHMENT)


def offline_dictation_prompt(sim):
    seeded_editor = lambda node: INPUT(node) and has_text("A short draft")(node)
    draft = sim.wait("seeded multiline draft", seeded_editor).get("AXValue")
    x, y, width, height = frame(sim.wait("attachment control next to the draft", ATTACHMENT))
    sim.hold_at(x + width / 2, y + height / 2)
    sim.wait("offline dictation action", has_label("Start Dictation"))
    sim.snapshot(f"{sim.appearance}-offline-dictation-dialog")
    sim.tap("cancel offline dictation", has_label("Cancel"))
    sim.wait("dictation prompt dismissed", has_label("Start Dictation"), absent=True)
    x, y, width, height = frame(sim.wait("attachment control after dismissing dictation", ATTACHMENT))
    sim.tap_at(x + width + 30, y + height / 2)
    assert sim.wait("message editor still available", INPUT).get("AXValue") == draft


def hold_seeded_chat(sim, preview):
    # AX exposes the list before the navigation animation finishes. Wait for
    # the same row to settle, then send one long press, never a blind retry.
    previous = None

    def stable_row(node):
        nonlocal previous
        if not (MARIA(node) and preview(node)):
            return False
        current = frame(node)
        stable = current == previous and current[2] > 0 and current[3] > 0
        previous = current
        return stable

    x, y, width, height = frame(sim.wait("stationary chat row with the seeded preview", stable_row, timeout=90))
    sim.hold_at(x + width / 2, y + height / 2, duration=1.35)


def individual_chat_lock(sim):
    password = "2584"
    locked_title = has_label("Locked Chat")
    set_title = has_label("Set Chat Password")
    preview = has_text("Жду фотографий с поездки")
    def is_password_field(node):
        return node.get("type") in ("TextField", "SecureTextField")

    def enter_password(action):
        sim.tap("focus the secure password field", lambda node: is_password_field(node) and has_text("Password")(node))
        sim.input("type", password)
        def masked_length(node):
            value = node.get("AXValue") or ""
            if not is_password_field(node):
                return 0
            if re.fullmatch(r"[•●*]+", value):
                return len(value)
            size = re.fullmatch(r"(\d+) characters?", value)
            return int(size.group(1)) if size else 0
        entered = sim.wait("the secure field has masked input", lambda node: masked_length(node) > 0)
        count = masked_length(entered)
        if count < len(password):
            sim.input("type", password[count:])
        sim.wait("the full password was entered", lambda node: masked_length(node) == len(password))
        sim.tap(f"confirm with {action}", has_label(action))

    hold_seeded_chat(sim, preview)
    sim.tap("lock the individual chat", has_label("Lock Chat"))
    sim.wait("prompt to create the shared password", set_title)
    sim.tap("cancel before creating a password", has_label("Cancel"))
    sim.wait("setup dismissed", set_title, absent=True)
    sim.wait("preview intact after cancellation", lambda n: MARIA(n) and preview(n))
    open_chat(sim)
    go_back(sim)
    hold_seeded_chat(sim, preview)
    sim.tap("retry locking after cancellation", has_label("Lock Chat"))
    sim.wait("password setup is available again", set_title)
    enter_password("Continue")
    sim.wait("confirm new chat password", has_label("Confirm Password"))
    enter_password("Done")
    sim.wait("chat message preview is redacted", lambda node: MARIA(node) and not preview(node))
    sim.tap("open the locked chat", MARIA)
    sim.wait("chat password screen", locked_title)
    sim.snapshot(f"{sim.appearance}-individual-chat-password")
    sim.wait("message protected while the lock is shown", fixture_message, absent=True)
    enter_password("Unlock")
    sim.wait("message visible after authentication", fixture_message)
    go_back(sim)
    sim.tap("reopen chat after leaving", MARIA)
    sim.wait("password screen returns", locked_title)
    sim.wait("message stays private after reopening", preview, absent=True)
    sim.snapshot(f"{sim.appearance}-individual-chat-relocked")
    # A new process should enforce the stored lock even after one successful unlock.
    sim.launch_screen("chats", sim.appearance)
    sim.wait("redacted row in the new process", lambda n: MARIA(n) and not preview(n))
    sim.tap("reopen persisted locked conversation", MARIA)
    sim.wait("persisted chat password screen", locked_title)
    sim.wait("no protected preview or history", lambda n: preview(n) or fixture_message(n),
             absent=True, required=locked_title)
    sim.snapshot(f"{sim.appearance}-individual-chat-cold-lock")




def signature_target(sim, identifier):
    node=sim.wait(identifier, has_id(identifier))
    x,y,w,h=frame(node)
    if min(w,h)<44:
        raise AssertionError(f"{identifier} physical target below 44pt: {(x,y,w,h)}")
    return node


def signature_swipe(sim, x, y1, y2):
    sim.input("swipe", "--start-x", str(round(x)), "--start-y", str(round(y1)),
              "--end-x", str(round(x)), "--end-y", str(round(y2)), "--duration", "0.55")


def signature_editable(node):
    return INPUT(node) and (node.get("role") in ("AXTextArea","AXTextField") or node.get("type") in ("TextArea","TextField"))


def target_overlap(a,b):
    return min(a[0]+a[2],b[0]+b[2])>max(a[0],b[0]) and min(a[1]+a[3],b[1]+b[3])>max(a[1],b[1])


def settled_search_target(tree):
    nodes=list(descendants(tree))
    matches=[n for n in nodes if SEARCH_OPEN(n)]
    if not matches: return None
    if len(matches)!=1 or matches[0].get("type")!="Button":
        raise AssertionError("Expected one real Search button")
    rect=frame(matches[0])
    if min(rect[2:])<44:
        raise AssertionError("Search has no full 44pt target")
    for n in nodes:
        if str(n.get("AXUniqueId") or n.get("AXIdentifier") or "").startswith("banana.shelf.") and frame(n)[1]<rect[1]+rect[3]-.01:
            raise AssertionError("Search is not clear of a live shelf action")
    return rect


def reveal_chat_list_search(sim, description, *, allow_pull=True):
    # Physical centre only, with a settled view of both Search and the shelf.
    # Never tap the phantom frame of a folded search bar: in the captured
    # regression that centre actually opens Drafts.
    _,_,width,height=ux_next_viewport(sim)
    pulls=0
    for _ in range(10):
        rect=settled_search_target(sim.screen())
        if rect is None:
            if not allow_pull or pulls>=3: break
            signature_swipe(sim,width*.50,height*.43,height*.72)
            pulls+=1
            time.sleep(.6)
            continue
        time.sleep(.2)
        after=settled_search_target(sim.screen())
        if after is not None and all(abs(a-b)<=.75 for a,b in zip(rect,after)):
            x,y,w,h=after
            if x<0 or y<0 or x+w>width+1 or y+h>height:
                raise AssertionError(description+": search is outside the viewport")
            return after
    raise AssertionError(description+": real, settled search was not reachable")


def open_chat_list_search(sim, description):
    x,y,w,h=reveal_chat_list_search(sim,description)
    sim.tap_at(x+w/2,y+h/2)


def signature_pinned_controls(sim):
    jump=signature_target(sim,"chat.pinned")
    dismiss=signature_target(sim,"chat.pinned.dismiss")
    if any(n.get("type")!="Button" or not n.get("AXLabel") for n in (jump,dismiss)) or target_overlap(frame(jump),frame(dismiss)):
        raise AssertionError("Pinned jump and dismiss must be labelled, separate real buttons")
    return frame(jump)


def signature_chat_controls(sim):
    # Require the actual editable text role, not the wrapper or scrollbars.
    editor=sim.wait("native composer input",signature_editable)
    attachment=signature_target(sim,"chat.attachment")
    a=frame(attachment)
    for n in descendants(sim.screen()):
        if has_id("chat.ai-editor")(n) and min(frame(n)[2:])>0:
            e=frame(n)
            if min(e[2:])<44 or (min(a[0]+a[2],e[0]+e[2])>max(a[0],e[0]) and min(a[1]+a[3],e[1]+e[3])>max(a[1],e[1])):
                raise AssertionError("Hidden or overlapping AI editor exposed as accessible attachment control")
    return editor


def signature_adaptive_navigation(sim):
    """Real chat gestures: browsing compacts title, bottom restores without moving editor."""
    sim.launch_screen("chat:user:1001",sim.appearance)
    title=signature_target(sim,"chat.title")
    editor=frame(signature_chat_controls(sim))
    _,_,w,h=ux_next_viewport(sim)
    original=frame(title)
    anchor_node=sim.wait("actual last fixture message",fixture_message)
    anchor=frame(anchor_node)
    anchor_id=anchor_node.get("AXUniqueId")
    if not anchor_id:raise AssertionError("Latest fixture message missing native identity")
    sim.snapshot(f"{sim.appearance}-signature-nav-expanded")
    signature_swipe(sim,w/2,h*.28,h*.68)
    compact=sim.wait("compact browsing title width",lambda n: TITLE(n) and 44<=frame(n)[2]<=original[2]-4)
    if min(frame(compact)[2:])<44 or any(abs(a-b)>1 for a,b in zip(frame(signature_chat_controls(sim)),editor)):
        raise AssertionError("Browsing chrome changed composer geometry or physical title target")
    sim.snapshot(f"{sim.appearance}-signature-nav-compact")
    def same_anchor(n):
        return has_id(anchor_id)(n) and fixture_message(n) and abs(frame(n)[1]-anchor[1])<=32
    for _ in range(4):
        signature_swipe(sim,w/2,h*.68,h*.28)
        time.sleep(.65)
        nodes=list(descendants(sim.screen()))
        if any(same_anchor(n) for n in nodes) and any(TITLE(n) and abs(frame(n)[2]-original[2])<=1 for n in nodes):
            break
    sim.wait("restored title width at bottom",lambda n: TITLE(n) and abs(frame(n)[2]-original[2])<=1)
    if any(abs(a-b)>1 for a,b in zip(frame(signature_chat_controls(sim)),editor)):
        raise AssertionError("Restoring navigation shifted composer")
    restored_anchor=frame(sim.wait("same fixture message after bottom return",same_anchor))
    if abs(restored_anchor[1]-anchor[1])>32:
        raise AssertionError(f"Bottom history anchor moved: {anchor}->{restored_anchor}")
    sim.snapshot(f"{sim.appearance}-signature-nav-restored")
    sim.tap("native composer remains tappable",signature_editable)
    sim.launch_screen("chat:user:1002",sim.appearance)
    signature_target(sim,"chat.title")
    pin=signature_pinned_controls(sim)
    original=frame(signature_chat_controls(sim))
    def visible_history(n,text):
        if not str(n.get("AXUniqueId") or "").startswith("message.1002.") or not has_text(text)(n):
            return False
        x,y,w,h=frame(n)
        return w>0 and h>0 and pin[1]+pin[3] <= y+h/2 <= original[1]
    target="Пришли, пожалуйста, новые макеты"
    latest=lambda n: visible_history(n,"Signature pin history 30")
    sim.wait("latest message before the jump",latest)
    sim.wait("pinned history message initially offscreen",lambda n: visible_history(n,target),absent=True,required=latest)
    signature_target(sim,"chat.attachment")
    sim.snapshot(f"{sim.appearance}-signature-dialogue-pinned")
    sim.tap("tap preserved pinned message jump",has_id("chat.pinned"))
    sim.wait("exact original pinned message moved into view",lambda n: visible_history(n,target))
    if any(abs(a-b)>1 for a,b in zip(frame(signature_chat_controls(sim)),original)):
        raise AssertionError("Pinned message jump changed composer bounds")
    sim.snapshot(f"{sim.appearance}-signature-dialogue-pinned-jump")


def signature_profile_checkpoint(sim, stem, verify, **kwargs):
    # Assert the exact retained native tree, not a second unrelated AX snapshot.
    sim.snapshot(stem)
    try:
        tree = json.loads((sim.output / (stem + ".json")).read_text(encoding="utf-8"))
        verify(tree, **kwargs)
    except (OSError, ValueError) as error:
        raise AssertionError("Native profile accessibility checkpoint: " + str(error)) from error
    return tree


def signature_profile_transitions(sim):
    """Real image card→gallery and actual chat-to-V2-profile→photo→gallery round trip."""
    sim.launch_screen("chat:user:1001",sim.appearance,"--ui-test-profile-v2")
    card=lambda n: has_text("Signature photo card")(n) and (n.get("AXUniqueId") or "").startswith("message.")
    _,_,w,h=ux_next_viewport(sim)
    try:
        node=sim.wait("locally cached photo card",card,timeout=6)
    except AssertionError:
        signature_swipe(sim,w/2,h*.31,h*.66)
        node=sim.wait("actual photo card after history scroll",card)
    x,y,w,h=frame(node)
    sim.tap_at(x+w/2,y+h*.3)
    sim.wait("actual shared-media gallery",has_id("gallery.back"))
    sim.wait("covered chat title absent in gallery",has_id("chat.title"),absent=True,required=has_id("gallery.back"),timeout=6)
    signature_profile_checkpoint(sim,f"{sim.appearance}-signature-chat-photo",verify_gallery_scope)
    sim.tap("close chat photo",has_id("gallery.back"))
    sim.wait("same chat after photo",TITLE)
    sim.tap("profile from real chat title",TITLE)
    sim.wait("profile call action",has_label("Call",prefix=True))
    sim.wait("actual compact profile track",has_id("PeerInfo.ProfileMusic"))
    signature_profile_checkpoint(sim,f"{sim.appearance}-signature-profile-open",verify_profile_surface,expanded=False)
    sim.tap("expand actual profile avatar",has_id("profile.avatar"))
    sim.wait("expanded profile photo",has_id("profile.photo.expanded"))
    expanded_profile=signature_profile_checkpoint(sim,f"{sim.appearance}-signature-profile-expanded",verify_profile_surface,expanded=True)
    sim.tap("open physical center of expanded profile photo",has_id("profile.photo.expanded"))
    sim.wait("full screen avatar gallery",has_id("gallery.back"))
    sim.wait("covered profile absent in full screen avatar gallery",has_id("profile.photo.expanded"),absent=True,required=has_id("gallery.back"),timeout=6)
    signature_profile_checkpoint(sim,f"{sim.appearance}-signature-profile-photo",verify_gallery_scope,profile_before=expanded_profile)
    sim.tap("close profile photo gallery",has_id("gallery.back"))
    sim.wait("same profile after dismiss",has_label("Call",prefix=True))
    sim.wait("full screen gallery dismissed",has_id("gallery.back"),absent=True,required=has_id("profile.photo.expanded"),timeout=6)
    signature_profile_checkpoint(sim,f"{sim.appearance}-signature-profile-dismissed",verify_profile_surface,expanded=True)
    go_back(sim)
    sim.wait("same chat restored",lambda n: TITLE(n) and has_text("Мария Козлова")(n))
    sim.wait("composer after native profile return",ATTACHMENT)
    sim.snapshot(f"{sim.appearance}-signature-profile-return")


def signature_visible_rows(tree,predicate,width,height):
    # Navigation bar in the observed Studio is y64..108; never tap a row
    # partially behind it or the bottom system gesture inset.
    return [n for n in descendants(tree) if predicate(n)
            and (lambda x,y,w,h: 0<=x<x+w<=width+1 and 116<=y<y+h<=height-44)(*frame(n))]


def signature_same_row(before,after):
    def identity(n):
        return (n.get("AXIdentifier") or n.get("AXUniqueId"),n.get("AXLabel"),n.get("role"))
    return identity(before)==identity(after) and all(abs(a-b)<=.75 for a,b in zip(frame(before),frame(after)))


def signature_scroll_to(sim, description, predicate, *, x_fraction=.70, direction="later"):
    """Find a settled, wholly visible real list element, not a transient AX frame."""
    _,_,w,h=ux_next_viewport(sim)
    if direction not in ("later","earlier"):
        raise ValueError("Invalid initial Signature scroll direction")
    for attempt in range(20):
        tree=sim.screen()
        visible=signature_visible_rows(tree,predicate,w,h)
        if visible:
            # AX geometry can report an interpolated row during inertial
            # scrolling. Require two consecutive matching positions before
            # any physical touch rather than retrying a potentially delivered tap.
            old=visible[0]
            for _ in range(5):
                time.sleep(.55)
                visible=signature_visible_rows(sim.screen(),predicate,w,h)
                match=next((n for n in visible if signature_same_row(old,n)),None)
                if match is not None:
                    return match
                if not visible:
                    break
                old=visible[0]
            else:
                raise AssertionError(description+" did not settle in the actual visible list")
        # Prefer the real item's AX position, which can include offscreen rows.
        candidates=[n for n in descendants(tree) if predicate(n) and min(frame(n)[2:])>0]
        if candidates:
            scroll_later=frame(candidates[0])[1]>=116
        else:
            scroll_later=(direction=="later") if attempt<10 else (direction=="earlier")
        # Shorter gestures avoid overshooting the requested controls. The
        # original failure video scrolled past Studio's theme rows to the
        # bottom, then tapped a still-moving row on its way back.
        y1,y2=(h*.73,h*.36) if scroll_later else (h*.36,h*.73)
        signature_swipe(sim,w*x_fraction,y1,y2)
        time.sleep(.65)
    raise AssertionError(description+" did not become fully visible and settled")


def signature_tap_scroll(sim, description, predicate, *, x_fraction=.70, direction="later"):
    x,y,w,h=frame(signature_scroll_to(sim,description,predicate,x_fraction=x_fraction,direction=direction))
    sim.tap_at(x+w/2,y+h/2)


def signature_slider_value(sim,label):
    selector=lambda n: has_label(label)(n) and n.get("role")=="AXSlider" and n.get("AXValue") is not None
    return str(signature_scroll_to(sim,label,selector)["AXValue"])


def signature_change_slider(sim,label):
    selector=lambda n: has_label(label)(n) and n.get("role")=="AXSlider" and n.get("AXValue") is not None
    node=signature_scroll_to(sim,label,selector)
    original=node["AXValue"]
    # Deliberate distinct choices; confirm actual AX change, never replay a tap.
    x,y,w,h=frame(node)
    for fraction in (.27,.64):
        sim.tap_at(x+w*fraction,y+h/2)
        time.sleep(.6)
        after=sim.wait("actual slider",selector)["AXValue"]
        if after!=original:
            return str(after)
        # A list can relayout after a genuine update. Reacquire the native
        # slider before the next distinct physical choice.
        node=signature_scroll_to(sim,label,selector)
        x,y,w,h=frame(node)
    raise AssertionError("Actual slider did not change: "+label)


def signature_studio_roundtrip(sim):
    appearance=sim.appearance
    initial="Classic" if appearance=="light" else "Classic Black"
    font="Text Size";corners="Message Corners";merge="Adjust Adjacent Corners";system="System"
    def selected(label):
        return signature_scroll_to(sim,"selected "+label,lambda n: has_id("theme.selected")(n) and has_label(label)(n))
    def studio():
        signature_tap_scroll(sim,"open Banana Studio",has_label("Banana Studio",prefix=True))
        signature_scroll_to(sim,"actual studio theme options",lambda n: has_id("studio.theme.3")(n) or has_id("studio.theme.3.selected")(n))
    def preview(i,label,checkpoint):
        signature_tap_scroll(sim,"preview "+label,lambda n: has_id(f"studio.theme.{i}")(n) or has_id(f"studio.theme.{i}.selected")(n),direction="earlier")
        sim.wait("selected draft",has_id(f"studio.theme.{i}.selected"))
        sim.snapshot(f"{appearance}-signature-studio-{checkpoint}-choice")
        signature_tap_scroll(sim,"view actual preview",has_label("View preview"))
        sim.wait("actual themed preview",has_text("Preview · "+label))
        sim.snapshot(f"{appearance}-signature-studio-{checkpoint}")
    def settings():
        signature_scroll_to(sim,system,lambda n: has_label(system)(n) and n.get("AXValue") is not None,direction="earlier")
        auto=ux_next_toggle(sim,system)
        size=signature_slider_value(sim,font)
        radius=signature_slider_value(sim,corners)
        signature_scroll_to(sim,merge,lambda n: has_label(merge)(n) and n.get("AXValue") is not None)
        return auto,size,radius,ux_next_toggle(sim,merge,hit="control")
    def change(before,stage):
        signature_scroll_to(sim,system,lambda n: has_label(system)(n) and n.get("AXValue") is not None,direction="earlier")
        ux_next_toggle(sim,system,False,hit="control")
        size=signature_change_slider(sim,font)
        radius=signature_change_slider(sim,corners)
        signature_scroll_to(sim,merge,lambda n: has_label(merge)(n) and n.get("AXValue") is not None)
        ux_next_toggle(sim,merge,not before[3],hit="control")
        sim.snapshot(f"{appearance}-signature-studio-merge-{stage}")
        signature_tap_scroll(sim,"return to changed preview",has_label("View preview"))
        sim.wait("preview after size, corners and merge change",has_text("Preview ·"))
        sim.snapshot(f"{appearance}-signature-studio-controls-{stage}-preview")
        return False,size,radius,not before[3]
    def relaunch():
        marker=sim.marker("ui-test-screen.started")
        sim.launch("--ui-test-keep-data","--ui-test-language","en","--ui-test-screen","customization")
        sim.wait_for_marker(marker,"customization",70)
    selected(initial);studio()
    before=settings()
    preview(3,"BananaGram Cream","cream")
    preview(4,"BananaGram Graphite","graphite")
    change(before,"reset")
    signature_tap_scroll(sim,"reset only preview",has_label("Reset preview changes"))
    signature_scroll_to(sim,"reset draft",has_id("studio.theme.2.selected"))
    if settings()!=before:raise AssertionError("Reset lost one initial draft preference")
    signature_tap_scroll(sim,"draft changed before cancel",has_id("studio.theme.3"),direction="earlier")
    change(before,"cancel")
    sim.tap("cancel preview",has_label("Cancel"))
    selected(initial);relaunch();selected(initial);studio()
    if settings()!=before:raise AssertionError("Cancelled Studio changed persisted settings")
    target="BananaGram Graphite" if appearance=="dark" else "BananaGram Cream"
    i=4 if appearance=="dark" else 3
    signature_tap_scroll(sim,"choose applied theme",has_id(f"studio.theme.{i}"),direction="earlier")
    sim.wait("draft selected",has_id(f"studio.theme.{i}.selected"))
    after=change(before,"apply")
    sim.tap("apply draft",has_label("Apply"))
    selected(target);relaunch();selected(target)
    sim.snapshot(f"{appearance}-signature-studio-applied")
    studio()
    if settings()!=after:
        raise AssertionError("Applied font/corner/merge choices did not survive cold launch")


def signature_password_dialog_controls(node,title,action,identifier):
    """Actual native alert's single identified secure field and action.

    UIKit reports a secure UIAlertController field as TextField in AXe; its
    value, not the role's spelling, must prove complete masked entry.
    """
    if node.get("type") not in ("Sheet","Alert") or not has_label(title)(node):
        return None
    sx,sy,sw,sh=frame(node)
    if sw<=0 or sh<=0:
        return None
    def inside(child):
        x,y,w,h=frame(child)
        return w>0 and h>0 and sx-1<=x and sy-1<=y and x+w<=sx+sw+1 and y+h<=sy+sh+1
    children=list(descendants(node.get("children",[])))
    headings=[n for n in children if n.get("type")=="StaticText" and has_label(title)(n) and inside(n)]
    fields=[n for n in children if n.get("type") in ("TextField","SecureTextField") and inside(n)]
    buttons=[n for n in children if n.get("type")=="Button" and has_label(action)(n) and inside(n)]
    if len(headings)!=1 or len(fields)!=1 or len(buttons)!=1:
        return None
    field,button=fields[0],buttons[0]
    if not has_id(identifier)(field) or not has_label("Password")(field) or field.get("enabled") is not True or button.get("enabled") is not True:
        return None
    return field,button


def signature_masked_fixture_password(field):
    # Never include the raw AXValue in a failure or substitute plaintext.
    return bool(re.fullmatch(r"[•●*]{4}|4 characters?",str(field.get("AXValue") or "")))


def signature_password_field_geometry(sheet,field):
    sx,sy,_,_=frame(sheet)
    x,y,w,h=frame(field)
    return x-sx,y-sy,w,h


def signature_enter_shelf_password(sim,title,action,identifier,*,submit=None,fixture_password="2584"):
    # This is exclusively a disposable fixture, never a person-provided secret.
    if fixture_password not in ("2584","6842") or os.environ.get("BANANA_QA_CREATED_UDID")!=sim.udid and fixture_password!="2584":
        raise AssertionError("Unapproved synthetic password scope")
    def empty_dialog(n):
        controls=signature_password_dialog_controls(n,title,action,identifier)
        return controls is not None and str(controls[0].get("AXValue") or "") in ("","Password")
    before=sim.wait("actual "+title+" secure input",empty_dialog)
    field,_=signature_password_dialog_controls(before,title,action,identifier)
    expected=signature_password_field_geometry(before,field)
    x,y,w,h=frame(field)
    sim.tap_at(x+w/2,y+h/2)
    # This value exists only in an internally created disposable simulator.
    # Bypass the generic AXe error logger, which can echo the input command,
    # and never retry an input that may have been partially delivered.
    try:
        sim.run([sim.axe,"type",fixture_password,"--udid",sim.udid])
    except (RuntimeError,subprocess.TimeoutExpired) as error:
        if "Input stopped. Some input may have been sent" not in str(error):
            raise AssertionError("Secure fixture input failed") from None
    def masked_dialog(n):
        controls=signature_password_dialog_controls(n,title,action,identifier)
        if controls is None or not signature_masked_fixture_password(controls[0]):
            return False
        geometry=signature_password_field_geometry(n,controls[0])
        return all(abs(a-b)<=2.0 for a,b in zip(expected,geometry))
    after=sim.wait("actual complete masked fixture password",masked_dialog)
    _,button=signature_password_dialog_controls(after,title,action,identifier)
    x,y,w,h=frame(button)
    if submit is None:
        sim.tap_at(x+w/2,y+h/2)
    else:
        submit(button)


def signature_lock_shelf_chat(sim):
    chat=sim.wait("draft peer in chat list",MARIA)
    x,y,w,h=frame(chat)
    sim.hold_at(x+w/2,y+h/2,duration=1.35)
    sim.tap("lock metadata-bearing chat",has_label("Lock Chat"))
    signature_enter_shelf_password(sim,"Set Chat Password","Continue","archive.password.input")
    signature_enter_shelf_password(sim,"Confirm Password","Done","archive.password.confirm")
    sim.wait("redacted locked peer",lambda n: MARIA(n) and not has_text("signature shelf draft")(n))


def signature_launch_shelf_root(sim,appearance,checkpoint,stem="signature-shelf",*,legacy_archive_settings=False):
    if legacy_archive_settings and (stem!="archive-settings-lock" or not sim.udid or os.environ.get("BANANA_QA_CREATED_UDID")!=sim.udid):
        raise AssertionError("Legacy root observation requires the isolated archive settings route")
    expected="ChatListControllerImpl" if legacy_archive_settings else "ChatListV2Screen"
    marker=sim.marker("ui-test-shelf-root.json")
    sim.launch_screen("chats",appearance,"--ui-test-shelf-route")
    deadline=time.monotonic()+18
    while not marker.is_file() and time.monotonic()<deadline:
        time.sleep(.25)
    if not marker.is_file():
        raise AssertionError("Actual mounted root chat list did not report its native route")
    evidence=json.loads(marker.read_text(encoding="utf-8"))
    # Preserve a real wrong-renderer route on failure as well.
    (sim.output/f"{appearance}-{stem}-{checkpoint}-route.json").write_text(json.dumps(evidence),encoding="utf-8")
    if (evidence.get("screen")!="chats" or evidence.get("accountId")!=777001 or
            evidence.get("controller")!=expected or evidence.get("viewAttached") is not True or
            evidence.get("rootTabSelected") is not True or not all(type(evidence.get(k)) in (int,float) and evidence[k]>0 for k in ("width","height"))):
        raise AssertionError("Actual root chat list is not mounted "+expected+": "+str(evidence))


def signature_shelf_routes(sim):
    appearance=sim.appearance
    important=has_id("banana.shelf.important")
    drafts=has_id("banana.shelf.drafts")
    later=has_id("banana.shelf.replyLater")
    signature_launch_shelf_root(sim,appearance,"initial")
    sim.wait("chat list",MARIA)
    sim.wait("Important default off",important,absent=True,required=MARIA)
    reveal_chat_list_search(sim,"default-off All Chats search",allow_pull=False)
    sim.snapshot(f"{appearance}-signature-shelf-important-default-off")
    # Real settings control, not an injected preference or a fixture override. The
    # initial absence must hold before changing the switch.
    sim.launch_screen("extras:chatList",appearance)
    if ux_next_toggle(sim,"Show Important"):
        raise AssertionError("Important shortcut must default off")
    ux_next_toggle(sim,"Show Important",True)
    signature_launch_shelf_root(sim,appearance,"enabled")
    signature_target(sim,"banana.shelf.important")
    sim.wait("real Search on first All Chats page",SEARCH_OPEN)
    reveal_chat_list_search(sim,"initial All Chats search",allow_pull=False)
    sim.snapshot(f"{appearance}-signature-shelf-important")
    sim.tap("open Important from shelf",important)
    sim.wait("actual Important Focus filter",lambda n: has_label("Show")(n) and has_text("Important")(n))
    go_back(sim)
    sim.wait("chat list restored",MARIA)
    open_chat(sim)
    sim.tap("actual draft editor",signature_editable)
    marker="signature shelf draft"
    sim.type_append(INPUT,marker)
    ux_next_require_exact_draft(sim,marker)
    go_back(sim)
    signature_target(sim,"banana.shelf.drafts")
    sim.snapshot(f"{appearance}-signature-shelf-drafts")
    sim.tap("open actual Drafts Focus route",drafts)
    sim.wait("correct Drafts filter",lambda n: has_label("Show")(n) and has_text("Drafts")(n))
    sim.tap("open exact draft peer",MARIA)
    ux_next_require_exact_draft(sim,marker)
    sim.launch_screen("extras:messagesMore",appearance)
    ux_next_toggle(sim,"Message Bookmarks with Tags",True)
    signature_launch_shelf_root(sim,appearance,"cold")
    open_chat(sim)
    snippet="Как идёт работа над новым дизайном"
    ux_next_open_message_menu(sim,snippet)
    option=sim.wait("Reply Later or Mark Done",lambda n: has_label("Reply Later")(n) or has_label("Mark Done")(n))
    if has_label("Mark Done")(option):
        ux_next_menu_action(sim,"Mark Done")
        ux_next_open_message_menu(sim,snippet)
    ux_next_menu_action(sim,"Reply Later")
    go_back(sim)
    signature_target(sim,"banana.shelf.replyLater")
    sim.snapshot(f"{appearance}-signature-shelf-reply-later")
    sim.tap("open actual Later bookmarks route",later)
    sim.wait("actual Later status",lambda n: has_label("Status")(n) and has_text("Later")(n))
    sim.wait("exact marked bookmark",lambda n: has_label("Мария Козлова",prefix=True)(n) and has_text(snippet)(n))
    go_back(sim)
    sim.wait("chat list after bookmarks",MARIA)
    sim.wait("actual shelf after bookmarks return",drafts)
    open_chat_list_search(sim,"search hides shelf")
    sim.wait("search active",SEARCH_FIELD)
    sim.wait("no shelf in search",lambda n: important(n) or drafts(n) or later(n),absent=True,required=SEARCH_FIELD)
    sim.snapshot(f"{appearance}-signature-shelf-search-hidden")
    sim.tap("close actual search",lambda n: has_id("search.cancel")(n) or has_label("Cancel")(n))
    sim.wait("draft shelf restored",drafts)
    sim.launch_screen("extras:chatList",appearance)
    if not ux_next_toggle(sim,"Show Important"):
        raise AssertionError("Important opt-in was not retained")
    ux_next_toggle(sim,"Show Important",False)
    signature_launch_shelf_root(sim,appearance,"disabled")
    sim.wait("Important disabled again",important,absent=True,required=MARIA)
    signature_target(sim,"banana.shelf.drafts")
    signature_target(sim,"banana.shelf.replyLater")
    reveal_chat_list_search(sim,"disabled Important retains real Search",allow_pull=False)
    sim.snapshot(f"{appearance}-signature-shelf-important-disabled")
    # Exercise the protected-peer path with Important truly opted in, not suppressed by
    # the preference. The actual switch is checked/tapped again; no direct defaults write.
    sim.launch_screen("extras:chatList",appearance)
    if ux_next_toggle(sim,"Show Important"):
        raise AssertionError("Important disabled state was not retained")
    ux_next_toggle(sim,"Show Important",True)
    signature_launch_shelf_root(sim,appearance,"privacy-enabled")
    signature_target(sim,"banana.shelf.important")
    signature_target(sim,"banana.shelf.drafts")
    signature_target(sim,"banana.shelf.replyLater")
    reveal_chat_list_search(sim,"enabled Important before locking a peer",allow_pull=False)
    sim.snapshot(f"{appearance}-signature-shelf-privacy-enabled")
    signature_lock_shelf_chat(sim)
    # If another eligible fixture owns a chip, opening it must exclude the locked
    # exact peer; if all qualifying records were in Maria, the chip must disappear.
    for identifier,predicate in (("Important",important),("Drafts",drafts),("Later",later)):
        nodes=list(descendants(sim.screen()))
        if not any(predicate(n) and frame(n)[2]>0 and frame(n)[3]>0 for n in nodes):
            sim.wait("protected-only "+identifier+" chip absent",predicate,absent=True,required=MARIA)
        else:
            sim.tap("check other eligible "+identifier+" route",predicate)
            required=has_label("Status" if identifier=="Later" else "Show")
            sim.wait("filtered route",lambda n: required(n) and has_text(identifier)(n))
            sim.wait("locked peer excluded from route",MARIA,absent=True,required=required)
            go_back(sim);sim.wait("chat list restored",MARIA)
    sim.snapshot(f"{appearance}-signature-shelf-protected")
    sim.launch_screen("extras:chatList",appearance)
    if not ux_next_toggle(sim,"Show Important"):
        raise AssertionError("Important opt-in was lost during the real lock test")
    ux_next_toggle(sim,"Show Important",False)
    signature_launch_shelf_root(sim,appearance,"restored-off")
    sim.wait("Important off after native privacy test",important,absent=True,required=MARIA)
    reveal_chat_list_search(sim,"Search after restoring Important off",allow_pull=False)
    sim.snapshot(f"{appearance}-signature-shelf-important-restored-off")


# Separate native containment shard; no changes to the 91+8+2 baseline.
# Every credential is the existing disposable fixture password, entered into
# the actual production password UI; no synthetic authorization/state override.
def containment_forbid(sim, secret, required):
    sim.wait("protected fixture content absent", lambda n: any(
        value in str(n.get(k) or "") for value in secret
        for k in ("AXLabel","AXValue","title","AXHint")
    ), absent=True, required=required)


def containment_row(label):
    return lambda n: n.get("type")=="Button" and (n.get("AXLabel") or "").split("\n")[0] == label


def containment_hold(sim,label):
    row = sim.wait("real row "+label, containment_row(label))
    x,y,w,h=frame(row)
    if min(w,h)<44:
        raise AssertionError("Real context-menu source below 44pt")
    sim.hold_at(x+w/2,y+h/2,duration=1.35)


def containment_unlock(sim,title,*,fixture_password="2584"):
    if fixture_password not in ("2584","6842") or os.environ.get("BANANA_QA_CREATED_UDID")!=sim.udid and fixture_password!="2584":
        raise AssertionError("Unapproved synthetic password scope")
    heading=has_label(title)
    sim.wait("actual protection screen",heading)
    field=lambda n: has_id("archive.unlock.password")(n) and n.get("type") in ("TextField","SecureTextField")
    x,y,w,h=frame(sim.wait("actual secure password field",field))
    if min(w,h)<44:
        raise AssertionError("Native password field below 44pt")
    sim.tap_at(x+w/2,y+h/2)
    try:
        sim.run([sim.axe,"type",fixture_password,"--udid",sim.udid])
    except (RuntimeError,subprocess.TimeoutExpired) as error:
        if "Input stopped. Some input may have been sent" not in str(error):
            raise AssertionError("Secure fixture input failed") from None
    sim.wait("complete masked fixture password",lambda n: field(n) and signature_masked_fixture_password(n))
    button=sim.wait("real Unlock control",lambda n: has_id("archive.unlock.submit")(n) and has_label("Unlock")(n) and n.get("type")=="Button")
    x,y,w,h=frame(button)
    if min(w,h)<44:
        raise AssertionError("Native Unlock control below 44pt")
    sim.tap_at(x+w/2,y+h/2)


def containment_reveal_target(tree):
    # Match the exact type used by the pinned tool's label filter. The same
    # cached element must remain the Settings tab for all ten native contacts.
    candidates = [n for n in descendants(tree)
                  if has_label("Settings")(n) and n.get("type") == "RadioButton"]
    if len(candidates) != 1 or candidates[0].get("enabled") is not True:
        raise AssertionError("Settings tab target not unique or enabled")
    x,y,w,h = frame(candidates[0])
    applications = [n for n in descendants(tree) if n.get("type") == "Application"]
    if len(applications) != 1:
        raise AssertionError("Settings tab application frame not unique")
    ax,ay,aw,ah = frame(applications[0])
    if (min(w,h)<44 or ax>x or ay>y or x+w>ax+aw or y+h>ay+ah
            or y+h/2<ay+ah*0.75):
        raise AssertionError("Settings tab target outside the native bottom bar or below 44pt")
    return candidates[0]


def containment_reveal_batch(sim, target, log):
    # AXe 2.2.0 translates a coordinate tap by fetching the AX tree again.
    # A single process with ten coordinate steps still has ten slow reads.
    # The label/type route passes the cached roots into that translation;
    # the explicitly simulator-style event is native HID DOWN/UP (not AX
    # semantic activation). A brief post-release delay separates contacts.
    batch_help = sim.run([sim.axe,"batch","--help"])
    tap_help = sim.run([sim.axe,"tap","--help"])
    if (not all(flag in batch_help for flag in ("--step","--ax-cache","--wait-timeout","--verbose"))
            or not all(flag in tap_help for flag in ("--label","--element-type","--tap-style","--post-delay"))):
        raise AssertionError("Pinned AXe lacks verified cached native batch support")
    step = "tap --label Settings --element-type RadioButton --tap-style simulator --post-delay 0.08"
    command = [sim.axe,"batch","--udid",sim.udid,"--ax-cache","perBatch","--wait-timeout","0","--verbose"]
    for _ in range(10):
        command.extend(("--step",step))
    # Separate the navigation tap (if any) from the production rapid-tap
    # detector. This changes neither its timing nor its required tap count.
    time.sleep(0.45)
    started = time.monotonic()
    lines = []
    def capture(stream):
        for line in stream:
            lines.append((time.monotonic()-started,line.rstrip()))
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, encoding="utf-8", bufsize=1) as process:
        with ThreadPoolExecutor(max_workers=1) as pool:
            recorded = pool.submit(capture, process.stdout)
            try:
                status = process.wait(timeout=60)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
                raise
            finally:
                recorded.result()
                log.write_text(
                    f"target=Settings RadioButton frame={frame(target)}\nsteps=10 cache=perBatch native_tap_style=simulator\nstep={step}\n"
                    + "\n".join(f"{elapsed:.3f} {line}" for elapsed,line in lines)+"\n",
                    encoding="utf-8")
    # Host-time HID completion receipts are diagnostics, not proof of iOS
    # recognition. Require the complete receipt and ten real HID submissions,
    # then still require the actual Settings row and gated app flows below.
    if status != 0:
        raise AssertionError("Pinned AXe did not confirm ten complete native tap submissions")
    receipts, idle = containment_reveal_dispatches(lines)
    with log.open("a",encoding="utf-8") as stream:
        stream.write("host_receipt_gaps_seconds="+",".join(f"{(b-a)/1000:.3f}" for a,b in zip(receipts,receipts[1:]))+"\n")
    # A previous submit-to-next-start idle gap is stronger evidence than a
    # completion-to-completion gap (which includes HID execution). Compare
    # rounded values with a 2ms margin so independently archived logs agree.
    return max(idle)>402


def containment_reveal_dispatches(lines):
    starts=[]
    receipts=[]
    completed=False
    for elapsed,line in lines:
        # Use the same exact millisecond representation archived in the log.
        elapsed=int(f"{elapsed:.3f}".replace(".",""))
        if "Performing HID event..." in line:
            if completed or len(starts)!=len(receipts) or line.count("Performing HID event...")!=1:
                raise AssertionError("Pinned AXe did not confirm ten complete native tap submissions")
            starts.append(elapsed)
        if "HID event performed successfully." in line:
            if completed or len(starts)!=len(receipts)+1 or line.count("HID event performed successfully.")!=1:
                raise AssertionError("Pinned AXe did not confirm ten complete native tap submissions")
            receipts.append(elapsed)
        if line.strip()=="✓ Batch completed successfully (10 steps)":
            if completed or len(starts)!=10 or len(receipts)!=10:
                raise AssertionError("Pinned AXe did not confirm ten complete native tap submissions")
            completed=True
    if not completed or len(starts)!=10 or len(receipts)!=10:
        raise AssertionError("Pinned AXe did not confirm ten complete native tap submissions")
    return receipts,[start-end for end,start in zip(receipts,starts[1:])]


def containment_reveal_hidden_settings(tree):
    target=containment_reveal_target(tree)
    nodes=list(descendants(tree))
    secrets=("Заметки о поездке","Robin","Фотографии с поездки — в альбоме.","Offline search fixture",
             "https://example.com/design","Эскиз интерфейса","Список чатов: системная типографика")
    if (not any(has_label("Devices")(n) and min(frame(n)[2:])>0 for n in nodes)
            or any(has_label("Saved Messages")(n) and min(frame(n)[2:])>0 for n in nodes)
            or any(secret in str(n.get(k) or "") for n in nodes for secret in secrets
                   for k in ("AXLabel","AXValue","title","AXHint"))):
        raise AssertionError("Saved Messages was not hidden on the actual Settings page before the reveal")
    return target


def containment_reveal_settings(sim,checkpoint):
    sim.tap("Settings tab",has_label("Settings"),bottom=True)
    sim.wait("real Settings page",has_label("Devices"))
    settings = sim.wait("actual bottom Settings tab",lambda n: has_label("Settings")(n) and n.get("type")=="RadioButton",bottom=True)
    tree = sim.screen()
    target = containment_reveal_hidden_settings(tree)
    if frame(settings)!=frame(target):
        raise AssertionError("Native Settings tab did not settle")
    trace=sim.output/f"{sim.appearance}-archive-containment-{checkpoint}-reveal-input"
    trace.with_suffix(".ax.json").write_text(json.dumps(tree,ensure_ascii=False),encoding="utf-8")
    invalid_timing=containment_reveal_batch(sim,target,trace.with_suffix(".log"))
    hidden_reads=0
    other_reads=0
    def observe_read(tree):
        nonlocal hidden_reads,other_reads
        try:
            observed=containment_reveal_hidden_settings(tree)
            if frame(observed)!=frame(target):
                raise AssertionError("Settings tab changed during reveal wait")
            hidden_reads+=1
        except AssertionError:
            other_reads+=1
    wait_started=time.monotonic_ns()
    try:
        sim.wait("revealed actual Saved Messages Settings row",has_label("Saved Messages"),timeout=15,
                 observe_read=observe_read)
        return
    except AssertionError as error:
        reason=str(error)
        elapsed_ms=(time.monotonic_ns()-wait_started)//1_000_000
        if (not invalid_timing or reason!="revealed actual Saved Messages Settings row did not appear"
                or elapsed_ms<15000 or hidden_reads<1 or other_reads!=0):
            raise
    # Exactly one fresh physical trial is allowed, not an app-level retry:
    # ten paired HID starts/receipts completed but a measured driver idle
    # interval exceeded the product's unchanged 0.4s window. A valid-timing
    # semantic failure or partial batch is terminal. Prove no reveal and no
    # protected content on the same real Settings target before any new input.
    after=sim.screen()
    fresh=containment_reveal_hidden_settings(after)
    if frame(fresh)!=frame(target):
        raise AssertionError("Settings tab changed after timing-invalid input")
    stalled=trace.with_name(trace.name+"-timing-invalid")
    if any(path.exists() for path in (stalled.with_suffix(".log"),stalled.with_suffix(".ax.json"),
                                      stalled.with_suffix(".after.ax.json"),stalled.with_suffix(".wait.json"))):
        raise AssertionError("A timing-invalid trial was already recorded")
    trace.with_suffix(".log").rename(stalled.with_suffix(".log"))
    trace.with_suffix(".ax.json").rename(stalled.with_suffix(".ax.json"))
    stalled.with_suffix(".after.ax.json").write_text(json.dumps(after,ensure_ascii=False),encoding="utf-8")
    stalled.with_suffix(".wait.json").write_text(json.dumps(dict(
        reason=reason,elapsed_ms=elapsed_ms,hidden_reads=hidden_reads,other_reads=other_reads)),encoding="utf-8")
    trace.with_suffix(".ax.json").write_text(json.dumps(after,ensure_ascii=False),encoding="utf-8")
    # The batch itself retains the real 0.45s inter-trial reset and exactly ten
    # new native touches. The second outcome is terminal, even if stalled.
    invalid_again=containment_reveal_batch(sim,fresh,trace.with_suffix(".log"))
    sim.wait("revealed actual Saved Messages Settings row",has_label("Saved Messages"),timeout=15)
    if invalid_again:
        raise AssertionError("Second native reveal trial also had invalid driver timing")


def containment_warm_commit(sim, prefix, button, *, action, forbidden, required, omit=(), dismissal_marker=None):
    """One actual HID contact, then inspect every available warm AX sample.

    The whole original native video remains mandatory. Host times locate its
    confirm-to-warm interval for independent frame-by-frame visual review;
    they are not substituted for the video's own timestamps.
    """
    import sys
    sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"Tests"/"IndependentRelease"))
    from system_settings_toggle import physical_step,physical_transcript
    if not getattr(sim,"active_recording",None) or os.environ.get("BANANA_QA_CREATED_UDID")!=sim.udid:
        raise AssertionError("Warm protection requires a live native recording on the owned simulator")
    path=sim.output/f"{prefix}-warm-input.json"
    receipt_path=sim.output/f"{prefix}-warm-input.log"
    before=sim.screen()
    nodes=list(descendants(before))
    matches=[n for n in nodes if has_label(action)(n) and n.get("type")=="Button" and frame(n)==frame(button) and n.get("enabled") is True]
    if len(matches)!=1:
        raise AssertionError("Warm protection input no longer has its exact actual enabled target")
    if action=="Done" and not any(signature_password_dialog_controls(n,"Confirm Password","Done","archive.password.confirm") is not None
                                 and signature_masked_fixture_password(signature_password_dialog_controls(n,"Confirm Password","Done","archive.password.confirm")[0]) for n in nodes):
        raise AssertionError("Warm protection lacks actual complete masked confirmation")
    x,y,w,h=frame(button)
    px,py=round(x+w/2),round(y+h/2)
    step=physical_step((px,py))
    stamp=lambda: round((time.monotonic()-sim.recording_started_monotonic)*1000)
    argv=["batch","--udid",sim.udid,"--verbose","--step",step]
    trace=dict(scenario=sim.active_recording,action=action,udid=sim.udid,argv=argv,target=list(frame(button)),step=step,before=before,submit_ms=stamp(),receipt_ms=None,samples=[])
    def persist():
        path.write_text(json.dumps(trace,ensure_ascii=False,indent=2),encoding="utf-8")
    persist()
    command=[sim.axe,*argv]
    try:
        result=subprocess.run(command,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,encoding="utf-8",timeout=40,env={**os.environ,"FBSIMULATORCONTROL_LOG_HID_DETAILS":"true"})
    except subprocess.TimeoutExpired as error:
        partial=error.stdout or b""
        receipt_path.write_bytes(partial if isinstance(partial,bytes) else partial.encode())
        raise AssertionError("Warm protection HID contact did not complete") from None
    receipt_path.write_text(result.stdout,encoding="utf-8")
    trace["receipt_ms"]=stamp()
    persist()
    if result.returncode!=0:
        raise AssertionError("Warm protection HID contact failed; never replayed")
    try:
        physical_transcript(result.stdout,sim.udid,(px,py))
    except ValueError as error:
        raise AssertionError(str(error)) from error
    deadline=time.monotonic()+40
    dismissed=False
    while time.monotonic()<deadline:
        try:
            tree=sim.screen(timeout=max(1,min(30,deadline-time.monotonic())))
        except (RuntimeError,ValueError,subprocess.TimeoutExpired):
            raise AssertionError("Warm protection AX read failed") from None
        visible=[n for n in descendants(tree) if frame(n)[2]>0 and frame(n)[3]>0]
        trace["samples"].append(dict(elapsed_ms=stamp(),tree=tree))
        persist()
        if not visible:
            raise AssertionError("Warm protection AX tree is empty")
        still_present=any(has_label(dismissal_marker or ("Confirm Password" if action=="Done" else "Lock Chat"))(n) for n in visible)
        if still_present and dismissed:
            raise AssertionError("Warm protection confirmation reappeared")
        if not still_present:
            dismissed=True
            if any(marker in str(n.get(k) or "") for n in descendants(tree) for marker in forbidden for k in ("AXLabel","AXValue","title","AXHint")) or any(predicate(n) for n in visible for predicate in omit):
                raise AssertionError("Protected preview leaked after actual confirmation/menu dismissal")
            if all(any(predicate(n) for n in visible) for predicate in required):
                sim.snapshot(prefix+"-warm")
                return
        time.sleep(0.05)
    raise AssertionError("Actual warm protected root never became available")


def archive_scope_containment(sim):
    appearance=sim.appearance
    prefix=f"{appearance}-archive-containment"
    archive=containment_row("Archived Chats")
    saved=containment_row("Saved Messages")
    archived_peer=containment_row("Заметки о поездке")
    archived_secret=("Заметки о поездке","Фотографии с поездки — в альбоме.","Robin","Offline search fixture")
    saved_secret=("https://example.com/design","Эскиз интерфейса","Список чатов: системная типографика")
    signature_launch_shelf_root(sim,appearance,"initial",stem="archive-containment")
    sim.wait("ordinary visible archive group",archive)
    sim.wait("ordinary visible Saved Messages row",saved)
    sim.snapshot(prefix+"-before")
    sim.tap("open unprotected Archive",archive)
    intro=has_label("Got it")
    if intro(sim.wait("unprotected archive contents",lambda n: archived_peer(n) or intro(n))):
        sim.tap("dismiss initial Archive intro",intro)
    sim.wait("actual archived fixture row",archived_peer)
    sim.snapshot(prefix+"-ordinary-archive")
    go_back(sim)
    sim.wait("return to ordinary root",archive)
    containment_hold(sim,"Archived Chats")
    sim.tap("set actual Archive password from context menu",has_label("Set Archive Password"))
    signature_enter_shelf_password(sim,"Set Archive Password","Continue","archive.password.input")
    signature_enter_shelf_password(sim,"Confirm Password","Done","archive.password.confirm",submit=lambda button: containment_warm_commit(sim,prefix,button,action="Done",forbidden=archived_secret+saved_secret,required=(MARIA,),omit=(archive,saved)))
    # Warm root is proven before any process restart. Cold launch independently
    # reads the actual persisted lock from the disposable account.
    signature_launch_shelf_root(sim,appearance,"cold",stem="archive-containment")
    sim.wait("protected archive and Saved Messages omitted",lambda n: archive(n) or saved(n),absent=True,required=MARIA)
    containment_forbid(sim,archived_secret+saved_secret,MARIA)
    sim.snapshot(prefix+"-cold-hidden")
    sim.tap("ordinary Settings tab",has_label("Settings"),bottom=True)
    sim.wait("ordinary settings page",has_label("Devices"))
    sim.wait("protected Saved Messages entry hidden",has_label("Saved Messages"),absent=True,required=has_label("Devices"))
    sim.snapshot(prefix+"-settings-hidden")
    containment_reveal_settings(sim,"archive")
    sim.snapshot(prefix+"-settings-revealed")
    sim.tap("return to Chats after secret reveal",has_label("Chats"),bottom=True)
    sim.wait("title-only Archive row",archive)
    containment_forbid(sim,archived_secret+saved_secret,archive)
    sim.wait("Saved Messages history still hidden from root",saved,absent=True,required=archive)
    sim.snapshot(prefix+"-revealed")
    archive_lock=has_label("Archive Is Locked")
    for gesture in ("tap","preview"):
        if gesture=="tap":
            sim.tap("tap revealed protected Archive",archive)
        else:
            containment_hold(sim,"Archived Chats")
        sim.wait("same genuine protection screen for "+gesture,archive_lock)
        containment_forbid(sim,archived_secret+saved_secret,archive_lock)
        sim.snapshot(prefix+"-"+gesture+"-locked")
        sim.tap("cancel Archive "+gesture+" unlock",has_id("archive.unlock.close"))
        sim.wait("title-only Archive after cancellation",archive)
        containment_forbid(sim,archived_secret+saved_secret,archive)
        sim.snapshot(prefix+"-"+gesture+"-cancelled")

    sim.tap("open revealed Archive with explicit authentication",archive)
    containment_unlock(sim,"Archive Is Locked")
    if intro(sim.wait("authenticated Archive contents or native intro",lambda n: archived_peer(n) or intro(n))):
        sim.tap("dismiss native Archive intro after authentication",intro)
    sim.wait("actual archived fixture after valid password",archived_peer)
    sim.snapshot(prefix+"-unlocked")
    go_back(sim)
    sim.wait("Archive hidden again after leaving authenticated surface",archive,absent=True,required=MARIA)
    containment_forbid(sim,archived_secret+saved_secret,MARIA)
    sim.snapshot(prefix+"-relocked")

    containment_reveal_settings(sim,"saved")
    sim.tap("revealed Saved Messages settings row",has_label("Saved Messages"))
    saved_lock=has_label("Saved Messages Are Protected")
    sim.wait("genuine Saved Messages lock UI",saved_lock)
    containment_forbid(sim,saved_secret,saved_lock)
    sim.snapshot(prefix+"-saved-locked")
    sim.tap("cancel actual Saved Messages unlock",has_id("archive.unlock.close"))
    sim.wait("returned to settings after cancel",has_label("Devices"))
    sim.snapshot(prefix+"-saved-cancelled")
    # The reveal remains metadata-only, while opening saved history requires
    # the existing password UI and verified masked input.
    sim.tap("retry Saved Messages from revealed Settings",has_label("Saved Messages"))
    containment_unlock(sim,"Saved Messages Are Protected")
    saved_surface=lambda n: (TITLE(n) and has_label("Saved Messages")(n)) or has_label("Links")(n)
    sim.wait("actual Saved Messages after valid password",saved_surface)
    sim.snapshot(prefix+"-saved-unlocked")
    go_back(sim)
    sim.wait("return to settings from Saved Messages",has_label("Devices"))
    sim.wait("Saved Messages hidden after leaving",has_label("Saved Messages"),absent=True,required=has_label("Devices"))
    sim.snapshot(prefix+"-saved-relocked")

    # A protected preview's dismissal must hand off to the real password-removal
    # prompt without its deferred relock invalidating a human's input. This is
    # actual authorized removal of the disposable fixture protection, not a
    # fixture-side reset.
    containment_reveal_settings(sim,"management")
    sim.tap("Chats after final reveal",has_label("Chats"),bottom=True)
    containment_hold(sim,"Archived Chats")
    containment_unlock(sim,"Archive Is Locked")
    remove=has_label("Remove Archive Password")
    sim.wait("real authenticated Archive preview management menu",remove)
    sim.snapshot(prefix+"-management-menu")
    sim.tap("remove Archive password from authenticated preview",remove)
    sim.wait("actual management confirmation prompt",lambda n: signature_password_dialog_controls(n,"Remove Archive Password","Remove","archive.password.input") is not None)
    # Older preview-dismiss relock used to fire after 0.6s, silently invalidating
    # this prompt. Do not accept a fast artificial submission that hides the race.
    time.sleep(1.0)
    sim.snapshot(prefix+"-management-prompt")
    signature_enter_shelf_password(sim,"Remove Archive Password","Remove","archive.password.input")
    sim.wait("unprotected Archive preview restored",lambda n: archive(n) and has_text("Заметки о поездке")(n))
    sim.wait("unprotected Saved Messages preview restored",lambda n: saved(n) and has_text("https://example.com/design")(n))
    sim.snapshot(prefix+"-management-removed")


def archive_settings_lock_regression(sim):
    archive_settings_lifecycle(sim,legacy=False)


def archive_settings_legacy_lock_regression(sim):
    # Persist the actual native Debug setting on this distinct owned device;
    # terminating and reopening is obligatory because the root decision latches.
    if not sim.udid or os.environ.get("BANANA_QA_CREATED_UDID")!=sim.udid:
        raise AssertionError("Legacy archive requires exact owned simulator")
    marker=sim.marker("ui-test-legacy-archive-prepared")
    sim.launch("--ui-test-keep-data","--ui-test-screen","qa-prepare-legacy-archive-root","--ui-test-owned-archive-udid",sim.udid)
    sim.wait_for_marker(marker,sim.udid.upper(),30)
    archive_settings_lifecycle(sim,legacy=True)


def archive_settings_lifecycle(sim,*,legacy):
    """Actual user route: open Archive > More > Archive Settings > set password.
    Must lock immediately without restart, including after Lock Now and change.
    Separate opt-in from the settled five-case Archive containment lane.
    """
    appearance=sim.appearance
    prefix=f"{appearance}-archive-settings-lock"
    archive=containment_row("Archived Chats")
    saved=containment_row("Saved Messages")
    archived_peer=containment_row("Заметки о поездке")
    archived_secret=("Заметки о поездке","Фотографии с поездки — в альбоме.","Robin","Offline search fixture")
    saved_secret=("https://example.com/design","Эскиз интерфейса","Список чатов: системная типографика")
    forbidden=archived_secret+saved_secret
    settings_title=has_label("Protected Archive")
    intro=has_label("Got it")

    def unique_button(label,description):
        sim.wait(description,lambda n: has_label(label)(n) and n.get("type")=="Button" and n.get("enabled") is True)
        nodes=[n for n in descendants(sim.screen()) if has_label(label)(n) and n.get("type")=="Button" and n.get("enabled") is True and min(frame(n)[2:])>=44]
        if len(nodes)!=1:
            raise AssertionError(description+" lacks a unique native 44pt enabled target")
        return nodes[0]
    def tap_button(label,description):
        x,y,w,h=frame(unique_button(label,description))
        sim.tap_at(x+w/2,y+h/2)
    def open_archive_settings():
        sim.wait("actual Archive fixture before opening settings",archived_peer)
        tap_button("More","real Archive More button")
        sim.tap("actual Archive Settings menu item",has_label("Archive Settings"))
        sim.wait("actual Protected Archive settings",settings_title)
    def reveal_archive(checkpoint):
        containment_reveal_settings(sim,checkpoint)
        sim.tap("Chats after native reveal",has_label("Chats"),bottom=True)
        sim.wait("title-only Archive revealed",archive)
        containment_forbid(sim,forbidden,archive)
    def open_locked(checkpoint,password=None):
        sim.tap("actual protected Archive "+checkpoint,archive)
        sim.wait("actual native password challenge "+checkpoint,has_label("Archive Is Locked"))
        containment_forbid(sim,forbidden,has_label("Archive Is Locked"))
        sim.snapshot(prefix+"-"+checkpoint+"-challenge")
        if password is not None:
            containment_unlock(sim,"Archive Is Locked",fixture_password=password)
            if intro(sim.wait("authenticated Archive or intro",lambda n: archived_peer(n) or intro(n))):
                sim.tap("dismiss native Archive intro",intro)
            sim.wait("actual archived fixture only after password",archived_peer)
    def warm_commit(button,checkpoint,action="Done",dismissal_marker=None):
        containment_warm_commit(sim,prefix+"-"+checkpoint,button,action=action,forbidden=forbidden,
            required=(MARIA,),omit=(archive,saved),dismissal_marker=dismissal_marker)

    signature_launch_shelf_root(sim,appearance,"initial",stem="archive-settings-lock",legacy_archive_settings=legacy)
    sim.wait("ordinary Archive root row",archive)
    sim.tap("open ordinary Archive",archive)
    if intro(sim.wait("ordinary Archive or intro",lambda n: archived_peer(n) or intro(n))):
        sim.tap("dismiss initial native Archive intro",intro)
    open_archive_settings()
    sim.snapshot(prefix+"-unconfigured-settings")
    tap_button("Set Archive Password","actual Settings enrollment action")
    signature_enter_shelf_password(sim,"Set Archive Password","Continue","archive.password.input")
    signature_enter_shelf_password(sim,"Confirm Password","Done","archive.password.confirm",
        submit=lambda button: warm_commit(button,"enrollment"))

    # The actual user failure was immediate re-entry without any password
    # challenge, despite persisted status ON. No cold restart before this.
    reveal_archive("settings-route-immediate")
    open_locked("immediate")
    sim.tap("cancel first actual challenge",has_id("archive.unlock.close"))
    sim.wait("title-only Archive after cancellation",archive)
    containment_forbid(sim,forbidden,archive)
    open_locked("explicit-unlock","2584")
    open_archive_settings()
    sim.wait("persisted Archive settings status",has_label("Archive and Saved Messages are protected"))
    sim.snapshot(prefix+"-persisted-settings")
    warm_commit(unique_button("Lock Now","real Lock Now action"),"lock-now",action="Lock Now",dismissal_marker="Protected Archive")

    reveal_archive("settings-route-lock-now")
    open_locked("lock-now-reentry","2584")
    open_archive_settings()
    tap_button("Change Password","actual change password action")
    signature_enter_shelf_password(sim,"Archive Password","Continue","archive.password.input")
    signature_enter_shelf_password(sim,"Set Archive Password","Continue","archive.password.input",fixture_password="6842")
    signature_enter_shelf_password(sim,"Confirm Password","Done","archive.password.confirm",fixture_password="6842",
        submit=lambda button: warm_commit(button,"change"))

    # A second independent cold launch reads the persisted replacement and
    # proves the earlier password cannot reopen the protected content.
    signature_launch_shelf_root(sim,appearance,"cold",stem="archive-settings-lock",legacy_archive_settings=legacy)
    sim.wait("persisted Archive hidden after restart",archive,absent=True,required=MARIA)
    containment_forbid(sim,forbidden,MARIA)
    reveal_archive("settings-route-cold")
    open_locked("cold")
    containment_unlock(sim,"Archive Is Locked",fixture_password="2584")
    sim.wait("actual old password rejection",has_label("Incorrect password",prefix=True))
    containment_forbid(sim,forbidden,has_label("Archive Is Locked"))
    sim.snapshot(prefix+"-old-password-rejected")
    containment_unlock(sim,"Archive Is Locked",fixture_password="6842")
    sim.wait("actual Archive after replacement password",archived_peer)
    sim.snapshot(prefix+"-replacement-unlocked")
    go_back(sim)
    sim.wait("Archive hidden again after leaving authenticated surface",archive,absent=True,required=MARIA)
    containment_forbid(sim,forbidden,MARIA)
    sim.snapshot(prefix+"-back-relocked")

    # Explicit removal through the actual authenticated management menu;
    # no fixture reset substitutes for password lifecycle.
    reveal_archive("settings-route-remove")
    containment_hold(sim,"Archived Chats")
    containment_unlock(sim,"Archive Is Locked",fixture_password="6842")
    sim.wait("real authenticated Archive preview menu",has_label("Remove Archive Password"))
    sim.tap("remove tested password from authenticated preview",has_label("Remove Archive Password"))
    sim.wait("actual remove confirmation",lambda n: signature_password_dialog_controls(n,"Remove Archive Password","Remove","archive.password.input") is not None)
    time.sleep(1.0)
    signature_enter_shelf_password(sim,"Remove Archive Password","Remove","archive.password.input",fixture_password="6842")
    sim.wait("ordinary Archive preview restored only after authorized removal",lambda n: archive(n) and has_text("Заметки о поездке")(n))
    sim.wait("ordinary Saved Messages restored only after authorized removal",lambda n: saved(n) and has_text("https://example.com/design")(n))
    sim.snapshot(prefix+"-removed")


def individual_preview_containment(sim):
    appearance=sim.appearance
    prefix=f"{appearance}-individual-containment"
    preview=("Жду фотографий с поездки","Как идёт работа над новым дизайном")
    signature_launch_shelf_root(sim,appearance,"initial",stem="individual-containment")
    sim.wait("ordinary native preview",lambda n: MARIA(n) and has_text(preview[0])(n))
    sim.snapshot(prefix+"-before")
    hold_seeded_chat(sim,has_text(preview[0]))
    sim.tap("set individual chat lock",has_label("Lock Chat"))
    signature_enter_shelf_password(sim,"Set Chat Password","Continue","archive.password.input")
    archive=containment_row("Archived Chats")
    saved=containment_row("Saved Messages")
    signature_enter_shelf_password(sim,"Confirm Password","Done","archive.password.confirm",submit=lambda button: containment_warm_commit(sim,prefix,button,action="Done",forbidden=preview,required=(MARIA,archive,saved)))
    sim.wait("protected row still available",MARIA)
    containment_forbid(sim,preview,MARIA)
    sim.snapshot(prefix+"-redacted")

    # The already-configured password must lock a second peer without waiting
    # for an ordinary preview to leak during the menu dismissal.
    victor=containment_row("Виктор Кравцов")
    victor_preview="Спасибо, посмотрю вечером"
    sim.wait("ordinary second peer preview before adding lock",lambda n: victor(n) and has_text(victor_preview)(n))
    sim.snapshot(prefix+"-second-before")
    containment_hold(sim,"Виктор Кравцов")
    add=sim.wait("actual existing-password add lock action",has_label("Lock Chat"))
    containment_warm_commit(sim,prefix+"-second",add,action="Lock Chat",forbidden=preview+(victor_preview,),required=(MARIA,victor,archive,saved))
    containment_hold(sim,"Мария Козлова")
    remove=has_label("Remove Chat Lock")
    sim.wait("only lock-management context action",remove)
    containment_forbid(sim,preview,remove)
    sim.snapshot(prefix+"-reference-menu")
    sim.tap("open removal authorization from reference-only menu",remove)
    locked=has_label("Locked Chat")
    sim.wait("real password before removal",locked)
    containment_forbid(sim,preview,locked)
    sim.snapshot(prefix+"-remove-locked")
    sim.tap("cancel removal",has_id("archive.unlock.close"))
    sim.wait("original row after cancel",MARIA)
    containment_forbid(sim,preview,MARIA)
    sim.snapshot(prefix+"-remove-cancelled")
    sim.tap("tap locked peer",MARIA)
    sim.wait("actual Locked Chat page",locked)
    containment_forbid(sim,preview,locked)
    sim.tap("cancel opening protected chat",has_id("archive.unlock.close"))
    sim.wait("original row without revealing history",MARIA)
    containment_forbid(sim,preview,MARIA)
    sim.tap("retry actual locked peer",MARIA)
    containment_unlock(sim,"Locked Chat")
    sim.wait("real previously protected fixture history",fixture_message)
    sim.snapshot(prefix+"-unlocked")
    go_back(sim)
    sim.wait("protected row after leaving conversation",MARIA)
    containment_forbid(sim,preview,MARIA)
    sim.snapshot(prefix+"-relocked")

    # Removing the last individual-only protection retains both standard
    # targets off. Drive the actual authenticated removal, then generic setup
    # on the SAME account/process; never use a fixture-side reset.
    sim.wait("ordinary Archive after individual relock",archive)
    containment_hold(sim,"Archived Chats")
    remove_password=has_label("Remove Archive Password")
    sim.wait("actual generic password removal from individual-only account",remove_password)
    sim.tap("remove actual individual-only password",remove_password)
    signature_enter_shelf_password(sim,"Remove Archive Password","Remove","archive.password.input")
    sim.wait("both individual previews unprotected after actual removal",lambda n: MARIA(n) and has_text(preview[0])(n))
    sim.wait("ordinary second peer after actual removal",lambda n: victor(n) and has_text(victor_preview)(n))
    sim.wait("ordinary Archive after actual password removal",lambda n: archive(n) and has_text("Заметки о поездке")(n))
    sim.wait("ordinary Saved after actual removal",lambda n: saved(n) and has_text("https://example.com/design")(n))
    sim.snapshot(prefix+"-generic-before")
    containment_hold(sim,"Archived Chats")
    sim.tap("set generic Archive password after individual-only removal",has_label("Set Archive Password"))
    signature_enter_shelf_password(sim,"Set Archive Password","Continue","archive.password.input")
    archived_secret=("Заметки о поездке","Фотографии с поездки — в альбоме.","Robin","Offline search fixture")
    signature_enter_shelf_password(sim,"Confirm Password","Done","archive.password.confirm",submit=lambda button: containment_warm_commit(sim,prefix+"-generic",button,action="Done",forbidden=archived_secret,required=(MARIA,victor,saved),omit=(archive,)))
    sim.wait("nonprotected Saved preview remains after generic setup",lambda n: saved(n) and has_text("https://example.com/design")(n))
    sim.wait("first previously individually locked preview remains ordinary",lambda n: MARIA(n) and has_text(preview[0])(n))
    sim.wait("second previously individually locked preview remains ordinary",lambda n: victor(n) and has_text(victor_preview)(n))
    containment_forbid(sim,archived_secret,MARIA)
    sim.snapshot(prefix+"-generic-settled")


def archive_tablet_master_selection(sim):
    appearance=sim.appearance
    signature_launch_shelf_root(sim,appearance,"tablet",stem="archive-containment")
    open_chat(sim)
    victor=containment_row("Виктор Кравцов")
    first=sim.wait("visible master while Maria detail is open",victor)
    detail=sim.wait("Maria detail title",lambda n: TITLE(n) and has_label("Мария Козлова")(n))
    x,y,w,h=frame(first)
    if x+w>frame(detail)[0]+2:
        raise AssertionError("Actual tablet master/detail side-by-side geometry absent")
    sim.snapshot("tablet-master-first")
    sim.tap("second chat from visible master",victor)
    sim.wait("Victor detail opened by master selection",lambda n: TITLE(n) and has_label("Виктор Кравцов")(n))
    sim.wait("actual Victor fixture history",lambda n: str(n.get("AXUniqueId") or "").startswith("message.") and has_text("Спасибо, посмотрю вечером")(n))
    sim.wait("master still visible after changing detail",MARIA)
    sim.snapshot("tablet-master-second")


ARCHIVE_CONTAINMENT_TESTS=((archive_scope_containment,None),(individual_preview_containment,None))


def signature_system_toggle(sim,label):
    """One real Settings tap only when fresh native evidence proves OFF."""
    import hashlib
    import sys
    import tempfile
    # Reuse the same strict, bounded sRGB decoder/geometry classifier offline.
    verifier_dir=Path(__file__).resolve().parents[1]/"Tests"/"IndependentRelease"
    if str(verifier_dir) not in sys.path:
        sys.path.insert(0,str(verifier_dir))
    from system_settings_toggle import context,valued_target,visual_target,known_visual_target,KNOWN_IDS,same_target,png_scale,off_touch_point,physical_step,physical_transcript
    if os.environ.get("BANANA_QA_CREATED_UDID")!=sim.udid:
        raise AssertionError("System accessibility controls require a disposable QA device")
    stem=sim.output/("native-settings-"+label.lower().replace(" ","-"))
    with tempfile.TemporaryDirectory(prefix="banana-system-toggle-") as td:
        work=Path(td)
        ocr_binary=work/"settings-ocr"
        sequence=0

        def capture(deadline=None):
            nonlocal sequence
            sequence+=1
            trace=stem.with_name(f"{stem.name}-capture-{sequence:03d}")
            def record(suffix,value):
                trace.with_suffix(suffix).write_text(json.dumps(value,ensure_ascii=False),encoding="utf-8")
            def remaining(maximum):
                if deadline is None:
                    return maximum
                seconds=deadline-time.monotonic()
                if seconds<=0:
                    raise TimeoutError("Native Settings evidence deadline reached")
                return min(maximum,seconds)
            width=height=0
            try:
                # Preserve every actual capture BEFORE label/row matching.
                # A navigation transition can expose a heading before the
                # accessibility rows and screenshot reach the same frame.
                tree=sim.screen(timeout=remaining(30))
                record(".ax-before.json",tree)
                path=trace.with_suffix(".png")
                sim.simctl("io","screenshot",str(path),timeout=remaining(30))
                raw=path.read_bytes()
                _,width,height,_=context(tree,label)
                png_scale(raw,width,height)
                first_valued=valued_target(tree,label)
                ocr=None
                if first_valued is None:
                    if not ocr_binary.exists():
                        source=Path(__file__).with_name("signature_settings_ocr.swift")
                        sim.run(["xcrun","swiftc",str(source),"-o",str(ocr_binary)],timeout=remaining(30))
                    observed_raw=sim.run([str(ocr_binary),str(path)],timeout=remaining(10))
                    trace.with_suffix(".ocr.raw.txt").write_text(observed_raw,encoding="utf-8")
                    observed=json.loads(observed_raw)
                    ocr=dict(sha256=hashlib.sha256(raw).hexdigest(),observations=observed)
                    record(".ocr.json",ocr)
                settled_tree=sim.screen(timeout=remaining(30))
                record(".ax-after.json",settled_tree)
                context(settled_tree,label)
                second_valued=valued_target(settled_tree,label)
                if first_valued is not None or second_valued is not None:
                    target,settled=first_valued,second_valued
                elif ocr is not None:
                    resolve=known_visual_target if label in KNOWN_IDS else visual_target
                    target=resolve(tree,raw,label,ocr)
                    settled=resolve(settled_tree,raw,label,ocr)
                else:
                    target=settled=None
                if target is None and settled is None:
                    # A known Motion row or unmatched visible exact label
                    # must settle; never swipe while its mapping is unclear.
                    moving=label in KNOWN_IDS
                    record(".status.json",dict(result="unsettled" if moving else "not-visible"))
                    return None,width,height,moving
                if target is None or settled is None or not same_target(target,settled) or target["state"]!=settled["state"]:
                    record(".status.json",dict(result="unsettled"))
                    return None,width,height,True
                record(".status.json",dict(result="matched",target=settled))
                return (settled,settled_tree,raw,trace.name),width,height,False
            except (ValueError,RuntimeError,subprocess.TimeoutExpired,TimeoutError) as error:
                record(".status.json",dict(result="error",type=type(error).__name__,error=str(error)))
                reason=str(error)
                # Only bounded fresh *observations* recover a transient
                # page/row/switch mismatch. No swipe or tap on ambiguity.
                transient=(
                    reason.startswith("Not the exact native Settings page for ") or
                    reason in ("Exact Settings label did not map to one enabled AX row",
                               "Native target text is ambiguous","Duplicate proven Settings native identifier",
                               "Unusable proven Settings native row","Ambiguous valued Settings toggle",
                               "Readable Settings label does not match its proven native identifier",
                               "Known native Settings value conflicts with actual switch pixels",
                               "Native Settings switch track/thumb state ambiguous",
                               "Native Settings switch track does not end inside the row"))
                if transient and (deadline is None or not reason.startswith("Not the exact native Settings page for ")):
                    return None,width,height,True
                # Fail as a real scenario, retaining the original error and
                # actual raw capture, not an unreported ValueError traceback.
                raise AssertionError("Native Settings observation failed: "+reason) from error

        def captured_receipt(sample):
            target,_,raw,capture_prefix=sample
            return {**target,"screenshot_sha256":hashlib.sha256(raw).hexdigest(),"capture_prefix":capture_prefix}

        def persist(base,sample):
            _,tree,raw,_=sample
            base.with_suffix(".png").write_bytes(raw)
            base.with_suffix(".json").write_text(json.dumps(tree,ensure_ascii=False),encoding="utf-8")
            return captured_receipt(sample)

        preceding=None
        before=None
        missing=False
        for attempt in range(20):
            sample,width,height,moving=capture()
            if sample is not None:
                missing=False
                time.sleep(.55)
                second,_,_,_=capture()
                if second is not None and same_target(sample[0],second[0]) and sample[0]["state"]==second[0]["state"]:
                    preceding=sample
                    before=second
                    break
                time.sleep(.55)
                continue
            if moving:
                missing=False
                time.sleep(.55)
                continue
            if not missing:
                missing=True
                time.sleep(.55)
                continue
            missing=False
            y1,y2=(height*.73,height*.36) if attempt<10 else (height*.36,height*.73)
            signature_swipe(sim,width*.70,y1,y2)
            time.sleep(.65)
        if before is None or preceding is None:
            raise AssertionError(label+" did not become fully visible and settled on actual Settings page")
        prior=captured_receipt(preceding)
        first=persist(stem.with_name(stem.name+"-before"),before)
        tapped=not first["state"]
        dispatch_path=stem.with_suffix(".dispatch.json")
        log=stem.with_suffix(".dispatch.log")
        dispatch=dict(mode="physical" if tapped else "already-on",
                      capture_prefix=first["capture_prefix"],screenshot_sha256=first["screenshot_sha256"],udid=sim.udid)
        if tapped:
            # The pinned physical style is a real DOWN/UP native contact;
            # direct Indigo holds 250ms. Send exactly once, never through the
            # generic retrying coordinate helper, and preserve raw receipts.
            batch_help=sim.run([sim.axe,"batch","--help"])
            tap_help=sim.run([sim.axe,"tap","--help"])
            if not all(flag in batch_help for flag in ("--step","--verbose")) or "--tap-style" not in tap_help:
                raise AssertionError("Pinned AXe lacks actual native physical batch support")
            try:
                point=off_touch_point(label,first,before[2])
            except ValueError as error:
                raise AssertionError(str(error)) from error
            step=physical_step(point)
            dispatch.update(point=point,step=step)
            dispatch_path.write_text(json.dumps(dispatch),encoding="utf-8")
            command=[sim.axe,"batch","--udid",sim.udid,"--verbose","--step",step]
            try:
                result=subprocess.run(command,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,
                                      text=True,encoding="utf-8",timeout=60,
                                      env={**os.environ,"FBSIMULATORCONTROL_LOG_HID_DETAILS":"true"})
            except subprocess.TimeoutExpired as error:
                partial=error.stdout or ""
                log.write_text(partial.decode("utf-8","replace") if isinstance(partial,bytes) else partial,encoding="utf-8")
                raise AssertionError("One native physical input timed out; never replayed") from error
            transcript=result.stdout
            log.write_text(transcript,encoding="utf-8")
            dispatch.update(returncode=result.returncode,transcript_sha256=hashlib.sha256(transcript.encode()).hexdigest())
            if result.returncode!=0:
                dispatch_path.write_text(json.dumps(dispatch),encoding="utf-8")
                raise AssertionError("One native physical input failed; never replayed")
            try:
                physical_transcript(transcript,sim.udid,point)
            except ValueError as error:
                dispatch_path.write_text(json.dumps(dispatch),encoding="utf-8")
                raise AssertionError(str(error)) from error
        else:
            log.write_text("",encoding="utf-8")
        dispatch_path.write_text(json.dumps(dispatch),encoding="utf-8")
        # Keep the existing 40s OS-enabled deadline, but never send a second
        # toggle if the actual first tap cannot be proven. Verify even an
        # already-ON control again from a fresh screenshot/AX pair.
        deadline=time.monotonic()+40
        time.sleep(.55)
        after=None
        while time.monotonic()<deadline:
            sample,_,_,moving=capture(deadline)
            if sample is not None:
                if not same_target(first,sample[0]):
                    raise AssertionError("Native system toggle changed target")
                if sample[0]["state"] is True and time.monotonic()<deadline:
                    after=sample
                    break
            time.sleep(.7)
        if after is None:
            raise AssertionError("OS enabled "+label+" did not appear in fresh native evidence")
        last=persist(stem,after)
        stem.with_suffix(".state.json").write_text(json.dumps(dict(preceding=prior,before=first,after=last,taps=int(tapped)),ensure_ascii=False),encoding="utf-8")


def signature_enable_reduced_traits(sim):
    """Use Apple's Settings UI, not an injected trait or guessed defaults key."""
    if os.environ.get("BANANA_QA_CREATED_UDID")!=sim.udid:
        raise AssertionError("Reduced accessibility traits may be changed only on the disposable QA device")
    sim.stop()
    launched=sim.simctl("launch","com.apple.Preferences")
    if __package__:
        from .signature_settings_root import settings_readiness
    else:
        from signature_settings_root import settings_readiness
    with settings_readiness(sim,launched) as readiness:
        x,y,w,h=readiness.wait("root")
        # One actual navigation touch only after two independent native AX +
        # screenshot + Vision observations. Never replay, scroll, dismiss, or
        # relaunch during startup. Command success alone is NOT delivery proof:
        # the real destination must be positively observed before any further input.
        command=[sim.axe,"tap","-x",str(round(x+w/2)),"-y",str(round(y+h/2)),
                 "--tap-style","simulator","--udid",sim.udid]
        receipt={"command":command}
        navigation=readiness.output/"accessibility-navigation.json"
        try:
            receipt["response"]=sim.run(command,timeout=readiness.remaining(30))
        except (RuntimeError,subprocess.TimeoutExpired,AssertionError) as error:
            receipt["error"]=str(error)
            navigation.write_text(json.dumps(receipt),encoding="utf-8")
            raise
        navigation.write_text(json.dumps(receipt),encoding="utf-8")
        readiness.wait("accessibility")
    signature_tap_scroll(sim,"system Motion",has_label("Motion"))
    signature_system_toggle(sim,"Reduce Motion")
    sim.tap("return to Accessibility",lambda n: has_label("Accessibility")(n) or has_label("Back",prefix=True)(n))
    signature_tap_scroll(sim,"system Display & Text Size",has_label("Display & Text Size"))
    signature_system_toggle(sim,"Reduce Transparency")
    sim.simctl("terminate","com.apple.Preferences",check=False)


def signature_constrained_composer(sim):
    """Narrow landscape + real keyboard, real menu fallback; never send draft."""
    stem=f"{sim.appearance}-signature-layout-constrained"
    marker=sim.marker("ui-test-traits.json")
    screen="chat:user:1001:ai-composer"
    sim.launch_screen(screen,sim.appearance,"--ui-test-landscape")
    traits=json.loads(marker.read_text(encoding="utf-8"))
    if traits.get("screen")!=screen:
        raise AssertionError("Missing actual constrained conversation traits")
    _,_,width,height=ux_next_viewport(sim)
    record={"screen":screen,"width":width,"height":height}
    # An unsupported geometry request is not evidence of fallback behavior.
    if width<=height or traits.get("width",0)<=traits.get("height",0):
        record["status"]="orientation-not-reproduced"
        sim.snapshot(stem)
    else:
        sim.tap("focus actual AI composer",INPUT)
        try:
            wait_for_keyboard(sim,"real landscape software keyboard")
        except AssertionError:
            record["status"]="keyboard-not-reproduced"
            sim.snapshot(stem)
        else:
            draft="Signature QA draft, do not send."
            before=sim.wait("active composer",INPUT).get("AXValue") or ""
            sim.type_append(INPUT,draft)
            expected=before+draft
            sim.wait("exact unsent draft before menu",lambda n: INPUT(n) and n.get("AXValue")==expected)
            # Verify typing didn't dismiss the actual constrained keyboard.
            try:
                wait_for_keyboard(sim,"software keyboard still present after typing")
            except AssertionError:
                record["status"]="keyboard-not-reproduced"
                sim.snapshot(stem)
            else:
                a=frame(signature_target(sim,"chat.attachment"))
                editor_nodes=[n for n in descendants(sim.screen())
                              if has_id("chat.ai-editor")(n) and min(frame(n)[2:])>0]
                if editor_nodes:
                    e=frame(signature_target(sim,"chat.ai-editor"))
                    if min(a[0]+a[2],e[0]+e[2])>max(a[0],e[0]) and min(a[1]+a[3],e[1]+e[3])>max(a[1],e[1]):
                        raise AssertionError("AI Editor overlaps attachment in constrained layout")
                    record["directEditorVisible"]=True
                else:
                    record["directEditorVisible"]=False
                sim.snapshot(stem)
                send=frame(sim.wait("actual Send action",has_label("Send"),bottom=True))
                sim.hold_at(send[0]+send[2]/2,send[1]+send[3]/2,duration=1.1)
                sim.wait("actual native rewrite menu",has_label("Rewrite with AI"))
                sim.snapshot(stem+"-menu")
                sim.tap("open AI Editor through menu without sending",has_label("Rewrite with AI"))
                sim.wait("actual AI Editor grammar action",has_label("Fix"))
                sim.snapshot(stem+"-editor")
                record["status"]="direct-and-menu" if editor_nodes else "fallback-menu"
                # This fixture is disposable; don't commit the draft or send.
    (sim.output/"constrained-composer.json").write_text(json.dumps(record),encoding="utf-8")


def signature_layout(sim):
    """Real secondary-device traits + actual localized Studio entry/preview."""
    appearance=sim.appearance
    signature_enable_reduced_traits(sim)
    sim.simctl("ui","content_size","accessibility-extra-extra-extra-large")
    sim.simctl("ui","increase_contrast","enabled")
    try:
        marker=sim.marker("ui-test-screen.started")
        trait_marker=sim.marker("ui-test-traits.json")
        sim.launch("--ui-test-keep-data","--ui-test-theme","day" if appearance=="light" else "night",
                   "--ui-test-language","ru","--ui-test-screen","customization")
        sim.wait_for_marker(marker,"customization",70)
        traits=json.loads(trait_marker.read_text(encoding="utf-8"))
        if traits.get("screen")!="customization" or not traits.get("largestText") or not traits.get("highContrast") or traits.get("reduceMotion") is not True or traits.get("reduceTransparency") is not True:
            raise AssertionError("Signature layout did not apply actual system XL/contrast/Reduce Motion/Reduce Transparency")
        kind=os.environ.get("BANANA_QA_SIGNATURE_LAYOUT")
        if kind=="narrow" and not (0<traits["width"]<=390 and traits.get("tablet") is False):
            raise AssertionError("Not actual narrow phone layout")
        if kind=="tablet" and traits.get("tablet") is not True:
            raise AssertionError("Not actual tablet layout")
        (sim.output/"layout-traits.json").write_text(json.dumps(traits),encoding="utf-8")
        signature_tap_scroll(sim,"localized Banana Studio",has_label("Banana Studio",prefix=True))
        i=3 if appearance=="light" else 4
        signature_tap_scroll(sim,"actual localized preview choice",has_id(f"studio.theme.{i}"))
        sim.wait("draft selected",has_id(f"studio.theme.{i}.selected"))
        signature_tap_scroll(sim,"return to localized preview",has_label("К предпросмотру"))
        sim.wait("localized preview title",has_text("Предпросмотр"))
        sim.snapshot(f"{appearance}-signature-layout-preview")
        # Capture real private conversation, pinned bar and composer under the
        # exact same verified native accessiblity traits, not only Studio.
        marker=sim.marker("ui-test-screen.started")
        trait_marker=sim.marker("ui-test-traits.json")
        sim.launch("--ui-test-keep-data","--ui-test-theme","day" if appearance=="light" else "night",
                   "--ui-test-language","ru","--ui-test-screen","chat:user:1002")
        sim.wait_for_marker(marker,"chat:user:1002",70)
        chat_traits=json.loads(trait_marker.read_text(encoding="utf-8"))
        if chat_traits.get("screen")!="chat:user:1002" or not all(chat_traits.get(k) is True for k in ("largestText","highContrast","reduceMotion","reduceTransparency")):
            raise AssertionError("Actual dialogue fallback traits were lost between routes")
        (sim.output/"dialogue-traits.json").write_text(json.dumps(chat_traits),encoding="utf-8")
        sim.wait("actual dialogue title under fallback",TITLE)
        signature_pinned_controls(sim)
        sim.wait("actual composer",INPUT)
        sim.snapshot(f"{appearance}-signature-layout-dialogue")
        if kind=="narrow":
            signature_constrained_composer(sim)
    finally:
        try:sim.simctl("ui","content_size","large")
        finally:sim.simctl("ui","increase_contrast","disabled")

# Dedicated real gift fixture cases. Never run these on an attached/user device.
GIFT_ROUTE_PREFIX="gift-preview-"
GIFT_TEXT={
    "en": {"title":"Gift preview","unsent":"Not sent yet","insuff":"Get more Stars",
           "unknown":"Check Stars balance","confirm":"Confirm sending?","recipient":"Recipient:","gift":"Star gift","currency":"50 Stars","cancel":("Cancel",),
           "approve":("Confirm send",),"ok":("OK",),"balance":"Balance","price":"Price","unavailable":"Balance unavailable","editor":"Enter Message (Optional)"},
    "ru": {"title":"Предпросмотр подарка","unsent":"Ещё не отправлен","insuff":"Пополнить баланс звёзд",
           "unknown":"Проверить баланс","confirm":"Подтвердить отправку?","recipient":"Получатель:","gift":"Подарок за звёзды","currency":"50 звёзд","cancel":("Отмена","Cancel"),
           "approve":("Подтвердить отправку",),"ok":("OK","ОК","Хорошо"),
           "balance":"Баланс","price":"Стоимость","unavailable":"Баланс неизвестен","editor":"Введите сообщение"},
}


def gift_context(sim,state):
    if os.environ.get("BANANA_QA_CREATED_UDID")!=sim.udid:
        raise AssertionError("Gift checkout QA is allowed only on a newly created disposable simulator")
    layout=os.environ.get("BANANA_QA_GIFT_LAYOUT")
    language=os.environ.get("BANANA_QA_GIFT_LANGUAGE")
    if (layout,language,sim.appearance) not in (("mobile","en","light"),("narrow","ru","dark"),("tablet","en","light")):
        raise AssertionError("Unexpected actual gift QA layout/language/appearance")
    sim.simctl("ui","content_size","large" if layout=="mobile" else "accessibility-extra-extra-extra-large")
    sim.simctl("ui","increase_contrast","disabled" if layout=="mobile" else "enabled")
    route=GIFT_ROUTE_PREFIX+state
    marker=sim.marker("ui-test-screen.started")
    trait_marker=sim.marker("ui-test-traits.json")
    fixture_marker=sim.marker("gift-fixture.json")
    sim.launch("--ui-test-gift-fixture","--ui-test-keep-data","--ui-test-theme","night" if sim.appearance=="dark" else "day",
               "--ui-test-language",language,"--ui-test-screen",route)
    sim.wait_for_marker(marker,route,70)
    traits=json.loads(trait_marker.read_text(encoding="utf-8"))
    if traits.get("screen")!=route or (traits.get("tablet") is True)!=(layout=="tablet") or (layout=="narrow" and not 0<traits.get("width",0)<=390) or (layout=="mobile" and traits.get("width",0)<=390):
        raise AssertionError("Actual requested gift device not confirmed")
    if (traits.get("largestText") is True)!=(layout!="mobile") or (traits.get("highContrast") is True)!=(layout!="mobile"):
        raise AssertionError("Actual gift Dynamic Type/high contrast traits not confirmed")
    stem=f"{sim.appearance}-gift-{state}"
    (sim.output/(stem+"-traits.json")).write_text(json.dumps(traits),encoding="utf-8")
    # Markers are reset before launch and written by the actual guarded app route.
    if not fixture_marker.is_file():
        raise AssertionError("Missing guarded offline gift identity/safety marker")
    proof=json.loads(fixture_marker.read_text(encoding="utf-8"))
    if not isinstance(proof,dict) or any(proof.get(k)!=v for k,v in dict(accountId=777001,recipientId=1001,price=50,balance={"insufficient":41,"sufficient":80,"unknown":None}[state],noNetworkCheckout=True,screen=route).items()) or "balance" not in proof or proof.get("noNetworkCheckout") is not True:
        raise AssertionError("Unexpected gift fixture identity, quote or network safety guard")
    (sim.output/(stem+"-fixture.json")).write_text(json.dumps(proof),encoding="utf-8")
    # Fixture is enforced by actual app route/guard. No network or StoreKit action
    # is authorized. The fixture confirmation branch explicitly finishes failed.
    return stem,GIFT_TEXT[language]


def gift_numbers(node):
    text=" ".join(str(node.get(k) or "") for k in ("AXLabel","AXValue","title"))
    return {int(n) for n in re.findall(r"(?<![0-9])[0-9]+(?![0-9])",text)}


def gift_button_label(node):
    # Actual legacy ButtonComponent wraps its text with a # placeholder;
    # the native actionable AXButton exposes the rendered star glyph.
    return " ".join(str(node.get("AXLabel") or "").replace("#","★").split())


def gift_native_button(nodes,identifier):
    tagged=[n for n in nodes if has_id(identifier)(n) and min(frame(n)[2:])>0]
    if len(tagged)!=1:
        return None
    node=tagged[0]
    if node.get("role")=="AXButton" and node.get("enabled") is not False:
        return node
    if node.get("role")!="AXGroup":
        return None
    button=[n for n in nodes if n.get("role")=="AXButton" and n.get("enabled") is not False
            and gift_button_label(n)==gift_button_label(node)
            and all(abs(a-b)<=1 for a,b in zip(frame(n),frame(node)))]
    return button[0] if len(button)==1 else None


def gift_review_button(sim,identifier):
    # Wait for actual tagged control, then require the genuine native button.
    gift_visible_node(sim,identifier,44)
    button=gift_native_button(list(descendants(sim.screen())),identifier)
    if button is None:
        raise AssertionError("No real actionable native gift button: "+identifier)
    x,y,w,h=frame(button)
    _,_,sw,sh=ux_next_viewport(sim)
    if min(w,h)<44 or not (0<=x<x+w<=sw+1 and 0<=y<y+h<=sh+1):
        raise AssertionError("Actual gift button is clipped or below 44pt: "+identifier)
    return button


def gift_tap_button(sim,identifier):
    x,y,w,h=frame(gift_review_button(sim,identifier))
    sim.tap_at(x+w/2,y+h/2)


def gift_control(node):
    return any(has_id(identifier)(node) for identifier in ("gift.title","gift.preview","gift.checkout.summary","gift.checkout.action","gift.close","gift.message","gift.keyboard.done"))


def gift_visible_node(sim,identifier,minimum=0):
    n=sim.wait(identifier,has_id(identifier))
    _,_,sw,sh=ux_next_viewport(sim)
    x,y,w,h=frame(n)
    if min(w,h)<minimum or not (0<=x<x+w<=sw+1 and 0<=y<y+h<=sh+1):
        raise AssertionError(f"Gift element {identifier} outside real viewport or too small: {frame(n)}")
    return n


def gift_state(sim,copy,state):
    title=gift_visible_node(sim,"gift.title")
    close=gift_review_button(sim,"gift.close")
    summary=gift_visible_node(sim,"gift.checkout.summary")
    action=gift_review_button(sim,"gift.checkout.action")
    if not has_text(copy["title"])(title):
        raise AssertionError("Gift preview title is not localized")
    if not has_text(copy["price"])(summary) or 50 not in gift_numbers(summary):
        raise AssertionError("Missing exact displayed gift price")
    sy,sh=frame(summary)[1],frame(summary)[3]
    ay=frame(action)[1]
    if sy+sh>ay+1:
        raise AssertionError("Gift summary is covered by checkout action")
    if state=="insufficient":
        if not has_text(copy["balance"])(summary) or gift_numbers(summary)!={41,50,9} or not has_text(copy["insuff"])(action):
            raise AssertionError("Expected balance 41, price 50, missing 9, and top-up only")
    elif state=="sufficient":
        if not has_text(copy["balance"])(summary) or gift_numbers(summary)!={80,50} or gift_numbers(action)!={50}:
            raise AssertionError("Expected exact balance 80, price 50 and price-labelled send")
    else:
        if gift_numbers(summary)!={50} or not has_text(copy["unavailable"])(summary) or not has_text(copy["unknown"])(action):
            raise AssertionError("Unknown balance must remain unknown with check action only")
    return title,summary,action


def gift_full_preview(sim,copy,state):
    # The preview must be physically visible above the sticky checkout region,
    # not merely published to AX outside the clipped scroll area.
    for attempt in range(8):
        title,summary,_=gift_state(sim,copy,state)
        preview=sim.wait("actual unsent gift preview",has_id("gift.preview"))
        x,y,w,h=frame(preview)
        _,_,sw,sh=ux_next_viewport(sim)
        tx,ty,tw,th=frame(title)
        bottom=frame(summary)[1]
        if all(has_text(v)(preview) for v in (copy["unsent"],copy["gift"],"Мария")) and 0<=x<x+w<=sw+1 and y>=ty+th-1 and y+h<=bottom+1 and h>0:
            return preview
        # Scroll only within the real content region, never start on checkout.
        top=ty+th+12
        end=bottom-10
        if end-top<60:
            raise AssertionError("No unobscured scrollable gift preview area")
        if y<top:
            signature_swipe(sim,sw*.5,top+8,end-8)
        else:
            signature_swipe(sim,sw*.5,end-8,top+8)
        time.sleep(.45)
    raise AssertionError("Actual gift preview not fully visible between title and checkout; check narrow/XL clipping")


def gift_option(copy,key):
    return lambda n: any(has_label(label)(n) for label in copy[key])


def gift_close(sim,stem):
    gift_tap_button(sim,"gift.close")
    sim.wait("all gift sheet controls dismissed without checkout",gift_control,absent=True)
    sim.snapshot(stem+"-closed")


def gift_insufficient(sim):
    stem,copy=gift_context(sim,"insufficient")
    gift_full_preview(sim,copy,"insufficient")
    sim.snapshot(stem+"-review")
    gift_tap_button(sim,"gift.checkout.action")
    sim.wait("safe fixture top-up alert",gift_option(copy,"ok"))
    sim.wait("actual top-up alert explicitly says unsent",lambda n: n.get("AXLabel")==copy["unsent"] or n.get("AXValue")==copy["unsent"])
    sim.snapshot(stem+"-topup")
    sim.tap("dismiss fixture top-up alert",gift_option(copy,"ok"))
    sim.wait("fixture alert dismissed",gift_option(copy,"ok"),absent=True,required=has_id("gift.checkout.action"))
    gift_full_preview(sim,copy,"insufficient")
    sim.snapshot(stem+"-returned")
    gift_close(sim,stem)


def gift_sufficient(sim):
    stem,copy=gift_context(sim,"sufficient")
    gift_full_preview(sim,copy,"sufficient")
    sim.snapshot(stem+"-review")
    # Actual UITextView identifier, never a guessed coordinate or preview.
    # The visible Done action is the real edit dismissal.
    editable=has_id("gift.message")
    _,_,sw,sh=ux_next_viewport(sim)
    for attempt in range(8):
        title,summary,_=gift_state(sim,copy,"sufficient")
        lo=frame(title)[1]+frame(title)[3]+10
        hi=frame(summary)[1]-10
        fields=[n for n in descendants(sim.screen()) if editable(n) and min(frame(n)[2:])>0 and lo<=frame(n)[1]+frame(n)[3]/2<=hi]
        if fields:
            x,y,w,h=frame(fields[0])
            sim.tap_at(x+w/2,y+h/2)
            break
        if hi-lo<60:
            raise AssertionError("No room to reach actual message editor")
        signature_swipe(sim,sw*.5,hi-5,lo+5)
    else:
        raise AssertionError("Gift's actual message editor did not become visible")
    done=gift_review_button(sim,"gift.keyboard.done")
    def actual_key(n):
        return (n.get("AXLabel") or "").lower() in ("q","й") and 0<frame(n)[1]<frame(n)[1]+frame(n)[3]<=sh
    sim.wait("actual software keyboard present",actual_key)
    draft="QA unsent gift"
    sim.input("type",draft)
    sim.wait("actual gift draft typed",lambda n: editable(n) and has_text(draft)(n))
    sim.wait("actual software keyboard after typing",actual_key)
    sim.snapshot(stem+"-keyboard")
    gift_tap_button(sim,"gift.keyboard.done")
    sim.wait("keyboard Done disappears",has_id("gift.keyboard.done"),absent=True,required=has_id("gift.title"))
    sim.wait("actual software keyboard dismissed",actual_key,absent=True,required=has_id("gift.title"))
    preview=gift_full_preview(sim,copy,"sufficient")
    if not has_text(draft)(preview):
        raise AssertionError("Done discarded gift draft or left actual preview")
    sim.snapshot(stem+"-done")
    # Two independent consent attempts: cancel then safely confirm on the
    # guarded offline fixture. Neither path can invoke real payment.
    for phase,choice in (("cancel","cancel"),("fixture-confirm","approve")):
        gift_full_preview(sim,copy,"sufficient")
        gift_tap_button(sim,"gift.checkout.action")
        sim.wait("explicit separate price confirmation",lambda n: all(has_text(v)(n) for v in (copy["confirm"],copy["recipient"],copy["price"],copy["gift"],"Мария",copy["currency"])))
        sim.wait("confirmation action",gift_option(copy,"approve"))
        sim.wait("cancel action",gift_option(copy,"cancel"))
        sim.snapshot(stem+"-"+phase+"-alert")
        sim.tap("cancel checkout" if choice=="cancel" else "confirm only on guarded fixture",gift_option(copy,choice))
        sim.wait("confirmation dismissed",gift_option(copy,"approve"),absent=True,required=has_id("gift.checkout.action"))
        preview=gift_full_preview(sim,copy,"sufficient")
        if not has_text(draft)(preview):
            raise AssertionError("Checkout review discarded actual unsent gift draft")
        sim.snapshot(stem+"-"+phase+"-returned")
    gift_close(sim,stem)


def gift_unknown(sim):
    stem,copy=gift_context(sim,"unknown")
    gift_full_preview(sim,copy,"unknown")
    sim.snapshot(stem+"-review")
    gift_tap_button(sim,"gift.checkout.action")
    gift_full_preview(sim,copy,"unknown")
    sim.snapshot(stem+"-retry")
    gift_close(sim,stem)


GIFT_TESTS=((gift_insufficient,None),(gift_sufficient,None),(gift_unknown,None))


SIGNATURE_TESTS=(
    (signature_adaptive_navigation,None),
    (signature_profile_transitions,None),
    (signature_studio_roundtrip,"customization"),
    (signature_shelf_routes,None),
)

SIGNED_IN_TESTS = (
    # Exercise the software keyboard before AXe injects any hardware typing.
    (keyboard_sticker_switch, "chat:user:1001:keyboard"),
    (sticker_panel_reply, "chats"),
    (tabs_and_archive, "chats"),
    (chat_list_overscroll, "chats"),
    (search, "chats"),
    (archived_peer_search, "chats"),
    (saved_chats_and_links, "saved-chats"),
    (extras_navigation, "extras"),
    (favorite_settings, "extras"),
    (settings_and_saved_messages, "settings"),
    (without_vpn_settings, "url:tg://settings/data/proxy"),
    (chat_profile_and_back, "chats"),
    (profile_music_and_avatar, None),
    # Exercise the round video before any other fixture opens audio. Unlike
    # profile music, this scenario explicitly closes its player before exit.
    (round_video_playback, None),
    (profile_music_playback, None),
    (chat_list_edit, "chats"),
    (message_actions, "chats"),
    (forward_to_user, "chats"),
    (reply_and_cancel, "chats"),
    (file_sheet, "chat:user:1001:file-actions"),
    (composer, "chats"),
    (cold_peer_drafts, "chats"),
    (automatic_ai_composer, "chat:user:1001:ai-composer"),
    (direct_sticker_playback, "direct-sticker-playback"),
    (change_phone_payment_required, "change-phone-payment-required"),
    (composer_paste, "chats"),
    (long_message_menu_with_keyboard, "chat:user:1001:keyboard"),
    (gallery_selection, "chats"),
    (attachment_picker, "chats"),
    (customization, "customization"),
    (chat_folders, "chats-folders"),
    (unread_folder_search_navigation, "chats-folders"),
    (bookmark_facets_and_jump, None),
    (simple_settings_roundtrip, None),
    (reply_later_preserves_draft, "extras:messagesMore"),
    (banana_search_explicit_filter, "chats"),
    (quick_reply_draft_only, None),
    (focus_queue_filters, None),
    (mini_app_navigation, "chat:user:1001:mini-app"),
    (local_channel_news, "local-news"),
    (news_feed, "chats"),
    (news_hidden_without_premium, "chats"),
    (tab_bar_scroll, "chats"),
    (archive_gestures, "chats"),
    (offline_dictation_prompt, "chat:user:1001:keyboard"),
    (individual_chat_lock, "chats"),
)


def simulator_stopped(failure):
    return bool(failure and any(token in failure.lower() for token in (
        "current state: shutdown", "is not booted", "current state: shutting down", "| shutdown |", "| shutting down |",
        "mach port invalid, device disconnected", "nsmacherrordomain, code=-308", "(ipc/mig) server died"
    )))


def reply_later_checkpoint_state(path):
    try:
        tree=json.loads(path.read_text(encoding="utf-8"))
    except (OSError,ValueError):
        return None
    values=[str(n.get("AXValue")).lower() for n in descendants(tree)
            if n.get("AXLabel")=="Message Bookmarks with Tags" and min(frame(n)[2:])>0]
    if len(values)!=1 or values[0] not in ("on","off","1","0","true","false"):
        return None
    return values[0] in ("on","1","true")


def reply_later_first_bookmark_interruption(sim,appearance,failure,movie):
    # QA171: the first real bookmarks screen marker timed out, final video
    # was zero bytes and independent simctl screenshot attempts both failed.
    # Require actual pre-mutation preference capture and real confirmed change,
    # not merely a marker timeout or a failed app/gesture assertion.
    if (failure!="ui-test-screen.started did not confirm bookmarks" or
        getattr(sim,"reply_later_first_bookmarks_launch",False) is not True or
        os.environ.get("BANANA_QA_CREATED_UDID")!=sim.udid or
        not movie.is_file() or movie.stat().st_size!=0):
        return None
    prefix=sim.output/f"{appearance}-reply-later-"
    try:
        for stage in ("before","enabled"):
            with Path(str(prefix)+"setting-"+stage+".png").open("rb") as screenshot:
                if screenshot.read(8)!=b"\x89PNG\r\n\x1a\n":
                    return None
    except OSError:
        return None
    before=reply_later_checkpoint_state(Path(str(prefix)+"setting-before.json"))
    enabled=reply_later_checkpoint_state(Path(str(prefix)+"setting-enabled.json"))
    if type(before) is not bool or enabled is not True or before is not getattr(sim,"reply_later_original_preference",None):
        return None
    if any(sim.output.glob(f"{appearance}-reply-later-bookmark.*")) or any(sim.output.glob(f"{appearance}-reply-later-reminder-*")):
        return None
    return before


def run_test(sim, test, appearance, screen=None):
    deadline=os.environ.get("BANANA_QA_DEADLINE_EPOCH")
    if deadline and time.time()>=int(deadline):
        raise RuntimeError("QA shard soft deadline reached; unfinished scenarios are not a pass")
    sim.appearance = appearance
    name = f"{appearance}-{test.__name__.replace('_', '-')}"
    print(f"RUN {name}", flush=True)
    started = time.monotonic()
    failure = None
    scenario_started = False
    try:
        with sim.recording(name):
            if screen:
                sim.launch_screen(screen, appearance)
            scenario_started = True
            test(sim)
            time.sleep(0.35)
    except (AssertionError, RuntimeError, subprocess.TimeoutExpired) as error:
        failure = str(error)

    if failure and test in (round_video_playback, profile_music_playback) and not simulator_stopped(failure):
        sim.sample_playback_failure(name)

    if simulator_stopped(failure):
        # There is no screen to capture. Preserve the original failure.
        print(f"FAIL {failure} {name}", flush=True)
        return {"scenario": name, "passed": False, "failure": failure, "seconds": round(time.monotonic() - started, 2)}

    capture_stalled = False
    reply_later_restore = None
    # Finalize the video before asking CoreSimulator for a still from the same display.
    try:
        sim.snapshot(name)
    except (RuntimeError, subprocess.TimeoutExpired) as error:
        # Missing markers alone can be application bugs. Playback also needs
        # evidence that both independent simctl capture operations stalled.
        if (isinstance(error, subprocess.TimeoutExpired) and isinstance(error.cmd, (tuple, list))
                and "screenshot" in error.cmd):
            # Two independent screenshot attempts have timed out. This is an
            # infrastructure interruption even if the UI assertion passed.
            # A disposable simulator must rerun the entire scenario after reboot.
            capture_stalled = failure is None or (screen is not None and failure == f"ui-test-screen.started did not confirm {screen}")
            if test is reply_later_preserves_draft and failure is not None:
                # QA96: the first pre-mutation marker, plus failed video and
                # both screenshots. QA171: the first bookmarks cold launch
                # has the same independent capture failure, after only an
                # unsent draft/bookmark. All later markers/gesture failures
                # remain hard failures, with no automatic replay.
                movie=sim.output/f"{name}.mp4"
                capture_stalled=(failure=="ui-test-screen.started did not confirm extras:messagesMore"
                                 and movie.is_file() and movie.stat().st_size==0
                                 and not scenario_started)
                if not capture_stalled and scenario_started:
                    reply_later_restore=reply_later_first_bookmark_interruption(sim,appearance,failure,movie)
                    capture_stalled=type(reply_later_restore) is bool
            if failure and failure.startswith("ui-test-playback.done did not confirm "):
                movie = sim.output / f"{name}.mp4"
                capture_stalled = movie.is_file() and movie.stat().st_size == 0
        print(f"Snapshot failed for {name}: {error}", flush=True)
        if failure is None:
            failure = str(error)

    print(f"{'FAIL ' + failure if failure else 'PASS'} {name}", flush=True)
    result = {"scenario": name, "passed": failure is None, "failure": failure, "seconds": round(time.monotonic() - started, 2)}
    if test in (round_video_playback, profile_music_playback):
        sim.save_audio_diagnostics(name)
    if capture_stalled:
        result["simulator_capture_stalled"] = True
    if type(reply_later_restore) is bool:
        result["reply_later_original_preference"] = reply_later_restore
    return result


def run_signed_in(sim, test, appearance, screen, disposable, output):
    """Restart one complete offline scenario after losing a disposable phone."""
    result = run_test(sim, test, appearance, screen)
    if result["passed"] or not disposable:
        return result
    failure = result["failure"] or ""
    stopped = simulator_stopped(failure)
    if test is phone_entry and not stopped:
        return result
    # recording() checks this exact filename only after every UI assertion passed.
    # Require independent file evidence, never retry a failed gesture assertion.
    movie = output / f"{result['scenario']}.mp4"
    empty_movie = failure == f"{movie.name} is empty" and (not movie.exists() or movie.stat().st_size == 0)
    feed_timeout = test is news_feed and any(token in failure for token in ("describe-ui", "timed out"))
    accessibility_timeout = "describe-ui" in failure and "timed out" in failure
    if not stopped and not empty_movie and not feed_timeout and not accessibility_timeout and not result.get("simulator_capture_stalled"):
        return result

    name = result["scenario"]
    (output / f"{name}-interruption.json").write_text(json.dumps(result), encoding="utf-8")
    movie = output / f"{name}.mp4"
    reply_later_restore=result.get("reply_later_original_preference")
    if test is reply_later_preserves_draft and type(reply_later_restore) is bool:
        # Save the complete interrupted attempt separately, including partial
        # recording data/AX. The ordinary exact checkpoint names must be fresh
        # for a successful complete replay, never filled by stale artifacts.
        interrupted=output/"interrupted"/name
        interrupted.mkdir(parents=True,exist_ok=False)
        for path in output.glob(f"{appearance}-reply-later-*"):
            if path.is_file() and path.name!=f"{name}-interruption.json":
                path.rename(interrupted/path.name)
    elif movie.exists():
        movie.rename(movie.with_suffix(".interrupted"))
    if test in (profile_music_playback, round_video_playback):
        kind = "profile-music" if test is profile_music_playback else "round-video"
        for log in output.glob(f"{appearance}-{kind}.*.log"):
            log.rename(log.with_suffix(".interrupted"))
    if not stopped:
        sim.stop()
        sim.simctl("shutdown", check=False)
    sim.appearance = None
    sim.ensure_ready(appearance)

    # Rebuild the exact fixture. Never replay an individual tap or resume a
    # partially entered password. The second result is final even on shutdown.
    if test is phone_entry:
        # launch() starts a fresh signed-out fixture. Never seed chat history here.
        return run_test(sim, test, appearance, screen)
    if test in (individual_chat_lock,signature_shelf_routes,archive_scope_containment,individual_preview_containment,archive_settings_lock_regression,archive_settings_legacy_lock_regression):
        sim.reset_test_keychain(appearance)
        sim.seed()
    elif test in (profile_music_playback, round_video_playback):
        sim.seed(media=True)
    elif test is news_feed:
        sim.seed(news=True)
    elif test is news_hidden_without_premium:
        sim.seed(free_news=True)
    else:
        sim.seed(archive_gestures=test in (tab_bar_scroll, archive_gestures), signature_motion=True) if test in (signature_adaptive_navigation, signature_profile_transitions) else sim.seed(archive_gestures=test in (tab_bar_scroll, archive_gestures))
    if test is reply_later_preserves_draft and type(reply_later_restore) is bool:
        sim.reply_later_restore_preference=reply_later_restore
        try:
            return run_test(sim,test,appearance,screen)
        finally:
            sim.reply_later_restore_preference=None
    return run_test(sim, test, appearance, screen)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--udid", required=True)
    parser.add_argument("--bundle-id", required=True)
    parser.add_argument("--axe", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--appearance", choices=("both", "light", "dark", "brand"), default="both")
    parser.add_argument("--scenarios", default="", help="Comma-separated scenario names for a focused rerun")
    parser.add_argument("--gift", action="store_true", help="Run only the guarded offline gift checkout QA matrix")
    parser.add_argument("--signature-layout", action="store_true", help="Run localized Studio actual-device layout check")
    parser.add_argument("--signature", action="store_true", help="Run only the separate Signature release matrix")
    parser.add_argument("--archive-containment", action="store_true", help="Run only real protected Archive/Saved and individual-preview interactions")
    parser.add_argument("--archive-containment-tablet", action="store_true", help="Verify actual tablet master/detail row reselection")
    parser.add_argument("--archive-settings-legacy-lock", action="store_true", help="Dedicated real Legacy root Settings route; cannot substitute for V2")
    parser.add_argument("--archive-settings-lock", action="store_true", help="Separate owned simulator regression for actual Archive Settings enrollment, immediate Lock Now, password change and re-entry")
    parser.add_argument("--skip-round-video", action="store_true", help="Run release QA without the separate round playback diagnostic")
    args = parser.parse_args()
    appearances = {
        "both": ("light", "dark"),
        "brand": ("cream", "graphite", "halloween"),
    }.get(args.appearance, (args.appearance,))
    disposable = os.environ.get("GITHUB_ACTIONS") == "true" or os.environ.get("BANANA_QA_CREATED_UDID") == args.udid
    if args.gift and (os.environ.get("BANANA_QA_CREATED_UDID") != args.udid or args.signature or args.signature_layout):
        parser.error("Gift checkout QA needs its own freshly created disposable simulator scope")
    archive_lanes=(args.archive_containment,args.archive_containment_tablet,args.archive_settings_lock,args.archive_settings_legacy_lock)
    if any(archive_lanes) and (os.environ.get("BANANA_QA_CREATED_UDID") != args.udid or args.gift or args.signature or args.signature_layout or sum(archive_lanes)>1):
        parser.error("Archive containment requires its own freshly created disposable simulator scope")
    signed_in_tests = ((archive_settings_legacy_lock_regression,None),) if args.archive_settings_legacy_lock else ((archive_settings_lock_regression,None),) if args.archive_settings_lock else ((archive_tablet_master_selection,None),) if args.archive_containment_tablet else ARCHIVE_CONTAINMENT_TESTS if args.archive_containment else GIFT_TESTS if args.gift else ((signature_layout,None),) if args.signature_layout else SIGNATURE_TESTS if args.signature else SIGNED_IN_TESTS
    if args.skip_round_video:
        print("Round video playback excluded from release QA. Run --scenarios round_video_playback separately.", flush=True)
        signed_in_tests = tuple(case for case in signed_in_tests if case[0] is not round_video_playback)
    run_phone_entry = not (args.signature or args.signature_layout or args.gift or any(archive_lanes)) and "light" in appearances
    if args.scenarios:
        valid_names = {test.__name__ for test, _ in signed_in_tests}
        if run_phone_entry:
            valid_names.add(phone_entry.__name__)
        names = {name.strip() for name in args.scenarios.split(",")}
        invalid_names = names - valid_names
        if invalid_names:
            parser.error(f"unknown scenarios for {args.appearance}: {', '.join(sorted(invalid_names))}")
        run_phone_entry = phone_entry.__name__ in names
        signed_in_tests = tuple((test, screen) for test, screen in signed_in_tests if test.__name__ in names)

    args.output.mkdir(parents=True, exist_ok=True)
    sim = Simulator(args.udid, args.bundle_id, args.axe, args.output)
    results = []

    def record_result(result):
        results.append(result)
        (args.output / "results.json").write_text(json.dumps(results, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    expected = len(appearances) * len(signed_in_tests) + int(run_phone_entry)
    try:
        # A simulated USB key can hide the software keyboard across launches and reboots.
        # Finish both appearances before even the first phone-number keystroke.
        keyboard_tests = (keyboard_sticker_switch, sticker_panel_reply, long_message_menu_with_keyboard)
        for appearance in appearances:
            for test, screen in signed_in_tests:
                if test not in keyboard_tests:
                    continue
                sim.stop()
                if disposable:
                    sim.ensure_ready(appearance)
                else:
                    sim.simctl("ui", "appearance", "dark" if appearance in ("dark", "graphite", "halloween") else "light")
                    sim.appearance = appearance
                sim.seed()
                record_result(run_signed_in(sim, test, appearance, screen, disposable, args.output))
        signed_in_tests = tuple(pair for pair in signed_in_tests if pair[0] not in keyboard_tests)
        if run_phone_entry:
            if disposable:
                sim.ensure_ready("light")
            sim.simctl("ui", "appearance", "light")
            record_result(run_signed_in(sim, phone_entry, "light", None, disposable, args.output))
        if signed_in_tests:
            for appearance in appearances:
                if disposable and appearance != appearances[0]:
                    # AXe typing can leave a hardware keyboard attached across launches.
                    sim.stop()
                    sim.simctl("shutdown", check=False)
                    sim.ensure_ready(appearance)
                    sim.reset_test_keychain(appearance)
                else:
                    sim.simctl("ui", "appearance", "dark" if appearance in ("dark", "graphite", "halloween") else "light")
                    sim.appearance = appearance
                if any(test not in (news_feed, news_hidden_without_premium, tab_bar_scroll, archive_gestures) for test, _ in signed_in_tests):
                    sim.seed()
                for test, screen in signed_in_tests:
                    if disposable:
                        sim.ensure_ready(appearance)
                    if test in (profile_music_playback, round_video_playback):
                        sim.seed(media=True)
                    elif test is news_feed:
                        sim.seed(news=True)
                    elif test is news_hidden_without_premium:
                        sim.seed(free_news=True)
                    elif test in (tab_bar_scroll, archive_gestures):
                        sim.seed(archive_gestures=True)
                    elif test in (individual_chat_lock,signature_shelf_routes,archive_scope_containment,individual_preview_containment,archive_settings_lock_regression,archive_settings_legacy_lock_regression):
                        # This workflow boots a disposable simulator. The offline fixture keeps the same
                        # account ID across themes, so reset its simulator keychain before first-time setup.
                        if disposable:
                            sim.reset_test_keychain(appearance)
                        sim.seed()
                    elif test in (signature_adaptive_navigation,signature_profile_transitions):
                        sim.seed(signature_motion=True)
                    elif test in (signature_studio_roundtrip, composer, automatic_ai_composer, composer_paste, cold_peer_drafts, unread_folder_search_navigation, bookmark_facets_and_jump, simple_settings_roundtrip, reply_later_preserves_draft, banana_search_explicit_filter, quick_reply_draft_only, focus_queue_filters):
                        # These scenarios depend on the absence of a saved draft.
                        sim.seed()
                    record_result(run_signed_in(sim, test, appearance, screen, disposable, args.output))
    finally:
        sim.stop()
    passed = sum(result["passed"] for result in results)
    print(f"{passed}/{len(results)} simulator interaction scenarios passed")
    return 0 if len(results) == expected and passed == expected else 1


if __name__ == "__main__":
    raise SystemExit(main())
