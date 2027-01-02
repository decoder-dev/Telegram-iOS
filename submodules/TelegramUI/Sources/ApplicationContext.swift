import Foundation
import UIKit
import Intents
import TelegramPresentationData
import TelegramUIPreferences
import SwiftSignalKit
import TelegramCore
import Display
import LegacyComponents
import DeviceAccess
import TelegramUpdateUI
import AccountContext
import AlertUI
import PresentationDataUtils
import TelegramPermissions
import TelegramNotices
import LegacyUI
import TelegramPermissionsUI
import PasscodeUI
import ImageBlur
import FastBlur
import SettingsUI
import AppLock
import AccountUtils
import ContextUI
import TelegramCallsUI
import AuthorizationUI
import ChatListUI
import StoryContainerScreen
import ChatMessageNotificationItem
import PhoneNumberFormat
import AttachmentUI
import MinimizedContainer
import BrowserUI
import NewsFeedSupport

final class UnauthorizedApplicationContext {
    let sharedContext: SharedAccountContextImpl
    let account: UnauthorizedAccount
    
    let rootController: AuthorizationSequenceController
    
    let isReady = Promise<Bool>()
    
    var authorizationCompleted: Bool = false

    private var serviceNotificationEventsDisposable: Disposable?
    
    init(apiId: Int32, apiHash: String, sharedContext: SharedAccountContextImpl, account: UnauthorizedAccount, otherAccountPhoneNumbers: ((String, AccountRecordId, Bool)?, [(String, AccountRecordId, Bool)])) {
        self.sharedContext = sharedContext
        self.account = account
        var presentationData = sharedContext.currentPresentationData.with { $0 }
        #if targetEnvironment(simulator)
        // Before login the authorized screen runner cannot apply an explicit QA theme.
        let arguments = CommandLine.arguments
        if arguments.contains("--ui-test"), let index = arguments.firstIndex(of: "--ui-test-theme"),
           arguments.indices.contains(index + 1), arguments[index + 1] == "night" {
            presentationData = presentationData.withUpdated(theme: makeDefaultPresentationTheme(reference: .night, serviceBackgroundColor: nil))
        }
        #endif

        var authorizationCompleted: (() -> Void)?
        
        self.rootController = AuthorizationSequenceController(sharedContext: sharedContext, account: account, otherAccountPhoneNumbers: otherAccountPhoneNumbers, presentationData: presentationData, openUrl: sharedContext.applicationBindings.openUrl, apiId: apiId, apiHash: apiHash, authorizationCompleted: {
            authorizationCompleted?()
        })
        (self.rootController as NavigationController).statusBarHost = sharedContext.mainWindow?.statusBarHost
        
        authorizationCompleted = { [weak self] in
            self?.authorizationCompleted = true
        }
        
        self.isReady.set(self.rootController.ready.get())
        
        account.shouldBeServiceTaskMaster.set(sharedContext.applicationBindings.applicationInForeground |> map { value -> AccountServiceTaskMasterMode in
            if value {
                return .always
            } else {
                return .never
            }
        })
        
        DeviceAccess.authorizeAccess(to: .cellularData, presentationData: sharedContext.currentPresentationData.with { $0 }, present: { [weak self] c, a in
            if let strongSelf = self {
                (strongSelf.rootController.viewControllers.last as? ViewController)?.present(c, in: .window(.root))
            }
        }, openSettings: {
            sharedContext.applicationBindings.openSettings()
        }, { result in
            ApplicationSpecificNotice.setPermissionWarning(accountManager: sharedContext.accountManager, permission: .cellularData, value: 0)
        })

        self.serviceNotificationEventsDisposable = (account.serviceNotificationEvents
        |> deliverOnMainQueue).start(next: { [weak self] text in
            if let strongSelf = self {
                let presentationData = strongSelf.sharedContext.currentPresentationData.with { $0 }
                let alertController = textAlertController(sharedContext: strongSelf.sharedContext, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})])

                (strongSelf.rootController.viewControllers.last as? ViewController)?.present(alertController, in: .window(.root))
            }
        })
    }

    deinit {
        self.serviceNotificationEventsDisposable?.dispose()
    }
}

final class AuthorizedApplicationContext {
    static let liveInstanceCount = Atomic<Int>(value: 0)

    let sharedApplicationContext: SharedApplicationContext
    let mainWindow: Window1
    let lockedCoveringView: LockedWindowCoveringView
    
    let context: AccountContextImpl
    
    let rootController: TelegramRootController
    let notificationController: NotificationContainerController
    
    private let scheduledCallPeerDisposable = MetaDisposable()
    private let notificationPresentationRequestId = Atomic<UInt64>(value: 0)
    private let archivePresentationReceiptRecoveryDisposable = MetaDisposable()
    private var archivePresentationReceiptRecoveryActive = false
    private var scheduledOpenExternalUrl: URL?
        
    private let passcodeStatusDisposable = MetaDisposable()
    private let passcodeLockDisposable = MetaDisposable()
    private let loggedOutDisposable = MetaDisposable()
    private let inAppNotificationSettingsDisposable = MetaDisposable()
    private let notificationMessagesDisposable = MetaDisposable()
    private let termsOfServiceUpdatesDisposable = MetaDisposable()
    private let termsOfServiceProceedToBotDisposable = MetaDisposable()
    private let watchNavigateToMessageDisposable = MetaDisposable()
    private let permissionsDisposable = MetaDisposable()
    private let appUpdateInfoDisposable = MetaDisposable()
    
    private var inAppNotificationSettings: InAppNotificationSettings?
    
    var passcodeController: PasscodeEntryController?
    
    private var currentAppUpdateInfo: AppUpdateInfo?
    private var currentTermsOfServiceUpdate: TermsOfServiceUpdate?
    private var currentPermissionsController: PermissionController?
    private var currentPermissionsState: PermissionState?
    
    private let unlockedStatePromise = Promise<Bool>()
    var unlockedState: Signal<Bool, NoError> {
        return self.unlockedStatePromise.get()
    }
    
    var applicationBadge: Signal<Int32, NoError> {
        return renderedTotalUnreadCount(accountManager: self.context.sharedContext.accountManager, engine: self.context.engine)
        |> map {
            $0.0
        }
    }
    
    let isReady = Promise<Bool>()
    
    private var presentationDataDisposable: Disposable?
    private var displayAlertsDisposable: Disposable?
    private var removeNotificationsDisposable: Disposable?
    
    private var applicationInForegroundDisposable: Disposable?
    
    private var showCallsTab: Bool
    private var showCallsTabDisposable: Disposable?
    private var showNewsTab: Bool
    private var showNewsTabDisposable: Disposable?
    private var enablePostboxTransactionsDiposable: Disposable?
    
