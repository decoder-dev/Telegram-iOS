"""Check the WebRTC API used by the checked-out call engine before building."""
from pathlib import Path
import re
import sys


def incompatibilities(engine_header: str, ref_header: str) -> list[str]:
    errors = []
    if re.search(r"\brtc::make_ref_counted", engine_header) and "namespace rtc {" not in ref_header:
        errors.append("tgcalls requires rtc::make_ref_counted, but WebRTC no longer provides namespace rtc")
    if re.search(r"\brtc::NetworkMonitorFactory", engine_header) and "namespace webrtc {" in ref_header and "namespace rtc {" not in ref_header:
        errors.append("tgcalls uses the legacy rtc namespace with the newer WebRTC API")
    return errors


def main() -> int:
    root = Path(__file__).resolve().parents[2]
    engine = root / "submodules/TgVoipWebrtc/tgcalls/tgcalls/platform/PlatformInterface.h"
    ref = root / "third-party/webrtc/webrtc/api/make_ref_counted.h"
    if not engine.is_file() or not ref.is_file():
        print("Call engine or WebRTC headers are missing. Initialize the submodules first.", file=sys.stderr)
        return 1
    errors = incompatibilities(engine.read_text(encoding="utf-8"), ref.read_text(encoding="utf-8"))
    for error in errors:
        print(error, file=sys.stderr)
    return int(bool(errors))


if __name__ == "__main__":
    sys.exit(main())
