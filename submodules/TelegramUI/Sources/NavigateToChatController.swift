import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import GalleryUI
import InstantPageUI
import ChatListUI
import PeerAvatarGalleryUI
import SettingsUI
import ChatPresentationInterfaceState
import AttachmentUI
import ForumCreateTopicScreen
import LegacyInstantVideoController
import StoryContainerScreen
import MediaEditorScreen
import ChatControllerInteraction
import SavedMessagesScreen
import WallpaperGalleryScreen
import ChatMessageNotificationItem
import FaceScanScreen
import TelegramUIPreferences

private func explainScopedChatRequirement(_ params: NavigateToChatControllerParams, lease: DeviceContactPresentationLease, age: Bool) {
    guard lease.isCurrent, let presenter = params.navigationController.viewControllers.last, presenter.viewIfLoaded?.window != nil else { return }
    let strings = params.context.sharedContext.currentPresentationData.with { $0 }.strings
    let message: String
    switch String(strings.primaryComponent.languageCode.prefix(2)).lowercased() {
    case "ru": message = age ? "Откройте чат из списка чатов, чтобы пройти проверку возраста." : "Сначала снимите блокировку в списке чатов, затем откройте ссылку ещё раз."
    case "uk": message = age ? "Відкрийте чат зі списку чатів, щоб пройти перевірку віку." : "Спершу зніміть блокування у списку чатів, а потім відкрийте посилання ще раз."
    default: message = age ? "Open the chat from Chats to complete age verification." : "Unlock it from Chats first, then open this link again."
    }
    let notice = UIAlertController(title: nil, message: message, preferredStyle: .alert)
    notice.addAction(UIAlertAction(title: strings.Common_OK, style: .default))
    guard lease.ownPresented(notice) else { return }
    presenter.present(notice, animated: false)
}

public func navigateToChatControllerImpl(_ params: NavigateToChatControllerParams) {
    if let origin = params.deviceContactPresentationLease {
        // The card can link to another peer. Its painted permission isn't permission
        // for this destination. Check just the exact targets, retain their live proof,
        // and cancel pending lookups if the issuing card is revoked/replaced.
        guard origin.isCurrent, case let .peer(peer) = params.chatLocation else { return }
        let account = params.context.account
        guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: account.id.int64, accountPeerId: account.peerId) else { return }
        var candidates: Set<EnginePeer.Id> = [peer.id]
        if case let .secretChat(secret) = peer { candidates.insert(secret.regularPeerId) }
        let gate = ArchiveCandidateListGate(engine: params.context.engine)
        let owner = MetaDisposable()
        guard let ticket = origin.replacePendingNavigation(cancel: { owner.dispose() }) else { return }
        gate.start()
        owner.set((gate.decisions(for: candidates) |> take(1)).start(next: { [weak origin] receipt in
            guard let origin, origin.finishPendingNavigation(ticket),
                  ArchiveLockSession.shared.authorizationGeneration(accountId: account.id.int64, accountPeerId: account.peerId) == generation else { return }
            guard let destination = gate.confirmedAction(receipt, peers: candidates) else {
                if !receipt.hidden.isDisjoint(with: candidates) { explainScopedChatRequirement(params, lease: origin, age: false) }
                return
            }
            guard let child = origin.derived(alsoValid: destination) else { return }
            gate.setCovered = { [weak child] covered in if covered { child?.revoke() } }
            let unlocked = ArchiveLockSession.shared.isUnlocked(accountId: account.id.int64, accountPeerId: account.peerId)
            navigateToChatControllerImpl(params, skipArchiveUnlock: true, requireArchiveSessionUnlocked: unlocked, archiveAuthorizationGeneration: generation, scopedLease: child)
        }))
    } else {
        navigateToChatControllerImpl(params, skipArchiveUnlock: false)
    }
}

