import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext
import AlertUI
import AppBundle
import LocalizedPeerData
import ContextUI
import TelegramBaseController
import InviteLinksUI
import UndoUI
import TelegramCallsUI
import TelegramUIPreferences
import SideColumnLayout
import Postbox
import ChatListUI

public enum CallListControllerMode {
    case tab
    case navigation
}

public enum CallListEntryTag: ItemListItemTag, Equatable {
    case edit
    case showTab
    case missed

    public func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? CallListEntryTag, self == other {
            return true
        } else {
            return false
        }
    }
}

private final class DeleteAllButtonNode: ASDisplayNode {
    private let pressed: () -> Void
    
    let contentNode: ContextExtractedContentContainingNode
    private let buttonNode: HighlightableButtonNode
    private let titleNode: ImmediateTextNode
    
    init(presentationData: PresentationData, pressed: @escaping () -> Void) {
        self.pressed = pressed
        
        self.contentNode = ContextExtractedContentContainingNode()
        self.buttonNode = HighlightableButtonNode()
        self.titleNode = ImmediateTextNode()
        
        super.init()
        
        self.addSubnode(self.contentNode)
        self.buttonNode.addSubnode(self.titleNode)
        self.contentNode.contentNode.addSubnode(self.buttonNode)
        
        self.titleNode.attributedText = NSAttributedString(string: presentationData.strings.CallList_DeleteAll, font: Font.medium(17.0), textColor: presentationData.theme.chat.inputPanel.panelControlColor)
        
        //self.buttonNode.addTarget(self, action: #selector(self.buttonPressed), forControlEvents: .touchUpInside)
    }
    
    @objc private func buttonPressed() {
        self.pressed()
    }
    
    override public func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        let titleSize = self.titleNode.updateLayout(constrainedSize)
        let size = CGSize(width: 10.0 * 2.0 + titleSize.width, height: 44.0)
        self.titleNode.frame = CGRect(origin: CGPoint(x: 10.0, y: floorToScreenPixels((size.height - titleSize.height) * 0.5)), size: titleSize)
        self.buttonNode.frame = CGRect(origin: CGPoint(), size: size)
        return size
    }
    
    override public func layout() {
        super.layout()
        
        let size = self.bounds.size
        self.contentNode.frame = CGRect(origin: CGPoint(), size: size)
        self.contentNode.contentRect = CGRect(origin: CGPoint(), size: size)
    }
}



public final class CallListController: TelegramBaseController {
    private var controllerNode: CallListControllerNode {
        return self.displayNode as! CallListControllerNode
    }
    
    private let _ready = Promise<Bool>(false)
    override public var ready: Promise<Bool> {
        return self._ready
    }
    
    private let context: AccountContext
    private let mode: CallListControllerMode
    private let focusOnItemTag: CallListEntryTag?
    
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    
    private let peerViewDisposable = MetaDisposable()
    
    private let segmentedTitleView: ItemListControllerSegmentedTitleView
    
    private var isEmpty: Bool?
    private var editingMode: Bool = false
    /// iPhone Duo: the tab's side strip region, and whether the new-call button sits there instead of the bar.
    private var currentSideColumn: SideColumnRegion?
    private var callButtonInSideColumn: Bool = false
    
    private let createActionDisposable = MetaDisposable()
    private let clearDisposable = MetaDisposable()
    private var createConferenceCallDisposable: Disposable?
    private var createConferenceCallRequestId: UUID?
    
    public init(
        context: AccountContext,
        mode: CallListControllerMode,
        focusOnItemTag: CallListEntryTag? = nil
    ) {
        self.context = context
        self.mode = mode
        self.focusOnItemTag = focusOnItemTag
        
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        
        self.segmentedTitleView = ItemListControllerSegmentedTitleView(theme: self.presentationData.theme, segments: [self.presentationData.strings.Calls_All, self.presentationData.strings.Calls_Missed], selectedIndex: 0, listsFontSizeBase: self.presentationData.listsFontSize.baseDisplaySize)
        
        super.init(context: context, navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData, hideBackground: true, hideBadge: false))
        
        self.tabBarItemContextActionType = .always
        
        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        
        if case .tab = self.mode {
            self.navigationItem.rightBarButtonItem = self.tabCallBarButtonItem()
            
            let icon: UIImage?
            if useSpecialTabBarIcons() {
                icon = UIImage(bundleImageName: "Chat List/Tabs/Holiday/IconCalls")
            } else {
                icon = UIImage(bundleImageName: "Chat List/Tabs/IconCalls")
            }
            self.tabBarItem.title = self.presentationData.strings.Calls_TabTitle
            self.tabBarItem.image = icon
            self.tabBarItem.selectedImage = icon
            if !self.presentationData.reduceMotion {
                self.tabBarItem.animationName = "TabCalls"
            }
        }
        
