"""Exercise the installed Telegram app with simulator touches and accessibility assertions."""

import argparse
from contextlib import contextmanager
import json
from pathlib import Path
import signal
import subprocess
import time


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


class Simulator:
    def __init__(self, udid, bundle_id, axe, output):
        self.udid = udid
        self.bundle_id = bundle_id
        self.axe = str(axe)
        self.output = output

    @staticmethod
    def run(command, *, check=True):
        result = subprocess.run(command, capture_output=True, text=True, timeout=60, encoding="utf-8")
        if check and result.returncode:
            raise RuntimeError(f"{' '.join(command)}: {result.stderr.strip() or result.stdout.strip()}")
        return result.stdout.strip()

    def simctl(self, name, *args, check=True):
        return self.run(["xcrun", "simctl", name, self.udid, *args], check=check)

    def input(self, *args):
        return self.run([self.axe, *args, "--udid", self.udid])

    def stop(self):
        self.simctl("terminate", self.bundle_id, check=False)

    def launch(self, *args):
        self.stop()
        self.simctl("launch", self.bundle_id, "--ui-test", *args)

    def seed(self):
        self.stop()
        data = Path(self.simctl("get_app_container", self.bundle_id, "data"))
        marker = data / "Documents" / "ui-test-login.done"
        marker.unlink(missing_ok=True)
        self.launch("--ui-test-fixture")
        deadline = time.monotonic() + 180
        while not marker.is_file():
            if time.monotonic() >= deadline:
                raise RuntimeError(f"Fixture account did not finish writing {marker.name}")
            time.sleep(1)
        self.stop()

    def screen(self):
        return json.loads(self.input("describe-ui", "--minimal-keys"))

    def wait(self, description, predicate, *, absent=False, bottom=False, timeout=22):
        deadline = time.monotonic() + timeout
        last_error = None
        while True:
            try:
                # A nonempty tree distinguishes disappearance from a failed accessibility read.
                nodes = list(descendants(self.screen()))
                candidates = [node for node in nodes if predicate(node) and frame(node)[2] > 0 and frame(node)[3] > 0]
                if not absent and candidates:
                    return max(candidates, key=lambda node: frame(node)[1]) if bottom else candidates[0]
                if absent and nodes and not candidates:
                    return None
            except (RuntimeError, ValueError, subprocess.TimeoutExpired) as error:
                last_error = error
            if time.monotonic() >= deadline:
                expected = "disappear" if absent else "appear"
                raise AssertionError(f"{description} did not {expected}" + (f": {last_error}" if last_error else ""))
            time.sleep(0.7)

    def tap(self, description, predicate, *, duration=0.08, bottom=False):
        x, y, width, height = frame(self.wait(description, predicate, bottom=bottom))
        self.touch_at(x + width / 2, y + height / 2, duration=duration)

    def touch_at(self, x, y, *, duration=0.08):
        self.input("touch", "-x", str(round(x)), "-y", str(round(y)),
                   "--down", "--up", "--delay", str(duration))

    def swipe_back(self, y):
        self.input("swipe", "--start-x", "4", "--start-y", str(round(y)), "--end-x", "275",
                   "--end-y", str(round(y)), "--duration", "0.35")

    def snapshot(self, name):
        self.simctl("io", "screenshot", str(self.output / f"{name}.png"))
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
        with log_path.open("wb") as log:
            process = subprocess.Popen(
                ["xcrun", "simctl", "io", self.udid, "recordVideo", "--codec", "h264", "--force", str(movie)],
                stdout=log,
                stderr=subprocess.STDOUT,
            )
            try:
                deadline = time.monotonic() + 18
                while b"Recording started" not in log_path.read_bytes():
                    if process.poll() is not None or time.monotonic() >= deadline:
                        raise RuntimeError(f"Recording did not start. See {log_path.name}")
                    time.sleep(0.15)
                yield
            finally:
                if process.poll() is None:
                    process.send_signal(signal.SIGINT)
                try:
                    process.wait(timeout=20)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
        if not movie.is_file() or movie.stat().st_size == 0:
            raise AssertionError(f"{movie.name} is empty")


