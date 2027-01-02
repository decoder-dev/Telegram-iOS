import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import AlertComponent
import TelegramNotices
import ChatListSearchItemHeader
import AnimatedStickerNode
import TelegramAnimatedStickerNode
import AppBundle
import ItemListPeerActionItem
import EdgeEffect
import ComponentFlow
import ComponentDisplayAdapters
import SideColumnLayout
import Postbox



private struct CallListNodeListViewTransition {
    let receipt: ArchiveCandidateListGate.Receipt
    let callListView: CallListNodeView
    let deleteItems: [ListViewDeleteItem]
    let insertItems: [ListViewInsertItem]
    let updateItems: [ListViewUpdateItem]
    let options: ListViewDeleteAndInsertOptions
    let scrollToItem: ListViewScrollToItem?
    let stationaryItemRange: (Int, Int)?
}

private extension EngineCallList.Item {
    var lowestIndex: EngineMessage.Index {
        switch self {
            case let .hole(index):
                return index
            case let .message(_, messages):
                var lowest = messages[0].index
                for i in 1 ..< messages.count {
                    let index = messages[i].index
                    if index < lowest {
                        lowest = index
                    }
                }
                return lowest
        }
    }
    
    var highestIndex: EngineMessage.Index {
        switch self {
        case let .hole(index):
            return index
        case let .message(_, messages):
            var highest = messages[0].index
            for i in 1 ..< messages.count {
                let index = messages[i].index
                if index > highest {
                    highest = index
                }
            }
            return highest
        }
    }
}

final class CallListNodeInteraction {
    let setMessageIdWithRevealedOptions: (EngineMessage.Id?, EngineMessage.Id?) -> Void
    let call: (EngineMessage, [EngineMessage]) -> Void
    let openInfo: (EngineMessage, [EngineMessage]) -> Void
    let delete: (EngineMessage, [EngineMessage]) -> Void
    let updateShowCallsTab: (Bool) -> Void
    let openGroupCall: (EnginePeer.Id) -> Void
    let openNewCall: () -> Void
    
    init(setMessageIdWithRevealedOptions: @escaping (EngineMessage.Id?, EngineMessage.Id?) -> Void, call: @escaping (EngineMessage, [EngineMessage]) -> Void, openInfo: @escaping (EngineMessage, [EngineMessage]) -> Void, delete: @escaping (EngineMessage, [EngineMessage]) -> Void, updateShowCallsTab: @escaping (Bool) -> Void, openGroupCall: @escaping (EnginePeer.Id) -> Void, openNewCall: @escaping () -> Void) {
        self.setMessageIdWithRevealedOptions = setMessageIdWithRevealedOptions
        self.call = call
        self.openInfo = openInfo
        self.delete = delete
        self.updateShowCallsTab = updateShowCallsTab
        self.openGroupCall = openGroupCall
        self.openNewCall = openNewCall
    }
}

struct CallListNodeState: Equatable {
    let presentationData: ItemListPresentationData
    let dateTimeFormat: PresentationDateTimeFormat
    let disableAnimations: Bool
    let editing: Bool
    let messageIdWithRevealedOptions: EngineMessage.Id?
    
    func withUpdatedPresentationData(presentationData: ItemListPresentationData, dateTimeFormat: PresentationDateTimeFormat, disableAnimations: Bool) -> CallListNodeState {
        return CallListNodeState(presentationData: presentationData, dateTimeFormat: dateTimeFormat, disableAnimations: disableAnimations, editing: self.editing, messageIdWithRevealedOptions: self.messageIdWithRevealedOptions)
    }
    
    func withUpdatedEditing(_ editing: Bool) -> CallListNodeState {
        return CallListNodeState(presentationData: self.presentationData, dateTimeFormat: self.dateTimeFormat, disableAnimations: self.disableAnimations, editing: editing, messageIdWithRevealedOptions: self.messageIdWithRevealedOptions)
    }
    
    func withUpdatedMessageIdWithRevealedOptions(_ messageIdWithRevealedOptions: EngineMessage.Id?) -> CallListNodeState {
        return CallListNodeState(presentationData: self.presentationData, dateTimeFormat: self.dateTimeFormat, disableAnimations: self.disableAnimations, editing: self.editing, messageIdWithRevealedOptions: messageIdWithRevealedOptions)
    }
    
    static func ==(lhs: CallListNodeState, rhs: CallListNodeState) -> Bool {
        if lhs.presentationData != rhs.presentationData {
            return false
        }
        if lhs.dateTimeFormat != rhs.dateTimeFormat {
            return false
        }
        if lhs.editing != rhs.editing {
            return false
        }
        if lhs.messageIdWithRevealedOptions != rhs.messageIdWithRevealedOptions {
            return false
        }
        return true
    }
}

private func mappedInsertEntries(context: AccountContext, presentationData: ItemListPresentationData, showSettings: Bool, nodeInteraction: CallListNodeInteraction, entries: [CallListNodeViewTransitionInsertEntry]) -> [ListViewInsertItem] {
    return entries.map { entry -> ListViewInsertItem in
        switch entry.entry {
            case let .displayTab(_, text, value):
                return ListViewInsertItem(index: entry.index, previousIndex: entry.previousIndex, item: ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: text, value: value, enabled: true, noCorners: false, sectionId: 0, style: .blocks, updated: { value in
                    nodeInteraction.updateShowCallsTab(value)
                }, tag: CallListEntryTag.showTab), directionHint: entry.directionHint)
            case let .displayTabInfo(_, text):
                return ListViewInsertItem(index: entry.index, previousIndex: entry.previousIndex, item: ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: 0), directionHint: entry.directionHint)
            case .openNewCall:
                let item = ItemListPeerActionItem(presentationData: presentationData, style: showSettings ? .blocks : .plain, systemStyle: .glass, icon: PresentationResourcesRootController.callListCallIcon(presentationData.theme), title: presentationData.strings.CallList_NewCall, hasSeparator: false, sectionId: 1, height: .generic, noInsets: !showSettings, editing: false, action: {
                    nodeInteraction.openNewCall()
                })
                return ListViewInsertItem(index: entry.index, previousIndex: entry.previousIndex, item: item, directionHint: entry.directionHint)
            case let .groupCall(peer, _, isActive):
                return ListViewInsertItem(index: entry.index, previousIndex: entry.previousIndex, item: CallListGroupCallItem(presentationData: presentationData, systemStyle: .glass, context: context, style: showSettings ? .blocks : .plain, peer: peer, isActive: isActive, editing: false, interaction: nodeInteraction), directionHint: entry.directionHint)
            case let .messageEntry(topMessage, messages, _, _, dateTimeFormat, editing, hasActiveRevealControls, displayHeader, _):
                return ListViewInsertItem(index: entry.index, previousIndex: entry.previousIndex, item: CallListCallItem(presentationData: presentationData, systemStyle: .glass, dateTimeFormat: dateTimeFormat, context: context, style: showSettings ? .blocks : .plain, topMessage: topMessage, messages: messages, editing: editing, revealed: hasActiveRevealControls, displayHeader: displayHeader, interaction: nodeInteraction), directionHint: entry.directionHint)
            case let .holeEntry(_, theme):
                return ListViewInsertItem(index: entry.index, previousIndex: entry.previousIndex, item: CallListHoleItem(theme: theme), directionHint: entry.directionHint)
        }
    }
}