    init(sharedApplicationContext: SharedApplicationContext, mainWindow: Window1, context: AccountContextImpl, accountManager: AccountManager<TelegramAccountManagerTypes>, showCallsTab: Bool, reinitializedNotificationSettings: @escaping () -> Void) {
        let _ = AuthorizedApplicationContext.liveInstanceCount.modify { $0 + 1 }
        self.sharedApplicationContext = sharedApplicationContext
        
        setupLegacyComponents(context: context)
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        
        self.mainWindow = mainWindow
        self.lockedCoveringView = LockedWindowCoveringView(theme: presentationData.theme)
        
        self.context = context
        
        bindArchiveLockSession(context: context)
        
        self.showCallsTab = showCallsTab
        self.showNewsTab = isNewsFeedEnabled(appConfiguration: context.currentAppConfiguration.with { $0 }, isPremium: context.isPremium)
        
        // The primary authorized account decides the chat-list implementation
        // once, before its root's factory can run. The existing latch honors
        // the stored server/remembered killswitch and the device's legacy
        // opt-out; later accounts do not replace the process decision.
        let _ = context.sharedContextImpl.latchChatListV2(appConfiguration: context.currentAppConfiguration.with { $0 }, accountId: context.account.id)
        self.notificationController = NotificationContainerController(context: context)
        
        self.rootController = TelegramRootController(context: context)
        
        // Handlers capture `self`; assign only after all stored properties (incl. rootController) are set.
        ArchiveLockSession.shared.willRelockHandler = { [weak self] in
            guard let self else {
                return
            }
            prepareArchivePrivacyOnResignActive(context: self.context)
        }
        ArchiveLockSession.shared.didBecomeActiveHandler = { [weak self] in
            guard let self else {
                return
            }
            restoreArchivePrivacyOnBecomeActive(context: self.context)
        }
        self.rootController.minimizedContainer = self.sharedApplicationContext.minimizedContainer[context.account.id]
        self.rootController.minimizedContainerUpdated = { [weak self] minimizedContainer in
            guard let self else {
                return
            }
            self.sharedApplicationContext.minimizedContainer[self.context.account.id] = minimizedContainer
        }
        
        self.rootController.globalOverlayControllersUpdated = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            var hasContext = false
            for controller in strongSelf.rootController.globalOverlayControllers {
                if controller is ContextController {
                    hasContext = true
                    break
                }
            }
            
            strongSelf.notificationController.updateIsTemporaryHidden(hasContext)
        }
        
        if KeyShortcutsController.isAvailable {
            let keyShortcutsController = KeyShortcutsController { [weak self] f in
                if let strongSelf = self, let appLockContext = strongSelf.context.sharedContext.appLockContext as? AppLockContextImpl {
                    let _ = (appLockContext.isCurrentlyLocked
                    |> take(1)
                    |> deliverOnMainQueue).start(next: { locked in
                        guard !locked else {
                            return
                        }
                        if let tabController = strongSelf.rootController.rootTabController, let selectedController = tabController.selectedController {
                            if let index = strongSelf.rootController.viewControllers.lastIndex(where: { controller in
                                guard let controller = controller as? ViewController else {
                                    return false
                                }
                                if controller === tabController {
                                    return false
                                }
                                switch controller.navigationPresentation {
                                case .master:
                                    return true
                                default:
                                    break
                                }
                                return false
                            }), let controller = strongSelf.rootController.viewControllers[index] as? ViewController {
                                if !f(controller) {
                                    return
                                }
                            } else {
                                if !f(selectedController) {
                                    return
                                }
                            }
                            
                            if let controller = strongSelf.rootController.topViewController as? ViewController, controller !== selectedController {
                                if !f(controller) {
                                    return
                                }
                            }
                        }
                        strongSelf.mainWindow.forEachViewController(f)
                        if let globalOverlayController = strongSelf.rootController.globalOverlayControllers.last {
                            if !f(globalOverlayController) {
                                return
                            }
                        }
                    })
                }
            }
            context.keyShortcutsController = keyShortcutsController
        }
        
        if self.rootController.rootTabController == nil {
            self.rootController.addRootControllers(showCallsTab: self.showCallsTab, showNewsTab: self.showNewsTab)
        }
        // Runs on launch and on every account switch, where the controller list is rebuilt. The
        // conditions here used to bound the subscript from below and rule out an empty list, but
        // never from above.
        if let tabsController = self.rootController.viewControllers.first as? TabBarController, let controller = tabsController.selectedController {
            let combinedReady = combineLatest(tabsController.ready.get(), controller.ready.get())
            |> map { $0 && $1 }
            |> filter { $0 }
            |> take(1)
            self.isReady.set(combinedReady
            |> timeout(2.5, queue: Queue.mainQueue(), alternate: .single(true)))
        } else {
            self.isReady.set(.single(true))
        }
        
        let accountId = context.account.id
        let accountPeerId = context.account.peerId
        self.loggedOutDisposable.set((context.account.loggedOut
        |> deliverOnMainQueue).start(next: { [weak self] value in
            if value {
                Logger.shared.log("ApplicationContext", "account logged out")
                // Don't leave an orphaned Archive-lock password hash behind for an account
                // that no longer exists on this device.
                ArchivePasswordKeychain.clear(peerId: accountPeerId)
                let _ = logoutFromAccount(id: accountId, accountManager: accountManager, alreadyLoggedOutRemotely: false).start()
                if let strongSelf = self {
                    strongSelf.rootController.currentWindow?.forEachController { controller in
                        if let controller = controller as? TermsOfServiceController {
                            controller.dismiss()
                        }
                    }
                }
            }
        }))
        
