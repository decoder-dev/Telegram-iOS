# Signature: independent native acceptance

Frozen release ancestor: a36002eea45e7cd40bf597867d6403a83da244a0 (13.5-4851). No previous QA evidence is reused as new-candidate execution.

Run static, light, dark and the **separate Signature** workflow all on the immutable candidate SHA. The independent `signature_evidence.py` wrapper requires all four archive digests and external successful native build IDs; the original checker still requires the exact 91 interactions and 177 static captures. The focused Signature shard contains four cases per appearance (99 total interactions), plus two genuine narrow/tablet localized system XL/Increase Contrast layout executions (101 total) with real touches, before/after AX, PNG and MP4. This keeps each build under the 120-minute envelope instead of inflating Light/Dark interaction shards that already take ~70min. Run the wrapper with explicit commit and `--{static,light,dark,signature}`, corresponding `-sha256` and `-build-id` arguments. No screenshots, cases or traits may be synthesized.

## Checkpoints and independent HIG review

- Adaptive navigation: actual history gesture crosses the compact threshold, title bounds shrink, title remains >=44pt, input bounds invariant, actual bottom restored and composer tappable. Inspect visual regular-layer material, contrast and scroll continuity in the recording. The frame assertion is not evidence of optical contrast.
- Native profile: actual chat title opens profile, user opens photo, dismisses then returns to original chat. Inspect actual transition/keyframes and fallback; simulator cannot establish physical haptic pulses.
- Studio: real customization entry, Cream and Graphite staged selections, preview section name agrees, reset/cancel preserved theme, apply then cold launch without override verifies the persisted target. Individually exercise sliders, icon selection/cancel, existing wallpaper/system preferences, same-account draft and settings. Real theme screenshots require contrast evaluation; selecting a preset does not certify it.
- Shelf: actual Important route; typing an unsent draft reveals Drafts and navigation restores it; real Reply Later mark reveals link into the status-filtered bookmark list; search hides the shelf. Validate empty and protected/account-scoped cases using fixture and production regression tests; no fake badge counts or content scanning. Actual native account switching/locked chats must be tested with dedicated authorized fixture. No new polling.
- Repeat new entrypoints on iPhone SE-class, large iPhone, iPad, portrait/landscape, EN/RU, largest Dynamic Type, Increase Contrast and real Reduce Motion/Reduce Transparency. The separate layout cases operate on disposable simulator Settings using actual AX switches for Reduce Motion and Reduce Transparency, then require both production UIAccessibility flags and actual XL/contrast trait markers in the evidence. If Settings cannot be reached or the traits are not applied, shard fails and requires native debugging/manual verified run; report NOT RUN if that scope cannot be completed; do not claim HIG approval from default-trait captures alone. Verify one accessible action per control, 44pt targets and no layers obscuring message content. Actual VoiceOver actions/physical haptics and icon change OS dialog should be tested on authorized device.

## Performance A/B (measurement, not estimates)

Baseline 4851 exact SHA vs final candidate, same host/device/runtime/build optimization, fixture/tool source SHA, locale/appearance, network, thermal and idle conditions. Freeze the workload before running either build. Repeat cold launch, chat list & history browse + stop, typing/search and open/close profile at least 5x each. Compare identical interactions; additionally check the new Studio and shelf while open and after close for bounded allocations and no ongoing work. Use XCTest metrics or Instruments recording, same profiling overhead, save native raw .xcresult/traces. Capture process CPU, peak resident memory, wall time, hitches, idle/background CPU 60s. Real interactive latency and no unexpected idle/background activity are required. Run `UXNext/performance_gate.py baseline.json candidate.json --commit <full candidate SHA> --baseline-commit a36002eea45e7cd40bf597867d6403a83da244a0`. Missing or non-comparable samples remain NOT_VERIFIED; >10% median change or nonzero after zero flags investigation. Supplement with paired visual review; simulator cannot measure physical battery, heat, haptics, authenticated network or camera/mic. No performance numbers inferred from host tests.

### Run-ready matched XCTest capture (dedicated Mac; no CI quota assumptions)

