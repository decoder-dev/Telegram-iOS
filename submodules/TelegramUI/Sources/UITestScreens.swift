import Foundation
import SwiftSignalKit
import Display
import TelegramCore
import AccountContext
import ChatListUI
import ChatInterfaceState
import ChatPresentationInterfaceState
import SettingsUI
import TelegramUIPreferences
import WebUI
#if targetEnvironment(simulator)
import UIKit
import AsyncDisplayKit
import AnimatedStickerNode
import TelegramAnimatedStickerNode
import AuthorizationUI
import GiftSetupScreen
import LocalMediaResources
import AVFoundation
import MediaPickerUI
#endif

private var uiTestScreenStarted = false

/// Simulator QA: `--ui-test --ui-test-screen <name>` opens that screen a few seconds after the
/// account is ready, so the workflow can take its screenshot without driving the UI. `chats` is the launch screen.
func runUITestScreenIfRequested(applicationContext: AuthorizedApplicationContext) {
    let arguments = CommandLine.arguments
    guard arguments.contains("--ui-test"), let index = arguments.firstIndex(of: "--ui-test-screen"), index + 1 < arguments.count, !uiTestScreenStarted else {
        return
    }
    uiTestScreenStarted = true
    let screen = arguments[index + 1]
    let context = applicationContext.context
    let rootController = applicationContext.rootController
#if targetEnvironment(simulator)
    // QA setup on a newly created, isolated phone. Use exactly the persisted
    // Debug Settings "Chat list: legacy screen [Restart App]" preference.
    // Do not replace a controller or manufacture the renderer proof: the
    // independent next process must select the actual root and report it.
    if screen == "qa-prepare-legacy-archive-root" {
        guard arguments.contains("--ui-test-keep-data"),
              let requested = arguments.firstIndex(of: "--ui-test-owned-archive-udid"), requested + 1 < arguments.count,
              let ownedDevice = UUID(uuidString: arguments[requested + 1]),
              let currentDevice = ProcessInfo.processInfo.environment["SIMULATOR_UDID"].flatMap({ UUID(uuidString: $0) }),
              currentDevice == ownedDevice,
              context.account.peerId == EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777001)) else { return }
        let _ = (updateExperimentalUISettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var updated = current
            updated.chatListLegacy = true
            return updated
        }) |> deliverOnMainQueue).startStandalone(completed: {
            if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                try? Data(ownedDevice.uuidString.utf8).write(to: documents.appendingPathComponent("ui-test-legacy-archive-prepared"), options: .atomic)
            }
        })
        return
    }
    // Only the disposable synthetic account requests this observation. It does
    // not select a renderer or change any experimental setting: it identifies
    // the actual root tab's attached view and chat-list controller instance.
    func recordVisibleShelfRoot(_ attemptsLeft: Int = 60) {
        guard screen == "chats", arguments.contains("--ui-test-shelf-route"),
              context.account.peerId == EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777001)) else { return }
        if let tab = rootController.rootTabController, let selected = tab.selectedController,
           let chatList = rootController.chatListController, selected === chatList,
           rootController.viewControllers.last === tab, selected.isViewLoaded, selected.view.window != nil,
           !selected.view.isHidden, selected.view.bounds.width > 0, selected.view.bounds.height > 0 {
            if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                let evidence: [String: Any] = ["screen": screen, "accountId": 777001,
                    "controller": String(describing: type(of: selected)), "viewAttached": true,
                    "rootTabSelected": true, "width": selected.view.bounds.width, "height": selected.view.bounds.height]
                if let data = try? JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys]) {
                    try? data.write(to: documents.appendingPathComponent("ui-test-shelf-root.json"), options: .atomic)
                }
            }
            return
        }
        if attemptsLeft > 0 {
            Queue.mainQueue().after(0.25) { recordVisibleShelfRoot(attemptsLeft - 1) }
        }
    }

    // QA-only provenance from the concrete visible controller, not from the
    // requested flag or the earlier asynchronous screen marker.
    func recordVisibleProfileRoute(_ attemptsLeft: Int = 60) {
        let requested: String
        if arguments.contains("--ui-test-profile-legacy") {
            requested = "legacy"
        } else if arguments.contains("--ui-test-profile-v2") {
            requested = "v2"
        } else {
            return
        }
        if let controller = rootController.viewControllers.last, controller.isViewLoaded, controller.view.window != nil {
            let actual = String(describing: type(of: controller))
            if actual == "PeerInfoScreenImpl" || actual == "ProfileScreen" {
                if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                    let evidence: [String: Any] = [
                        "screen": screen,
                        "requested": requested,
                        "controller": actual,
                        "viewAttached": true,
                        "expandedRequested": arguments.contains("--ui-test-profile-expanded")
                    ]
                    if let data = try? JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys]) {
                        try? data.write(to: documents.appendingPathComponent("ui-test-profile-route.json"), options: .atomic)
                    }
                }
                return
            }
        }
        if attemptsLeft > 0 {
            Queue.mainQueue().after(0.25) {
                recordVisibleProfileRoute(attemptsLeft - 1)
            }
        }
    }