        self.inAppNotificationSettingsDisposable.set(((context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.inAppNotificationSettings])) |> deliverOnMainQueue).start(next: { [weak self] sharedData in
            if let strongSelf = self {
                if let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.inAppNotificationSettings]?.get(InAppNotificationSettings.self) {
                    let previousSettings = strongSelf.inAppNotificationSettings
                    strongSelf.inAppNotificationSettings = settings
                    if let previousSettings = previousSettings, previousSettings.displayNameOnLockscreen != settings.displayNameOnLockscreen {
                        reinitializedNotificationSettings()
                    }
                }
            }
        }))

        let engine = context.engine
        self.notificationMessagesDisposable.set((context.account.stateManager.notificationMessages
        |> mapToSignal { messageList in
            return engine.data.get(EngineDataMap(
                messageList.compactMap { item -> TelegramEngine.EngineData.Item.Messages.ChatListIndex? in
                    if let message = item.0.first {
                        return TelegramEngine.EngineData.Item.Messages.ChatListIndex(id: message.id.peerId)
                    } else {
                        return nil
                    }
                }
            ))
            |> map { chatListIndexMap in
                return messageList.filter { item in
                    guard let message = item.0.first else {
                        return false
                    }
                    if TelegramShadowBan.isHidden(message) {
                        return false
                    }
                    if let maybeChatListIndex = chatListIndexMap[message.id.peerId], maybeChatListIndex != nil {
                        return true
                    } else {
                        return false
                    }
                }
            }
        }
        |> deliverOn(Queue.mainQueue())).start(next: { [weak self] messageList in
            if messageList.isEmpty {
                return
            }

            if let strongSelf = self, let (messages, _, notify, threadData) = messageList.last, let firstMessage = messages.first {
                if UIApplication.shared.applicationState == .active {
                    let botThreadId: Int64?
                    if let user = firstMessage.peers[firstMessage.id.peerId] as? TelegramUser,
                       let botInfo = user.botInfo, botInfo.flags.contains(.hasForum),
                       let threadId = firstMessage.threadId, threadId > 0 {
                        botThreadId = threadId
                    } else {
                        botThreadId = nil
                    }
                    let chatLocation: NavigateToChatControllerParams.Location
                    if let threadId = botThreadId ?? (threadData != nil ? firstMessage.threadId : nil) {
                        chatLocation = .replyThread(ChatReplyThreadMessage(
                            peerId: firstMessage.id.peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false
                        ).normalized)
                    } else {
                        guard let peer = firstMessage.peers[firstMessage.id.peerId] else {
                            return
                        }
                        chatLocation = .peer(EnginePeer(peer))
                    }
                    
                    var chatIsVisible = false
                    if let topController = strongSelf.rootController.topViewController as? ChatControllerImpl, topController.traceVisibility() {
                        if topController.chatLocation.peerId == firstMessage.id.peerId, (topController.chatLocation.threadId == firstMessage.threadId || (botThreadId == nil && topController.chatLocation.threadId == nil)) {
                            chatIsVisible = true
                        }
                    }
                    
                    if !notify {
                        chatIsVisible = true
                    }
                    
                    if !chatIsVisible {
                        strongSelf.mainWindow.forEachViewController({ controller in
                            if let controller = controller as? ChatControllerImpl, controller.chatLocation.peerId == chatLocation.peerId, (chatLocation.threadId == nil || chatLocation.threadId == controller.chatLocation.threadId) {
                                chatIsVisible = true
                                return false
                            }
                            return true
                        })
                    }
                    
                    let inAppNotificationSettings: InAppNotificationSettings
                    if let current = strongSelf.inAppNotificationSettings {
                        inAppNotificationSettings = current
                    } else {
                        inAppNotificationSettings = InAppNotificationSettings.defaultSettings
                    }
                    
                    if let appLockContext = strongSelf.context.sharedContext.appLockContext as? AppLockContextImpl {
                        let _ = (combineLatest(
                            appLockContext.isCurrentlyLocked |> take(1),
                            // A locked, password-protected Archive peer must not produce an
                            // in-app foreground toast either — that's a separate code path from
                            // the OS push banner (NotificationService.swift) and was leaking
                            // sender name/text the same way.
                            context.account.postbox.transaction { transaction -> [EngineRawMessage] in
                                guard !archiveNotificationShouldRedact(transaction: transaction, peerId: firstMessage.id.peerId) else {
                                    return []
                                }
                                // A later update may delete a message while this notification is queued.
                                return messages.compactMap { transaction.getMessage($0.id) }.filter { !$0.isLocallyDeleted && !TelegramShadowBan.isHidden($0) }
                            }
                        )
                        |> deliverOnMainQueue).start(next: { locked, messages in
                            guard let strongSelf = self else {
                                return
                            }

                            guard !locked, UIApplication.shared.applicationState == .active,
                                  let currentFirstMessage = messages.first, currentFirstMessage.id == firstMessage.id else {
                                return
                            }
                            let firstMessage = currentFirstMessage
                            // Fork extras: "suppress notifications for mentions / pinned messages". The
                            // Notification Service Extension applies the same filter to pushes, but a
                            // sideloaded build gets no APNs, so this in-app banner (and its sound) is
                            // what users actually see. Only the notification is skipped; the message,
                            // its unread-mention badge and the chat's mute state are untouched.
                            let forkExtrasSettings = strongSelf.context.sharedContext.immediateForkExtrasSettings
                            if forkExtrasSettings.hideMentionNotifications || forkExtrasSettings.hidePinnedNotifications {
                                let peerNamespace = firstMessage.id.peerId.namespace
                                let isGroupLike = peerNamespace != Namespaces.Peer.CloudUser && peerNamespace != Namespaces.Peer.SecretChat
                                // Same signal the server uses for mention pushes: the `mentioned` flag
                                // (an @mention or a reply to one of our messages) stored as `.personal`.
                                let isMention = isGroupLike && firstMessage.attributes.contains(where: { attribute in
                                    if let attribute = attribute as? NotificationInfoMessageAttribute {
                                        return attribute.flags.contains(.personal)
                                    } else {
                                        return false
                                    }
                                })
                                let isPinnedUpdate = firstMessage.media.contains(where: { media in
                                    if let action = media as? TelegramMediaAction, case .pinnedMessageUpdated = action.action {
                                        return true
                                    } else {
                                        return false
                                    }
                                })
                                if (isMention && forkExtrasSettings.hideMentionNotifications) || (isPinnedUpdate && forkExtrasSettings.hidePinnedNotifications) {
                                    return
                                }
                            }
                            let isMuted = firstMessage.attributes.contains(where: { attribute in
                                if let attribute = attribute as? NotificationInfoMessageAttribute {
                                    return attribute.flags.contains(.muted)
                                } else {
                                    return false
                                }
                            })
                            if !isMuted {
                                if firstMessage.id.peerId == context.account.peerId, !firstMessage.flags.contains(.WasScheduled) {
                                } else {
                                    if inAppNotificationSettings.playSounds {
                                        serviceSoundManager.playIncomingMessageSound()
                                    }
                                    if inAppNotificationSettings.vibrate {
                                        serviceSoundManager.playVibrationSound()
                                    }
                                }
                            }
                            if let forwardInfo = firstMessage.forwardInfo, forwardInfo.flags.contains(.isImported) {
                                return
                            }
                            for media in firstMessage.media {
                                if let action = media as? TelegramMediaAction {
                                    if case .messageAutoremoveTimeoutUpdated = action.action {
                                        return
                                    } else if case .conferenceCall = action.action {
                                        return
                                    }
                                }
                            }
                            
                            if chatIsVisible {
                                return
                            }
                            
                            if firstMessage.restrictionReason(platform: "ios", contentSettings: strongSelf.context.currentContentSettings.with { $0 }) != nil {
                                return
                            }
                            if let chatPeer = firstMessage.peers[firstMessage.id.peerId] {
                                if EnginePeer(chatPeer).restrictionText(platform: "ios", contentSettings: strongSelf.context.currentContentSettings.with { $0 }) != nil {
                                    return
                                }
                            }
                            
                            if inAppNotificationSettings.displayPreviews {
                                let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                                strongSelf.notificationController.enqueue(ChatMessageNotificationItem(context: strongSelf.context, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat, nameDisplayOrder: presentationData.nameDisplayOrder, messages: messages, threadData: threadData, tapAction: {
                                    if let strongSelf = self {
                                        var foundOverlay = false
                                        strongSelf.mainWindow.forEachViewController({ controller in
                                            if isOverlayControllerForChatNotificationOverlayPresentation(controller) {
                                                foundOverlay = true
                                                return false
                                            }
                                            return true
                                        }, excludeNavigationSubControllers: true)
                                        
                                        if foundOverlay {
                                            return true
                                        }
                                        
                                        if let topController = strongSelf.rootController.topViewController as? ViewController, isInlineControllerForChatNotificationOverlayPresentation(topController) {
                                            return true
                                        }
                                        
                                        if botThreadId == nil, let topController = strongSelf.rootController.topViewController as? ChatControllerImpl, topController.chatLocation.peerId == chatLocation.peerId, (topController.chatLocation.threadId == chatLocation.threadId || topController.chatLocation.threadId == nil) {
                                            strongSelf.notificationController.removeItemsWithGroupingKey(firstMessage.id.peerId)
                                            
                                            return false
                                        }

                                        let proceedAction: (Bool) -> Bool = { allowExpansion in
                                            if let minimizedContainer = strongSelf.rootController.minimizedContainer, minimizedContainer.isExpanded {
                                                minimizedContainer.collapse()
                                            } else if let topContoller = strongSelf.rootController.topViewController as? AttachmentController {
                                                topContoller.minimizeIfNeeded()
                                            }  else if let topContoller = strongSelf.rootController.topViewController as? BrowserScreen {
                                                topContoller.requestMinimize(topEdgeOffset: nil, initialVelocity: nil)
                                            }

                                            if let botThreadId {
                                                strongSelf.notificationController.removeItemsWithGroupingKey(firstMessage.id.peerId)
                                                strongSelf.openBotNotificationThread(peerId: firstMessage.id.peerId, threadId: botThreadId, messageId: firstMessage.id, completion: { _ in })
                                                return false
                                            }

                                            for controller in strongSelf.rootController.viewControllers {
                                                if let controller = controller as? ChatControllerImpl, controller.chatLocation.peerId == chatLocation.peerId, (controller.chatLocation.threadId == nil || controller.chatLocation.threadId == chatLocation.threadId) {
                                                    if allowExpansion {
                                                        return true
                                                    } else {
                                                        strongSelf.notificationController.removeItemsWithGroupingKey(firstMessage.id.peerId)

                                                        let chatController = ChatControllerImpl(context: strongSelf.context, chatLocation: chatLocation.asChatLocation, mode: .overlay(strongSelf.rootController))
                                                        let presentationArguments = ChatControllerOverlayPresentationData(expandData: (nil, {}))
                                                        chatController.presentationArguments = presentationArguments
                                                        (strongSelf.rootController.viewControllers.last as? ViewController)?.present(chatController, in: .window(.root), with: presentationArguments)
                                                        return false
                                                    }
                                                }
                                            }

                                            strongSelf.notificationController.removeItemsWithGroupingKey(firstMessage.id.peerId)

                                            var processed = false
                                            for media in firstMessage.media {
                                                if let action = media as? TelegramMediaAction, case .geoProximityReached = action.action {
                                                    strongSelf.context.sharedContext.openLocationScreen(context: strongSelf.context, messageId: firstMessage.id, navigationController: strongSelf.rootController)
                                                    processed = true
                                                    break
                                                }
                                            }

                                            if !processed {
                                                strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: strongSelf.rootController, context: strongSelf.context, chatLocation: chatLocation))
                                            }

                                            return false
                                        }

                                        if let topController = strongSelf.rootController.topViewController as? ChatControllerImpl {
                                            let didPresentAlert = topController.presentVoiceMessageDiscardAlert(action: {
                                                let _ = proceedAction(false)
                                            }, discardIfVideo: true, performAction: false)
                                            if didPresentAlert {
                                                return false
                                            }
                                        }
                                        
                                        return proceedAction(true)
                                    }
                                    return false
                                }, expandAction: { expandData in
                                    if let strongSelf = self {
                                        let chatController = ChatControllerImpl(context: strongSelf.context, chatLocation: chatLocation.asChatLocation, mode: .overlay(strongSelf.rootController))
                                        chatController.presentationArguments = ChatControllerOverlayPresentationData(expandData: expandData())
                                        (strongSelf.rootController.viewControllers.last as? ViewController)?.present(chatController, in: .window(.root), with: ChatControllerOverlayPresentationData(expandData: expandData()))
                                    }
                                }))
                            }
                        })
                    }
                }
            }
        }))
        
        self.termsOfServiceUpdatesDisposable.set((context.account.stateManager.termsOfServiceUpdate
        |> deliverOnMainQueue).start(next: { [weak self] termsOfServiceUpdate in
            guard let strongSelf = self, strongSelf.currentTermsOfServiceUpdate != termsOfServiceUpdate else {
                return
            }
            
            strongSelf.currentTermsOfServiceUpdate = termsOfServiceUpdate
            if let termsOfServiceUpdate = termsOfServiceUpdate {
                let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                var acceptImpl: ((String?) -> Void)?
                var declineImpl: (() -> Void)?
                let controller = TermsOfServiceController(context: strongSelf.context, presentationData: presentationData, text: termsOfServiceUpdate.text, entities: termsOfServiceUpdate.entities, ageConfirmation: termsOfServiceUpdate.ageConfirmation, signingUp: false, accept: { proccedBot in
                    acceptImpl?(proccedBot)
                }, decline: {
                    declineImpl?()
                }, openUrl: { url in
                    if let parsedUrl = URL(string: url) {
                        UIApplication.shared.open(parsedUrl, options: [:], completionHandler: nil)
                    }
                })
                
                acceptImpl = { [weak controller] botName in
                    controller?.inProgress = true
                    guard let strongSelf = self else {
                        return
                    }
                    let _ = (strongSelf.context.engine.accountData.acceptTermsOfService(id: termsOfServiceUpdate.id)
                    |> deliverOnMainQueue).start(completed: {
                        controller?.dismiss()
                        if let strongSelf = self, let botName = botName {
                            strongSelf.termsOfServiceProceedToBotDisposable.set((strongSelf.context.engine.peers.resolvePeerByName(name: botName, referrer: nil, ageLimit: 10)
                            |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                                guard case let .result(result) = result else {
                                    return .complete()
                                }
                                return .single(result)
                            }
                            |> deliverOnMainQueue).start(next: { peer in
                                if let strongSelf = self, let peer = peer {
                                    self?.rootController.pushViewController(ChatControllerImpl(context: strongSelf.context, chatLocation: .peer(id: peer.id)))
                                }
                            }))
                        }
                    })
                }
                
                declineImpl = { [weak controller] in
                    guard let strongSelf = self else {
                        return
                    }
                    let accountId = strongSelf.context.account.id
                    let accountPeerId = strongSelf.context.account.peerId
                    let accountManager = strongSelf.context.sharedContext.accountManager
                    let _ = (strongSelf.context.engine.auth.deleteAccount(reason: "GDPR", password: nil)
                    |> deliverOnMainQueue).start(error: { _ in
                        guard let strongSelf = self else {
                            return
                        }
                        let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                        let controller = textAlertController(context: strongSelf.context, title: nil, text: presentationData.strings.Login_UnknownError, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})])
                        (strongSelf.rootController.viewControllers.last as? ViewController)?.present(controller, in: .window(.root))
                    }, completed: {
                        controller?.dismiss()
                        ArchivePasswordKeychain.clear(peerId: accountPeerId)
                        let _ = logoutFromAccount(id: accountId, accountManager: accountManager, alreadyLoggedOutRemotely: true).start()
                    })
                }
                
                (strongSelf.rootController.viewControllers.last as? ViewController)?.present(controller, in: .window(.root))
            }
        }))
        
        self.appUpdateInfoDisposable.set((context.account.stateManager.appUpdateInfo
        |> deliverOnMainQueue).start(next: { [weak self] appUpdateInfo in
            guard let strongSelf = self, strongSelf.currentAppUpdateInfo != appUpdateInfo else {
                return
            }
            
            strongSelf.currentAppUpdateInfo = appUpdateInfo
            if let appUpdateInfo = appUpdateInfo {
                let controller = updateInfoController(context: strongSelf.context, appUpdateInfo: appUpdateInfo)
                strongSelf.mainWindow.present(controller, on: .update)
            }
        }))
        
        if #available(iOS 10.0, *) {
            let permissionsPosition = ValuePromise(0, ignoreRepeated: true)
            self.permissionsDisposable.set((combineLatest(queue: .mainQueue(), requiredPermissions(context: context), permissionUISplitTest(postbox: context.account.postbox), permissionsPosition.get(), context.sharedContext.accountManager.noticeEntry(key: ApplicationSpecificNotice.permissionWarningKey(permission: .contacts)!), context.sharedContext.accountManager.noticeEntry(key: ApplicationSpecificNotice.permissionWarningKey(permission: .notifications)!), context.sharedContext.accountManager.noticeEntry(key: ApplicationSpecificNotice.permissionWarningKey(permission: .cellularData)!))
            |> deliverOnMainQueue).start(next: { [weak self] required, splitTest, position, contactsPermissionWarningNotice, notificationsPermissionWarningNotice, cellularDataPermissionWarningNotice in
                guard let strongSelf = self else {
                    return
                }
                if CommandLine.arguments.contains("--ui-test-skip-permission-prompts") {
                    strongSelf.currentPermissionsState = nil
                    return
                }
                
                let contactsTimestamp = contactsPermissionWarningNotice.value.flatMap({ ApplicationSpecificNotice.getTimestampValue($0) })
                let notificationsTimestamp = notificationsPermissionWarningNotice.value.flatMap({ ApplicationSpecificNotice.getTimestampValue($0) })
                let cellularDataTimestamp = cellularDataPermissionWarningNotice.value.flatMap({ ApplicationSpecificNotice.getTimestampValue($0) })
                if contactsTimestamp == nil, case .requestable = required.0.status {
                    ApplicationSpecificNotice.setPermissionWarning(accountManager: context.sharedContext.accountManager, permission: .contacts, value: 1)
                }
                if notificationsTimestamp == nil, case .requestable = required.1.status {
                    ApplicationSpecificNotice.setPermissionWarning(accountManager: context.sharedContext.accountManager, permission: .notifications, value: 1)
                }
                
                let config = splitTest.configuration
                var order = config.order
                if !order.contains(.cellularData) {
                    order.append(.cellularData)
                }
                if !order.contains(.siri) {
                    order.append(.siri)
                }
                var requestedPermissions: [(PermissionState, Bool)] = []
                var i: Int = 0
                for subject in order {
                    if i < position {
                        i += 1
                        continue
                    }
                    var modal = false
                    switch subject {
                        case .contacts:
                            if case .modal = config.contacts {
                                modal = true
                            }
                            if case .requestable = required.0.status, contactsTimestamp != 0 {
                                requestedPermissions.append((required.0, modal))
                            }
                        case .notifications:
                            if case .modal = config.notifications {
                                modal = true
                            }
                            if case .requestable = required.1.status, notificationsTimestamp != 0 {
                                requestedPermissions.append((required.1, modal))
                            }
                        case .cellularData:
                            if case .denied = required.2.status, cellularDataTimestamp != 0 {
                                requestedPermissions.append((required.2, true))
                            }
                        case .siri:
                            if case .requestable = required.3.status {
                                requestedPermissions.append((required.3, false))
                            }
                    }
                    i += 1
                }
                
                if let (state, modal) = requestedPermissions.first {
                    if modal {
                        var didAppear = false
                        let controller: PermissionController
                        if let currentController = strongSelf.currentPermissionsController {
                            controller = currentController
                            didAppear = true
                        } else {
                            controller = PermissionController(context: context, splitTest: splitTest)
                            strongSelf.currentPermissionsController = controller
                        }
                        
                        controller.setState(.permission(state), animated: didAppear)
                        controller.proceed = { resolved in
                            permissionsPosition.set(position + 1)
                            switch state {
                                case .contacts:
                                    ApplicationSpecificNotice.setPermissionWarning(accountManager: context.sharedContext.accountManager, permission: .contacts, value: 0)
                                case .notifications:
                                    ApplicationSpecificNotice.setPermissionWarning(accountManager: context.sharedContext.accountManager, permission: .notifications, value: 0)
                                case .cellularData:
                                    ApplicationSpecificNotice.setPermissionWarning(accountManager: context.sharedContext.accountManager, permission: .cellularData, value: 0)
                                default:
                                    break
                            }
                        }
                        
                        if !didAppear {
                            Queue.mainQueue().after(0.15, {
                                (strongSelf.rootController.viewControllers.last as? ViewController)?.present(controller, in: .window(.root), with: ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
                            })
                        }
                    } else {
                        if strongSelf.currentPermissionsState != state {
                            strongSelf.currentPermissionsState = state
                            switch state {
                                case .contacts:
                                    splitTest.addEvent(.ContactsRequest)
                                    DeviceAccess.authorizeAccess(to: .contacts, presentationData: context.sharedContext.currentPresentationData.with { $0 }, { result in
                                        if result {
                                            splitTest.addEvent(.ContactsAllowed)
                                        } else {
                                            splitTest.addEvent(.ContactsDenied)
                                        }
                                        permissionsPosition.set(position + 1)
                                        ApplicationSpecificNotice.setPermissionWarning(accountManager: context.sharedContext.accountManager, permission: .contacts, value: 0)
                                    })
                                case .notifications:
                                    splitTest.addEvent(.NotificationsRequest)
                                    DeviceAccess.authorizeAccess(to: .notifications, registerForNotifications: { result in
                                        context.sharedContext.applicationBindings.registerForNotifications(result)
                                    }, { result in
                                        if result {
                                            splitTest.addEvent(.NotificationsAllowed)
                                        } else {
                                            splitTest.addEvent(.NotificationsDenied)
                                        }
                                        permissionsPosition.set(position + 1)
                                        ApplicationSpecificNotice.setPermissionWarning(accountManager: context.sharedContext.accountManager, permission: .notifications, value: 0)
                                    })
                                case .cellularData:
                                    DeviceAccess.authorizeAccess(to: .cellularData, presentationData: context.sharedContext.currentPresentationData.with { $0 }, present: { [weak self] c, a in
                                        if let strongSelf = self {
                                            (strongSelf.rootController.viewControllers.last as? ViewController)?.present(c, in: .window(.root))
                                        }
                                    }, openSettings: {
                                        context.sharedContext.applicationBindings.openSettings()
                                    }, { result in
                                        permissionsPosition.set(position + 1)
                                        ApplicationSpecificNotice.setPermissionWarning(accountManager: context.sharedContext.accountManager, permission: .cellularData, value: 0)
                                    })
                                case .siri:
                                    DeviceAccess.authorizeAccess(to: .siri, requestSiriAuthorization: { completion in
                                        return context.sharedContext.applicationBindings.requestSiriAuthorization(completion)
                                    }, { result in
                                        permissionsPosition.set(position + 1)
                                    })
                            }
                        }
                    }
                } else {
                    if let controller = strongSelf.currentPermissionsController {
                        strongSelf.currentPermissionsController = nil
                        controller.dismiss(completion: {})
                    }
                    strongSelf.currentPermissionsState = nil
                }
            }))
        }
        
        self.displayAlertsDisposable = (context.account.stateManager.displayAlerts
        |> deliverOnMainQueue).start(next: { [weak self] alerts in
            if let strongSelf = self {
                for (text, isDropAuth) in alerts {
                    let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                    let actions: [TextAlertAction]
                    if isDropAuth {
                        actions = [TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}), TextAlertAction(type: .genericAction, title: presentationData.strings.LogoutOptions_LogOut, action: {
                            if let strongSelf = self {
                                ArchivePasswordKeychain.clear(peerId: strongSelf.context.account.peerId)
                                let _ = logoutFromAccount(id: strongSelf.context.account.id, accountManager: strongSelf.context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).start()
                            }
                        })]
                    } else {
                        actions = [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]
                    }
                    let controller = textAlertController(context: strongSelf.context, title: nil, text: text, actions: actions)
                    (strongSelf.rootController.viewControllers.last as? ViewController)?.present(controller, in: .window(.root))
                }
            }
        })
        
        self.removeNotificationsDisposable = (context.account.stateManager.appliedIncomingReadMessages
        |> deliverOnMainQueue).start(next: { [weak self] ids in
            if let strongSelf = self {
                strongSelf.context.sharedContext.applicationBindings.clearMessageNotifications(ids)
            }
        })
       
        let importableContacts = self.context.sharedContext.contactDataManager?.importable() ?? .single([:])
        let optionalImportableContacts = self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.contactsSettings))
        |> mapToSignal { preferences -> Signal<[DeviceContactNormalizedPhoneNumber: ImportableDeviceContactData], NoError> in
            let settings: ContactsSettings = preferences?.get(ContactsSettings.self) ?? .defaultSettings
            if settings.synchronizeContacts {
                return importableContacts
            } else {
                return .single([:])
            }
        }
        self.context.account.importableContacts.set(optionalImportableContacts)
        self.context.sharedContext.deviceContactPhoneNumbers.set(.single(Set()) |> then(optionalImportableContacts
        |> map { contacts in
            return Set(contacts.keys.map { cleanPhoneNumber($0.rawValue) })
        }))
        
        let previousTheme = Atomic<PresentationTheme?>(value: nil)
        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] presentationData in
            if let strongSelf = self {
                if previousTheme.swap(presentationData.theme) !== presentationData.theme {
                    strongSelf.lockedCoveringView.updateTheme(presentationData.theme)
                    strongSelf.rootController.updateTheme(NavigationControllerTheme(presentationTheme: presentationData.theme))
                }
            }
        })
        
        let showCallsTabSignal = context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.callListSettings])
        |> map { sharedData -> Bool in
            var value = CallListSettings.defaultSettings.showTab
            if let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.callListSettings]?.get(CallListSettings.self) {
                value = settings.showTab
            }
            return value
        }
        self.showCallsTabDisposable = (showCallsTabSignal |> deliverOnMainQueue).start(next: { [weak self] value in
            if let strongSelf = self {
                if strongSelf.showCallsTab != value {
                    strongSelf.showCallsTab = value
                    strongSelf.rootController.updateRootControllers(showCallsTab: value, showNewsTab: strongSelf.showNewsTab)
                }
            }
        })

        self.showNewsTabDisposable = (combineLatest(
            context.appConfiguration,
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        )
        |> map { appConfiguration, peer -> Bool in
            return isNewsFeedEnabled(appConfiguration: appConfiguration, isPremium: peer?.isPremium ?? false)
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self, self.showNewsTab != value else {
                return
            }
            self.showNewsTab = value
            self.rootController.updateRootControllers(showCallsTab: self.showCallsTab, showNewsTab: value)
        })
        
        self.rootController.setForceInCallStatusBar((self.context.sharedContext as! SharedAccountContextImpl).currentCallStatusBarNode)
        if let groupCallController = self.context.sharedContext.currentGroupCallController as? VoiceChatController {
            if let overlayController = groupCallController.currentOverlayController {
                groupCallController.parentNavigationController = self.rootController
                self.rootController.presentOverlay(controller: overlayController, inGlobal: true, blockInteraction: false)
            }
        }
    }
    
    deinit {
        let _ = AuthorizedApplicationContext.liveInstanceCount.modify { $0 - 1 }
        let rootController = self.rootController
        if Thread.isMainThread {
            rootController.tearDownForAccountSwitch()
        } else {
            DispatchQueue.main.async {
                rootController.tearDownForAccountSwitch()
            }
        }
        self.context.account.postbox.clearCaches()
        self.showNewsTabDisposable?.dispose()
        self.showCallsTabDisposable?.dispose()
        self.appUpdateInfoDisposable.dispose()
        self.applicationInForegroundDisposable?.dispose()
        self.context.account.shouldKeepOnlinePresence.set(.single(false))
        self.context.account.shouldBeServiceTaskMaster.set(.single(.never))
        self.loggedOutDisposable.dispose()
        self.inAppNotificationSettingsDisposable.dispose()
        self.notificationMessagesDisposable.dispose()
        self.termsOfServiceUpdatesDisposable.dispose()
        self.passcodeLockDisposable.dispose()
        self.passcodeStatusDisposable.dispose()
        self.displayAlertsDisposable?.dispose()
        self.removeNotificationsDisposable?.dispose()
        self.presentationDataDisposable?.dispose()
        self.enablePostboxTransactionsDiposable?.dispose()
        self.termsOfServiceProceedToBotDisposable.dispose()
        self.watchNavigateToMessageDisposable.dispose()
        self.permissionsDisposable.dispose()
        self.scheduledCallPeerDisposable.dispose()
        self.archivePresentationReceiptRecoveryDisposable.dispose()
    }

    func activateArchivePresentationReceiptRecovery() {
        guard !self.archivePresentationReceiptRecoveryActive else { return }
        self.archivePresentationReceiptRecoveryActive = true
        self.archivePresentationReceiptRecoveryDisposable.set(observePendingArchivePresentationReceipts(context: self.context, isCurrentRoot: { [weak self] in
            guard let self else { return false }
            return self.context.sharedContext.mainWindow?.viewController === self.rootController
        }))
    }

    func deactivateArchivePresentationReceiptRecovery() {
        self.archivePresentationReceiptRecoveryActive = false
        self.archivePresentationReceiptRecoveryDisposable.set(nil)
    }
    
    func openNotificationSettings() {
        self.rootController.pushViewController(notificationsAndSoundsController(context: self.context, exceptionsList: nil))
    }
    
    func startCall(peerId: EnginePeer.Id, isVideo: Bool) {
        guard let appLockContext = self.context.sharedContext.appLockContext as? AppLockContextImpl else {
            return
        }
        self.scheduledCallPeerDisposable.set((appLockContext.isCurrentlyLocked
        |> filter {
            !$0
        }
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let strongSelf = self else {
                return
            }
            // Route through AccountContextImpl.requestCall (not callManager directly) so this
            // Handoff/Siri/URL-scheme call entry point also honors confirmBeforeCall.
            strongSelf.context.requestCall(peerId: peerId, isVideo: isVideo, completion: {})
        }))
    }
    
    // Direct notification surfaces wait for the actual authorized root and
    // never turn an older queued tap into a fresh account authorization.
    private func authorizeNotificationPresentation(peerId: EnginePeer.Id, generation: UInt64, requestId: UInt64, completion: @escaping (ArchiveExternalPresentationPermit?) -> Void) {
        let _ = (combineLatest(
            self.isReady.get(),
            self.context.sharedContext.appLockContext.isPasscodeLocked,
            self.context.sharedContext.applicationBindings.applicationIsActive
        )
        |> filter { ready, passcodeLocked, active in ready && !passcodeLocked && active }
        |> take(1)
        |> timeout(30.0, queue: Queue.mainQueue(), alternate: .complete())
        |> deliverOnMainQueue).startStandalone(next: { [weak self] _ in
            Queue.mainQueue().async {
                guard let self, self.notificationPresentationRequestId.with({ $0 }) == requestId else { completion(nil); return }
                authorizeArchiveExternalNotification(context: self.context, root: self.rootController, peerId: peerId, expectedGeneration: generation, requestIsCurrent: { [weak self] in
                    return self?.notificationPresentationRequestId.with({ $0 }) == requestId
                }, present: { [weak self] controller in
                    (self?.rootController.viewControllers.last as? ViewController)?.present(controller, in: .window(.root))
                }, completion: completion)
            }
        })
    }

    private func openBotNotificationThread(peerId: EnginePeer.Id, threadId: Int64, messageId: EngineMessage.Id?, generation: UInt64, requestId: UInt64, completion: @escaping (ViewController?) -> Void) {
        guard self.notificationPresentationRequestId.with({ $0 }) == requestId,
              ArchiveLockSession.shared.authorizationGeneration(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) == generation else { return }
        if let controller = self.rootController.topViewController as? ChatControllerImpl,
           controller.chatLocation.peerId == peerId, controller.chatLocation.threadId == threadId,
           controller.subject != .scheduledMessages {
            self.authorizeNotificationPresentation(peerId: peerId, generation: generation, requestId: requestId) { [weak self, weak controller] permit in
                guard let self, let controller, let permit, permit.isCurrent(context: self.context),
                      self.rootController.topViewController === controller else { return }
                controller.hideTopicsPanel = true
                if let messageId {
                    controller.navigateToMessage(
                        messageLocation: .id(messageId, .init(timestamp: nil, quote: nil)),
                        animated: true,
                        forceInCurrentChat: true
                    )
                }
                completion(controller)
            }
            return
        }

        let location = NavigateToChatControllerParams.Location.replyThread(ChatReplyThreadMessage(
            peerId: peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false
        ))
        let subject: ChatControllerSubject? = messageId.map {
            .message(id: .id($0), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false)
        }
        let controller = ChatControllerImpl(context: self.context, chatLocation: location.asChatLocation, subject: subject)
        controller.hideTopicsPanel = true
        self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
            navigationController: self.rootController,
            chatController: controller,
            context: self.context,
            chatLocation: location,
            useExisting: false,
            completion: { completion($0) },
            chatListCompletion: { completion($0) }
        ))
    }

    func openChatWithPeerId(peerId: EnginePeer.Id, threadId: Int64?, messageId: EngineMessage.Id? = nil, notificationMessageId: EngineMessage.Id? = nil, activateInput: Bool = false, storyId: EngineStoryId?, openAppIfAny: Bool = false, alwaysKeepMessageId: Bool = false, completion: @escaping (ViewController?) -> Void = { _ in }) -> Signal<Never, NoError> {
        let requestId = self.notificationPresentationRequestId.modify { $0 &+ 1 }
        guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) else { return .complete() }
        if let storyId {
            self.authorizeNotificationPresentation(peerId: storyId.peerId, generation: generation, requestId: requestId) { [weak self] permit in
                guard let self, let permit, permit.isCurrent(context: self.context) else { return }
                let controllers = self.rootController.viewControllers.filter { !($0 is StoryContainerScreen) }
                self.rootController.setViewControllers(controllers, animated: false)
                // Popping a protected story can itself relock. The delayed
                // viewer still uses the same original epoch and target.
                guard permit.isCurrent(context: self.context) else { return }
                self.rootController.chatListController?.openStoriesFromNotification(peerId: storyId.peerId, storyId: storyId.id, authorizePresentation: { [weak self] in
                    guard let self else { return .single(false) }
                    return permit.validationSignal(context: self.context)
                })
            }
            return .complete()
        }

        var visiblePeerId: EnginePeer.Id?
        if let controller = self.rootController.topViewController as? ChatControllerImpl, controller.chatLocation.peerId == peerId, controller.chatLocation.threadId == threadId {
            visiblePeerId = peerId
        }
        guard visiblePeerId != peerId || messageId != nil || notificationMessageId != nil else {
            return .complete()
        }

        let isOutgoingMessage: Signal<Bool, NoError>
        if let messageId {
            let accountPeerId = self.context.account.peerId
            isOutgoingMessage = self.context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
            |> map { message in
                return message.map { !$0._asMessage().effectivelyIncoming(accountPeerId) } ?? false
            }
        } else {
            isOutgoingMessage = .single(false)
        }

        return combineLatest(
            queue: Queue.mainQueue(),
            self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)),
            isOutgoingMessage
        )
        |> mapToSignal { [weak self] peer, isOutgoingMessage -> Signal<Never, NoError> in
            guard let self, let peer, self.notificationPresentationRequestId.with({ $0 }) == requestId,
                  ArchiveLockSession.shared.authorizationGeneration(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) == generation else {
                return .complete()
            }

            let isThreadedBot: Bool
            if case let .user(user) = peer, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum) {
                isThreadedBot = true
            } else {
                isThreadedBot = false
            }
            if isThreadedBot, let threadId {
                self.openBotNotificationThread(peerId: peerId, threadId: threadId, messageId: notificationMessageId, generation: generation, requestId: requestId, completion: completion)
                return .complete()
            }

            let openChat = { [weak self] in
                guard let self, self.notificationPresentationRequestId.with({ $0 }) == requestId,
                      ArchiveLockSession.shared.authorizationGeneration(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) == generation else { return }
                if openAppIfAny, case let .user(user) = peer, let botInfo = user.botInfo, botInfo.flags.contains(.hasWebApp) {
                    self.authorizeNotificationPresentation(peerId: peerId, generation: generation, requestId: requestId) { [weak self] permit in
                        guard let self, let permit, permit.isCurrent(context: self.context),
                              let parentController = self.rootController.viewControllers.last as? ViewController else { return }
                        openWebAppImpl(
                            context: self.context,
                            parentController: parentController,
                            updatedPresentationData: nil,
                            botPeer: peer,
                            chatPeer: nil,
                            threadId: nil,
                            buttonText: "",
                            url: "",
                            simple: true,
                            source: .generic,
                            skipTermsOfService: true,
                            payload: nil,
                            verifyAgeCompletion: nil,
                            notificationPermit: permit
                        )
                    }
                    return
                }
                let chatLocation: NavigateToChatControllerParams.Location
                if let threadId {
                    chatLocation = .replyThread(ChatReplyThreadMessage(
                        peerId: peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false
                    ))
                } else {
                    chatLocation = .peer(peer)
                }
                self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: self.rootController, context: self.context, chatLocation: chatLocation, subject: alwaysKeepMessageId || isOutgoingMessage ? messageId.flatMap { .message(id: .id($0), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false) } : nil, activateInput: activateInput ? .text : nil, completion: { completion($0) }, chatListCompletion: { completion($0) }))
            }

            if isThreadedBot, let notificationMessageId, notificationMessageId.namespace == Namespaces.Message.Cloud {
                return self.context.engine.messages.downloadMessage(messageId: notificationMessageId)
                |> deliverOnMainQueue
                |> mapToSignal { [weak self] message -> Signal<Never, NoError> in
                    if let message, message.id == notificationMessageId, let threadId = message.threadId, threadId > 0 {
                        self?.openBotNotificationThread(peerId: peerId, threadId: threadId, messageId: notificationMessageId, generation: generation, requestId: requestId, completion: completion)
                    } else {
                        openChat()
                    }
                    return .complete()
                }
            }
            if visiblePeerId != peerId || messageId != nil {
                openChat()
            }
            return .complete()
        }
    }

    func openUrl(_ url: URL, external: Bool = false) {
        if self.rootController.rootTabController != nil {
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            self.context.sharedContext.openExternalUrl(context: self.context, urlContext: external ? .external : .generic, url: url.absoluteString, forceExternal: false, presentationData: presentationData, navigationController: self.rootController, dismissInput: { [weak self] in
                self?.rootController.view.endEditing(true)
            })
        } else {
            self.scheduledOpenExternalUrl = url
        }
    }
    
    func openRootSearch() {
        self.rootController.openChatsController(activateSearch: true)
    }
    
    func openRootCompose() {
        self.rootController.openRootCompose()
    }
    
    func openRootCamera() {
        self.rootController.openRootCamera()
    }
    
    func openAppIcon() {
        self.rootController.openAppIcon()
    }
    
    func switchAccount() {
        let _ = (activeAccountsAndPeers(context: self.context)
        |> take(1)
        |> map { primaryAndAccounts -> (AccountContext, EnginePeer, Int32)? in
            return primaryAndAccounts.1.first
        }
        |> map { accountAndPeer -> AccountContext? in
            if let (context, _, _) = accountAndPeer {
                return context
            } else {
                return nil
            }
        }
        |> deliverOnMainQueue).start(next: { [weak self] context in
            guard let strongSelf = self, let context = context else {
                return
            }
            strongSelf.context.sharedContext.switchToAccount(id: context.account.id, fromSettingsController: nil, withChatListController: nil)
        })
    }
    
    private func updateCoveringViewSnaphot(_ visible: Bool) {
        if visible {
            let scale: CGFloat = 0.5
            let unscaledSize = self.mainWindow.hostView.containerView.frame.size
            let image = generateImage(CGSize(width: floor(unscaledSize.width * scale), height: floor(unscaledSize.height * scale)), rotatedContext: { size, context in
                context.clear(CGRect(origin: CGPoint(), size: size))
                context.scaleBy(x: scale, y: scale)
                UIGraphicsPushContext(context)
                self.mainWindow.hostView.containerView.drawHierarchy(in: CGRect(origin: CGPoint(), size: unscaledSize), afterScreenUpdates: false)
                UIGraphicsPopContext()
            }).flatMap(applyScreenshotEffectToImage)
            self.lockedCoveringView.updateSnapshot(image)
        } else {
            self.lockedCoveringView.updateSnapshot(nil)
        }
    }
}
