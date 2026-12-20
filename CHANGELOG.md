# Changelog

Все notable-изменения этого форка. Формат loosely [Keep a Changelog](https://keepachangelog.com/).
Тег релиза = `v{app}-{tagSuffix}` (например `v12.9.2-3845`); CI кладёт секцию тега в GitHub Release notes.
Теги `*-pre` публикуются как GitHub **pre-release** (не Latest).

## [Unreleased]

### Changed
- Restored official Telegram-iOS 13.5 chrome on BananaGram 13.1.2 (`versions.json`): glass composer with the circular send control outside the field capsule, floating tab bar with icons, glass chat-list search, and Liquid Glass navigation / chat headers. Homemade classic iOS 12 restyles (flat 4–5pt fields, blue text Send, docked tab bar) are gone. BananaGram fork features stay.

### Security
- Calls: a short audio frame from the other side right after silence (comfort noise) no longer overruns a heap buffer in WebRTC's NetEq (CVE-2026-9119, ported from Telegram 13.1.3). The WebRTC submodule moves to 590a8b23dd; `//third-party/webrtc:neteq_normal_test` pins the fix.

### Added — from other forks (Swiftgram, Donutgram, Regram, Nekogram and others)
- Extras › Voice and Round Videos: Voice Changer, off by default. Voice messages are changed while you record (Anonymous, Female, Male, Child, Robot, or Custom pitch, reverb and echo), before the waveform and the encoder, so the real voice is never stored or sent. Round videos and calls are not changed (Ghostgram).
- Extras › Voice and Round Videos: Playback Equalizer, off by default. Five bands from 60 Hz to 14 kHz, ±12 dB, for voice messages, music and round videos, and for videos with Videos Too. Only playback on this device changes (Ghostgram).
- Extras › Input and Sending: Text Rules, off by default. Anti-Caps turns ALL CAPS into sentence case; Word Replacement takes one `word = replacement` rule per line, whole words, any case. Links, mentions, commands, code and custom emoji are left alone, formatting moves with the text, and bots get the text as typed (Ghostgram).
- Extras › Media: No Call Rating Prompt, off by default. No rating sheet after a call; rating from the call's message in the chat stays (Ghostgram).
- Extras › Profile: Estimated Registration Date, off by default. A user's profile shows roughly when the account was created (month or year), estimated on the device from its ID with a built-in table; a date Telegram gives itself wins (Ghostgram).
- Extras › Privacy: Keep Self-Destructing Media, off by default. View-once and short-timer photos, videos and voice messages in private chats and groups open without the blur, start no timer and don't disappear, and the sender isn't told they were opened, a screenshot included. Press and hold the media in the chat and choose Mark as Opened to tell them; not offered where Ghost Mode holds reads. Secret chats are unchanged (Ghostgram).
- Extras, next to Show 18+ Content: Bypass Content Restrictions, off by default. Chats, bots and messages marked "unavailable on your device" open as usual whatever the reason, not only for the 18+ reasons Show 18+ Content lifts (Ghostgram).
- Extras › Protection: Duress Passcode, off until you set one (confirmed with your real passcode). Entered on the lock screen it opens the app as usual but first hides hidden accounts and the locked Archive, or, after a confirmation when choosing it, logs out the accounts you check or erases every account from the device; the real passcode always wins. Shake to Lock, off by default: three shakes lock the app and hide hidden accounts again (Vartagram, b7tg).
- Extras › Chat List: Pin Beyond the Limit, off by default. Past Telegram's pinned chat limit a chat is pinned on this device only, right below the other pinned chats in All Chats; Unpin works, and the pin is dropped when the chat is deleted, left or archived (Forkgram, Nekogram).
- Extras › Message Actions › Message Menu: show, hide and reorder the items of the message long-press menu; the stock menu is unchanged until you edit it. Includes Message JSON, off by default, which shows a message's raw data with Copy (Swiftgram, Regram, exteraGram, Nekogram).
- Extras › Input and Sending: Translate Before Sending, off by default. The Send button's menu gets Translate, which replaces the draft with its translation (Undo brings it back) and remembers the language per chat; Telegram keeps formatting, the other translators return plain text. Not offered in secret chats (Swiftgram).
- Extras › Messages: Google, DeepL and Yandex as translators besides Telegram and Apple, with your own DeepL or Yandex API key, plus Automatic Fallback, off by default, which tries the next translator when one fails. Used by chat translation, Translate in the message menu and Translate Before Sending (Swiftgram, Nekogram, Octogram).
- Read All Chats in the long-press menu of the Chats tab and of the All Chats folder, after a confirmation: Mark as Read sends read receipts in batches, even in Ghost Mode; Only on This Device clears the badges here and sends nothing, and those chats stay read here until you open them or read them elsewhere. Archived chats only if you include them (Donutgram).
- Extras › Privacy: API ID in Devices, on by default since it only adds information. Each session shows its app's api_id, and apps Telegram doesn't mark official are flagged (Swiftgram).
- Extras › Profile: Group Join Date, off by default. A group or channel's info shows when you joined it, from data already on the device (Swiftgram).
- Extras › Profile: Person's Messages in Groups, off by default. A profile opened from a group offers Messages in This Chat, a chat search by that sender; Messages in Common Groups searches the groups you share one at a time and stops on a flood wait with what it found (Regram, 64Gram).
- Extras › Message Saving: Save My Deleted Messages, off by default. Your own sent messages that you delete on this device are kept in Deleted Messages too, and still leave the chat; messages deleted elsewhere were already kept (Donutgram).
- Extras › Message Saving: Save Messages from Notifications, off by default, works with Save Deleted Messages. A deletion that reaches the notification extension while the app is closed is kept (from the stored message, or from its push if the message never arrived) instead of being removed, and the app adds it on its next launch or return (Donutgram).
- Extras › Message Saving › Deleted Messages: the saved deleted messages of all chats of the account, grouped by chat with count and size, with text search, swipe to delete a chat's copies and Delete All after a confirmation; a chat opens its View Deleted list (Donutgram).
- Extras › About BananaGram: Export Settings saves the Extras settings to a JSON file through the share sheet, and Import Settings reads one back after saying how many settings will change. API keys and device-bound values (local badges, the Enhanced Power Saving snapshot) are never in the file (Regram, Nekogram, exteraGram).
- Extras › About BananaGram: Check for Updates looks at the fork's GitHub Releases (pre-releases included unless turned off) and shows the newer build's notes, its page and the .ipa's SHA-256 from SHA256SUMS.txt. Check Automatically, off by default, does it at most once a day on launch (Regram).
- Reset Cache and Reset Message Database on Next Launch, in the app's page in iOS Settings and in Extras › About BananaGram, both off by default. The database reset reloads chats from Telegram and keeps you signed in; secret chats are lost (Swiftgram).
- Extras › Network › Connection Check: the time each Telegram data center (DC1–DC5) takes to answer an MTProto request, through the proxy if one is on, with Check Again (Regram, Octogram, Nekogram).
- Extras › Media: Enhanced Power Saving, off by default. Turns off autoplay, animated stickers and emoji, message effects, wallpaper motion, snow and glow, and puts each back as it was when turned off again (Donutgram).

### Removed — switches for what is always so
- Hide Ads, Hide Proxy Sponsor, Remove Tracking from Sent Links and Send Statistics to Telegram are no longer switches: ads and the proxy sponsor are always hidden, tracking parameters are always removed from sent links, and statistics are never sent. Values stored by older builds are ignored.
- The iOS Messages look tried in 4510 (unread dots, pinned grid, typing bubble, plain dates, Delivered/Read, springy scrolling, glass chat pills) is gone again; chats and the chat list look as in 4509.

### Fixed — readability
- Glass Bubbles: in a light theme the tint rises until the bubble's text reads at 4.5:1, so white text no longer sits on a pale blue bubble.
- At the largest text sizes the status line under a chat's name was cut off; the name and status stop growing past 19 pt, as navigation titles do in iOS.

### Added — from Donutgram (all off by default)
- Extras › Sending: Bypass sticker restrictions. Where stickers are banned but videos are allowed, a sticker goes out as a short silent video made on the device.
- Extras › Messages: Show hidden admin badges. An admin or owner with an invisible title gets the standard badge.
- Extras › Chat list: Hide empty reply drafts. A reply chosen without text no longer turns the row into "Draft".
- Extras › Privacy: Hide phone number in chat title.
- Extras › Profile: Don't autoplay profile music.
- Extras › Messages › Input panel: "Hide AI button" is now "Hide AI features" and also hides message summaries; Copy takes the original text.

### Changed — Apple HIG pass
- Extras › Messages and Profile keep the switches people change; the rest moved to "More Message Settings" and "More Profile Settings" (Messages: 46 → 20 switches, Profile: 32 → 14). Links, search and Settings search reach the new pages.
- Every Extras block ends with its footer; Voice and Round Videos is split into Recording round videos and Playback and sending. The longest footers are cut to 2–3 lines.
- BananaGram Cream: one's own messages have a banana-yellow bubble with a thin edge; they used to be the wallpaper's colour.
- Extras › Privacy and Messages › Display group related switches into one block; footers that only repeated a switch's title are gone. Long switch titles are shorter; English titles use title case. Tab bar rows read "Calls Tab" / "Contacts Tab".
- Protected Archive shows the fixed keep-archived policy as a row with its state instead of a disabled switch. BananaGram Protection keeps one short line under each switch.
- Network: the connection card opens the page again (it shared an id with a Voice page switch and fell to the end).
- Simulator QA also captures the main screens at the largest text size and with Increase Contrast.
- Privacy: a tap that waits for the privacy settings (Settings search, links, Privacy and Security rows while loading) shows a loading indicator, and after 15 s without an answer an alert, instead of doing nothing.

### Fixed
- Photos: no grey band at the bottom of a profile photo after sharing it to a chat (Donutgram).
- Attach › File: the app no longer stops responding when the Files picker is dropped by the system, e.g. with Face ID on for Files (Telegram 13.1.3).
- Calls: tgcalls from Telegram 13.1.3 (works with 13.0.0 and unchanged 8.0.0 clients, server SCTP timers, a pending-channel removal fix); the VLESS media patch follows it.
- 16 fixes from Telegram 13.1.3: voice messages record again after a pause, a slight swipe no longer navigates back or jumps the history, no custom emoji in notifications while locked, the slow mode "0:00" stays no longer, and more.
- Build: libxray and Bazel are fetched through the GitHub API when their release links fail (they answered 504 for hours on 2026-11-08).
- Privacy and Security: while loading, the Bio row no longer reads "Groups" and the invites row has its usual title.
- Extras › More Profile Settings: the custom number no longer runs into its "Number" label; "Accent Saturation" fits on one line.
- Protected Archive: the fixed archive policy reads "Stay in Archive — Always" instead of repeating "Always".
- Compact Chat List: the row is centred (it had an empty band under the text), the Archived Chats row is compact too, the unread badge sits on the line of text, and a draft or folder tags no longer spill onto the next row. Compact Message Preview alone gets the same one-line row. No "You:" in front of your own message in a one-to-one chat, and a group's draft shows in a compact row.
- Text fields in settings: a title passed without a colour (Deleted/Edited Message Mark, Number) was black on a dark theme; the title also no longer runs into the text.
- Appearance › themes: the selected theme has a checkmark, without a disclosure arrow on rows that open nothing.
- Title Case for the remaining Extras names (Messages and Composer, Calls and Audio, Tab Bar, Avatar Glow, …); "Use System Text Size" and "Wi-Fi" spelled correctly.

## [v13.1.2-4505]

### Fixed — Archive protection
- Every page of the Archive's settings closes when the Archive locks again, however it was opened; the hidden accounts list no longer stays on screen.
- With only Saved Messages locked, the hidden accounts list asks for the password: the Archive itself opens without it.
- Closing the Archive preview also closes the hidden accounts it opened. Archive settings have no "Open Archive" row, which pushed a second Archive.
- The Archive locks again as soon as it is left, and when its long-press preview closes. Before, one unlock left it open — row previews, search, re-entry and hidden accounts — until the app went to the background.
- Protected Archive is set up only from the Archive's own settings (its "…" menu), inside an unlocked Archive. Settings no longer has a row that opened it without a password.
- A correct password or Face ID no longer turns into a cancel when something interrupts the prompt (Control Center, AutoFill, a banner). A password prompt that UIKit failed to show no longer blocks every later one until a restart, and Face ID runs once at a time.
- Turning Face ID on trusts the current enrolment only after the password. Removing the password no longer undoes itself, and a changed password no longer accepts the old one.
- Saved Messages locked on its own is hidden and gated like the Archive: its row, profile and long-press preview. Hashtag search and groups in common no longer show locked chats.
- Ten quick taps on Chats no longer crash builds outside the App Store.

### Changed — interface
- Extras texts are in plain language. Messages and composer is split into Input and Sending and Message Actions, and Voice and Round Videos has its own page.
- Icons only on top-level rows, as in iOS Settings, and no decorative cards. Privacy and Security looks as it does upstream. BananaGram Protection has one name and one icon everywhere.
- Long titles wrap instead of running under switches; values on rows are short.
- A context menu over the keyboard dims the screen instead of turning it black.
- A chat preview over the keyboard (a long press in search) fades and springs in, and shrinks and fades when it closes, instead of popping in and vanishing.
- Chat list header: the title stays between the bar's buttons when stories are shown, no empty band between the stories and search, and the Archive row has no story ring.

### Fixed — stability audit
- Media picker dismissal stops its actual camera and disables the preview. Remove a stale upstream teardown branch for a legacy view that the picker no longer owns, which blocked compilation.
- The general video-message quality preset reads its default dimensions from the encoding profile; a stale reference to the removed export constant no longer blocks the app build.
- Malformed Punycode hostnames no longer overflow integer arithmetic or accept truncated encoded integers. ASCII prefixes are validated and encoded digits accept either letter case.
- Punycode counts Unicode scalars rather than graphemes, avoiding an infinite loop on CRLF input and preserving mixed ASCII/non-ASCII round trips.
- Reject invalid WebSocket datacenter identifiers without overflowing while normalizing their sign; invalid identifiers produce no gateway or front endpoints.
- When an active prefetch becomes a manual download, report its current user-initiated state instead of the stale value captured when it started.
- Compile the donor regression fixture with the CoreGraphics overlay on Apple platforms. Run the existing WebSocket transport test suites in release and client CI.

### Added — Telegram 13.1.2 and donor features
- Merge official Telegram 13.1.2 while retaining the fork's Archive and hidden-account restrictions in Siri.
- Extras → Media: optional 3–2–1 countdown before recording a round video; camera, flash and zoom remain available. Cancellation and backgrounding invalidate a pending start.
- The modern round-video camera can use an available ultra-wide lens, record at 60 FPS with 30 FPS fallback, focus by tapping, and record at up to 640×640 with higher video/audio bitrates. Enabling 60 FPS or maximum quality selects the modern camera; otherwise the previous camera choice is retained. 60 FPS disables simultaneous dual-camera capture. Camera settings apply on the next opening.
- Long high-quality round videos are exported within the round-video size limit. Export settings are stored with each video, so changing preferences does not change a queued export. Cloud round videos retain the small-part upload format.
- Extras → Network: optional parallel downloads with shared limits across media categories and a separate prefetch limit; an optional switch hides the proxy sponsor entry.
- Extras: drag signed-in accounts into order without switching the current account. Locked hidden accounts stay out of the list.
- Extras → Messages: hide the AI button or expanded-editor entry points. Extras → Profile: select a local badge, visible only in your own profile and Settings, with an explicit local-only description.
- Composer controls and own-profile appearance refresh when their preferences change. Existing live tab-bar, folder and compact-row settings are retained.

Sources: [Donutgram #123](https://github.com/kittenello/Donutgram/pull/123), [13.1.2 preparation #122](https://github.com/kittenello/Donutgram/pull/122), Swiftgram [#177](https://github.com/Swiftgram/Telegram-iOS/pull/177), [#212](https://github.com/Swiftgram/Telegram-iOS/pull/212), [#213](https://github.com/Swiftgram/Telegram-iOS/pull/213), [#214](https://github.com/Swiftgram/Telegram-iOS/pull/214), [#215](https://github.com/Swiftgram/Telegram-iOS/pull/215). The version merge comes from official upstream; feature integrations preserve this fork's privacy and recording policies.

### Fixed — Spotlight database stalls
- Resolve contact avatars on Spotlight's queue after the database privacy snapshot is read. Device logs showed this processing holding a Postbox transaction for seconds and delaying unrelated database work.
- Update the player build dependency `qs` to 6.16.2 to fix its denial-of-service advisory.

### Fixed — password recovery and hidden-account authorization
- Device-owner password recovery opens the replacement prompt and keeps the existing protection until the new password is confirmed and saved. Cancellation or storage failure leaves the Archive and hidden accounts protected.
- A replacement password immediately replaces the in-memory backup verifier too. Old biometric enrollment is cleared.
- Changing a hidden account's owner, or showing and hiding it again, revokes its earlier unlock.
- Regression coverage runs the actual password replacement flow, including rejected authentication, cancellation and storage retry. Release builds also run the Security tests.

### Fixed — search in an open Archive
- Search (chats, messages, recent peers, downloads, channels), @mentions, the share sheet, contacts and calls hid the chats of a password-protected Archive even while it was open, so searching inside an unlocked Archive found nothing. They now hide them only while the Archive of that account is locked; notifications, calls and Siri keep hiding them always.

### Added — BananaGram → Security
Built from how accounts are actually stolen (fake "votes" and "security checks" with a login QR, the login code typed into a site, a bot or a mini app, the number handed to a bot, phishing links, fake "Telegram support"). All protections are on by default:
- **Block QR code login**: the in-app Link Device scanner signs no other device in.
- **Never send the login code**: a message holding a code Telegram sent in the last 15 minutes (typed, spaced, dashed, or the code message forwarded) is held back with an explanation.
- **Never share my number**: Share My Number buttons of bots and chats and mini app phone requests are refused.
- **Warn in mini apps**: the first time each mini app opens it says never to enter a Telegram code, password or number there.
- **Confirm website links**: a website opened from a message shows its real address first.
- **Warn about fake support**: a chat with an unverified account named like Telegram staff ("Безопасность", "Support", "Поддержка") warns once.
- The screen also shows whether two-step verification is on and how many sessions are active, with a way to each.

### Added — what the Archive password locks
- Archive settings → "What the password locks": Archive and Saved Messages, each with its own switch (at least one stays on; both by default, as before). An item that is not locked behaves as stock: the Archive row stays listed and opens without a prompt, Saved Messages stays in Settings and search. Locking less needs the password.

### Removed
- Settings no longer offer Ask a Question, Telegram FAQ and Telegram Features (also gone from Settings search).

### Added — hidden accounts
- An account with an Archive password can hide other signed-in accounts (the second, the third, any number): Archive settings → "Hidden accounts" lists every other account with its own switch. A hidden account leaves the account list, the Settings tab switcher, double tap, quick actions, the share sheet, widgets and Spotlight, and its unread count no longer reaches the Settings badge.
- Settings × 10 on the owner account lists the accounts it hides (without unread counts or a chat preview); tapping one asks for the owner's Archive password and opens it. Opening the owner's Archive with its password opens them too. Notifications, links and shortcuts never open a locked hidden account.
- Going to the background (or Lock Now) hides them again; the app goes back to the owner from a hidden account it is showing, and the app switcher snapshot is covered.
- Pushes of a hidden account show nothing; incoming calls ring without the caller's name. Hiding an account removes its delivered notifications and the chats it suggested in the iOS share sheet and Siri; it suggests none while hidden.
- Showing an account again, or logging out a locked hidden account from the list, needs the owner's password. Removing the owner's Archive password or signing the owner out shows what it hid; a hidden account hides nobody itself.

### Fixed — September 27 audit
- Failed legacy Archive password migration preserves the only credential; successful migration updates the notification-protection flag before discarding the legacy hash.
- Archive password setup, rotation and removal no longer report success or change preference mirrors after a failed Keychain mutation. Password prompts release their action closures on dismissal.
- Rejected short download replies no longer publish a false resource size to the media cache.
- Multiline settings rows and fields respect asymmetric safe-area insets; actionable multiline rows expose a VoiceOver activation and a minimum 44-point row height.
- Saved-message history snapshots are read and sorted off the main queue; dates use the app locale, and records without available attachments no longer pretend to be buttons.
- Extras uses the same explicit app-language fallback as Archive, proxy and debug menus.

### Fixed — menu presentation
- VLESS links use a multiline editor; validation errors appear directly below the field with the theme's error color and an explicit error label, without truncating pasted credentials.
- Archive settings explain the fixed keep-archived policy and name both Archive and Saved Messages in the lock switch, with wrapping for narrow screens and large text.
- Archive dialogs follow Telegram's light/dark appearance, accent and keyboard theme instead of inheriting the device appearance. Archive copy uses the same language fallback as other fork menus.
- The phone-confirmation field title uses the current theme instead of hard-coded black. Multiline inputs initialize the accent cursor and update existing/typed text when the font size changes.

### Fixed — transport recovery and synchronization
- Failed TCP endpoints share monotonic cooldown and a single recovery probe across contexts; duplicate connects reuse the existing connection, and closed interfaces release read buffers.
- WEB resume requests coalesce per carrier. Stale callbacks cannot restart disabled/replaced profiles; duplicate failures count once and short-lived sessions retain backoff history.
- Foreground events join an existing WEB bootstrap and respect its cooldown instead of superseding it; queued obsolete starts exit before opening a new session.
- WEB elapsed-time checks use a continuous monotonic clock, including device sleep, for background dwell, session health and cooldown.
- Removed the global WebSocket fallback cancellation and the mid-transaction state replay timeout. State replay finishes atomically instead of committing a prefix and resetting synchronization.
- Stale PTS snapshots retry difference synchronization without a full account reset. WebSocket dial requests are one-shot across fallback gaps and use a monotonic fallback clock.
- Fetch completion is logged once at queue removal, with location and episode, rather than again in the result observer. TCP attempts have IDs for correlation and log the effective connection deadline.
- Download EOF handling accepts empty boundary responses and out-of-order partial responses, without treating requested ranges as received bytes.
- Memory-pressure cache trimming retains contexts owned by open peer views.
- Recovery tests exercise production EOF handling, endpoint health, WEB manager lifecycle and the Network.framework interface against a loopback echo server.

### Fixed — managed proxy observation and customization
- Proxy status initialization now defers callbacks until the row context exists, preventing lost results and permanently checking rows. Connection previews validate the effective managed route instead of the external VLESS hostname or any previous online state.
- Unsupported-message refresh failures permit retry after 30 seconds instead of suppressing refresh for ten hours; malformed quick-reply requests no longer leave never-completing subscriptions. Successful refreshes retain their normal cache interval.
- Listing or inspecting saved WEB/VLESS proxies no longer reconfigures the process-wide active tunnel. Status checks observe readiness changes, cancel stale probes, and leave inactive managed profiles untested instead of falsely declaring them unavailable.
- VLESS and WEB endpoints are resolved atomically for the requested profile; VLESS readiness applies the same whitespace normalization as startup.
- Bubble radius settings now affect actual rendering and previews. The slider supports the stored default radius, adjacent-corner controls are visible, and preview toolbar presentation data updates with the preview.

### Fixed — MTProto connection lifecycle
- Corrected authenticated envelope padding validation to exclude the 32-byte header, validate signed body lengths before subtraction, and accept the full specified padding range. Incoming parsing now consumes exactly the declared body and records its size instead of copying the remaining packet and padding in 128-byte chunks.
- Request scheduling and timeout tracking index dependency identities once per pass, replacing quadratic scans with lazy linear indexing while preserving pointer identity and delayed-request semantics.
- Timer callbacks can safely rearm themselves; repeated starts cancel the previous timer and ignore stale events.
- Offline/stopped transports stop retrying, pending retries are cancelled, and returning online reconnects even after the old socket was cleared. Retry throttling uses monotonic time.
- DNS, TCP and SOCKS/FakeTLS setup share a 30-second deadline; closing a connection cancels DNS subscriptions and timers and rejects late callbacks/restarts.
- SOCKS credentials and MTProxy secrets are omitted from connection logs.
- Native regression tests cover timer rearming, replacement deadlines, disabled retries and retry rate limiting.

### Fixed — release hardening, VLESS and media playback
- Unavailable managed proxies install a closed local route in the shared MTContext, covering download workers as well as the paused main connection, including cold starts.
- Locking Saved Messages leaves the account's public profile, profile editing, gifts and story albums accessible from Settings search.
- Proxy bootstrap resumes MTProto only after the new route has been queued to its listeners, avoiding a resume on the previous route.
- Legacy Archive credentials survive unrelated settings writes until Keychain migration succeeds; notification redaction applies before migration. Locking also clears already-delivered Saved Messages notifications.
- Reader mode removes mixed-case and control-character-obfuscated JavaScript links. Build tools atomically create temporary files; signing keys are removed even when certificate repository loading fails.
- Fixed libxray API v3 decoding: successful replies contain a JSON object in `data` and an empty `error` string. The previous adapter rejected successful calls, preventing the embedded runtime from starting.
- Protected Saved Messages now shares Archive's ten-tap reveal and password/biometric gate; entries in Settings, chat lists, search, sharing, widgets and Spotlight are hidden while protected as appropriate to each surface.
- Archive cleanup removes the actual protected controller instead of blindly popping the top screen, clears its privacy cover after cleanup, isolates authentication across account switches, rejects late unlock callbacks after relock and retains legacy hashes if Keychain migration has not succeeded.
- VLESS profile switching and cancellation now serialize Xray operations and invalidate stale starts; runtime failures retry with bounded backoff and keep MTProto paused until the selected tunnel is ready.
- Proxy editor rows now have ordered identifiers; VLESS shows validation errors and profile details, preserves drafts when changing type, and rejects invalid ports. Proxy descriptions no longer promise protection for unrelated web connections.
- MTProto TL reader rejects truncated lengths/padding, invalid markers and invalid UTF-8, and handles negative lengths/allocation failures safely.
- HLS bridge fixes empty responses, case-insensitive headers, stale responses after abort, repeated playback timers and media-source listeners. Native range requests validate bounds before slicing files.
- All five pending Dependabot branches merged; additional player development dependencies updated to clear the npm audit, and the shipped production bundle rebuilt.
- Release tags target the actual build commit; release builds run accessibility, MTProto, VLESS and player regression checks before compiling the IPA. Symbolication inputs no longer interpolate shell code.
- Validation scope: automated checks and source review. Full device UI/theme, real VLESS server and call-routing acceptance tests remain necessary; this release does not certify every screen or third-party library as defect-free.

## [v13.1.1-4373]

Stable release on official Telegram 13.1.1. Since v13.0-4293.

### New
- **Send as round video** from the gallery: a picked video opens on the round-video screen (crop, trim, preview), exported as a square SDR clip; the wait can be cancelled and a failure is shown.
- Ported from Donutgram: approximate last seen, anonymous sticker sending, media copying (photo and video frame to the clipboard), TikTok link fallback, service message filter and confirmations, round-video sound through headphones (all optional switches in Extras).
- Ported from Regram: chat and folder options (optional switches in Extras).
- A share link (`tg://msg_url`, `t.me/share`) asks before its prefilled message opens, showing the text, link and recipient.
- Suspicious senders (the report/block panel): links, buttons and emoji status are hidden, and nothing is marked read until the chat is accepted.
- Logs menu: Save Archive again.

### Fixed
- Crash opening a profile from a chat whose header shows more lines than the profile (the profile expansion animation).
- The profile expansion animation is off by default (Extras); names in Settings and profiles are no longer cut short, and Extras switch titles wrap instead of ending in an ellipsis.
- Round-video recording: the keyboard and zoom dial no longer overlap; the zoom dial stays touchable on iOS 26 and 27.
- iPhone Duo: the chat list search field, story camera and editor, modal status bar and column transitions.
- QuickTime movies pasted from Photos are accepted.

### Faster
- Opening a chat no longer rebuilds the installed sticker and emoji packs each time (~120 ms per chat).
- With the tab bar hidden, opening Settings no longer reloads notification exceptions, privacy, archived packs, two-step settings and sessions each time.
- The wallet stops re-asking the server about a wallet it refuses (was ~25 requests an hour).
- The network transport is rebuilt only when the preferred interface changes, not when a tunnel or AWDL comes and goes; cached data is trimmed in the background.

### Internal
- Extras settings rows are generic (one toggle and one footer row); fork lists (bookmarks, anonymous sticker sets) share one cached, locked store; one language check for all fork strings.
- CI builds on Xcode 27.

## [v12.9.2-4039-pre]

### Fixed — VLESS: современные ссылки Xray не вставлялись
- **XHTTP-транспорт (`type=xhttp`)**: парсер принимал только tcp/ws/grpc/httpupgrade — ссылки с XHTTP (включая легаси-алиас `splithttp`) отвергались как unsupportedTransport. Теперь: `xhttpSettings` с path/host/mode (auto/packet-up/stream-up/stream-one).
- **Post-quantum encryption (`encryption=mlkem768x25519plus.native.0rtt.<ключ>`)**: парсер требовал строго `none`. Теперь ключ-выражение валидируется по формату ядра (KEM/реализация/RTT-тройка + base64url) и передаётся в outbound user settings как есть; криптопроверку делает сам Xray при старте.
- **`extra=<JSON>`**: параметры XHTTP-экстры (xmux, xPaddingBytes/Header/Key/Method/Placement, uplinkHTTPMethod и т.д.) не были в allowlist. Ссылки кодируют JSON дважды — принимаются обе формы (одинарная/двойная кодировка), объект валидируется, каноникализируется, лимит 4 КБ; кладётся в `xhttpSettings.extra`, ядро само вмерживает (top-level path/host/mode приоритетнее).
- **`allowInsecure=0/1`**: не было в allowlist → все ссылки современных клиентов (всегда егонесут) отвергались. Принимается 0/1/true/false; при true ставится в tls/reality settings.
- **Лимит длины ссылки**: 4096 → 8192 (ключ mlkem768x25519plus один ~1.6 КБ, ссылка целиком ~3.2 КБ).
- Строгость сохранена: extra/mode по-прежнему отвергаются на чужих транспортах, невалидные mode/extra/allowInsecure дают понятные ошибки (invalidExtra/invalidAllowInsecure).
- Проверено по исходникам Xray-core (vless.go, transport_method.go): формат mlkem-шифрования, поля SplitHTTPConfig, merge-семантика extra. Поля `downFrame`/`scStreamDownServerSecs` ядро молча игнорирует (unknown fields) — безопасный passthrough.

## [v12.9.2-4038-pre]

### Fixed
- **Сборка Slice 3:** `AccountContext` не имеет `callManager` (он на `sharedContext`) — обращение в PresentationGroupCall чинится на `accountContext.sharedContext.callManager?.resolvedCallProxyServer()` (ошибка всплыла только в 4037: раны 4034–4036 отменялись до компиляции).

## [v12.9.2-4037-pre]

### Fixed — кросс-форк пакет 3
- **Nicegram #139 (Google DoH в MTDNS):** хостнеймы SOCKS-/MTT-прокси больше НЕ резолвятся через Google DoH (`https://google.com/resolve`) — всегда системный резолвер. Убирает утечку имени прокси-сервера в Google и 10-секундный ста́лл в регионах, где google.com душится (DoH висел до таймаута, потом fallback). Проверено: в форке Google DoH использовался только на этих двух сайтах — теперь его в приложении нет вообще.
- **Upstream #740 (сохранение контакта):** в телефонную книгу писалась битая ссылка `https://t.me/@id<peerId>` (не работает как deep-link). Теперь пишется `https://t.me/<username>`; у пира без юзернейма строка Telegram-URL не пишется вовсе (вместо битой). Легаси-записи `@id<peerId>` по-прежнему парсятся обратно в пира.
- **Upstream #2070 (Storage Usage):** при очистке кэша size-label не скрывался и накладывался на галочку — теперь `isHidden` вместе с alpha (коммит 67433ab).
- **Upstream #1430 (Mini App клавиатура, частично):** убран teardown keyboard-обсерверов в `didMoveToSuperview` WebAppWebView. Математику скролла к активному элементу НЕ переносил: у форка другая конвенция фрейма (к моменту JS-колбэка фрейм уже уменьшен на клавиатуру — фикс #2235), вычитание inputHeight по апстрим-рецепту дало бы двойной учёт клавиатуры.

### Проанализировано и не перенесено
- **Upstream #735 (IPv6 SOCKS AddrType):** уже в форке (inet_aton/IPv6/Domain → AddrType 1/4/3), причём с клампом длины домена в 255 байт.
- **TelegramSwift #1425 (guard noteHeightOfRow):** macOS/TGUIKit-специфика; на iOS идея уже применена фиксом #2124 (bounds-проверки индексов в ListView).
- **TelegramSwift #1416 (fallback unsupported media):** на iOS уже есть — `updateUnsupportedMediaForMessageIds` в ChatHistoryListNode; не хватало только macOS-форку.

## [v12.9.2-4036-pre]

### Fixed — порт upstream-PR, пакет 2
- **#2304 (звонки из Phone Recents):** звонок, начатый из вкладки «Недавние» системного приложения Phone, открывал чат, но сам звонок не стартовал — handle активности (`TGCA<peerId>`) не распознавался. Теперь маппится напрямую на peer и запускается.
- **#2297 (мыльные стикеры в fullscreen/peek):** увеличенные просмотрщики (наборы стикеров, peek) больше не блюрят ожидающий thumbnail — `blurThumbnail: false` + острый апскейл превью; peek кастомных emoji 120pt → 180pt (cap по размеру экрана).
- **#2217 (SIGSEGV DrawingContext):** guard на нулевой `imageBuffer.mutableBytes` при неудачном malloc (сверхразмерный drawingSize) — вместо segfault в memset init теперь честно фейлится.

### Skipped
- **#2315 (infinite GIF reader loop):** уже в форке — портирован ранее вместе с фиксом #2246 (zero-frame EOF → decode failure вместо вечного reopen-loop).

## [v12.9.2-4035-pre]

### Fixed — порт upstream-PR, пакет 1 (стабильность + memory safety)
- **#2220 + #2221 (крэши DCTAnimationCache):** `DecompressedData` кэшировал указатель из `withUnsafeBytes` после выхода из замыкания — dangling-pointer чтение, коррумпирующее кучу (SIGABRT в libsystem_malloc). Указатель теперь перевыводится на каждый `read()` со счётчиком consumed-байт; убран двойной dealloc `stream` в failure-пути init (ARC вызывает deinit и у failed-init экземпляра).
- **#2218 (крэш-луп локализаций):** бинарный декодер localization-записей делал raw memcpy без bounds-check — повреждённая/обрезанная запись (в т.ч. серверный push) роняла приложение и лупила на каждом перезапуске. Все length-prefixed чтения теперь bounds-checked, негативный count отвергается.
- **#2223 (hang Share Extension):** без залогиненного аккаунта `combineLatest([])` + `.never()` держали extension в вечном ожидании. Теперь оба пути завершаются `.fail(.unauthorized)` → показывается корректный экран авторизации.
- **#2212 (панель закреплённого + managing-bot):** бот-панель вытесняла панель закреплённого сообщения — теперь показываются обе (pinned сверху).
- **#2291 (мыльные крупные emoji):** размер одиночного emoji приведён к растровым ступеням Apple Color Emoji (48/40/32/28/24/20/16) + TextNode держится на screen scale — на Retina 2x/3x нет апскейла размытых глифов.
- **#2203 (галерея):** haptic-отклик при пересечении границ сообщений/альбомов при свайпе в галерее.
- **#2227:** CASVA добавлен в список «Open location in».
- **#2330 (Rich Text):** заголовок «Show more» теперь тоже масштабируется с Text Size (остальная типографика Rich-сообщений в форке уже скейлилась).

### Added
- **#2289 (startapp + start):** ссылка может нести `start` вместе со `startapp` — Mini App сохраняет приоритет, но payload `start` больше не теряется: при отмене confirm-алерта запуска он остаётся на кнопке Start чата; при недоступности Mini App — сразу открывается bot-start с этим payload. Реферальные payload (`_tgr_`) игнорируются.

## [v12.9.2-4034-pre]

### Added
- **Групповые звонки через прокси (Slice 3, закрытие утечки IP).** Медиа групповых звонков (и скринкаста in-process) теперь идёт через тот же managed SOCKS5-мост, что и звонки 1-на-1: `GroupInstanceDescriptor.proxy` прокидывается из активного прокси (VLESS → loopback-мост Xray; WEB → sidecar-мост; SOCKS5-loopback), настройка «Use for calls» уважается. В managed-режиме tgcalls глушит прямые P2P/STUN/relay-кандидаты и фильтрует адреса до публичных — групповой звонок физически не может обойти туннель. Оставшийся прямой путь — скринкаст через BroadcastUploadExtension (отдельный процесс, IPC-вариант).

### Fixed
- **Upstream #2323** (Rich-таблицы): `<caption>` создавал мёртвую зону внизу таблицы высотой с сам caption — хит-тест ячеек (`findTextItem`/`findAnchorFrame`/`collectSelectableTextItems`) не учитывал `gridOffsetY` (сдвиг сетки на высоту заголовка, который рендерер применяет). Тапы по нижним строкам не доходили до ссылок; теперь координаты совпадают с отрисовкой.
- **Upstream #2337** (загрузка фото): HEIF 10-bit 4:2:2 с профессиональных камер (Sony FX3) зависал на 0% навсегда — при отказе декодирования PHImageManager фетч молча не завершался. Теперь: fallback на оригинальные байты ассета (PHAssetResource) с декодом через ImageIO/CI (10-bit рендерится в 8-bit RGBA), а при полном провале — видимая ошибка вместо вечного спиннера; resize тоже получил fallback на неотмасштабированное изображение.

## [v12.9.2-4033-pre]

### Added
- **Описания всех типов прокси во всех местах UI.** В меню добавления (Add Proxy) под каждой опцией — краткая строка (SOCKS5 / MTProto / VLESS / Web); в редакторе под выбранным типом — полное описание; в карточке предпросмотра (инфо-иконка) — описание типа сверху таблицы. RU/EN через `ForkProxyDescriptionStrings`.

### Changed
- **Детали протокола VLESS в карточке предпросмотра**: security (TLS/Reality), transport (TCP/WebSocket/gRPC/HTTP-Upgrade) и flow (Vision) парсятся локально из ссылки и показываются строкой «VLESS».
- **`vless://` в буфере обмена распознаётся при открытии редактора прокси** — форма заполняется одним тапом (как с https://-ссылками Web-прокси).

## [v12.9.2-4032-pre]

### Added
- **VLESS как тип прокси в настройках (Settings → Data and Storage → Proxy → Add Proxy → VLESS).** Вставляешь `vless://`-ссылку — весь трафик приложения идёт через встроенный Xray-туннель (XTLS/libxray, REALITY/TLS, vision-flow, ws/grpc/httpupgrade), поднимающий аутентифицированный локальный SOCKS5-мост. Звонки (1-на-1) идут через него в managed-режиме — без P2P/STN-утечек; при ненастроенном туннеле сеть не падает в прямой обход, а ждёт готовности моста (та же bootstrap-семантика, что у WEB-прокси). Поддержаны: список прокси, QR-шеринг ссылки, статус-проверка, поиск по настройкам, «Use for calls».

## [v12.9.2-4021-pre]

### Added
- **Calls through an on-device proxy bridge (managed SOCKS5 media routing).** Call media can now flow exclusively through an authenticated SOCKS5 server on 127.0.0.1 — the shape exposed by an on-device VLESS client — using authenticated SOCKS5 UDP/TCP transports in tgcalls, with direct P2P/STUN candidates suppressed so call traffic cannot leak around the proxy. Remote SOCKS5 proxies keep the previous TCP-only behavior. Includes call-setup reliability fixes from the same branch (simultaneous-offer glare handling, connection replay-filter hardening, SCTP undefined-behavior fixes) and anti-SSRF validation for managed relays. Add the local proxy in Settings → Data and Storage → Proxy (host 127.0.0.1, username and password set) with "Use for calls" enabled.
- **Embedded VLESS support, part 1: the TelegramVLESS core package** (pure Swift): a strict `vless://` profile parser (tcp/websocket/grpc/httpupgrade transports; none/TLS/REALITY security; xtls-rprx-vision flow; uTLS fingerprints, ALPN, SNI, REALITY public key/short id/spiderX), Xray configuration assembly with authenticated loopback SOCKS5+HTTP inbounds, a runtime lifecycle manager, and a libxray adapter. The libxray binary (XTLS/libxray v26.9.9, checksum-pinned) is fetched by CI. App-side wiring (settings UI, proxy-state integration, kill switch) lands next.

## [v12.9.2-4020-pre]

### Fixed
- **Video messages: recording stuck on an infinite loading state.** A wedged capture session never emitted the preview-ready signal the hold-to-record button waits for, so the button spun forever and recording never started — only restarting the phone helped (upstream issue #1772). Camera readiness now has a 10s timeout: the capture session is torn down and recreated (bounded at 2 resets per screen), and a timed-out recording attempt fails cleanly instead of spinning.
- **Video messages: silent audio track after a phone call.** When a call ended, the capture session resumed video but the app's audio session was never reactivated, so the rest of the recording had a live video track and a permanently silent audio track (upstream issue #2113). The audio session is now reactivated on interruption-end while recording, and an audio watchdog fails the recording (instead of saving a mute tail) if audio samples stop arriving for more than 4 seconds while video keeps flowing.
- **Video messages: recorded with the wrong microphone.** Round video recording did not opt into the video audio-session configuration, so on devices with multiple microphones it kept the automatically selected (often the quiet earpiece-adjacent) input, while voice messages used the bottom mic (upstream issue #1195). Video notes now use the video-recording session mode with the bottom microphone preference.
- **Camera: freeze on rapid front/back switching.** Each switch is a full blocking session cycle (stop → reconfigure → start); rapid toggles queued N full cycles and froze the preview for seconds (upstream issue #1396). Switches are now coalesced into at most one pending switch with the last requested target.
- **Privacy: full APNs device token written to the app log.** Registrations are now logged as a fingerprint (length + first/last bytes) — enough to correlate entries, without exposing the installation identifier to anyone who can read the logs.
- **Media downloads: `WEBFILE_NOT_AVAILABLE` permanently poisoned web-referenced media (inline GIFs).** The multipart fetcher completed the resource with a size of 0, which MediaBox persisted as a "fully downloaded 0-byte file" — the GIF tile then stayed blank forever, surviving restarts, since nothing would ever fetch it again (upstream issue #2244). The fetch now keeps the resource retryable: `WEBFILE_NOT_AVAILABLE` retries with exponential backoff (1–16s, 5 attempts) and then fails the fetch, which re-fetches when the consumer re-subscribes. Defensive guard added in both MediaBox file contexts: a reported size of 0 is no longer accepted as evidence of a completed resource.
- **Saved GIFs: infinite software-decode loop, 100% CPU until force quit.** A GIF whose stream reaches EOF without producing a single decodable frame (e.g. H.264 in a pixel format the software decoder can't handle) made `BatchVideoRenderingContext` reopen the FFmpeg reader forever in a synchronous loop. A reader that produced no frames is now treated as a decoding failure — the animation stops and shows a placeholder instead of spinning (upstream issue #2246; same fix as upstream PR #2315).
- **Chat list: tapping one chat could open a different chat.** ListView dispatched selection by resolving the touch through item nodes' MODEL frames; after an interrupted or uncommitted layout animation (fast folder switching) the model frame could disagree with the row actually displayed under the finger, opening an unrelated chat (upstream issue #2124). The selection (and secondary action) is now cross-checked against UIKit's presentation-based hit-testing, and cancelled on mismatch — a dropped tap instead of a wrong chat. Also bounds-checks the item index against the live items array.
- **Siri extension crash (EXC_BREAKPOINT via Postbox).** The device encryption parameters file (`.tempkey` in the app group) was written non-atomically; an extension reading it mid-write saw a wrong-length file, generated a NEW random key and wrote it back — permanently diverging from the key the database is encrypted with, trapping every later Postbox open in the extension (upstream issue #2308). The key file is now written atomically (temp + rename), and the Siri extension no longer force-unwraps the key/salt constructors.
- **Mini Apps: WebView collapsing to 1px after opening the keyboard.** A keyboard transition can transiently report an input height larger than the space below the navigation bar; the degenerate frame was clamped to `max(1.0, …)` and height 1 was published to the Mini App as a STABLE viewport, after which the page stopped accepting touches (upstream issue #2235). Keyboard insets are now bounded so the web view keeps a minimum usable height, and intermediate (still-changing) geometry is no longer reported as a stable viewport.
- **Mini Apps: `requestFullscreen()` silently ignored.** A fullscreen request that could not be handled was dropped without any event, leaving bots hanging on the `fullscreenChanged`/`fullscreenFailed` contract (upstream issue #2241). The unhandleable path now responds with `fullscreen_failed` / `UNSUPPORTED`.
- **Story publishing: settings unreachable on small screens.** The share/privacy screen disables scrolling for stories in favor of the dismiss pan gesture; on iPhone SE with a full set of options the bottom rows were permanently cut off (upstream issue #2329). The screen now becomes scrollable whenever the content actually overflows the available height.
- **Networking: `EXC_BREAKPOINT` crash "BUG IN CLIENT OF LIBPLATFORM: Trying to recursively lock an os_unfair_lock" in `CFSocketInvalidate`** during mass socket teardown on a network path change (100% repro: VPN with a tun interface + airplane mode — the path stays satisfied, half-open connects to DCs pile up and all time out together; upstream issue TelegramMessenger/Telegram-iOS#2306, independently confirmed on the official build). The vendored GCDAsyncSocket creates a CFStream pair over every socket and tore them down one stream at a time — close, release, close, release. Releasing the first stream before closing the second could destroy the pair's shared CFNetwork `SocketStream` core inside `CFSocketInvalidate`, which holds the process-wide `__CFAllSocketsLock`; the core's destructor then invalidated the remaining schedulables on the same thread, re-entering `CFSocketInvalidate` and aborting. Both streams are now closed while both references are still alive and released only afterwards, so the core is always destroyed outside any CF lock, from our own `CFRelease`. (The fork's own transports — `NWConnection`-based — never used CFStream and were not affected.)
- **App Lock: eternal "Try again in 1 minute" after reboot.** After 6+ failed passcode attempts, a reboot made the cooldown permanent — the persisted `bootTimestamp` could never match the new session's, so even the correct passcode was rejected forever (the gate survives restart and offload because the counter is persisted). Policy now: a boot-session change expires the wait; the failure count itself persists, so the next wrong attempt immediately re-arms the full interval.
- **App Lock: fail-closed extension reads of `lockState.json`.** The notification service, Siri and the widget each parsed the lock state with `try?` chains in which a corrupt or unreadable file fell through to the *unlocked* branch — private message content could surface through notifications and Siri while the app was locked. A single fail-closed helper (`isAppLockedFailClosed`) now defines the rule for all 15 call sites: no file at all = no passcode = unlocked; file present but unparseable = locked. Main-app writes were already atomic (`.atomic`); this covers corruption from other sources.

## [v12.9.2-4015-pre]

### Fixed
- **WEB proxy crash on carrier drops (lock inversion):** `activeSocksBridgeEndpoint` held the manager lock while calling a `queue.sync` method on the sidecar — whose failure handler takes that same lock from the sidecar's own queue. A call being resolved on main at the moment the carrier died deadlocked both threads into a watchdog kill. The getter now snapshots under the lock and leaves it before touching the sidecar, the same discipline `sendKeepalivePing` already followed.
||||||| 2129d62a6c
- **Accent-saturation static made atomic:** `PeerNameColors.saturationPercent` (written on the main queue when Extras change, read while colors are constructed during background text layout) was a plain static var — a formal data race, benign only because aligned Int32 loads don't tear. It now uses the same `Atomic` discipline as the fork's other cross-queue statics.
- **Hide Mention/Pinned notifications never reached the NSE:** the settings bridge wrote the flags into the `group.<app bundle id>` App Group suite, but the extension's candidate list only contained `group.<full NSE bundle id>` (the NSE derives its app group by stripping the `.NotificationService` suffix, the bridge didn't), so the Notification Service always read `false` and mention/pinned pushes were never suppressed on the push path. The bridge now derives the same stripped base bundle id, so both processes land on the same suite. (Delivery still requires a working App Group container — i.e. an entitled build; a bare sideload degrades as documented in docs/network-audit.md F-2.)
- **Ghost "Read on Interact": the online blink never fired.** The interact-override window only un-suppressed online reporting — nothing poked the presence manager while the app stayed foreground, so the "briefly show online after sending" half of the feature was a silent no-op (read receipts worked; presence didn't), and a presence update landing inside the window lingered online until the 30s timer. Presence is now re-asserted when the window opens and once more just after it closes, keeping the blink at the designed 1.5s.
- **Message-saving export feedback:** exporting did nothing visible when the bundle could not be created (the row looked dead), and the "Exported N records" string existed in both localization tables but was never wired. Export now alerts on failure and reports the exported record count after the share sheet closes.
- **Profile diagnostic rows (id / dc / registered):** tapping these fork rows triggered a full immediate re-layout of the profile screen (the visible "row changes on tap") instead of opening the standard value window. Tap now opens the same copy-value context menu that long-press did; the meaningless `requestLayout` tap side effect (copied from the expandable bio/link rows, where it serves header expansion) was removed, and `PeerInfoScreenLabeledValueItem.requestLayout` gained a no-op default so rows without expansion behavior don't need to fake one. Rows also became proper accessibility buttons (activate action = open value menu).
- **Chat keyboard return key:** "Send with return key" is now applied to the keyboard whenever editing begins, not only when the input node is created — a mid-session toggle no longer leaves a "return" key that sends or a "send" key that inserts a newline.

## [v12.9.2-4014]

### Security
- **Passcode at rest:** the app-lock passcode is now stored as a PBKDF2-HMAC-SHA256 digest (100k iterations, random 16-byte salt — the same scheme as the Archive password) instead of plaintext in postbox metadata. Legacy plaintext values still unlock and are transparently upgraded to the hashed form on the first successful entry; verification of hashed values is constant-time. The unused `lockId` property, which embedded the raw passcode, was removed. New passcodes are never stored in plaintext.
- **WEB proxy audit fixes (docs/network-audit.md):** backup-IP DoH discovery no longer arms while a WEB secret is active (F-3 — it only leaked "uses Telegram" to the DoH resolver and was never dialed through the tunnel; SOCKS5 is deliberately not gated). The WEB-proxy settings screen now discloses that calls depend on relay support (F-1a).
- **WEB proxy calls bridge (F-1b, client half):** the carrier parses WELCOME capability flags (bit 0 = arbitrary stream targets) and the sidecar then runs a loopback-only SOCKS5 listener — RFC 1929 auth with per-start random credentials, since iOS loopback is not app-isolated — mapping each SOCKS CONNECT to one carrier stream. Calls resolve a WEB proxy to this bridge at call-creation time (`PresentationCallManager.resolvedCallProxyServer()`), or stay direct when the relay lacks the capability, which is every current relay: the feature is inert until a relay implements `docs/webproxy-socks-bridge.md` (which now also carries the operator rollout guide).

### Fixed
- **UI consistency audit (docs/ui-audit.md):** the WEB calls note now reflects the bridge ("calls go through only if the relay supports call tunneling"); "Use for calls" is visible and controllable with a WEB proxy active (was silently applied with its stored default); uk/be app languages no longer get mixed RU/EN fork strings (table lookups follow the same rule as the ternary strings); the WEB catalog sheet got a title; the saved-messages feature is spelled from one string source; the "Auto" proxy summary value comes from one place; "WEB" is findable in settings search; dead `usePasteboardInfo`/`catalogPick` and a verbatim-duplicated status branch removed.
- **Visual bug hunt (docs/ui-audit.md §4):** layout-affecting Extras toggles (compact chat list/preview, folder-tab font, timestamp seconds, sticker size, wide channel posts, reactions bar, deleted/edited marks) now apply live — the chat list re-lays out via a new `refreshForkItemLayouts()`/folders-subscription path, and open chats re-emit history through the fork's settings fingerprint, instead of leaving a half-old half-new UI until restart. Restored a missing `!` in `ChatListNodeState ==` that made every state comparison report a change (constant needless list re-layout churn on typing ticks). Localized the profile "registered" diagnostic label (was English-only).

### Changed
- Removed the dead vendored OpenSSL 1.1.1d tarball (`submodules/openssl`) — not referenced by any build target (TDLib builds against BoringSSL); the 1.1.1 series has been EOL since September 2023.
- `Tests/AllTests` now aggregates the three existing unit-test suites instead of a dangling `TgCallsTests` label, so the default `Make.py test` build no longer fails.

## [v12.9.2-4013]

### Fixed
- **Archive lock:** Face ID resign no longer skips a real Home-background relock; suppress only applies while still foreground. Dual willRelock/didBecomeActive callbacks collapsed to session handlers refreshed on every bind (no stale account after switch). Dismiss waits for full archived peer-id set instead of first applying empty (App Switcher leak). Biometric suppress counter always cleared on auth completion.

## [v12.9.2-3950-pre]

### Changed
- **Adversarial hardening:** Archive password uses PBKDF2-HMAC-SHA256 (100k iterations, random 16-byte salt; old SHA-256 hashes still unlock and upgrade); VoIP `useForCalls` defaults on for new installs (existing stored prefs unchanged); passcode setup is 6-digit or alphanumeric only (no 4-digit).

### Fixed
- **Archive lock:** opening Archive no longer pops itself after Face ID/Touch ID — become-active privacy restore only dismisses when the session is still locked, and biometric unlock suppresses background relock so resign-active from the system prompt cannot clear reveal mid-unlock.
- **Archive lock:** App Switcher cover, leave-chat relock, Spotlight/share/mentions/widgets/search name leaks, Peer Info central gate.
- **Adversarial privacy:** Instant Passcode covers/locks on resign-active (Control Center / App Switcher); keyboard hidden under cover; instant cover remove; Archive dismiss sync before uncover; App Lock NSE redacts title+body; secret screenshots default off; Ghost Don't Read gates mentions/live-location/notification-reply/channel-view-increment; master Ghost includes Don't Read Stories; Read on Interact default off; MessageSaving/session Keychain backup/bypass-download default off; session backup wipe on disable.
- **Streamer Mode:** hide own phone number and username in profiles and the Settings header; widgets show locked/empty content while App Lock is active.
- **WEB proxy cold start:** hold MtProto and skip explicit backup-IP discovery while the sidecar has no loopback yet, so the first resume cannot dial Telegram DCs on the real IP.

## [v12.9.2-3949-pre]

### Fixed
- **Forward first-try:** hydrate sources via `getMessagesLoadIfNecessary` before picker (Chat + PeerInfo); pass Message objects from context menu instead of re-fetching ids; AyuForward covers 1:1 CachedUserData copy-protection; rebuild `MessageReference` from Postbox peer when snapshot lacks accessHash; use `apiInputPeer(_:sourceMessageId:)` for forward source; skip empty AyuForward instead of falling through to rejected vanilla forward; reupload webpage image/file embeds.

### Changed
- **AyuGram Android parity (Extras):** Ghost Mode master switch (4 flags incl. Go Offline); Read on Interact default ON + reacts; Schedule ↔ Read on Interact exclusive; full Ghost Schedule requires go-offline; Don't Read suppresses voice/video `readMessageContents`; Bypass unlocks save of protected chat media (not only stories); Local Premium unlocks chat-list View Anonymously; Hide Ads is a real toggle; View Deleted localized.

## [v12.9.2-3948-pre]

### Fixed
- **CI compile:** FakeTLS fragment delay uses `dispatch_after` on `tcpQueue.nativeQueue` — `MTQueue` has no `dispatchAfter:block:`.

## [v12.9.2-3947-pre]

### Fixed
- **CI compile:** `WebProxyCatalogEntry` is `Decodable` only (CodingKeys `secret` alias broke Encodable synthesis); add missing `shouldSkipCarrierRebuildDueToRecentActivity` helper.

## [v12.9.2-3946-pre]

### Added
- **FakeTLS TCP fragmentation:** ClientHello split into 5-byte TLS record header + body (30 ms delay) — DPI boxes waiting for a complete record no longer see SNI/ECH in the first segment.
- **MTProxy mirrors:** jsDelivr + gitmirror CDN fallbacks before GitHub; DoH TXT resolver (Google/Cloudflare/Mozilla) for proxy lists; hardcoded seed placeholder.
- **WS front / CF Worker support:** `WebSocketFrontTemplate`, `WebSocketEndpointPlanConfig`, `WebSocketEndpointPlanner.candidates(config:)` — planner now accepts operator-provided CF Worker front hostnames; HTTP `Host` header and TLS SNI use the front's own domain while cert validation stays on.
- **WEB proxy catalog:** `WebProxyCatalog` with bootstrap + HTTPS directory fetch; "Choose WEB Proxy" sheet with catalog entries + "Enter manually…" fallback.
- **WEB proxy background keepalive:** session PING sent from a `UIBackgroundTask` on entering background; active carrier with recent activity skips full rebuild on foreground resume.

## [v12.9.2-3945-pre] — 2026-09-03

Pre-release: WEB hang/path recovery + Messages chrome nits.

### Fixed
- **WEB proxy:** WS receive no longer swallows background cancels (dead loopback hang); multiplex open waits for first send/frame + 20s timeout; WELCOME watchdog / empty-204 fail; path change reconnects live carrier in place; skip Control Center flicker (&lt;5s background); superseded reconnect no longer double-restarts.
- **WebSocket:** abort stuck `isProbing` on intentional disconnect/deinit so fallback can recover.
- **Login network:** path reconnect + WS settings re-apply on unauthorized accounts.
- **UI:** long-press Send preview uses tailless bubbles; glass caption field 40pt + centred text; proxy-unavailable tooltip anchors to trailing shield; bot Menu button is circular; Day accent swatches show `#007AFF` bubble colour.

## [v12.9.2-3944-pre] — 2026-09-03

Pre-release: intermittent WEB connect recovery + proxy chrome visual fixes.

### Fixed
- **WEB proxy:** cooldown retry no longer no-ops inside the 180s `startingConfiguration` window (carrier deaths / failed bootstraps recover without a path flap); clear bootstrap pause when leaving WEB; `shouldKeepConnection` respects WEB pause; listener `.failed` during start completes the manager; sequential restart notifies `.stopped`.
- **WebSocket:** disable TCP fast open on TLS WS connects (intermittent middlebox handshake failures).
- **UI:** chat list and in-chat titles show «Connecting to proxy…» when a proxy is active; Auto MTProxy shows the nav shield; proxy-unavailable tooltip presents again; proxy list `addProxy` sort fixed; attachment caption send button is 40×40 (not oval) in glass mode.

## [v12.9.2-3943-pre] — 2026-09-03

Pre-release: fix path-reconnect compile on release_arm64 CI.

### Fixed
- **Network:** `ManagedNetworkPathReconnect` — use `String(describing:)` for `NWPath.Status` and `NWInterface.InterfaceType` (no `rawValue` on CI SDK).

## [v12.9.2-3942-pre] — 2026-09-02

Pre-release: network audit cleanup, FakeTLS Chrome ClientHello, WEB proxy foreground resume.

### Fixed
- **WEB proxy resume:** typed sidecar events; MtProto rebuild only on `.carrierResumedInPlace`; carrier rebuild on any real background; single lifecycle hook in AppDelegate.
- **WEB proxy:** in-place reconnect failure no longer double-fires `onFailure` + manager restart (was invalidating `startGeneration` and delaying recovery by backoff); pause MtProto whenever sidecar is down, including stale loopback in environment.
- **WEB proxy:** tear down `NWPathMonitor` when the user disables WEB proxy (no leaked monitor after explicit off).
- **Network:** `rebuildTransport()` respects WEB bootstrap pause — path/VPN handoff no longer resumes MtProto into direct DC while sidecar is bootstrapping.
- **Network:** rebuild transport on OS path changes (Wi‑Fi/cellular/VPN handoff); WEB bootstrap pause; IPv6 connect cap 2.5s; WebSocket send failures tear down the connection like NW TCP.
- **Network:** fix `ManagedNetworkPathReconnect` compile on release_arm64 (`NWInterface.InterfaceType` has no `rawValue`).
- **Proxy rotation:** only switch when the active proxy has connection issues; 12s probe timeout (was 30s).

### Changed
- **FakeTLS (TSPU bypass):** Chrome ClientHello (TDLib non-Darwin layout: fixed ciphers, h2 ALPN, ECH, permuted extensions, ML-KEM key share); removed dead Safari DSL (~420 lines).
- **WebSocket transport:** always enabled for every account (fork invariant); dead settings UI and stale docs removed from Proxy screen.

## [v12.9.2-3939-pre] — 2026-09-02

Pre-release: proxy reachability UI, network perf fixes (WEB loopback, IPv6 fast-fail, WS write buffer).

### Fixed
- **Proxy settings:** SOCKS5 and WEB proxies now get real reachability pings (WEB waits for sidecar bootstrap); auto-rotate counts only manual MTProxy/SOCKS5 servers, is hidden when Auto MTProxy is on, and the two toggles are mutually exclusive; WEB preview connect succeeds via loopback; chat list shows «Connecting to proxy…» while a proxy link is active; chat unread scroll no longer flips to default on a second initial emission.
- **WebSocket:** buffer outbound writes until the HTTP upgrade handshake completes instead of dropping them (MTTcpConnection sends data as soon as `connectToHost` returns).
- **WEB proxy:** stop publishing `lastGoodEndpoint` after the sidecar listener has stopped — stale loopback ports caused hundreds of `127.0.0.1:638xx Connection refused` hits; coalesce bootstraps through backoff and skip superseding an in-flight start on path return.
- **Network:** cap NWConnection connect timeout at 2.5s for IPv6 endpoints (blocked v6 no longer burns 12s per attempt); default proxy rotation wait 5s instead of 10s for new installs.

## [v12.9.2-3938-pre] — 2026-09-02

Pre-release: censorship network stack (proxy rotation, FakeTLS DC fallback, WebSocket hardening).

### Added
- **Proxy rotation:** Android-style ping-based auto-switch — configurable wait (5/10/15/30/60 s), RTT probe via `MTProxyConnectivity`, switch to fastest live server; timeout picker in Settings → Proxy.

### Fixed
- **FakeTLS:** HMAC mismatch on `ee` MTProxy triggers DNS TXT backup → `configSimple` DC fallback (Mozilla DNS after Google); mirrors Android tgnet.
- **WebSocket:** fallback to direct transport uses `NetworkFrameworkTcpConnectionInterface`, not GCDAsyncSocket.
- **WebSocket:** handle NWConnection `.cancelled`; debounce viability loss (2s post-`.ready`); persistent fallback coordinator on `Network`.
- **Proxy rotation:** 30s probe watchdog; reschedule wait-and-probe while still connecting when no faster proxy is found.

## [v12.9.2-3937-pre] — 2026-09-02

Pre-release: upstream TelegramMessenger audit (rich-text / MTProxy / tgcalls).

### Added
- **Docs (audit):** compared `TelegramMessenger/Telegram-iOS` master (Jul 2026 rich-text batch) — all `feat(richtext*)` / `feat(composer*)` / related fixes already present on `dec/zalupa-mess` under fork SHAs; no blind merge of official network code (our NWConnection/reachability fixes are ahead of upstream).

### Fixed
- **WebProxy:** reject malformed `WINDOW` frames unless payload is exactly 4 bytes (MTProxy Aug 2026 empty-packet hardening analogue).

### Notes (no code change this release)
- **MTProxy** (`TelegramMessenger/MTProxy`, Aug 2026): padding/window-clamp fixes apply to the C proxy daemon, not our Swift WEB sidecar; existing guards already cover empty `DATA` frames and stream window credit.
- **tgcalls:** repo pin `e3069322` (2026-06-15); upstream tip `78d07f3e46` (2026-08-20) — intentionally not bumped this pass.
- **Cocoon / Passport / MiniApps:** out of scope.

## [v12.9.2-3936-pre] — 2026-09-02

Pre-release: chat list watchdog layout coalesce + NWConnection silent stall fixes.

### Fixed
- **Chat list:** coalesce header `requestLayout` after the first pass — connection-status title flaps no longer run a spring layout on every `combineLatest` emission (watchdog stack through `GlassBackgroundComponent`).
- **Network:** NWConnection reports disconnect on write/read with no connection instead of silently dropping frames; identity guard on send/receive completions so superseded connections cannot corrupt the successor's read stream.

## [v12.9.2-3935-pre] — 2026-09-02

Pre-release: NWConnection restart race + reachability backoff follow-up.

### Fixed
- **Network:** NWConnection restart uses silent discard (no spurious disconnect); stale `.cancelled` from superseded connections ignored via identity guard — fixes intermittent connect hang.
- **MtProtoKit:** `clearBackoff` always runs on reachability "available" and invalidates pending timer; reconnect only tears down live TCP on offline→online edge; request connection when reachable but disconnected.

## [v12.9.2-3934-pre] — 2026-09-02

Pre-release: foreground resume reconnect storm fix.

### Fixed
- **Network:** stop tearing down live TCP on spurious reachability "available" callbacks during foreground resume — only reconnect after a real offline→online transition.
- **Network:** debounce NWConnection viability loss (2s) on established sockets so brief resume flicker does not restart every transport.
- **Web proxy:** run sidecar resume rebuild only from `applicationDidBecomeActive`, not `willEnterForeground`, to avoid racing foreground network wake-up.

## [v12.9.2-3933-pre] — 2026-09-01

Pre-release: NWConnection always-on, connect hang fix, reconnect storm throttle.

### Fixed
- **Network:** NWConnection is always enabled — debug toggle removed; stored opt-out migrates to on at account load and on every settings write; fix intermittent connect hang (ignore pre-ready viability loss, handle `.cancelled`, restart stale connections).
- **Network:** NWConnection logs name the endpoint and pre-connect failures (`NWError`) so retry storms can be distinguished (relay vs loopback vs DC).
- **MtProtoKit:** one-second floor between TCP reconnect attempts when a peer refuses instantly — stops 4k+ connects/25s watchdog kills while WEB proxy has no carrier.

## [v12.9.2-3932-pre] — 2026-09-01

Pre-release: NWConnection default TCP, connect/thread watchdog fixes, chat list hang.

### Fixed
- **Network:** NWConnection is the default TCP transport — in-flight connects cancel on timeout instead of blocking threads in `connect(2)`; fix deinit leak, failed-write teardown, in-flight logging.
- **MtProtoKit:** `TCP_CONNECTIONTIMEOUT` bounds blocking GCDAsyncSocket connects; stale-FD read after timeout; async socket teardown in `dealloc` off shared queues.
- **Chat list:** skip header `requestLayout` when `combineLatest` emits but title/buttons unchanged — fixes main-thread watchdog hang on unstable network.
- **FetchV2:** gate per-part chunk trace so large downloads do not evict crash breadcrumbs from the log.

## [v12.9.2-3931-pre] — 2026-09-01

Pre-release: launch stack-overflow fix, FFMpeg thread leak fix, crash symbolication CI.

### Added
- **CI:** optional dSYM upload on Build sideload IPA (`generate_dsym`); Symbolicate crash addresses workflow (`atos` on runner).
- **Breadcrumbs:** launch sub-stages inside `rootControllerReady` (`overlayControllersAttached`, `notificationsRegistered`, `authContextObserved`, `logoutObserved`).

### Fixed
- **ListView:** drain transaction queue in a loop instead of recursive `endTransaction` — fixes launch SIGSEGV stack overflow when many list transactions queue at startup.
- **MediaPlayer:** cancel FFMpeg frame source on thread termination so blocked `readPacketCallback` semaphores unwind and worker threads are reclaimed.

### Changed
- **Telemetry:** bundle-images log includes build number and load address per image UUID for crash offset mapping.

## [v12.9.2-3930-pre] — 2026-09-01

Pre-release: VoiceOver accessibility wave + WEB proxy uplink/reconnect fixes.

### Added
- **VoiceOver:** accessibility labels/traits across Display (alerts, action sheets, lists), chat messages, peer info panes, share sheet, contact list, chat list search, input context panels; contract tests (`AccessibilityUITests`, `VoiceOverContracts`) and release gate (`docs/VOICEOVER_RELEASE_GATE.md`, `ACCESSIBILITY_CHANGELOG.md`).

### Fixed
- **Browser:** KVO observer leak, readability text trim, hit-test, crash risks.
- **WEB proxy:** resend uplink batches that never left on reconnect; skip bootstrap when offline; release replaced transport on every reconnect outcome (not only success).
- **Context menu:** keep reaction bar off the message it belongs to.

### Changed
- **Instrumentation:** FetchManager logs finished vs abandoned; heartbeat uses malloc heap + Postbox row counts; network log records interface type and tunnel/proxy state.

## [v12.9.2-3929-pre] — 2026-08-31

Pre-release: read-state retry backoff + log noise reduction (+ 3928 WEB proxy/crash fixes).

### Fixed
- **Read states:** per-peer exponential backoff (1s→60s) when server rejects sync — stops 191-retry spin at 4/s; peer held out of `update()` while waiting.
- **Logging:** `PendingMessageManager` / Postbox unsent-view / `beginSendingMessages` log only when non-empty; master/resigned transitions include peer id.

## [v12.9.2-3928-pre] — 2026-08-31

Pre-release: WEB proxy network resilience + carrier negotiation + crash breadcrumbs.

### Fixed
- **WEB proxy:** transient downlink URLSession errors (-1001/-1004/-1005/-1009) retry with backoff instead of killing the carrier; session POST advertises `X-Carrier-Modes` so relay can pick websocket/lanes; resume-reconnect ignores stale failure from detached carrier.
- **Crash breadcrumbs:** SIGSEGV handler runs on `sigaltstack` and records `backtrace` frames (stack overflow no longer faults again before writing).

## [v12.9.2-3927-pre] — 2026-08-30

Pre-release: WEB proxy resume reconnect fix + FetchV2 log identifier.

### Fixed
- **WEB proxy:** detach the old carrier before in-place resume reconnect — stale `onFailure` from the suspended carrier no longer aborts the replacement and forces a loopback port move.
- **FetchV2:** log lines use the resource id (not the 90-char `inputDocumentFileLocation(…)` type name) so concurrent fetches are distinguishable and logs shrink ~11 MB.

## [v12.9.2-3926-pre] — 2026-08-29

Pre-release: WEB proxy resume/retry hardening.

### Fixed
- **WEB proxy:** keep fail-closed proxy settings on retry/restart holes; rebuild carrier on foreground resume without moving the loopback port (`reconnectTransport`); enforce WebSocket lane connect cap and stop charging a carrier that cannot accept frames.

## [v12.9.2-3925-pre] — 2026-08-29

Pre-release: CryZFix WEB proxy carriers + foreground lifecycle + unread diagnostics.

### Fixed
- **WEB proxy:** add `https-lanes`, `websocket`, and `websocket-lanes` carrier modes (per-lane `/up`/`/down`, multiplex `wss`, per-stream lane sockets with connect cap); fix `/up`/`/down` race; `transportEpoch` guards stale URLSession/WebSocket callbacks; stream ID wrap at `0xffffff`; `lastGoodEndpoint` keeps loopback alive during restart (no `127.0.0.1:1` connect storms); foreground-only lifecycle — `sequentialRestart` on return from background with 3s debounce.
- **Proxy settings:** while sidecar is booting or resuming, keep the previous loopback endpoint instead of falling through to `:1`.

### Added
- **Chat unread:** `[ChatUnreadPosition]` logging across history loading, list transition, and layout realign; 1s suppress window so composer inset changes do not steal the initial unread anchor.

## [v12.9.2-3924-pre] — 2026-08-29

Pre-release: crash diagnostics + log redaction.

### Fixed
- **Logging:** channel/group titles in the state machine log honour `redactSensitiveData` (14 sites; peer id unchanged).
- **Crash diagnostics:** uncaught `NSException` handler logs name, reason and call stack, syncs the log queue, chains to the previous handler; breadcrumb file records exception text; heartbeat adds malloc block count alongside bytes.

## [v12.9.2-3923-pre] — 2026-08-27

Pre-release: autoremove batching, memory/perf diagnostics, network + prefetch fixes.

### Fixed
- **Autoremove:** drain up to 256 due messages per transaction instead of one commit per expiry; Postbox batch scan `entries(tag:upToTimestamp:limit:)`.
- **Message saving:** `[MessageSaving]` file logging; proactive preserve fetch capped at 32 MB (waits for organic download above that).
- **Memory:** respond to memory warnings (eviction path); throttle MediaManager DB writes; camera recovery after interruptions; split resident vs allocated in telemetry.
- **Network:** stop service-layer rebuild on self-invented master flaps; steady master flag on connections.
- **WEB proxy:** cooldown resumes on its own timer instead of waiting for settings re-apply.
- **Prefetch:** skip media already on disk; preload manager logs only when view updates carry entries.

### Added
- **Instrumentation:** MediaBox fetch pipeline + linear path-touch logging; preload manager census; bundle image UUIDs at launch (symbolication); live chat-screen open/close counter.

## [v12.9.2-3922-pre] — 2026-08-26

Pre-release: extended log retention + streaming export.

### Added
- **Logging:** file logging raises retention to 400 MB full / 40 MB critical (`setMaxFiles` + immediate prune on disable); minute `[Heartbeat]` when logging is on.
- **Log export:** `ForkLogExport` hard-links logs → zip on disk, packages off main thread with HUD, single archive for mail/send; `moveResourceData(id:fromTempPath:)` engine forwarder.

## [v12.9.2-3921-pre] — 2026-08-26

Pre-release: crash/hang diagnostics + fork instrumentation for device logs.

### Added
- **Perf telemetry:** MetricKit crash/hang diagnostics log a greppable one-line summary plus full JSON payload (stacks), not just counts.
- **Instrumentation:** memory warnings + main-thread stall watchdog; runtime launch breadcrumbs (chat opened/background); `[Chat]` / `[Composer]` / `[Tapbacks]` markers; `WebProxyLog` / `WebSocketTransportLog` sinks wired in `initializeAccountManagement`; WEB proxy bootstrap/outcome/carrier mode; WS endpoint walk + framing rejections; TCP factory choice logged.

## [v12.9.2-3920-pre] — 2026-08-26

Pre-release: WebSocket recoverable fallback + WEB proxy handshake-only compatibility.

### Fixed
- **WebSocket transport:** after falling back to direct TCP, periodically probe WS again (2 min → 30 min ceiling) instead of staying on direct for the whole process life; a probe that carries MTProto traffic lifts the fallback.
- **WEB proxy:** stop gating session creation on `X-Carrier-Mode == "https"` — compatibility is decided by the `WELCOME` handshake (mode-label park from the intermediate commit was dropped with it).

## [v12.9.2-3919-pre] — 2026-08-26

Pre-release: Day composer tint readable on white wallpaper.

### Fixed
- **Day composer:** input field / attach / mic tint is `#F2F2F7` @ 0.9 (systemGray6) instead of white @ 0.8, so glass no longer disappears into the plain-white wallpaper; placeholder alpha 0.4 → 0.45 for ~3.3:1 contrast.

## [v12.9.2-3918-pre] — 2026-08-26

Pre-release: Tapbacks sheet dock fix + composer capsule min-height clamp.

### Fixed
- **Reactions (Tapbacks):** emoji sheet docks to the screen bottom (with home-indicator gutter) instead of floating above a stale chat `inputHeight`; rubber-band drag is clamped at the safe-area edge.
- **Composer:** single-line height clamp floored at `textFieldMinHeight` so the capsule stays aligned with 40pt controls and an empty field no longer draws the overflow hairline.

## [v12.9.2-3917-pre] — 2026-08-25

Pre-release: bubble/status width fixes, sticker peek sharpness, WebSocket MTProto transport.

### Added
- **WebSocket transport:** optional MTProto over `kwsN.web.telegram.org/apiws` (toggle in proxy settings; off while any proxy server including WEB is active). Framing module + MtProtoKit seam; live rebuild on toggle without relaunch.

### Fixed
- **Channel posts:** long author signatures no longer push the status/bubble past `maximumNodeWidth` — date is re-measured after badges (20pt floor).
- **Bubble header:** avatar/rank/trailing gutter reserved before measuring the author name so the header cannot exceed bubble max width.
- **Sticker peek:** Lottie rasterised at 512pt instead of below the drawn size.
- **Account limit UI:** logout / delete / peer-info gates read shared constants.
- **WEB proxy:** resolve uplink URL before committing a batch; drop unused `receiveBuffer`.
- **WebSocket transport:** freeze endpoints after establish; fallback counts payload success; coalesce near-simultaneous failures; generation-stamped NW callbacks; disconnect in deinit; hot-path buffer/mask fixes.

## [v12.9.2-3916-pre] — 2026-08-25

Pre-release: WEB proxy carrier CPU/radio and reconnect backoff (includes cancelled 3915 badge fixes).

### Fixed
- **WEB proxy:** empty downlink polls paced (0.5–5s backoff); uplink buffers use a read cursor; WINDOW credit coalesced; NWConnection callbacks stay on the sidecar queue; bootstrap no longer blocks the serial queue on semaphores.
- **WEB proxy:** a carrier that dies after becoming ready now shares bootstrap cooldown, so BYE/drop no longer loops unthrottled reconnects.
- **Day theme / white wallpaper:** transcription and date badge chips use an opaque light grey (#E4E4E6) instead of an invisible white-on-white fill (from 3915, IPA was cancelled).
- **Round video:** share and transcription buttons keep a 10pt minimum gap; lift only when the share button still clears the video circle (from 3915, IPA was cancelled).

## [v12.9.2-3915-pre] — 2026-08-25

Pre-release: white-wallpaper badge chip visibility + round video share spacing.

### Fixed
- **Day theme / white wallpaper:** transcription and date badge chips use an opaque light grey (#E4E4E6) instead of an invisible white-on-white fill.
- **Round video:** share and transcription buttons keep a 10pt minimum gap; lift only when the share button still clears the video circle.

## [v12.9.2-3914-pre] — 2026-08-25

Pre-release: round video badge layout + unified message badges / Day contrast.

### Fixed
- **Round video:** share and transcription badges no longer overlap; status moves to the row above transcribe when Saved Messages full-date layout does not fit beside it.
- **Round video:** date/status width derived from the display circle, not expanded playback size.
- **Messages:** share button uses the same blurred pill fill as date, duration and transcription badges.
- **Day theme:** incoming badge and secondary text contrast raised toward WCAG AA (waveform tint left at stock #cacaca).

## [v12.9.2-3913-pre] — 2026-08-25

Pre-release: Tapbacks drag perf + voice transcription status inset.

### Fixed
- **Reactions (Tapbacks):** grabber drag no longer runs a full context-menu layout every frame — only this node's layout; below-keyboard overlay updates short-circuit when unchanged.
- **Voice messages:** expanded transcription time/checkmarks no longer sit inside the bubble's 18pt corner (right inset restored when the padded width won).

## [v12.9.2-3912-pre] — 2026-08-24

Pre-release: Tapbacks sheet keyboard docking (chat dismiss + in-sheet search).

### Fixed
- **Reactions (Tapbacks):** opening the emoji sheet dismisses the chat keyboard so the grid is no longer drawn behind translucent keys (iMessage behavior).
- **Reactions (Tapbacks):** searching inside the sheet docks the sheet above the search keyboard instead of covering the emoji grid.
- **Reactions (Tapbacks):** layout and emoji-content refresh use the same bottom gutter, so a content refresh no longer flashes an empty strip above the search keyboard.

## [v12.9.2-3911-pre] — 2026-08-24

Pre-release: Tapbacks emoji sheet grabber drag polish.

### Fixed
- **Reactions (Tapbacks):** flick down from the expanded stop lands on the resting stop instead of dismissing; short screens with no headroom get rubber-band + dismiss only.
- **Reactions (Tapbacks):** cancelled system gestures return to the starting stop; stale pan offsets are cleared.
- **Reactions (Tapbacks):** grabbing the header during a settle/open animation no longer snaps the sheet — drag seeds from the current presentation position.

## [v12.9.2-3910-pre] — 2026-08-24

Pre-release: composer text centring + draggable Tapbacks emoji sheet.

### Fixed
- **Composer:** placeholder and typed text are vertically centred in the 36pt input capsule (insets derived from capsule height, not stock 31pt constants).
- **Reactions (Tapbacks):** the bottom emoji sheet grabber is draggable — two stops (resting and near full-screen), flick settle, pull-down dismiss; pan ignores touches below the header so the grid still scrolls.
- **Reactions (Tapbacks):** pulling down slides the sheet off-screen 1:1 instead of shrinking it under the finger.

## [v12.9.2-3909-pre] — 2026-08-24

Pre-release: archive lock only with password, Extras in Settings, recent-emoji toggle, WEB proxy protocol gaps.

### Changed
- **Archive:** the folder is hidden only when an archive password is configured; unprotected accounts always see Archive in the chat list.
- **Settings:** Extras (Дополнительно) moved from Privacy and Security to the main Settings list (above Developer Mode); Extras uses the Effect icon.
- **Reactions:** new **Recent Emoji in Reactions** toggle in Customization (default on); off limits pickers to the standard reaction set.
- **WEB proxy:** flow control (`WINDOW` credit), batched uplink, `WELCOME`/`BYE`/`PONG` handling, rejection of `ee` secrets and IP-literal hostnames.

### Fixed
- **Archive lock:** password binding keyed on account record id (survives relogin); protection signal reads Keychain or Postbox mirror; relock uses `isLockActive`; Settings×10 haptic skipped when no password is set.

## [v12.9.2-3908-pre] — 2026-08-24

Pre-release: build fix for Tapbacks panel + media-picker camera stop thrash.

### Fixed
- **Reactions (Tapbacks):** compile failure — `displayTail` now reads `hideReactionPanelTail` through `getController()` (the restored `controller` binding was out of scope).
- **Media picker:** scrolling no longer calls `stopCapture` on every frame when the camera cell is off-screen; `stopCapture` also skips `AVCaptureSession.stopRunning()` when the session is already stopped.

## [v12.9.2-3907-pre] — 2026-08-24

Pre-release: Tapbacks idealism + WEB proxy multi-account / Russian labels.

### Changed
- **Reactions (Tapbacks):** the bottom emoji picker is now an iMessage-style sheet — frosted backdrop with rounded top corners, grabber + close button, a flat grid (no warped edge rows, no Telegram pack chrome) and a home-indicator gutter the grid does not scroll into. Closing returns to the pill instead of leaving a dead Telegram control.
- **Reactions (Tapbacks):** the panel now uses the fork's Messages tokens instead of Telegram chrome colours — sheet surface `#FFFFFF` / `#1C1C1E` (was the context-menu tint `#F9F9F9` / `#252525`), smile button `#FFFFFF` / `#2C2C2E` with a `#8E8E93` glyph (was a full-contrast black/white glyph on an ad-hoc grey), and theme-driven grabber / close-button colours.
- **WEB proxy:** fork-private labels go through `ForkWebProxyStrings` (Russian via `prefersRussianStrings`) instead of `en.lproj`-only localization keys.

### Fixed
- **Reactions (Tapbacks):** the reaction pill can be swiped left/right again — its scroll content was sized to the visible slots only, so reactions past the 7th were unreachable. The row is also vertically centred in the capsule and laid out with the Tapbacks spacing it is measured with.
- **Reactions (Tapbacks):** the glass pill rendered as a dark capsule on the Day theme — the capsule was drawn with a hardcoded dark appearance while its container tracked the theme.
- **Reactions (Tapbacks):** an emoji-content refresh while the docked sheet was open brought back the Telegram pack panel — an empty 42pt band that also clipped the grid's first row — and could re-impose the pill's 7-column capsule metrics on the full-width grid.
- **Reactions (Tapbacks):** smile button geometry and states — the pressed highlight was invisible on the Day theme, the border was a half-pixel hairline, and the button was inset 4pt from the pill's trailing edge instead of the row's 8pt.
- **Reactions (Tapbacks):** sheet header alignment — grabber at the standard 5pt offset, close button optically centred with a 16pt gutter and a full 44pt hit target (was a 30pt target nudged 3pt below centre).
- **Reactions (Tapbacks):** legacy reaction bars stay 46pt (send / share-tag / sticker peek no longer grow a 10pt dead band). Tapbacks is chat-context-menu only, so story and video-chat glass panels keep their original layout. Smile sits in the reserved gap above the bubble; pill fade completes before hide; `hideReactionPanelTail` applies only to chat.
- **WEB proxy:** sidecar readiness is broadcast to every loaded account Network (was a single overwritten callback), so enabling WEB proxy no longer leaves other multi-account sessions stuck on the fail-closed loopback.
- **WEB proxy:** a start already in flight for the same server is reused instead of superseded. Each account resolves the same shared proxy settings, so with several accounts every extra `configure` tore down a sidecar midway through its HTTPS bootstrap and restarted the wait for all of them.
- **WEB proxy:** disabling the proxy no longer mutates the sidecar/endpoint state under the wrong lock, which could race a concurrent readiness callback.
- **WEB proxy:** failed sidecar bootstrap backs off instead of spinning; Account does not reapply empty default proxy settings before shared data arrives.

## [v12.9.2-3906-pre] — 2026-08-24

Pre-release: Tapbacks long-press + bottom emoji picker bugfixes (iMessage-like).

### Fixed
- **Reactions (Tapbacks):** long-press shows a compact pill + context menu (not the legacy in-place emoji blob); smile opens a bottom-docked emoji picker like iMessage instead of the center circle overlay.
- **Reactions (Tapbacks):** the bottom-docked emoji picker was not receiving taps at all — hit-testing stopped at the pill container, so no emoji could be picked; tapping outside the picker now dismisses instead of being swallowed.
- **Reactions (Tapbacks):** the smile button no longer floats over empty space while the picker is open, the anchored message no longer jumps by the smile's height when the picker opens, and the picker slides back down (not up) when it closes.
- **Reactions (Tapbacks):** collapse restores context-menu position lock / smile panel state so the menu does not stay faded or pinned after closing the picker.

## [v12.9.2-3905-pre] — 2026-08-22

Pre-release: iMessage-style Tapbacks reaction panel on message long-press.

### Changed
- **Reactions (long-press):** glass capsule pill without Telegram bubble-tail; expand control moved under the trailing edge as a separate smile button (`Chat/Context Menu/Smile`).
- **Tapbacks sizing:** ~52pt pill, 32pt emoji, 4pt spacing, max 7 visible reactions, secondary 30pt smile with 6pt gap; stretch-to-expand pan disabled in glass mode.

## [v12.9.2-3904-pre] — 2026-08-22

Pre-release: high-detail Телеграм icon family + custom **Patriot** alternate icon.

### Added
- **PatriotPlaneIcon:** 21st alternate app icon — cartoon soldier in tactical armor launching a paper plane; Russian flag backdrop; sleeve chevron (tricolor + **РФ**); localized label «Патриот» / Patriot in Appearance.

### Changed
- **App icons:** procedural generator upgrade — multi-stop gradient disc, metallic ring, layered plane (shadow/fold/wing/crease), supersampling; all **20** standard alternates + default assets regenerated.

## [v12.9.2-3903-pre] — 2026-08-22

Pre-release: WEB proxy hardening (async sidecar, fail-closed, no catalog); proxy UI polish; crash fixes.

### Added
- **WEB proxy:** async sidecar bootstrap (no 45s UI/network thread block); automatic network re-apply when sidecar becomes ready or fails at runtime.

### Changed
- **WEB proxy:** removed catalog/lists — masking sites are added manually (Add Proxy menu or `tg://webproxy` link).
- **WEB proxy:** localized labels via `SocksProxySetup.ProxyWeb` / `MaskingSite`; WEB list rows hide `:443`; preview sheet skips ping row for WEB.
- **Proxy list:** single “Add Proxy” action (SOCKS5 / MTProxy / WEB in action sheet).

### Fixed
- **WEB proxy:** fail-closed when sidecar fails on first enable; `stop()`/`start()` race; exhaustive `.webProxy` URL switches.
- **Calls list:** conference declined calls show missed icon.
- **Bag:** mutation-during-enumeration crash in `Bag.enumerateItems` (NSBag/SBag/MTBag/DeviceProximityBag).
- **Settings:** Proxy row always visible even with no servers configured.

## [v12.9.2-3902-pre] — 2026-08-22

Pre-release: WEB proxy (tproxy-server) with masking-site picker; calls list icons; crash fixes.

### Added
- **WEB proxy:** tproxy-server HTTPS carrier + loopback sidecar; `tg://webproxy?server=…&secret=…` links; masking-site catalog; separate Add SOCKS5 / MTProxy / WEB actions in proxy settings.

### Changed
- **Proxy auto-fetch:** stays **MTProxy-only**; WEB and SOCKS are manual; auto-rotate skips WEB and auto-pulled servers.

### Fixed
- **MTContext:** mutation-during-enumeration crash in listener broadcasts.
- **Calls:** UB/heap overflow in video-clone sink (nil `cloneRenderer`) and odd-length call-tone buffer.
- **Calls list:** incoming and missed rows now show directional type icons (mirrored outgoing PDFs; missed tinted destructive red).
- **WEB proxy:** release build + fail-closed sidecar configure on startup failure.

## [v12.9.2-3901] — 2026-08-21

Release: 3900 + AppDelegate `icons` `let` (same unused-var under `-c opt`).

## [v12.9.2-3900] — 2026-08-21

Release: same as 3899 + SettingsUI build fix (`appIcons` `let`).

## [v12.9.2-3899] — 2026-08-21

Release: **Телеграм** — premium icons, photo-send stability, crash fixes.

### Changed
- **Display name:** home screen → **Телеграм**.
- **App icons:** full custom premium gallery (**20** icons) — Blue/Classic/Filled/Black/White/New1–2 plus Premium Gold, Turbo, Black, Night, Rose, Emerald, Sunset, Ice, Carbon, Royal, Aurora. All unlocked in Appearance.

### Fixed
- **Photo send jetsam/OOM:** encode no longer loads `PHImageManagerMaximumSize`; Max≤1920; thermal shed to 1280; workers 3→2; `proactiveSaveMedia` off by default (+ migration).
- **Camera photo strip:** `Invalid batch updates` crash — reload when model/view counts diverge.
- **HLS player:** optional chaining on remaining `hlsPlayer_instances` JS call sites (seek/load/rate/level).
- **Modal present:** `presentWithContext:` ignores nil generator (avatar menu after dealloc).

## [v12.9.2-3898-pre] — 2026-08-21

Pre-release: full premium Телеграм icon gallery (20 icons).

### Changed
- **App icons:** every alternate icon restyled as premium (gradient disc + metal ring); primary Icon Composer adds a light ring.
- **Premium gallery:** +8 variants — Night, Rose, Emerald, Sunset, Ice, Carbon, Royal, Aurora (11 Premium* total).
- **Appearance:** all 20 icons listed with `isPremium`; no longer hidden when server Premium is disabled.

## [v12.9.2-3897-pre] — 2026-08-21

Pre-release: Russian **Телеграм** rebrand + full custom icon set (incl. Premium).

### Changed
- **Display name:** home screen / share → `Телеграм` (BUILD, xcconfigs, ar/ko overrides).
- **App icons:** all alternate + default + Icon Composer assets replaced with a custom paper-plane family (Blue / Classic / Filled / Black / White / New1–2).
- **Premium icons:** custom Gold, Turbo (pink→violet + gold plane), Premium Black (gold plane + ring); unlocked in Appearance for everyone (WhiteFilled no longer internal-only).

## [v12.9.2-3896-pre] — 2026-08-21

Pre-release: fix photo-send jetsam / heat.

### Fixed
- **Photo send OOM:** outgoing library encode no longer requests `PHImageManagerMaximumSize` (full-sensor RGBA, often 40–100+ MB) before downscale — asks Photos for the encode target size instead; worker pool 3→2; Max quality capped at 1920; thermal/LPM sheds to 1280.
- **Heat (Message Saving):** `proactiveSaveMedia` defaults off; one-shot migration turns it off for existing installs that inherited the old default-on.
- **Crash hardening:** remove force-unwrap on Lanczos filter and `image.cgImage` in outgoing media thumbnail prep.

## [v12.9.2-3895-pre] — 2026-08-21

Pre-release: brutal ZalupaGram icon.

### Changed
- **App icon:** heavier slab **Z**, near-black disc, blood-red cut slash (Icon Composer Mark + Slash layers; PNG sets refreshed).

## [v12.9.2-3894-pre] — 2026-08-21

Pre-release: rebrand to **ZalupaGram** + new app icon.

### Changed
- **Display name:** home-screen / share extension name is `ZalupaGram` (`CFBundleDisplayName` / `CFBundleName`, App Store + Fork xcconfigs, ar/ko InfoPlist overrides).
- **App icon:** paper-plane mark replaced with a bold white **Z** monogram on a magenta→violet circle (`Telegram.icon` Mark.svg + BlueIcon / DefaultAppIcon PNG sets).

## [v12.9.2-3893-pre] — 2026-08-21

Pre-release: HLS seek crash fix; Save Archive for critical logs.

### Fixed
- **HLS player:** seek-after-teardown JS exception (`playerNotifySeekedOnNextStatusUpdate` on destroyed instance) — optional chaining on the deferred `onSeeked` callback.

### Added
- **Debug → Send Critical Logs:** «Save Archive (Zip)» / «Сохранить архив (Zip)» — zip + system share sheet.

## [v12.9.2-3892-pre] — 2026-08-21

Pre-release: Russian Developer Mode / Debug menus; fix Message Saving localisation build break.

### Fixed
- **Build:** `MessageSavingHistoryController` localisation after `ForkPresentationLanguage` (was referencing missing `translations`).
- **Debug / Developer Mode:** all menu titles and action sheets follow app language (RU/EN) via `DebugLocalizedString`.

## [v12.9.2-3891-pre] — 2026-08-21

Pre-release: performance/folder/Ghost Mode follow-ups; commit history authored as decoder-dev (Claude trailers stripped).

### Fixed
- **Chat open:** drop the 250ms blocked-peers debounce on revision 0 so first history paint is not delayed.
- **Folders:** animated switch path; avoid stacked lists on tab tap; undo leftover pagination/scroll sync from earlier duplication attempts.
- **Regex filters:** long messages no longer silently disable every `<type>` filter.
- **Ghost Mode:** no longer mutes you in voice chats; archive Face ID unlock clears cooldown.
- **i18n:** fork strings follow app language, not device language.
- **Stability:** CDN key length + snapshot-gated state; dual-camera round-video races; playlist lazy vars across queues; launch breadcrumbs for crash diagnosis.

### Added
- **Developer Mode** Settings row and screen.

## [v12.9.2-3890-pre] — 2026-08-20

Pre-release: close remaining idealism regressions (composer morph/assets, themes, lists).

### Fixed
- **Build:** `ChatListNode` filter map type leftover after folders staleness drop; unused `strongSelf` after guard drop (`#no-usage` under release).
- **Composer:** `sendOccupiesActionSlot` matches keepSend/slowmode/search; paid-stars width reserved early; tooltip respects mic `isHidden`; scheduled send uses icon (not filled disc) on blue well; mic↔send morph scale+alpha both `0.18 easeInOut`; slot hit-gating; pointer circles 40pt; send/apply/schedule icons + stretchable disc on 40pt canvas.
- **Night/Day base themes:** outgoing secondary `white@0.8` on default path; Night chrome separators `@0.8`; outgoing media well `.clear`; Night waveform inactive `@0.65`.
- **Calls:** avatar 44 pt; **Contacts:** thread rows keep shared left column.
- **Media bubbles:** rename `.emptyWallpaper` → `.whenNoHeader` (header-only rule unchanged).

## [v12.9.2-3889-pre] — 2026-08-20

Pre-release: composer measure/wrap fix, full-bleed separators, media bubble rule, password fields.

### Fixed
- **Composer:** высота поля считается с тем же right inset, что и layout (текст и рост панели снова вместе); `updateTextHeight` / `updateLayout` — одна формула ширины; business-link не резервирует пустой attach-слот.
- **Folders:** selection pill index bound к `selectionFrames`.
- **Lists:** separators в chat/Calls/Contacts до правого края.
- **Night:** cloud-password / free input fields снова `#1C1C1E` (не чёрное на чёрном); placeholder `#636366`.

### Changed
- **Media bubbles:** рамка вокруг фото не зависит от wallpaper — только если нужен header (reply/author); иначе floating date.

## [v12.9.2-3888-pre] — 2026-08-20

Pre-release: Messages composer + follow-up polish (Calls column, contrast, icons).

### Fixed
- **Composer:** send снаружи капсулы (`maxX + 6`); same-slot mic↔send morph; слот через `mediaActionButtonsSlotFrame`; z-order только при инверсии; `isHidden` mic двусторонний; правый слот резервируется всегда (в т.ч. story reply / `.empty`).
- **Calls:** одна колонка аватаров — общий слот 22pt.
- **Icons:** `Call/Star` в rating HUD; video/slo-mo/timelapse badges через SF Symbols.

### Changed
- **Composer (Messages):** Plus слева вместо скрепки; Telegram long-press / video note / bots / slowmode / paid send сохранены.
- **Outgoing on #007AFF:** secondary `white@0.8`; waveform inactive отдельно; Night hairlines `@0.8`; placeholder Night `#636366`.

## [v12.9.2-3887-pre] — 2026-08-20

Pre-release: idealism — no overlaps, one accent, composer 40pt.

### Fixed
- **Calls:** исходящая иконка и voice-chat индикатор больше не залезают под 52pt аватар (резерв слота в `leftInset`).
- **Contacts:** иконка треда центрируется на `avatarFrame` (убран magic `-43`).
- **Composer:** капсула `2/2` → 40pt вровень с кругами attach/mic; `minimalHeight` из тех же insets.

### Changed
- **Day accent / folder pill:** `#3478F6` → `#007AFF` (один системный синий с bubble).
- **Night:** входящие ссылки/акценты и chat-list checkmarks `#007AFF`; elevated `#313131` → `#2C2C2E`.
- **Night palette cleanup (P0–P3):** surfaces `#000` / `#1C1C1E` / `#2C2C2E`; accent и bubble один `#007AFF`; secondary gray `#8E8E93`; destructive `#FF3B30`. Убраны legacy `#0F0F0F` / `#141414` / `#1C1C1D` / `#1F1F1F` / `#3478F6` / `#EB5545`.

## [v12.9.2-3881-pre] — 2026-08-19

Pre-release: fix chat folder switch duplication (regression).

### Fixed
- Переключение папок (Personal → All Chats и др.): дублирование чатов и «ломанный» экран.
- Регрессия `e2ed9433a3`: соседние preloaded-вкладки снова пагинировали в фоне (`isActiveForFolderPagination` default true).
- Apply-time guard по `locationGeneration` — stale transitions отбрасываются при apply.
- `deactivateFolderPagination()` сбрасывает `.navigation` при уходе с вкладки.
- Tab tap (`animated: false`) больше не форсит spring-slide.

## [v12.9.2-3878-pre] — 2026-08-19

Pre-release: brighter chat list search placeholder.

### Fixed
- «Поиск» в списке чатов (тёмная тема): placeholder и лупа ярче — 62% белого, как в композере.

## [v12.9.2-3877-pre] — 2026-08-19

Pre-release: OLED profile card layout (Contacts-style).

### Changed
- **Профиль (OLED):** кнопки действий (звонок / mute / search / more) вынесены из шапки в первую карточку `#1C1C1E` — 48×48 pt круги `#2C2C2E`.
- Шапка: только avatar + имя + статус на чёрном фоне.
- Info-карточка: подписи полей ярче (`#AEAEB2`, iOS tertiary label).
- Табы + контент (медиа, подарки…) в одной карточке `#1C1C1E` с inset как у Settings.
- id / dc / registered — одна строка footer мелким текстом вместо отдельных rows.

## [v12.9.2-3876-pre] — 2026-08-19

Pre-release: composer accessory row alignment + brighter placeholder.

### Fixed
- Timer / emoji / sticker кнопки в поле ввода: 40×40 pt, выровнены по нижнему ряду вместе с микрофоном и скрепкой (раньше 32 pt и «плавали» при многострочном тексте).
- Placeholder «Сообщение» в тёмной теме ярче (62% белого вместо 48%).

## [v12.9.2-3875-pre] — 2026-08-19

Pre-release: OLED-профиль (iOS Contacts), экран «Кастомизация». Sideload smoke, не Latest.

### Changed
- **Профиль (тёмная тема):** чёрная шапка вместо фиолетового градиента, круглые кнопки действий по центру, карточки `#1C1C1E`, тёмные pill-табы. Star-gift профили и все функции (mute, search, more…) сохранены. Светлая тема — штатный Telegram-профиль.
- **«Кастомизация»** вместо «Оформление»: убраны сетка тем, «Темы чатов», авто-ночной режим и «Ночная тема». Остались превью, обои, персональные цвета, размер текста, углы пузырей, иконка приложения.

### Fixed
- Дублирование чатов при переключении Personal → All Chats (фоновая пагинация неактивных вкладок).
- Иконка исходящего звонка больше не наезжает на аватар в списке звонков.
- Поиск и OLED-фоны: чистый `#000000` вместо серого `#272728`.
- Composer: круглые кнопки выровнены по нижнему краю поля ввода.

## [v12.9.2-3874-pre] — 2026-08-19

Pre-release: OLED UI fixes + folder duplication fix (без профиля/кастомизации). Superseded by `3875-pre`.

### Changed
- **Пункт «Оформление» убран из настроек.** Тема, цвет пузыря и радиус скругления теперь заданы форком, выбирать было нечего. Приложение следует системному светлому/тёмному: светло — Day, темно — Night. Сохранённые настройки на диске не трогаются — переписывается только копия, которую читает пайплайн, так что ничего не теряется. Экран остался доступен из поиска по настройкам, по `tg://settings/theme` и из пункта смены иконки.
- **Исходящий пузырь прибит к iOS-синему `#007AFF`** в Day и Night. Фиолетовые пузыри брались из самой темы Night: акцент `0x3e88f7` (дефолтный) разворачивался в градиент `0x0771ff → 0x9047ff → 0xa256bf`, а мой `#007AFF` лежал в дефолте темы, который читается только когда акцент не сохранён. Цена: половина выбора акцента, отвечающая за цвет пузыря, на этих двух темах теперь неактивна — акцент по-прежнему красит кнопки, ссылки и галочки. Подарочные и чат-темы приходят с `editing: false` и сохраняют цвета отправителя.
- **Кнопки микрофона и отправки снова круглые.** Им отдавалась высота поля ввода (52 pt при ширине 40), а фон рисуется прямоугольником этого размера со скруглением в половину высоты — получались овалы рядом с круглой скрепкой. Теперь 40×40, по нижнему краю поля, как скрепка. У кнопки отправки была та же болезнь с другой стороны: её фон получался вставкой 3 pt по обеим осям в коробку 46×высота, то есть квадрат выходил только при высоте ровно на 6 pt больше ширины. Вертикальная вставка теперь считается, а не задана константой.
- **Иконка приложения — отдельный пункт настроек.** Она жила внутри «Оформления» и уехала вместе с ним; это был побочный эффект, а не задача.
- **Оформление:** в списке тем остались только белая (Day) и чёрная (Night) — как в Messages. Classic (сине-зелёные обои) и Tinted Night (синий) убраны и из авто-ночной темы тоже. Если тема уже выбрана, она остаётся доступной, пока не переключишься; облачные темы не тронуты.
- **Авто-MTProxy под белыми списками:** парсер больше не выбрасывает прокси с IP вместо домена (в RU-списке это было 61 из 100), читает формат `host:port:secret`, а не только ссылки `tg://proxy`, и ставит FakeTLS-прокси (`ee`-секрет, подставляют SNI реального домена) первыми — и в очередь проверки, и в выбор до первого ответа. Пул 40 хранимых, 20 проверяемых, добавлен RU-список Chumbayoumba.
- **Поиск, Контакты, Звонки:** строки с 68 pt до 56 pt — аватар 44 pt вместо 52 pt списка чатов. В Messages эти строки ниже, чем строки чатов; текст остался на 72 pt, то есть в 2 pt от списка чатов.
- **Навбар чата снова стеклянный.** Была «‹ Назад» текстом поверх обоев рядом со стеклянной капсулой заголовка — одна панель в двух стилях. Теперь шеврон в своей капсуле и без подписи, как в Messages; обои по-прежнему идут под панель (в glass-режиме у неё нет своей заливки).

### Fixed
- Автопрокси больше не тасует сервера на шумном канале. Правило «любой кандидат быстрее на 50 мс побеждает» на VPN/мобильном канале попадает в разброс, поэтому пул перестраивался почти каждый круг проверки, а каждая перестановка рвёт и поднимает заново все соединения MTProto — отсюда «с VPN всё грузится долго». Теперь добровольное переключение требует +30% скорости и не чаще раза в минуту; отказавший сервер идёт через `excludedActiveServer` мимо обоих ограничений, так что реальный failover не изменился.
- Табличный индекс вкладок: три места брали `controllers[selectedIndex]` без верхней границы (два — вообще без проверок), а список вкладок пересобирается при запуске, при смене аккаунта и при включении вкладки «Звонки». Добавлен `selectedController`, который возвращает nil вместо падения. Это закрытие ловушки, а не подтверждённый диагноз вылетов — краш-лога нет.
- Failover прокси ушёл с главной очереди и перестал переписывать `forceLocalDNS` на каждый тик статуса соединения.
- Панель ввода больше не красится обоями. Поле, скрепка и круглая кнопка отправки брали `.panel`-стекло (белое 70% поверх блюра), из-за чего на зелёных обоях весь composer уходил в зелень. Теперь непрозрачная заливка от темы: `#E9E9EB` днём, `#1C1C1E` ночью.
- Сборка: `3860-pre` не компилировалась — после обнуления inset ветки скругления карточек стали недостижимы, а в проекте `-Werror`. Мёртвый код убран.
- Сборка: `3861-pre` падала следом на `contentBottomInset was never mutated` — удаление `+= 11.0` в HIG-фиксе оставило `var` без единой мутации. Стало `let`, пустая if/else-заглушка убрана.
- Журнал действий администратора: обои идут под навбар, как в чате, вместо стеклянной капсулы поверх них.
- ProxySettings больше не пишет дубль ключа авто-MTProxy, который никто не читал.

## [v12.9.2-3860-pre] — 2026-08-19

Pre-release: HIG layout fix (убрать белые полосы + вернуть классические обои/пузырь цвета). Sideload smoke, не Latest.

### Fixed
- Список чатов снова на всю ширину — убран 16 pt inset карточек (белые полосы по бокам).
- Чат: legacy nav bar над обоями, composer прижат к низу (без 8/11 pt зазоров).
- День/ночь: цвета пузырей с обоями возвращены к классическим Telegram (зелёные исходящие днём, градиент ночью), не iMessage-blue поверх кастомных тем.
- Галочки отправки снова видны на зелёных пузырях — цвет вернулся к `#19c700` (белый на бледно-зелёном давал контраст ~1.2:1).
- Звонки и Контакты тоже на всю ширину: у них оставался 16 pt inset карточек, убранный в списке чатов.

### Security
- **Авто MTProxy больше не включается сам.** Настройка была opt-out (дефолт `true`, в том числе в fallback декодера), поэтому при обновлении трафик уходил через случайный публичный прокси без ведома пользователя. Теперь по умолчанию выключено; у тех, кто включал вручную, ничего не меняется.
- Авто-обновление списка не перебивает вручную выбранный прокси и не включает обратно выключенный.

## [v12.9.2-3859-pre] — 2026-08-19

Pre-release: авто MTProxy — только RU у kort0881 + dubblebyte. Sideload smoke, не Latest.

### Changed
- **Авто MTProxy:** kort0881 берётся только RU-список (`proxy_ru.txt` вместо `proxy_all.txt`); добавлен [dubblebyte/free-mtproto-proxies](https://github.com/dubblebyte/free-mtproto-proxies). SoliSpirit `all_proxies.txt` без изменений. По-прежнему только доменные MTProxy (IP отбрасываются).

## [v12.9.2-3858-pre] — 2026-08-19

Pre-release: extras без обходов + время на HIG-пузырях. Sideload smoke, не Latest.

### Fixed
- **Архив с паролем:** превью из поиска и вкладка Channels больше не светят закрытые чаты; пуш при таймауте NSE не уходит с именем и текстом; Lock Now / фон закрывают и открытый архивный чат; mute на каждый аккаунт; снятие пароля не прячет папку; Archive/Unarchive в меню снова работают.
- Instant passcode только при реальном уходе в фон (Control Center больше не ломает пикеры).
- Hide Tab Bar: на iPhone Настройки остаются в шапке списка чатов; на iPad тумблер скрыт.
- Список чатов сразу перестраивается при hide-blocked / regex; «печатает» у заблокированных не светится.
- Remember last folder — отдельно на аккаунт.
- HIG: у текста/ссылок/rich-markdown снова время и галочки (tailless пузыри). Превью радиуса в настройках совпадает с чатом. Кнопки в контактах не вылезают из карточки. Заголовки списка чатов не залезают под аватар 52 pt.

## [v12.9.2-3857-pre] — 2026-08-19

Pre-release: весь интерфейс на HIG + фикс раскладки карточек. Sideload smoke, не Latest.

### Changed
- **Весь интерфейс** на том же HIG-языке, что и чаты: iOS blue `#3478F6` (таб, бейджи, send, action sheet, чекбоксы), grouped-карточки Settings/Extra (скругление 20 pt, холст чёрный / `#F2F2F7` днём), контакты и звонки — аватар 52 pt и карточки как список чатов.

### Fixed
- Компактный список чатов: аватар 52 pt больше не обрезается в строке 44 pt.
- Свайп удаления в звонках больше не прыгает на старую геометрию; info/дата/Join/чекбоксы остаются в карточке. Групповые звонки в той же карточке.
- Реакции на исходящих пузырях в day-теме — белые на синем, не leftover-зелёные Telegram.
- Release-сборка: убран неиспользуемый `bubbleStrokeColor` (из‑за него падал IPA `3856-pre`).

## [v12.9.2-3856-pre] — 2026-08-19

Pre-release: iOS Messages HIG look на все чаты. Sideload smoke, не Latest.

### Changed
- **Все чаты:** пузыри без «хвостиков», скругление 20 pt; в тёмной теме входящие `#2C2C2E`, исходящие iOS blue `#3478F6` на чёрном фоне (как Messages). Список чатов — карточка `#1C1C1E` на чёрном, аватар 52 pt, выбранная папка синей пилюлей.
- Extra и список чатов ближе к **Apple HIG** (платформенное поведение, не чужой визуал): grouped Extra с иконками Settings, стекла на disclosure, destructive «Заменить» при импорте БД.
- «Скрыть tab bar» на iPad больше не прячет панель вкладок (на iPadOS tab bar — основная навигация).
- Компактный список чатов не сжимает строки ниже 44 pt. Обычные строки чуть выше.

## [v12.9.2-3855-pre] — 2026-08-18

Pre-release: hardening extras crash paths. Sideload smoke, не Latest.

### Fixed
- iPad: Extra → экспорт/импорт БД сохранённых сообщений и шаринг вложений больше не падают из‑за `UIActivityViewController` / document picker без popover.
- Отправка фото (качество 1920/2560): не крашит на `PHImageResultIsDegradedKey` и `TGScaleImageToPixelSize`.
- Удаление / превью стикера при нулевых bounds больше не ловит `UIGraphicsGetCurrentContext()`.
- Двойной тап «править» не открывает редактор для стикеров, опросов и просроченных сообщений.
- Скрытие «Все чаты»: переключение папки не зависает на `.all`, leftover-папка убирается, пункт «Все чаты» в меню скрыт.

## [v12.9.2-3854-pre] — 2026-08-18

Pre-release: фикс белого экрана при запуске. Sideload smoke, не Latest.

### Fixed
- Запуск больше не зависает на белом экране, если чат-лист не успевает стать ready (скрытие «Все чаты» / смена папки / `switchToFilter` без completion). Через 2.5 с UI всё равно показывается.

## [v12.9.2-3853-pre] — 2026-08-18

Pre-release: Extra по разделам + фичи из Swiftgram. Sideload smoke, не Latest.

### Changed
- **Extra** больше не одна простыня. Хаб с кнопками: **Ниндзя** (сохранение удалённых/правок/медиа, фильтры, AyuForward), **Невидимка** (офлайн, прочтения, stories), **Приватность**, **Интерфейс**, **Чат**, **Сеть**.

### Added
- Скрыть вкладку «Все чаты», запоминать последнюю папку, скрыть tab bar.
- Секунды во времени сообщений, широкие посты, размер стикеров.
- Двойной тап по своему сообщению — править; быстрый перевод в меню.
- «В Избранное» и «Выбрать от автора» в контекстном меню.
- Ускорение загрузок (FetchV2) и качество исходящих фото (1280 / 1920 / 2560).

## [v12.9.2-3852-pre] — 2026-08-18

Pre-release: авто-прокси без показа серверов в списке. Sideload smoke, не Latest.

### Changed
- **Авто MTProxy** по умолчанию включён. Подобранные серверы не попадают в «Сохранённые прокси» и не светятся в настройках — в типе соединения просто «Авто». Свои вручную добавленные прокси по-прежнему видны.

## [v12.9.2-3851-pre] — 2026-08-18

Pre-release: фикс повторного включения Авто MTProxy + быстрее выбор прокси. Sideload smoke, не Latest.

### Fixed
- **Авто MTProxy:** выкл → вкл снова сразу поднимает список и активный сервер. Раньше повторная запись того же дампа отбрасывалась, `automaticServers` оставался пустым до перезапуска приложения.

### Changed
- Списки SoliSpirit и kort0881 применяются по мере прихода (не ждём оба URL). Первый живой сервер берётся сразу, RTT добирает более быстрый.
- В экране прокси в списке только свои серверы и текущий авто; пул авто не раздувает UI.

## [v12.9.2-3850-pre] — 2026-08-18

Pre-release: Auto MTProxy + фикс отправки файлов/музыки с устройства. Sideload smoke, не Latest.

### Added
- **Авто MTProxy:** opt-in подтягивание публичных списков MTProxy (SoliSpirit/mtproto и kort0881/telegram-proxy-collector), пробы RTT и переключение на самый быстрый живой сервер. Тогл в Extras и в Настройки → Данные и память → Прокси. Свои вручную добавленные прокси не затираются; выключение снимает только авто-список. Это чужие ноды: чаты они не читают, IP видят.

### Fixed
- **Files / Music picker:** отправка файлов и музыки с устройства (Files / «На iPhone») больше не пропадает молча. `startAccessingSecurityScopedResource() == false` больше не считается отказом в доступе — на iOS это часто значит, что URL уже в sandbox. Пикер вложений переведён на `.import`; при полном провале enqueue показывается ошибка вместо тишины. Также: не падать на `Int(inf)` у битого аудио, не отбрасывать имена с `%`, не оставлять несбалансированный security-scope (из‑за него следующие отправки тоже ломались).

## [v12.9.2-3846] — 2026-08-12

### Changed
- **Ads:** спонсорские / recommended сообщения отключены навсегда в клиенте (не запрашиваются и не вставляются в историю). Тогл в Extras заблокирован во «вкл».

### Also includes (from v12.9.2-3845, if that build was still in flight)
- AyuForward first-tap fix; thermal/LPM skip for proactive Save Media fetch; Liquid Glass / perf docs; per-release CHANGELOG in GitHub Release notes.

## [v12.9.2-3845] — 2026-08-12

### Fixed
- **AyuForward:** форвард noforwards / удалённых / TTL больше не падает молча с первого раза (media reference через `.message`, как у обычного forward).

### Changed
- **Save Media:** при Low Power Mode или thermal `.serious`/`.critical` не стартует opportunistic proactive download. Save Deleted / Edits и copy из кэша без изменений.

### Docs
- `docs/LIQUID_GLASS_AND_PERF.md` — что брать из Liquid Glass iOS 26 и как дальше резать «жратву».
- `docs/DEEDS.md` — опись недавних PR.
- Обновлён `docs/PERFORMANCE_AUDIT.md`.
- `CHANGELOG.md` + inject into CI release notes.

## [v12.9.2-3844] — 2026-08-11

### Fixed
- Fake-TLS SNI: восстановлены 4 нулевых байта в ClientHello DSL (регрессия «empty SNI»).
- Grid camera: снова `photo: true`, чтобы capture не крашился без `AVCapturePhotoOutput`.
- MessageSaving: mkdir Saved Attachments один раз на процесс; flush JSON при background не на main thread.

### Docs
- `docs/PERFORMANCE_AUDIT.md` — network/perf audit.

## [v12.9.2-3843] — 2026-08-11

### Fixed
- Harden MessageSaving import/export; iOS 13 document picker в ForkExtras import.
- Extras list `stableId` order / MessageSaving import-export bugs.

## Earlier

См. git history / предыдущие GitHub Releases (`v12.9.2-3842` и ниже). Новые релизы обязаны добавлять секцию `## [v…]` **перед** тегом.
