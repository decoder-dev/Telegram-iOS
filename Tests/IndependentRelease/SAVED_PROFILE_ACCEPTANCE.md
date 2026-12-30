# Other-contact Saved Messages scroll regression

Dedicated native workflow `bananagram-sim-qa-saved-profile`: two separate actual
phone cases, regular RU light and narrow RU dark with largest Dynamic Type/
Increase Contrast. Keeps existing Signature101/177, gift, round and native-unit
gates unchanged. Seed only synthetic offline account with `--ui-test-fixture
--ui-test-profile-saved-scroll --ui-test-signature-motion`: 36 real forwarded
Saved items for Maria's own contact thread and a real ordinary shared photo
providing the Media pane. Open actual other-contact V2 profile, not the account's
global Saved Messages view. No network send or user data.

Require actual localized Избранное, expanded profile avatar, collapsing/header
pin transfer by real drags, both physical directions while the tab remains
pinned (different actually visible real message IDs and reverse ordinal deltas),
switch to real Медиа and return to Saved, successful embedded scroll after
return, then expand the actual header with reverse drag. Screenshots, real
native AX trees, video, and real applied accessibility traits are mandatory.

Verify on independently successful immutable native builds:
```sh
python3 Tests/IndependentRelease/saved_profile_evidence.py SAVED.zip \
  --commit FULL_CANDIDATE_SHA --sha256 ZIP_SHA256 --build-id SAVED_NATIVE_BUILD_ID \
  --static STATIC.zip --static-sha256 STATIC_SHA256 --static-build-id STATIC_NATIVE_BUILD_ID
```
The verifier independently computes visible row changes and header/tab
geometry from actual AX checkpoints; it cannot pass identical history frames,
offscreen-only accessibility rows, wrong direction, lost scroll on tab return,
missing XL traits or mismatched commit/runtime. Review the native recording for
gesture continuity, no header jump and correct layout. Not evidence of any
real account or message send.

## Narrow phone profile-closing regression

The narrow case now also performs five actual normal Back → original chat →
actual title → same contact profile round trips (no fixture reset, relaunch or
fake screen state), and one slow short left-edge drag with the profile retained.
The archive must contain a chat screenshot/AX tree and re-opened visible avatar
for every round trip, before/after AX for the short edge drag, and actual Saved
history motion after returning. Review the uncut native recording for whether
the interactive transition visibly started and canceled; merely retaining a
profile is not proof that gesture recognizer began a transition. Likewise
functional navigation is not proof of smooth animation or frame timing.

The separate `bananagram-signature-native-unit` lane also runs the exact real
`NavigationExpansionRendererTests/testDestinationReturnReportsActualOutcomeAndRestoresViews`
on its existing iPhone 17 / iOS 26.5 target, in addition to the unchanged
SmartShelfProtection test. The renderer method tests the 2 opening/closing ×
2 actual final outcomes three times; require its actual native method pass and
one-test/zero-failure summary independently of the protection test's original
log and count.

## Optional paired close-animation measurement

Do not delay the functional release for this separate performance measurement.
The existing XCTest performance suite measures launch/scroll/typing/search/idle,
not this profile transition. For the profile comparison specifically, prebuild
the exact Postbox-fix/no-pop-fix ancestor and final candidate, install each
on the *same* disposable device/OS/host, use the same five-round-trip driver
source bytes and same synthetic profile fixture/traits; alternate measurement
order across repeats and let the device settle. Capture real synchronized
Core Animation/Animation Hitches Instruments traces (`.trace`) or supported
XCTest signpost/animation metrics, plus original native recordings and raw
exported frame timing. Compare per-round-trip actual frame interval distribution
(median/p95/p99), missed display intervals/hitch count, total hitch duration
in milliseconds, and wall time between real navigation action and stable
rendered destination when timing boundaries can be observed in native trace.
Keep the exact runtime, refresh cadence, source, build optimization, device,
thermal/idle settings and raw trace provenance. Recorder output PTS alone is
not compositor frame timing; AX waits and video appearance cannot quantify
stutter. No invented speedup/hitch threshold, no performance verdict from host
tests or recording-only evidence.

Native observation on 18bb3d73: selecting Saved initially pins the profile;
that is not evidence of the subsequent scroll regression. Forwarded message
accessibility puts sender metadata in AXLabel and actual seeded text in AXValue
(e.g. `message.777001.0.72`, Saved scroll item 36). Both the driver and the
independent gate use the real synthetic-account message ID and joined AX
text. The actual V2 tab bar exposes RadioButton AXValue=0/1; Saved is localized
Избранное while Media may be untranslated. Require concrete selected/deselected
states, actual visible row movement and genuine reverse expansion after the
initial automatic pin. No app behavior is changed by this correction.
