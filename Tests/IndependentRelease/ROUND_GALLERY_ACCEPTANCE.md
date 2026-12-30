# Native round video gallery acceptance

This is a separate bounded Mac workflow `bananagram-sim-qa-round-gallery`.
It does not replace existing Signature 101 interactions, 177 static captures,
native copy-protection unit, or gift fixture QA. Four native cases:

- Actual regular phone / Cream / EN: import only the exact generated 4-second
  landscape synthetic H264+AAC asset to Photos, enter real chat attachment,
  select the only item, open real More → Send as Video Message → actual circular
  preview → Cancel. Require one selected asset remains, **never** press the
  original gallery's Send button. This proves the real picker entry route,
  not a real send or both legacy/modern-specific menu variants.
- Actual regular phone / Cream / EN, narrow phone / Graphite / RU + system
  largest Dynamic Type/high contrast, and iPad / Cream / EN + same accessibility
  traits: actual production circular player and real native round fixture
  `round-video-gallery` over seeded account 777001. Both start and end sliders
  physically moved from full 4s to precise locale-formatted tenths near 1s/3s, check targets ≥44pt;
  Cancel must remove preview and leave neither encoded file nor result marker.
  Repeat with new app marker, trim both ends, play actual selected range,
  explicit Send-as-video-message button **only after actual app guarded
  fixture marker**. The fixture builds real .instantRoundVideo media and
  copies local exported bytes; no enqueue or network send. Preserve exact
  raw MP4, source MP4, native marker, cancellation marker, source/output SHA,
  real AX/PNG/MP4 and device/trait output.

Independent gate (requires FFprobe installed on evidence-verification host):
```sh
python3 Tests/IndependentRelease/round_gallery_evidence.py ROUND.zip \
  --commit FULL_CANDIDATE_SHA --sha256 PUBLISHED_ROUND_SHA256 --build-id ROUND_BUILD_ID \
  --static STATIC.zip --static-sha256 PUBLISHED_STATIC_SHA256 --static-build-id STATIC_BUILD_ID
```

Requires exact source/digest/native build provenance and matched static runtime,
all four native cases, three actual fixture/trait pairs, both native trim values,
real Cancel and play evidence, no enqueue flag, exact generated synthetic source
SHA, and independently decodes the archived raw source/output with FFprobe:
actual source 320×240 / 4s / AVC+AAC with deliberately fictitious ISO6709 location, make/model and title tags; output must have no such private metadata or raw tag sentinel, and must be AVC + audio, square ≤480, trimmed
duration >0.3 <3.2s matching both precise visible trim range and native metadata (≤0.25s container duration tolerance), byte size exact and ≤32 MiB. The true native marker is derived from
the production media's `isInstantVideo`, not inferred from square geometry.
Missing FFprobe, missing assets, mismatches, timeouts, or incomplete native
results are NOT VERIFIED. No assumed performance or real server message claims.

Independently review the videos/stills for actual circular masking over the
moving landscape source, stable crop during slider/play interaction, accessible
localized buttons and scroll reachability. Real recipient sends, network upload,
permission-restricted or cloud-only Photos inputs, rotated/HDR/multitrack edge
cases, and native legacy/modern-specific gallery send-menu routes are separate
coverage; the source regression tests inspect those wiring/eligibility rules.
Do not infer them from this local fixture.