SEARCH_OPEN = has_id("search.open")
SEARCH_FIELD = has_id("search.field")
INPUT = has_id("chat.input")
TITLE = has_id("chat.title")
ATTACHMENT = has_label("Send media")
MARIA = has_label("Мария Козлова", prefix=True)
FIXTURE_MESSAGE = has_text("Жду фотографий с поездки")


def open_chat(sim):
    sim.tap("chat with Мария Козлова", MARIA)
    sim.wait("chat title", TITLE)
    sim.wait("chat attachment control", ATTACHMENT)
    return sim.wait("seeded incoming message", FIXTURE_MESSAGE)


def go_back(sim):
    sim.tap("Back navigation control", has_label("Back", prefix=True))


def welcome(sim):
    sim.launch()
    sim.tap("Start Messaging", has_id("Auth.Welcome.StartButton"))
    sim.wait("phone number input", has_id("Auth.PhoneEntry.PhoneNumberField"))
    sim.wait("country code input", has_id("Auth.PhoneEntry.CountryCodeField"))


def tabs_and_archive(sim):
    sim.tap("Contacts tab", has_label("Contacts"), bottom=True)
    sim.wait("contact Мария Козлова", MARIA)
    sim.tap("Settings tab", has_label("Settings"), bottom=True)
    sim.wait("Settings Devices row", has_label("Devices"))
    sim.tap("Chats tab", has_label("Chats"), bottom=True)
    sim.tap("Archived Chats", has_label("Archived Chats", prefix=True))
    sim.wait("archived fixture conversation", has_label("Заметки о поездке", prefix=True))
    go_back(sim)
    sim.wait("main chat list after archive", MARIA)


def search(sim):
    sim.tap("search at the top of the chat list", SEARCH_OPEN)
    field = sim.wait("active search field", SEARCH_FIELD)
    _, y, _, _ = frame(field)
    if not 0 < y < 180:
        raise AssertionError(f"Search is outside the top navigation: y={y}")
    sim.tap("active search field", SEARCH_FIELD)
    sim.input("type", "BananaGram")
    sim.wait("query typed in search field", lambda node: SEARCH_FIELD(node) and has_text("BananaGram")(node))
    sim.wait("local BananaGram result", has_label("Команда BananaGram", prefix=True))
    sim.tap("clear search", has_id("search.clear"))
    sim.wait("query cleared", lambda node: SEARCH_FIELD(node) and not has_text("BananaGram")(node))
    sim.tap("close search", lambda node: has_id("search.cancel")(node) or has_label("Cancel")(node))
    sim.wait("active search field after closing", SEARCH_FIELD, absent=True)
    sim.wait("top search placeholder restored", SEARCH_OPEN)


def chat_profile_and_back(sim):
    message = open_chat(sim)
    _, y, _, height = frame(message)
    sim.tap("chat title opens profile", TITLE)
    sim.wait("Profile call action", has_label("Call", prefix=True))
    go_back(sim)
    sim.wait("chat attachment control after returning from profile", ATTACHMENT)
    sim.swipe_back(min(y + height / 2, 650))
    sim.wait("main chat list after swipe back", MARIA)
    sim.wait("chat title after swipe back", TITLE, absent=True)


def composer(sim):
    open_chat(sim)
    x, y, width, height = frame(sim.wait("attachment control beside the composer", ATTACHMENT))
    # The editable field is created on focus. Tap inside its placeholder using
    # the attachment control's position in the same row.
    sim.touch_at(x + width + 48, y + height / 2)
    sim.wait("focused chat text input", INPUT)
    sim.input("type", "Simulator QAZ")
    sim.wait("first typed draft", lambda node: INPUT(node) and has_text("Simulator QAZ")(node))
    sim.input("key", "42")  # USB keyboard Backspace
    sim.input("key", "40")  # USB keyboard Return
    sim.input("type", "Second line")
    draft = lambda node: INPUT(node) and has_text("Simulator QA\nSecond line")(node)
    sim.wait("edited multiline draft", draft)
    go_back(sim)
    sim.wait("chat list after saving draft", MARIA)
    open_chat(sim)
    sim.wait("draft restored on reopening the chat", draft)


