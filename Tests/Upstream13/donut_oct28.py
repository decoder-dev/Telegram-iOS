"""Donutgram commits of 2026-10-27..28, ported: approximate last seen (#120) and anonymous sticker sending (#121).
#108 (copy a photo or a frame, mp4 from Files as video) was already here. Source-text assertions; the Swift is
verified by the full Bazel build."""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


def read(path):
    return (ROOT / path).read_text(encoding='utf-8')


SETTINGS = 'submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift'
CONTROLLER = 'submodules/SettingsUI/Sources/ForkExtrasController.swift'
SHARED = 'submodules/TelegramUI/Sources/SharedAccountContext.swift'
UPLOAD = 'submodules/TelegramCore/Sources/PendingMessages/PendingMessageUploadedContent.swift'


class ApproximateLastSeen(unittest.TestCase):
    def test_setting_is_off_by_default_and_round_trips(self):
        source = read(SETTINGS)
        self.assertIn('public var approximateLastSeen: Bool', source)
        self.assertIn('self.approximateLastSeen = false', source)
        self.assertIn('decodeIfPresent(Bool.self, forKey: "approximateLastSeen") ?? false', source)
        self.assertIn('try container.encode(self.approximateLastSeen, forKey: "approximateLastSeen")', source)

    def test_row_is_in_the_profile_screen_and_wired(self):
        controller = read(CONTROLLER)
        self.assertIn('.appearanceToggle(2020,', controller)
        self.assertIn('\\.approximateLastSeen)', controller)
        self.assertIn('[55, 56, 1551, 1714, 2020, 1552, 1543, 58]', controller)
        self.assertEqual(controller.count('(2020,'), 1)
        self.assertIn('BananaApproximateLastSeen.update(enabled: settings.approximateLastSeen)', read(SHARED))

    def test_only_a_hidden_status_with_recent_activity_is_shown(self):
        source = read('submodules/TelegramCore/Sources/Arena/BananaApproximateLastSeen.swift')
        # Only "recently" is replaced; an exact or banded status from the server is never overridden.
        self.assertIn('case .recently = status', source)
        self.assertIn('guard since != 0', source)
        self.assertIn('lastActivity > since', source)
        self.assertIn('age >= 0, age < Int64(self.maximumAge)', source)
        # Switching off forgets the moment, so a later switch-on does not trust what was seen in between.
        self.assertIn('defaults.removeObject(forKey: self.sinceDefaultsKey)', source)

    def test_strings_and_refresh_follow_it(self):
        strings = read('submodules/TelegramStringFormatting/Sources/PresenceStrings.swift')
        self.assertIn('BananaApproximateLastSeen.timestamp(status: presence.status, lastActivity: presence.lastActivity, relativeTo: timestamp)', strings)
        self.assertIn('BananaApproximateLastSeen.refreshTimeout(', strings)
        manager = read('submodules/PeerPresenceStatusManager/Sources/PeerPresenceStatusManager.swift')
        self.assertIn('BananaApproximateLastSeen.refreshTimeout(', manager)


