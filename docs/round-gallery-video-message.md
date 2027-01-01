# Send a gallery video as a video message (iOS)

## Production behavior

- Select exactly one ordinary video in Attach > Photos and Videos, then open
  **More > Send as Video Message** (Russian: **Отправить как кружок**).
  The same action is available in the modern and legacy gallery's long-press
  send menu. It is never an ordinary-video send or a direct auto-send.
- A circular, center-cropped AVPlayer preview opens in the gallery, with
  start/end trim in tenths, precise VoiceOver adjustment, play/pause, explicit Send, and a permanently reachable Cancel.
  The selected clip is at most one minute (one-frame safety margin). Only a
  local PHAsset is requested; iCloud-only media reports that it must be local.
- On explicit Send, a single AVFoundation export applies the same oriented
  square center crop and trim. The finished MP4 must be H264, square, 16–480
  pixels, positive duration no greater than 60 seconds, positive size no larger
  than 32 MiB, and contain audio if the source contains audio. The existing
  Telegram media-message size rule and .instantRoundVideo flag are used.
  Source metadata is discarded and the sharing filter applied; the exported
  metadata keys are checked before acceptance to reject location/device/personal
  metadata. The owning gallery and current foreground preview must be visible
  at encode start and result delivery. The explicit Send control must have a
  visible hit target at invocation; result delivery instead checks the actual
  scroll viewport (or pinned Cancel on extreme layouts), so scrolling/text
  reflow during export does not invalidate an already authorized send. Genuine
  failures announce a localized reason in the foreground.
  No per-frame custom work or polling. App background, gallery dismissal,
  account changes and cancel invalidate the preview and cancel active export.
  Rejected/cancelled temporary output is removed; accepted output transfers
  ownership to the existing media-box move API.
- Ordinary gallery send/editor paths are unchanged. To avoid silently losing
  existing edits, captions, cover, price, spoiler or expiration settings,
  the action is unavailable when these are present; the new preview has its
  own trim controls. It is hidden for multi-selection, files, custom/edit or
  scheduled messages, secret/protected chats, paid messages, slow mode,
  inaccessible/blocked chats, closed topics, auto-delete chats and permission
  restrictions. The same eligibility is rechecked before encoding and after
  conversion. Destination, account record, send-as, and reply are captured
  and compared before the existing prepared-media enqueue; typed draft text
  is not cleared as a side effect of this path.

## Offline native QA

Tests/Camera/round-gallery-source.mp4 is an original synthetic 4-second
320×240 H264 test pattern with a generated AAC test tone and explicitly fictitious
ISO6709 coordinates, device/model and title metadata. No personal media.

The simulator-only route --ui-test --ui-test-keep-data --ui-test-screen
round-video-gallery --ui-test-theme cream --ui-test-language en requires the
offline fixture account peer 777001 and this exact local file in Documents.
It uses the production preview, trim, export, metadata and round-flag builder.
**It never calls enqueue/send**; it produces local files only:
- round-gallery-fixture.json: accountId 777001, screen name, source filename,
  noNetworkEnqueue true.
- round-gallery-cancelled: "cancelled" when cancelled; no output should exist.
- round-gallery-result.json: round true, duration, width/height, audio,
  size, privateMetadata false, and enqueued false; round-gallery-encoded.mp4:
  local validated output. Inspect source/output metadata independently with ffprobe.

An executable driver tools/round_video_gallery_qa.py accepts a freshly
created disposable simulator (BANANA_QA_CREATED_UDID must match), installed
app bundle, AXe path and output directory. It seeds the offline fixture,
cancels once, then adjusts trim and explicitly confirms generation, validates
metadata and captures actual screenshots. Native QA must also import the
synthetic test video in Photos and smoke-test Attach > single select >
More > Send as Video Message > Cancel (no send in the chat route), plus the
long-press preview path. Check English/Russian, Cream/Graphite, large text,
landscape, real audio track and exact dimensions/duration via ffprobe. Inspect
waveform/decoder compatibility on device with a disposable synthetic account
before releasing; no real message send is part of this QA.

Host: python3 Tests/Camera/round_video_gallery.py, existing
round_video_upload.py, round_video_lifecycle.py, Tests/ClientAdditions/run.py,
and Swift parse of changed sources. Host parsing does not replace iOS typecheck
or native encoding/UI QA.

## Telegram 13.6: optional gallery shapes

The default is still Circle, with no display metadata, including on older OSes
and for accounts without the feature. New shaped sending is currently **disabled**, including for Premium accounts,
pending the native raw-frame/thumbnail marker gate below. After that gate, on
iOS 17+ an eligible chat can also show **Shape** in the preview. This requires all of: a client API layer that
supports outgoing display metadata, the official Video Messages v2 experiment,
no server disable flag, and Premium or the server's explicit opening of Shapes.
Changing the shape is not a send action. If eligibility changes after selecting
a shape or while converting, reject the shaped send rather than send a different
message. Protected/secret/restricted chats remain excluded from this action.

The same four shapes and camera-margin geometry as the official player are used.
Non-circles use the actual exported MP4's single track, orientation, dimensions,
duration, and positive timescale. A constant shape begins at track PTS zero;
there is no secondary video, animated event, fake PiP, or second render pass.
The generated event list must pass the same validation as a received message.
For a non-circle, a static opaque black matte is burned into the single outgoing
track during the existing export. Its JPEG is generated exclusively from that
export, never the gallery original; a missing thumbnail rejects a shaped send.
Outside pixels must remain hidden even without a Telegram player. The preview updates a single static mask
only on size/selection changes and never plays a decorative animation.

Run `python3 Tests/Camera/round_gallery_v2.py` for the production event builder
and the upstream receiving validator. This is a host check, not a substitute
for Apple's native encoder/player or on-device networking. Native acceptance
before release: run the synthetic unsent fixture in both picker modes (Circle
must have one video track and no display metadata); on an entitled test
account verify all four shape previews, selection with VoiceOver/large text,
Reduce Motion/Transparency, and Cancel. On an ineligible test account confirm
only Circle. Verify in an authorized test-DC peer chat that the enabled-shape
send preserves audio, starts in the selected shape, replies/thumbnails and
older-client circle fallback render correctly, and no Send occurs on selection,
failure or cancellation. Do not substitute a real user account.

Native privacy gate: on a Mac run `python3 Tests/Camera/round_gallery_mask_native.py`
(Apple Swift/AVFoundation, ffmpeg/ffprobe). This must reject an unredacted raw
square and a wrong-way-up heart, and inspect every decoded frame plus the actual
JPEG from the sanitized output. A standalone Mac test does not replace both
native iPhone picker routes or orientation, old-player, trim and cancellation QA.