private func mappedUpdateEntries(context: AccountContext, presentationData: ItemListPresentationData, showSettings: Bool, nodeInteraction: CallListNodeInteraction, entries: [CallListNodeViewTransitionUpdateEntry]) -> [ListViewUpdateItem] {
    return entries.map { entry -> ListViewUpdateItem in
        switch entry.entry {
            case let .displayTab(_, text, value):
                return ListViewUpdateItem(index: entry.index, previousIndex: entry.previousIndex, item: ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: text, value: value, enabled: true, noCorners: false, sectionId: 0, style: .blocks, updated: { value in
                    nodeInteraction.updateShowCallsTab(value)
                }, tag: CallListEntryTag.showTab), directionHint: entry.directionHint)
            case let .displayTabInfo(_, text):
                return ListViewUpdateItem(index: entry.index, previousIndex: entry.previousIndex, item: ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: 0), directionHint: entry.directionHint)
            case .openNewCall:
                let item = ItemListPeerActionItem(presentationData: presentationData, style: showSettings ? .blocks : .plain, systemStyle: .glass, icon: PresentationResourcesRootController.callListCallIcon(presentationData.theme), title: presentationData.strings.CallList_NewCall, hasSeparator: false, sectionId: 1, height: .generic, noInsets: !showSettings, editing: false, action: {
                    nodeInteraction.openNewCall()
                })
                return ListViewUpdateItem(index: entry.index, previousIndex: entry.previousIndex, item: item, directionHint: entry.directionHint)
            case let .groupCall(peer, _, isActive):
                return ListViewUpdateItem(index: entry.index, previousIndex: entry.previousIndex, item: CallListGroupCallItem(presentationData: presentationData, systemStyle: .glass, context: context, style: showSettings ? .blocks : .plain, peer: peer, isActive: isActive, editing: false, interaction: nodeInteraction), directionHint: entry.directionHint)
            case let .messageEntry(topMessage, messages, _, _, dateTimeFormat, editing, hasActiveRevealControls, displayHeader, _):
                return ListViewUpdateItem(index: entry.index, previousIndex: entry.previousIndex, item: CallListCallItem(presentationData: presentationData, systemStyle: .glass, dateTimeFormat: dateTimeFormat, context: context, style: showSettings ? .blocks : .plain, topMessage: topMessage, messages: messages, editing: editing, revealed: hasActiveRevealControls, displayHeader: displayHeader, interaction: nodeInteraction), directionHint: entry.directionHint)
            case let .holeEntry(_, theme):
                return ListViewUpdateItem(index: entry.index, previousIndex: entry.previousIndex, item: CallListHoleItem(theme: theme), directionHint: entry.directionHint)
        }
    }
}

private func mappedCallListNodeViewListTransition(receipt: ArchiveCandidateListGate.Receipt, context: AccountContext, presentationData: ItemListPresentationData, showSettings: Bool, nodeInteraction: CallListNodeInteraction, transition: CallListNodeViewTransition) -> CallListNodeListViewTransition {
    return CallListNodeListViewTransition(receipt: receipt, callListView: transition.callListView, deleteItems: transition.deleteItems, insertItems: mappedInsertEntries(context: context, presentationData: presentationData, showSettings: showSettings, nodeInteraction: nodeInteraction, entries: transition.insertEntries), updateItems: mappedUpdateEntries(context: context, presentationData: presentationData, showSettings: showSettings, nodeInteraction: nodeInteraction, entries: transition.updateEntries), options: transition.options, scrollToItem: transition.scrollToItem, stationaryItemRange: transition.stationaryItemRange)
}

private final class CallListOpaqueTransactionState {
    let callListView: CallListNodeView
    
    init(callListView: CallListNodeView) {
        self.callListView = callListView
    }
}

final class CallListControllerNode: ASDisplayNode {
    private weak var controller: CallListController?
    func archiveActionValidation(for id: EnginePeer.Id) -> (() -> Bool)? {
        return self.archiveGate.actionValidation(for: id)
    }

    private func archiveRowValidation(top: EngineMessage, messages: [EngineMessage]) -> (() -> Bool)? {
        let row = ArchiveCallRowIdentity(top: top, messages: messages)
        guard let scope = self.archiveGate.renderedActionValidation(), row.isAllowed(in: self.archivePaintedRows, permits: self.archiveGate.permits) else { return nil }
        return { [weak self] in
            guard let self, scope() else { return false }
            return row.isAllowed(in: self.archivePaintedRows, permits: self.archiveGate.permits)
        }
    }

    func archiveRenderedSourceValidation() -> (() -> Bool)? { self.archiveGate.renderedSourceValidation() }
    func archiveUnrestrictedSourceValidation() -> (() -> Bool)? { self.archiveGate.unrestrictedSourceValidation() }
    func archiveUnrestrictedValidation() -> (() -> Bool)? { self.archiveGate.unrestrictedActionValidation() }

    private let archiveGate: ArchiveCandidateListGate
    private let archiveContent = PassthroughContainerNode()
    private let context: AccountContext
    private let mode: CallListControllerMode
    private var presentationData: PresentationData
    private var focusOnItemTag: CallListEntryTag?
    
    private var containerLayout: (ContainerViewLayout, CGFloat)?
    
    private let _ready = ValuePromise<Bool>()
    private(set) var didSetReady = false
    var ready: Signal<Bool, NoError> {
        return _ready.get()
    }
    
    weak var navigationBar: NavigationBar?
    
    var peerSelected: ((EnginePeer.Id) -> Void)?
    var activateSearch: (() -> Void)?
    var deletePeerChat: ((EnginePeer.Id) -> Void)?
    var startNewCall: (() -> Void)?
    
    /// iPhone Duo: the new-call button in the side strip, created the first time a layout has one.
    private var sideColumnView: CallListSideColumnView?
    private var appliedSideColumn: SideColumnRegion?
    
    private let viewProcessingQueue = Queue()
    private var archivePaintedPayload: [EngineMessage.Id: (EngineMessage, [EngineMessage])] = [:]
    private var archivePaintedRows: [EngineMessage.Id: ArchiveCallRowIdentity] = [:]
    private var archivePaintedGroupCalls: Set<EnginePeer.Id> = []
    private var callListView: CallListNodeView?
    
    private var dequeuedInitialTransitionOnLayout = false
    private var enqueuedTransition: (CallListNodeListViewTransition, () -> Void)?
    
    private var currentState: CallListNodeState
    private let statePromise: ValuePromise<CallListNodeState>
    
    private var currentLocationAndType = CallListNodeLocationAndType(location: .initial(count: 50), scope: .all)
    private let callListLocationAndType = ValuePromise<CallListNodeLocationAndType>()
    private let callListDisposable = MetaDisposable()
    