        self.segmentedTitleView.indexUpdated = { [weak self] index in
            if let strongSelf = self {
                strongSelf.segmentedTitleView.index = index
                strongSelf.controllerNode.updateType(index == 0 ? .all : .missed)
            }
        }
        
        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).startStrict(next: { [weak self] presentationData in
            if let strongSelf = self {
                let previousTheme = strongSelf.presentationData.theme
                let previousStrings = strongSelf.presentationData.strings
                let previousFontSize = strongSelf.presentationData.listsFontSize
                let previousReduceMotion = strongSelf.presentationData.reduceMotion
                
                strongSelf.presentationData = presentationData
                
                if previousTheme !== presentationData.theme || previousStrings !== presentationData.strings || previousFontSize != presentationData.listsFontSize || previousReduceMotion != presentationData.reduceMotion {
                    strongSelf.updateThemeAndStrings()
                }
            }
        }).strict()
        
        self.scrollToTop = { [weak self] in
            self?.controllerNode.scrollToLatest()
        }
        
        self.navigationItem.titleView = self.segmentedTitleView
        if case .navigation = self.mode {
            self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)
        }
    }
    
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        let remaining = self.archiveCallDestinations
        Queue.mainQueue().async {
            for (reference, _) in remaining { if let destination = reference.value { Self.retireCallDestination(destination) } }
        }
        self.createActionDisposable.dispose()
        self.presentationDataDisposable?.dispose()
        self.peerViewDisposable.dispose()
        self.clearDisposable.dispose()
        self.createConferenceCallDisposable?.dispose()
    }
    
    private func updateThemeAndStrings() {
        let index = self.segmentedTitleView.index
        self.segmentedTitleView.segments = [self.presentationData.strings.Calls_All, self.presentationData.strings.Calls_Missed]
        self.segmentedTitleView.theme = self.presentationData.theme
        self.segmentedTitleView.listsFontSizeBase = self.presentationData.listsFontSize.baseDisplaySize
        self.segmentedTitleView.index = index
            
        self.tabBarItem.title = self.presentationData.strings.Calls_TabTitle
        if !self.presentationData.reduceMotion {
            self.tabBarItem.animationName = "TabCalls"
        } else {
            self.tabBarItem.animationName = nil
        }
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)
        switch self.mode {
            case .tab:
                if let isEmpty = self.isEmpty, isEmpty {
                } else {
                    if self.editingMode {
                        self.navigationItem.leftBarButtonItem = self.editingDoneBarButtonItem()
                    } else {
                        self.navigationItem.leftBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Edit, style: .plain, target: self, action: #selector(self.editPressed))
                    }
                }
                
                self.navigationItem.rightBarButtonItem = self.tabCallBarButtonItem()
            case .navigation:
                if self.editingMode {
                    self.navigationItem.rightBarButtonItem = self.editingDoneBarButtonItem()
                } else {
                    self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Edit, style: .plain, target: self, action: #selector(self.editPressed))
                }
        }
        
        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: self.presentationData, hideBackground: true, hideBadge: false), transition: .immediate)
        
        if self.isNodeLoaded {
            self.controllerNode.updateThemeAndStrings(presentationData: self.presentationData)
        }
    }

    private func createGroupCall(peerIds: [EnginePeer.Id], isVideo: Bool, admission: CallHistoryRouteAdmission? = nil, completion: (() -> Void)? = nil) {
        self.view.window?.endEditing(true)
        
        guard !self.presentAccountFrozenInfoIfNeeded() else {
            return
        }
        if self.createConferenceCallDisposable != nil {
            return
        }
        
        guard let manager = self.context.sharedContext.callManager else { return }
        let stillConsented = manager.replacementConsent(context: self.context, historyAdmission: admission?.isCurrent)
        manager.performWithReadyCallPolicy(context: self.context) { [weak self] manager in
            guard let self, admission?.isCurrent() != false, stillConsented(), self.createConferenceCallDisposable == nil,
                  let claimed = manager.claimConferenceCreation(context: self.context, stillConsented: stillConsented, historyAdmission: admission?.isCurrent) else { return }
            self.createAuthorizedGroupCall(peerIds: peerIds, isVideo: isVideo, stillConsented: claimed, admission: admission, completion: completion)
        }
    }

    private func createAuthorizedGroupCall(peerIds: [EnginePeer.Id], isVideo: Bool, stillConsented: @escaping () -> Bool, admission: CallHistoryRouteAdmission?, completion: (() -> Void)?) {
        guard stillConsented(), self.createConferenceCallDisposable == nil else { return }
        let requestId = UUID()
        var cancelImpl: (() -> Void)?
        var signal = self.context.engine.calls.createConferenceCall()
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        let progressSignal = Signal<Never, NoError> { [weak self] subscriber in
            let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
                cancelImpl?()
            }))
            self?.present(controller, in: .window(.root), with: ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
            return ActionDisposable { [weak controller] in
                Queue.mainQueue().async() {
                    controller?.dismiss()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.3, queue: Queue.mainQueue())
        let progressDisposable = progressSignal.start()
        
        signal = signal
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        cancelImpl = { [weak self] in
            guard let self, self.createConferenceCallRequestId == requestId else { return }
            self.createConferenceCallRequestId = nil
            self.createConferenceCallDisposable?.dispose()
            self.createConferenceCallDisposable = nil
        }
        
        guard stillConsented() else { progressDisposable.dispose(); return }
        let operation = MetaDisposable()
        self.createConferenceCallRequestId = requestId
        self.createConferenceCallDisposable = operation
        operation.set((signal
        |> deliverOnMainQueue).startStrict(next: { [weak self] call in
            guard let self, self.createConferenceCallRequestId == requestId else { return }
            self.createConferenceCallRequestId = nil
            self.createConferenceCallDisposable?.dispose()
            self.createConferenceCallDisposable = nil
            guard stillConsented() else { return }
            
            let openCall: () -> Void = { [weak self] in
                guard let self else {
                    return
                }
                self.context.sharedContext.callManager?.performWithReadyCallPolicy(context: self.context) { [weak self] manager in
                    guard let self else { return }
                    guard stillConsented() else { return }
                    let _ = manager.joinConferenceCall(
                        accountContext: self.context,
                        initialCall: EngineGroupCallDescription(
                            id: call.callInfo.id,
                            accessHash: call.callInfo.accessHash,
                            title: call.callInfo.title,
                            scheduleTimestamp: nil,
                            subscribedToScheduled: false,
                            isStream: false
                        ),
                        reference: .id(id: call.callInfo.id, accessHash: call.callInfo.accessHash),
                        beginWithVideo: isVideo,
                        invitePeerIds: peerIds,
                        endCurrentIfAny: true,
                        unmuteByDefault: true,
                        historyAdmission: admission?.isCurrent,
                        historyRevocation: admission?.revocation,
                        onAdmitted: { [weak self] in
                            guard self != nil else { return }
                            completion?()
                        }
                    )
                }
            }
            
            if !peerIds.isEmpty {
                openCall()
            } else {
                let controller = InviteLinkInviteController(
                    context: self.context,
                    updatedPresentationData: nil,
                    mode: .groupCall(InviteLinkInviteController.Mode.GroupCall(callId: call.callInfo.id, accessHash: call.callInfo.accessHash, isRecentlyCreated: true, canRevoke: true)),
                    initialInvite: .link(link: call.link, title: nil, isPermanent: true, requestApproval: false, isRevoked: false, adminId: self.context.account.peerId, date: 0, startDate: nil, expireDate: nil, usageLimit: nil, count: nil, requestedCount: nil, pricing: nil),
                    parentNavigationController: self.navigationController as? NavigationController,
                    completed: { [weak self] result in
                        guard let self else {
                            return
                        }
                        if let result {
                            switch result {
                            case .linkCopied:
                                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                                self.present(UndoOverlayController(presentationData: presentationData, content: .universal(animation: "anim_linkcopied", scale: 0.08, colors: ["info1.info1.stroke": UIColor.clear, "info2.info2.Fill": UIColor.clear], title: nil, text: presentationData.strings.CallList_ToastCallLinkCopied_Text, customUndoText: presentationData.strings.CallList_ToastCallLinkCopied_Action, timeout: nil), elevatedLayout: false, animateInAsReplacement: false, action: { action in
                                    if case .undo = action {
                                        openCall()
                                    }
                                    return false
                                }), in: .window(.root))
                            case .openCall:
                                openCall()
                            }
                        }
                    }
                )
                self.present(controller, in: .window(.root), with: nil)
            }
        }, error: { [weak self] _ in
            guard let self, self.createConferenceCallRequestId == requestId else { return }
            self.createConferenceCallRequestId = nil
            self.createConferenceCallDisposable?.dispose()
            self.createConferenceCallDisposable = nil
        }, completed: { [weak self] in
            guard let self, self.createConferenceCallRequestId == requestId else { return }
            self.createConferenceCallRequestId = nil
            self.createConferenceCallDisposable?.dispose()
            self.createConferenceCallDisposable = nil
        }))
    }
    
    override public func loadDisplayNode() {
        self.displayNode = CallListControllerNode(controller: self, context: self.context, mode: self.mode, presentationData: self.presentationData, call: { [weak self] message, stillAllowed in
            guard let self, stillAllowed() else {
                return
            }
            
            for media in message.media {
                if let action = media as? TelegramMediaAction {
                    if case let .phoneCall(_, _, _, isVideo) = action.action {
                        self.call(message.id.peerId, isVideo: isVideo, admission: self.historyAdmission(stillAllowed))
                    } else if case .conferenceCall = action.action {
                        self.openGroupCall(message: message, stillAllowed: stillAllowed)
                    }
                }
            }
        }, joinGroupCall: { [weak self] peerId, activeCall, stillAllowed in
            if let self, stillAllowed() {
                guard !self.presentAccountFrozenInfoIfNeeded() else {
                    return
                }
                self.joinGroupCall(peerId: peerId, invite: nil, activeCall: activeCall, historyAdmission: self.historyAdmission(stillAllowed))
            }
        }, openInfo: { [weak self] peerId, messages, stillAllowed in
            if let strongSelf = self, stillAllowed() {
                let admission = strongSelf.historyAdmission(stillAllowed)
                let _ = (strongSelf.context.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                )
                |> deliverOnMainQueue).startStandalone(next: { peer in
                    if let strongSelf = self, let peer = peer, stillAllowed() {
                        ensureArchivedPeerAccessible(context: strongSelf.context, peerId: peerId, present: { [weak strongSelf] controller in
                            guard admission.mount(controller) else { return }
                            strongSelf?.present(controller, in: .window(.root))
                        }, completion: { [weak strongSelf] result in
                            guard let strongSelf, stillAllowed() else {
                                return
                            }
                            switch result {
                            case .cancelled:
                                return
                            case .unlocked, .notProtected:
                                break
                            }
                            Task { @MainActor in
                                guard stillAllowed() else { return }
                                strongSelf.context.sharedContext.pushPeerInfoController(context: strongSelf.context, updatedPresentationData: nil, peer: peer, mode: .calls(messages: messages), avatarInitiallyExpanded: false, fromChat: false, source: strongSelf) { controller in
                                    guard admission.mount(controller) else { return }
                                    (strongSelf.navigationController as? NavigationController)?.pushViewController(controller)
                                }
                            }
                        })
                    }
                })
            }
        }, emptyStateUpdated: { [weak self] empty in
            if let strongSelf = self {
                if empty != strongSelf.isEmpty {
                    strongSelf.isEmpty = empty
                    
                    if empty {
                        switch strongSelf.mode {
                            case .tab:
                            strongSelf.navigationItem.setLeftBarButton(nil, animated: strongSelf.controllerNode.didSetReady)
                                strongSelf.navigationItem.setRightBarButton(nil, animated: strongSelf.controllerNode.didSetReady)
                            case .navigation:
                                strongSelf.navigationItem.setRightBarButton(nil, animated: strongSelf.controllerNode.didSetReady)
                        }
                    } else {
                        var pressedImpl: (() -> Void)?
                        let buttonNode = DeleteAllButtonNode(presentationData: strongSelf.presentationData, pressed: {
                            pressedImpl?()
                        })
                        pressedImpl = { [weak self, weak buttonNode] in
                            guard let strongSelf = self, let buttonNode = buttonNode else {
                                return
                            }
                            strongSelf.deleteAllPressed(buttonNode: buttonNode)
                        }
                        
                        switch strongSelf.mode {
                            case .tab:
                                if strongSelf.editingMode {
                                    strongSelf.navigationItem.setLeftBarButton(strongSelf.editingDoneBarButtonItem(), animated: strongSelf.controllerNode.didSetReady)
                                    strongSelf.navigationItem.setRightBarButton(strongSelf.deleteAllBarButtonItem(buttonNode), animated: strongSelf.controllerNode.didSetReady)
                                    strongSelf.navigationItem.rightBarButtonItem?.setCustomAction({
                                        pressedImpl?()
                                    })
                                } else {
                                    strongSelf.navigationItem.setLeftBarButton(UIBarButtonItem(title: strongSelf.presentationData.strings.Common_Edit, style: .plain, target: strongSelf, action: #selector(strongSelf.editPressed)), animated: strongSelf.controllerNode.didSetReady)
                                    strongSelf.navigationItem.setRightBarButton(strongSelf.tabCallBarButtonItem(), animated: strongSelf.controllerNode.didSetReady)
                                }
                            case .navigation:
                                if strongSelf.editingMode {
                                    strongSelf.navigationItem.setLeftBarButton(strongSelf.deleteAllBarButtonItem(buttonNode), animated: strongSelf.controllerNode.didSetReady)
                                    strongSelf.navigationItem.leftBarButtonItem?.setCustomAction({
                                        pressedImpl?()
                                    })
                                    strongSelf.navigationItem.setRightBarButton(strongSelf.editingDoneBarButtonItem(), animated: strongSelf.controllerNode.didSetReady)
                                } else {
                                    strongSelf.navigationItem.setRightBarButton(UIBarButtonItem(title: strongSelf.presentationData.strings.Common_Edit, style: .plain, target: strongSelf, action: #selector(strongSelf.editPressed)), animated: strongSelf.controllerNode.didSetReady)
                                }
                        }
                    }
                }
            }
        }, openNewCall: { [weak self] in
            if let strongSelf = self {
                strongSelf.callPressed()
            }
        }, focusOnItemTag: self.focusOnItemTag)
        
        if case .navigation = self.mode {
            self.controllerNode.navigationBar = self.navigationBar
        }
        
        self.controllerNode.startNewCall = { [weak self] in
            self?.beginCallImpl()
        }
        self._ready.set(self.controllerNode.ready)
        self.displayNodeDidLoad()
        
        switch self.focusOnItemTag {
        case .edit:
            self.editPressed()
        case .missed:
            Queue.mainQueue().after(0.1) {
                self.segmentedTitleView.index = 1
                self.controllerNode.updateType(.missed)
            }
        default:
            break
        }
    }
    
    override public var navigationEdgeEffectExtension: CGFloat {
        return self.controllerNode.navigationEdgeEffectExtension
    }
    
    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        
        let navigationLayout = self.navigationLayout(layout: layout)
        self.controllerNode.containerLayoutUpdated(layout, navigationBarHeight: navigationLayout.navigationFrame.maxY, transition: transition)
        
        // iPhone Duo: the tab's new-call button goes into the side strip, above the vertical tab bar.
        var sideColumn: SideColumnRegion?
        if case .tab = self.mode {
            sideColumn = sideColumnRegion(layout: layout, minY: (layout.statusBarHeight ?? 0.0) + 8.0, reservedBelow: (self.parent as? TabBarController)?.verticalTabBarFrame(for: layout))
        }
        self.currentSideColumn = sideColumn
        let callButtonInSideColumn = sideColumn != nil
        if self.callButtonInSideColumn != callButtonInSideColumn {
            self.callButtonInSideColumn = callButtonInSideColumn
            if case .tab = self.mode, !self.editingMode {
                self.navigationItem.setRightBarButton(self.tabCallBarButtonItem(), animated: false)
            }
        }
        self.controllerNode.updateSideColumn(region: sideColumn, isHidden: self.editingMode, transition: transition)
    }
    
    /// The tab's new-call button for the navigation bar: a template image, so the glass bar draws it in its
    /// primary button colour like its other buttons; nil while the button is in iPhone Duo's side strip.
    private func tabCallBarButtonItem() -> UIBarButtonItem? {
        if self.callButtonInSideColumn {
            return nil
        }
        let item = UIBarButtonItem(image: PresentationResourcesRootController.navigationCallIcon(self.presentationData.theme)?.withRenderingMode(.alwaysTemplate), style: .plain, target: self, action: #selector(self.callPressed))
        item.accessibilityLabel = self.presentationData.strings.CallList_NewCall
        return item
    }
    
    @objc func callPressed() {
        self.beginCallImpl()
    }
    
    @objc private func deleteAllPressed(buttonNode: DeleteAllButtonNode) {
        guard let stillAllowed = self.controllerNode.archiveUnrestrictedValidation(), let source = self.controllerNode.archiveUnrestrictedSourceValidation() else { return }
        var items: [ContextMenuItem] = []
        
        let beginClear: (Bool) -> Void = { [weak self] forEveryone in
            guard let strongSelf = self, stillAllowed() else {
                return
            }
            
            let account = strongSelf.context.account
            var signal = strongSelf.context.engine.messages.clearCallHistory(forEveryone: forEveryone, sourceAdmission: source, transactionAdmission: { transaction in
                archiveCandidateAllowsCallEffect(transaction: transaction, accountId: account.id.int64, accountPeerId: account.peerId, recipients: nil)
            })
            
            var cancelImpl: (() -> Void)?
            let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
            let progressSignal = Signal<Never, NoError> { subscriber in
                let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
                    cancelImpl?()
                }))
                strongSelf.present(controller, in: .window(.root), with: ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
                return ActionDisposable { [weak controller] in
                    Queue.mainQueue().async() {
                        controller?.dismiss()
                    }
                }
            }
            |> runOn(Queue.mainQueue())
            |> delay(0.15, queue: Queue.mainQueue())
            let progressDisposable = progressSignal.start()
            
            signal = signal
            |> afterDisposed {
                Queue.mainQueue().async {
                    progressDisposable.dispose()
                }
            }
            cancelImpl = {
                self?.clearDisposable.set(nil)
            }
            strongSelf.clearDisposable.set((signal
            |> deliverOnMainQueue).startStrict(completed: {
            }))
        }
        
        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.CallList_DeleteAllForMe, textColor: .destructive, icon: { _ in
            return nil
        }, action: { _, f in
            f(.default)
            beginClear(false)
        })))
        
        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.CallList_DeleteAllForEveryone, textColor: .destructive, icon: { _ in
            return nil
        }, action: { _, f in
            f(.default)
            beginClear(true)
        })))
        
        final class ReferenceContentSourceImpl: ContextReferenceContentSource {
            private let sourceView: UIView
            
            init(sourceView: UIView) {
                self.sourceView = sourceView
            }
            
            func transitionInfo() -> ContextControllerReferenceViewInfo? {
                return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
            }
        }
    
        let sourceView = self.navigationBar?.navigationButtonContextContainer(sourceView: buttonNode.view) ?? buttonNode.view
        let contextController = makeContextController(presentationData: self.presentationData, source: .reference(ReferenceContentSourceImpl(sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
        self.presentInGlobalOverlay(contextController)
    }
    
    private func beginCallImpl() {
        guard !self.presentAccountFrozenInfoIfNeeded() else {
            return
        }

        var dismissSelectionController: (() -> Void)?
        
        let options = [ContactListAdditionalOption(title: self.presentationData.strings.CallList_NewCallLink, icon: .generic(PresentationResourcesItemList.linkIcon(presentationData.theme)!), action: { [weak self] in
            guard let self else {
                return
            }
            dismissSelectionController?()
            self.createGroupCall(peerIds: [], isVideo: false)
        }, clearHighlightAutomatically: true)]

        let controller = self.context.sharedContext.makeContactMultiselectionController(ContactMultiselectionControllerParams(
            context: self.context,
            title: self.presentationData.strings.Calls_NewCall,
            mode: .groupCreation(isCall: true),
            options: .single(options),
            filters: [.excludeSelf],
            onlyWriteable: true,
            isGroupInvitation: false,
            isPeerEnabled: nil,
            attemptDisabledItemSelection: nil,
            alwaysEnabled: false,
            limit: nil,
            reachedLimit: nil,
            openProfile: nil,
            sendMessage: nil
        ))
        controller.navigationPresentation = .modal
        if let navigationController = self.context.sharedContext.mainWindow?.viewController as? NavigationController {
            navigationController.pushViewController(controller)
        }
        
        dismissSelectionController = { [weak controller] in
            controller?.dismiss()
        }

        let _ = (controller.result
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak controller, weak self] result in
            guard let self else {
                controller?.dismiss()
                return
            }
            guard case let .result(rawPeerIds, _) = result else {
                controller?.dismiss()
                return
            }
            let peerIds = rawPeerIds.compactMap { id -> EnginePeer.Id? in
                if case let .peer(id) = id {
                    return id
                }
                return nil
            }
            if peerIds.isEmpty {
                controller?.dismiss()
                return
            }
            
            let isVideo = controller?.isCallVideoOptionSelected ?? false

            guard peerIds.count == rawPeerIds.count, let provider = controller as? CallHistoryPickerSnapshot,
                  let selection = provider.callHistorySelectionValidation() else { controller?.dismiss(); return }
            let origin = self.historyAdmission({ true }, pickerOrigin: true)
            origin.confirmRecipients(context: self.context, ids: peerIds, pickerIsCurrent: selection) { [weak self, weak controller] admitted in
                guard let self, let admitted, admitted.isCurrent() else { controller?.dismiss(); return }
                if peerIds.count == 1 {
                    controller?.dismiss()
                    self.call(peerIds[0], isVideo: isVideo, admission: admitted, began: { [weak self] in
                        if let strongSelf = self {
                            let _ = (strongSelf.context.sharedContext.hasOngoingCall.get()
                            |> filter { $0 }
                            |> timeout(1.0, queue: Queue.mainQueue(), alternate: .single(true))
                            |> delay(0.5, queue: Queue.mainQueue())
                            |> take(1)
                            |> deliverOnMainQueue).startStandalone(next: { [weak self] _ in
                                if let _ = self, let controller = controller, let navigationController = controller.navigationController as? NavigationController {
                                    if navigationController.viewControllers.last === controller {
                                        let _ = navigationController.popViewController(animated: true)
                                    }
                                }
                            })
                        }
                    })
                } else {
                    self.createGroupCall(peerIds: peerIds, isVideo: isVideo, admission: admitted, completion: {
                        controller?.dismiss()
                    })
                }
            }
        })
    }
    
    private func presentAccountFrozenInfoIfNeeded(delay: Bool = false) -> Bool {
        if self.context.isFrozen {
            let present = {
                self.push(self.context.sharedContext.makeAccountFreezeInfoScreen(context: self.context))
            }
            if delay {
                Queue.mainQueue().after(0.3) {
                    present()
                }
            } else {
                present()
            }
            return true
        }
        return false
    }
    
    private let archiveCallScopeChanges = ValuePipe<Void>()
    private var archiveCallDestinations: [(Weak<ViewController>, () -> Bool)] = []
    private func historyAdmission(_ validate: @escaping () -> Bool, pickerOrigin: Bool = false) -> CallHistoryRouteAdmission {
        // A new-call picker has no history row; its independently confirmed recipients
        // acquire a fresh source gate before any use. A history row may never use that path.
        let source: () -> Bool = pickerOrigin ? { true } : (self.controllerNode.archiveRenderedSourceValidation() ?? { false })
        let changes = self.archiveCallScopeChanges
        return CallHistoryRouteAdmission(isCurrent: validate, sourceIsCurrent: source, changes: changes.signal(), register: { [weak self] controller, current in
            guard let self else { return }
            self.archiveCallDestinations.removeAll { $0.0.value == nil }
            self.archiveCallDestinations.append((Weak(controller), current))
        }, refresh: { [weak self] in
            if let self { self.retireInvalidCallDestinations() } else { changes.putNext(()) }
        })
    }
    func retireInvalidCallDestinations() {
        self.archiveCallScopeChanges.putNext(())
        let previous = self.archiveCallDestinations
        self.archiveCallDestinations.removeAll()
        for (reference, current) in previous {
            guard let controller = reference.value else { continue }
            if current() { self.archiveCallDestinations.append((reference, current)); continue }
            Self.retireCallDestination(controller)
        }
    }
    private static func retireCallDestination(_ controller: ViewController) {
        controller.displayNode.isHidden = true
        controller.displayNode.isUserInteractionEnabled = false
        controller.displayNode.accessibilityElementsHidden = true
        controller.view.isHidden = true
        controller.view.accessibilityElementsHidden = true
        if let navigation = controller.navigationController as? NavigationController, navigation.viewControllers.contains(where: { $0 === controller }) {
            navigation.filterController(controller, animated: false)
        } else {
            controller.dismiss(animated: false)
        }
    }

    private var archiveBulkAvailable = false
    private weak var archiveBulkItem: UIBarButtonItem?
    private weak var archiveBulkNode: DeleteAllButtonNode?
    func setArchiveBulkAvailable(_ value: Bool) {
        self.retireInvalidCallDestinations()
        self.archiveBulkAvailable = value
        self.archiveBulkItem?.isEnabled = value
        self.archiveBulkNode?.isUserInteractionEnabled = value
        self.archiveBulkNode?.accessibilityElementsHidden = !value
        self.archiveBulkNode?.alpha = value ? 1.0 : 0.4
    }

    /// The "Delete All" node is hosted as is; the item carries its text for VoiceOver.
    private func deleteAllBarButtonItem(_ buttonNode: DeleteAllButtonNode) -> UIBarButtonItem? {
        let item = UIBarButtonItem(customDisplayNode: buttonNode)
        item?.accessibilityLabel = self.presentationData.strings.CallList_DeleteAll
        self.archiveBulkItem = item
        self.archiveBulkNode = buttonNode
        self.setArchiveBulkAvailable(self.archiveBulkAvailable)
        return item
    }
    
    /// The Done of the Edit/Done toggle: the accent checkmark, kept in the bar's row where Edit is (on iPhone Duo it would
    /// otherwise move into the side column).
    private func editingDoneBarButtonItem() -> UIBarButtonItem {
        let item = UIBarButtonItem(title: "___done", style: .done, target: self, action: #selector(self.donePressed))
        item.staysInRow = true
        return item
    }

    @objc func editPressed() {
        self.editingMode = true
        
        var pressedImpl: (() -> Void)?
        let buttonNode = DeleteAllButtonNode(presentationData: self.presentationData, pressed: {
            pressedImpl?()
        })
        pressedImpl = { [weak self, weak buttonNode] in
            guard let strongSelf = self, let buttonNode = buttonNode else {
                return
            }
            strongSelf.deleteAllPressed(buttonNode: buttonNode)
        }
        
        switch self.mode {
            case .tab:
                self.navigationItem.setLeftBarButton(self.editingDoneBarButtonItem(), animated: true)
               
                self.navigationItem.setRightBarButton(self.deleteAllBarButtonItem(buttonNode), animated: true)
                self.navigationItem.rightBarButtonItem?.setCustomAction({
                    pressedImpl?()
                })
            case .navigation:
                self.navigationItem.setLeftBarButton(self.deleteAllBarButtonItem(buttonNode), animated: true)
                self.navigationItem.leftBarButtonItem?.setCustomAction({
                    pressedImpl?()
                })
            
                self.navigationItem.setRightBarButton(self.editingDoneBarButtonItem(), animated: true)
        }
        
        self.controllerNode.updateState { state in
            return state.withUpdatedEditing(true)
        }
        self.controllerNode.updateSideColumn(region: self.currentSideColumn, isHidden: true, transition: .animated(duration: 0.3, curve: .easeInOut))
    }
    
    @objc func donePressed() {
        self.editingMode = false
        switch self.mode {
            case .tab:
                self.navigationItem.setLeftBarButton(UIBarButtonItem(title: self.presentationData.strings.Common_Edit, style: .plain, target: self, action: #selector(self.editPressed)), animated: true)
                self.navigationItem.setRightBarButton(self.tabCallBarButtonItem(), animated: true)
            case .navigation:
                self.navigationItem.setLeftBarButton(nil, animated: true)
                self.navigationItem.setRightBarButton(UIBarButtonItem(title: self.presentationData.strings.Common_Edit, style: .plain, target: self, action: #selector(self.editPressed)), animated: true)
        }
        
        self.controllerNode.updateState { state in
            return state.withUpdatedEditing(false).withUpdatedMessageIdWithRevealedOptions(nil)
        }
        self.controllerNode.updateSideColumn(region: self.currentSideColumn, isHidden: false, transition: .animated(duration: 0.3, curve: .easeInOut))
    }
    
    private func call(_ peerId: EnginePeer.Id, isVideo: Bool, admission: CallHistoryRouteAdmission? = nil, began: (() -> Void)? = nil) {
        guard !self.presentAccountFrozenInfoIfNeeded() else {
            return
        }
        self.peerViewDisposable.set((self.context.account.viewTracker.peerView(peerId)
        |> take(1)
        |> deliverOnMainQueue).startStrict(next: { [weak self] view in
            if let strongSelf = self {
                guard admission?.isCurrent() != false, let peer = peerViewMainPeer(view) else {
                    return
                }
                
                if let cachedUserData = view.cachedData as? CachedUserData, cachedUserData.callsPrivate {
                    let controller = strongSelf.context.sharedContext.makeSendInviteLinkScreen(context: strongSelf.context, subject: .groupCall(.create), peers: [TelegramForbiddenInvitePeer(
                        peer: EnginePeer(peer),
                        canInviteWithPremium: false,
                        premiumRequiredToContact: false
                    )], theme: strongSelf.presentationData.theme)
                    guard admission?.mountInvite(controller) != false else { return }
                    strongSelf.push(controller)
                    return
                }
                
                strongSelf.context.requestCall(peerId: peerId, isVideo: isVideo, historyAdmission: admission, completion: {
                    began?()
                })
            }
        }))
    }
    
    private func openGroupCall(message: EngineMessage, stillAllowed: @escaping () -> Bool) {
        guard stillAllowed() else { return }
        var action: TelegramMediaAction?
        for media in message.media {
            if let media = media as? TelegramMediaAction {
                action = media
                break
            }
        }
        guard case let .conferenceCall(conferenceCall) = action?.action else {
            return
        }
        
        if let currentGroupCallController = self.context.sharedContext as? VoiceChatController, case let .group(groupCall) = currentGroupCallController.call, let currentCallId = groupCall.callId, currentCallId == conferenceCall.callId {
            self.context.sharedContext.navigateToCurrentCall()
            return
        }
        
        let signal = self.context.engine.peers.joinCallInvitationInformation(messageId: message.id)
        let _ = (signal
        |> deliverOnMainQueue).startStandalone(next: { [weak self] resolvedCallLink in
            guard let self, stillAllowed() else {
                return
            }
            
            let _ = (self.context.engine.calls.getGroupCallPersistentSettings(callId: resolvedCallLink.id)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] value in
                guard let self, stillAllowed() else {
                    return
                }
                
                let value: PresentationGroupCallPersistentSettings = value?.get(PresentationGroupCallPersistentSettings.self) ?? PresentationGroupCallPersistentSettings.default
                
                self.context.joinConferenceCall(call: resolvedCallLink, isVideo: conferenceCall.flags.contains(.isVideo), unmuteByDefault: value.isMicrophoneEnabledByDefault, historyAdmission: self.historyAdmission(stillAllowed))
            })
        }, error: { [weak self] error in
            guard let self, stillAllowed() else {
                return
            }
            switch error {
            case .doesNotExist:
                self.context.sharedContext.openCreateGroupCallUI(context: self.context, peerIds: conferenceCall.otherParticipants, parentController: self, historyAdmission: self.historyAdmission(stillAllowed))
            default:
                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                self.present(textAlertController(context: self.context, title: nil, text: presentationData.strings.Login_UnknownError, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
            }
        })
    }
    
    override public func tabBarItemContextAction(sourceView: ContextExtractedContentContainingView, gesture: ContextGesture) {
        var items: [ContextMenuItem] = []
        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.Calls_StartNewCall, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/AddUser"), color: theme.contextMenu.primaryColor)
        }, action: { [weak self] c, f in
            c?.dismiss(completion: { [weak self] in
                guard let self else {
                    return
                }
                self.callPressed()
            })
        })))
        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.Calls_HideCallsTab, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/HideIcon"), color: theme.contextMenu.primaryColor)
        }, action: { [weak self] c, f in
            c?.dismiss(completion: { [weak self] in
                guard let self else {
                    return
                }
                let _ = updateCallListSettingsInteractively(accountManager: self.context.sharedContext.accountManager, {
                    $0.withUpdatedShowTab(false)
                }).start()
            })
        })))
        
        let controller = makeContextController(presentationData: self.presentationData, source: .reference(CallListTabBarContextReferenceContentSource(controller: self, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
        self.context.sharedContext.mainWindow?.presentInGlobalOverlay(controller)
    }
    
    override public func tabBarActivateSearch() {
        self.beginCallImpl()
    }
}

private final class CallListTabBarContextReferenceContentSource: ContextReferenceContentSource {
    let keepInPlace: Bool = true
    
    private let controller: ViewController
    private let sourceView: ContextExtractedContentContainingView
    
    init(controller: ViewController, sourceView: ContextExtractedContentContainingView) {
        self.controller = controller
        self.sourceView = sourceView
    }
    
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(
            referenceView: self.sourceView.contentView,
            contentAreaInScreenSpace: mainWindowScreenBounds,
            actionsPosition: .top
        )
    }
}