private func navigateToChatControllerImpl(_ params: NavigateToChatControllerParams, skipArchiveUnlock: Bool, requireArchiveSessionUnlocked: Bool = false, archiveAuthorizationGeneration: UInt64? = nil, scopedLease: DeviceContactPresentationLease? = nil) {
    let accountId = params.context.account.id.int64
    let accountPeerId = params.context.account.peerId
    func archiveNavigationIsCurrent() -> Bool {
        guard scopedLease?.isCurrent != false else { return false }
        if let archiveAuthorizationGeneration, ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) != archiveAuthorizationGeneration {
            return false
        }
        return !requireArchiveSessionUnlocked || ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: accountPeerId)
    }
    if !skipArchiveUnlock {
        // Only the authorized application context binds the session. An
        // obsolete navigation request cannot bind itself over another login.
        guard let expectedGeneration = ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) else {
            return
        }
        let peerId = params.chatLocation.peerId
        let presentUnlock: (ViewController) -> Void = { controller in
            if let host = params.navigationController.viewControllers.last as? ViewController {
                host.present(controller, in: .window(.root))
            }
        }
        ensureArchivedPeerAccessible(context: params.context, peerId: peerId, expectedGeneration: expectedGeneration, present: presentUnlock, completion: { result in
            guard let currentGeneration = ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId), expectedGeneration == currentGeneration else {
                return
            }
            switch result {
            case .cancelled:
                return
            case .unlocked:
                guard ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: accountPeerId) else {
                    return
                }
                navigateToChatControllerImpl(params, skipArchiveUnlock: true, requireArchiveSessionUnlocked: true, archiveAuthorizationGeneration: currentGeneration)
            case .notProtected:
                navigateToChatControllerImpl(params, skipArchiveUnlock: true, archiveAuthorizationGeneration: currentGeneration)
            }
        })
        return
    }
    
    guard archiveNavigationIsCurrent() else {
        return
    }
    if case let .peer(peer) = params.chatLocation {
        let _ = params.context.engine.peers.ensurePeerIsLocallyAvailable(peer: peer).startStandalone()
    }
    
    var requiresAgeVerification: Signal<Bool, NoError> = .single(false)
    if !params.skipAgeVerification, case let .peer(peer) = params.chatLocation {
        requiresAgeVerification = requireAgeVerification(context: params.context, peer: peer)
    }
    
    var viewForumAsMessages: Signal<Bool, NoError> = .single(false)
    if case let .peer(peer) = params.chatLocation, case let .channel(channel) = peer, channel.flags.contains(.isMonoforum) {
        if let linkedMonoforumId = channel.linkedMonoforumId {
            viewForumAsMessages = params.context.engine.data.get(
                TelegramEngine.EngineData.Item.Peer.Peer(id: linkedMonoforumId)
            )
            |> map { peer -> Bool in
                guard case let .channel(channel) = peer else {
                    return false
                }
                return channel.adminRights == nil
            }
        } else {
            viewForumAsMessages = .single(false)
        }
    } else if case let .peer(peer) = params.chatLocation, case let .channel(channel) = peer, channel.flags.contains(.isForum) {
        if channel.flags.contains(.displayForumAsTabs) {
            viewForumAsMessages = .single(true)
        } else {
            viewForumAsMessages = params.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: peer.id))
            |> take(1)
            |> map { cachedPeerData in
                if let cachedData = cachedPeerData as? CachedChannelData, case let .known(viewForumAsMessages) = cachedData.viewForumAsMessages, viewForumAsMessages {
                    return true
                } else {
                    return false
                }
            }
        }
    } else if case let .peer(peer) = params.chatLocation, peer.id == params.context.account.peerId {
        viewForumAsMessages = params.context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.DisplaySavedChatsAsTopics()
        )
        |> map { value in
            return !value
        }
    }
    
    func isCoverageAllowed(_ coverage: ArchivePeerLockStatus) -> Bool {
        if case .notProtected = coverage {
            return true
        }
        return requireArchiveSessionUnlocked && ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: accountPeerId)
    }

    let _ = (combineLatest(
        queue: Queue.mainQueue(),
        viewForumAsMessages |> take(1),
        requiresAgeVerification
    )
    |> take(1)
    |> mapToSignal { viewForumAsMessages, requiresAgeVerification in
        // Membership can change while the age/peer data is being fetched,
        // without changing the account's authorization generation.
        return archivePeerLockStatusSignal(context: params.context, peerId: params.chatLocation.peerId)
        |> take(1)
        |> map { coverage in (viewForumAsMessages, requiresAgeVerification, coverage) }
    }
    |> deliverOnMainQueue).start(next: { viewForumAsMessages, requiresAgeVerification, coverage in
        if !archiveNavigationIsCurrent() || !isCoverageAllowed(coverage) {
            return
        }
        if requiresAgeVerification, let scopedLease {
            // Verification may start a global bot or camera session; it cannot inherit a
            // contact's lifetime. Never bypass it and never start it from a stale card.
            explainScopedChatRequirement(params, lease: scopedLease, age: true)
            return
        }
        if requiresAgeVerification, let parentController = params.navigationController.viewControllers.last as? ViewController {
            presentAgeVerification(context: params.context, parentController: parentController, completion: {
                if !archiveNavigationIsCurrent() {
                    return
                }
                navigateToChatControllerImpl(params.withSkipAgeVerification(true), skipArchiveUnlock: true, requireArchiveSessionUnlocked: requireArchiveSessionUnlocked, archiveAuthorizationGeneration: archiveAuthorizationGeneration)
            })
            return
        }
        
        if case let .peer(peer) = params.chatLocation, case let .channel(channel) = peer, channel.flags.contains(.isForum), !viewForumAsMessages {
            for controller in params.navigationController.viewControllers.reversed() {
                var chatListController: ChatListController?
                if let controller = controller as? ChatListController {
                    chatListController = controller
                } else if let controller = controller as? TabBarController {
                    chatListController = controller.currentController as? ChatListController
                }
                
                if let chatListController = chatListController {
                    var matches = false
                    if case let .forum(peerId) = chatListController.location, peer.id == peerId {
                        matches = true
                    } else if case let .savedMessagesChats(peerId) = chatListController.location, peer.id == peerId {
                        matches = true
                    } else if case let .forum(peerId) = chatListController.effectiveLocation, peer.id == peerId {
                        matches = true
                    }
                    
                    if matches && scopedLease == nil {
                        let _ = params.navigationController.popToViewController(controller, animated: params.animated)
                        if let activateMessageSearch = params.activateMessageSearch {
                            chatListController.activateSearch(query: activateMessageSearch.1)
                        }
                        return
                    }
                }
            }
            
            let chatListLocation: ChatListControllerLocation
            if case let .peer(peer) = params.chatLocation, case let .channel(channel) = peer, channel.flags.contains(.isMonoforum) {
                chatListLocation = .savedMessagesChats(peerId: peer.id)
            } else {
                chatListLocation = .forum(peerId: peer.id)
            }
            
            let controller = params.context.sharedContext.makeChatListController(context: params.context, location: chatListLocation, controlsHistoryPreload: false, hideNetworkActivityStatus: false, previewing: false, enableDebugActions: false, isSideList: false)
            if requireArchiveSessionUnlocked {
                markArchiveLockProtected(controller)
            }

            let activateMessageSearch = params.activateMessageSearch
            let chatListCompletion = params.chatListCompletion
            if !archiveNavigationIsCurrent() {
                return
            }
            guard scopedLease?.ownPushed(controller, navigation: params.navigationController) != false else { return }
            params.navigationController.pushViewController(controller, animated: scopedLease == nil, completion: { [weak controller] in
                guard scopedLease?.isCurrent != false, let controller else {
                    return
                }
                if let activateMessageSearch {
                    controller.activateSearch(query: activateMessageSearch.1)
                }
                
                chatListCompletion(controller)
            })
            
            return
        }
        
        // With the chat side list, Saved Messages opens its own chat and lists its sub-chats in the side list.
        let opensSavedMessagesAsChat = params.context.usesChatSideList && params.navigationController.traitCollection.horizontalSizeClass != .regular
        if scopedLease == nil, !params.forceOpenChat, !viewForumAsMessages, !opensSavedMessagesAsChat, params.subject == nil, case let .peer(peer) = params.chatLocation, peer.id == params.context.account.peerId, params.context.sharedContext.peerHasInfoController(peer) {
            // Decided here, at once: the profile opens instead of the chat. The push follows its local data.
            let context = params.context
            let navigationController = params.navigationController
            let animated = params.animated
            Task { @MainActor [weak navigationController] in
                guard archiveNavigationIsCurrent() else {
                    return
                }
                context.sharedContext.pushPeerInfoController(context: context, peer: peer, push: { controller in
                    guard archiveNavigationIsCurrent() else {
                        return
                    }
                    let _ = (archivePeerLockStatusSignal(context: context, peerId: peer.id)
                    |> take(1)
                    |> deliverOnMainQueue).startStandalone(next: { coverage in
                        guard archiveNavigationIsCurrent(), isCoverageAllowed(coverage) else {
                            return
                        }
                        if requireArchiveSessionUnlocked {
                            markArchiveLockProtected(controller)
                        }
                        navigationController?.pushViewController(controller, animated: animated, completion: {
                        })
                    })
                })
            }
            return
        }
        
        var found = false
        var isFirst = true
        if scopedLease == nil && params.useExisting {
            for controller in params.navigationController.viewControllers.reversed() {
                guard let controller = controller as? ChatControllerImpl else {
                    isFirst = false
                    continue
                }
                
                var canMatchThread = controller.chatLocation.threadId == params.chatLocation.asChatLocation.threadId
                var switchToThread = false
                if !canMatchThread && controller.chatLocation.peerId == params.chatLocation.asChatLocation.peerId && controller.subject == nil {
                    canMatchThread = true
                    switchToThread = true
                }
                if case .replyThread = params.chatLocation {
                    if case let .replyThread(replyThread) = params.chatLocation, (replyThread.isForumPost || replyThread.isMonoforumPost) {
                    } else {
                        canMatchThread = false
                        switchToThread = false
                    }
                }
                
                if controller.chatLocation.peerId == params.chatLocation.asChatLocation.peerId && canMatchThread && (controller.subject != .scheduledMessages || controller.subject == params.subject) {
                    if let updateTextInputState = params.updateTextInputState {
                        controller.updateTextInputState(updateTextInputState)
                    }
                    var popAndComplete = true
                    var switchToThreadHandled = false
                    if let subject = params.subject, case let .message(messageSubject, highlight, timecode, setupReply, _) = subject {
                        if case let .id(messageId) = messageSubject {
                            let navigationController = params.navigationController
                            let animated = params.animated
                            let navigateToMessageParams = NavigateToMessageParams(timestamp: timecode, quote: (highlight?.quote).flatMap { quote in NavigateToMessageParams.Quote(string: quote.string, offset: quote.offset) }, subject: highlight?.subject, setupReply: setupReply)
                            let navigateInCurrentThread: () -> Void = { [weak navigationController, weak controller] in
                                guard let controller else {
                                    return
                                }
                                controller.navigateToMessage(messageLocation: .id(messageId, navigateToMessageParams), animated: isFirst || params.forceAnimatedScroll, completion: { [weak navigationController, weak controller] in
                                    if let navigationController = navigationController, let controller = controller {
                                        let _ = navigationController.popToViewController(controller, animated: animated)
                                        params.completion(controller)
                                    }
                                }, customPresentProgress: { [weak navigationController] c, a in
                                    (navigationController?.viewControllers.last as? ViewController)?.present(c, in: .window(.root), with: a)
                                })
                            }

                            if switchToThread {
                                // The message lives in a different thread of the same peer (a link to topic A tapped
                                // inside topic B). Switch the reused controller to the target thread FIRST and seed the
                                // new history node with the message subject, so the thread opens directly at the
                                // message. Searching in the current thread first, as this path used to, could not find
                                // the message, and the fallback that followed either opened the forum's topic list
                                // (pre-12.8.1) or bounced through several navigate → switch → navigate round trips.
                                //
                                // `updateChatLocationThread` calls `completion` from every early return as well, without
                                // applying the subject; the thread id comparison tells the two outcomes apart. Note that
                                // on success `params.completion` fires once the new content is ready to display, which
                                // is earlier than the old path (after the scroll landed); nothing depends on the message
                                // already being on screen at that point.
                                switchToThreadHandled = true
                                let targetThreadId = params.chatLocation.threadId
                                // A nil direction swaps the history node with no animation at all; the old
                                // navigate-then-switch order at least had the follow-up scroll to show motion.
                                let animationDirection = controller.chatLocationThreadSwitchDirection(to: targetThreadId)
                                controller.updateChatLocationThread(threadId: targetThreadId, animationDirection: animationDirection, subject: subject, completion: { [weak navigationController, weak controller] in
                                    guard let controller else {
                                        return
                                    }
                                    if controller.chatLocation.threadId == targetThreadId {
                                        if let navigationController {
                                            let _ = navigationController.popToViewController(controller, animated: animated)
                                        }
                                        params.completion(controller)
                                    } else {
                                        navigateInCurrentThread()
                                    }
                                })
                            } else {
                                navigateInCurrentThread()
                            }
                        }
                        popAndComplete = false
                    } else if params.scrollToEndIfExists && isFirst {
                        controller.scrollToEndOfHistory()
                    } else if let search = params.activateMessageSearch {
                        controller.activateSearch(domain: search.0, query: search.1)
                    } else if let reportReason = params.reportReason {
                        controller.beginReportSelection(reason: reportReason)
                    }
                    
                    // The switch swaps the history node in asynchronously: until then the thread being left is still
                    // the one on screen, so `params.completion` (which may let it read, see `ApplicationChatReadHold`)
                    // waits for it, as on the message subject path above.
                    var completeAfterThreadSwitch = false
                    if switchToThread && !switchToThreadHandled {
                        completeAfterThreadSwitch = popAndComplete
                        controller.updateChatLocationThread(threadId: params.chatLocation.threadId, animationDirection: nil, completion: completeAfterThreadSwitch ? { [weak controller] in
                            if let controller {
                                params.completion(controller)
                            }
                        } : nil)
                    }
                    
                    if popAndComplete {
                        if let _ = params.navigationController.viewControllers.last as? AttachmentController, let controller = params.navigationController.viewControllers[params.navigationController.viewControllers.count - 2] as? ChatControllerImpl, controller.chatLocation == params.chatLocation.asChatLocation {
                            
                        } else {
                            let _ = params.navigationController.popToViewController(controller, animated: params.animated)
                        }
                        if !completeAfterThreadSwitch {
                            params.completion(controller)
                        }
                    }
                    
                    controller.purposefulAction = params.purposefulAction
                    // Entering the chat by any way but a recommendation ends the visit it had.
                    controller.feedRecommendationVisit = params.feedRecommendationVisit
                    if let activateInput = params.activateInput {
                        if case let .replyThread(replyThread) = params.chatLocation, (replyThread.isForumPost || replyThread.isMonoforumPost) {
                        } else {
                            controller.activateInput(type: activateInput)
                        }
                    }
                    if params.changeColors {
                        controller.presentThemeSelection()
                    }
                    if let botStart = params.botStart {
                        controller.startBot(botStart.payload)
                    }
                    if let attachBotStart = params.attachBotStart {
                        controller.presentAttachmentBot(botId: attachBotStart.botId, payload: attachBotStart.payload, justInstalled: attachBotStart.justInstalled)
                    }
                    if let botAppStart = params.botAppStart, case let .peer(peer) = params.chatLocation {
                        controller.presentBotApp(botApp: botAppStart.botApp, botPeer: peer, payload: botAppStart.payload, mode: botAppStart.mode, botStartPayload: botAppStart.botStartPayload)
                    }
                    params.setupController(controller)
                    found = true
                    break
                }
                isFirst = false
            }
        }
        if !found {
            if !archiveNavigationIsCurrent() {
                return
            }
            let controller: ChatControllerImpl
            if let chatController = params.chatController as? ChatControllerImpl {
                controller = chatController
                if let botStart = params.botStart {
                    controller.updateChatPresentationInterfaceState(interactive: false, { state -> ChatPresentationInterfaceState in
                        return state.updatedBotStartPayload(botStart.payload)
                    })
                }
                if let attachBotStart = params.attachBotStart {
                    controller.presentAttachmentBot(botId: attachBotStart.botId, payload: attachBotStart.payload, justInstalled: attachBotStart.justInstalled)
                }
                if let botAppStart = params.botAppStart, case let .peer(peer) = params.chatLocation {
                    Queue.mainQueue().after(0.1) {
                        controller.presentBotApp(botApp: botAppStart.botApp, botPeer: peer, payload: botAppStart.payload, mode: botAppStart.mode, botStartPayload: botAppStart.botStartPayload)
                    }
                }
                
                if controller.chatLocation.peerId == params.chatLocation.asChatLocation.peerId && controller.chatLocation.threadId == params.chatLocation.asChatLocation.threadId && (controller.subject != .scheduledMessages || controller.subject == params.subject) {
                    if let updateTextInputState = params.updateTextInputState {
                        controller.updateTextInputState(updateTextInputState)
                    }
                }
            } else {
                controller = ChatControllerImpl(context: params.context, chatLocation: params.chatLocation.asChatLocation, chatLocationContextHolder: params.chatLocationContextHolder, subject: params.subject, botStart: params.botStart, attachBotStart: params.attachBotStart, botAppStart: params.botAppStart, peekData: params.peekData, chatListFilter: params.chatListFilter, chatNavigationStack: params.chatNavigationStack, customChatNavigationStack: params.customChatNavigationStack, showsUnreadChatsBackBadge: params.showsUnreadChatsBackBadge, initialTextInputState: params.updateTextInputState)
                
                if let botAppStart = params.botAppStart, case let .peer(peer) = params.chatLocation {
                    Queue.mainQueue().after(0.1) {
                        controller.presentBotApp(botApp: botAppStart.botApp, botPeer: peer, payload: botAppStart.payload, mode: botAppStart.mode, botStartPayload: botAppStart.botStartPayload)
                    }
                }
            }
            
            controller.purposefulAction = params.purposefulAction
            controller.feedRecommendationVisit = params.feedRecommendationVisit
            if let search = params.activateMessageSearch {
                controller.activateSearch(domain: search.0, query: search.1)
            }
            let resolvedKeepStack: Bool
            switch params.keepStack {
            case .default:
                if params.navigationController.viewControllers.contains(where: { $0 is StoryContainerScreen }) {
                    resolvedKeepStack = true
                } else {
                    resolvedKeepStack = params.context.sharedContext.immediateExperimentalUISettings.keepChatNavigationStack
                }
            case .always:
                resolvedKeepStack = true
            case .never:
                resolvedKeepStack = false
            }
            if let scopedLease {
                guard archiveNavigationIsCurrent(), scopedLease.ownPushed(controller, navigation: params.navigationController) else { return }
                params.navigationController.pushViewController(controller, animated: false, completion: {
                    guard scopedLease.isCurrent else { return }
                    params.completion(controller)
                })
            } else if resolvedKeepStack {
                if !archiveNavigationIsCurrent() {
                    return
                }
                if let pushController = params.pushController {
                    pushController(controller, params.animated, {
                        params.completion(controller)
                    })
                } else {
                    params.navigationController.pushViewController(controller, animated: params.animated, completion: {
                        params.completion(controller)
                    })
                }
            } else {
                if !archiveNavigationIsCurrent() {
                    return
                }
                let viewControllers = params.navigationController.viewControllers.filter({ controller in
                    if controller is ForumCreateTopicScreen {
                        return false
                    }
                    if controller is ChatListController {
                        if let parentGroupId = params.parentGroupId {
                            return parentGroupId != .root
                        } else {
                            return true
                        }
                    } else if controller is TabBarController {
                        return true
                    } else {
                        return false
                    }
                })
                if viewControllers.isEmpty {
                    params.navigationController.replaceAllButRootController(controller, animated: params.animated, animationOptions: params.options, completion: {
                        params.completion(controller)
                    })
                } else {
                    if params.useBackAnimation {
                        params.navigationController.viewControllers = [controller] + params.navigationController.viewControllers
                        params.navigationController.replaceControllers(controllers: viewControllers + [controller], animated: params.animated, options: params.options, completion: {
                            params.completion(controller)
                        })
                    } else {
                        params.navigationController.replaceControllersAndPush(controllers: viewControllers, controller: controller, animated: params.animated, options: params.options, completion: {
                            params.completion(controller)
                        })
                    }
                }
            }
            if let activateInput = params.activateInput {
                controller.activateInput(type: activateInput)
            }
            if params.changeColors {
                Queue.mainQueue().after(0.1) {
                    controller.presentThemeSelection()
                }
            }
        }
        
        params.navigationController.currentWindow?.forEachController { controller in
            if let controller = controller as? NotificationContainerController {
                controller.removeItems { item in
                    if let item = item as? ChatMessageNotificationItem {
                        for message in item.messages {
                            switch params.chatLocation {
                            case let .peer(peer):
                                if message.id.peerId == peer.id {
                                    return true
                                }
                            case let .replyThread(replyThreadMessage):
                                if message.id.peerId == replyThreadMessage.peerId {
                                    return true
                                }
                            }
                        }
                    }
                    return false
                }
            }
        }
    })
}