    private let listNode: ListView
    private let leftOverlayNode: ASDisplayNode
    private let rightOverlayNode: ASDisplayNode
    private let emptyScrollNode: ASScrollNode
    private let emptyTextNode: ImmediateTextNode
    private let emptyAnimationNode: AnimatedStickerNode
    private var emptyAnimationSize = CGSize()
    private let emptyButtonNode: HighlightTrackingButtonNode
    private let emptyButtonIconNode: ASImageNode
    private let emptyButtonTextNode: ImmediateTextNode
    private var emptyAnimationReduceMotion: Bool?
    
    private let edgeEffectView: EdgeEffectView
    
    private let call: (EngineMessage, @escaping () -> Bool) -> Void
    private let joinGroupCall: (EnginePeer.Id, EngineGroupCallDescription, @escaping () -> Bool) -> Void
    private let openNewCall: () -> Void
    private let openInfo: (EnginePeer.Id, [EngineMessage], @escaping () -> Bool) -> Void
    private let emptyStateUpdated: (Bool) -> Void
    private let emptyStatePromise = Promise<Bool>()
    private let emptyStateDisposable = MetaDisposable()
    
    private let openGroupCallDisposable = MetaDisposable()
    
    var navigationEdgeEffectExtension: CGFloat {
        return max(0.0, self.listNode.edgeEffectExtension)
    }
    
    private var previousContentOffset: ListViewVisibleContentOffset?
    
    init(controller: CallListController, context: AccountContext, mode: CallListControllerMode, presentationData: PresentationData, call: @escaping (EngineMessage, @escaping () -> Bool) -> Void, joinGroupCall: @escaping (EnginePeer.Id, EngineGroupCallDescription, @escaping () -> Bool) -> Void, openInfo: @escaping (EnginePeer.Id, [EngineMessage], @escaping () -> Bool) -> Void, emptyStateUpdated: @escaping (Bool) -> Void, openNewCall: @escaping () -> Void, focusOnItemTag: CallListEntryTag?) {
        self.controller = controller
        self.archiveGate = ArchiveCandidateListGate(engine: context.engine)
        self.context = context
        self.mode = mode
        self.presentationData = presentationData
        self.call = call
        self.joinGroupCall = joinGroupCall
        self.openInfo = openInfo
        self.emptyStateUpdated = emptyStateUpdated
        self.openNewCall = openNewCall
        self.currentState = CallListNodeState(presentationData: ItemListPresentationData(presentationData), dateTimeFormat: presentationData.dateTimeFormat, disableAnimations: true, editing: false, messageIdWithRevealedOptions: nil)
        self.statePromise = ValuePromise(self.currentState, ignoreRepeated: true)
        self.focusOnItemTag = focusOnItemTag
        
        self.listNode = ListViewImpl()
        self.listNode.verticalScrollIndicatorColor = self.presentationData.theme.list.scrollIndicatorColor
        self.listNode.accessibilityPageScrolledString = { row, count in
            return presentationData.strings.VoiceOver_ScrollStatus(row, count).string
        }
        
        self.leftOverlayNode = ASDisplayNode()
        self.leftOverlayNode.backgroundColor = self.presentationData.theme.list.blocksBackgroundColor
        self.rightOverlayNode = ASDisplayNode()
        self.rightOverlayNode.backgroundColor = self.presentationData.theme.list.blocksBackgroundColor
        
        self.emptyScrollNode = ASScrollNode()
        self.emptyScrollNode.isHidden = true

        self.emptyTextNode = ImmediateTextNode()
        self.emptyTextNode.isUserInteractionEnabled = false
        self.emptyTextNode.displaysAsynchronously = false
        self.emptyTextNode.textAlignment = .center
        self.emptyTextNode.maximumNumberOfLines = 0
        self.emptyTextNode.isAccessibilityElement = true
        
        self.emptyAnimationNode = DefaultAnimatedStickerNodeImpl()
        self.emptyAnimationNode.isUserInteractionEnabled = false
        
        self.emptyButtonNode = HighlightTrackingButtonNode()
        self.emptyButtonNode.isUserInteractionEnabled = false
        self.emptyButtonNode.isAccessibilityElement = true
        self.emptyButtonNode.accessibilityTraits = .button
        
        self.emptyButtonTextNode = ImmediateTextNode()
        self.emptyButtonTextNode.isUserInteractionEnabled = false
        self.emptyButtonTextNode.maximumNumberOfLines = 0
        self.emptyButtonTextNode.textAlignment = .center
        self.emptyButtonTextNode.isAccessibilityElement = false
        
        self.emptyButtonIconNode = ASImageNode()
        self.emptyButtonIconNode.displaysAsynchronously = false
        self.emptyButtonIconNode.isUserInteractionEnabled = false
        
        self.edgeEffectView = EdgeEffectView()
        
        super.init()
        
        self.setViewBlock({
            return UITracingLayerView()
        })
        
        self.addSubnode(self.archiveContent)
        self.archiveGate.setCovered = { [weak self] covered in
            guard let self else { return }
            self.controller?.setArchiveBulkAvailable(!covered && self.archiveGate.unrestrictedActionValidation() != nil)
            self.archiveContent.isHidden = covered
            self.archiveContent.isUserInteractionEnabled = !covered
            self.archiveContent.accessibilityElementsHidden = covered
        }
        self.archiveGate.start()
        let archiveGate = self.archiveGate
        let candidateQueue = Queue(name: "ArchiveListCandidates")
        self.archiveContent.addSubnode(self.listNode)
        self.addSubnode(self.emptyScrollNode)
        self.emptyScrollNode.addSubnode(self.emptyTextNode)
        self.emptyScrollNode.addSubnode(self.emptyAnimationNode)
        self.emptyScrollNode.addSubnode(self.emptyButtonNode)
        self.emptyButtonNode.addSubnode(self.emptyButtonTextNode)
        self.emptyButtonNode.addSubnode(self.emptyButtonIconNode)
        self.emptyScrollNode.view.contentInsetAdjustmentBehavior = .never
        self.emptyScrollNode.view.scrollsToTop = false
        self.emptyScrollNode.view.alwaysBounceVertical = false
        
        self.view.addSubview(self.edgeEffectView)
                
        switch self.mode {
            case .tab:
                self.backgroundColor = presentationData.theme.chatList.backgroundColor
                self.listNode.backgroundColor = presentationData.theme.chatList.backgroundColor
            case .navigation:
                self.backgroundColor = presentationData.theme.list.blocksBackgroundColor
                self.listNode.backgroundColor = presentationData.theme.list.blocksBackgroundColor
        }
        
        self.emptyAnimationSize = CGSize(width: 148.0, height: 148.0)
        
        self.emptyButtonIconNode.image = generateTintedImage(image: UIImage(bundleImageName: "Call List/CallIcon"), color: presentationData.theme.list.itemAccentColor)
        
        self.emptyButtonNode.highligthedChanged = { [weak self] highlighted in
            if let strongSelf = self {
                if highlighted {
                    strongSelf.emptyButtonIconNode.layer.removeAnimation(forKey: "opacity")
                    strongSelf.emptyButtonIconNode.alpha = 0.4
                    strongSelf.emptyButtonTextNode.layer.removeAnimation(forKey: "opacity")
                    strongSelf.emptyButtonTextNode.alpha = 0.4
                } else {
                    strongSelf.emptyButtonIconNode.alpha = 1.0
                    strongSelf.emptyButtonIconNode.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                    strongSelf.emptyButtonTextNode.alpha = 1.0
                    strongSelf.emptyButtonTextNode.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                }
            }
        }
        self.emptyButtonNode.addTarget(self, action: #selector(self.emptyButtonPressed), forControlEvents: .touchUpInside)
        
        let nodeInteraction = CallListNodeInteraction(setMessageIdWithRevealedOptions: { [weak self] messageId, fromMessageId in
            if let strongSelf = self {
                strongSelf.updateState { state in
                    if (messageId == nil && fromMessageId == state.messageIdWithRevealedOptions) || (messageId != nil && fromMessageId == nil) {
                        return state.withUpdatedMessageIdWithRevealedOptions(messageId)
                    } else {
                        return state
                    }
                }
            }
        }, call: { [weak self] message, group in
            guard let self, let stillAllowed = self.archiveRowValidation(top: message, messages: group),
                  let (painted, _) = self.archivePaintedPayload[message.id] else { return }
            self.call(painted, stillAllowed)
        }, openInfo: { [weak self] top, messages in
            guard let self, let stillAllowed = self.archiveRowValidation(top: top, messages: messages),
                  let (painted, members) = self.archivePaintedPayload[top.id] else { return }
            self.openInfo(painted.id.peerId, members, stillAllowed)
        }, delete: { [weak self] top, messages in
            guard let stillAllowed = self?.archiveRowValidation(top: top, messages: messages), let source = self?.archiveRenderedSourceValidation(),
                  let peerId = messages.first?.id.peerId else { return }
            let row = ArchiveCallRowIdentity(top: top, messages: messages)
            let account = context.account
            let transactionAdmission: (Transaction) -> Bool = { transaction in
                guard source(), archiveCandidateAllowsCallEffect(transaction: transaction, accountId: account.id.int64, accountPeerId: account.peerId, recipients: row.peers),
                      let currentTop = transaction.getMessage(top.id).map(EngineMessage.init) else { return false }
                let actual = messages.compactMap { transaction.getMessage($0.id).map(EngineMessage.init) }
                return actual.count == messages.count && ArchiveCallRowIdentity(top: currentTop, messages: actual) == row
            }
            let messageIds = messages.map { $0.id }
            let _ = (context.engine.data.get(
                TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
            )
            |> deliverOnMainQueue).startStandalone(next: { peer in
                guard let strongSelf = self, peer != nil, stillAllowed() else {
                    return
                }
                
                var actions: [AlertScreen.Action] = []
                
                actions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.Conversation_DeleteMessagesForEveryone, type: .destructive, action: {
                    guard let strongSelf = self else {
                        return
                    }
                    guard stillAllowed() else { return }
                    let _ = strongSelf.context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: .forEveryone, transactionAdmission: transactionAdmission).startStandalone()
                }))
                
                actions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.Conversation_DeleteMessagesForMe, type: .destructive, action: {
                    guard let strongSelf = self else {
                        return
                    }
                    
                    guard stillAllowed() else { return }
                    let _ = strongSelf.context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: .forLocalPeer, transactionAdmission: transactionAdmission).startStandalone()
                }))
                    