#endif
    #if targetEnvironment(simulator)
    if arguments.contains("--ui-test-playback"), let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
        let isMusic = screen == "chat:user:1001:profile"
        let diagnosticURL = documents.appendingPathComponent("ui-test-player.log")
        try? Data().write(to: diagnosticURL)
        // Keep observing through the actual pause. Do not synchronously tear down
        // the player subscription from inside its first qualifying state delivery.
        var confirmedPlayback = false
        let observation = (context.sharedContext.mediaManager.globalMediaPlayerState
        |> deliverOnMainQueue).startStandalone(next: { value in
            guard let (_, playback, type) = value, case let .state(state) = playback,
                  type == (isMusic ? .music : .voice), abs(state.status.duration - 8.0) < 0.5 else {
                return
            }
            if !confirmedPlayback {
                let line = "\(type) \(state.status.status) \(state.status.timestamp)/\(state.status.duration) sound=\(state.status.soundEnabled)"
                try? Data(line.utf8).write(to: diagnosticURL, options: .atomic)
                guard case .playing = state.status.status,
                      state.status.soundEnabled && state.status.timestamp >= 0.5 else {
                    return
                }
                confirmedPlayback = true
                try? Data(screen.utf8).write(to: documents.appendingPathComponent("ui-test-playback.done"), options: .atomic)
            } else if !isMusic, case .paused = state.status.status,
                      state.status.timestamp >= 0.5, state.status.timestamp < state.status.duration {
                try? Data(screen.utf8).write(to: documents.appendingPathComponent("ui-test-paused.done"), options: .atomic)
            }
        })
        Queue.mainQueue().after(90.0) {
            observation.dispose()
        }
    }
    #endif
    if let languageIndex = arguments.firstIndex(of: "--ui-test-language"), languageIndex + 1 < arguments.count {
        ForkPresentationLanguage.uiTestLanguageCode = arguments[languageIndex + 1]
    }
    // The fork does not follow the system appearance (one selected theme, no automatic switching), so a dark
    // screenshot needs the dark theme selected: `--ui-test-theme <palette>`.
    if let themeIndex = arguments.firstIndex(of: "--ui-test-theme"), themeIndex + 1 < arguments.count {
        let builtin: PresentationBuiltinThemeReference?
        let palette = arguments[themeIndex + 1]
        switch palette {
        #if targetEnvironment(simulator)
        case "customLight": builtin = .day
        case "customDark": builtin = .nightAccent
        #endif
        case "day": builtin = .dayClassic
        case "night": builtin = .night
        case "dayModern": builtin = .day
        case "nightAccent": builtin = .nightAccent
        case "neutral": builtin = .neutral
        case "neutralNight": builtin = .neutralNight
        case "cream": builtin = .bananaGramCream
        case "graphite": builtin = .bananaGramGraphite
        case "snow": builtin = .bananaGramSnow
        case "halloween": builtin = .bananaGramHalloween
        default: builtin = nil
        }
        if let builtin {
            let _ = updatePresentationThemeSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                // Pin the requested palette even when the simulator uses dark appearance.
                var selected = settings.withUpdatedTheme(.builtin(builtin))
                #if targetEnvironment(simulator)
                // Exercise the same accent and bubble overrides that a user saves.
                let fixtureIndex: Int32 = -90321
                var accents = settings.themeSpecificAccentColors
                let index = selected.theme.index
                if palette == "customLight" || palette == "customDark" {
                    let dark = palette == "customDark"
                    accents[index] = PresentationThemeAccentColor(index: fixtureIndex, baseColor: .custom, accentColor: dark ? 0x8457a8 : 0xe8b963, bubbleColors: dark ? [0x422154, 0x4a396e] : [0xffe6b5, 0xffd698])
                } else if accents[index]?.index == fixtureIndex {
                    accents.removeValue(forKey: index)
                }
                selected = selected.withUpdatedThemeSpecificAccentColors(accents)
                #endif
                return selected.withUpdatedAutomaticThemeSwitchSetting(
                    AutomaticThemeSwitchSetting(force: false, trigger: .explicitNone, theme: settings.automaticThemeSwitchSetting.theme)
                )
            }).startStandalone()
        }
    }
    // `--ui-test-compact <list|preview|all>`: Extras › Compact Chat List and/or Compact Message Preview for this launch.
    // The data is kept between launches, so a launch without it turns both off again.
    var compactList = false
    var compactPreview = false
    if let compactIndex = arguments.firstIndex(of: "--ui-test-compact"), compactIndex + 1 < arguments.count {
        let value = arguments[compactIndex + 1]
        compactList = value == "list" || value == "all"
        compactPreview = value == "preview" || value == "all"
    }
    let _ = updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
        var settings = settings
        settings.compactChatList = compactList
        settings.compactMessagePreview = compactPreview
        return settings
    }).startStandalone()
