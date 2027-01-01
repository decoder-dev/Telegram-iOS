# Manual composited egress wiring (native proof intentionally OFF)

Baseline tree f7cd1fa7a6d5c9f6c8621b4e337806d033253d9f. The upstream model and composited
exporter are separate units. This change supplies explicit, native progress, Photos, Files
and ExternalShare consumer routes but leaves release behavior fail closed via the private
composedExportHasNativeProof = false constant. No remote/debug/premium override.

A single, direct cloud-message file with one recognized, validated layer-239 video attribute
may be a candidate. All existing copy-protection and raw blockers remain; new policy independently
checks actual message/peer restriction flags, not the fork's copy-bypass helper. It rejects unknown
or old local-only layout, alternatives, standalone references, secret/expiring, mixed selections,
mismatched file/attributes, and source path replacement. The user-visible native operation subscribes
to the account's current message and peer, current primary identity, hidden account persisted + live
state, archive preference/fence and app lock/foreground. It rechecks after the progress controller
dismisses and checks true Keychain absence at handoff.

For this first candidate, an archive-password-configured or hidden account is NOT authorized for
new-format composition, even when its current peer isn't archived. This is a conservative separate
gate, not a new restriction on legacy ordinary round videos, normal files or in-app forwarding. A
follow-up must test authoritative account-scoped membership and per-peer protection, including
pending privacy fences, hidden-account auth and malformed/missing legacy verifier states, to admit
only nonprotected peers in a configured account. No blanket unlock or reliance on a stale preview.

Permission is requested through existing DeviceAccess before Photos export. Native progress covers
download and composition up to 99%, is scrollable with system fonts, 44pt Cancel and accessible value.
Cancellation, revocation, expired authorization or failure never emits original URL. Successful
composition hands over the new square movie only, with artifact retained through the native
consumer. Photos actual success callback, Files actual selected URLs, share sheet actual completed
activity determine destination success. A file already handed to or copied by a user-authorized OS
destination cannot be retroactively recalled; do not claim otherwise.

python3 Tests/VisibleRoundExport/verify_wiring.py verifies source contracts only. It does NOT
establish type checking of AVFoundation/UIKit or runtime egress correctness.

Required before flipping the private proof constant:
* Run DualRoundVideoSafeExport native tests against exact source as well as these integration
  scenarios with a synthetic/test-account local resource only. Never use a user's private movie.
* One direct round format per shape, PiP switch/morph/held flip, playback of actual saved square
  video in generic old player; JPEG and audio oracle. Test both cached and remote fixture,
  file-export copy, Photos add-only permission granted/denied, native share completion/cancel,
  no false success. Compare output bytes in each destination to composited output, never source.
* On real device test smallest and iPad split, XL Dynamic Type/VoiceOver, Reduce Motion,
  permission changes, user cancellation during active decode, disk full, process restart, temp cleanup,
  same app backgrounding/lock/account switching and deletion/media replacement while exporting.
* Test noforwards with fork copy bypass set, normal/hidden archive protected peers, malformed
  preference and Keychain locked/unavailable states, view-once/autoclear/autoremove,
  grouped/mixed selections, fresh active account switching, failure of native presentation,
  existing raw guards including auto-save and drag/copy. Do not weaken earlier safe paths.
* Native Files promise lifetime, provider/extension consuming after dismissal, and Photos
  asynchronous importing must be checked. Retained artifact cannot be deleted before consumer's
  ownership finishes; cancel/lock during pre-handoff cannot reveal a native sheet or file URL.
