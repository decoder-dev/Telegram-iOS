"""Run the native round-video preview/export fixture on a disposable installed simulator.

No Telegram messages are sent: the simulator-only route saves validated output and a
round-flag metadata marker locally instead of enqueuing anything.
"""
import argparse
import json
import os
from pathlib import Path
import shutil
import time

from simulator_interactions import Simulator, frame, has_id

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--udid", required=True)
    parser.add_argument("--bundle-id", required=True)
    parser.add_argument("--axe", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--theme", default="cream", choices=["cream", "graphite"])
    parser.add_argument("--language", default="en", choices=["en", "ru"])
    args = parser.parse_args()
    if os.environ.get("BANANA_QA_CREATED_UDID") != args.udid:
        parser.error("Only a freshly created disposable QA simulator is allowed (BANANA_QA_CREATED_UDID).")
    args.output.mkdir(parents=True, exist_ok=True)
    sim = Simulator(args.udid, args.bundle_id, args.axe, args.output)
    sim.ensure_ready(args.theme)
    sim.reset_test_keychain(args.theme)
    sim.seed()
    source = sim.marker("round-gallery-source.mp4")
    shutil.copyfile(Path(__file__).resolve().parents[1] / "Tests/Camera/round-gallery-source.mp4", source)
    result = source.parent / "round-gallery-result.json"
    cancel = source.parent / "round-gallery-cancelled"
    encoded = source.parent / "round-gallery-encoded.mp4"

    def open_preview():
        marker = sim.marker("ui-test-screen.started")
        sim.launch("--ui-test-keep-data", "--ui-test-theme", args.theme, "--ui-test-language", args.language,
                   "--ui-test-screen", "round-video-gallery")
        sim.wait_for_marker(marker, "round-video-gallery", 70)
        for suffix in ("play", "send", "cancel", "start", "end"):
            control = sim.wait(suffix, has_id("banana.roundVideo." + suffix))
            if min(frame(control)[2:]) < 44:
                raise AssertionError(f"Small {suffix} target: {frame(control)}")
        # Inspect the actual slider accessibility value to confirm AVAsset loading.
        node = sim.wait("loaded end trim", lambda n: has_id("banana.roundVideo.end")(n) and "0:04" in str(n.get("AXValue", "")))
        if not node:
            raise AssertionError("Local source did not load")

    open_preview()
    sim.snapshot("round-gallery-preview")
    sim.tap("cancel preview", has_id("banana.roundVideo.cancel"))
    sim.wait_for_marker(cancel, "cancelled", 15)
    assert not result.exists() and not encoded.exists(), "Cancel produced output"
    open_preview()
    node = sim.wait("start trim", has_id("banana.roundVideo.start"))
    x, y, w, h = frame(node)
    sim.input("swipe", "--start-x", str(round(x + 14)), "--start-y", str(round(y + h / 2)),
              "--end-x", str(round(x + w * .42)), "--end-y", str(round(y + h / 2)), "--duration", "0.4")
    sim.wait("start trim changed", lambda n: has_id("banana.roundVideo.start")(n) and "0:01" in str(n.get("AXValue", "")))
    sim.snapshot("round-gallery-trimmed")
    sim.tap("explicit send in unsent fixture", has_id("banana.roundVideo.send"))
    deadline = time.monotonic() + 90
    while not result.exists() and time.monotonic() < deadline:
        time.sleep(.5)
    evidence = json.loads(result.read_text())
    assert evidence["round"] and evidence["audio"] and not evidence["enqueued"] and not evidence["privateMetadata"], evidence
    assert evidence["hasDisplayMetadata"] is False and evidence["videoTrackCount"] == 1, evidence
    assert evidence["width"] == evidence["height"] and 16 <= evidence["width"] <= 480, evidence
    assert 0 < evidence["duration"] < 4.0 and evidence["size"] == encoded.stat().st_size, evidence
    assert not cancel.exists(), "Successful export incorrectly reported cancellation"
    shutil.copyfile(result, args.output / result.name)
    shutil.copyfile(encoded, args.output / encoded.name)
    print(json.dumps(evidence))

if __name__ == "__main__":
    main()
