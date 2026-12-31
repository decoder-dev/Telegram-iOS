import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramNotices
import AccountContext
import ChatListUI
import TelegramUIPreferences
import UndoUI
import PresentationDataUtils
import AsyncDisplayKit
import ContextUI
import StoryContainerScreen
import ArchiveInfoScreen

// The row actions, copied from `ChatListControllerImpl.loadDisplayNode` (design section 4): opening chats
// (CLC:1502-1664), the archive row, the inline forum and the side list; the action flows are in
// `ChatListV2ScreenActionFlows.swift`.
extension ChatListV2Screen {
    func beginArchiveRowAction() -> (action: UInt64, generation: UInt64)? {
        self.archiveRowActionId &+= 1
        self.previewLockDisposable.set(nil)
        self.dismissArchivePreviewImmediately()
        guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) else {
            return nil
        }
        return (self.archiveRowActionId, generation)
    }

    func archiveRowActionIsCurrent(_ action: (action: UInt64, generation: UInt64)) -> Bool {
        guard self.archiveRowActionId == action.action, ArchiveLockSession.shared.authorizationGeneration(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) == action.generation, self.isNodeLoaded, !self.scopeContentBlocked else {
            return false
        }
        // Closing the native password screen may be animating; the selected
        // underlying list still owns the action, even if its view is detached momentarily.
        if let navigationController = self.navigationController, let top = navigationController.viewControllers.last {
            if top === self || (top as? TabBarController)?.currentController === self {
                return true
            }
            if let splitNavigation = navigationController as? NavigationController, splitNavigation.isMasterDetailSplit,
               let visibleMaster = splitNavigation.viewControllers.compactMap({ $0 as? ViewController }).last(where: { controller in
                   if case .master = controller.navigationPresentation {
                       return true
                   }
                   return false
               }), visibleMaster === self || (visibleMaster as? TabBarController)?.currentController === self {
                return true
            }
        }
        return self.isSideList && self.view.window != nil && !self.view.isHidden
    }

    func dismissArchivePreviewImmediately() {
        if let preview = self.archiveProtectedPreview {
            self.archiveProtectedPreview = nil
            if preview.isNodeLoaded {
                preview.view.isHidden = true
                preview.view.accessibilityElementsHidden = true
            }
            // A global overlay is not on the navigation stack. Use the real
            // context controller's teardown path, never generic pop/dismiss.
            preview.dismissNow()
        }
    }

    func trackArchivePreview(_ controller: ContextController, action: (action: UInt64, generation: UInt64)) {
        self.archiveProtectedPreview = controller
        let previousDismissed = controller.dismissed
        controller.dismissed = { [weak self, weak controller] in
            previousDismissed?()
            // 'dismissed' can be called during the closing animation. Keep
            // the live credential/status watcher through that transition.
            // One bounded cleanup after the transition, no polling.
            Queue.mainQueue().after(0.7) { [weak self, weak controller] in
                guard let self, self.archiveRowActionId == action.action else {
                    return
                }
                if let controller, self.archiveProtectedPreview === controller {
                    if controller.isNodeLoaded, controller.view.window != nil {
                        self.dismissArchivePreviewImmediately()
                    } else {
                        self.archiveProtectedPreview = nil
                    }
                }
                self.previewLockDisposable.set(nil)
            }
        }
    }

    func cancelArchivePreview(_ action: (action: UInt64, generation: UInt64), gesture: ContextGesture?) {
        guard self.archiveRowActionId == action.action else {
            return
        }
        self.archiveRowActionId &+= 1
        let cancelledAction = self.archiveRowActionId
        self.dismissArchivePreviewImmediately()
        gesture?.cancel()
        // A live signal may deliver its initial value synchronously while
        // being installed. Dispose after that installation completes.
        Queue.mainQueue().async { [weak self] in
            guard let self, self.archiveRowActionId == cancelledAction else {
                return
            }
            self.previewLockDisposable.set(nil)
        }
    }

    func setupRowActions(_ host: ChatListV2PageInteractionHost) {
        host.push = { [weak self] c in
            self?.push(c)
        }
        host.present = { [weak self] c in
            guard let self else {
                return
            }
            if c is UndoOverlayController {
                self.present(c, in: .current)
            } else {
                self.present(c, in: .window(.root))
            }
        }
        host.openCommunity = { [weak self] communityId in
            guard let self, let action = self.beginArchiveRowAction() else {
                return
            }
            let _ = (archivePeerLockStatusSignal(context: self.context, peerId: communityId)
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] protection in
                guard let self, self.archiveRowActionIsCurrent(action), case .notProtected = protection else {
                    return
                }
                self.push(self.context.sharedContext.makeCommunityViewScreen(context: self.context, communityId: communityId, mode: .sheet))
            })
        }
        host.peerSelected = { [weak self, weak host] peer, threadId, animated, activateInput, promoInfo in
            guard let self, let host, let action = self.beginArchiveRowAction() else {
                return
            }
            let accessPeerId: EnginePeer.Id
            switch host.location {
            case let .forum(parent), let .savedMessagesChats(parent):
                accessPeerId = parent
            case .chatList:
                accessPeerId = peer.id
            }
            let context = self.context
            let originatingNavigationController = self.navigationController
            ensureArchivedPeerAccessible(context: context, peerId: accessPeerId, expectedGeneration: action.generation, present: { [weak self] controller in
                self?.present(controller, in: .window(.root))
            }, completion: { [weak self] result in
                guard let self, self.archiveRowActionIsCurrent(action) else {
                    if case .unlocked = result {
                        relockArchiveSessionAfterPreview(context: context, navigationController: originatingNavigationController, expectedGeneration: action.generation)
                    }
                    return
                }
                let protected: Bool
                switch result {
                case .cancelled:
                    self.clearRowHighlight()
                    return
                case .unlocked:
                    guard ArchiveLockSession.shared.isUnlocked(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) else {
                        self.clearRowHighlight()
                        return
                    }
                    protected = true
                case .notProtected:
                    protected = false
                }
                let abandonIfProtected = {
                    if protected {
                        relockArchiveSessionAfterPreview(context: context, navigationController: originatingNavigationController, expectedGeneration: action.generation)
                    }
                }
                Task { @MainActor [weak self] in
                    guard let self, self.archiveRowActionIsCurrent(action) else {
                        abandonIfProtected()
                        return
                    }
                    if self.interceptsSelection(peer: peer, threadId: threadId, messageId: nil, isListRow: true) {
                        self.clearRowHighlight()
                        abandonIfProtected()
                        return
                    }

                    let subject: ChatControllerSubject? = nil

                    var forumSourcePeer: Signal<EnginePeer?, NoError> = .single(nil)
                    if case let .savedMessagesChats(peerId) = self.location, peerId != self.context.account.peerId {
                        forumSourcePeer = self.context.engine.data.get(
                            TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                        )
                    }

                    let _ = (combineLatest(queue: .mainQueue(),
                        self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: peer.id)),
                        forumSourcePeer
                    )
                    |> deliverOnMainQueue).start(next: { [weak self] cachedPeerData, forumSourcePeer in
                        guard let self, self.archiveRowActionIsCurrent(action) else {
                            abandonIfProtected()
                            return
                        }
                        guard let navigationController = self.navigationController as? NavigationController else {
                            abandonIfProtected()
                            return
                        }

                        var peer = peer
                        var threadId = threadId
                        if let forumSourcePeer {
                            threadId = peer.id.toInt64()
                            peer = forumSourcePeer
                        }

                        if case .community = peer {
                            guard !protected else {
                                abandonIfProtected()
                                self.clearRowHighlight()
                                return
                            }
                            self.openCommunityView(communityId: peer.id, archiveAction: action)
                            self.clearRowHighlight()
                            return
                        }

                        var scrollToEndIfExists = false
                        if let layout = self.currentlyAppliedLayout, case .regular = layout.metrics.widthClass {
                            scrollToEndIfExists = true
                        }

                        var openAsInlineForum = true

                        if case let .channel(channel) = peer, channel.flags.contains(.isMonoforum) {
                            openAsInlineForum = false
                        } else if case let .channel(channel) = peer, channel.flags.contains(.displayForumAsTabs) {
                            openAsInlineForum = false
                        } else {
                            if let cachedData = cachedPeerData as? CachedChannelData, case let .known(viewForumAsMessages) = cachedData.viewForumAsMessages, viewForumAsMessages {
                                openAsInlineForum = false
                            }
                        }

                        if !protected, openAsInlineForum, case let .channel(channel) = peer, channel.isForum, threadId == nil {
                            self.clearRowHighlight()
                            if self.inlineChatListLocation == .forum(peerId: channel.id) {
                                self.setInlineChatList(location: nil)
                            } else {
                                self.setInlineChatList(location: .forum(peerId: channel.id))
                            }
                            return
                        }

                        if case let .channel(channel) = peer, channel.isForumOrMonoForum, let threadId {
                            self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                                navigationController: navigationController,
                                context: self.context,
                                chatLocation: .replyThread(ChatReplyThreadMessage(
                                    peerId: peer.id,
                                    threadId: threadId,
                                    channelMessageId: nil,
                                    isChannelPost: false,
                                    isForumPost: true,
                                    isMonoforumPost: channel.isMonoForum,
                                    maxMessage: nil,
                                    maxReadIncomingMessageId: nil,
                                    maxReadOutgoingMessageId: nil,
                                    unreadCount: 0,
                                    initialFilledHoles: IndexSet(),
                                    initialAnchor: .automatic,
                                    isNotAvailable: false
                                )),
                                subject: subject,
                                keepStack: .always
                            ))

                            self.clearRowHighlight()
                        } else {
                            var navigationAnimationOptions: NavigationAnimationOptions = []
                            var groupId: EngineChatList.Group = .root
                            if case let .chatList(groupIdValue) = self.location {
                                groupId = groupIdValue
                                if case .root = groupIdValue {
                                    navigationAnimationOptions = .removeOnMasterDetails
                                }
                            }

                            let chatLocation: NavigateToChatControllerParams.Location
                            chatLocation = .peer(peer)

                            self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                                navigationController: navigationController,
                                context: self.context,
                                chatLocation: chatLocation,
                                subject: subject,
                                activateInput: (activateInput && !peer.isDeleted) ? .text : nil,
                                scrollToEndIfExists: scrollToEndIfExists,
                                animated: !scrollToEndIfExists,
                                options: navigationAnimationOptions,
                                parentGroupId: groupId._asGroup(),
                                // The folder the chat was opened from: the chat's "next unread channel" stays in it (CLC:1351).
                                chatListFilter: self.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter?.id, completion: { [weak self] controller in
                                    guard let self else {
                                        return
                                    }
                                    self.clearRowHighlight()

                                    if let promoInfo = promoInfo {
                                        switch promoInfo {
                                        case .proxy:
                                            let _ = (ApplicationSpecificNotice.getProxyAdsAcknowledgment(accountManager: self.context.sharedContext.accountManager)
                                                     |> deliverOnMainQueue).startStandalone(next: { [weak self] value in
                                                guard let self else {
                                                    return
                                                }
                                                if !value {
                                                    controller.displayPromoAnnouncement(text: self.presentationData.strings.DialogList_AdNoticeAlert)
                                                    let _ = ApplicationSpecificNotice.setProxyAdsAcknowledgment(accountManager: self.context.sharedContext.accountManager).startStandalone()
                                                }
                                            })
                                        case let .psa(type, _):
                                            let _ = (ApplicationSpecificNotice.getPsaAcknowledgment(accountManager: self.context.sharedContext.accountManager, peerId: peer.id)
                                                     |> deliverOnMainQueue).startStandalone(next: { [weak self] value in
                                                guard let self else {
                                                    return
                                                }
                                                if !value {
                                                    var text = self.presentationData.strings.ChatList_GenericPsaAlert
                                                    let key = "ChatList.PsaAlert.\(type)"
                                                    if let string = self.presentationData.strings.primaryComponent.dict[key] {
                                                        text = string
                                                    } else if let string = self.presentationData.strings.secondaryComponent?.dict[key] {
                                                        text = string
                                                    }

                                                    controller.displayPromoAnnouncement(text: text)
                                                    let _ = ApplicationSpecificNotice.setPsaAcknowledgment(accountManager: self.context.sharedContext.accountManager, peerId: peer.id).startStandalone()
                                                }
                                            })
                                        }
                                    }
                                }))
                        }
                    })
                }
            })
        }

        host.groupSelected = { [weak self] groupId in
            guard let self, let action = self.beginArchiveRowAction() else {
                return
            }
            let context = self.context
            let originatingNavigationController = self.navigationController
            ensureArchiveUnlocked(context: context, expectedGeneration: action.generation, present: { [weak self] controller in
                self?.present(controller, in: .window(.root))
            }, completion: { [weak self] result in
                guard let self, self.archiveRowActionIsCurrent(action) else {
                    if case .unlocked = result {
                        relockArchiveSessionAfterPreview(context: context, navigationController: originatingNavigationController, expectedGeneration: action.generation)
                    }
                    return
                }
                let protected: Bool
                switch result {
                case .cancelled:
                    self.clearRowHighlight()
                    return
                case .unlocked:
                    protected = true
                case .notProtected:
                    protected = false
                }

                let abandonIfProtected = {
                    if protected {
                        relockArchiveSessionAfterPreview(context: context, navigationController: originatingNavigationController, expectedGeneration: action.generation)
                    }
                }
                let _ = self.context.engine.privacy.updateGlobalPrivacySettings().startStandalone()
                let _ = (combineLatest(
                    ApplicationSpecificNotice.displayChatListArchiveTooltip(accountManager: self.context.sharedContext.accountManager),
                    self.context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.GlobalPrivacy()),
                    self.context.engine.messages.chatList(group: .archive, count: 20) |> take(1),
                    archiveFolderLockSignal(context: self.context) |> take(1)
                )
                |> deliverOnMainQueue).startStandalone(next: { [weak self] didDisplayTip, settings, chatListHead, archiveProtected in
                    guard let self, self.archiveRowActionIsCurrent(action) else {
                        abandonIfProtected()
                        return
                    }
                    self.clearRowHighlight()
                    guard !archiveProtected || (protected && ArchiveLockSession.shared.isUnlocked(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId)) else {
                        abandonIfProtected()
                        return
                    }
                    if let navigationController = self.navigationController as? NavigationController {
                        // Keep the well-tested legacy Archive lifecycle (Lock Now, leave,
                        // relock/pop and app-switcher cover) only for password-protected Archive.
                        let chatListController: ChatListController
                        if archiveProtected {
                            chatListController = ChatListControllerImpl(context: self.context, location: .chatList(groupId: groupId), controlsHistoryPreload: false, enableDebugActions: false)
                        } else {
                            chatListController = self.context.sharedContext.makeChatListController(context: self.context, location: .chatList(groupId: groupId), controlsHistoryPreload: false, hideNetworkActivityStatus: false, previewing: false, enableDebugActions: false, isSideList: false)
                        }
                        chatListController.navigationPresentation = .master
                        navigationController.pushViewController(chatListController)
                    } else {
                        abandonIfProtected()
                        return
                    }

                    if !didDisplayTip, chatListHead.items.count < 10 {
                        #if DEBUG
                        #else
                        let _ = ApplicationSpecificNotice.setDisplayChatListArchiveTooltip(accountManager: self.context.sharedContext.accountManager).startStandalone()
                        #endif
                        self.push(ArchiveInfoScreen(context: self.context, settings: settings))
                    }
                })
            })
        }

        host.deletePeerChat = { [weak self] peerId, joined in
            self?.deletePeerChat(peerId: peerId, joined: joined)
        }
        host.deletePeerThread = { [weak self] peerId, threadId in
            self?.deletePeerThread(peerId: peerId, threadId: threadId)
        }
        host.setPeerThreadStopped = { [weak self] peerId, threadId, isStopped in
            self?.setPeerThreadStopped(peerId: peerId, threadId: threadId, isStopped: isStopped)
        }
        host.setPeerThreadPinned = { [weak self] peerId, threadId, isPinned in
            self?.setPeerThreadPinned(peerId: peerId, threadId: threadId, isPinned: isPinned)
        }
        host.setPeerThreadHidden = { [weak self] peerId, threadId, isHidden in
            self?.setPeerThreadHidden(peerId: peerId, threadId: threadId, isHidden: isHidden)
        }
        host.toggleArchivedFolderHiddenByDefault = { [weak self] in
            self?.toggleArchivedFolderHiddenByDefault()
        }
        host.hidePsa = { [weak self] peerId in
            self?.hidePsa(peerId)
        }
        host.ungroupCommunity = { [weak self] communityId in
            self?.ungroupCommunity(communityId: communityId)
        }
        host.updatePeerGrouping = { [weak self] peerId, group in
            guard let strongSelf = self else {
                return
            }
            if group {
                strongSelf.archiveChats(peerIds: [peerId])
            } else {
                strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                let _ = strongSelf.context.engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: group ? .archive : .root).startStandalone(completed: {
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                })
            }
        }
        host.activateChatPreview = { [weak self] item, threadId, node, gesture, location in
            guard let strongSelf = self, ChatListItemNode.currentPreviewItem(for: node, context: strongSelf.context) === item,
                  let action = strongSelf.beginArchiveRowAction() else {
                gesture?.cancel()
                return
            }

            var joined = false
            if case let .peer(peerData) = item.content, let message = peerData.messages.first {
                for media in message.media {
                    if let action = media as? TelegramMediaAction, action.action == .peerJoined {
                        joined = true
                    }
                }
            }

            switch item.content {
            case .loading:
                break
            case let .groupReference(groupReference):
                let context = strongSelf.context
                let navigationController = strongSelf.navigationController
                // Unlock can refresh the Archive item. Keep the original physical source,
                // account and group, rather than requiring the previous immutable item.
                func isCurrentGroupSource(_ source: ASDisplayNode?) -> Bool {
                    guard let current = ChatListItemNode.currentPreviewItem(for: source, context: context),
                          case let .groupReference(group) = current.content else {
                        return false
                    }
                    return group.groupId == groupReference.groupId
                }
                ensureArchiveUnlocked(context: context, expectedGeneration: action.generation, present: { [weak strongSelf] controller in
                    strongSelf?.present(controller, in: .window(.root))
                }, completion: { [weak strongSelf, weak node] result in
                    guard let strongSelf, let node, strongSelf.archiveRowActionIsCurrent(action), isCurrentGroupSource(node) else {
                        gesture?.cancel()
                        if case .unlocked = result {
                            relockArchiveSessionAfterPreview(context: context, navigationController: navigationController, expectedGeneration: action.generation)
                        }
                        return
                    }
                    let protected: Bool
                    switch result {
                    case .cancelled:
                        gesture?.cancel()
                        return
                    case .unlocked:
                        guard ArchiveLockSession.shared.isUnlocked(accountId: strongSelf.context.account.id.int64, accountPeerId: strongSelf.context.account.peerId) else {
                            gesture?.cancel()
                            return
                        }
                        protected = true
                    case .notProtected:
                        protected = false
                    }
                    var presented = false
                    strongSelf.previewLockDisposable.set((archiveFolderLockSignal(context: context)
                    |> deliverOnMainQueue).startStrict(next: { [weak strongSelf, weak node] currentlyProtected in
                        guard let strongSelf, let node, strongSelf.archiveRowActionIsCurrent(action), isCurrentGroupSource(node) else {
                            if let strongSelf {
                                strongSelf.cancelArchivePreview(action, gesture: gesture)
                            }
                            if protected {
                                relockArchiveSessionAfterPreview(context: context, navigationController: navigationController, expectedGeneration: action.generation)
                            }
                            return
                        }
                        guard currentlyProtected == protected, !protected || ArchiveLockSession.shared.isUnlocked(accountId: context.account.id.int64, accountPeerId: context.account.peerId) else {
                            strongSelf.cancelArchivePreview(action, gesture: gesture)
                            if protected {
                                relockArchiveSessionAfterPreview(context: context, navigationController: navigationController, expectedGeneration: action.generation)
                            }
                            return
                        }
                        guard !presented else {
                            return
                        }
                        presented = true
                    let chatListController: ChatListController
                    if protected {
                        chatListController = ChatListControllerImpl(context: strongSelf.context, location: .chatList(groupId: groupReference.groupId), controlsHistoryPreload: false, hideNetworkActivityStatus: true, previewing: true, enableDebugActions: false)
                    } else {
                        chatListController = strongSelf.context.sharedContext.makeChatListController(context: strongSelf.context, location: .chatList(groupId: groupReference.groupId), controlsHistoryPreload: false, hideNetworkActivityStatus: true, previewing: true, enableDebugActions: false, isSideList: false)
                    }
                    chatListController.navigationPresentation = .master
                    let contextController = makeContextController(presentationData: strongSelf.presentationData, source: .controller(ChatListV2ContextControllerContentSource(controller: chatListController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)), items: archiveContextMenuItems(context: strongSelf.context, group: groupReference.groupId, chatListController: strongSelf, expectedGeneration: action.generation) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                    if protected {
                        markArchiveLockProtected(contextController)
                        let navigationController = strongSelf.navigationController
                        let context = strongSelf.context
                        contextController.dismissed = {
                            relockArchiveSessionAfterPreview(context: context, navigationController: navigationController, expectedGeneration: action.generation)
                        }
                    }
                    strongSelf.trackArchivePreview(contextController, action: action)
                    strongSelf.presentInGlobalOverlay(contextController)
                    }))
                })
            case let .peer(peerData):
                let peer = peerData.peer
                let threadInfo = peerData.threadInfo
                let promoInfo = peerData.promoInfo
                let accessPeerId: EnginePeer.Id
                switch item.chatListLocation {
                case let .forum(parent), let .savedMessagesChats(parent):
                    accessPeerId = parent
                case .chatList:
                    accessPeerId = peer.peerId
                }
                var didProcessInitialStatus = false
                var initialPreviewWasUnprotected = false
                strongSelf.previewLockDisposable.set((archivePeerLockStatusSignal(context: strongSelf.context, peerId: accessPeerId)
                |> deliverOnMainQueue).startStrict(next: { [weak strongSelf, weak node] protection in
                    guard let strongSelf, let node, strongSelf.archiveRowActionIsCurrent(action),
                          ChatListItemNode.currentPreviewItem(for: node, context: strongSelf.context) === item else {
                        strongSelf?.cancelArchivePreview(action, gesture: gesture)
                        return
                    }
                    if didProcessInitialStatus {
                        if case .notProtected = protection, initialPreviewWasUnprotected {
                            return
                        }
                        // Coverage can change while history or profile construction is active,
                        // without a relock event (e.g. sync moves this chat to Archive).
                        strongSelf.cancelArchivePreview(action, gesture: gesture)
                        return
                    }
                    didProcessInitialStatus = true
                    switch protection {
                    case .protected:
                        // Never instantiate history or topics for a protected row's long press.
                        strongSelf.cancelArchivePreview(action, gesture: gesture)
                        return
                    case let .individual(settings):
                        guard accessPeerId == peer.peerId, settings.locksPeer(peer.peerId) else {
                            gesture?.cancel()
                            return
                        }
                        let items = [individualChatLockItem(context: strongSelf.context, peerId: peer.peerId, settings: settings, controller: strongSelf, expectedGeneration: action.generation)]
                        let menu = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: .reference(ChatListV2LockedRowReferenceContentSource(sourceView: node.view)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
                        strongSelf.trackArchivePreview(menu, action: action)
                        strongSelf.present(menu, in: .window(.root))
                        return
                    case .notProtected:
                        initialPreviewWasUnprotected = true
                    }

                    switch item.index {
                    case let .chatList(index):
                        let deletion = chatListRowDeletion(location: item.chatListLocation, accountPeerId: strongSelf.context.account.peerId)
                        if case let .savedMessagesChats(parentPeerId) = item.chatListLocation, let subChatActions = chatListSubChatActions(deletion: deletion, isAllThreadsRow: peerData.isSideListAllThreadsItem, isPinned: index.pinningIndex != nil, isUnread: peerData.combinedReadState?.isUnread ?? false) {
                            // A row here is the parent's sub-chat with the peer: its preview and its menu, not the peer's own chat's.
                            if subChatActions.menu.isEmpty {
                                strongSelf.cancelArchivePreview(action, gesture: gesture)
                            } else {
                                strongSelf.openSubChatContextMenu(parentPeerId: parentPeerId, peerId: peer.peerId, messageId: nil, actions: .single(subChatActions.menu), node: node, gesture: gesture, location: location, archiveAction: action)
                            }
                            return
                        }
                        if case let .channel(channel) = peer.peer, (channel.isForum || (channel.isMonoForum && threadId != nil)) {
                            if let threadId = threadId {
                                let source: ContextContentSource
                                let chatController = strongSelf.context.sharedContext.makeChatController(context: strongSelf.context, chatLocation: .replyThread(message: ChatReplyThreadMessage(
                                    peerId: peer.peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: channel.isForumOrMonoForum, isMonoforumPost: channel.isMonoForum, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false
                                )), subject: nil, botStart: nil, mode: .standard(.previewing), params: nil)
                                chatController.canReadHistory.set(false)
                                source = .controller(ChatListV2ContextControllerContentSource(controller: chatController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))

                                let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: source, items: chatForumTopicMenuItems(context: strongSelf.context, peerId: peer.peerId, threadId: threadId, isPinned: nil, isClosed: nil, chatListController: strongSelf, joined: joined, canSelect: false) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                                strongSelf.trackArchivePreview(contextController, action: action)
                            strongSelf.presentInGlobalOverlay(contextController)
                            } else {
                                let chatListController = strongSelf.context.sharedContext.makeChatListController(context: strongSelf.context, location: .forum(peerId: channel.id), controlsHistoryPreload: false, hideNetworkActivityStatus: true, previewing: true, enableDebugActions: false, isSideList: false)
                                chatListController.navigationPresentation = .master
                                let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: .controller(ChatListV2ContextControllerContentSource(controller: chatListController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)), items: chatContextMenuItems(context: strongSelf.context, peerId: peer.peerId, promoInfo: promoInfo, source: .chatList(filter: strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter), chatListController: strongSelf, joined: joined, expectedGeneration: action.generation) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                                strongSelf.trackArchivePreview(contextController, action: action)
                            strongSelf.presentInGlobalOverlay(contextController)
                            }
                        } else if let peer = peer.peer, peer.id == strongSelf.context.account.peerId, peerData.displayAsTopicList {
                            // The menu, with the gesture that opened it: at the touch, or over the profile as the preview.
                            let isJoined = joined
                            func presentContextMenu(controller: ChatListV2Screen, source: ContextContentSource) {
                                let contextController = makeContextController(context: controller.context, presentationData: controller.presentationData, source: source, items: chatContextMenuItems(context: controller.context, peerId: peer.id, promoInfo: promoInfo, source: .chatList(filter: controller.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter), chatListController: controller, joined: isJoined, expectedGeneration: action.generation) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                                controller.trackArchivePreview(contextController, action: action)
                                controller.presentInGlobalOverlay(contextController)
                            }
                            if let location = location {
                                presentContextMenu(controller: strongSelf, source: .location(ChatListV2ContextLocationContentSource(controller: strongSelf, location: location)))
                            } else {
                                // The profile is built only for the preview that shows it; the menu opens once it is built.
                                let context = strongSelf.context
                                Task { @MainActor [weak strongSelf] in
                                    let peerInfoController = await context.sharedContext.makePeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .generic, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil)
                                    guard let strongSelf, let peerInfoController, strongSelf.archiveRowActionIsCurrent(action), ChatListItemNode.currentPreviewItem(for: node, context: strongSelf.context) === item else {
                                        strongSelf?.cancelArchivePreview(action, gesture: gesture)
                                        return
                                    }
                                    presentContextMenu(controller: strongSelf, source: .controller(ChatListV2ContextControllerContentSource(controller: peerInfoController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)))
                                }
                            }
                        } else {
                            var dismissPreviewingImpl: ((Bool) -> (() -> Void))?
                            let source: ContextContentSource
                            if case .community = peer.peer {
                                let communityController = strongSelf.makeCommunityViewController(communityId: peer.peerId, mode: .preview)
                                source = .controller(ChatListV2ContextControllerContentSource(controller: communityController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))
                            } else if let location = location {
                                source = .location(ChatListV2ContextLocationContentSource(controller: strongSelf, location: location))
                            } else {
                                let chatController = strongSelf.context.sharedContext.makeChatController(context: strongSelf.context, chatLocation: .peer(id: peer.peerId), subject: nil, botStart: nil, mode: .standard(.previewing), params: nil)
                                chatController.customNavigationController = strongSelf.navigationController as? NavigationController
                                chatController.canReadHistory.set(false)
                                chatController.dismissPreviewing = { animateIn in
                                    return dismissPreviewingImpl?(animateIn) ?? {}
                                }
                                source = .controller(ChatListV2ContextControllerContentSource(controller: chatController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))
                            }

                            let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: source, items: chatContextMenuItems(context: strongSelf.context, peerId: peer.peerId, promoInfo: promoInfo, source: .chatList(filter: strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter), chatListController: strongSelf, joined: joined, expectedGeneration: action.generation) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                            strongSelf.trackArchivePreview(contextController, action: action)
                            strongSelf.presentInGlobalOverlay(contextController)

                            dismissPreviewingImpl = { [weak self, weak contextController] animateIn in
                                if let self, let contextController {
                                    if animateIn {
                                        contextController.statusBar.statusBarStyle = .Ignore
                                        contextController.animateDismissalIfNeeded()
                                        self.present(contextController, in: .window(.root))
                                        return {
                                            contextController.dismissNow()
                                        }
                                    } else {
                                        contextController.dismiss()
                                    }
                                }
                                return {}
                            }
                        }
                    case let .forum(pinnedIndex, _, threadId, _, _):
                        let isPinned: Bool
                        switch pinnedIndex {
                        case .index:
                            isPinned = true
                        case .none:
                            isPinned = false
                        }
                        let source: ContextContentSource
                        let chatController = strongSelf.context.sharedContext.makeChatController(context: strongSelf.context, chatLocation: .replyThread(message: ChatReplyThreadMessage(
                            peerId: peer.peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false
                        )), subject: nil, botStart: nil, mode: .standard(.previewing), params: nil)
                        chatController.canReadHistory.set(false)
                        source = .controller(ChatListV2ContextControllerContentSource(controller: chatController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))

                        let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: source, items: chatForumTopicMenuItems(context: strongSelf.context, peerId: peer.peerId, threadId: threadId, isPinned: isPinned, isClosed: threadInfo?.isClosed, chatListController: strongSelf, joined: joined, canSelect: true) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                        strongSelf.trackArchivePreview(contextController, action: action)
                        strongSelf.presentInGlobalOverlay(contextController)
                    }
                 }))
            }
        }

        host.openStories = { [weak self] subject, itemNode in
            guard let self, let action = self.beginArchiveRowAction() else {
                return
            }
            guard let itemNode = itemNode as? ChatListItemNode else {
                return
            }

            if let storyPeerListView = self.chatListHeaderView()?.storyPeerListView() {
                storyPeerListView.cancelLoadingItem()
            }

            let protected: Signal<Bool, NoError>
            switch subject {
            case .archive:
                protected = archiveFolderLockSignal(context: self.context)
            case let .peer(peerId):
                protected = archivePeerLockStatusSignal(context: self.context, peerId: peerId)
                |> map { status -> Bool in
                    if case .notProtected = status {
                        return false
                    }
                    return true
                }
            }
            let _ = (protected |> take(1) |> deliverOnMainQueue).startStandalone(next: { [weak self, weak itemNode] locked in
                guard let self, let itemNode, self.archiveRowActionIsCurrent(action), !locked || ArchiveLockSession.shared.isUnlocked(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) else {
                    return
                }
                switch subject {
                case .archive:
                    StoryContainerScreen.openArchivedStories(context: self.context, parentController: self, avatarNode: itemNode.avatarNode, sharedProgressDisposable: self.sharedOpenStoryProgressDisposable)
                case let .peer(peerId):
                    StoryContainerScreen.openPeerStories(context: self.context, peerId: peerId, parentController: self, avatarNode: itemNode.avatarNode, sharedProgressDisposable: self.sharedOpenStoryProgressDisposable)
                }
            })
        }

    }

    func openCommunityView(communityId: EnginePeer.Id, archiveAction: (action: UInt64, generation: UInt64)) {
        // The row/search's cached-peer fetch may finish after a sync moves
        // this community into a protected scope. Recheck at the direct push.
        let _ = (archivePeerLockStatusSignal(context: self.context, peerId: communityId)
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] protection in
            guard let self, self.archiveRowActionIsCurrent(archiveAction), case .notProtected = protection else {
                return
            }
            let controller = self.makeCommunityViewController(communityId: communityId)
            self.push(controller)
        })
    }

    func makeCommunityViewController(communityId: EnginePeer.Id, mode: CommunityViewScreenMode = .fullscreen) -> ViewController {
        let controller = self.context.sharedContext.makeCommunityViewScreen(
            context: self.context,
            communityId: communityId,
            mode: mode
        )
        controller.navigationPresentation = .master
        return controller
    }

    /// As `ChatListControllerImpl.dismissAllUndoControllers`: a pending action commits when another starts.
    func dismissAllUndoControllers() {
        self.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                controller.dismissWithCommitAction()
            }
            return true
        })

        // The emoji status picker goes with them (CLC:2722-2725).
        if let emojiStatusSelectionController = self.emojiStatusSelectionController {
            self.emojiStatusSelectionController = nil
            emojiStatusSelectionController.dismiss()
        }
    }

    public func ungroupCommunity(communityId: EnginePeer.Id) {
        self.present(textAlertController(context: self.context, title: self.presentationData.strings.ChatList_UngroupCommunity_Title, text: self.presentationData.strings.ChatList_UngroupCommunity_Text, actions: [
            TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .destructiveAction, title: self.presentationData.strings.ChatList_UngroupCommunity_Action, action: { [weak self] in
                guard let self else {
                    return
                }
                let _ = (self.context.engine.peers.toggleCommunityCollapsedInDialogs(communityId: communityId, collapsed: false)
                |> deliverOnMainQueue).startStandalone()
            })
        ]), in: .window(.root))
    }
}

