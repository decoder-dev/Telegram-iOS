"""Audit iteration 4 (docs/quality/full_app_audit.md): the P3 defects. Saved copies with extensions outside the probe
list, a sticker-to-video export cancelled while it finishes, the banned-GIF conversion of an empty inline result, the
inert No Call Rating Prompt description, WebSocket probe slot ownership, equalizer clipping and the voice changer of a
recording continued from a draft. Source-text checks; Swift builds in CI."""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


def read(name):
    return (ROOT / name).read_text(encoding='utf-8').replace('\r\n', '\n')


def body(source, start, end='\n    }\n'):
    text = source[source.index(start):]
    return text[:text.index(end)]


class SavedCopyExtensions(unittest.TestCase):
    def test_copies_are_saved_with_an_extension_that_is_probed(self):
        source = read('submodules/TelegramCore/Sources/MessageSaving/MessageSavingAttachments.swift')
        known = re.search(r'private static let knownExtensions: \[String\] = \[(.*?)\]', source, re.S).group(1)
        extensions = re.findall(r'"(\w+)"', known)
        for ext in ['mov', 'heif', 'apk', 'bin']:
            self.assertIn(ext, extensions)
        self.assertEqual(extensions, [ext.lower() for ext in extensions])
        destination = body(source, '    private static func destinationURL(')
        self.assertIn('let sourceExtension = (source as NSString).pathExtension.lowercased()', destination)
        self.assertIn('if knownExtensions.contains(sourceExtension) {', destination)
        probe = body(source, '    private static func firstFile(withBase base: String, in directory: URL) -> String? {')
        self.assertIn('ext.uppercased()', probe)


class StickerVideoExport(unittest.TestCase):
    def test_cancel_leaves_a_finishing_writer_alone(self):
        source = read('submodules/TelegramUI/Sources/ChatController+ForkStickerMedia.swift')
        self.assertLess(source.index('let _ = finishing.swap(true)'), source.index('writer.finishWriting {'))
        cancel = source[source.index('        return ActionDisposable {\n            let _ = cancelled.swap(true)'):]
        self.assertLess(cancel.index('if finishing.with({ $0 }) {\n                    return\n                }'), cancel.index('writer.cancelWriting()'))


class BannedGifVideo(unittest.TestCase):
    def test_empty_inline_result_gives_up_at_once(self):
        source = read('submodules/TelegramCore/Sources/PendingMessages/ForkBannedGifVideo.swift')
        convert = source[source.index('private func forkLocalGifVideo('):]
        self.assertLess(convert.index('if file.resource is EmptyMediaResource || VideoRawExportPolicy.requiresComposition(reference) {\n        return .single(nil)\n    }'), convert.index('let signal'))


class CallRating(unittest.TestCase):
    def test_footer_says_what_the_switch_does(self):
        source = read('submodules/SettingsUI/Sources/ForkExtrasController.swift')
        footer = source[source.index('.designFooter(2456,'):]
        footer = footer[:footer.index('\n')]
        self.assertIn('Telegram does not ask to rate calls at the moment', footer)
        self.assertNotIn('No quality rating sheet after a call.', footer)


class WebSocketProbe(unittest.TestCase):
    def test_only_the_probe_reports_its_outcome(self):
        source = read('submodules/TelegramCore/Sources/Network/MTWebSocketConnectionInterface.swift')
        self.assertNotIn('isProbing', source)
        self.assertIn('func shouldAttemptWebSocket() -> (allowed: Bool, probeToken: Int?) {', source)
        self.assertIn('if state.probeToken == probeToken {', body(source, '    func abortProbe(probeToken: Int?) {'))
        self.assertIn('if state.probeToken != nil, state.probeToken == probeToken {', source)
        self.assertNotIn('abortProbe()', source)
        self.assertNotIn('recordAllEndpointsFailed()\n', source.replace('state.policy.recordAllEndpointsFailed()', ''))
        network = read('submodules/TelegramCore/Sources/Network/Network.swift')
        self.assertIn('fallbackCoordinator: activeFallbackCoordinator, probeToken: decision?.probeToken)', network)


class Equalizer(unittest.TestCase):
    def test_int16_path_is_limited_like_the_float_path(self):
        source = read('submodules/ForkVoiceDSP/Sources/ForkVoiceDSP.c')
        int16 = source[source.index('void ForkAudioEqualizerProcessInt16('):source.index('void ForkAudioEqualizerProcessFloat(')]
        self.assertIn('fv_float_to_int16(fv_soft_limit(fv_eq_run(equalizer, c, (float)frame[c] * scale)))', int16)