private func findOpaqueLayer(rootLayer: CALayer, layer: CALayer) -> Bool {
    if layer.isHidden || layer.opacity < 0.8 {
        return false
    }
    
    if !layer.isHidden, let backgroundColor = layer.backgroundColor, backgroundColor.alpha > 0.8 {
        let coveringRect = layer.convert(layer.bounds, to: rootLayer)
        let intersection = coveringRect.intersection(rootLayer.bounds)
        let intersectionArea = intersection.width * intersection.height
        let rootArea = rootLayer.bounds.width * rootLayer.bounds.height
        if !rootArea.isZero && intersectionArea / rootArea > 0.8 {
            return true
        }
    }
    
    if let sublayers = layer.sublayers {
        for sublayer in sublayers {
            if findOpaqueLayer(rootLayer: rootLayer, layer: sublayer) {
                return true
            }
        }
    }
    return false
}

public func isInlineControllerForChatNotificationOverlayPresentation(_ controller: ViewController) -> Bool {
    if controller is InstantPageController || controller is MediaEditorScreen || controller is CameraScreen {
        return true
    }
    return false
}

public func isOverlayControllerForChatNotificationOverlayPresentation(_ controller: ContainableController) -> Bool {
    if controller is GalleryController || controller is AvatarGalleryController || controller is WallpaperGalleryController || controller is InstantPageGalleryController || controller is InstantVideoController || controller is NavigationController {
        return true
    }
    
    if controller.isViewLoaded {
        if let backgroundColor = controller.view.backgroundColor, !backgroundColor.isEqual(UIColor.clear) {
            return true
        }
        
        if findOpaqueLayer(rootLayer: controller.view.layer, layer: controller.view.layer) {
            return true
        }
    }
    
    return false
}

