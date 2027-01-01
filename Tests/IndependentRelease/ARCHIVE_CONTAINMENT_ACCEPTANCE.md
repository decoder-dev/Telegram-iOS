# V2 protected Archive / Saved / individual rows containment

This is an additive gate on the final exact source SHA. It does not replace the
existing static 177 captures, 91 baseline interactions, 8 Signature + 2 native
layout interactions, or four exact Signature native Bazel XCTest methods.

1. Run `bananagram-signature-native-unit` on the immutable candidate. The original
   four distinct Bazel cases remain mandatory. The separate macOS
   `Tests/ArchiveLock/run.py` production-session/settings harness must execute all
   30 exact XCTest methods with zero failures (the previous 28 plus the presentation receipt and account-scoped fence cases). The extracted password flow and
   structural regression checks must also pass; neither is an app-hosted test.
2. Run `bananagram-sim-qa-archive-containment` on the same SHA. Require four actual
   light/dark interactions plus a real iPad master/detail re-selection (five
   total), actual root V2 route markers, native AX, before/after PNG and MP4.
   The Archive scenario uses the production password creation prompt, cold
   launch with persisted lock, ten genuine Settings taps using pinned AXe with
   the cached exact enabled native Settings RadioButton target (no semantic
   activation or blind retry). Retain the fresh pre-input native AX tree proving that
   Saved Messages is hidden on Settings, the ten HID completion receipts and
   one batch completion receipt with consistent host receipt cadence. Only
   a fully completed first ten-contact attempt with a measured HID idle
   (>402 archived integer milliseconds from prior receipt to next actual
   dispatch), no visible row after a clean real 15s wait observing the same
   hidden Settings target (no empty, wrong-page or failed AX reads), and a
   fresh unchanged hidden Settings AX target may trigger one new ten-contact
   trial. Archive its original failed input log, clean timeout receipt and
   before/after AX along with the final trial and continuous native movie.
   Partial, malformed, valid-timing semantic, or second failures remain
   terminal; the production 0.4s gesture detector is unchanged. Then
   require title-only Archive row, cancel both tap and preview
   unlock, real unlock and exit/relock, and separate native Saved Messages
   unlock/cancel/relock. Every actual lock snapshot proving owner reset is
   available must expose the enabled native Reset Password button with a real
   44×44pt minimum target, separate from Unlock (do not invoke owner reset). It also positively removes the disposable Archive
   password through the authenticated preview after waiting longer than the
   deferred preview relock, then proves ordinary Archive/Saved previews return.
   Before any cold restart, the first Archive and first individual enrollment
   must prove a native masked confirmation, one actual HID contact, every
   available warm AX sample after dismissal (no protected names/previews or
   omitted rows), and a settled native warm PNG/AX checkpoint. The individual
   case also adds a second lock using the existing password with one real
   context action, proves both peer previews stay redacted, and positively
   proves the ordinary Archive and Saved previews are untouched. After all
   original cancellation/unlock/relock checks, actually remove that password,
   verify both ordinary individual previews return, then re-enroll a generic
   Archive password on the same running account. A retained empty target set
   must normalize to Archive only, while Saved and both former individual
   peers remain ordinary. The additional two warm transitions use the same
   exact physical input/AX and visual proof. Retain all raw input logs, trees,
   warm snapshots and the whole original recording.
   The individual case uses a real lock, an actual
   reference-only Remove Chat Lock menu, real cancellation, unlock and relock.
   No actual credentials/account data are used; only the disposable offline
   fixture.
3. Verify the complete native bundle with:

   ```sh
   python3 Tests/IndependentRelease/archive_containment_evidence.py ARCHIVE.zip \
       --sha256 ZIP_DIGEST --commit FULL_COMMIT --build-id NATIVE_BUILD_ID
   python3 Tests/IndependentRelease/signature_unit_evidence.py NATIVE_UNIT.zip \
       --sha256 ZIP_DIGEST --commit FULL_COMMIT --build-id NATIVE_BUILD_ID
   ```

   Independent review must also inspect EVERY actual native video frame from
   the successful final confirmation/menu dismissal to the warm protected
   root for each of the eight transitions, including the intervals between AX
   reads. The host receipt timestamps locate the segment only; actual video
   PTS and visible native UI establish its bounds. Any stale protected preview
   after the final confirmation/menu no longer covers the UI blocks release,
   even if later warm/cold checkpoints pass.
   Independent review must also inspect actual protected-state PNGs and
   playback through unlock/cancel/relock. AX-only checks cannot prove no pixels
   leaked. Verify native tool-supported rapid tapping; if the pinned binary
   cannot execute it, the scenario fails rather than changing product timing or
   injecting a reveal.

The scoped record/peer/generation state and stale reset/confirmation branches
are covered by the production-session extraction and password-flow harness.
The present offline native fixture has only one account and no real forum/topic
membership. Actual two-account switching, device-owner/biometric auth and
protected forum-inline lifecycle remain separate native QA requirements; do
not report them as app-hosted or end-to-end verified based on these tests.
