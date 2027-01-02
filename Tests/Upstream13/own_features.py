"""Regression contracts for fork behavior across the upstream 13 migration."""
import os
import pathlib
import re
import unittest
import shutil
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]

def read(path):
    return (ROOT / path).read_text(encoding='utf-8')

class ForkIntegration(unittest.TestCase):
    def test_composer_paste_is_the_pre_telegram13_clipboard_path(self):
        # The clipboard behaves as before the Telegram 13 merge: system paste, no markdown-on-paste,
        # no RTF latch to the native editor, and pasted media wins over the default text paste.
        panel = read('submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift')
        body = panel.split('public func chatInputTextNodeShouldPaste()', 1)[1].split('public func handlePastedMedia', 1)[0]
        self.assertNotIn('pastedMarkdownParser', body)
        self.assertNotIn('rtfRequiresNativeRichInput', body)
        self.assertNotIn('pasteboard.string, !text.isEmpty', body)
        self.assertIn('RichTextEditorClipboard.fragmentUTI', body)
        self.assertIn('if self.pasteRichFragmentFromPasteboard() { return false }', body)
        self.assertIn('if self.handlePastedMedia(perform: true) {', body)
        view = read('submodules/TelegramUI/Components/Chat/ChatInputTextNode/ChatInputTextViewImpl/Sources/ChatInputTextViewImpl.m')
        paste = view.split('- (void)paste:(id)sender', 1)[1].split('- (NSArray *)keyCommands', 1)[0]
        self.assertIn('_shouldPaste == nil || _shouldPaste()', paste)
        self.assertNotIn('insertText', paste)
        self.assertIn('[super paste:sender]', paste)

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift unavailable locally; actual clipboard representation fallback executes in macOS CI')
    def test_actual_clipboard_falls_back_from_empty_rich_data(self):
        source = read('submodules/TelegramUI/Components/RichTextEditor/Sources/RichTextEditorUIKit/Canvas/DocumentCanvasView+Clipboard.swift')
        body = source[source.index('    func fragment(fromPasteboard'):source.index('    /// A multi-paragraph fragment')]
        fixture = r'''import Foundation
struct Document { var blocks: [String] }
protocol TextPasteboard { var string: String? { get }; func data(forPasteboardType: String) -> Data?; func contains(pasteboardTypes: [String]) -> Bool }
struct Pasteboard: TextPasteboard {
    var string: String?
    var values: [String: Data] = [:]
    func data(forPasteboardType type: String) -> Data? { values[type] }
    func contains(pasteboardTypes: [String]) -> Bool { pasteboardTypes.contains { values[$0] != nil } }
}
enum DocumentCodec {
    static func decode(_ data: Data) throws -> Document {
        Document(blocks: data == Data("rich".utf8) ? ["rich"] : [])
    }
}
enum RTFImport { enum ParagraphSpacing { case ignored, blankLinesBetweenBodyParagraphs } }
enum RTFConversion {
    static var lastSpacing: RTFImport.ParagraphSpacing?
    static func fragment(fromRTF data: Data, paragraphSpacing: RTFImport.ParagraphSpacing) -> Document? {
        lastSpacing = paragraphSpacing
        if data == Data("valid".utf8) { return Document(blocks: ["formatted"]) }
        return data.isEmpty ? Document(blocks: []) : nil
    }
}
class DocumentCanvasView {
    static let richTextFragmentUTI = "rich"
    let hostCopyPasteboardTypes = ["host"]
    func plainTextFragment(_ text: String) -> Document { Document(blocks: [text]) }
''' + body + r'''}
let view = DocumentCanvasView()
let text = "Привет 🍌\nsecond line"
for type in ["rich", "public.rtf", "com.apple.flat-rtfd"] {
    for data in [Data(), Data("invalid".utf8)] {
        precondition(view.fragment(fromPasteboard: Pasteboard(string: text, values: [type: data]))?.blocks == [text])
    }
}
precondition(view.fragment(fromPasteboard: Pasteboard(string: text, values: ["rich": Data("rich".utf8)]))?.blocks == ["rich"])
precondition(view.fragment(fromPasteboard: Pasteboard(string: text, values: ["rich": Data(), "public.rtf": Data("valid".utf8)]))?.blocks == ["formatted"])
precondition(RTFConversion.lastSpacing == .blankLinesBetweenBodyParagraphs)
precondition(view.fragment(fromPasteboard: Pasteboard(string: text, values: ["host": Data(), "public.rtf": Data("valid".utf8)]))?.blocks == ["formatted"])
precondition(RTFConversion.lastSpacing == .ignored)
precondition(view.fragment(fromPasteboard: Pasteboard(string: nil)) == nil)
precondition(view.fragment(fromPasteboard: Pasteboard(string: "")) == nil)
print("Actual clipboard reader: empty/invalid rich fallback and representation priority passed")
'''
        self.run_swift_fixture(fixture)

    def test_hidden_tabs_keep_settings_and_a_back_route(self):
        chats = read('submodules/ChatListUI/Sources/ChatListController.swift')
        self.assertIn('combineLatest(peerStatus, accountPeer, appearanceChanges, hiddenTabBar)', chats)
        self.assertIn('tabBarHidden, !stateAndFilterId.state.editing, !isReorderingTabs', chats)
        self.assertIn('root.openSettings(edit: false)', chats)
        root = read('submodules/TelegramUI/Sources/TelegramRootController.swift')
        body = root.split('public func openSettings(edit:', 1)[1].split('public func openBirthdaySetup', 1)[0]
        self.assertIn('immediateForkExtrasSettings.hideTabBar', body)
        self.assertIn('self.pushViewController(settings, animated: true)', body)
        self.assertLess(body.index('self.pushViewController(settings'), body.index('rootTabController.selectedIndex'))
        header = read('submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift')
        # Official 13.1 builds the sets in peerInfoNavigationButtonSets and owns the back button; Settings opened from
        # a previous screen keeps the back route by dropping the QR button from the left sets.
        self.assertIn('if self.isSettings && self.controller?.previousItem != nil {', header)
        self.assertIn('navigationSets.normal.left.removeAll(where: { $0 == .qrCode })', header)

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift unavailable locally; document-picker delegate executes in macOS CI')
    def test_actual_picker_completes_selection_once(self):
        source = read('submodules/LegacyMediaPickerUI/Sources/LegacyICloudFilePicker.swift')
        body = source[source.index('private final class LegacyICloudFileController'):source.index('public enum LegacyICloudFilePickerMode')]
        # The host controller and DocumentPickerPresentation (upstream 13.1.3's lost-picker fix) come with stubs of the
        # UIKit they touch; DocumentPickerPresentation is compiled from its own source.
        presentation = read('submodules/LegacyMediaPickerUI/Sources/DocumentPickerPresentation.swift')
        presentation = '\n'.join(line for line in presentation.splitlines() if not line.startswith('import '))
        fixture = r'''import Foundation
class Logger { static let shared = Logger(); func log(_ tag: String, _ text: String) {} }
enum LegacyControllerPresentation { case modal }
class PresentationTheme {}
class UIView { var window: AnyObject? }
class UIViewController {
    var presentingViewController: UIViewController?
    var viewIfLoaded: UIView?
}
func CACurrentMediaTime() -> Double { 0 }
enum UIScene { static let didActivateNotification = Notification.Name("UISceneDidActivateNotification") }
class LegacyController {
    var hasSparseContainerView = false
    init(presentation: LegacyControllerPresentation, theme: PresentationTheme?) {}
    required init(coder: NSCoder) {}
    func bind(controller: UIViewController) {}
}
final class DocumentPickerHostView: UIView { var passesTouchesThrough: (() -> Bool)? }
final class DocumentPickerHostViewController: UIViewController { let hostView = DocumentPickerHostView() }
class UIDocumentPickerViewController: UIViewController {}
protocol UIDocumentPickerDelegate: AnyObject {}
''' + presentation + '\n' + body + r'''
let picker = UIDocumentPickerViewController()
let first = URL(fileURLWithPath: "/tmp/first.zip"), second = URL(fileURLWithPath: "/tmp/second.zip")
var results: [[URL]] = []
private let delegate = LegacyICloudFileController(presentation: .modal, theme: nil, completion: { results.append($0) })
delegate.documentPicker(picker, didPickDocumentsAt: [first, second])
delegate.documentPicker(picker, didPickDocumentAt: first)
delegate.documentPickerWasCancelled(picker)
precondition(results == [[first, second]])
var cancelled: [[URL]] = []
private let cancelDelegate = LegacyICloudFileController(presentation: .modal, theme: nil, completion: { cancelled.append($0) })
cancelDelegate.documentPickerWasCancelled(picker)
cancelDelegate.documentPicker(picker, didPickDocumentsAt: [first])
precondition(cancelled == [[]])
print("Document picker: actual completion-once delegate passed")
'''
        self.run_swift_fixture(fixture)

    def test_file_preparation_coordinates_reads_with_timeout_and_partial_error(self):
        resource = read('submodules/ICloudResources/Sources/ICloudResources.swift')
        body = resource.split('public func iCloudFileDescription(', 1)[1].split('private final class SecurityScopedAccess', 1)[0]
        self.assertNotIn('NSMetadataQuery', body)
        self.assertIn('NSFileAccessIntent.readingIntent(with: url', body)
        self.assertIn('descriptionWithUrl(intent.url)', body)
        self.assertIn('coordinator.cancel()', body)
        self.assertIn('timeout.schedule(deadline: .now() + 120.0)', body)
        self.assertIn('guard !finished.swap(true) else { return }', body)
        menu = read('submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift')
        body = menu.split('func presentICloudFileGallery(', 1)[1]
        self.assertIn('results.compactMap({ $0 }).count == results.count', body)
        self.assertIn('enqueueMediaMessageDisposable.set(nil)', body)
        self.assertIn('afterDisposed { [weak progress]', body)
        self.assertIn('attachmentController.dismiss(animated: true, completion:', menu)
        picker = read('submodules/LegacyMediaPickerUI/Sources/LegacyICloudFilePicker.swift')
        self.assertIn('controller.retainedPickerDelegate = legacyController', picker)
        # The outcome is delivered once (DocumentPickerPresentation.finish(), the port of upstream's lost-picker fix),
        # however many of the delegate, the lost-picker check and a touch on the host report it.
        body = picker.split('private func finish(urls: [URL], source: String) {', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('if self.pickerPresentation.finish() {', body)
        self.assertIn('self.completion(urls)', body)
        self.assertIn('self.finish(urls: urls, source: "didPickDocumentsAt")', picker)
        self.assertIn('self.finish(urls: [url], source: "didPickDocumentAt")', picker)
        self.assertIn('self.finish(urls: [], source: "lost picker")', picker)
        self.assertNotIn('self.completion(', picker.split('private func finish(urls:', 1)[0].split('class LegacyICloudFileController', 1)[1])
        presentation = read('submodules/LegacyMediaPickerUI/Sources/DocumentPickerPresentation.swift')
        self.assertIn('if self.isFinished {\n            return false', presentation)
        self.assertIn('static let presentationDelayLimit: Double = 4.0', presentation)
        self.assertIn('return self.now() >= requestTime + DocumentPickerPresentation.presentationDelayLimit', presentation)
        picker_host = read('submodules/LegacyMediaPickerUI/Sources/LegacyICloudFilePicker.swift')
        self.assertIn('DocumentPickerPresentation.presentationDelayLimit + 0.1', picker_host)

    def test_ghost_restore_reconciles_deleted_counts_and_account_exceptions(self):
        source = read('submodules/TelegramCore/Sources/Arena/BananaGhostLocalRead.swift')
        body = source.split('private func bananaRestoreServerReadState(', 1)[1].split('/// Call before an explicit read', 1)[0]
        self.assertIn('return false', body)
        self.assertNotIn('return read.readCount != nil', body)
        self.assertIn('Int32(clamping:', body)
        self.assertIn('ForkGhostModeSettings.isException(accountPeerId: accountPeerId, peerId: peerId)', source)
        sync = read('submodules/TelegramCore/Sources/State/ManagedSynchronizePeerReadStates.swift')
        self.assertNotIn('hidesReadReceipts == self.ghostHidesReadReceipts', sync)

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift unavailable locally; glow geometry executes in macOS CI')
    def test_actual_glow_fades_inside_row_boundaries(self):
        source = read('submodules/AvatarNode/Sources/AvatarNode.swift')
        start = source.index('func avatarGlowMaskStops(')
        function = source[start:source.index('\n}', start) + 2]
        fixture = 'import Foundation\n' + function + r'''
for height in [1.0, 32.0, 52.0, 80.0, 120.0] {
    for lower in [-50.0, 0.0, 1.0, 12.0, 52.0, 150.0] {
        for upper in [-20.0, 0.0, 32.0, 52.0, 80.0, 200.0] {
            let stops = avatarGlowMaskStops(height: height, lowerBound: lower, upperBound: upper)
            precondition(stops.count == 4 && stops == stops.sorted())
            precondition(stops.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
            let lo = max(0, min(height, lower)), hi = max(lo, min(height, upper))
            precondition(abs(stops[0] * height - lo) < 0.00001)
            precondition(abs(stops[3] * height - hi) < 0.00001)
        }
    }
}
print("Avatar glow: actual mask geometry passed")
'''
        self.run_swift_fixture(fixture)
        item = read('submodules/ChatListUI/Sources/Node/ChatListItem.swift')
        self.assertIn('strongSelf.avatarNode.glowVerticalBounds =', item)
        self.assertIn('glow.mask = mask', source)
        self.assertNotIn('self.layer.mask = mask', source)

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift unavailable locally; preparation lifecycle executes in macOS CI')
    def test_actual_file_preparation_success_error_timeout_and_cancel(self):
        source = read('submodules/ICloudResources/Sources/ICloudResources.swift')
        body = source[source.index('public func iCloudFileDescription('):source.index('private final class SecurityScopedAccess')]
        body = body.replace('public func', 'func').replace('NSFileCoordinator', 'FakeFileCoordinator').replace('NSFileAccessIntent', 'FakeFileAccessIntent')
        # Exercise the production timeout branch without delaying macOS CI for two minutes.
        body = body.replace('.now() + 120.0', '.now() + 0.05')
        fixture = r'''import Foundation
protocol Disposable { func dispose() }
final class ActionDisposable: Disposable {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    func dispose() { action() }
}
final class Atomic<T> {
    private var value: T; private let lock = NSLock()
    init(value: T) { self.value = value }
    func with<R>(_ f: (T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return f(value) }
    func swap(_ next: T) -> T { lock.lock(); defer { lock.unlock() }; let old = value; value = next; return old }
}
#if os(Linux) || os(Windows)
extension URL { func startAccessingSecurityScopedResource() -> Bool { false } }
#endif
enum NoError: Error {}
struct ICloudFileDescription { let fileName: String }
final class Subscriber<T> {
    let next: (T) -> Void; let completed: () -> Void
    init(next: @escaping (T) -> Void, completed: @escaping () -> Void) { self.next = next; self.completed = completed }
    func putNext(_ value: T) { next(value) }
    func putCompletion() { completed() }
}
final class Signal<T, E: Error> {
    let generator: (Subscriber<T>) -> Disposable
    init(_ generator: @escaping (Subscriber<T>) -> Disposable) { self.generator = generator }
    func start(next: @escaping (T) -> Void, completed: @escaping () -> Void) -> Disposable {
        return generator(Subscriber(next: next, completed: completed))
    }
}
final class SecurityScopedAccess {
    init(url: URL, active: Bool) {}
    func stop() {}
}
func descriptionWithUrl(_ url: URL) -> ICloudFileDescription? { return .init(fileName: url.lastPathComponent) }
final class FakeFileAccessIntent {
    struct Options: OptionSet { let rawValue: Int; static let withoutChanges = Options(rawValue: 1) }
    let url: URL
    init(_ url: URL) { self.url = url }
    static func readingIntent(with url: URL, options: Options) -> FakeFileAccessIntent { .init(url) }
}
final class FakeFileCoordinator {
    static var mode = 0
    static var cancellations = Atomic<Int>(value: 0)
    init(filePresenter: Any?) {}
    func cancel() { let old = Self.cancellations.with { $0 }; let _ = Self.cancellations.swap(old + 1) }
    func coordinate(with intents: [FakeFileAccessIntent], queue: OperationQueue, byAccessor: @escaping (Error?) -> Void) {
        let mode = Self.mode
        if mode == 2 { return } // stalled File Provider
        queue.addOperation { byAccessor(mode == 1 ? NSError(domain: "fixture", code: 1) : nil) }
    }
}
''' + body + r'''
for mode in [0, 1, 2] {
    FakeFileCoordinator.mode = mode
    let done = DispatchSemaphore(value: 0)
    var values: [ICloudFileDescription?] = []
    let subscription = iCloudFileDescription(URL(fileURLWithPath: "/tmp/file-fixture.zip")).start(next: { values.append($0) }, completed: { done.signal() })
    precondition(done.wait(timeout: .now() + 3) == .success)
    precondition(values.count == 1)
    if mode == 0 { precondition(values[0]?.fileName == "file-fixture.zip") } else { precondition(values[0] == nil) }
    subscription.dispose()
}
FakeFileCoordinator.mode = 2
let values = Atomic<Int>(value: 0)
let subscription = iCloudFileDescription(URL(fileURLWithPath: "/tmp/file-fixture.zip")).start(next: { _ in let _ = values.swap(1) }, completed: { let _ = values.swap(1) })
subscription.dispose()
Thread.sleep(forTimeInterval: 0.15)
precondition(values.with { $0 } == 0)
print("File preparation: actual success/error/timeout/cancellation lifecycle passed")
'''
        self.run_swift_fixture(fixture)

    def run_swift_fixture(self, fixture):
        with tempfile.TemporaryDirectory() as directory:
            source = pathlib.Path(directory) / 'main.swift'
            binary = pathlib.Path(directory) / 'fixture'
            source.write_text(fixture, encoding='utf-8')
            subprocess.run(['swiftc', str(source), '-o', str(binary)], check=True, timeout=120)
            subprocess.run([str(binary)], check=True, timeout=30)

    def test_search_locations_are_built_before_filtering(self):
        source = read('submodules/ChatListUI/Sources/ChatListSearchListPaneNode.swift')
        block = source.split('let allSearchLocations: [SearchMessagesLocation]', 1)[1].split('let finalQuery = query ?? ""', 1)[0]
        self.assertIn('case let .savedMessagesChats(parentPeerId)', block)
        self.assertIn('searchLocations = allSearchLocations.filter', block)
        self.assertIn('searchLocations = allSearchLocations', block)
        self.assertLess(block.index('allSearchLocations ='), block.index('searchLocations ='))

    def test_message_saving_store_imports_postbox_types_directly(self):
        store = read('submodules/TelegramUIPreferences/Sources/MessageSavingStore.swift')
        self.assertIn('\nimport Postbox\n', store)
        self.assertIn('MessageId(peerId: PeerId(', store)

    def test_live_location_reads_obey_ghost_before_cache_and_rpc(self):
        body = read('submodules/TelegramCore/Sources/State/AccountViewTracker.swift').split('public func updateSeenLiveLocationForMessageIds(', 1)[1].split('public func updatedExtendedMediaForMessageIds', 1)[0]
        guard = 'guard !ForkGhostModeSettings.shouldSuppressMessageReads(accountPeerId: account.peerId, peerId:'
        self.assertEqual(body.count(guard), 2)
        self.assertLess(body.index(guard), body.index('self.updatedSeenLiveLocationMessageIdsAndTimestamps'))
        transaction = body.split('account.postbox.transaction', 1)[1]
        self.assertLess(transaction.index(guard), transaction.index('account.network.request'))

    def test_secret_media_checks_screenshot_permission_at_event_time(self):
        body = read('submodules/GalleryUI/Sources/SecretMediaPreviewController.swift').split('override public func viewDidAppear(', 1)[1].split('var nodeAnimatesItself', 1)[0]
        self.assertIn('if self.screenCaptureEventsDisposable == nil {', body)
        callback = body.split('.start(next:', 1)[1]
        self.assertLess(callback.index('!ForkSecretScreenshotSettings.allow'), callback.index('enqueueMessages('))

    def test_full_ghost_schedule_includes_story_policy(self):
        source = read('submodules/TelegramUI/Sources/ChatController.swift')
        predicates = re.findall(r'let applyGhostSchedule = .*?&& ForkGhostModeSettings.goOfflineAutomatically', source, re.S)
        self.assertEqual(len(predicates), 2)
        for predicate in predicates:
            self.assertIn('ForkGhostModeSettings.suppressStoryViews', predicate)
        self.assertIn('self.chatLocation.peerId?.namespace != Namespaces.Peer.SecretChat', predicates[0])

    def test_renderer_flags_and_collectible_colors_refresh(self):
        source = read('submodules/TelegramUI/Sources/ChatHistoryListNode.swift')
        fingerprint = source.split('struct MessageFilterSettingsFingerprint', 1)[1].split('|> distinctUntilChanged', 1)[0]
        for field in ['hidePaidReactions', 'hideViaBot', 'accentColorSaturation']:
            self.assertIn('var ' + field + ':', fingerprint)
            self.assertIn(field + ': settings.' + field, fingerprint)
        collectible = read('submodules/AccountContext/Sources/PeerNameColors.swift').split('func peerNameColors(dark:', 1)[1].split('func mainColor', 1)[0]
        self.assertIn(').sgSaturationAdjusted', collectible)

    def test_default_greeting_is_hidden_without_fetch_or_space(self):
        source = read('submodules/TelegramUI/Components/Chat/ChatEmptyNode/Sources/ChatEmptyNode.swift')
        block = source.split('let hideDefaultSticker = ', 1)[1].split('let insets = ', 1)[0]
        self.assertIn('customStickerFile == nil &&', block)
        hidden = block.split('if hideDefaultSticker {', 1)[1].split('} else if', 1)[0]
        for statement in ['stickerSize = .zero', 'self.disposable.set(nil)', 'self.didSetupSticker = false']:
            self.assertIn(statement, hidden)
        self.assertNotIn('randomGreetingSticker', hidden)
        self.assertIn('hideDefaultSticker ? 0.0 : 5.0', source)

    def test_quick_translate_retains_capability_and_secret_chat_gates(self):
        body = read('submodules/TranslateUI/Sources/Translate.swift').split('public func canTranslateText(', 1)[1]
        forced = body.split('if forceShow {', 1)[1].split('}', 1)[0]
        self.assertIn('translateButtonAvailable && !text.trimmingCharacters', forced)
        menus = read('submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift')
        gate = menus.split('forceShow: ForkExtrasHotFlags.quickTranslateButton)', 1)[1].split('if canTranslate {', 1)[0]
        self.assertIn('Namespaces.Peer.SecretChat', gate)
        self.assertIn('canTranslate = false', gate)

    def test_real_sticker_fit_blocks_keep_frames_inside_viewport(self):
        blocks = []
        for node, padding in [('ChatMessageStickerItemNode', 'innerImageInset'), ('ChatMessageAnimatedStickerItemNode', 'imageInset')]:
            source = read(f'submodules/TelegramUI/Components/Chat/{node}/Sources/{node}.swift')
            fit = source.split('let stickerLeftMargin = ', 1)[1].split('imageSize = imageSize.aspectFitted', 1)
            block = 'let stickerLeftMargin = ' + fit[0] + 'imageSize = imageSize.aspectFitted' + fit[1].split('\n', 1)[0]
            blocks.append(block.replace('innerImageInset', 'imageInset'))
        if not shutil.which('swiftc'):
            self.skipTest('Swift unavailable locally; extracted geometry executes in macOS CI')
        utilities = read('submodules/Display/Source/UIKitUtils.swift')
        method = utilities.split('func aspectFitted(_ size: CGSize)', 1)[1].split('func aspectFittedOrSmaller', 1)[0].strip()
        prefix = 'import Foundation\nextension CGSize { func aspectFitted(_ size: CGSize)' + method + '\n}\n'
        fixture = '''
        struct Params { var width: CGFloat; var leftInset: CGFloat; var rightInset: CGFloat }
        struct Insets { var left: CGFloat = 8 }
        struct Bubble { var edgeInset: CGFloat = 4; var contentInsets = Insets() }
        struct Constants { var bubble = Bubble() }
        let layoutConstants = Constants()
        for width: CGFloat in [280, 320, 390, 768] {
          for incoming in [false, true] { for needsShareButton in [false, true] {
            for requested: CGFloat in [92, 184, 276, 360] {
              let params = Params(width: width, leftInset: 8, rightInset: 8)
              let avatarInset: CGFloat = incoming ? 42 : 0
              let deliveryFailedInset: CGFloat = 24
              let imageHorizontalOffset: CGFloat = 12
              let imageInset: CGFloat = 10
              var imageSize = CGSize(width: requested, height: requested * 0.75)
              FIT_BLOCK
              precondition(imageSize.width + imageInset * 2 + stickerLeftMargin + stickerRightMargin + (needsShareButton ? 36 : 0) <= width)
              precondition(imageSize.width <= requested && imageSize.height > 0)
            }
          }}
        }
        '''
        for index, block in enumerate(blocks):
            with self.subTest(block=index):
                self.run_swift_fixture(prefix + fixture.replace('FIT_BLOCK', block))

    def test_scene_handlers_bind_application_for_fork_background_tasks(self):
        source = read('submodules/TelegramUI/Sources/AppDelegate.swift')
        for method, end in [('func handleDidEnterBackground()', 'func applicationDidReceiveMemoryWarning'),
                            ('func handleWillEnterForeground()', 'self.runForegroundTasks()')]:
            body = source.split(method, 1)[1].split(end, 1)[0]
            self.assertIn('let application = UIApplication.shared', body)
            self.assertIn('BackgroundKeepAlive(application: application)', body)

    def test_context_menu_uses_shared_edit_policy_and_web_conversion_is_unique(self):
        source = read('submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift')
        self.assertIn('import ChatMessageItemCommon', source)
        self.assertNotIn('private func canEditMessage(accountPeerId:', source)
        self.assertNotIn('canPerformEditingActions(', source)
        shared = read('submodules/TelegramUI/Components/Chat/ChatMessageItemCommon/Sources/ChatMessageEditing.swift')
        self.assertIn('public func canEditMessage(accountPeerId:', shared)
        self.assertIn('limits.maxMessageEditingInterval', shared)
        self.assertIn('peer.hasPermission(.pinMessages)', shared)
        urls = read('submodules/TelegramUI/Sources/OpenUrl.swift')
        self.assertEqual(urls.count('case "webproxy":'), 1)
        self.assertIn('params["server"] ?? params["host"]', urls)

    def test_siri_helpers_are_unique_and_keep_logged_out_account_guard(self):
        source = read('Telegram/SiriIntents/IntentHandler.swift')
        for name in ['firstValueOrNil', 'completing']:
            self.assertEqual(len(re.findall(r'\bfunc ' + name + r'<', source)), 1, name)
        guard = source.split('func usableAccountRecordId(', 1)[1].split('func firstValueOrNil', 1)[0]
        self.assertIn('if case .loggedOut', guard)
        self.assertIn('return nil', guard)
        self.assertIn('self.accountPromise.set(firstValueOrNil(account))', source)

    def test_legacy_hash_metadata_is_not_cleaned_before_migration(self):
        source = read('submodules/TelegramCore/Sources/AccountManager/AccountManagerImpl.swift')
        body = source.split('private func cleanPasscodeMetadataIfNeeded()', 1)[1].split('private func syncAtomicStateToFile()', 1)[0]
        self.assertRegex(body, r'case \.numericalPassword, \.plaintextPassword, \.numericalPasswordHash, \.plaintextPasswordHash:\s*return')

    def test_inline_keyboard_uses_new_api_type_and_resend_is_unique(self):
        source = read('submodules/TelegramCore/Sources/ApiUtils/ReplyMarkupMessageAttribute.swift')
        body = source.split('init(apiRow: Api.KeyboardInlineButtonRow)', 1)[1].split('init(apiRow: Api.KeyboardButtonRow)', 1)[0]
        self.assertIn('ReplyMarkupButton(apiInlineButton: $0)', body)
        enqueue = read('submodules/TelegramCore/Sources/PendingMessages/EnqueueMessage.swift')
        self.assertEqual(enqueue.count('func resentMessageRequestedAttribute('), 1)

    def test_camera_bridge_handles_the_new_collage_result(self):
        source = read('submodules/TelegramUI/Sources/SharedAccountContext.swift')
        bridge = source.split('public func legacyCameraCapturedMediaSignals(', 1)[1].split('public func makeMediaPickerScreen(', 1)[0]
        self.assertIn('case .draft, .videoCollage, .collage:', bridge)
        self.assertIn('return .complete()', bridge)

    def test_retired_fork_modules_are_not_resurrected_by_upstream(self):
        for path in ['submodules/LegacyComponents/Sources/FLAnimatedImage.m',
                     'submodules/LegacyComponents/Sources/TGPassportAttachMenu.m',
                     'submodules/LegacyComponents/Sources/TGPhotoToolbarView.m',
                     'submodules/LegacyComponents/Sources/TGToolbarButton.m',
                     'submodules/openssl/BUILD']:
            self.assertFalse((ROOT / path).exists(), path)
        self.assertTrue((ROOT / 'submodules/LegacyMediaPickerUI/Sources/MediaPickerPhotoToolbarView.swift').is_file())
        self.assertTrue((ROOT / 'submodules/TelegramUI/Components/CameraScreen/Sources/CameraScreen.swift').is_file())

    def test_secret_screenshot_policy_survives_new_capture_manager(self):
        source = read('submodules/TelegramUI/Sources/ChatController.swift')
        method = source.split('private func setupScreenCaptureDetectionIfNeeded()', 1)[1].split('override public func viewDidAppear', 1)[0]
        self.assertIn('ForkSecretScreenshotSettings.allow', method)
        self.assertIn('!ForkSecretScreenshotSettings.allow', method)
        self.assertIn('self.screenCaptureManager = nil', method)

    def test_bot_header_obeys_visibility_setting(self):
        source = read('submodules/TelegramUI/Sources/ChatControllerNode.swift')
        self.assertRegex(source, r'if !hideTopPanels, !ForkMessageVisibility.hideBotAutomation, let managingBotPanelNode')

    def test_legacy_passcode_migration_does_not_reenter_file_lock(self):
        source = read('submodules/PasscodeCore/Sources/Passcode.swift')
        verified = source.split('public func migrateVerifiedLegacy(', 1)[1].split('private func wrap(', 1)[0]
        self.assertIn('try self.serialized', verified)
        self.assertIn('try self.migrateLegacyLocked(', verified)
        self.assertNotIn('try self.migrateLegacy(', verified)
        locked = source.split('private func migrateLegacyLocked(', 1)[1].split('/// Authenticate', 1)[0]
        self.assertNotIn('self.serialized', locked)
        self.assertIn('try self.save(record)', locked)

    def test_voice_recording_uses_its_own_preference(self):
        source = read('submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift')
        self.assertIn('pauseMusicOnRecording: self.context.sharedContext.currentMediaInputSettings.with({ $0.pauseMusicOnVoiceRecording })', source)

    def test_schema_230_coverage(self):
        # Since 13.1 the Api types are generated from submodules/TelegramApi/swift_scheme.tl (layer 233 and newer), so the
        # hand-written Api*.swift files are gone. Every constructor of our layer-230 schema must still exist by name;
        # ids may differ for constructors that later layers changed.
        generated = read('submodules/TelegramApi/swift_scheme.tl')
        names = set(re.findall(r'^([\w.]+)#[0-9a-f]+', generated, re.M))
        schema = read('build-system/SwiftTL/api-230.tl')
        self.assertIn('// LAYER 230', schema)
        for line in schema.splitlines():
            match = re.match(r'([\w.]+)#([0-9a-f]+)\b', line)
            if match and '{X:Type}' not in line and match[1] not in {'true', 'error', 'null', 'vector'}:
                self.assertIn(match[1], names, match[1])

    def test_reactions_footer_hides_paid_reactions(self):
        source = read('submodules/TelegramUI/Components/Chat/ChatMessageReactionsFooterContentNode/Sources/ChatMessageReactionsFooterContentNode.swift')
        self.assertIn('let reactionsAttribute = forkVisibleMessageReactions(attributes: item.message.attributes', source)
        self.assertNotIn('let reactionsAttribute = mergedMessageReactions(', source)

    def test_ephemeral_no_forwards_follows_copy_protection_setting(self):
        store = read('submodules/TelegramCore/Sources/ApiUtils/StoreMessage_Telegram.swift')
        ephemeral = store.split('init?(apiEphemeralMessage:', 1)[1].split('\n    convenience init', 1)[0]
        self.assertIn('if isForwardingDisabled {\n                storeFlags.insert(.CopyProtected)', ephemeral)
        menus = read('submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift')
        self.assertEqual(menus.count('let isForwardingDisabled = !TelegramSimpleSettings.shared.allowCopyProtectedMedia && '), 2)

    def test_proxy_preview_has_one_port_row(self):
        source = read('submodules/TelegramUI/Components/ProxyServerPreviewScreen/Sources/ProxyServerPreviewScreen.swift')
        self.assertEqual(source.count('id: "port"'), 1)
        self.assertLess(source.index('id: "vless-protocol"'), source.index('id: "port"'))

    def test_web_proxy_links_accept_fork_link_forms(self):
        source = read('submodules/TelegramCore/Sources/Settings/ProxySettings.swift')
        parser = source.split('public func parseWebProxySettingsLink(', 1)[1].split('\npublic func ', 1)[0]
        self.assertIn('["t.me", "telegram.me", "telegram.dog"].contains(components.host?.lowercased() ?? "")', parser)
        self.assertIn('scheme == "https" || scheme == "http"', parser)
        self.assertIn('value = "https://" + value', parser)

    def test_save_to_files_never_exports_a_missing_path(self):
        source = read('submodules/TelegramUI/Sources/SaveMediaToFiles.swift')
        export = source.split('let url = URL(fileURLWithPath: symlinkPath)', 1)[0]
        self.assertIn('symlinkPath = data.path', export.rsplit('linkItem', 1)[1])
        self.assertIn('guard FileManager.default.fileExists(atPath: symlinkPath) else', export)

    def test_round_videos_default_to_the_neo_camera(self):
        settings = read('submodules/TelegramUIPreferences/Sources/ExperimentalUISettings.swift')
        self.assertIn('public var useModernVideoMessagePipeline: Bool?', settings)
        screen = read('submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift')
        self.assertIn('let useModernVideoMessagePipeline = experimentalSettings.useModernVideoMessagePipeline ?? (self.context.getAppConfigValue("ios_killswitch_disable_neo_round_camera_v2") == nil)', screen)
        debug = read('submodules/DebugSettingsUI/Sources/DebugController.swift')
        self.assertIn('(experimentalSettings.useModernVideoMessagePipeline ?? (context?.getAppConfigValue("ios_killswitch_disable_neo_round_camera_v2") == nil)) && experimentalSettings.videoMessageCameraMode != .legacy', debug)
        neo = read('submodules/Camera/CameraNeo/Sources/CameraNeo.swift')
        self.assertIn('AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)', neo)
        legacy = read('submodules/Camera/CameraLegacy/Sources/CameraDevice.swift')
        self.assertIn('AVCaptureDevice.default(.builtInTripleCamera', legacy)
        self.assertIn('builtInDualWideCamera', legacy)

    def test_web_proxy_serves_both_relay_protocols(self):
        settings = read('submodules/TelegramCore/Sources/Settings/ProxySettings.swift')
        web = settings.split('case let .web(secret, _):', 1)[1].split('case .vless:', 1)[0]
        # The fork's sidecar route wins when its relay answered; otherwise Telegram 13's carrier.
        self.assertLess(web.index('legacyWebProxyLoopbackEndpoint'), web.index('webProxy: true'))
        self.assertIn('return self.isWebProxy && self.legacyWebProxyLoopbackEndpoint == nil', settings)
        network = read('submodules/TelegramCore/Sources/Network/Network.swift')
        update = network.split('    func updateProxySettings(', 1)[1].split('let updated =', 1)[0]
        self.assertIn('let usesWebProxyCarrier = activeServer?.usesWebProxyCarrier == true', update)
        self.assertIn('self.webProxyActive.set(usesWebProxyCarrier)', update)
        self.assertIn('initialWebProxyActive: initialUsesWebProxyCarrier', network)
        manager = read('submodules/WebProxyTransport/Sources/WebProxyManager.swift')
        self.assertIn('if case WebProxyHttpCarrierError.bootstrapTokenMissing = error {', manager)
        self.assertIn('otherProtocolRecheckInterval', manager)

    def test_audio_and_voice_conversions_are_offered(self):
        menu = read('submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift')
        files = menu.split('func presentICloudFileGallery(', 1)[1].split('\n    func ', 1)[0]
        # Audio picked in Files: choose Audio or Voice Message, only where voice messages are allowed.
        self.assertIn('strongSelf.forkCanSendVoiceMessages()', files)
        self.assertIn('forkAudioToVoice(context: strongSelf.context, bookmarkData: item.urlData)', files)
        self.assertIn('sendResults(voiceFiles)', files)
        self.assertIn('func forkCanSendVoiceMessages() -> Bool', menu)
        conversion = read('submodules/TelegramUI/Components/AttachmentFileController/Sources/ForkAudioToVoice.swift')
        self.assertIn('public func forkAudioToVoice(context: AccountContext, bookmarkData: String)', conversion)
        self.assertIn('startAccessingSecurityScopedResource()', conversion)
        self.assertIn('public func forkVoiceToAudio(', conversion)
        self.assertIn('.Audio(isVoice: false', conversion)
        menus = read('submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift')
        self.assertIn('forkVoiceToAudio(context: context', menus)
        self.assertIn('canSendAudioMessagesToPeer(EnginePeer(audioPeer), isVoice: false', menus)
        self.assertIn('canSendAudioMessagesToPeer(peer, isVoice: false', menus)

    def test_rich_messages_reach_saving_filters_and_forwarding(self):
        page = read('submodules/TelegramCore/Sources/SyncCore/SyncCore_InstantPage.swift')
        self.assertIn('var fullPlainText: String', page)
        self.assertIn('case let .heading(t, _):', page)
        bridge = read('submodules/TelegramCore/Sources/MessageSaving/MessageSavingBridge.swift')
        self.assertIn('richText.instantPage.fullPlainText', bridge)
        self.assertIn('!message.effectiveMedia.isEmpty', bridge)
        attachments = read('submodules/TelegramCore/Sources/MessageSaving/MessageSavingAttachments.swift')
        self.assertEqual(attachments.count('for media in message.effectiveMedia {'), 2)
        # The upstream account-state update was reorganized into the feed page storage during 13.5.
        state = read('submodules/TelegramCore/Sources/TelegramEngine/Feed/FeedPageStorage.swift')
        self.assertIn('previousRichText.instantPage.fullPlainText !=', state)
        prefs = read('submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift')
        self.assertIn('body = richText.instantPage.fullPlainText', prefs)
        rich = read('submodules/TelegramUI/Components/Chat/ChatMessageRichDataBubbleContentNode/Sources/ChatMessageRichDataBubbleContentNode.swift')
        self.assertIn('deleted: item.message.isLocallyDeleted && !item.presentationData.isPreview', rich)
        self.assertEqual(rich.count('ForkBypassDownloadRestrictionsSettings.enabled || (!item.associatedData.isCopyProtectionEnabled'), 2)
        enqueue = read('submodules/TelegramCore/Sources/PendingMessages/EnqueueMessage.swift')
        self.assertIn('text.isEmpty, !sourceMessage.attributes.contains(where: { $0 is RichTextMessageAttribute })', enqueue)

    def test_ghost_read_on_interact_covers_composer_sends_and_reaction_reads_stay_open(self):
        chat = read('submodules/TelegramUI/Sources/ChatController.swift')
        self.assertIn('func beginGhostReadOnInteractForSend()', chat)
        self.assertEqual(chat.count('self.beginGhostReadOnInteractForSend()'), 1)
        load = read('submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift')
        self.assertIn('if scheduleTime == nil {\n                strongSelf.beginGhostReadOnInteractForSend()', load)
        read_actions = read('submodules/TelegramCore/Sources/TelegramEngine/Messages/InstallInteractiveReadMessagesAction.swift')
        # Reactions and poll votes are only unseen on the account's own messages; marking them seen is
        # readMessageContents on that message and tells nobody anything. Gating it on Don't Read (12 Oct) left the
        # chat's reactions counter on screen for good (device report, 30 Oct). History and mention reads stay gated.
        body = read_actions.split('func addOrUpdate(messages: [StoreMessage], transaction: Transaction) {', 1)[1].split('self.didReadReactionsInMessages(readReactionIds)', 1)[0]
        self.assertNotIn('shouldSuppressMessageReads', body)
        self.assertIn('if ForkGhostModeSettings.shouldSuppressMessageReads(accountPeerId: stateManager.accountPeerId, peerId: peerId) {', read_actions.split('final class StoreOrUpdateMessageActionImpl', 1)[0])
        history = read('submodules/TelegramUI/Sources/ChatHistoryListNode.swift')
        reactions = history.split('if canRead != (self.interactiveReadReactionsDisposable != nil) {', 1)[1].split('func lastVisbleMesssage()', 1)[0]
        self.assertNotIn('ghostSuppressesReads', reactions)
        attempt = history.split('private func attemptReadingReactions() {', 1)[1][:300]
        self.assertNotIn('ghostSuppressesReads', attempt)
        self.assertIn('skipReadHistory || self.ghostSuppressesReads) && !self.context.account.isSupportUser', history)
        mentions = history.split('private func attemptReadingMentions() {', 1)[1].split('\n    }', 1)[0]
        self.assertIn('if !self.ghostSuppressesReads && !self.context.sharedContext.immediateExperimentalUISettings.skipReadHistory && self.canReadHistoryValue', mentions)
        self.assertIn('updateMarkMentionsSeenForMessageIds', mentions)
        self.assertIn('strongSelf.attemptReadingMentions()', history)

    def test_proxy_screens_are_not_stacked_twice(self):
        preview = read('submodules/TelegramUI/Components/ProxyServerPreviewScreen/Sources/ProxyServerPreviewScreen.swift')
        self.assertIn('public let previewServer: ProxyServerSettings', preview)
        self.assertIn('static func pushIfNotPresented(', preview)
        resolved = read('submodules/TelegramUI/Sources/OpenResolvedUrl.swift')
        self.assertEqual(resolved.count('ProxyServerPreviewScreen.pushIfNotPresented('), 2)
        self.assertNotIn('ProxyServerPreviewScreen(context: context, server: server)', resolved)
        openurl = read('submodules/TelegramUI/Sources/OpenUrl.swift')
        self.assertIn('ProxyServerPreviewScreen.pushIfNotPresented(', openurl)
        chatlist = read('submodules/ChatListUI/Sources/ChatListController.swift')
        self.assertIn('presentedProxySettingsController', chatlist)
        self.assertEqual(chatlist.count('makeProxySettingsController(context: self.context)'), 1)


    def test_system_translation_backend_reaches_chat_and_language_list(self):
        for path in ('submodules/TranslateUI/Sources/Translate.swift', 'submodules/TranslateUI/Sources/ChatTranslation.swift', 'submodules/SettingsUI/Sources/Language Selection/LocalizationListControllerNode.swift'):
            self.assertIn('translationBackend == .system', read(path), path)

    def test_session_keychain_switch_is_not_offered_and_copies_are_dropped(self):
        extras = read('submodules/SettingsUI/Sources/ForkExtrasController.swift')
        self.assertNotIn('.sessionBackup(settings.sessionKeychainBackup)', extras)
        shared = read('submodules/TelegramUI/Sources/SharedAccountContext.swift')
        self.assertNotIn('SessionKeychainBackup.save(', shared)
        backup = read('submodules/TelegramUIPreferences/Sources/SessionKeychainBackup.swift')
        # 31 Oct audit, C-3: nothing may write auth keys to the Keychain again; only the removal remains.
        self.assertNotIn('SecItemAdd', backup)
        self.assertNotIn('kSecReturnData', backup)
        self.assertIn('SessionKeychainBackup.deleteAll()', shared)


    def test_extras_are_grouped_by_window_and_menu_entries_moved(self):
        menu = read('submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift')
        self.assertIn('forkCustomizationSettingsTitle(presentationData.strings)', menu)
        self.assertIn('forkDeveloperModeSettingsTitle(presentationData.strings)', menu)
        extras = read('submodules/SettingsUI/Sources/ForkExtrasController.swift')
        for gone in ('.customization', '.developer', '.archive', 'case hubInterface', 'case hubChat\n'):
            self.assertNotIn(gone, extras)
        for hub in ('hubChatList', 'hubTabBar', 'hubMessages', 'hubMedia', 'hubProfile'):
            self.assertIn('case ' + hub, extras)
        self.assertIn('ForkExtrasEntry.regroupedOwner(of: id)', extras)


    def test_every_titled_extras_row_is_searchable(self):
        extras = read('submodules/SettingsUI/Sources/ForkExtrasController.swift')
        self.assertIn('func searchTitle() -> String?', extras)
        self.assertIn('func forkExtrasSearchableRows(visibility: ForkExtrasSearchVisibility, isPad: Bool)', extras)
        self.assertIn('settings: visibility.searchSettings', extras)
        self.assertIn('ForkExtrasSearchVisibility(settings: context.sharedContext.immediateForkExtrasSettings)', extras)
        search = read('submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift')
        self.assertIn('forkExtrasSearchableRows(visibility: extrasVisibility, isPad: UIDevice.current.userInterfaceIdiom == .pad)', search)
        self.assertIn('combineLatest(activeWebSessionsContext, extrasVisibility)', search)
        self.assertIn('|> map { ForkExtrasSearchVisibility(settings: $0) }', search)
        links = read('submodules/SettingsUI/Sources/BananaSettingsLinks.swift')
        self.assertIn('forkExtrasSearchableRows(visibility: ForkExtrasSearchVisibility(settings: context.sharedContext.immediateForkExtrasSettings)', links)


    def test_settings_icons_follow_bananagram_theme_accent(self):
        icons = read('submodules/TelegramPresentationData/Sources/Resources/PresentationResourcesSettings.swift')
        self.assertIn('public func forkUpdateSettingsIconTint(', icons)
        self.assertIn('(glyphColor ?? UIColor.white).cgColor', icons)
        self.assertNotIn('public static let proxy = renderSettingsIcon', icons)
        for name in ('premium', 'stars', 'premiumGift'):
            self.assertIn('public static var ' + name + ': UIImage?', icons)
        data = read('submodules/TelegramPresentationData/Sources/PresentationData.swift')
        self.assertIn('theme.name.string.hasPrefix("BananaGram")', data)
        self.assertIn('if !theme.preview {', data)


    def test_banana_island_badge_is_shown_below_the_dynamic_island(self):
        metrics = read('submodules/Display/Source/DeviceMetrics.swift')
        self.assertIn('return self.hasTopNotch || self.hasDynamicIsland', metrics)
        window = read('submodules/Display/Source/WindowContent.swift')
        self.assertEqual(window.count('self.badgeFrame(for: image)'), 2)
        # The badge sits in the cutout, at a per-model offset, as the screenshot-only label of the notch or island.
        self.assertIn('y: self.deviceMetrics.appBadgeOffset', window)
        self.assertIn('public var appBadgeBaseOffset: CGFloat', metrics)
        self.assertIn('case .iPhone16ProMax, .iPhoneAir, .iPhone18ProMax:\n                return 22.0', metrics)
        shared = read('submodules/TelegramUI/Sources/SharedAccountContext.swift')
        self.assertIn('var fillColor = theme.list.itemCheckColors.fillColor', shared)
        # UIKit string drawing needs the y-down context; the plain contextGenerator one drew the badge upside down.
        self.assertIn('generateImage(size, rotatedContext: { _, context in', shared)


    def test_fork_strings_follow_one_language_check(self):
        # Fork strings pick Russian through ForkPresentationLanguage (the app's language, ru/uk/be). A local
        # hasPrefix("ru") left Ukrainian and Belarusian users with English among Russian fork strings.
        import subprocess
        out = subprocess.run(['git', 'grep', '-n', '-E', r'primaryComponent\.languageCode\.hasPrefix\("ru"\)|baseLanguageCode\.hasPrefix\("ru"\)', '--', 'submodules/*.swift'], cwd=ROOT, capture_output=True, text=True).stdout
        self.assertEqual(out.strip(), '')

    def test_gallery_round_video_sends_from_the_picker(self):
        gallery = read('submodules/MediaPickerUI/Sources/LegacyMediaPickerGallery.swift')
        # Round video no longer mutates the ordinary gallery's TG adjustments
        # and sends via its regular completion. Each actual gallery opens the
        # same explicit preview; the one local encoded MP4 is transferred only
        # after that preview's own rendered Send control is activated.
        legacy = gallery.split('var sendAsRoundVideo: (() -> Void)?', 1)[1].split('if let sourceView, let paintStickersContext,', 1)[0]
        for required in ('!asFile, voiceMessagesAvailable, let roundVideoAction',
                         'let id = item.asset.uniqueIdentifier, roundVideoAction(id, nil)',
                         'guard let legacyController, roundVideoAction(id, nil) else { return }',
                         'videoView.stop()', '_ = roundVideoAction(id, legacyController.view)'):
            self.assertIn(required, legacy)
        self.assertNotIn('completed(', legacy)
        self.assertNotIn('setAdjustments(', legacy)
        self.assertIn('sendWithTimer, sendAsRoundVideo) == true', gallery)

        picker = read('submodules/MediaPickerUI/Sources/MediaPickerScreen.swift')
        for begin, end in (('fileprivate func openMedia(', 'fileprivate func openSelectedMedia('),
                           ('fileprivate func openSelectedMedia(', 'private func roundVideoOwner('),
                           ('private func openChatMediaGallery(', 'fileprivate func openDraft(')):
            route = picker.split(begin, 1)[1].split(end, 1)[0]
            self.assertIn('roundVideoAction: { [weak self] id, host in', route)
            self.assertIn('return self?.roundVideoAction(id: id, host: host) ?? false', route)

        adapter = read('submodules/TelegramUI/Components/ChatMediaEditorScreen/Sources/ChatMediaEditorLegacyGallery.swift')
        self.assertIn('roundVideoAction: parameters.roundVideoAction', adapter)
        editor = read('submodules/TelegramUI/Components/ChatMediaEditorScreen/Sources/ChatMediaEditorScreen.swift')
        modern = editor.split('var roundVideo: (() -> Void)?', 1)[1].split('let _ = presenter(', 1)[0]
        self.assertIn('if let action = controller.gallery?.roundVideoAction', modern)
        self.assertIn('let id = self.pageModel.currentItem.uniqueId', modern)
        self.assertIn('self.pageModel.currentItem.uniqueId == id, action(id, nil)', modern)
        self.assertEqual(modern.count('!chatMediaEditorValuesAreEdited('), 2)
        self.assertEqual(modern.count('!self.entitiesView.entities.contains('), 2)
        self.assertIn('self.mediaEditor.stop()', modern)
        self.assertIn('_ = action(id, controller.view)', modern)
        self.assertNotIn('self.send(', modern)
        send_menu = editor.split('let _ = presenter(', 1)[1].split('func send(silentPosting:', 1)[0]
        self.assertIn('roundVideo', send_menu)

        more = picker.split('// A selected local video exposes the same explicit preview', 1)[1].split('if !hasSpoilers && price == nil', 1)[0]
        self.assertIn('selectionCount == 1', more)
        self.assertIn('self.controllerNode.roundVideoAction(id: id, host: nil)', more)
        self.assertIn('selectedItems.count == 1', more)
        self.assertIn('(selectedItems.first as? TGMediaSelectableItem)?.uniqueIdentifier == id', more)
        self.assertIn('_ = self.controllerNode.roundVideoAction(id: id, host: host)', more)
        self.assertNotIn('legacyCompletion', more)
        self.assertNotIn('preparedCompletion', more)

        action = picker.split('fileprivate func roundVideoAction(id:', 1)[1].split('private func openChatMediaGallery(', 1)[0]
        for required in ('controller.roundVideoAccountIsCurrent', 'controller.roundVideoCanSend?() == true',
                         'asset.mediaType == .video', 'interaction.editingState.adjustments(for: item) == nil',
                         'interaction.editingState.timer(for: item) == nil', 'interaction.editingState.price(for: item) == nil',
                         '!interaction.editingState.spoiler(for: item)', 'controller.isRoundVideoCaptionEmpty',
                         'controller.chatMediaEditorItemStore?.isEdited(id) != true',
                         'guard let host else { return true }', 'controller.roundVideoPreview == nil',
                         'self.isActiveRoundVideoPreview(host: host)', 'self.roundVideoAction(id: id, host: nil)',
                         'let accepted = commit(output,', 'if !accepted {', 'preview.attach(to: host, asset: asset)'):
            self.assertIn(required, action)
        self.assertLess(action.index('guard let host else { return true }'), action.index('BananaRoundVideoPreview('))
        # Both authorization callbacks are preserved by the picker (including its child album
        # picker), and the live shape callback is passed into the explicit preview.
        configure = picker.split('public func configureRoundVideo(', 1)[1].split('public var openCamera:', 1)[0]
        for required in ('canSend: @escaping () -> Bool', 'canChooseShape: @escaping () -> Bool = { false }',
                         'self.roundVideoCanChooseShape = canChooseShape', 'self.roundVideoCanSend = canSend',
                         'self.roundVideoCommit = commit'):
            self.assertIn(required, configure)
        self.assertIn('mediaPicker.configureRoundVideo(canSend: canSend, canChooseShape: strongSelf.roundVideoCanChooseShape, commit: commit)', picker)
        self.assertIn('BananaRoundVideoPreview(presentationData: self.presentationData, canChooseShape: controller.roundVideoCanChooseShape,', action)
        preview_commit = action.split('}, commit: { [weak self, weak host] output in', 1)[1]
        self.assertIn('self.isActiveRoundVideoPreview(host: host)', preview_commit)
        self.assertIn('self.roundVideoAction(id: id, host: nil), let commit = controller.roundVideoCommit else { return false }', preview_commit)
        self.assertLess(preview_commit.index('self.roundVideoAction(id: id, host: nil)'), preview_commit.index('let accepted = commit(output,'))
        self.assertRegex(preview_commit, r'if !accepted \{\s*controller.completed = false\s*controller.isDismissing = false')
        self.assertIn('self.roundVideoAccountIsCurrent = value.primary == accountId', picker)
        self.assertIn('self.roundVideoPreview?.cancelFromGallery()', picker)

        preview = read('submodules/MediaPickerUI/Sources/BananaRoundVideoPreview.swift')
        self.assertIn('options.isNetworkAccessAllowed = false', preview)
        self.assertIn('self.layer.cornerRadius = min(self.bounds.width, self.bounds.height) * 0.5', preview)
        self.assertIn('self.playerView.playerLayer.videoGravity = .resizeAspectFill', preview)
        self.assertIn('private static let maximumBytes: Int64 = 32 * 1024 * 1024', preview)
        self.assertIn('let end = min(duration, trimEnd > 0 ? trimEnd : duration, start + 60)', gallery)
        self.assertIn('rect = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)', gallery)
        self.assertIn('#selector(self.sendPressed)', preview)
        send = preview.split('@objc private func sendPressed()', 1)[1].split('private func fail(', 1)[0]
        for required in ('self.isExplicitSendTargetVisible(in: host), self.validate()', 'bananaRoundVideoGeometry(size: oriented.size, crop: nil',
                         'trimStart: self.start, trimEnd: self.end', 'layer.setTransform(transform, at: .zero)',
                         'composition.renderSize = dimensions', 'session.videoComposition = composition', 'session.audioMix = self.audioMix',
                         'session.timeRange = CMTimeRange(start: CMTime(seconds: trimStart', 'session.outputFileType = .mp4',
                         'session.metadata = []', 'session.metadataItemFilter = .forSharing()', 'session.fileLengthLimit = Self.maximumBytes',
                         'session.status == .completed', 'codec == kCMVideoCodecType_H264', 'width == height', 'width <= 480',
                         'duration <= 60', '!bananaRoundVideoHasPrivateMetadata(output)',
                         '(!requiresAudio || !output.tracks(withMediaType: .audio).isEmpty)',
                         'fileSize.int64Value <= Self.maximumBytes', 'guard let self, !self.cancelled else {',
                         'self.isForegroundVisible(in: host)', 'guard self.validate() else {',
                         'if let result, self.commit(result)', 'self.committed = true'):
            self.assertIn(required, send)
        self.assertEqual(preview.count('self.commit(result)'), 1)
        # Non-circle output requires both wire/native proof and the supplied live account
        # entitlement; revalidate it before starting export and again after export, before commit.
        self.assertIn('self.canChooseShape = { BananaGalleryShapeSanitizer.nativeExportVerified && TelegramMediaVideoDisplayMetadata.supportsOutgoingShapes && canChooseShape() }', preview)
        shape_guard = 'guard selectedShape == .circle || self.canChooseShape() else {'
        self.assertEqual(send.count(shape_guard), 2)
        self.assertLess(send.index(shape_guard), send.index('session.exportAsynchronously'))
        self.assertLess(send.index('guard self.validate() else {'), send.rindex(shape_guard))
        self.assertLess(send.rindex(shape_guard), send.index('self.commit(result)'))
        self.assertIn('guard BananaGalleryShapeSanitizer.install(shape: selectedShape, on: composition) else {', send)
        self.assertIn('if selectedShape == .circle || (events != nil && thumbnail != nil) {', send)
        self.assertEqual(send.count('session.exportAsynchronously'), 1)
        self.assertLess(send.index('self.isExplicitSendTargetVisible(in: host), self.validate()'), send.index('session.exportAsynchronously'))
        self.assertLess(send.index('guard self.validate() else {'), send.index('self.commit(result)'))
        cancel = preview.split('private func cancel()', 1)[1].split('public override func didMoveToWindow', 1)[0]
        self.assertIn('self.cancelled = true', cancel)
        self.assertIn('PHImageManager.default().cancelImageRequest(requestId)', cancel)
        self.assertIn('self.export?.cancelExport()', cancel)
        self.assertIn('FileManager.default.removeItem(at: outputURL)', cancel)
        self.assertNotIn('self.commit(', cancel)
        self.assertIn('flags: [.instantRoundVideo]', preview)

        attachment = read('submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift')
        binding = attachment.split('// The round-video preview is an ordinary gallery-only action.', 1)[1].split('controller.openBoost =', 1)[0]
        for required in ('self.context.account.id == accountId, self.chatLocation == destination',
                         'state.sendPaidMessageStars == nil', '!state.copyProtectionEnabled, !state.myCopyProtectionEnabled',
                         'state.interfaceState.replyMessageSubject == reply, state.currentSendAsPeerId == sendAs',
                         'peer.id.namespace != Namespaces.Peer.SecretChat',
                         'channel.hasBannedPermission(.banSendInstantVideos) == nil',
                         'guard let self, canSend(), output.duration > 0, output.duration <= 60',
                         'output.dimensions.width == output.dimensions.height, output.size > 0',
                         'fromTempPath: output.path', 'let media = output.media(resource: resource, previewRepresentations: previews)',
                         'mediaReference: .standalone(media: media)', 'isFile: false',
                         'self.enqueuePreparedMediaMessages(.single([prepared]), count: 1'):
            self.assertIn(required, binding)
        # The new shape entitlement is a separate callback, not a replacement for canSend.
        # Check the precise binding and closure bodies (upstream live config + actual Premium,
        # purchase restriction, no dual camera, and only an open shapes entitlement).
        configure_shape = 'controller.configureRoundVideo(canSend: canSend, canChooseShape: { [weak self] in'
        commit_boundary = '}, commit: { [weak self] output, completion in'
        self.assertEqual(binding.count('controller.configureRoundVideo('), 1)
        self.assertIn(configure_shape, binding)
        ordinary, shape_and_commit = binding.split(configure_shape, 1)
        self.assertNotIn('DualVideoMessageAvailability.isRecordingEnabled', ordinary)
        self.assertNotIn('self.context.isPremium,', ordinary)
        self.assertIn('let canSend: () -> Bool = { [weak self] in', ordinary)
        self.assertIn(commit_boundary, shape_and_commit)
        shape_policy, commit = shape_and_commit.split(commit_boundary, 1)
        shape_policy = ''.join(re.sub(r'//[^\n]*', '', shape_policy).split())
        expected_policy = '''
            guard let self, canSend(), DualVideoMessageAvailability.isRecordingEnabled(context: self.context) else { return false }
            let configuration = self.context.currentAppConfiguration.with { $0 }
            return DualVideoMessageFeatures.resolve(
                killswitchValue: configuration.data?[DualVideoMessageFeatures.killswitchKey],
                isPremium: self.context.isPremium,
                isPurchaseBlocked: PremiumConfiguration.with(appConfiguration: configuration).isPremiumDisabled,
                isDualSupported: false
            ).shapes == .open
        '''
        self.assertEqual(shape_policy, ''.join(expected_policy.split()))
        # These existing commit requirements must occur INSIDE the actual send callback,
        # not just somewhere nearby in the attachment controller.
        for required in ('guard let self, canSend(), output.duration > 0, output.duration <= 60',
                         'output.dimensions.width == output.dimensions.height, output.size > 0 else { return false }',
                         'fromTempPath: output.path', 'let media = output.media(resource: resource, previewRepresentations: previews)',
                         'mediaReference: .standalone(media: media)', 'isFile: false',
                         'self.enqueuePreparedMediaMessages(.single([prepared]), count: 1'):
            self.assertIn(required, commit)
        self.assertLess(commit.index('guard let self, canSend()'), commit.index('fromTempPath: output.path'))
        self.assertLess(commit.index('fromTempPath: output.path'), commit.index('self.enqueuePreparedMediaMessages('))
        self.assertEqual(binding.count('enqueuePreparedMediaMessages('), 1)
        self.assertLess(binding.index('fromTempPath: output.path'), binding.index('self.enqueuePreparedMediaMessages('))
        recording = read('submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift')
        self.assertIn('func requestVideoRecorder() -> VideoMessageCameraScreen?', recording)
        chat = read('submodules/TelegramUI/Sources/ChatController.swift')
        self.assertIn('if panelState.mediaRecordingState == nil {', chat)
        screen = read('submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift')
        self.assertIn('var hasAdjustments = results.count > 1', screen)

    def test_profile_expansion_is_off_unless_extras_turns_it_on(self):
        screen = read('submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift')
        body = screen[screen.index('override public func navigationExpansionDestination'):]
        body = body[:body.index('\n    }\n')]
        self.assertIn('guard self.context.sharedContext.immediateForkExtrasSettings.profileExpansionAnimation else {', body)
        settings = read('submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift')
        self.assertIn('self.profileExpansionAnimation = false', settings)
        self.assertIn('decodeIfPresent(Bool.self, forKey: "profileExpansionAnimation") ?? false', settings)
        self.assertIn('try container.encode(self.profileExpansionAnimation, forKey: "profileExpansionAnimation")', settings)
        controller = read('submodules/SettingsUI/Sources/ForkExtrasController.swift')
        self.assertEqual(controller.count('.appearanceToggle(2022,'), 1)

    def test_profile_title_leaves_room_for_the_right_buttons(self):
        header = read('submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderNode.swift')
        self.assertIn('trailingIconsWidth', header)
        # Only the collapsed title sits between the pills, drawn at the bar's scale: the full-size name under the
        # avatar (and the username line sharing its width) must not be cut to the bar's gap.
        self.assertIn('let collapsedWidthLimit = (width - rightButtonsReserve * 2.0) / peerInfoCollapsedTitleScale - trailingIconsWidth', header)
        self.assertIn('let titleMinScale: CGFloat = peerInfoCollapsedTitleScale', header)
        # Settings on a 393 pt phone: two pills and an emoji status leave the full-size name ~200 pt, not ~110.
        reserve = 16.0 + 2 * 52.0 + 8.0
        self.assertGreater((393.0 - reserve * 2.0) / 0.6 - 28.0, 190.0)
        # Codemagic 47, 402 pt iPhone, largest text. A 41 pt name needs
        # the page width before collapse and 146 pt between the controls.
        self.assertIn('if !self.isSettings { titleConstrainedSize.width -= 60.0 }', header)
        self.assertIn('min(0.6, 18.0 / max(1.0, floor(listFontSize * 28.0 / 17.0)))', header)
        scale = min(0.6, 18.0 / 41.0)
        available = min(402.0 - 72.0, (402.0 - reserve * 2.0) / scale)
        self.assertEqual(available, 330.0)
        self.assertLessEqual(available * scale, 146.0)


    def test_wallet_state_retry_backs_off(self):
        wallet = read('submodules/WalletContext/Sources/WalletContextImpl.swift')
        self.assertIn('var serverStateRetryFailureCount = 0', wallet)
        self.assertIn('self.serverStateRetryFailureCount = 0', wallet)
        self.assertIn('min(5 * (1 << max(0, self.serverStateRetryFailureCount - 1)), 300)', wallet)
        self.assertNotIn('Task.sleep(nanoseconds: 5_000_000_000)\n        guard !Task.isCancelled,\n              !self.isShutdown', wallet)


    def test_snow_is_a_wired_extras_toggle(self):
        settings = read('submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift')
        # Only the settings struct itself; the Enhanced Power Saving snapshot below it keeps its own copy.
        extras = settings[:settings.index('public struct ForkPowerSavingSnapshot')]
        self.assertEqual(extras.count('snowEnabled'), 6)
        self.assertIn('?? false', settings[settings.index('decodeIfPresent(Bool.self, forKey: "snowEnabled")'):][:120])
        controller = read('submodules/SettingsUI/Sources/ForkExtrasController.swift')
        self.assertIn('.appearanceToggle(1541,', controller)
        self.assertIn('[1603, 1500, 1501, 1541, 2022, 57]', controller)
        self.assertIn('[1508, 1509, 1735, 54, 1521, 1550, 1519]', controller)
        self.assertIn('hideStickerStatus', read('submodules/TelegramUI/Components/Chat/ChatMessageStickerItemNode/Sources/ChatMessageStickerItemNode.swift') .replace('ForkExtrasHotFlags.hideStickerStatus','hideStickerStatus'))
        # The stable id must stay unique: 1540 is the Appearance hub.
        self.assertEqual(controller.count('.appearanceToggle(1541,'), 1)
        shared = read('submodules/TelegramUI/Sources/SharedAccountContext.swift')
        self.assertIn('BananaSnowSettings.enabled = settings.snowEnabled', shared)
        view = read('submodules/TelegramPresentationData/Sources/BananaSnowView.swift')
        self.assertIn('BananaSnowSettings.enabled', view)
        self.assertIn('self.isUserInteractionEnabled = false', view)
        self.assertIn('self.updateBananaSnow(size: layout.size)', read('submodules/ChatListUI/Sources/ChatListController.swift'))
        self.assertIn('self.updateBananaSnow(size: layout.size)', read('submodules/TelegramUI/Sources/ChatControllerNode.swift'))


    def test_disappeared_gifts_use_banana_spy_storage(self):
        storage = read('submodules/TelegramCore/Sources/Arena/BananaSpyStorage.swift')
        self.assertIn('public static var trackDisappearedGifts: Bool', storage)
        self.assertIn('bananaDisappearedGifts', read('submodules/TelegramCore/Sources/SyncCore/SyncCore_Namespaces.swift'))
        # Namespaces are Int8: a larger literal is a compile error, and an id used twice would share one cache collection.
        namespaces = read('submodules/TelegramCore/Sources/SyncCore/SyncCore_Namespaces.swift')
        for name, value in re.findall(r'static let (\w+): Int8 = (\d+)', namespaces):
            self.assertLessEqual(int(value), 127, name)
        cached = namespaces[namespaces.index('struct CachedItemCollection'):]
        ids = re.findall(r'static let (\w+): Int8 = (\d+)', cached[:cached.index('\n    }\n')])
        self.assertEqual(len(ids), len({value for _, value in ids}))
        gifts = read('submodules/TelegramCore/Sources/TelegramEngine/Payments/StarGifts.swift')
        # A failed request must not read as an empty profile: that would mark every remembered gift missing.
        self.assertIn('guard succeeded else {', gifts)
        # The history is read and written only by a context that was asked to track it, whole-list only and bounded.
        self.assertIn('private let canTrackDisappearedGifts: Bool', gifts)
        self.assertIn('tracksDisappearedGifts: Bool = false', gifts)
        self.assertIn('private let bananaGiftHistoryMaxDisappearedCount = 200', gifts)
        self.assertIn('func updateTracksDisappearedGifts(_ tracksDisappearedGifts: Bool)', gifts)
        self.assertNotIn('Donutgram', gifts)
        self.assertIn('disappearedGifts: self.isTrackingDisappearedGifts ? self.giftHistory.filter { $0.isMissing } : []', gifts)
        pane = read('submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/GiftsListView.swift')
        self.assertIn('self.openDisappearedGift(product, lastSeen: disappearedDate)', pane)
        self.assertIn('gift.withoutActions()', pane)
        self.assertIn('self.profileGifts.updateTracksDisappearedGifts(enabled)', pane)
        info = read('submodules/TelegramUI/Components/PeerInfo/PeerInfoData/Sources/PeerInfoData.swift')
        self.assertIn('tracksDisappearedGifts: BananaSpyStorage.trackDisappearedGifts', info)
        self.assertIn('hasDisappearedGifts', info)
        self.assertIn('BananaSpyStorage.trackDisappearedGiftsDidChangeNotification', pane)
        sheet = read('submodules/TelegramUI/Components/Gifts/GiftViewScreen/Sources/GiftViewScreen.swift')
        self.assertIn('deleteDisappearedGift: (() -> Void)? = nil', sheet)
        controller = read('submodules/SettingsUI/Sources/ForkExtrasController.swift')
        self.assertIn('.appearanceToggle(1543,', controller)
        self.assertIn('[55, 56, 1551, 1714, 2020, 1552, 1543, 58]', controller)
        shared = read('submodules/TelegramUI/Sources/SharedAccountContext.swift')
        self.assertIn('BananaSpyStorage.trackDisappearedGifts = settings.showDisappearedGifts', shared)


    def test_round_video_camera_choice(self):
        controller = read('submodules/SettingsUI/Sources/ForkExtrasController.swift')
        self.assertNotIn('Recording round videos', controller)
        self.assertNotIn('.appearanceToggle(2110,', controller)
        settings = read('submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift')
        self.assertIn('decodeIfPresent(Bool.self, forKey: "roundVideoRemembersCamera") ?? false', settings)
        self.assertIn('decodeIfPresent(Bool.self, forKey: "roundVideoStartsWithRear") ?? false', settings)


    def test_chat_list_header_options(self):
        header = read('submodules/TelegramPresentationData/Sources/BananaChatListHeader.swift')
        self.assertIn('hidesConnectionStatus', header)
        controller = read('submodules/ChatListUI/Sources/ChatListController.swift')
        self.assertIn('BananaChatListHeader.current.hidesConnectionStatus', controller)
        self.assertIn('BananaChatListHeader.didChangeNotification', controller)
        self.assertIn('[1601, 52, 1499, 1546, 1547, 1548, 1549, 2703]', read('submodules/SettingsUI/Sources/ForkExtrasController.swift'))
        self.assertIn('BananaChatListHeader.current = BananaChatListHeader(', read('submodules/TelegramUI/Sources/SharedAccountContext.swift'))


    def test_poll_results_before_voting(self):
        poll = read('submodules/TelegramUI/Components/Chat/ChatMessagePollBubbleContentNode/Sources/ChatMessagePollBubbleContentNode.swift')
        self.assertIn('ForkExtrasHotFlags.pollResultsBeforeVoting && !poll.hideResultsUntilClose', poll)
        self.assertIn('self.currentResult != nil && !self.allowsVotingWithResult', poll)
        self.assertEqual(poll.count('_ allowVotingWithResults: Bool, _ constrainedWidth: CGFloat'), 3)
        self.assertIn('[1508, 1509, 1735, 54, 1521, 1550, 1519]', read('submodules/SettingsUI/Sources/ForkExtrasController.swift'))
        self.assertIn('pollResultsBeforeVoting: settings.pollResultsBeforeVoting', read('submodules/TelegramUI/Sources/ChatHistoryListNode.swift'))


    def test_presence_display_options(self):
        display = read('submodules/TelegramPresentationData/Sources/BananaPresenceDisplay.swift')
        self.assertIn('exactLastSeen', display)
        formatting = read('submodules/TelegramStringFormatting/Sources/PresenceStrings.swift')
        self.assertIn('let expanded = (expanded && !presenceDisplay.relativeLastSeen) || presenceDisplay.exactLastSeen', formatting)
        item = read('submodules/ChatListUI/Sources/Node/ChatListItem.swift')
        self.assertIn('BananaPresenceDisplay.current.showsOfflineDot', item)
        self.assertEqual(item.count('bananaPresenceIcon('), 7)
        self.assertIn('[55, 56, 1551, 1714, 2020, 1552, 1543, 58]', read('submodules/SettingsUI/Sources/ForkExtrasController.swift'))


    def test_island_follows_the_app_icon(self):
        palette = read('submodules/TelegramPresentationData/Sources/BananaIslandPalette.swift')
        # One entry per alternate icon in the bundle, and the default icon is BlueIcon.
        import subprocess
        tracked = subprocess.check_output(['git', 'ls-files', 'Telegram/Telegram-iOS/*.alticon/*'], cwd=ROOT).decode().splitlines()
        icons = sorted({path.split('/')[2][:-len('.alticon')] for path in tracked})
        for icon in icons:
            self.assertIn('"%s":' % icon, palette)
        self.assertIn('colors[iconName ?? "BlueIcon"]', palette)
        shared = read('submodules/TelegramUI/Sources/SharedAccountContext.swift')
        self.assertIn('BananaIslandPalette.colors(iconName: self.applicationBindings.getAlternateIconName())', shared)
        self.assertIn('Notification.Name("BananaIslandPalette.iconDidChange")', read('submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift'))
        self.assertIn('Notification.Name("BananaIslandPalette.iconDidChange")', palette)
        self.assertIn('[1618, 1531, 1532, 1553, 1619]', read('submodules/SettingsUI/Sources/ForkExtrasController.swift'))


    def test_tiktok_and_shorts_link_download(self):
        sources = os.path.join(ROOT, 'submodules/BananaLinkDownloader/Sources')
        names = sorted(os.listdir(sources))
        self.assertEqual(len(names), 9)  # incl. BananaMediaURLPolicy.swift
        for name in names:
            text = (pathlib.Path(sources) / name).read_text(encoding='utf-8')
            self.assertNotIn('donutgram', text.lower())
            self.assertNotRegex(text, r'\bDG[A-Z]')
        chat = read('submodules/TelegramUI/Sources/ChatController+BananaLinkDownload.swift')
        # Off by default and never in a secret chat or a chat where media is banned or paid.
        self.assertIn('ForkExtrasHotFlags.downloadTikTok', chat)
        self.assertIn('Namespaces.Peer.SecretChat', chat)
        self.assertIn('sendPaidMessageStars != nil', chat)
        # A failed or cancelled download sends the original message.
        self.assertIn('outgoing = [template]', chat)
        send = read('submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift')
        self.assertIn('strongSelf.bananaInterceptLinkSend(transformedMessages, peerId: peerId)', send)
        self.assertIn('//submodules/BananaLinkDownloader:BananaLinkDownloader', read('submodules/TelegramUI/BUILD'))
        self.assertIn('self.downloadTikTok = try container.decodeIfPresent(Bool.self, forKey: "downloadTikTok") ?? false', read('submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift'))


    def test_reply_to_a_deleted_message_is_sent_as_a_quote(self):
        quote = read('submodules/TelegramCore/Sources/Arena/BananaDeletedReplyQuote.swift')
        # The server no longer has the message, so the reply attribute must be dropped and the quote put in the text.
        self.assertIn('source.attributes.contains(where: { $0 is DeletedMessageAttribute })', quote)
        self.assertIn('replyToMessageId: nil', quote)
        self.assertIn('Namespaces.Peer.SecretChat', quote)
        enqueue = read('submodules/TelegramCore/Sources/PendingMessages/EnqueueMessage.swift')
        self.assertIn('BananaDeletedReplyQuote.quotedMessage(transaction: transaction, peerId: peerId, message: updatedMessage)', enqueue)
        self.assertIn('[1605, 65, 1557, 1558, 67, 69, 68],', read('submodules/SettingsUI/Sources/ForkExtrasController.swift'))

    def test_exact_counts_and_voice_send_confirmation(self):
        fmt = read('submodules/TelegramPresentationData/Sources/NumericFormat.swift')
        # Exact counts bypass the "1.2K" shortening, and the flag is a plain atomic.
        self.assertIn('if BananaExactCounts.enabled {\n        return presentationStringsFormattedNumber(Int64(count), "\\u{2009}")', fmt)
        ctl = read('submodules/SettingsUI/Sources/ForkExtrasController.swift')
        self.assertIn('[1605, 65, 1557, 1558, 67, 69, 68],', ctl)
        self.assertIn('[2042, 1515, 1516, 1559, 1612]', ctl)
        shared = read('submodules/TelegramUI/Sources/SharedAccountContext.swift')
        self.assertIn('BananaExactCounts.enabled = settings.exactCounts', shared)
        self.assertIn('BananaVoiceSendConfirmation.enabled = settings.confirmVoiceSend', shared)
        # Releasing the record button opens the preview instead of sending, so the user sends from there.
        rec = read('submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift')
        self.assertIn('if BananaVoiceSendConfirmation.enabled, case .send = action {\n            updatedAction = .preview', rec)
        prefs = read('submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift')
        for name in ('exactCounts', 'confirmVoiceSend'):
            self.assertIn('self.%s = try container.decodeIfPresent(Bool.self, forKey: "%s") ?? false' % (name, name), prefs)
            self.assertIn('try container.encode(self.%s, forKey: "%s")' % (name, name), prefs)

    def test_ghost_exceptions_are_per_chat(self):
        core = read('submodules/TelegramCore/Sources/State/ManagedLocalInputActivities.swift')
        self.assertIn('public static func shouldSuppressMessageReads(accountPeerId: PeerId, peerId: PeerId) -> Bool {\n        return shouldSuppressMessageReads && !isException(accountPeerId: accountPeerId, peerId: peerId)', core)
        self.assertIn('return suppressOutgoingActivity && !isException(accountPeerId: accountPeerId, peerId: peerId)', core)
        # Typing goes through one chokepoint that knows the peer.
        self.assertIn('if ForkGhostModeSettings.suppressesOutgoingActivity(accountPeerId: accountPeerId, peerId: peerId) {', core)
        self.assertIn('ForkGhostModeSettings.shouldSuppressMessageReads(accountPeerId: stateManager.accountPeerId, peerId: index.id.peerId)', read('submodules/TelegramCore/Sources/TelegramEngine/Messages/ApplyMaxReadIndexInteractively.swift'))
        self.assertIn('ForkGhostModeSettings.shouldSuppressMessageReads(accountPeerId: accountPeerId, peerId: message.id.peerId)', read('submodules/TelegramCore/Sources/TelegramEngine/Messages/MarkMessageContentAsConsumedInteractively.swift'))
        install = read('submodules/TelegramCore/Sources/TelegramEngine/Messages/InstallInteractiveReadMessagesAction.swift')
        self.assertEqual(install.count('ForkGhostModeSettings.shouldSuppressMessageReads {'), 0)
        history = read('submodules/TelegramUI/Sources/ChatHistoryListNode.swift')
        self.assertIn('ForkGhostModeSettings.shouldSuppressMessageReads(accountPeerId: self.context.account.peerId, peerId: peerId)', history)
        menu = read('submodules/ChatListUI/Sources/ChatContextMenus.swift')
        self.assertIn('ForkGhostModeSettings.setException(accountPeerId: context.account.peerId, peerId: peerId, !isException)', menu)

    def test_queue_threads_and_locations_use_account_scoped_permissions(self):
        queue = read('submodules/TelegramCore/Sources/State/ManagedSynchronizeConsumeMessageContentsOperations.swift')
        self.assertIn('filterByPeerId: peerId, limit: 10', queue)
        self.assertIn('readPermittedPeerIds(accountPeerId: stateManager.accountPeerId)', queue)  # exceptions plus an open Read on Interact chat
        self.assertIn('shouldSuppressMessageReads(accountPeerId: stateManager.accountPeerId, peerId: $0.peerId)', queue)
        threads = read('submodules/TelegramCore/Sources/TelegramEngine/Messages/ReplyThreadHistory.swift')
        self.assertIn('shouldSuppressMessageReads(accountPeerId: self.account.peerId, peerId: peerId)', threads)
        self.assertLess(threads.index('shouldSuppressMessageReads(accountPeerId: self.account.peerId, peerId: peerId)'), threads.index('addPendingThreadRead(transaction: transaction, peerId: peerId, threadId: threadId'))

    def test_mass_delete_reports_queued_requests_and_does_not_silently_truncate(self):
        source = read('submodules/ChatListUI/Sources/BananaDeleteOwnMessages.swift')
        self.assertNotIn('maximumMessageCount', source)
        self.assertNotIn('added == 0', source)
        self.assertIn('seen.insert(message.id).inserted', source)
        self.assertIn('if result.completed || nextState == state {', source)
        self.assertIn('complete: result.completed', source)
        self.assertIn('start(completed:', source)  # Engine deletion completes without emitting a Void value.
        self.assertIn('cancelled.swap(true)', source)
        menu = read('submodules/ChatListUI/Sources/ChatContextMenus.swift')
        self.assertIn('case let .deleting(queued, total):', menu)
        self.assertIn('case let .finished(queued, searchComplete):', menu)
        self.assertIn('Search stopped before completion', menu)

    def test_user_cancel_stops_send_without_overwriting_new_input(self):
        source = read('submodules/TelegramUI/Sources/ChatController+BananaLinkDownload.swift')
        self.assertIn('userCancelled = true', source)
        body = source.split('if userCancelled {', 1)[1].split('let outgoing:', 1)[0]
        self.assertIn('backgroundTask.end()', body)
        self.assertIn('effectiveInputState.inputText.length == 0', body)
        self.assertIn('withUpdatedEffectiveInputState(originalInputState)', body)
        self.assertIn('return', body)
        self.assertNotIn('enqueueMessages', body)
        fetcher = read('submodules/BananaLinkDownloader/Sources/BananaMediaFetcher.swift')
        finish = fetcher.split('didFinishDownloadingTo location:', 1)[1].split('didCompleteWithError', 1)[0]
        self.assertLess(finish.index('size.int64Value <= download.maxBytes'), finish.index('moveItem'))

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift unavailable locally; account isolation executes in macOS CI')
    def test_actual_exception_store_isolates_accounts_and_persists_revocations(self):
        policy = read('submodules/TelegramCore/Sources/State/ManagedLocalInputActivities.swift')
        production = policy.split('    private static let exceptionsKey =', 1)[1].split("    /// True when Don't Read is on, for a read not tied to one chat.", 1)[0]
        production = '    private static let exceptionsKey =' + production
        # Use an isolated UserDefaults key while executing the real store, locking and predicates.
        production = production.replace('ForkGhostModeSettings.exceptionPeers.v2', 'BananaGram.fixture.' + os.urandom(8).hex())
        fixture = r'''import Foundation
struct PeerId: Hashable { let value: Int64; init(_ value: Int64) { self.value = value }; func toInt64() -> Int64 { value } }
final class Atomic<T> {
    private var value: T
    init(value: T) { self.value = value }
    func with<R>(_ f: (T) -> R) -> R { f(value) }
    func modify(_ f: (T) -> T) -> T { value = f(value); return value }
}
enum Policy {
    static var shouldSuppressMessageReads = true
    static var suppressOutgoingActivity = true
    static let didChangeNotification = Notification.Name("fixture")
    struct State { var interactOverrideActive = false; var interactOverrideAccountPeerId: Int64? = nil; var interactOverridePeerId: Int64? = nil }
    static let state = Atomic<State>(value: State())
    static func openWindow(account: PeerId, chat: PeerId) { _ = state.modify { _ in State(interactOverrideActive: true, interactOverrideAccountPeerId: account.toInt64(), interactOverridePeerId: chat.toInt64()) } }
    static func closeWindow() { _ = state.modify { _ in State() } }
''' + production.replace('public static', 'static') + r'''
    static func verifyPersistence() {
        precondition(loadExceptionPeers() == exceptionPeers.with { $0 })
        UserDefaults.standard.removeObject(forKey: exceptionsKey)
    }
}
let a = PeerId(100), b = PeerId(200), chat = PeerId(300)
Policy.setException(accountPeerId: a, peerId: chat, true)
precondition(!Policy.shouldSuppressMessageReads(accountPeerId: a, peerId: chat))
precondition(Policy.shouldSuppressMessageReads(accountPeerId: b, peerId: chat))
precondition(!Policy.suppressesOutgoingActivity(accountPeerId: a, peerId: chat))
precondition(Policy.suppressesOutgoingActivity(accountPeerId: b, peerId: chat))
precondition(Policy.exceptionPeerIds(accountPeerId: a) == [chat])
Policy.setException(accountPeerId: b, peerId: chat, true)
Policy.setException(accountPeerId: a, peerId: chat, false)
precondition(Policy.shouldSuppressMessageReads(accountPeerId: a, peerId: chat))
precondition(!Policy.shouldSuppressMessageReads(accountPeerId: b, peerId: chat))
// A Read on Interact window allows reads in its own chat of its own account only (31 Oct audit, C-7).
let other = PeerId(400)
Policy.openWindow(account: a, chat: other)
precondition(!Policy.shouldSuppressMessageReads(accountPeerId: a, peerId: other))
precondition(Policy.shouldSuppressMessageReads(accountPeerId: b, peerId: other))
precondition(Policy.shouldSuppressMessageReads(accountPeerId: a, peerId: chat))
precondition(Policy.interactOverrideActive(accountPeerId: a) && !Policy.interactOverrideActive(accountPeerId: b))
precondition(Policy.readPermittedPeerIds(accountPeerId: a) == [other])
precondition(Policy.readPermittedPeerIds(accountPeerId: b) == [chat])
Policy.closeWindow()
precondition(Policy.shouldSuppressMessageReads(accountPeerId: a, peerId: other))
precondition(Policy.readPermittedPeerIds(accountPeerId: a) == [])
Policy.verifyPersistence()
print("Account-scoped ghost exceptions: isolation/persistence/revocation/override window passed")
'''
        with tempfile.TemporaryDirectory() as directory:
            source = pathlib.Path(directory) / 'main.swift'
            binary = pathlib.Path(directory) / 'fixture'
            source.write_text(fixture, encoding='utf-8')
            subprocess.run(['swiftc', str(source), '-o', str(binary)], check=True, timeout=120)
            subprocess.run([str(binary)], check=True, timeout=30)

    def test_hide_activity_by_type_and_delete_own_messages(self):
        core = read('submodules/TelegramCore/Sources/State/ManagedLocalInputActivities.swift')
        self.assertIn('if let activity, BananaActivityHiding.hides(activity), !ForkGhostModeSettings.isException(accountPeerId: accountPeerId, peerId: peerId) {', core)
        hiding = read('submodules/TelegramCore/Sources/Arena/BananaActivityHiding.swift')
        self.assertIn('case .recordingVoice, .recordingInstantVideo:', hiding)
        self.assertIn('case .uploadingFile, .uploadingPhoto, .uploadingVideo, .uploadingInstantVideo:', hiding)
        # The group-call speaking indicator is never one of the hidden kinds.
        self.assertNotIn('speakingInGroupCall', hiding)
        ctl = read('submodules/SettingsUI/Sources/ForkExtrasController.swift')
        self.assertIn('(.ghost, [[1560, 1561, 1562], [1770, 1771, 1772]])', ctl)
        self.assertIn('BananaActivityHiding.update(text: settings.hideTypingText', read('submodules/TelegramUI/Sources/SharedAccountContext.swift'))
        own = read('submodules/ChatListUI/Sources/BananaDeleteOwnMessages.swift')
        self.assertIn('fromId: accountPeerId', own)
        self.assertIn('type: .forEveryone', own)
        self.assertIn('BananaDeleteOwnMessages.isGroup(peer)', read('submodules/ChatListUI/Sources/ChatContextMenus.swift'))

    def test_mutual_contact_row_range_selection_and_video_to_voice(self):
        items = read('submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoProfileItems.swift')
        # The row sits directly under id, before dc, and never shows for the account itself or a bot.
        self.assertLess(items.index('fork_profile_id'), items.index('fork_mutual_contact'))
        self.assertLess(items.index('fork_mutual_contact'), items.index('fork_dc'))
        self.assertIn('case let .user(user)? = data.peer, user.id != context.account.peerId, user.botInfo == nil', items)
        self.assertIn('user.flags.contains(.mutualContact)', items)
        menu = read('submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift')
        self.assertIn('if let selectionState = self.presentationInterfaceState.interfaceState.selectionState {', menu)
        self.assertIn('withToggledSelectedMessages(rangeIds, value: true)', menu)
        ctx = read('submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift')
        self.assertIn('forkVideoToVoice(context: context, fileReference:', ctx)
        self.assertIn('file.isVideo, !file.isAnimated', ctx)
        conv = read('submodules/TelegramUI/Components/AttachmentFileController/Sources/ForkAudioToVoice.swift')
        self.assertIn('"video/mp4": "mp4"', conv)
        self.assertIn('public func forkVideoToVoice', conv)

    def test_profile_action_buttons_keep_their_rounded_shape_without_a_glass_rim(self):
        button = read('submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderButtonNode.swift')
        # Use the same classic radius for the mask and the context-menu source.
        self.assertIn('let cornerRadius = min(21.0, backgroundFrame.height * 0.5, backgroundFrame.width * 0.5)', button)
        self.assertIn('updateCornerRadius(layer: self.backgroundView.layer, cornerRadius: cornerRadius)', button)
        self.assertIn('UIBezierPath(roundedRect: backgroundFrame, cornerRadius: cornerRadius)', button)
        self.assertNotIn('glassEdgeView', button)
        header = read('submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderNode.swift')
        # Both profile-colour paths (star gift and ordinary profile colour) use the light veil in BananaGram themes.
        self.assertEqual(header.count('presentationData.theme.bananaGramReference != nil'), 2)

    def test_branded_themes_draw_profile_action_glyphs_as_system_symbols(self):
        button = read('submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderButtonNode.swift')
        self.assertIn('let usesSystemSymbols = presentationData.theme.bananaGramReference != nil', button)
        for symbol in ('bubble.left', 'phone', 'video', 'person.crop.circle.badge.plus', 'magnifyingglass', 'stop.circle'):
            self.assertIn('symbolName = "%s"' % symbol, button)
        # The bundled artwork stays as the fallback for other themes and for a symbol the system lacks.
        self.assertIn('} else if let imageName = imageName, let image = generateTintedImage(image: UIImage(bundleImageName: imageName)', button)


    def test_chat_files_are_imported_as_sandbox_copies(self):
        # The Telegram 13 merge dropped `mode: .import` here, so the picker handed back security-scoped
        # URLs and a bookmark that could not be resolved when the upload ran: files never left the chat.
        menu = read('submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift')
        self.assertIn('legacyICloudFilePicker(theme: strongSelf.presentationData.theme, mode: .import, hasMultiselection: !editingMessage, documentTypes: documentTypes,', menu)
        poll = read('submodules/TelegramUI/Components/ComposePollScreen/Sources/PollAttachmentScreen.swift')
        self.assertIn('legacyICloudFilePicker(theme: presentationData.theme, mode: .import, documentTypes: ["public.item"]', poll)


    def test_paste_accepts_quicktime_movies_from_photos(self):
        panel = read('submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift')
        self.assertIn('pasteboard.data(forPasteboardType: "com.apple.quicktime-movie")', panel)
        node = read('submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift')
        self.assertIn('(isQuickTime ? "mov" : "mp4")', node)

    def test_background_handler_trims_cached_data_contexts(self):
        app = read('submodules/TelegramUI/Sources/AppDelegate.swift')
        i = app.index('cleared postbox caches on background')
        window = app[i - 1800:i]
        self.assertIn('context.account.postbox.clearCaches()', window)
        self.assertIn('context.account.trimCachedData()', window)

    def test_log_findings_background_work_is_bounded(self):
        # Device logs: three overlapping cleanup tasks each reindexed every media item (~4 GB written a day),
        # and a build without StoreKit products asked the store every 10 seconds for two days.
        app = read('submodules/TelegramUI/Sources/AppDelegate.swift')
        self.assertIn('if self.cleanupTaskRunning.swap(true) {', app)
        self.assertEqual(app.count('self.cleanupTaskRunning.swap(false)'), 3)
        # Device log 2026-10-16/17: five full passes a day; one per 20 hours is enough.
        self.assertIn('last.intValue >= now - 20 * 60 * 60', app)
        self.assertIn('UserDefaults.standard.set(now as NSNumber, forKey: backgroundIndexKey)', app)
        self.assertLess(app.index('forKey: backgroundIndexKey)'), app.index('Executing cleanup task'))
        iap = read('submodules/InAppPurchaseManager/Sources/InAppPurchaseManager.swift')
        self.assertIn('min(10.0 * pow(2.0, Double(min(self.productRequestRetryCount, StoreProductCatalog.maximumRetryExponent))), 900.0)', iap)
        self.assertIn('private static let maximumRetryExponent = 7', iap)
        # Device log (30 Oct): every account context and every launch climbed the ladder again, 218 requests a
        # day for a build with no products. All accounts now share the same catalog and retry state.
        self.assertIn('static let shared = StoreProductCatalog()', iap)
        self.assertIn('return StoreProductCatalog.shared.availableProducts', iap)
        manager_init = iap.split('public init(engine: SomeTelegramEngine)', 1)[1].split('deinit', 1)[0]
        self.assertNotIn('requestProducts()', manager_init)
        catalog_access = iap.split('var availableProducts: Signal<[SKProduct]', 1)[1].split('private func requestProducts()', 1)[0]
        self.assertIn('deferred', catalog_access)
        self.assertIn('self.requestProducts()', catalog_access)
        self.assertIn('UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: StoreProductCatalog.emptyProductsAnswerKey)', iap)
        self.assertIn('self.productRequestRetryCount = StoreProductCatalog.maximumRetryExponent', iap)
        self.assertIn('UserDefaults.standard.removeObject(forKey: StoreProductCatalog.emptyProductsAnswerKey)', iap)
        self.assertIn('self.productRequestRetryCount = 0', iap)
        picker = read('submodules/LegacyMediaPickerUI/Sources/LegacyICloudFilePicker.swift')
        self.assertIn('source: "cancel"', picker)


    def test_call_start_ignores_a_repeat_tap_while_callkit_answers_slowly(self):
        # Device log 19:19: CallKit answered a start 10 s late, the user tapped Call again after 1.4 s and the
        # second tap orphaned the first start. One pending start per peer, and a 1 s watchdog (CallKit
        # performs the action within 10-200 ms when it is healthy).
        src = read('submodules/TelegramCallsUI/Sources/CallKitIntegration.swift')
        start = src.split('func startCall(context: AccountContext, peerId: EnginePeer.Id, phoneNumber: String?, isVideo: Bool', 1)[1]
        # The duplicate guard must match the SAME account context and peer, not
        # orphan another account's start for a peer with the same numeric ID.
        repeat = start[:start.index('let uuid = UUID()')]
        self.assertIn('if let current = self.currentStartCallAccount, current.1 === context', repeat)
        self.assertIn('self.currentStartCallPeerId == peerId, CACurrentMediaTime() - self.currentStartCallTimestamp < 6.0', repeat)
        self.assertIn('self.currentStartCallAuthorization?.permits() ?? true', repeat)
        self.assertIn('ignoring a repeated start call', repeat)
        self.assertIn('return false', repeat)
        self.assertIn('Queue.mainQueue().after(1.0, {\n            fallBack("perform action did not arrive in time")', start)
        # Every terminal/reset/transfer path must clear the paired pending peer,
        # not just the two original ordinary callback paths.
        cleared = re.findall(r'self\.currentStartCallAccount = nil\s+self\.currentStartCallPeerId = nil', src)
        self.assertGreaterEqual(len(cleared), 5)
        self.assertEqual(len(cleared), src.count('self.currentStartCallAccount = nil'))
        self.assertEqual(len(cleared), src.count('self.currentStartCallPeerId = nil'))


    def test_wallet_server_state_requests_respect_the_failure_cooldown(self):
        # Device log: 764 refused wallet.getState calls in 38 h (148 in one hour) because every foreground,
        # network or account event called requestServerWalletState ahead of the retry delay.
        src = read('submodules/WalletContext/Sources/WalletContextImpl.swift')
        request = src.split('func requestServerWalletState(forceRefreshAfterCurrent: Bool = false) {', 1)[1].split('private func performServerWalletStateRequest', 1)[0]
        self.assertIn('!forceRefreshAfterCurrent', request)
        self.assertIn('self.serverStateRetryDelay() > 0.5', request)
        self.assertIn('self.scheduleServerStateRetry()', request)
        cooldown = src.split('func serverStateCooldown() -> TimeInterval {', 1)[1].split('func requestServerWalletState', 1)[0]
        self.assertIn('if self.walletScreenCount > 0 {\n            return base', cooldown)
        self.assertIn('return min(base * 4.0, 900.0)', cooldown)
        # Device log (8 Nov, build 4505): the 15-minute cap still asked every ~11 min per account for two days, every
        # answer the same 400. A refusal is left alone for hours while no wallet screen is open.
        self.assertIn('if self.serverStateLastFailureWasRefusal {\n            return WalletContextImpl.serverStateIdleRefusalCooldown', cooldown)
        self.assertIn('static let serverStateIdleRefusalCooldown: TimeInterval = 6.0 * 60.0 * 60.0', src)
        self.assertIn('static let serverStateRefusalMemory: CFAbsoluteTime = WalletContextImpl.serverStateIdleRefusalCooldown', src)
        demand = src.split('func updateWalletScreenDemand(_ demand: WalletScreenDemand) {', 1)[1].split('self.evaluateRuntimeDemand()', 1)[0]
        self.assertIn('if previousWalletCount == 0 && self.walletScreenCount > 0, self.serverStateLastFailureWasRefusal {', demand)
        self.assertIn('let failedAt = CFAbsoluteTimeGetCurrent()', src)
        self.assertIn('self.serverStateLastFailureTimestamp = failedAt', src)
        self.assertIn('let delaySeconds = self.serverStateRetryDelay()', src)

    def test_ghost_flags_have_one_direction_from_settings_to_the_mirror(self):
        # 31 Oct audit, C-6: ForkGhostModeSettings mirrors the ghost fields of ForkExtrasSettings (read at cold launch,
        # before the account settings arrive). Every field must reach the mirror, through one function, and nothing
        # but the stories prompt (which writes both) may set the mirror on its own.
        shared = read('submodules/TelegramUI/Sources/SharedAccountContext.swift')
        push = shared.split('private static func pushForkExtrasToEngineStatics(', 1)[1].split('// Wait for persisted preferences', 1)[0]
        for mirror, setting in [('suppressOutgoingActivity', 'ghostDontSendTyping'), ('suppressOnline', 'ghostDontSendOnline'), ('suppressMessageReads', 'ghostDontReadMessages'), ('suppressStoryViews', 'ghostDontReadStories'), ('goOfflineAutomatically', 'ghostGoOfflineAutomatically'), ('readOnInteract', 'ghostReadOnInteract')]:
            self.assertIn(mirror + ': settings.' + setting, push)
        self.assertEqual(sum(path.read_text(encoding='utf-8').count('ForkGhostModeSettings.applyPreferences(') for path in (ROOT / 'submodules').rglob('*.swift')), 1)
        writers = [str(path.relative_to(ROOT)) for path in (ROOT / 'submodules').rglob('*.swift') if re.search(r'ForkGhostModeSettings\.(suppressOutgoingActivity|suppressOnline|suppressMessageReads|suppressStoryViews|goOfflineAutomatically|readOnInteract) = ', path.read_text(encoding='utf-8'))]
        writers = [path.replace('\\', '/') for path in writers]
        self.assertEqual(writers, ['submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/OpenStories.swift'])
        stories = read('submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/OpenStories.swift')
        self.assertIn('updated.ghostDontReadStories = true', stories)

    def test_read_on_interact_window_belongs_to_one_chat_of_one_account(self):
        # 31 Oct audit, C-7: the window opened by a send allowed reads in every chat of every account, and online for
        # every account, for its 1.5 s.
        policy = read('submodules/TelegramCore/Sources/State/ManagedLocalInputActivities.swift')
        self.assertIn('public static func beginReadOnInteractOverride(accountPeerId: PeerId, peerId: PeerId,', policy)
        per_chat = policy.split('public static func shouldSuppressMessageReads(accountPeerId: PeerId, peerId: PeerId) -> Bool {', 1)[1].split('}', 1)[0]
        self.assertIn('!interactOverrideAllowsReads(accountPeerId: accountPeerId, peerId: peerId)', per_chat)
        global_reads = policy.split('public static var shouldSuppressMessageReads: Bool {', 1)[1].split('\n    }', 1)[0]
        self.assertNotIn('interactOverrideActive', global_reads)
        global_online = policy.split('public static var shouldSuppressOnline: Bool {', 1)[1].split('\n    }', 1)[0]
        self.assertNotIn('interactOverrideActive', global_online)
        allows = policy.split('private static func interactOverrideAllowsReads(', 1)[1].split('\n    }', 1)[0]
        self.assertIn('current.interactOverrideAccountPeerId == accountPeerId.toInt64()', allows)
        self.assertIn('current.interactOverridePeerId == peerId.toInt64()', allows)
        chat = read('submodules/TelegramUI/Sources/ChatController.swift')
        self.assertIn('ForkGhostModeSettings.beginReadOnInteractOverride(accountPeerId: self.context.account.peerId, peerId: peerId)', chat)
        presence = read('submodules/TelegramCore/Sources/State/ManagedAccountPresence.swift')
        manager = presence.split('final class AccountPresenceManagerImpl', 1)[1]
        self.assertNotIn('ghost.ghostHidesOnline,', manager)
        self.assertNotIn('ghost.ghostAutomaticOffline)', manager)
        self.assertIn('ghost.ghostAutomaticOffline(accountPeerId: self.accountPeerId)', manager)
        consume = read('submodules/TelegramCore/Sources/State/ManagedSynchronizeConsumeMessageContentsOperations.swift')
        self.assertIn('ForkGhostModeSettings.readPermittedPeerIds(accountPeerId: stateManager.accountPeerId)', consume)

    def test_round_video_from_gallery_is_encoded_lossily_once(self):
        picker = read('submodules/LegacyMediaPickerUI/Sources/LegacyMediaPickers.swift')
        self.assertIn('isRoundVideo ? [.instantRoundVideo] : [.supportsStreaming]', picker)
        self.assertIn('videoMessageDimensions(for: adjustments.cropRect.size)', picker)

    def test_wallet_server_state_refusal_backs_off_at_once_and_across_launches(self):
        # Device log (build 4365): wallet.getState answered 400 every time, yet each relaunch (several an hour) and
        # each account started the backoff again from 20 s, so the app asked ~25 times an hour.
        src = read('submodules/WalletContext/Sources/WalletContextImpl.swift')
        refusal = src.split('static func isServerStateRefusal(_ error: Error) -> Bool {', 1)[1].split('func shutdown()', 1)[0]
        self.assertIn('error as? WalletGetStateError', refusal)
        self.assertIn('code >= 400 && code < 500', refusal)
        failure = src.split('self.logger.error("wallet_state_failed", error)', 1)[1].split('self.scheduleServerStateRetry()', 1)[0]
        self.assertIn('let serverRefused = WalletContextImpl.isServerStateRefusal(error)', failure)
        self.assertIn('error: serverRefused ? .unavailable : .network', failure)
        self.assertIn('if serverRefused {', failure)
        self.assertIn('self.serverStateRetryFailureCount = WalletContextImpl.serverStateMaximumFailureCount', failure)
        self.assertIn('self.serverStateLastFailureWasRefusal = true', failure)
        self.assertIn('UserDefaults.standard.set(failedAt, forKey: self.serverStateRefusalDefaultsKey)', failure)
        init = src.split('self.streamingURLProvider = WalletStreamingURLProvider(engine: engine, logger: logger)', 1)[1].split('self.currentState = initialState', 1)[0]
        self.assertIn('UserDefaults.standard.double(forKey: refusalDefaultsKey)', init)
        self.assertIn('CFAbsoluteTimeGetCurrent() - refusedAt < WalletContextImpl.serverStateRefusalMemory', init)
        self.assertIn('UserDefaults.standard.removeObject(forKey: self.serverStateRefusalDefaultsKey)', src)


    def test_untrusted_numbers_and_names_cannot_trap_or_bloat(self):
        settings = read('submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift')
        self.assertNotIn('Int32(UserDefaults.standard.integer', settings)
        self.assertNotRegex(settings, r'Int32\s*\(\s*(?:defaults|UserDefaults\.standard)\.integer\s*\(')
        # Folder storage now injects UserDefaults while retaining .standard as
        # its production default. Both actual reads must still clamp, not trap.
        start = settings.index('public enum ForkLastChatListFilter {')
        storage = settings[start:settings.index('\n}', start) + 2]
        self.assertEqual(storage.count('Int32(clamping: defaults.integer(forKey:'), 2)
        self.assertIn('defaults: UserDefaults = .standard) -> Int32?', storage)
        self.assertIn('return Int32(clamping: defaults.integer(forKey: accountKey))', storage)
        self.assertIn('let migrated = Int32(clamping: defaults.integer(forKey: legacyKey))', storage)
        self.assertIn('defaults.set(Int(migrated), forKey: accountKey)', storage)
        self.assertIn('defaults.removeObject(forKey: legacyKey)', storage)
        processor = read('submodules/BananaLinkDownloader/Sources/BananaMediaProcessor.swift')
        self.assertIn('guard width.isFinite, height.isFinite, width >= 1.0, height >= 1.0, width <= 65535.0, height <= 65535.0 else {', processor)
        chat = read('submodules/TelegramUI/Sources/ChatController+BananaLinkDownload.swift')
        self.assertNotIn('Int32(video.', chat)
        self.assertNotIn('Int32(photo.', chat)
        self.assertNotIn('Int32(thumbnail.', chat)
        audio = read('submodules/TelegramUI/Components/AttachmentFileController/Sources/ForkAudioToVoice.swift')
        self.assertIn('let isPlainExtension = ', audio)
        self.assertIn('private let forkMaximumVoiceSeconds = 3600', audio)
        self.assertIn('totalBytes > forkMaximumVoiceSeconds * 96000', audio)
        self.assertIn('size <= 64 * 1024 * 1024', audio)

        # Run the actual extracted production storage on real Foundation in
        # portable CI, using a unique disposable suite rather than user data.
        if shutil.which('swiftc'):
            fixture = r'''import Foundation
public enum EnginePeer {
    public struct Id {
        let value: Int64
        public func toInt64() -> Int64 { value }
    }
}
''' + storage + r'''
func exercise() {
    let domain = "BananaGramNumericRegression-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let legacyKey = "ForkExtras.lastChatListFilterId"
    let a = EnginePeer.Id(value: 1001)
    let b = EnginePeer.Id(value: 1002)
    let c = EnginePeer.Id(value: 1003)
    let untouched = EnginePeer.Id(value: 1004)

    precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: a, defaults: defaults) == nil)
    ForkLastChatListFilter.setStoredId(0, accountPeerId: c, defaults: defaults)
    precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: c, defaults: defaults) == 0)
    // UserDefaults on Linux can normalize a machine-word extreme instead
    // of returning the exact input (Int.max was observed at that boundary).
    // The nearby out-of-Int32 values are exact overflow witnesses on both
    // platforms. Machine-word cases separately check the Int that Foundation
    // actually returns, not an unsupported full-width persistence assumption.
    func expected(_ actual: Int, fixed: Int32?) -> Int32 {
        if let fixed {
            precondition(fixed == Int32.max ? actual > Int(Int32.max) : actual < Int(Int32.min),
                         "Foundation must deliver a genuine out-of-Int32 value for the clamp witness")
            return fixed
        }
        return Int32(clamping: actual)
    }
    let cases: [(Int, Int32?)] = [
        (Int(Int32.max) + 1, Int32.max), (Int(Int32.min) - 1, Int32.min),
        (Int.max, nil), (Int.min, nil)
    ]
    for (value, fixed) in cases {
        let scopedKey = legacyKey + ".1001"
        defaults.set(value, forKey: scopedKey)
        precondition(defaults.object(forKey: scopedKey) != nil)
        let scoped = expected(defaults.integer(forKey: scopedKey), fixed: fixed)
        precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: a, defaults: defaults) == scoped)
        defaults.removeObject(forKey: legacyKey + ".1002")
        defaults.set(value, forKey: legacyKey)
        precondition(defaults.object(forKey: legacyKey) != nil)
        let legacy = expected(defaults.integer(forKey: legacyKey), fixed: fixed)
        precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: a, defaults: defaults) == scoped)
        precondition(defaults.object(forKey: legacyKey) != nil)
        precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: b, defaults: defaults) == legacy)
        precondition(defaults.integer(forKey: legacyKey + ".1002") == Int(legacy))
        precondition(defaults.object(forKey: legacyKey) == nil)
        precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: untouched, defaults: defaults) == nil)
        precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: c, defaults: defaults) == 0)
    }
}
exercise()
print("Actual folder storage: proven Int32 overflow clamps, Foundation-normalized Int limits, isolated migration and explicit zero passed")
'''
            self.run_swift_fixture(fixture)


if __name__ == '__main__':
    unittest.main()