def chat_list_edit(sim):
    sim.tap("start editing the chat list", has_label("Edit"))
    sim.wait("Done in selection mode", has_label("Done"))
    sim.tap("finish editing the chat list", has_label("Done"))
    sim.wait("Edit after closing selection mode", has_label("Edit"))


def message_actions(sim):
    open_chat(sim)
    sim.tap("long press on fixture message", FIXTURE_MESSAGE, duration=0.72)
    sim.wait("Copy in the message actions menu", has_label("Copy"))
    sim.wait("Select in the message actions menu", has_label("Select"))
    sim.tap("Select the message", has_label("Select"))
    sim.wait("message action menu closed", has_label("Copy"), absent=True)
    sim.wait("attachment control replaced by selection toolbar", ATTACHMENT, absent=True)


def attachment_picker(sim):
    open_chat(sim)
    sim.tap("attachment button", ATTACHMENT)
    sim.wait("File tab in attachment picker", has_label("File"))


def file_sheet(sim):
    first = has_label("Photo or Video")
    sim.wait("file options sheet", first)
    sim.wait("iCloud Drive option", has_label("iCloud Drive"))
    sim.tap("cancel file options", has_label("Cancel"))
    sim.wait("file options sheet closed", first, absent=True)
    sim.wait("attachment control after cancelling file options", ATTACHMENT)


SIGNED_IN_TESTS = (
    (tabs_and_archive, "chats"),
    (search, "chats"),
    (chat_profile_and_back, "chats"),
    (chat_list_edit, "chats"),
    (message_actions, "chats"),
    (attachment_picker, "chats"),
    (file_sheet, "chat:user:1001:file-actions"),
    (composer, "chats"),
)


def run_test(sim, test, appearance, screen=None):
    name = f"{appearance}-{test.__name__.replace('_', '-')}"
    print(f"RUN {name}", flush=True)
    started = time.monotonic()
    failure = None
    try:
        with sim.recording(name):
            if screen:
                theme = "day" if appearance == "light" else "night"
                sim.launch("--ui-test-keep-data", "--ui-test-theme", theme, "--ui-test-language", "en", "--ui-test-screen", screen)
            try:
                test(sim)
            finally:
                sim.snapshot(name)
    except (AssertionError, RuntimeError, subprocess.TimeoutExpired) as error:
        failure = str(error)
    finally:
        sim.stop()
    print(f"{'FAIL ' + failure if failure else 'PASS'} {name}", flush=True)
    return {"scenario": name, "passed": failure is None, "failure": failure, "seconds": round(time.monotonic() - started, 2)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--udid", required=True)
    parser.add_argument("--bundle-id", required=True)
    parser.add_argument("--axe", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    sim = Simulator(args.udid, args.bundle_id, args.axe, args.output)
    results = []

    def record_result(result):
        results.append(result)
        (args.output / "results.json").write_text(json.dumps(results, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    sim.simctl("ui", "appearance", "light")
    record_result(run_test(sim, welcome, "light"))
    try:
        for appearance in ("light", "dark"):
            sim.simctl("ui", "appearance", appearance)
            sim.seed()
            for test, screen in SIGNED_IN_TESTS:
                record_result(run_test(sim, test, appearance, screen))
    finally:
        sim.stop()
    passed = sum(result["passed"] for result in results)
    print(f"{passed}/{len(results)} simulator interaction scenarios passed")
    return 0 if len(results) == 1 + 2 * len(SIGNED_IN_TESTS) and passed == len(results) else 1


if __name__ == "__main__":
    raise SystemExit(main())