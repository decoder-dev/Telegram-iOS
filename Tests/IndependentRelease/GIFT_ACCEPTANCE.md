# Signature gift preview and checkout acceptance

Independent extra lane: `bananagram-sim-qa-gift`, exact immutable candidate and
native build. **No real purchase or gift sending**. The existing 101 interaction
+ 177 static Signature gate and separate native protection unit gate stay
mandatory and unchanged. The gift lane requires nine additional native cases:
three balance states on the actual regular mobile light / EN, narrow phone
dark / RU + system XL/high contrast, and tablet light / EN + system XL/high
contrast. It has its own 120-minute builder budget (the existing soft deadline
and partial evidence semantics apply).

The actual signed-in disposable offline seed is created first. Then launch
`--ui-test --ui-test-keep-data --ui-test-gift-fixture --ui-test-screen gift-preview-*`.
Do **not** combine the initial `--ui-test-fixture` seeding flag with a screen
route: AppDelegate returns early for that flag. The production gift setup
fixture route additionally guards the synthetic account and disables
all live checkout. The test may confirm only that isolated quote; it must
never pretend a server payment succeeded.

For every device: review a fully visible unsent preview, localized "Gift preview"
/ "Предпросмотр подарка", a truthful sticky total and balance, 44pt close and
checkout target, actual AX geometry and real PNG+video. On 41/50 require 9
missing and a safe fixture top-up alert, return unchanged. On 80/50 require
an actual editable draft; real software keyboard and Done only dismiss input,
preserve preview/draft, then separate explicit recipient and full-price
confirmation, cancel, and guarded fixture confirmation both returning unsent
with unchanged 80 balance. On unknown balance require explicitly unavailable
balance with actual Check Stars balance action, no purchase, no fabricated 0.
Close returns without a send. Native screenshots require independent visual
review: no clipped gift animation/card/caption, no overlay collisions, consistent
Apple HIG foreground/background contrast, Russian text wraps naturally at XL,
no deceptive "sent" state, actual touch feedback. AX verification is not a
physical VoiceOver, StoreKit, server approval, or battery claim.

Verify only after external terminal-success status for gift and static builds:
```sh
python3 Tests/IndependentRelease/gift_evidence.py GIFT.zip \
  --commit FULL_CANDIDATE_SHA --sha256 PUBLISHED_GIFT_SHA256 --build-id GIFT_BUILD_ID \
  --static STATIC.zip --static-sha256 PUBLISHED_STATIC_SHA256 --static-build-id STATIC_BUILD_ID
```
This binds exact artifact SHA, source, independently matching native runtime,
nine exact actual scenario results, screenshots, AX, videos, fixture and system
trait evidence. Report `VERIFIED_OFFLINE_FIXTURE` only for passing local UI
states, **not server purchase or gift delivery**. The separate host Swift policy
preflight tests cancellation/confirmation/invoice and status transitions
without spending. Missing or failed native evidence means NOT VERIFIED.
