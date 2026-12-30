# Frozen end-to-end voice and Shortcuts regression cases

Stage6 policy-only Swift tests do not replace these native call-site/runtime tests.
Use a disposable offline fixture, never a personal account. Record actual screen
video/DB observation or native XCTest results; do not infer delivery from source.

## Voice/circle exact resume and eligibility

1. Start an ordinary cloud voice message longer than 90s, set playback to 1.75x,
   play past 10s and pause. Navigate away, change the general voice speed to 1x
   using a second message, then reopen the first message. Its valid stored
   timestamp and 1.75x speed must restore together; a different message/account
   must retain its own preference/checkpoint. Repeat for a video circle.
2. An explicit new seek takes precedence over a resume timestamp; do not seek to
   the saved position after the user moved the scrubber. A message with no saved
   state uses the existing default rate. Reach the end and play again: no stale
   near-end resume. Replay and pause near the first five seconds: erase its prior
   checkpoint. A malformed or out-of-range persisted value is ignored.
3. Compare ordinary long voice/circle to copy-protected, secret, expiring,
   view-once and non-cloud messages. The new pause path and periodic checkpoint
   must not persist a resume on an ineligible voice/circle or restore an obsolete
   resume from earlier builds. No extra sensor access, network or timer.
4. Check one write on real playing→paused transition for the same player,
   account and message, none for initial paused, mere buffering, repeated pause
   updates, idle, or a stale callback after the active player is replaced.
   Preserve existing 15s playback checkpoint throttling; capture Postbox write
   counts with native instrumentation. Compare ordinary music and file playback
   to baseline; don't introduce a new playback rate regression for them.

## Native system shortcuts

5. On iOS >=16 with the installed signed build, locate the native Shortcuts
   actions Open Bookmarks and New Draft. Both are parameter-free, have generic
   titles, open the foreground app, and disclose no conversation/account IDs,
   preview, draft text or remote data in Siri/Shortcuts output. New Draft opens
   compose UI only: no send. Cancel leaves draft and message count unchanged.
6. Cold launch through each action when the account and lock state become ready
   *before* the app becomes active, and when activation arrives first. After
   all three gates are satisfied, the requested destination opens exactly once.
   On a locked device or app, cancel/failed authentication must not expose
   bookmarks or compose. Successful unlock opens the requested destination.
7. If account A is replaced/logged out while the action awaits readiness, no
   stale account-A screen opens. If two explicit actions overlap, only the
   latest request may navigate. App backgrounds before navigation: no private
   UI is exposed over its lock screen. No-account and authentication flows do
   not route to a stale screen. This is generic navigation, not an automatic
   send or background execution feature.
8. On iOS 15, launch and exercise normal app navigation without AppIntents;
   no dynamic loader error. Inspect a real built Mach-O for weak AppIntents
   linkage and a supported-iOS packaged application for extracted intent
   metadata. Source/Bazel declarations alone are insufficient.
