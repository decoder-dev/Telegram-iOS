# BananaGram 13.6 closed video candidate — native QA lanes

This is additive QA orchestration, not a release trigger. New creation/export remain disabled until actual physical, legacy-client and native proof. The **separate offline layer 240 candidate** is not admitted by this lane: the source receipt specifically requires current layer 236, app 13.6, both production proof constants false, Xcode 26.6 and checked Bazel 9.2.0 arm64.

## Exact Apple unit inventory

The independent source manifest freezes 606 newly introduced XCTest identities across 95 files, reviewed against the Swift declarations and exact SHA256s through commit 890d1dae. It is intentionally not regenerated from whatever subset happens to run. If any listed test changes, review and repin the inventory explicitly. Extra pre-existing tests run by an unfiltered target must also pass; none can be skipped/failed or used to fill a missing identity.

| Codemagic workflow | Actual target(s) | Required new individual XCTest methods |
| --- | --- | ---: |
| bananagram-round-native-mac | DualRoundVideoModelTests, DualRoundVideoFileTests, DualRoundVideoRenderingTests, DualRoundVideoSafeExportTests (macOS Swift XCTest, actual AVFoundation/Metal) | 141 |
| bananagram-round-native-playback | DualRoundVideoPlaybackTests, ChatMessageInteractiveInstantVideoNodeTests | 128 |
| bananagram-round-native-camera | DualVideoMessageCameraTests | 289 |
| bananagram-round-native-media | UniversalMediaPlayerTests/MediaPlayerFrameOutputTests, ChatListUITests/ChatListDualRoundVideoThumbnailTests, NotificationServiceTests/exact legacy-display marker test | 26 |
| bananagram-round-native-core | TelegramCoreTests/VideoDisplayMetadataTests and /VideoRawExportPolicyTests, TelegramApiTests/VideoDisplayMetadataWireTests | 22 |
| Total | 12 concrete existing Bazel targets, 13 bounded invocations | 606 |

All simulator runs use the existing iPhone 17/iOS 26.5 target runner. Do not substitute a different runtime or skip missing hardware-dependent cases. A simulator cannot prove front/rear camera acquisition. Some existing native tests explicitly use XCTSkip when Metal/displacement/codec functionality is missing; these are deliberately NOT green when skipped. One suite has DEBUG-only methods; missing methods in the deployed Bazel configuration fail the gate. The old state-sync/Lean target is separate; this matrix does not pretend to run it or the physical account-state gates. Host/source parser and Linux geometry evidence do not count toward the 606.

The new workflows reuse existing cache/preparation logic and the 120-min Codemagic cap. Each has a 105-min internal budget, one local test at a time, no retries or test-result caching and no shard retries. Cold runner preparation or compilation may still exceed budget; partial logs mean NOT VERIFIED. No auto triggers, deployment, signing, token handling, payments, real accounts or production protocol. Existing 13 workflow definitions (including nine independent mandatory functional/Signature/Archive workflows and other existing full/perf/IPA workflows) are unchanged.

## Execute only on the authorized Mac environment

Select the matching new workflow on the exact immutable candidate. It runs the equivalent command:

    python3 -u build-system/qa/run_round_native.py --lane mac

Replace mac with playback, camera, media, core in the corresponding workflow; the runner checks full provider CM_COMMIT and unique CM_BUILD_ID (and expected workflow if provided), clean tracked input, Apple Silicon, Xcode version and iPhone 17/iOS 26.5 where applicable. The checkout and pinned BUILD declarations are checked. It runs the repository's existing prepare script, then existing Make.py test with explicit targets. The latter locates and checks the pinned Bazel binary; the runner additionally verifies its actual digest after executing. The XCTest runs use freshly produced raw test.log plus complete uncached Bazel Build Event Protocol (BEP), exact command/filter/flag and source-contract receipts, archived with SHA256. A default-disabled product gate is not evidence that the feature works.

Artifact parser requires each case's actual XCTest started and passed lines exactly once, matching zero-failure/non-skipped aggregate count, correct target/configuration, Bazel actual test completion, exactly one non-cached successful result, no uncounted/skipped/filter misses, complete BEP, local fresh path, and exact source/build provenance. It does not infer XCTest from Bazel target PASS or XML wrapper summary alone. If an actual Apple runner emits an unrecognized log format, preserve it and adjust the reader only from observed immutable native output without reducing method/skip/identity checks. No Apple log was available for this change.

## Offline verifier commands (no remote action)

On the exact reviewed source (not a stale checkout), verify the static manifest only:

    python3 build-system/qa/round_native_evidence.py inventory

Run synthetic parser/contract controls:

    python3 -m unittest discover -s Tests/NativeRoundQA -v

These tests fabricate *clearly synthetic* receipts to exercise positive and negative verification and do not run XCTest.

For one independently downloaded native artifact, supply the provider's exact external published checksum and successful build ID, not a value extracted only from the archive:

    python3 build-system/qa/round_native_evidence.py native /path/to/native.zip \
      --sha256 <published-sha256> --commit <full-exact-commit> --build-id <terminal-success-build-id> --lane camera

