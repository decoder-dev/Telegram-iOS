# Chat list and tab bar visual checks

Record each gesture with the simulator procedure in [AGENTS.md](../../AGENTS.md). Compare timestamped frames with the expected motion below. Check light and dark appearances on a narrow phone, a phone with Dynamic Island and a resizable iPad window. Repeat with English, Russian and Arabic, at default and accessibility text sizes.

1. Disconnect and reconnect while Chats is visible. The 22 pt spinner stays 6 pt from the text on its leading side. Where two lines fit, a long status can wrap. The text and spinner fade together over 150 ms. Reverse the connection state mid-transition. Check for duplicate labels, overlap with Edit or Proxy, and stale spinner frames. VoiceOver should read the entire status once.
2. Scroll down then reverse direction. The floating bar, labels and badges move together over a 300 ms spring. The last row stays under the finger. Turn on VoiceOver or Reduce Motion while collapsed. The bar should expand without another scroll. With Reduce Motion on, check that selecting a tab does not lift the lens or play an icon animation.
3. Rotate in both directions, resize the iPad window, select chats and open search with a keyboard. Check both ends of the bar and edit toolbar against safe areas. Verify the side strip remains reachable and the keyboard clears the active search field.
4. Toggle Reduce Transparency with the bar visible. Check the opaque background, selected tab contrast and search button in both themes. Turn the setting off and confirm the glass returns without duplicate icons.
5. Under BananaGram → Tab Bar, toggle Contacts, Calls and the wide layout. Open Tab Bar Search and change placement. Compare both previews to the live bar. Hide the bar on iPhone, then enlarge text. The hidden message must fit and the next section must stay clear. Check that VoiceOver reads the preview as a single summary.
6. Open the existing settings paths `bananagram/tabbar/1505` and `bananagram/tabbar/1506`. Both should reach Tab Bar Search and highlight the matching switch without changing it.

### Connection, search and recording regressions

- With and without an app passcode, disconnect Wi-Fi and cellular. Look for a stationary offline icon. After five seconds tap the icon to open Connection Check. With a passcode, tapping the text should still lock the app. Restore connectivity before five seconds and verify no stale shortcut appears. Repeat in RTL with a proxy.
- Scroll the chat list, open search and cancel a slow query. Check the original scroll position, loupe and keyboard. Repeat with Reduce Motion, large text and a long localized Cancel label. A query finishing within 200 ms should never flash a spinner.
- In landscape, reply and edit with a multiline draft. Check that the last visible line clears the keyboard. Lock a recording, background and return, resume and rapidly switch cameras. Verify the preview, duration and saved audio on device.
- Swipe the mini-player during rotation. Check the track and playback controls with VoiceOver. Compare menus with Reduce Transparency enabled. On hardware, toggle interaction haptics, switch tabs and lock a recording. Record frame timing on 60 Hz and 120 Hz devices with Low Power Mode off and on.

### Interrupted transitions

- On both chat list implementations, start a remote search, cancel before the spinner appears and immediately reopen within 600 ms. Repeat with the spinner visible. Check that the new field stays editable after the previous dismissal completes and that an empty query shows the loupe. Repeat with Reduce Motion.
- Rotate during the first half-second of round-video capture. Confirm the preview and progress ring settle together inside the new safe area.
- While recording, toggle Low Power Mode and Reduce Motion independently. The red dot stays solid while either setting is on and resumes pulsing when both are off. Check that the dot stays hidden in editing mode.
- At the largest text size, check that the player title clears the scrubber and that VoiceOver still reads the artist. Reduce text size and verify the second line returns.
- While the connection shortcut is available, switch app language between English and Russian. Verify the VoiceOver hint follows the new language.

### Network status with stories

Record with stories collapsed and expanded. Disable connectivity, restore it, then repeat while scrolling. Compare with a list without stories.

- Offline should show a stationary Wi-Fi slash. On reconnect the ring takes the same 22 pt slot. Returning directly from offline to online should never flash a rotating ring.
- Connecting and Updating should crossfade at full text size in about 160 ms, with at most two labels on screen. Under Reduce Motion the new label appears immediately. Check a narrow layout with a passcode and long Russian labels.
- After five seconds tap the indicator to reach Connection Check. The adjacent lock, stories and navigation buttons should retain their actions. Restoring connectivity should immediately disable the shortcut.

### Interrupted chat transitions

Record a narrow phone in portrait and landscape. Repeat with Bold Text and the largest chat font, then with Reduce Motion and Reduce Transparency.

- Open a reply, switch to editing, and drag the keyboard down and back up mid-transition. Both preview lines should fit without obscuring the composer. VoiceOver should skip the outgoing panel and offer actions on the current preview.
- Swipe a message, sticker, animated sticker and video note. Release at the first haptic, then repeat just short of it. Only the first gesture should open a reply. Cancel a sheet drag through a system interruption and check that the sheet remains usable. Try the VoiceOver escape gesture.
- Open reactions with the keyboard visible. Move across reactions and check for redundant expansion feedback. Update a menu action while the menu is visible and verify its icon, enabled state and VoiceOver traits.
- Quickly open and close a photo several times. Check for flashing controls and missing thumbnails. With Reduce Motion, expect a fade. Check that long RTL titles leave room for the status icon.
- On 60 Hz and ProMotion devices, use Instruments Animation Hitches and Allocations for 20 repetitions of the same sequence. Compare hitches and retained gallery, menu and panel instances against the previous build after returning to the chat.

### Search filters and accent contrast