class AnonymousStickers(unittest.TestCase):
    def test_setting_is_off_by_default_and_round_trips(self):
        source = read(SETTINGS)
        self.assertIn('public var anonymousStickers: Bool', source)
        self.assertIn('self.anonymousStickers = false', source)
        self.assertIn('decodeIfPresent(Bool.self, forKey: "anonymousStickers") ?? false', source)
        self.assertIn('try container.encode(self.anonymousStickers, forKey: "anonymousStickers")', source)

    def test_row_is_in_the_media_screen_and_wired(self):
        controller = read(CONTROLLER)
        self.assertIn('.appearanceToggle(2021,', controller)
        self.assertEqual(controller.count('(2021,'), 1)
        self.assertIn('2021, 1757, 1758]', controller)
        self.assertIn('BananaAnonymousStickers.enabled = settings.anonymousStickers', read(SHARED))

    def _function(self, source, name):
        # Scope every assertion to the actual top-level production function.
        starts = list(re.finditer(r'(?m)^(?:(?:private|public|internal|fileprivate) )?func (\w+)\(', source))
        selected = [index for index, match in enumerate(starts) if match.group(1) == name]
        self.assertEqual(len(selected), 1, name)
        index = selected[0]
        end = starts[index + 1].start() if index + 1 < len(starts) else len(source)
        return source[starts[index].start():end]

    def _or_terms(self, expression, expected):
        # Reordering a disjunction is harmless; dropping, negating or replacing an
        # input or adding an AND that can disable the cache bypass is not.
        self.assertCountEqual([term.strip() for term in expression.split('||')], expected)

    def _assert_upload_privacy(self, upload, source):
        self.assertEqual(upload.count('BananaAnonymousStickers.appliesTo(file: file, peerId: peerId)'), 2)
        dispatch = self._function(upload, 'mediaContentToUpload')
        file_upload = self._function(upload, 'uploadedMediaFileContent')
        read_cache = self._function(upload, 'maybePredownloadedFileResource')
        write_cache = self._function(upload, 'maybeCacheUploadedResource')
        wire_attrs = self._function(upload, 'inputDocumentAttributesFromFileAttributes')
        compact = lambda value: ' '.join(value.split())

        # The anonymous branch must run before existing cloud-document reuse,
        # initiate a real reupload, and retain the selected file and destination.
        forced = re.search(
            r'if BananaAnonymousStickers\.appliesTo\(file: file, peerId: peerId\) \{\s*'
            r'return uploadedMediaFileContent\([^\n]*forceReupload: true,[^\n]*peerId: peerId,'
            r'[^\n]*file: file\)\s*\}', dispatch)
        self.assertIsNotNone(forced)
        self.assertLess(forced.start(), dispatch.index('if let resource = file.resource as? CloudDocumentMediaResource'))

        self.assertIn('let anonymousSticker = BananaAnonymousStickers.appliesTo(file: file, peerId: peerId)', file_upload)
        self.assertIn('let needsComposition = fileAttributesCarryVideoLayout(file.attributes)', file_upload)
        force = re.search(r'(?m)^    let forceReupload = (.+)$', file_upload)
        self.assertIsNotNone(force)
        self._or_terms(force.group(1), ['forceReupload', 'uploadAsBannedGifVideo', 'anonymousSticker', 'needsComposition'])
        self.assertRegex(file_upload, r'return maybePredownloadedFileResource\([^\n]*forceRefresh: forceReupload\)')
        self.assertEqual(read_cache.count('cachedSentMediaReference('), 1)
        self.assertIn('if forceRefresh { return .single(.localReference(reference)) } return cachedSentMediaReference(',
                      compact(read_cache))
        self.assertIn('case let .media(media, key): if !forceReupload, let file = media as? TelegramMediaFile,',
                      compact(file_upload))

        # Both forceRefresh and clearing the returned hash key matter. A forced
        # read still yields a local reference key; retaining it would overwrite
        # the ordinary sticker/GIF cache with anonymous/composited attributes.
        clear = re.search(r'(?m)^        if (.+) \{\s*referenceKey = nil\s*\}', file_upload)
        self.assertIsNotNone(clear)
        self._or_terms(clear.group(1), ['uploadAsBannedGifVideo', 'anonymousSticker', 'needsComposition'])
        after_clear = file_upload[clear.end():]
        self.assertNotRegex(after_clear, r'\breferenceKey\s*=(?!=)')
        self.assertNotIn('storeCachedSentMediaReference(', file_upload)
        self.assertEqual(file_upload.count('maybeCacheUploadedResource('), 1)
        self.assertIn('maybeCacheUploadedResource(postbox: postbox, key: referenceKey, result: result, media: mediaFile)',
                      after_clear)
        self.assertEqual(write_cache.count('storeCachedSentMediaReference('), 1)
        self.assertIn(
            'if let key = key { return postbox.transaction { transaction -> PendingMessageUploadedContentResult in '
            'storeCachedSentMediaReference(transaction: transaction, key: key, media: media) return result '
            '} |> mapError { _ -> PendingMessageUploadError in } } else { return .single(result) }',
            compact(write_cache))
        self.assertEqual(re.findall(r'cacheReferenceKey:\s*(\w+)', after_clear),
                         ['referenceKey', 'referenceKey', 'nil', 'nil'])

        # All three native uploaded-document paths (expiring, direct, album)
        # must use the same sanitized attributes. Nil becomes an actual empty
        # sticker set on the wire, without changing the emoji or mask.
        self.assertIn(
            'let uploadFileAttributes = file.attributes.map { attribute -> TelegramMediaFileAttribute in '
            'if anonymousSticker, case let .Sticker(displayText, _, maskData) = attribute { '
            'return .Sticker(displayText: displayText, packReference: nil, maskData: maskData) } '
            'return attribute }', compact(after_clear))
        self.assertEqual(upload.count('inputDocumentAttributesFromFileAttributes(uploadFileAttributes)'), 3)
        document_lines = [line for line in after_clear.splitlines() if '.inputMediaUploadedDocument(' in line]
        self.assertEqual(len(document_lines), 3)
        for line in document_lines:
            self.assertIn('attributes: inputDocumentAttributesFromFileAttributes(uploadFileAttributes)', line)
        self.assertIn('case let .Sticker(displayText, packReference, maskCoords): var stickerSet: Api.InputStickerSet = .inputStickerSetEmpty '
                      'var flags: Int32 = 0 if let packReference = packReference {', compact(wire_attrs))
        self.assertIn('attributes.append(.documentAttributeSticker(.init(flags: flags, alt: displayText, stickerset: stickerSet, maskCoords: inputMaskCoords)))',
                      wire_attrs)
        # A secret chat keeps the set: its media is not reuploaded through this path.
        self.assertIn('return self.enabled && file.isSticker && peerId.namespace != Namespaces.Peer.SecretChat', source)
        self.assertIn('case .id, .name:', source)

    def test_upload_drops_the_set_and_skips_caches(self):
        self._assert_upload_privacy(read(UPLOAD), read('submodules/TelegramCore/Sources/Arena/BananaAnonymousStickers.swift'))

    def test_upload_privacy_contract_rejects_cache_and_pack_regressions(self):
        upload = read(UPLOAD)
        source = read('submodules/TelegramCore/Sources/Arena/BananaAnonymousStickers.swift')
        # Mutation negatives exercise the checker, not a substituted product model.
        # Each changes one exact production seam and must make the contract fail.
        mutations = [
            ('mediaContentToUpload', 'if BananaAnonymousStickers.appliesTo(file: file, peerId: peerId) {',
             'if !BananaAnonymousStickers.appliesTo(file: file, peerId: peerId) {'),
            ('uploadedMediaFileContent', 'forceReupload || uploadAsBannedGifVideo || anonymousSticker || needsComposition',
             'forceReupload || uploadAsBannedGifVideo || needsComposition'),
            ('uploadedMediaFileContent', 'forceRefresh: forceReupload)', 'forceRefresh: false)'),
            ('maybePredownloadedFileResource', 'if forceRefresh {', 'if !forceRefresh {'),
            ('uploadedMediaFileContent', 'if !forceReupload, let file = media as? TelegramMediaFile,',
             'if forceReupload, let file = media as? TelegramMediaFile,'),
            ('uploadedMediaFileContent', 'if uploadAsBannedGifVideo || anonymousSticker || needsComposition {',
             'if uploadAsBannedGifVideo || needsComposition {'),
            ('uploadedMediaFileContent', 'if uploadAsBannedGifVideo || anonymousSticker || needsComposition {',
             'if uploadAsBannedGifVideo || anonymousSticker && needsComposition {'),
            ('uploadedMediaFileContent', '        var hintFileIsLarge = false',
             '        referenceKey = .file(hash: hash)\n        var hintFileIsLarge = false'),
            ('uploadedMediaFileContent', 'packReference: nil, maskData: maskData',
             'packReference: originalPack, maskData: maskData'),
            ('uploadedMediaFileContent', 'attributes: inputDocumentAttributesFromFileAttributes(uploadFileAttributes)',
             'attributes: inputDocumentAttributesFromFileAttributes(file.attributes)'),
            ('uploadedMediaFileContent', 'maybeCacheUploadedResource(postbox: postbox, key: referenceKey,',
             'maybeCacheUploadedResource(postbox: postbox, key: unfilteredKey,'),
            ('maybeCacheUploadedResource', 'if let key = key {', 'if let key = fallbackKey {'),
            ('inputDocumentAttributesFromFileAttributes', 'var stickerSet: Api.InputStickerSet = .inputStickerSetEmpty',
             'var stickerSet: Api.InputStickerSet = originalPack')
        ]
        for function, old, new in mutations:
            with self.subTest(function=function, mutation=old):
                section = self._function(upload, function)
                self.assertIn(old, section)
                mutated = upload.replace(section, section.replace(old, new, 1), 1)
                self.assertNotEqual(mutated, upload)
                with self.assertRaises(AssertionError):
                    self._assert_upload_privacy(mutated, source)
        with self.assertRaises(AssertionError):
            self._assert_upload_privacy(upload, source.replace(' && peerId.namespace != Namespaces.Peer.SecretChat', '', 1))

    def test_set_is_kept_for_the_sent_file_and_opened(self):
        apply = read('submodules/TelegramCore/Sources/State/ApplyUpdateMessage.swift')
        self.assertIn('BananaAnonymousStickers.save(originalReference, accountPeerId: accountPeerId, file: sentFile)', apply)
        self.assertIn('!sentHasReference', apply)
        self.assertIn('BananaAnonymousStickers.stickerPack(accountPeerId: params.context.account.peerId, file: file)', read('submodules/TelegramUI/Sources/OpenChatMessage.swift'))
        self.assertIn('BananaAnonymousStickers.stickerPack(accountPeerId: accountPeerId, file: file)', read('submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift'))


class ExtrasRowsWrap(unittest.TestCase):
    def test_every_extras_switch_wraps_its_title(self):
        # Russian titles run to 36 characters, wider than a switch row on a phone: a one-line row cut them with "…".
        import re
        controller = read(CONTROLLER)
        rows = re.findall(r'ItemListSwitchItem\([^\n]*', controller)
        # Most switches are one generic settingToggle row; the rest have their own builders.
        self.assertGreater(len(rows), 5)
        self.assertIn('case let .settingToggle(_, _, title, value, keyPath):', controller)
        for row in rows:
            self.assertIn('maximumNumberOfLines: 0', row)


if __name__ == '__main__':
    unittest.main()