class VoiceChangerResume(unittest.TestCase):
    def test_a_continued_recording_keeps_its_voice(self):
        recorder = read('submodules/TelegramUI/Sources/ManagedAudioRecorder.swift')
        self.assertIn('let voiceChangerState = resumeData.flatMap { ForkVoiceChanger.recordedState(resumeData: $0.resumeData) } ?? ForkVoiceChanger.current', recorder)
        self.assertIn('stateDict[ForkVoiceChanger.resumeDataKey] = ForkVoiceChanger.resumeDataValue(self.voiceChangerState)', recorder)
        changer = read('submodules/TelegramUI/Sources/ForkVoiceChanger.swift')
        self.assertIn('static func makeRecorderEffect(state: State) -> ForkVoiceRecorderEffect? {', changer)
        self.assertNotIn('self.params(for: self.current)', changer)


class ChatListVisibleRowsFrameWork(unittest.TestCase):
    """Scroll hot-path source contracts, not a frame-rate or device performance claim."""
    PAGE = 'submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2PageView.swift'

    def _assert_frame_contract(self, source):
        for signature in ('    func visibleRowsMaybeChanged(', '    private func updateScrollIndicator(rows:',
                          '    func hasItemsToBeRevealed()', '    private func loadedRows()',
                          '    private func didApply(', '    private func scheduleVisibleRowsRefresh()'):
            self.assertIn(signature, source)
        visible = body(source, '    func visibleRowsMaybeChanged(')
        indicator = body(source, '    private func updateScrollIndicator(rows:')
        hidden = body(source, '    func hasItemsToBeRevealed()')
        loaded = body(source, '    private func loadedRows()')
        applied = body(source, '    private func didApply(')
        refresh = body(source, '    private func scheduleVisibleRowsRefresh()')
        # One new, synchronous presented-row snapshot per offset report; never
        # cache it across data generations or motion. The indicator uses it too.
        self.assertEqual(visible.count('self.loadedRows()'), 1)
        self.assertIn('self.updateScrollIndicator(rows: rows, layout: layout)', visible)
        self.assertLess(visible.index('let rows = self.loadedRows()'), visible.index('self.updateScrollIndicator(rows: rows'))
        self.assertEqual(loaded.count('coreList.presentedFrame(of: view)'), 1)
        self.assertIn('coreList.loadedItemView(at: index)', loaded)
        self.assertNotIn('itemNode', loaded)
        self.assertNotIn('self.loadedRows()', indicator)
        self.assertNotIn('.filter {', visible)
        self.assertNotIn('.filter {', indicator)
        self.assertIn('row.frame.height > 0.0 && row.frame.intersects(viewport)', visible)
        self.assertIn('rows.first(where: isVisible)?.index', visible)
        self.assertIn('rows.last(where: isVisible)?.index', visible)
        self.assertIn('if !force && range == self.lastVisibleRange {', visible)
        self.assertIn('for row in rows where isVisible(row)', visible)
        self.assertLess(visible.index('if !force && range == self.lastVisibleRange {'), visible.index('for row in rows where isVisible(row)'))
        # Protect the exact previous counter/story/archive effects, including a
        # forced data refresh when identities change at unchanged row indices.
        self.assertIn('chatListV2CountsHiddenRow(index: row.index, firstVisible: first, lastVisible: last)', visible)
        self.assertIn('state.hiddenItemShouldBeTemporaryRevealed = false', visible)
        self.assertIn('viewTracker.refreshStoryStatsForPeerIds(peerIds: refreshStoryPeerIds)', visible)
        self.assertIn('viewTracker.updateVisibleMessageCounters(context: self.messageCounterContext, threads: messageCounterThreads)', visible)
        self.assertIn('self.scheduleVisibleRowsRefresh()', applied)
        self.assertIn('guard !self.visibleRowsRefreshScheduled else {', refresh)
        self.assertLess(refresh.index('self.visibleRowsRefreshScheduled = true'), refresh.index('DispatchQueue.main.async'))
        self.assertIn('self.visibleRowsMaybeChanged(force: true)', refresh)
        self.assertLess(refresh.index('self.visibleRowsRefreshScheduled = false'), refresh.index('self.visibleRowsMaybeChanged(force: true)'))
        # Hidden-item eligibility is about loaded rows, not their animated frame.
        self.assertNotIn('loadedRows()', hidden)
        self.assertNotIn('presentedFrame(', hidden)
        self.assertIn('currentState.hiddenItemShouldBeTemporaryRevealed', hidden)
        self.assertIn('coreList.loadedItemView(at: index) != nil', hidden)
        self.assertIn('peerEntry.threadInfo?.isHidden == true', hidden)
        self.assertIn('data.hiddenByDefault', hidden)
        # Preserve the old indicator geometry, visibility and fade, but do not
        # mutate the view or CA animation again if the same state is already set.
        self.assertIn('$0.frame.height > 0.0 && $0.frame.maxY >= layout.insets.top', indicator)
        self.assertIn('$0.frame.height > 0.0 && $0.frame.minY <= layout.size.height - layout.insets.bottom', indicator)
        self.assertIn('if self.scrollIndicator.frame != frame {', indicator)
        self.assertIn('if self.scrollIndicator.isHidden {', indicator)
        self.assertIn('else if !self.scrollIndicator.isHidden {', indicator)
        self.assertIn('if self.listView.isMoving && self.scrollIndicator.alpha != 1.0 {', indicator)
        self.assertIn('self.scrollIndicator.layer.removeAnimation(forKey: "opacity")', indicator)
        self.assertIn('self.scheduleScrollIndicatorHide()', indicator)
        fade = body(source, '    private func scheduleScrollIndicatorHide()')
        self.assertIn('timeInterval: 0.1, repeats: false', fade)
        self.assertIn('self.scrollIndicator.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3)', fade)

    def test_single_frame_snapshot_and_preserved_effects(self):
        self._assert_frame_contract(read(self.PAGE))

    def test_frame_contract_detects_reintroduced_work_and_lost_effects(self):
        source = read(self.PAGE)
        mutations = [
            ('self.updateScrollIndicator(rows: rows, layout: layout)', 'self.updateScrollIndicator()'),
            ('let rows = self.loadedRows()\n        self.updateScrollIndicator(rows:', 'let rows = self.loadedRows()\n        let duplicate = self.loadedRows()\n        self.updateScrollIndicator(rows:'),
            ('let top = rows.first(where:', 'let top = self.loadedRows().first(where:'),
            ('if !force && range == self.lastVisibleRange {', 'if false {'),
            ('for row in rows where isVisible(row) {', 'for row in rows {'),
            ('chatListV2CountsHiddenRow(index: row.index, firstVisible: first, lastVisible: last)', 'row.frame.height > 0'),
            ('viewTracker.updateVisibleMessageCounters(context: self.messageCounterContext, threads: messageCounterThreads)', 'viewTracker.ignoreVisibleMessageCounters()'),
            ('guard !self.visibleRowsRefreshScheduled else {', 'guard self.visibleRowsRefreshScheduled else {'),
            ('self.visibleRowsMaybeChanged(force: true)', 'self.visibleRowsMaybeChanged(force: false)'),
            ('// Overscroll-action checks need only', 'let redundantFrames = self.loadedRows()\n        // Overscroll-action checks need only'),
            ('if self.scrollIndicator.frame != frame {', 'if true {'),
            ('if self.listView.isMoving && self.scrollIndicator.alpha != 1.0 {', 'if self.listView.isMoving {'),
        ]
        for old, new in mutations:
            with self.subTest(mutation=old):
                self.assertIn(old, source)
                with self.assertRaises(AssertionError):
                    self._assert_frame_contract(source.replace(old, new, 1))

    def test_same_geometry_with_one_snapshot_on_crossing_rows(self):
        # Deterministic reference comparison of the previous and new selection
        # algorithms, not actual Swift/UI timing. Include collapsed hidden rows,
        # overscroll and non-monotonic presented frames during reordering.
        import random
        rng = random.Random(4855)
        for _ in range(1000):
            top = rng.randint(0, 150)
            bottom = rng.randint(400, 900)
            rows = [(i, rng.randint(-600, 1100), rng.choice([0, 1, 15, 44, 120])) for i in range(rng.randint(0, 160))]
            def intersects(row):
                _, y, h = row
                return h > 0 and y + h > top and y < bottom
            def positive(row):
                return row[2] > 0
            old_visible = [row for row in rows if intersects(row)]
            old_positive = [row for row in rows if positive(row)]
            old_range = (old_visible[0][0], old_visible[-1][0]) if old_visible else None
            old_indicator = (next((r for r in old_positive if r[1]+r[2]>=top), None),
                             next((r for r in reversed(old_positive) if r[1]<=bottom), None))
            new_first = next((row for row in rows if intersects(row)), None)
            new_last = next((row for row in reversed(rows) if intersects(row)), None)
            new_range = (new_first[0], new_last[0]) if new_first and new_last else None
            new_indicator = (next((r for r in rows if positive(r) and r[1]+r[2]>=top), None),
                             next((r for r in reversed(rows) if positive(r) and r[1]<=bottom), None))
            self.assertEqual(new_range, old_range)
            self.assertEqual(new_indicator, old_indicator)
            self.assertEqual([row for row in rows if intersects(row)], old_visible)


if __name__ == '__main__':
    unittest.main()