                actions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.Common_Cancel))
                
                let alertScreen = AlertScreen(
                    context: strongSelf.context,
                    configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                    text: strongSelf.presentationData.strings.CallList_DeleteConfirmation,
                    actions: actions
                )
                strongSelf.controller?.present(alertScreen, in: .window(.root))
            })
        }, updateShowCallsTab: { [weak self] value in
            if let strongSelf = self {
                let _ = updateCallListSettingsInteractively(accountManager: strongSelf.context.sharedContext.accountManager, {
                    $0.withUpdatedShowTab(value)
                }).startStandalone()
                
                if value {
                    let _ = ApplicationSpecificNotice.incrementCallsTabTips(accountManager: strongSelf.context.sharedContext.accountManager, count: 4).startStandalone()
                }
            }
        }, openGroupCall: { [weak self] peerId in
            guard let strongSelf = self, strongSelf.archivePaintedGroupCalls.contains(peerId), let stillAllowed = strongSelf.archiveActionValidation(for: peerId) else {
                return
            }
            
            let disposable = strongSelf.openGroupCallDisposable

            let engine = strongSelf.context.engine
            var signal: Signal<EngineGroupCallDescription?, NoError> = context.engine.data.get(
                TelegramEngine.EngineData.Item.Peer.GroupCallDescription(id: peerId)
            )
            |> mapToSignal { activeCall -> Signal<EngineGroupCallDescription?, NoError> in
                if let activeCall = activeCall {
                    return .single(activeCall)
                } else {
                    return engine.calls.updatedCurrentPeerGroupCall(peerId: peerId)
                }
            }
            
            var cancelImpl: (() -> Void)?
            let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
            let progressSignal = Signal<Never, NoError> { subscriber in
                let controller = OverlayStatusController(theme: presentationData.theme,  type: .loading(cancelled: {
                    cancelImpl?()
                }))
                if let strongSelf = self {
                    strongSelf.controller?.present(controller, in: .window(.root), with: ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
                }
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
                disposable.set(nil)
            }
            disposable.set((signal
            |> deliverOnMainQueue).start(next: { activeCall in
                guard let strongSelf = self else {
                    return
                }
                
                if let activeCall = activeCall {
                    guard stillAllowed(), strongSelf.archivePaintedGroupCalls.contains(peerId) else { return }
                    strongSelf.joinGroupCall(peerId, activeCall, { [weak strongSelf] in
                        stillAllowed() && strongSelf?.archivePaintedGroupCalls.contains(peerId) == true
                    })
                }
            }))
        }, openNewCall: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.openNewCall()
        })
        
        let viewProcessingQueue = self.viewProcessingQueue
        
        let callLocationEpoch = ArchiveCandidateSourceEpoch()
        let callListViewUpdate = self.callListLocationAndType.get()
        |> distinctUntilChanged
        |> mapToSignal { locationAndType in
            let callDataEpoch = ArchiveCandidateSourceEpoch(boundTo: callLocationEpoch.advance())
            return callListViewForLocationAndType(locationAndType: locationAndType, engine: context.engine)
            |> map { ($0, callDataEpoch.advance()) }
        }
        
        let previousView = Atomic<CallListNodeView?>(value: nil)
        let previousType = Atomic<EngineCallList.Scope?>(value: nil)
        
        let showSettings: Bool
        switch mode {
            case .tab:
                showSettings = false
            case .navigation:
                showSettings = true
        }
        
        let showCallsTab = context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.callListSettings])
        |> map { sharedData -> Bool in
            var value = CallListSettings.defaultSettings.showTab
            if let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.callListSettings]?.get(CallListSettings.self) {
                value = settings.showTab
            }
            return value
        }
        
        let currentGroupCallPeerId: Signal<EnginePeer.Id?, NoError>
        if let callManager = context.sharedContext.callManager {
            currentGroupCallPeerId = callManager.currentGroupCallSignal
            |> map { call -> EnginePeer.Id? in
                guard case let .group(call) = call else {
                    return nil
                }
                return call.peerId
            }
            |> distinctUntilChanged
        } else {
            currentGroupCallPeerId = .single(nil)
        }
        
        let groupCalls: Signal<[EnginePeer], NoError> = context.engine.messages.chatList(group: .root, count: 100)
        |> map { chatList -> [EnginePeer] in
            var result: [EnginePeer] = []
            for item in chatList.items {
                if case let .channel(channel) = item.renderedPeer.peer, channel.flags.contains(.hasActiveVoiceChat) {
                    result.append(.channel(channel))
                } else if case let .legacyGroup(group) = item.renderedPeer.peer, group.flags.contains(.hasActiveVoiceChat) {
                    result.append(.legacyGroup(group))
                }
            }
            return result.sorted(by: { lhs, rhs in
                let lhsTitle = lhs.compactDisplayTitle
                let rhsTitle = rhs.compactDisplayTitle
                if lhsTitle != rhsTitle {
                    return lhsTitle < rhsTitle
                }
                return lhs.id < rhs.id
            })
        }
        |> distinctUntilChanged
        
        let groupEpoch = ArchiveCandidateSourceEpoch()
        let contentChanges = combineLatest(callListViewUpdate, groupCalls |> map { ($0, groupEpoch.advance()) })
        |> map { update, groups in
            (update.0, groups.0, ArchiveCandidateSourceEpoch(boundTo: update.1, also: groups.1).advance())
        }
        let callListNodeViewTransition = combineLatest(contentChanges, self.statePromise.get(), showCallsTab, currentGroupCallPeerId)
        |> map { content, state, showCallsTab, currentGroupCallPeerId in
            ((content.0, content.2), state, content.1, showCallsTab, currentGroupCallPeerId)
        }
        |> deliverOn(candidateQueue)
        |> map { input in
            let (((update, _), stamp), _, groups, _, _) = input
            var ids = Set(groups.map { $0.id })
            for item in update.view.items {
                if case let .message(message, messages) = item {
                    ids.formUnion(archiveCallRowPeers(top: message, messages: messages))
                }
            }
            return (input, ids, stamp)
        }
        |> deliverOnMainQueue
        |> mapToSignal { input, ids, stamp in
            return archiveGate.decisions(for: ids, contentStamp: stamp) |> map { (input, $0) }
        }
        |> mapToQueue { input, receipt -> Signal<CallListNodeListViewTransition, NoError> in
            let ((updateAndType, _), state, groupCalls, showCallsTab, currentGroupCallPeerId) = input
            let lockedArchivePeerIds = receipt.hidden
            let (update, type) = updateAndType
            
            let processedView = CallListNodeView(originalView: update.view, filteredEntries: callListNodeEntriesForView(view: update.view, displayOpenNewCall: type == .all, groupCalls: groupCalls, state: state, showSettings: showSettings, showCallsTab: showCallsTab, isRecentCalls: type == .all, currentGroupCallPeerId: currentGroupCallPeerId, lockedPeerIds: lockedArchivePeerIds), presentationData: state.presentationData)
            let previous = previousView.swap(processedView)
            let previousType = previousType.swap(type)
                        
            let reason: CallListNodeViewTransitionReason
            var prepareOnMainQueue = false
            
            var previousWasEmptyOrSingleHole = false
            if let previous = previous {
                if previous.filteredEntries.count == 1 {
                    if case .holeEntry = previous.filteredEntries[0] {
                        previousWasEmptyOrSingleHole = true
                    }
                }
            } else {
                previousWasEmptyOrSingleHole = true
            }

            var disableAnimations = false
            
            if previousWasEmptyOrSingleHole {
                reason = .initial
                if previous == nil {
                    prepareOnMainQueue = true
                }
            } else {
                if previous?.originalView === update.view {
                    let previousCalls = previous?.filteredEntries.compactMap { item -> EnginePeer.Id? in
                        switch item {
                        case let .groupCall(peer, _, _):
                            return peer.id
                        default:
                            return nil
                        }
                    }
                    let updatedCalls = processedView.filteredEntries.compactMap { item -> EnginePeer.Id? in
                        switch item {
                        case let .groupCall(peer, _, _):
                            return peer.id
                        default:
                            return nil
                        }
                    }
                    reason = .interactiveChanges
                    if previousCalls != updatedCalls {
                        disableAnimations = true
                    }
                } else {
                    switch update.type {
                        case .Initial:
                            reason = .initial
                            prepareOnMainQueue = true
                        case .Generic:
                            reason = .interactiveChanges
                        case .UpdateVisible:
                            reason = .reload
                        case .Reload:
                            reason = .reload
                        case .ReloadAnimated:
                            reason = .reloadAnimated
                    }
                }
            }
            var scrollPosition = update.scrollPosition
            if previousType != type {
                scrollPosition = .top(animated: false)
            }
            
            return preparedCallListNodeViewTransition(from: previous, to: processedView, reason: reason, disableAnimations: disableAnimations, context: context, scrollPosition: scrollPosition)
            |> map({ mappedCallListNodeViewListTransition(receipt: receipt, context: context, presentationData: state.presentationData, showSettings: showSettings, nodeInteraction: nodeInteraction, transition: $0) })
            |> runOn(prepareOnMainQueue ? Queue.mainQueue() : viewProcessingQueue)
        }
        
        let appliedTransition = callListNodeViewTransition
        |> deliverOnMainQueue
        |> mapToQueue { [weak self] transition -> Signal<Void, NoError> in
            if let strongSelf = self {
                return strongSelf.enqueueTransition(transition)
            }
            return .complete()
        }
        
        self.listNode.displayedItemRangeChanged = { [weak self] range, transactionOpaqueState in
            if let strongSelf = self, let range = range.loadedRange, let view = (transactionOpaqueState as? CallListOpaqueTransactionState)?.callListView.originalView {
                var location: CallListNodeLocation?
                if range.firstIndex < 5 && view.hasLater {
                    location = .navigation(index: view.items[view.items.count - 1].highestIndex)
                } else if range.firstIndex >= 5 && range.lastIndex >= view.items.count - 5 && view.hasEarlier {
                    location = .navigation(index: view.items[0].lowestIndex)
                }
                
                if let location = location, location != strongSelf.currentLocationAndType.location {
                    strongSelf.currentLocationAndType = CallListNodeLocationAndType(location: location, scope: strongSelf.currentLocationAndType.scope)
                    strongSelf.callListLocationAndType.set(strongSelf.currentLocationAndType)
                }
            }
        }
        
        self.callListDisposable.set(appliedTransition.startStrict())
        
        self.callListLocationAndType.set(self.currentLocationAndType)

        let emptySignal = self.emptyStatePromise.get() |> distinctUntilChanged
        let typeSignal = self.callListLocationAndType.get() |> map { locationAndType -> EngineCallList.Scope in
            return locationAndType.scope
        }
        |> distinctUntilChanged
        
        self.emptyStateDisposable.set((combineLatest(emptySignal, typeSignal, self.statePromise.get()) |> deliverOnMainQueue).startStrict(next: { [weak self] isEmpty, type, state in
            if let strongSelf = self {
                strongSelf.updateEmptyPlaceholder(presentationData: state.presentationData, type: type, isHidden: !isEmpty)
            }
        }))
        
        if case .navigation = mode {
            self.listNode.itemNodeHitTest = { [weak self] point in
                if let strongSelf = self {
                    return point.x > strongSelf.leftOverlayNode.frame.maxX && point.x < strongSelf.rightOverlayNode.frame.minX
                } else {
                    return true
                }
            }
            
            self.listNode.visibleContentOffsetChanged = { [weak self] offset, _ in
                if let strongSelf = self {
                    strongSelf.previousContentOffset = offset
                }
            }
        }
        
        self.listNode.onEdgeEffectExtensionUpdated = { [weak self] transition in
            guard let self else {
                return
            }
            self.controller?.updateNavigationEdgeEffectExtension(transition: transition)
        }
    }
    
    deinit {
        self.callListDisposable.dispose()
        self.emptyStateDisposable.dispose()
        self.openGroupCallDisposable.dispose()
    }
    
    func updateThemeAndStrings(presentationData: PresentationData) {
        if presentationData.theme !== self.currentState.presentationData.theme || presentationData.strings !== self.currentState.presentationData.strings || presentationData.listsFontSize != self.presentationData.listsFontSize || presentationData.reduceMotion != self.presentationData.reduceMotion {
            self.presentationData = presentationData
            
            self.leftOverlayNode.backgroundColor = presentationData.theme.list.blocksBackgroundColor
            self.rightOverlayNode.backgroundColor = presentationData.theme.list.blocksBackgroundColor
            switch self.mode {
                case .tab:
                    self.backgroundColor = presentationData.theme.chatList.backgroundColor
                    self.listNode.backgroundColor = presentationData.theme.chatList.backgroundColor
                case .navigation:
                    self.backgroundColor = presentationData.theme.list.blocksBackgroundColor
                    self.listNode.backgroundColor = presentationData.theme.list.blocksBackgroundColor
            }
            
            self.emptyButtonIconNode.image = generateTintedImage(image: UIImage(bundleImageName: "Call List/CallIcon"), color: presentationData.theme.list.itemAccentColor)
            
            if let sideColumnView = self.sideColumnView, let appliedSideColumn = self.appliedSideColumn {
                sideColumnView.update(size: appliedSideColumn.frame.size, theme: presentationData.theme, strings: presentationData.strings, transition: .immediate)
            }
            
            self.updateEmptyPlaceholder(presentationData: ItemListPresentationData(presentationData), type: self.currentLocationAndType.scope, isHidden: self.emptyScrollNode.isHidden)
            
            self.updateState {
                return $0.withUpdatedPresentationData(presentationData: ItemListPresentationData(presentationData), dateTimeFormat: presentationData.dateTimeFormat, disableAnimations: true)
            }
            
            self.listNode.forEachItemHeaderNode({ itemHeaderNode in
                if let itemHeaderNode = itemHeaderNode as? ChatListSearchItemHeaderNode {
                    itemHeaderNode.updateTheme(theme: presentationData.theme)
                }
            })
        }
    }
    
    func updateEmptyPlaceholder(presentationData: ItemListPresentationData, type: EngineCallList.Scope, isHidden: Bool) {
        let wasHidden = self.emptyScrollNode.isHidden
        self.emptyScrollNode.isHidden = isHidden
        self.emptyButtonNode.isUserInteractionEnabled = !isHidden
        self.emptyButtonNode.isAccessibilityElement = !isHidden
        self.listNode.alpha = isHidden ? 1.0 : 0.0
        self.listNode.isUserInteractionEnabled = isHidden
        self.listNode.view.accessibilityElementsHidden = !isHidden
        if wasHidden != isHidden && !self.presentationData.reduceMotion {
            if isHidden {
                self.listNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
            } else {
                self.emptyScrollNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
            }
        }

        if self.emptyAnimationReduceMotion != self.presentationData.reduceMotion {
            self.emptyAnimationReduceMotion = self.presentationData.reduceMotion
            let playback: AnimatedStickerPlaybackMode = self.presentationData.reduceMotion ? .still(.start) : .loop
            self.emptyAnimationNode.setup(source: AnimatedStickerNodeLocalFileSource(name: "CallsPlaceholder"), width: 256, height: 256, playbackMode: playback, mode: .direct(cachePathPrefix: nil))
        }
        if isHidden {
            self.emptyAnimationNode.visibility = false
            return
        }

        let strings = presentationData.strings
        let theme = presentationData.theme
        let emptyText = type == .missed ? strings.Calls_NoMissedCallsPlacehoder : strings.Calls_NoVoiceAndVideoCallsPlaceholder
        let fontSize = presentationData.fontSize.itemListBaseFontSize
        self.emptyTextNode.attributedText = NSAttributedString(string: emptyText, font: Font.regular(floor(fontSize * 16.0 / 17.0)), textColor: theme.list.freeTextColor, paragraphAlignment: .center)
        self.emptyTextNode.accessibilityLabel = emptyText
        self.emptyButtonTextNode.attributedText = NSAttributedString(string: strings.Calls_StartNewCall, font: Font.regular(fontSize), textColor: theme.list.itemAccentColor, paragraphAlignment: .center)
        self.emptyButtonNode.accessibilityLabel = strings.Calls_StartNewCall

        if let layout = self.containerLayout {
            self.updateLayout(layout.0, navigationBarHeight: layout.1, transition: .immediate)
        }
    }

    func updateState(_ f: (CallListNodeState) -> CallListNodeState) {
        let state = f(self.currentState)
        if state != self.currentState {
            self.currentState = state
            self.statePromise.set(state)
        }
    }
    
    func updateType(_ type: EngineCallList.Scope) {
        if type != self.currentLocationAndType.scope {
            if let view = self.callListView?.originalView {
                var index: EngineMessage.Index
                if !view.items.isEmpty {
                    index = view.items[view.items.count - 1].highestIndex
                } else {
                    index = EngineMessage.Index.absoluteUpperBound()
                }
                self.currentLocationAndType = CallListNodeLocationAndType(location: .changeType(index: index), scope: type)
                self.emptyStatePromise.set(.single(false))
                self.callListLocationAndType.set(self.currentLocationAndType)
            }
        }
    }
    
    private func enqueueTransition(_ transition: CallListNodeListViewTransition) -> Signal<Void, NoError> {
        return Signal { [weak self] subscriber in
            if let strongSelf = self {
                if let _ = strongSelf.enqueuedTransition {
                    preconditionFailure()
                }
                
                strongSelf.enqueuedTransition = (transition, {
                    subscriber.putCompletion()
                })
                
                if strongSelf.isNodeLoaded {
                    strongSelf.dequeueTransition()
                } else {
                    if !strongSelf.didSetReady {
                        strongSelf.didSetReady = true
                        strongSelf._ready.set(true)
                    }
                }
            } else {
                subscriber.putCompletion()
            }
            
            return EmptyDisposable
        } |> runOn(Queue.mainQueue())
    }
    
    private func dequeueTransition() {
        if let (transition, completion) = self.enqueuedTransition {
            self.enqueuedTransition = nil
            
            let completion: (ListViewDisplayedItemRange) -> Void = { [weak self] visibleRange in
                if let strongSelf = self {
                    if strongSelf.archiveContent.isHidden { strongSelf.listNode.retireArchiveCandidateArtifacts() }
                    let painted = strongSelf.archiveGate.didPaint(transition.receipt) {
                        var rows = [EngineMessage.Id: ArchiveCallRowIdentity]()
                        var payload = [EngineMessage.Id: (EngineMessage, [EngineMessage])]()
                        var groupCalls = Set<EnginePeer.Id>()
                        for entry in transition.callListView.filteredEntries {
                            switch entry {
                            case let .messageEntry(top, group, _, _, _, _, _, _, _):
                                rows[top.id] = ArchiveCallRowIdentity(top: top, messages: group)
                                payload[top.id] = (top, group)
                            case let .groupCall(peer, _, _): groupCalls.insert(peer.id)
                            default: break
                            }
                        }
                        strongSelf.archivePaintedRows = rows
                        strongSelf.archivePaintedPayload = payload
                        strongSelf.archivePaintedGroupCalls = groupCalls
                        strongSelf.callListView = transition.callListView
                    }
                    guard painted else { completion(); return }
                    
                    let empty = countMeaningfulCallListEntries(transition.callListView.filteredEntries) == 0
                    // From Settings the placeholder sits below the list's rows, which a transaction can resize
                    // (a text size or strings change). Not while it fades out: a list of calls would move it away.
                    if empty, case .navigation = strongSelf.mode, let (layout, navigationBarHeight) = strongSelf.containerLayout {
                        strongSelf.updateLayout(layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
                    }
                    strongSelf.emptyStateUpdated(empty)
                    strongSelf.emptyStatePromise.set(.single(empty))
                    
                    if !strongSelf.didSetReady {
                        strongSelf.didSetReady = true
                        strongSelf._ready.set(true)
                    }
                    
                    if let focusOnItemTag = strongSelf.focusOnItemTag {
                        strongSelf.focusOnItemTag = nil
                        
                        strongSelf.listNode.forEachItemNode { itemNode in
                            if let itemNode = itemNode as? ItemListItemNode, let tag = itemNode.tag, tag.isEqual(to: focusOnItemTag) {
                                itemNode.displayHighlight()
                            }
                        }
                    }
                    
                    completion()
                }
            }
            
            let covered = self.archiveContent.isHidden
            let options: ListViewDeleteAndInsertOptions = covered ? [.Synchronous, .LowLatency, .PreferSynchronousDrawing, .PreferSynchronousResourceLoading] : transition.options
            self.listNode.transaction(deleteIndices: transition.deleteItems, insertIndicesAndItems: transition.insertItems, updateIndicesAndItems: transition.updateItems, options: options, scrollToItem: covered ? nil : transition.scrollToItem, stationaryItemRange: transition.stationaryItemRange, updateOpaqueState: CallListOpaqueTransactionState(callListView: transition.callListView), completion: completion)
        }
    }
    
    func scrollToLatest() {
        if let view = self.callListView?.originalView, !view.hasLater {
            self.listNode.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous], scrollToItem: ListViewScrollToItem(index: 0, position: .top(0.0), animated: true, curve: .Default(duration: nil), directionHint: .Up), updateSizeAndInsets: nil, stationaryItemRange: nil, updateOpaqueState: nil, completion: { _ in })
        } else {
            let location: CallListNodeLocation = .scroll(index: EngineMessage.Index.absoluteUpperBound(), sourceIndex: EngineMessage.Index.absoluteLowerBound(), scrollPosition: .top(0.0), animated: true)
            self.currentLocationAndType = CallListNodeLocationAndType(location: location, scope: self.currentLocationAndType.scope)
            self.callListLocationAndType.set(self.currentLocationAndType)
        }
    }
    
    @objc private func emptyButtonPressed() {
        if !self.emptyScrollNode.isHidden {
            self.startNewCall?()
        }
    }
    
    func updateLayout(_ layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        var insets = layout.insets(options: [.input])
        insets.top += max(navigationBarHeight, layout.insets(options: [.statusBar]).top)
        insets.left += layout.safeInsets.left
        insets.right += layout.safeInsets.right
        if self.mode == .navigation {
            // Below the list's rows, which are only the settings ones while the placeholder shows.
            self.listNode.forEachItemNode { itemNode in
                insets.top = max(insets.top, itemNode.frame.maxY)
            }
        }
        
        let contentRect = CGRect(x: insets.left, y: insets.top, width: max(1.0, layout.size.width - insets.left - insets.right), height: max(1.0, layout.size.height - insets.top - insets.bottom))
        self.emptyScrollNode.frame = contentRect
        let sideInset: CGFloat = 24.0
        let contentWidth = max(1.0, contentRect.width - sideInset * 2.0)
        let textSize = self.emptyTextNode.updateLayout(CGSize(width: contentWidth, height: .greatestFiniteMagnitude))
        let iconSize = self.emptyButtonIconNode.image?.size ?? .zero
        let iconSpacing: CGFloat = iconSize.width.isZero ? 0.0 : 12.0
        let buttonTextSize = self.emptyButtonTextNode.updateLayout(CGSize(width: max(1.0, contentWidth - iconSize.width - iconSpacing), height: .greatestFiniteMagnitude))
        let buttonContentSize = CGSize(width: iconSize.width + iconSpacing + buttonTextSize.width, height: max(iconSize.height, buttonTextSize.height))
        let emptyLayout = CallListEmptyStateLayout(viewport: contentRect.size, illustrationSize: self.emptyAnimationSize, textSize: textSize, buttonContentSize: buttonContentSize)
        self.emptyScrollNode.view.contentSize = emptyLayout.contentSize
        self.emptyScrollNode.view.isScrollEnabled = emptyLayout.contentSize.height > contentRect.height
        self.emptyScrollNode.view.showsVerticalScrollIndicator = self.emptyScrollNode.view.isScrollEnabled
        let offset = self.emptyScrollNode.view.contentOffset.y
        self.emptyScrollNode.view.contentOffset = CGPoint(x: 0.0, y: max(0.0, min(offset, emptyLayout.contentSize.height - contentRect.height)))
        self.emptyTextNode.frame = emptyLayout.textFrame
        self.emptyAnimationNode.frame = emptyLayout.illustrationFrame
        self.emptyAnimationNode.isHidden = !emptyLayout.showsIllustration
        self.emptyAnimationNode.visibility = !self.emptyScrollNode.isHidden && emptyLayout.showsIllustration
        self.emptyButtonNode.frame = emptyLayout.buttonFrame
        let buttonContentX = floor((emptyLayout.buttonFrame.width - buttonContentSize.width) * 0.5)
        self.emptyButtonIconNode.frame = CGRect(origin: CGPoint(x: buttonContentX, y: floor((emptyLayout.buttonFrame.height - iconSize.height) * 0.5)), size: iconSize)
        self.emptyButtonTextNode.frame = CGRect(origin: CGPoint(x: buttonContentX + iconSize.width + iconSpacing, y: floor((emptyLayout.buttonFrame.height - buttonTextSize.height) * 0.5)), size: buttonTextSize)
        self.emptyAnimationNode.updateLayout(size: self.emptyAnimationSize)
    }
    
    /// iPhone Duo: places the new-call button at the side strip's region (in this node's coordinates), or
    /// removes it from the strip when `region` is nil (the button is then in the navigation bar). Hidden,
    /// in place, while editing. Appearing lays out without animating frames and fades in; a rotation or
    /// the strip switching sides fades the old place out and the new one in.
    func updateSideColumn(region: SideColumnRegion?, isHidden: Bool, transition: ContainedViewLayoutTransition) {
        let change = sideColumnPlacementChange(from: self.appliedSideColumn, to: region)
        self.appliedSideColumn = region
        if region == nil && self.sideColumnView == nil {
            return
        }
        let sideColumnView: CallListSideColumnView
        if let current = self.sideColumnView {
            sideColumnView = current
        } else {
            sideColumnView = CallListSideColumnView(frame: CGRect())
            sideColumnView.alpha = 0.0
            sideColumnView.pressed = { [weak self] in
                self?.startNewCall?()
            }
            self.sideColumnView = sideColumnView
            self.view.addSubview(sideColumnView)
        }
        if let region {
            var frameTransition = transition
            switch change {
            case .appear:
                frameTransition = .immediate
            case .move:
                frameTransition = .immediate
                if case let .animated(duration, _) = transition, sideColumnView.alpha > 0.0, let snapshotView = sideColumnView.snapshotView(afterScreenUpdates: false) {
                    snapshotView.frame = sideColumnView.frame
                    snapshotView.isUserInteractionEnabled = false
                    self.view.insertSubview(snapshotView, aboveSubview: sideColumnView)
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: duration * 0.5, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                        snapshotView?.removeFromSuperview()
                    })
                    sideColumnView.layer.animateAlpha(from: 0.0, to: 1.0, duration: duration * 0.5, delay: duration * 0.5)
                }
            case .none, .disappear, .animate:
                break
            }
            frameTransition.updateFrame(view: sideColumnView, frame: region.frame)
            sideColumnView.update(size: region.frame.size, theme: self.presentationData.theme, strings: self.presentationData.strings, transition: frameTransition)
        }
        let isVisible = region != nil && !isHidden
        transition.updateAlpha(layer: sideColumnView.layer, alpha: isVisible ? 1.0 : 0.0)
        sideColumnView.isUserInteractionEnabled = isVisible
    }
    
    func containerLayoutUpdated(_ layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        self.containerLayout = (layout, navigationBarHeight)
        
        var insets = layout.insets(options: [.input])
        insets.top += max(navigationBarHeight, layout.insets(options: [.statusBar]).top)
        
        let inset: CGFloat
        if layout.size.width >= 320.0 {
            inset = max(16.0, floor((layout.size.width - 674.0) / 2.0))
        } else {
            inset = 0.0
        }
        if case .navigation = self.mode {
            // iPhone Duo: a side with a strip keeps the block 16pt clear of it (the profile's section rule);
            // without a strip both margins are today's.
            // `max(inset, 16)`: this list has always kept 16pt, also below 320pt wide.
            let margins = layout.listSideMargins(base: max(inset, 16.0))
            insets.left += margins.left
            insets.right += margins.right
            
            self.leftOverlayNode.frame = CGRect(x: 0.0, y: 0.0, width: insets.left, height: layout.size.height)
            self.rightOverlayNode.frame = CGRect(x: layout.size.width - insets.right, y: 0.0, width: insets.right, height: layout.size.height)
            
            if self.leftOverlayNode.supernode == nil {
                self.insertSubnode(self.leftOverlayNode, aboveSubnode: self.archiveContent)
            }
            if self.rightOverlayNode.supernode == nil {
                self.insertSubnode(self.rightOverlayNode, aboveSubnode: self.archiveContent)
            }
        } else {
            insets.left += layout.safeInsets.left
            insets.right += layout.safeInsets.right
        }
        
        self.archiveContent.frame = CGRect(origin: .zero, size: layout.size)
        self.listNode.bounds = CGRect(x: 0.0, y: 0.0, width: layout.size.width, height: layout.size.height)
        self.listNode.position = CGPoint(x: layout.size.width / 2.0, y: layout.size.height / 2.0)
        
        self.updateLayout(layout, navigationBarHeight: navigationBarHeight, transition: transition)
        
        let (duration, curve) = listViewAnimationDurationAndCurve(transition: transition)
        let updateSizeAndInsets = ListViewUpdateSizeAndInsets(size: layout.size, insets: insets, duration: duration, curve: curve)
        
        self.listNode.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], scrollToItem: nil, updateSizeAndInsets: updateSizeAndInsets, stationaryItemRange: nil, updateOpaqueState: nil, completion: { [weak self] _ in
            // From Settings the placeholder sits below the list's rows: follow their new frames while it shows.
            if let self, case .navigation = self.mode, !self.emptyTextNode.alpha.isZero, let (layout, navigationBarHeight) = self.containerLayout {
                self.updateLayout(layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
            }
        })
        
        if !self.dequeuedInitialTransitionOnLayout {
            self.dequeuedInitialTransitionOnLayout = true
            self.dequeueTransition()
        }
        
        let edgeEffectHeight: CGFloat = layout.intrinsicInsets.bottom
        let edgeEffectFrame = CGRect(origin: CGPoint(x: 0.0, y: layout.size.height - edgeEffectHeight), size: CGSize(width: layout.size.width, height: edgeEffectHeight))
        transition.updateFrame(view: self.edgeEffectView, frame: edgeEffectFrame)
        self.edgeEffectView.update(content: self.presentationData.theme.list.plainBackgroundColor, rect: edgeEffectFrame, edge: .bottom, edgeSize: edgeEffectFrame.height, transition: ComponentTransition(transition))
        
        self.controller?.updateNavigationEdgeEffectExtension(transition: transition)
    }
}