public func navigateToForumThreadImpl(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64, messageId: EngineMessage.Id?, navigationController: NavigationController, activateInput: ChatControllerActivateInput?, scrollToEndIfExists: Bool, keepStack: NavigateToChatKeepStack, animated: Bool) -> Signal<Never, NoError> {
    guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) else {
        return .complete()
    }
    Logger.shared.log("ReplyThreadOpen", "forum open start peer=\(peerId.id._internalGetInt64Value()) thread=\(threadId) message=\(String(describing: messageId))")
    return fetchAndPreloadReplyThreadInfo(context: context, subject: .groupMessage(EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(clamping: threadId))), atMessageId: messageId, preload: false)
    |> deliverOnMainQueue
    |> beforeNext { [weak context, weak navigationController] result in
        guard let context = context, let navigationController = navigationController, ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) == generation else {
            return
        }
        
        var actualActivateInput: ChatControllerActivateInput? = result.isEmpty ? .text : nil
        if let activateInput = activateInput {
            actualActivateInput = activateInput
        }
        
        Logger.shared.log("ReplyThreadOpen", "forum push thread=\(threadId)")
        context.sharedContext.navigateToChatController(
            NavigateToChatControllerParams(
                navigationController: navigationController,
                context: context,
                chatLocation: .replyThread(result.message),
                chatLocationContextHolder: result.contextHolder,
                subject: messageId.flatMap { .message(id: .id($0), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false) },
                activateInput: actualActivateInput,
                keepStack: keepStack,
                scrollToEndIfExists: scrollToEndIfExists,
                animated: !scrollToEndIfExists && animated
            )
        )
    }
    |> ignoreValues
    |> `catch` { _ -> Signal<Never, NoError> in
        return .complete()
    }
}