The complete evidence matrix is operated offline by the release reviewer. Provide a JSON document with:

- commit: full SHA of the exact checkout being verified.
- native: keys mac, playback, camera, media, core.
- existing: keys static, light, dark, signature, signature-unit, archive-containment, gift, round-gallery, saved-profile.

Every row has workflow (the actual Codemagic workflow ID), status (must be success independently observed in Codemagic), commit (same full SHA), buildId (unique external terminal-success build ID), archive (local artifact path), sha256 (independently obtained published SHA256). Existing workflow IDs are bananagram-sim-qa-<key>, except signature-unit = bananagram-signature-native-unit. Native IDs are bananagram-round-native-<key>. No shared build ID or missing lane.

    python3 build-system/qa/round_native_evidence.py matrix /path/to/external-records.json

This rechecks all five new native lanes and invokes the repository's **unchanged** existing signature_evidence (including original static/light/dark strict shard reader), signature_unit_evidence, archive_containment_evidence, gift_evidence, round_gallery_evidence and saved_profile_evidence. Success means the supplied Apple XCTest and existing offline native UI artifacts pass these checks. It never declares physical cameras, old-client raw-frame privacy, signed install/update, complete layer 240, or public release verified. The output always marks releaseApproved false; do not use it to bypass source proof gates or the independent release guard. The verifier consumes an externally verified provider record; it cannot independently authenticate an archive's origin from locally fabricated bytes without that provider check.

**Closed-codec gate.** Native video lanes must match the exact video-only schema bytes while the negotiated layer is 236. The independently staged Layer 240 codec cannot enter these lanes. All three production proof flags remain closed (camera atlas delivery, gallery shape export and composed export). A passing native lane is not authorization to open any flag or change the negotiated layer.

## Authorized public GitHub standard ARM64 alternative

The additive workflow `.github/workflows/banana136-native-arm64.yml` runs only on `banana-136-native-qa` (push or explicit dispatch from that exact branch), only a publicly visible repository, standard `macos-26`, hosted ARM64 (never larger/paid/self-hosted), read-only permission, two parallel lanes, no fail-fast cancellation of other work, no release or deployment. The existing 13 Codemagic workflow definitions and their original 105-minute budget remain untouched. The GitHub option has a 300-minute soft budget and 320-minute job limit, allowing longer cold M1 builds. Only the exact per-lane ZIP and checksum are uploaded, not redundant raw directories. Checkout and upload actions are pinned to their official v7.0.1 commits. Official [ARM64 image inventory](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md) currently lists Xcode 26.6 and iOS 26.5; this is not live runner proof. The workflow selects that installed toolchain and checks the actual Xcode and runtime/model. It does not silently substitute another SDK, runner, paid path or simulator. Real codec evidence is required from the existing actual iOS XCTest methods testDecodesCompressedH264, testDecodesCompressedHEVC and other required media output checks; an unavailable encoder/XCTSkip is NOT a pass.

The runner checks the real GitHub event repository is public, exact branch/commit, GitHub-hosted ARM64/environment, workflow ref, run and attempt. It never manufactures CM_* variables. Provider receipt uses `provider: github`, exact repository/ref/commit, numeric runId and attempt strings, phase (lane), deterministic unique `buildId: github-<runId>-<attempt>-<phase>`, workflowRef, runnerEnvironment/runnerArchitecture, repositoryPrivate=false. The original Codemagic receipt and native verifier default are retained.

For a downloaded native GitHub artifact on the exact candidate checkout, verify with:

    python3 build-system/qa/round_native_evidence.py native /path/to/inner-native.zip \
      --sha256 <inner-zip-sha256> --commit <exact-full-sha> \
      --build-id github-<run-id>-<attempt>-camera --lane camera \
      --provider github --github-record /path/to/independent-job-record.json

For a GitHub row in the matrix (new or existing), retain all earlier fields, set provider=github, workflow=banana136-native-arm64 or banana136-signature-arm64 respectively and add repository, ref, runId (string), attempt (string), workflowRef (exact owner/repo/.github/workflows/<file>@refs/heads/banana-136-native-qa), repositoryPrivate=false, runnerEnvironment=github-hosted, runnerArchitecture=ARM64, jobId (numeric string), jobName (Native <lane> or Signature <phase>), artifactId (numeric string), artifactDigest (provider's sha256:<64hex> for uploaded outer artifact). The independent reviewer must obtain the exact successful terminal job, verify matching repository/ref/commit, run/attempt/hosted runner and artifact record via GitHub, verify the downloaded **outer artifact** SHA256 against that provider digest, then extract safely and supply the **inner evidence ZIP** path and verified published inner checksum. The archive verifier has only the latter; it does not pretend to have independently checked the remote outer archive. A GitHub artifact cannot be relabelled Codemagic. Existing GitHub UI artifacts additionally must contain the provider receipt beside commit.txt; then the original nine independent QA validations still apply unchanged. Distinct jobs/build IDs/artifact IDs are mandatory. Mixed provider evidence is permissible only for the same exact candidate commit and all required workflows, without claiming physical-device/release completion.