`build-system/signature-perf-ab.sh` runs separate prepared exact 4851 and candidate
checkouts with identical existing `BananaGramUXPerformanceUITests.swift` bytes.
Use a dedicated disposable Mac (this deliberately invokes the repository's real
project generator, which closes Xcode; do not run on a person's active Mac).
Supply a real installed runtime and two supported exact device-type identifiers
from `xcrun simctl list runtimes/devicetypes -j`:
```sh
bash build-system/signature-perf-ab.sh /mac/4851 /mac/candidate FULL_CANDIDATE_SHA \
  com.apple.CoreSimulator.SimRuntime.iOS-26-5 NARROW_TYPE_ID LARGE_TYPE_ID /mac/new-evidence
```
Must allow two builds plus four five-test suites and 20 minutes of fixed cooldowns,
so this is **not** part of the 120-minute Codemagic screenshot or native-unit lanes.
Build both first, then test-without-building sequentially, using the same UDID per
matched device class with an actual clean simulator reset; reverse A/B order on
narrow. The script fails if the exact source, scheme, native method passes or raw
result bundle is missing. It retains native .xcresult, test/summary JSON and test
logs with actual measured sample values, device/host context and both fixture
sources. Copy those raw bundles to durable artifacts before deleting derived data.
Do not infer memory peaks from XCTest memory deltas or battery drain from simulator
CPU. The script collects common existing workloads (not Signature opt-in history);
compare the fixture default semantics, inspect the raw values and add actual
Instruments peak memory, scroll hitches, foreground and background idle traces,
thermal context, and the extra Signature-only workloads before invoking the
full normalization gate above. Missing native runtime/scheme/tests, unreviewed
context, or absent measurements must remain NOT VERIFIED. Never treat the
runner's completion note as a performance verdict.

Native private-user copy-protection has an additional independent unit lane
`bananagram-signature-native-unit`. It is separate from, not a substitute for,
all four capture shards. After its external successful build, verify the real
archive with:
```sh
python3 Tests/IndependentRelease/signature_unit_evidence.py UNIT.zip --sha256 ARCHIVE_SHA256 \
  --commit FULL_CANDIDATE_SHA --build-id EXTERNAL_NATIVE_BUILD_ID
```
The verifier requires exact candidate and build identifier, digest, native setup
and execution logs, and one actual method passed with zero failures.

For the existing Codemagic Mac-only environment, optional workflows
`bananagram-signature-perf-narrow` and `bananagram-signature-perf-large` each
run one paired class on the **same** Mac and device UDID. Launch only after
functional QA or explicit performance request (not a functional QA dependency).
They fetch exact 4851, reuse existing cache and run the common suite after
building both commits. A 105-minute soft worker deadline preserves partial
logs and xcresults in the ZIP, with nonzero status. Cache misses or two full
builds may exceed this cap; neither lane has a measured duration yet. If that
happens use the dedicated uncapped paired Mac runner, or stage both independently
built test bundles for measurement on one Mac. Do not compare samples from
different hosts within a class. These workflows are capture-only; all prior
normalization/evidence requirements still apply and a timeout is NOT VERIFIED.

The narrow Signature layout case now also attempts the actual landscape keyboard
and direct attachment/AI geometry, plus real Send long-press → Rewrite with AI →
Editor. The aggregate requires the native screenshot/AX branch and exposes
`constrainedComposer`: `fallback-menu` verifies the hidden direct control with
actual accessible menu; `direct-and-menu` verifies only available direct/menu
paths (fallback not reproduced); `orientation-not-reproduced` or
`keyboard-not-reproduced` explicitly remain unverified fallback. These do not
constitute physical VoiceOver verification. No extra case replaces baseline QA.

### Expanded-photo navigation actual contrast gate

The exact Signature aggregate now also verifies six real screenshot checkpoints:
static legacy expanded light/dark (actual same-device viewport and native AX
nav geometry), actual V2 expanded light/dark and actual V2 expanded light/dark
with system largest Dynamic Type + Increase Contrast. The last light checkpoint
is a targeted addition within the existing profile interaction, not a new case
or a substitute for baseline captures.

`profile_photo_contrast.py` decodes the native actual sRGB PNG (no Pillow or
theme-color assumptions), uses actual Back/Edit control bounds, samples four
inner background patches away from the glyph and glass rim, identifies the
repeated solid ink pixel plateau instead of anti-aliased edge pixels, and
requires the minimum representative ratio ≥3:1 for Back icon and ≥4.5:1 for
Edit text. Missing/ambiguous ink, unsupported screenshot color space, missing
actual expanded V2 AX witness or applied XL/contrast traits and wrong geometry
are NOT VERIFIED. The measurements are local to the two reported controls;
review the actual full photo/header and animation separately. They do not prove
every screen/theme/physical device is accessible.

Historical validation only: the actual rejected 1a142425 static light Edit
image measures 3.91:1 (FAIL); prior actual qa-shards static light Edit measures
5.73:1 (PASS). Neither historical artifact is reused as final candidate proof.

The separate actual native unit lane retains both prior methods and additionally
requires `NavigationBarComponentViewTests/test_photoContrastBackingOnlyGenericControls`
in its existing native runner, with exact actual method pass and one-test
zero-failure summary.

The expanded-photo contrast guard binds static legacy and V2 screenshots to a
separate simulator-only route marker written only after the concrete
`PeerInfoScreenImpl` or `ProfileScreen` is actually on the attached navigation
stack. Requested route flags alone are not provenance. V2 expanded shots still
require the actual expanded AX witness; legacy and V2 screenshots cannot
substitute for each other. The native unit lane now also includes the fourth
exact method `PeerInfoNavigationThemeTests/test_legacyExpandedPhotoUsesRealBackingAndKeepsWhiteKeys`
on the actual PeerInfoPaneNodeTests target, retaining the prior three.

Only the first narrow Chats still has a targeted transient OS-banner guard.
Read-only native Mac Vision OCR inspects its top 22%, recognizes the exact Apple
Intelligence banner and ordinary localized Edit/Chats/Connecting/Updating
navigation cues. Up to three screenshots, with bounded 4-second waits; retain
contaminated attempts and OCR JSON. Never change device settings or dismiss
notifications. The final guard JSON is SHA-bound to the actual PNG. A positively
detected remaining banner fails; `needs_visual_review` or `ocr_unavailable`
explicitly do **not** establish clean pixels and require ordinary visual review
rather than introducing a brittle unrelated native failure. The latter uses
one bounded additional wait. No other captures are delayed.