#if targetEnvironment(simulator)
    if #available(iOS 16.0, *), arguments.contains("--ui-test-landscape") {
        // AppDelegate attaches the root after delivering the account context.
        Queue.mainQueue().after(1.5) {
            guard let scene = rootController.view.window?.windowScene else { return }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { error in
                NSLog("QA landscape request failed: %@", error.localizedDescription)
            }
        }
    }
#endif
    Queue.mainQueue().after(3.0) {
        defer {
            if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
#if targetEnvironment(simulator)
                let traits = rootController.view.traitCollection
                let renderedTheme = context.sharedContext.currentPresentationData.with { $0 }.theme
                let evidence: [String: Any] = [
                    "renderedThemeIndex": renderedTheme.index,
                    "listAccent": renderedTheme.list.itemAccentColor.rgb,
                    "listBackground": renderedTheme.list.itemBlocksBackgroundColor.rgb,
                    "outgoingFill": renderedTheme.chat.message.outgoing.bubble.withWallpaper.fill.map { $0.rgb },
                    "screen": screen,
                    "width": rootController.view.bounds.width,
                    "height": rootController.view.bounds.height,
                    "tablet": traits.userInterfaceIdiom == .pad,
                    "largestText": traits.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge,
                    "highContrast": traits.accessibilityContrast == .high,
                    "reduceMotion": UIAccessibility.isReduceMotionEnabled,
                    "reduceTransparency": UIAccessibility.isReduceTransparencyEnabled,
                    "voiceOver": UIAccessibility.isVoiceOverRunning
                ]
                if let data = try? JSONSerialization.data(withJSONObject: evidence) {
                    try? data.write(to: documents.appendingPathComponent("ui-test-traits.json"), options: .atomic)
                }
#endif
                try? Data(screen.utf8).write(to: documents.appendingPathComponent("ui-test-screen.started"), options: .atomic)
            }
        }
        // `url:<tg link>` opens one of the app's own links in place (`simctl openurl` stops at a system confirmation).
        if screen.hasPrefix("url:"), let url = URL(string: String(screen.dropFirst(4))) {
            applicationContext.openUrl(url, external: true)
            return
        }
        switch screen {
        case "chats":
#if targetEnvironment(simulator)
            if arguments.contains("--ui-test-shelf-route") {
                rootController.openChatsController(activateSearch: false)
                recordVisibleShelfRoot()
            }
#endif
        case "customization":
            rootController.pushViewController(themeSettingsController(context: context))
        case "settings":
            rootController.openSettings(edit: false)
        case "contacts":
            rootController.openContacts()
        case "archive":
            rootController.pushViewController(ChatListControllerImpl(context: context, location: .chatList(groupId: .archive), controlsHistoryPreload: false, enableDebugActions: false))
#if targetEnvironment(simulator)
        case "gift-preview-insufficient", "gift-preview-sufficient", "gift-preview-unknown":
            // Actual GiftSetupScreen over the offline synthetic recipient. The balance
            // is confined to this screen and the fixture guard blocks every payment.
            guard arguments.contains("--ui-test-gift-fixture"),
                  context.account.peerId == EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777001)),
                  let bytes = ["anim_gift", "GiftUpgraded"].compactMap({ AnimatedStickerNodeLocalFileSource(name: $0).path }).compactMap({ try? Data(contentsOf: URL(fileURLWithPath: $0)) }).first else { break }
            let fileId: Int64 = 777399
            let resource = LocalFileMediaResource(fileId: fileId)
            context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: bytes, synchronous: true)
            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId), partialReference: nil,
                resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                mimeType: "application/x-tgsticker", size: Int64(bytes.count), attributes: [.Sticker(displayText: "🎁", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))], alternativeRepresentations: [])
            let gift = StarGift.Gift(id: 777399, title: nil, file: file, price: 50, convertStars: 40, availability: nil, soldOut: nil, flags: [], upgradeStars: nil, releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil)
            let balance: BananaGiftCheckoutPolicy.Balance
            switch screen {
            case "gift-preview-insufficient": balance = .known(value: 41, nanos: 0)
            case "gift-preview-sufficient": balance = .known(value: 80, nanos: 0)
            default: balance = .unknown
            }
            let recipient = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1001))
            if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                let balanceValue: Any
                if case let .known(value, _) = balance { balanceValue = value } else { balanceValue = NSNull() }
                let evidence: [String: Any] = ["accountId": 777001, "recipientId": 1001, "price": 50, "balance": balanceValue, "noNetworkCheckout": true, "screen": screen]
                if let data = try? JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys]) {
                    try? data.write(to: documents.appendingPathComponent("gift-fixture.json"), options: .atomic)
                }
            }
            rootController.pushViewController(GiftSetupScreen(context: context, peerId: recipient, subject: .starGift(gift, false), offlineFixtureBalance: balance))
        case "round-video-gallery":
            // Only the offline synthetic account may produce fixture output. This
            // path calls the production preview/export, but cannot enqueue a message.
            guard context.account.peerId == EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777001)),
                  let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { break }
            let source = documents.appendingPathComponent("round-gallery-source.mp4")
            guard FileManager.default.fileExists(atPath: source.path) else { break }
            let fixtureEvidence: [String: Any] = ["accountId": 777001, "screen": "round-video-gallery", "source": "round-gallery-source.mp4", "noNetworkEnqueue": true]
            if let data = try? JSONSerialization.data(withJSONObject: fixtureEvidence) {
                try? data.write(to: documents.appendingPathComponent("round-gallery-fixture.json"), options: .atomic)
            }
            let marker = documents.appendingPathComponent("round-gallery-result.json")
            let cancelled = documents.appendingPathComponent("round-gallery-cancelled")
            let encoded = documents.appendingPathComponent("round-gallery-encoded.mp4")
            for url in [marker, cancelled, encoded] { try? FileManager.default.removeItem(at: url) }
            let preview = BananaRoundVideoPreview(presentationData: context.sharedContext.currentPresentationData.with { $0 }, onCancel: {
                try? Data("cancelled".utf8).write(to: cancelled, options: .atomic)
            }, commit: { output in
                let media = output.media(resource: LocalFileMediaResource(fileId: 1, size: output.size), previewRepresentations: [])
                let asset = AVURLAsset(url: URL(fileURLWithPath: output.path))
                let containsShapeMetadata = media.attributes.contains { attribute in
                    if case let .Video(_, _, _, _, _, _, value) = attribute { return value != nil }
                    return false
                }
                let evidence: [String: Any] = [
                    "hasDisplayMetadata": containsShapeMetadata,
                    "videoTrackCount": asset.tracks(withMediaType: .video).count,
                    "round": media.isInstantVideo, "duration": output.duration,
                    "width": output.dimensions.width, "height": output.dimensions.height,
                    "audio": !asset.tracks(withMediaType: .audio).isEmpty, "size": output.size,
                    "privateMetadata": bananaRoundVideoHasPrivateMetadata(asset),
                    "enqueued": false
                ]
                do {
                    try FileManager.default.moveItem(atPath: output.path, toPath: encoded.path)
                    try JSONSerialization.data(withJSONObject: evidence).write(to: marker, options: .atomic)
                    return true
                } catch {
                    try? FileManager.default.removeItem(at: encoded)
                    return false
                }
            })
            preview.attachView(to: rootController.view)
            preview.open(asset: AVURLAsset(url: source))
        case "recordings":
            rootController.pushViewController(bananaRecordingsController(context: context))
        case "local-news":
            rootController.pushViewController(bananaChannelNewsController(context: context))
        case "bookmarks":
            // Synthetic rows only for the disposable offline fixture, never for a
            // signed-in real account or a device build. Each target exists in TestOfflineFixture.
            if arguments.contains("--ui-test-bookmark-facets"),
               context.account.peerId == EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777001)) {
                let channel = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(2001))
                let maria = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1001))
                let now = Int32(Date().timeIntervalSince1970)
                let sample: [(EnginePeer.Id, Int32, String, String, [String], ForkMessageBookmark.ReadingState)] = [
                    (channel, 1, "Команда BananaGram", "Сегодня созвон в 11:00.", ["qa-call", "qa-work"], .later),
                    (channel, 2, "Команда BananaGram", "Новый набор экранов готов.", ["qa-call", "qa-work"], .done),
                    (channel, 3, "Команда BananaGram", "Посмотрите список чатов и настройки.", ["qa-work"], .later),
                    (maria, 3, "Мария Козлова", "Жду фотографий с поездки 🙂", ["qa-call", "qa-work"], .later)
                ]
                for (peerId, id, title, snippet, tags, status) in sample {
                    let bookmark = ForkMessageBookmark(peerId: peerId.toInt64(), threadId: nil, messageNamespace: Namespaces.Message.Cloud, messageId: id, chatTitle: title, snippet: snippet, tags: tags, messageDate: now, createdAt: now)
                    ForkMessageBookmarks.upsert(accountPeerId: context.account.peerId, bookmark)
                    ForkMessageBookmarks.setReadingState(accountPeerId: context.account.peerId, identity: bookmark.identity, state: status)
                }
            }
            rootController.pushViewController(forkMessageBookmarksController(context: context))
        case "direct-sticker-playback":
            rootController.pushViewController(UITestDirectStickerController(context: context))
        case "change-phone-payment-required":
            let controller = ChangePhoneNumberController(context: context)
            rootController.pushViewController(controller)
            Queue.mainQueue().after(1.0) {
                (controller as? AuthorizationSequencePhoneEntryController)?.loginWithNumber?("+79991234568", false)
            }