public func chatControllerForForumThreadImpl(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64, initialTextInputState: ChatTextInputState? = nil) -> Signal<ChatController, NoError> {
    return context.engine.data.get(
        TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
    )
    |> deliverOnMainQueue
    |> mapToSignal { peer -> Signal<ChatController, NoError> in
        guard let peer else {
            return .complete()
        }
        
        if case let .channel(channel) = peer, channel.flags.contains(.isMonoforum) {
            return .single(ChatControllerImpl(
                context: context,
                chatLocation: .replyThread(message: ChatReplyThreadMessage(
                    peerId: peer.id,
                    threadId: threadId,
                    channelMessageId: nil,
                    isChannelPost: false,
                    isForumPost: true,
                    isMonoforumPost: channel.flags.contains(.isMonoforum),
                    maxMessage: nil,
                    maxReadIncomingMessageId: nil,
                    maxReadOutgoingMessageId: nil,
                    unreadCount: 0,
                    initialFilledHoles: IndexSet(),
                    initialAnchor: .automatic,
                    isNotAvailable: false
                )),
                chatLocationContextHolder: Atomic(value: nil),
                initialTextInputState: initialTextInputState
            ))
        } else {
            return fetchAndPreloadReplyThreadInfo(context: context, subject: .groupMessage(EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(clamping: threadId))), atMessageId: nil, preload: false)
            |> deliverOnMainQueue
            |> `catch` { _ -> Signal<ReplyThreadInfo, NoError> in
                return .complete()
            }
            |> map { result in
                return ChatControllerImpl(
                    context: context,
                    chatLocation: .replyThread(message: result.message),
                    chatLocationContextHolder: result.contextHolder,
                    initialTextInputState: initialTextInputState
                )
            }
        }
    }
}

public func navigateToForumChannelImpl(context: AccountContext, peerId: EnginePeer.Id, navigationController: NavigationController) {
    guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) else {
        return
    }
    ensureArchivedPeerAccessible(context: context, peerId: peerId, expectedGeneration: generation, present: { [weak navigationController] controller in
        (navigationController?.viewControllers.last as? ViewController)?.present(controller, in: .window(.root))
    }, completion: { [weak navigationController] result in
        guard let navigationController, ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) == generation else {
            return
        }
        let protected: Bool
        switch result {
        case .cancelled:
            return
        case .unlocked:
            guard ArchiveLockSession.shared.isUnlocked(accountId: context.account.id.int64, accountPeerId: context.account.peerId) else {
                return
            }
            protected = true
        case .notProtected:
            protected = false
        }
        let controller = context.sharedContext.makeChatListController(context: context, location: .forum(peerId: peerId), controlsHistoryPreload: false, hideNetworkActivityStatus: false, previewing: false, enableDebugActions: false, isSideList: false)
        if protected {
            markArchiveLockProtected(controller)
        }
        controller.navigationPresentation = .master
        navigationController.pushViewController(controller)
    })
}
