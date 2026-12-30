#!/bin/bash
# Optional one-class A/B lane, per pair on the same disposable Mac. Two builds
# can still exceed the plan; 105-min soft deadline protects partial raw records.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
class="${BANANA_PERF_CLASS:-}"
case "$class" in narrow|large) ;; *) echo "Expected exactly one performance device class" >&2; exit 2;; esac
sha="$(git rev-parse HEAD)"
test "${CM_COMMIT:-}" = "$sha"
test -n "${CM_BUILD_ID:-}"
baseline=a36002eea45e7cd40bf597867d6403a83da244a0
if [ "${1:-}" = "--worker" ]; then
    scratch="$2"
    git fetch --no-tags --depth=1 origin "$baseline"
    git clone --local --no-checkout . "$scratch/baseline"
    git -C "$scratch/baseline" checkout --detach "$baseline"
    git -C "$scratch/baseline" rev-parse HEAD
    # Use the newest installed iOS runtime with both genuinely supported classes.
    # Leave a missing model/runtime as NOT VERIFIED, never use a substitution.
    read -r runtime narrow large <<< "$(xcrun simctl list runtimes -j | jq -er '
      [.runtimes[] | select(.isAvailable and (.name|startswith("iOS"))) |
       {runtime:.identifier,version:.version,
        narrow:([.supportedDeviceTypes[]? | select(.name|test("^iPhone (SE|1[23] mini|1[234]$|16e$|17e$)"))] | sort_by(if .name|contains("SE") then 0 elif .name|contains("mini") then 1 else 2 end) | first | .identifier),
        large:([.supportedDeviceTypes[]? | select(.name|test("^iPhone [0-9]+ Pro Max$"))] | sort_by(.name|capture("(?<n>[0-9]+)").n|tonumber) | last | .identifier)} |
       select(.narrow != null and .large != null)] |
      sort_by(.version|split(".")|map(tonumber)) | last | .runtime+" "+.narrow+" "+.large')"
    test -n "$runtime"; test -n "$narrow"; test -n "$large"
    # Existing caches, no remote upload or publication.
    bash build-system/signature-perf-ab.sh "$scratch/baseline" "$PWD" "$sha" "$runtime" "$narrow" "$large" "$scratch/evidence"
    exit
fi
mkdir -p artifacts
scratch="$(mktemp -d /tmp/banana-perf-$class.XXXXXX)"
printf 'commit=%s\nbuildId=%s\nclass=%s\nbaseline=%s\n' "$sha" "$CM_BUILD_ID" "$class" "$baseline" > "$scratch/provenance.txt"
rc=0
# Entire clone/setup/build/test worker is bounded. Signal its group, allow time
# for exit/diagnostics, then forcibly stop only that worker group if necessary.
python3 - "$scratch" <<'PY' || rc=$?
import os, signal, subprocess, sys
from pathlib import Path
root=Path(sys.argv[1])
with (root/"worker.log").open("wb") as output:
    p=subprocess.Popen(["bash","build-system/codemagic-signature-perf.sh","--worker",str(root)],stdout=output,stderr=subprocess.STDOUT,start_new_session=True)
    try:
        status=p.wait(timeout=105*60)
    except subprocess.TimeoutExpired:
        print("Performance soft deadline exceeded; native evidence partial",file=sys.stderr,flush=True)
        os.killpg(p.pid,signal.SIGTERM)
        try:p.wait(timeout=15)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid,signal.SIGKILL);p.wait()
        status=124
    sys.exit(status if status>=0 else 1)
PY
printf 'status=%s\n' "$rc" > "$scratch/lane-status.txt"
# Retain exact logs and raw xcresults even if any stage failed/timed out; omit
# compiled intermediates and source clone, not native evidence.
artifact="$PWD/artifacts/BananaGram-$sha-perf-$class.zip"
(
    cd "$scratch"
    entries=(provenance.txt lane-status.txt worker.log)
    if [ -d evidence ]; then entries+=(evidence); fi
    zip -qr "$artifact" "${entries[@]}" -x 'evidence/*-derived/*' 'evidence/*-derived/'
)
shasum -a 256 "$artifact" > "$artifact.sha256"
tail -60 "$scratch/worker.log" || true
exit "$rc"
