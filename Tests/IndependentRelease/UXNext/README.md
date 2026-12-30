# Independent next-UX validation

Scope and expected behavior: ACCEPTANCE.md. This separate package is frozen against 6b840ff8003449d9a0129b19b1b997c6c8bd17d7 and does not read the candidate implementation before the expectations are fixed.

## Host preflight (actual extracted production behavior, not iOS timing)

- python3 Tests/IndependentRelease/UXNext/reply_later_regression.py : preserve metadata and account/thread scope in real production bookmark helper + JSON account store, isolated preference suite.
- python3 Tests/IndependentRelease/UXNext/transcription_work_regression.py : actual scheduler/gate, synthetic callbacks only; no model loading, sensor, media, network, eager work or concurrent duplicate jobs. Baseline uses Swift 5 language mode; a Swift 6.4 Sendable warning is reported by compiler, not ignored as an iOS build result.
- python3 -B -m unittest discover -s Tests/IndependentRelease/UXNext -p 'test_performance_gate.py' -v : synthetic evidence comparator unit tests (NOT performance samples).

## Real performance measurements, separate Apple-native lane

On macOS, use the existing project UI test target with the same new source on baseline and candidate. Example repository-supported command from root:

    python3 build-system/Make/Make.py --bazelUserRoot=/private/var/tmp/_bazel_ux_performance test --configurationPath=build-system/sideload-configuration.json --disableProvisioningProfiles --target=Telegram:iOSAppUITestSuite --testFilter=BananaGramUXPerformanceUITests

Make.py runner may pin hardware (iPhone 17, iOS 26.2); to satisfy the requested narrow + large comparison, generate Xcode project, choose a supported SE-class/compact target and large target with same supported OS, and run that exact class only on disposable devices:

    xcodebuild -project Telegram.xcodeproj -scheme Telegram -destination 'platform=iOS Simulator,id=DISPOSABLE_UDID' -only-testing:iOSAppUITestSuite/BananaGramUXPerformanceUITests -resultBundlePath /path/to/unique.xcresult test

Verify scheme/test identifier via xcodebuild -list (generated scheme/target naming may vary). Do not accidentally run stock destructive account-sign-up/delete tests. Seed is two-phase with known synthetic account; no personal data. Each workload has 5 XCTest iterations: cold launch responsive, scroll, typing, search, idle. .xcresult stores actual launch/clock/CPU/memory delta/scroll metrics; run both app commits with exact same test source, device hardware/runtime and fixture. Capture peak resident memory, hitches and 60s foreground idle/background CPU via real Instruments and raw traces. Physical battery/thermal, camera/mic and actual background notification delivery need separate device checks. Do not run this long separate perf suite via existing full QA unless intentionally provisioned, and don't widen its existing 81-case required result set.

Normalize measured records *from raw artifacts*, using JSON schema below. One file each for baseline and candidate. Device run objects must each have device_class narrow or large, device_model, runtime ios-simulator or ios-physical, os_build, host_id, hardware, build_configuration, optimization, locale, appearance, fixture_sha, thermal_state, network_state, test_source_sha, workload_settings (all nonempty matching strings). Also workload_all_actions_passed=true only for real successful actions, idle_trace_reviewed=true only after inspection, unexpected_background_activity=false only after evidence, raw_artifacts=[actual result/trace paths]. Metric names/units in performance_gate.py METRICS, each value object has unit and samples (>=5 measured finite nonnegative numbers). Delta-only memory measurements aren't peak RSS; gather proper peak memory traces separately; missing metrics are NOT VERIFIED.

    python3 Tests/IndependentRelease/UXNext/performance_gate.py baseline-measured.json candidate-measured.json --commit FULL_CANDIDATE_SHA

Output NOT_VERIFIED on mismatched context or missing data, INVESTIGATE on >10% relative median increase or zero-to-positive work, COMPARABLE_NO_FLAG otherwise (not a battery or HIG verdict). Inspect raw measurements and context, do not synthesize numbers or rerun until score green.
