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