- In Russian, record opening search with the Posts badge visible at 320, 393 and 430 pt. At rest the initial row should end between filters when two fit. Scroll to the last filter, select it, rotate and return. The selected label and badge should stay together. Repeat after the badge disappears and with compact folders enabled.
- In a dark theme with a pale yellow accent, compare muted and unmuted folder counts before and after a swipe. Digits should remain legible on both backgrounds. Check that the unselected bottom titles match their template icons.
- Select an attachment, then switch between light and dark appearances. The plane and checkmark should use the foreground paired with the solid send background. Verify that the icon stays centered through the change and does not scale with Reduce Motion.

### Caption and forwarding checks before release

- With a hardware keyboard attached, deselect all recipients and press Return. Verify that forwarding stays disabled and VoiceOver announces the disabled state. Select a recipient and check that Return submits once.
- Place the caption above and below a photo. Record typing through a line break and swapping emoji and text keyboards on a narrow phone. The send control, counter and field should move together without jumping to the top. Repeat with a star price.
- Try the exact caption limit and one character beyond it, including a multi-scalar emoji. Check normal, silent, scheduled and when-online delivery in a test chat. Over-limit text must remain editable without submission. Under Reduce Motion the field should not shake.
- Swipe VoiceOver focus through folders and horizontally scrolling search results. The focus frame should track the full tappable slot, including its badge, as the row scrolls.

### Playback header and message actions

Review labelled video frames in light and dark appearance. Compare the resting frames with the matching screenshots.

- In `round-video-playback`, compare the muted preview before the tap with the expanded circle. Confirm that the preview moves without the player header. Then wait for half a second of audible playback before tapping Pause in the mini-player. Check that the button changes to Play and stays there after navigating back. On returning to Chats, the controls and glass should move together with the navigation header. During the roughly 300 ms transition there should be no detached buttons, clipped progress line or overlap with the first row. Closing the player should restore the list position in one motion without opening the full player.
- Hold the words of the incoming message and the edited reply with the keyboard open. Reply, Copy and the reaction strip should appear together on the first hold without a separate selection toolbar flashing first. Check the timestamp path after choosing a reaction.
- In `keyboard-sticker-switch`, compare the first and fifth return to the keyboard. The same two lines must stay visible, the bottom edge must track the keyboard through each transition and the final position must settle without a second jump.
- Repeat with Reduce Motion and large text on a device. Check VoiceOver order and long press on playback speed separately. Screenshots cannot establish those results.

### Floating search and playback

In both appearances, the inactive search field should be one capsule with no square fill or hairline beneath it. During the 550 ms upward drag it folds with the header. Reverse the drag to restore it. The tab backing should follow the lens through the 300 ms resize without a second outline or a trailing rectangle. With playback visible, check that the track has rounded ends, 3 pt below it and at least 2 pt between it and the last text line. A visible player should leave 8 pt to the list. There should be no extra gap once it closes. In increased contrast or reduced transparency, the resting search field should use the plain fill.

### Conversation controls

Record the reply, forward and attachment flows in light and dark. During keyboard presentation the preview, accent line and dismiss control should travel with the composer and settle without a second outline. At rest both preview lines should be visible with no microphone teaching bubble covering them. The 44 pt close target should stay clear of the editable text. Dismissing a reply should remove the preview together with its tint and leave the typed draft in place. Check pinned content against patterned wallpaper and repeat on the narrow phone, with large text and increased contrast.

## Customization

Review indexed frames of both customization recordings against the static theme captures.
Expect aligned swatches and text as the theme changes, a single trailing checkmark
on the rendered choice, and the same neutral choice after relaunch. Check the distinct
BananaGram group and text wrapping at large type. A startup frame is not a selection.

## Saved messages in a peer profile

Compare the indexed opening frames for saved-profile-light and saved-profile-dark.
The profile and its tabs should enter together. Once the forwarded message appears,
its header and content must stay below the Saved tab without bouncing into the
contact actions. The original profile captures should retain their previous gap.

### Saved palette previews

Compare customLight and customDark customization captures to their respective reply
screens. The outgoing sample should show the saved gold or purple gradient and
the selected row should remain aligned with the other swatches. During a switch,
the preview and selected row must agree once the transition settles. Open a local
and a cloud theme separately, including under automatic night mode. Expect one
selected custom row above Classic. Tapping it opens the theme picker. Return to
a built-in theme and verify the custom row disappears without a blank cell.

### Favorites, search and playback transitions

In light and dark Extras, hold the Calls Tab label. Expect the link sheet with
Add to Favorites and Copy. The switch must keep its value. After pinning, open
Favorites and capture the menu. Tap Calls Tab and check that the list scrolls
to the setting. Unpin it and verify the empty help text on a fresh account.

In a folder search, combine peer and date filters and switch panes. Expect
one token per active filter and the same query. Clear one token and verify
the other remains. In a normal chat, choose Audio after Gallery in Input and
Sending, then verify the order. Editing an attachment must retain the original
allowed items. Reset to Default.

Swipe the mini-player back at the first item and forward at the last. Expect
no track change. Reverse a drag midway and check that the speed button fades
back without flashing. With Reduce Motion enabled, expect no scaling of the
send and keyboard expansion buttons and no sliding of the profile music strip.

### QA 98 folder menu and switches

Hold the upper Contacts folder. All actions, including Show Unread, should
open below the tab and settle clear of the status bar. Bottom folders open
upward. No action may cross the safe bounds. During the Simple Settings push
and the scroll to Message Bookmarks with Tags, wait for the row to stop moving.
One tap should change the thumb and the accessible value once. Confirm that
the mode survives reopening and that the existing draft survives Reply Later.