#endif
        case "search":
            rootController.openChatsController(activateSearch: true)
        case "chats-folders":
            test_showOfflineFixtureBirthday(account: context.account)
            let _ = context.engine.peers.updateChatListFiltersInteractively { filters in
                let title = ChatFolderTitle(text: "QA Contacts", entities: [], enableAnimations: false)
                let data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: .contacts, excludeMuted: false, excludeRead: false, excludeArchived: true, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil)
                var filters = filters
                if !filters.contains(.allChats) {
                    filters.insert(.allChats, at: 0)
                }
                if !filters.contains(where: { $0.id == 2 }) {
                    filters.append(.filter(id: 2, title: title, emoticon: nil, data: data))
                }
                return filters
            }.startStandalone()
            rootController.openChatsController(activateSearch: false)
        case "chat-list-edit":
            rootController.openChatsController(activateSearch: false)
            rootController.chatListController?.activateEdit()
        case "compose":
            rootController.pushViewController(context.sharedContext.makeComposeController(context: context))
        case "archive-settings":
            rootController.pushViewController(archiveSettingsController(context: context))
        case "banana-security":
            rootController.pushViewController(bananaSecurityController(context: context))
        case "accounts":
            rootController.pushViewController(accountOrderController(context: context))
        case "extras":
            rootController.pushViewController(forkExtrasController(context: context))
        case "saved", "saved-chats", "saved-chats:roundtrip":
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
            |> deliverOnMainQueue).startStandalone(next: { peer in
                guard let peer else {
                    return
                }
                if screen == "saved" {
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: rootController, context: context, chatLocation: .peer(peer)))
                } else {
                    Task { @MainActor in
                        context.sharedContext.pushPeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .generic, avatarInitiallyExpanded: true, fromChat: false, source: nil) { controller in
                            rootController.pushViewController(controller)
                            if screen == "saved-chats:roundtrip" {
                                Queue.mainQueue().after(4.0) {
                                    let _ = rootController.popViewController(animated: true)
                                }
                            }
                        }
                    }
                }
            })
        default:
            // `chat:user:<id>` / `chat:channel:<id>` opens a fixture chat; `extras:<page>` an Extras page.
            let parts = screen.split(separator: ":").map(String.init)
            if (3 ... 4).contains(parts.count), parts[0] == "chat", let id = Int64(parts[2]) {
                let variant = parts.count == 4 ? parts[3] : nil
                let namespace = parts[1] == "channel" ? Namespaces.Peer.CloudChannel : Namespaces.Peer.CloudUser
                let peerId = EnginePeer.Id(namespace: namespace, id: EnginePeer.Id.Id._internalFromInt64Value(id))
                let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                |> deliverOnMainQueue).startStandalone(next: { peer in
                    guard let peer else {
                        return
                    }
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: rootController, context: context, chatLocation: .peer(peer), completion: { controller in
                        guard let chat = controller as? ChatControllerImpl, let variant else {
                            return
                        }
                        switch variant {
                        case "mini-app", "file-actions", "profile":
                            // The navigation callback can run before the chat joins the window.
                            func presentWhenVisible(_ attemptsLeft: Int) {
                                guard chat.isViewLoaded, chat.view.window != nil else {
                                    if attemptsLeft > 0 {
                                        Queue.mainQueue().after(0.25) {
                                            presentWhenVisible(attemptsLeft - 1)
                                        }
                                    }
                                    return
                                }
                                if variant == "file-actions" {
                                    chat.presentFileMediaPickerOptions(editingMessage: false)
                                    return
                                }
                                if variant == "profile" {
#if targetEnvironment(simulator)
                                    // The production ProfileScreen no longer reads the legacy GhostProfileCover
                                    // preference. Explicit geometry fixtures use the real avatar-open parameter,
                                    // which still requires a real peer photo and a layout that fits.
                                    if arguments.contains("--ui-test-profile-v2") {
                                        let expanded = arguments.contains("--ui-test-profile-expanded")
                                        Task { @MainActor in
                                            context.sharedContext.pushPeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .generic, avatarInitiallyExpanded: expanded, fromChat: true, source: chat) { controller in
                                                rootController.pushViewController(controller)
                                                recordVisibleProfileRoute()
                                            }
                                        }
                                        return
                                    }
#endif
                                    chat.openPeer(peer: peer, navigation: .info(nil), fromMessage: nil)
#if targetEnvironment(simulator)
                                    recordVisibleProfileRoute()
#endif
                                    return
                                }
                                let colors = BotAppSettings(placeholderData: nil, backgroundColor: 0xf0f0f3, backgroundDarkColor: 0x242426, headerColor: 0xeff4fa, headerDarkColor: 0x242426)
                                let params = WebAppParameters(
                                    source: .attachMenu, peerId: peerId, botId: peerId, botName: "QA Mini App",
                                    botVerified: true, botAddress: "", appName: nil, url: "about:blank",
                                    queryId: nil, payload: nil, buttonText: nil, keepAliveSignal: nil,
                                    forceHasSettings: false, fullSize: false, appSettings: colors
                                )
                                // The offline fixture represents a mini app the account has already opened.
                                let warningKey = "BananaSecurity.miniAppWarned"
                                let knownMiniApp = "\(context.account.id.int64):\(peerId.toInt64())"
                                var knownMiniApps = Set(UserDefaults.standard.stringArray(forKey: warningKey) ?? [])
                                knownMiniApps.insert(knownMiniApp)
                                UserDefaults.standard.set(Array(knownMiniApps), forKey: warningKey)
                                let miniApp = standaloneWebAppController(context: context, params: params, threadId: nil, openUrl: { _, _, _, completion in completion() })
                                chat.present(miniApp, in: .window(.root))
                            }
                            Queue.mainQueue().after(1.0) {
                                presentWhenVisible(40)
                            }
                            return
                        case "reply", "reply-roundtrip":
                            // The history can appear before the peer is loaded. Reply would then
                            // open the destination chooser instead of the in-chat composer.
                            let _ = (combineLatest(
                                chat.chatDisplayNode.historyNode.topVisibleMessageRange.get(),
                                chat.presentationInterfaceStatePromise.get()
                            )
                            |> deliverOnMainQueue
                            |> filter { range, state in
                                return range != nil && canSendMessagesToChat(state)
                            }
                            |> take(1)).startStandalone(next: { [weak chat] range, _ in
                                guard let chat, let messageId = range?.upperBound.id else {
                                    return
                                }
                                chat.interfaceInteraction?.setupReplyMessage(messageId, nil, { [weak chat] _, completed in
                                    completed()
                                    if variant == "reply-roundtrip" {
                                        Queue.mainQueue().after(3.0) { [weak chat] in
                                            chat?.interfaceInteraction?.setupReplyMessage(nil, nil, { _, clearCompleted in
                                                clearCompleted()
                                            })
                                        }
                                    }
                                })
                            })
                            return
                        case "keyboard", "roundtrip":
                            break
                        default:
                            return
                        }
                        Queue.mainQueue().after(1.0) {
                            chat.activateInput(type: .text)
                            chat.updateChatPresentationInterfaceState(interactive: true, { state in
                                return state.updatedInterfaceState { $0.withUpdatedComposeInputState(ChatTextInputState(inputText: NSAttributedString(string: "A short draft\nA second line for the composer."))) }
                            })
                        }
                        if variant == "roundtrip" {
                            Queue.mainQueue().after(3.0) {
                                chat.chatDisplayNode.dismissInput()
                            }
                            Queue.mainQueue().after(4.5) {
                                let _ = rootController.popViewController(animated: true)
                            }
                        }
                    }))
                })
            } else if parts.count == 2, parts[0] == "extras" {
                let focus: ForkExtrasControllerFocus?
                switch parts[1] {
                case "appearance": focus = .appearance
                case "ninja": focus = .ninja
                case "ghost": focus = .ghost
                case "privacy": focus = .privacy
                case "chatList": focus = .chatList
                case "tabBar": focus = .tabBar
                case "tabSearch": focus = .tabSearch
                case "messages": focus = .messages
                case "sending": focus = .messageSending
                case "actions": focus = .messageActions
                case "messagesMore": focus = .messagesMore
                case "profileMore": focus = .profileMore
                case "voice": focus = .voiceAndRound
                case "media": focus = .media
                case "profile": focus = .profile
                case "network": focus = .network
                default: focus = nil
                }
                if let focus {
                    rootController.pushViewController(forkExtrasController(context: context, focus: focus))
                }
            }
        }
    }
}

