"""Pin the five production fixes for the build 4777 forensic defects.

These checks run without Swift. They read the production sources and assert
the Sendable catalog fetch, volume-button observer, AVPlayer end observers,
account-switch teardown, and forum-thread retry classification.
"""
from __future__ import annotations

import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


class Forensic4777Fixes(unittest.TestCase):
    def test_web_proxy_catalog_uses_sendable_accumulator(self):
        source = read("submodules/WebProxyTransport/Sources/WebProxyCatalog.swift")
        self.assertIn("private final class RequestCancellationState: @unchecked Sendable", source)
        self.assertIn("private final class CatalogFetchAccumulator: @unchecked Sendable", source)
        self.assertIn("func isAbandoned() -> Bool", source)
        self.assertIn("func markAbandoned()", source)
        self.assertIn(
            "func appendIfNotAbandoned(_ items: [CatalogDirectory.Item], requestState: RequestCancellationState)",
            source,
        )
        self.assertIn("func snapshot() -> [WebProxyCatalogEntry]", source)
        accumulator = source.split("private final class CatalogFetchAccumulator", 1)[1].split("public enum WebProxyCatalog", 1)[0]
        self.assertNotIn("abandoned", accumulator)
        load = source.split("public static func load(", 1)[1]
        self.assertNotIn("var abandoned", load)
        self.assertNotIn("var all =", load)
        self.assertNotIn("var seen =", load)
        self.assertNotIn("fetchLock", load)
        self.assertIn("CatalogFetchAccumulator(entries:", load)
        self.assertIn("RequestCancellationState()", load)
        self.assertIn("accumulator.appendIfNotAbandoned(dir.proxies, requestState: requestState)", load)
        self.assertIn("requestState.markAbandoned()", load)
        self.assertNotIn("accumulator.markAbandoned()", load)
        self.assertIn("accumulator.snapshot()", load)

    def test_volume_buttons_register_named_notifications_and_nsnotification(self):
        source = read("submodules/Utils/VolumeButtons/Sources/VolumeButtons.swift")
        self.assertNotIn("name: nil,\n            object: nil", source)
        self.assertNotIn("name: nil, object: nil", source)
        for name in (
            "_UIApplicationVolumeDownButtonDownNotification",
            "_UIApplicationVolumeDownButtonUpNotification",
            "_UIApplicationVolumeUpButtonDownNotification",
            "_UIApplicationVolumeUpButtonUpNotification",
            "SystemVolumeDidChange",
        ):
            self.assertIn(name, source)
        self.assertIn("name: Notification.Name(rawValue: name)", source)
        self.assertIn("@objc private func handleNotification(_ notification: NSNotification)", source)
        self.assertNotIn("@objc private func handleNotification(_ notification: Notification)", source)
        self.assertIn("notification.name.rawValue", source)
        self.assertIn('if name == "SystemVolumeDidChange"', source)
        self.assertIn("NSLock()", source)
        self.assertIn("Thread.isMainThread", source)
        self.assertIn("self.runOnMain { [weak self] in", source)
        self.assertIn("self?.handleVolumeKvo(oldValue: oldValue, newValue: newValue)", source)

    def test_avplayer_end_observers_use_main_queue_and_concrete_items(self):
        platform = read("submodules/TelegramUniversalVideoContent/Sources/PlatformVideoContent.swift")
        init_body = platform.split("super.init()", 1)[1].split("deinit {", 1)[0]
        self.assertNotIn("AVPlayerItemDidPlayToEndTime", init_body)
        set_item = platform.split("private func setPlayerItem(", 1)[1].split("override func observeValue", 1)[0]
        self.assertIn("AVPlayerItemDidPlayToEndTime", set_item)
        self.assertIn("object: playerItem", set_item)
        self.assertIn("queue: OperationQueue.main", set_item)
        self.assertIn("removeObserver(didPlayToEndTimeObserver)", set_item)

        system = read("submodules/TelegramUniversalVideoContent/Sources/SystemVideoContent.swift")
        self.assertIn(
            "object: self.playerItem, queue: OperationQueue.main",
            system,
        )
        self.assertNotIn("AVPlayerItemDidPlayToEndTime, object: self.player.currentItem, queue: nil", system)

        preview = read("submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/ResultPreviewView.swift")
        self.assertIn("object: playerItem, queue: OperationQueue.main", preview)
        self.assertIn("removeObserver(didPlayToEndTimeObserver)", preview)

        editor = read("submodules/TelegramUI/Components/MediaEditor/Sources/MediaEditor.swift")
        self.assertIn("object: observedItem, queue: OperationQueue.main", editor)
        self.assertIn("[weak self]", editor.split("AVPlayerItemDidPlayToEndTime", 1)[1][:400])
        self.assertIn("removeObserver(didPlayToEndTimeObserver)", editor)

        collage = read("submodules/TelegramUI/Components/CameraScreen/Sources/CameraCollage.swift")
        self.assertIn("object: playerItem, queue: OperationQueue.main", collage)
        self.assertIn("[weak self]", collage.split("AVPlayerItemDidPlayToEndTime", 1)[1][:400])
        self.assertIn("removeObserver(observer)", collage)

        remaining = []
        for path in (
            "submodules/TelegramUniversalVideoContent/Sources/PlatformVideoContent.swift",
            "submodules/TelegramUniversalVideoContent/Sources/SystemVideoContent.swift",
            "submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/ResultPreviewView.swift",
            "submodules/TelegramUI/Components/MediaEditor/Sources/MediaEditor.swift",
            "submodules/TelegramUI/Components/CameraScreen/Sources/CameraCollage.swift",
        ):
            text = read(path)
            if re.search(r"AVPlayerItemDidPlayToEndTime[^\n]*queue:\s*nil", text):
                remaining.append(path)
        self.assertEqual(remaining, [])

    def test_account_switch_tears_down_root_and_reports_live_counts(self):
        application = read("submodules/TelegramUI/Sources/ApplicationContext.swift")
        deinit = application.split("final class AuthorizedApplicationContext", 1)[1].split("deinit {", 1)[1].split("func openNotificationSettings", 1)[0]
        self.assertIn("showCallsTabDisposable?.dispose()", deinit)
        self.assertIn("appUpdateInfoDisposable.dispose()", deinit)
        self.assertIn("applicationInForegroundDisposable?.dispose()", deinit)
        self.assertIn("let rootController = self.rootController", deinit)
        self.assertIn("Thread.isMainThread", deinit)
        self.assertIn("rootController.tearDownForAccountSwitch()", deinit)
        self.assertIn("DispatchQueue.main.async", deinit)
        self.assertIn("static let liveInstanceCount = Atomic<Int>(value: 0)", application)

        root = read("submodules/TelegramUI/Sources/TelegramRootController.swift")
        self.assertIn("public static let liveInstanceCount = Atomic<Int>(value: 0)", root)
        self.assertIn("func tearDownForAccountSwitch()", root)
        self.assertIn("private var isTornDownForAccountSwitch = false", root)
        teardown = root.split("func tearDownForAccountSwitch()", 1)[1].split("func getContactsController", 1)[0]
        self.assertIn("Thread.isMainThread", teardown)
        self.assertIn("DispatchQueue.main.async { self.tearDownForAccountSwitch() }", teardown)
        self.assertIn("guard !self.isTornDownForAccountSwitch else", teardown)
        self.assertIn("self.isTornDownForAccountSwitch = true", teardown)
        for token in (
            "chatListController = nil",
            "accountSettingsController = nil",
            "newsController = nil",
            "rootTabController = nil",
            "setControllers([], selectedIndex: nil)",
        ):
            self.assertIn(token, teardown)
        add_roots = root.split("public func addRootControllers(", 1)[1].split("public func updateRootControllers(", 1)[0]
        self.assertIn("if showNewsTab {", add_roots)
        self.assertIn("self.newsController = nil", add_roots)
        self.assertNotIn("Created even when hidden", add_roots)
        update_roots = root.split("public func updateRootControllers(", 1)[1].split("private func preloadNewsIfAvailable", 1)[0]
        self.assertIn("NewsScreen(context: self.context)", update_roots)
        self.assertIn("self.newsController = nil", update_roots)

        delegate = read("submodules/TelegramUI/Sources/AppDelegate.swift")
        self.assertIn("outgoingContext.rootController.tearDownForAccountSwitch()", delegate)

        chat_list = read("submodules/ChatListUI/Sources/ChatListController.swift")
        self.assertIn("public static let liveInstanceCount = Atomic<Int>(value: 0)", chat_list)
        chat_deinit = chat_list.split("required public init(coder aDecoder: NSCoder)", 1)[1].split("deinit {", 1)[1].split("private func updateNavigationMetadata", 1)[0]
        self.assertIn("clearUnseenDownloadsTimer?.invalidate()", chat_deinit)
        self.assertIn("currentTooltipUpdateTimer?.invalidate()", chat_deinit)

        engine = read("submodules/TelegramUI/Components/CoreList/CoreListDemo/PhysicsScrollEngine.swift")
        self.assertIn("private final class DisplayLinkProxy: NSObject", engine)
        self.assertIn("weak var target: PhysicsScrollEngine?", engine)
        self.assertNotIn("CADisplayLink(target: self,", engine)
        self.assertIn("CADisplayLink(target: proxy,", engine)

        listing = read("submodules/TelegramUI/Components/CoreList/CoreListDemo/CoreVirtualListView.swift")
        self.assertIn("override func willMove(toWindow newWindow: UIWindow?)", listing)
        will_move = listing.split("override func willMove(toWindow newWindow: UIWindow?)", 1)[1][:400]
        self.assertIn("newWindow == nil", will_move)
        self.assertIn("tearDown()", will_move)

        heartbeat = read("submodules/TelegramUI/Sources/ForkPerformanceTelemetry.swift")
        self.assertIn("contexts=\\(AuthorizedApplicationContext.liveInstanceCount.with({ $0 }))", heartbeat)
        self.assertIn("roots=\\(TelegramRootController.liveInstanceCount.with({ $0 }))", heartbeat)
        self.assertIn("chatLists=\\(ChatListControllerImpl.liveInstanceCount.with({ $0 }))", heartbeat)

    def test_forum_thread_info_retry_settles_permanent_errors(self):
        source = read("submodules/TelegramCore/Sources/State/ForumThreadInfoRetry.swift")
        for name in (
            "CHANNEL_INVALID",
            "CHANNEL_PRIVATE",
            "TOPIC_ID_INVALID",
            "PEER_ID_INVALID",
            "INPUT_USER_DEACTIVATED",
            "CHAT_ID_INVALID",
            "CHAT_ADMIN_REQUIRED",
            "USER_BANNED_IN_CHANNEL",
            "PEER_ID_NOT_SUPPORTED",
        ):
            self.assertIn(name, source)
        self.assertIn("func forumThreadInfoRetryErrorIsPermanent", source)
        self.assertIn("func forumThreadInfoRetryErrorIsTransient", source)
        self.assertIn("forumThreadInfoUnknownErrorRetryLimit", source)
        self.assertIn("unknownFailureCounts.modify { current in", source)
        self.assertNotIn("unknownFailureCounts.swap(counts)", source)
        self.assertIn("forum thread info retry settled permanent error", source)
        self.assertIn("peer cannot be named", source)
        self.assertIn("monoforum thread peers unresolved", source)
        self.assertNotIn("`catch` { _ -> Signal<(Peer, [Int64], FetchedForumThreads)?, NoError>", source)

        tests = read("submodules/TelegramCore/Tests/StateSync/ForumThreadInfoRetryTests.swift")
        self.assertIn("testPermanentRpcErrorSettlesThePendingThread", tests)
        self.assertIn("testUnnameablePeerSettlesThePendingThread", tests)
        self.assertIn("CHANNEL_INVALID", tests)


if __name__ == "__main__":
    unittest.main()