/// `ChatListControllerImpl`'s private content sources for the previews (copied).
final class ChatListV2ContextControllerContentSource: ContextControllerContentSource {
    let controller: ViewController
    weak var sourceNode: ASDisplayNode?
    let navigationController: NavigationController?
    let passthroughTouches: Bool = true

    init(controller: ViewController, sourceNode: ASDisplayNode?, navigationController: NavigationController?) {
        self.controller = controller
        self.sourceNode = sourceNode
        self.navigationController = navigationController
    }

    func transitionInfo() -> ContextControllerTakeControllerInfo? {
        let sourceNode = self.sourceNode
        return ContextControllerTakeControllerInfo(contentAreaInScreenSpace: CGRect(origin: CGPoint(), size: CGSize(width: 10.0, height: 10.0)), sourceNode: { [weak sourceNode] in
            if let sourceNode = sourceNode {
                return (sourceNode.view, sourceNode.bounds)
            } else {
                return nil
            }
        })
    }

    func animatedIn() {
    }
}

final class ChatListV2ContextLocationContentSource: ContextLocationContentSource {
    private let controller: ViewController
    private let location: CGPoint

    init(controller: ViewController, location: CGPoint) {
        self.controller = controller
        self.location = location
    }

    func transitionInfo() -> ContextControllerLocationViewInfo? {
        return ContextControllerLocationViewInfo(location: self.location, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

/// A restricted context menu has a row anchor, never a history controller.
private final class ChatListV2LockedRowReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}