#if targetEnvironment(simulator)
private final class UITestDirectStickerController: ViewController {
    private let sticker: DirectAnimatedStickerNode
    private let status = UILabel()
    private let background: UIColor
    private var frameChanges = 0
    private var lastFrameIndex: Int?
    private var started = false

    init(context: AccountContext) {
        self.sticker = DirectAnimatedStickerNode()
        self.background = context.sharedContext.currentPresentationData.with { $0 }.theme.list.plainBackgroundColor
        super.init(navigationBarPresentationData: nil)
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = self.background
        self.displayNodeDidLoad()
        self.status.text = "Loading Lottie"
        self.status.textColor = .label
        self.status.textAlignment = .center
        self.status.translatesAutoresizingMaskIntoConstraints = false
        self.displayNode.addSubnode(self.sticker)
        self.sticker.view.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(self.status)
        NSLayoutConstraint.activate([
            self.sticker.view.centerXAnchor.constraint(equalTo: self.view.centerXAnchor),
            self.sticker.view.centerYAnchor.constraint(equalTo: self.view.centerYAnchor),
            self.sticker.view.widthAnchor.constraint(equalToConstant: 140),
            self.sticker.view.heightAnchor.constraint(equalToConstant: 140),
            self.status.centerXAnchor.constraint(equalTo: self.view.centerXAnchor),
            self.status.topAnchor.constraint(equalTo: self.sticker.view.bottomAnchor, constant: 28)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !self.started else {
            return
        }
        self.started = true
        self.sticker.frameUpdated = { [weak self] index, _ in
            guard let self, self.lastFrameIndex != index else {
                return
            }
            self.lastFrameIndex = index
            self.frameChanges += 1
            if self.frameChanges == 12 {
                self.pauseAndResume()
            }
        }
        self.sticker.setup(source: AnimatedStickerNodeLocalFileSource(name: "Celebrate"), width: 280, height: 280, playbackMode: .loop, mode: .direct(cachePathPrefix: nil))
        self.sticker.visibility = true
    }

    private func pauseAndResume() {
        self.sticker.visibility = false
        self.status.text = "Lottie paused"
        Queue.mainQueue().after(2.0) { [weak self] in
            guard let self, self.frameChanges == 12, !self.sticker.isPlaying else {
                self?.status.text = "Lottie changed while paused"
                return
            }
            self.status.text = "Lottie resuming"
            self.sticker.visibility = true
            Queue.mainQueue().after(2.0) { [weak self] in
                guard let self else {
                    return
                }
                self.status.text = self.frameChanges >= 16 ? "Lottie playback verified" : "Lottie did not resume"
            }
        }
    }
}
#endif
