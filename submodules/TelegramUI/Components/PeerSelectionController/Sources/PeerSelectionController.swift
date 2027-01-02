import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramCore
import TelegramPresentationData
import ProgressNavigationButtonNode
import AccountContext
import SearchUI
import ChatListUI
import CounterControllerTitleView
import ChatListFilterTabContainerNode
import TelegramUIPreferences

public final class PeerSelectionControllerImpl: ViewController, PeerSelectionController {
    private let context: AccountContext
    
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    
    private var customTitle: String?
    
    public var peerSelected: ((EnginePeer, Int64?) -> Void)?
    public var multiplePeersSelected: (([EnginePeer], [EnginePeer.Id: EnginePeer], NSAttributedString, AttachmentTextInputPanelSendMode, ChatInterfaceForwardOptionsState?, ChatSendMessageActionSheetController.SendParameters?) -> Void)?
    private let filter: ChatListNodePeersFilter
    private let forumPeerId: (id: EnginePeer.Id, isMonoforum: Bool)?
    private let selectForumThreads: Bool
    private let topPeers: [ChatListNodeTopPeer]
    private let excludedPeerIds: Set<EnginePeer.Id>
    
    private let attemptSelection: ((EnginePeer, Int64?, ChatListDisabledPeerReason) -> Void)?
    private let createNewGroup: (() -> Void)?
    
    public var inProgress: Bool = false {
        didSet {
            if self.inProgress != oldValue {
                if self.isNodeLoaded {
                    self.peerSelectionNode.inProgress = self.inProgress
                }
                
                if self.inProgress {
                    self.navigationItem.rightBarButtonItem = UIBarButtonItem(customDisplayNode: ProgressNavigationButtonNode(color: self.presentationData.theme.rootController.navigationBar.controlColor))
                } else {
                    self.navigationItem.rightBarButtonItem = nil
                }
            }
        }
    }
    
    public var customDismiss: (() -> Void)?
    public var didDisappear: (() -> Void)?
    
    private var peerSelectionNode: PeerSelectionControllerNode {
        return super.displayNode as! PeerSelectionControllerNode
    }
    
    let openMessageFromSearchDisposable: MetaDisposable = MetaDisposable()
    private let forumPrivacyLookup = MetaDisposable()
    private var scopedSelectionIntent = UUID()
    
    private let _ready = Promise<Bool>()
    override public var ready: Promise<Bool> {
        return self._ready
    }
    
    private let hasChatListSelector: Bool
    private let hasContactSelector: Bool
    private let hasFilters: Bool
    private let hasGlobalSearch: Bool
    private let pretendPresentedInModal: Bool
    private let forwardedMessageIds: [EngineMessage.Id]
    private let hasTypeHeaders: Bool
    private let requestPeerType: [ReplyMarkupButtonRequestPeerType]?
    private let showPeerTypeRequirements: Bool
    let multipleSelectionLimit: Int32?
    private let hasCreation: Bool
    let immediatelySwitchToContacts: Bool
    let immediatelyActivateMultipleSelection: Bool
    
    override public var _presentedInModal: Bool {
        get {
            if self.pretendPresentedInModal {
                return true
            } else {
                return super._presentedInModal
            }
        } set(value) {
            if !self.pretendPresentedInModal {
                super._presentedInModal = value
            }
        }
    }
    
    private(set) var titleView: CounterControllerTitleView?
    private var searchContentNode: NavigationBarSearchContentNode?
    var tabContainerNode: ChatListFilterTabContainerNode?
    private var tabContainerData: ([ChatListFilterTabEntry], Bool, Int32?)?
    
    private let filterDisposable = MetaDisposable()
    
    private var validLayout: ContainerViewLayout?
    
    /// `PeerSelectionControllerNode.pinnedHeaderDisplayFractionUpdated`'s last value, and the bar's colour made of it.
    private var pinnedHeaderDisplayFraction: CGFloat = 0.0
    private var navigationBarEdgeEffectColor: UIColor?
    
    public init(_ params: PeerSelectionControllerParams) {
        self.context = params.context
        self.filter = params.filter
        self.forumPeerId = params.forumPeerId
        self.hasFilters = params.hasFilters
        self.hasChatListSelector = params.hasChatListSelector
        self.hasContactSelector = params.hasContactSelector
        self.hasGlobalSearch = params.hasGlobalSearch
        self.presentationData = params.updatedPresentationData?.initial ?? params.context.sharedContext.currentPresentationData.with { $0 }
        self.attemptSelection = params.attemptSelection
        self.createNewGroup = params.createNewGroup
        self.pretendPresentedInModal = params.pretendPresentedInModal
        self.forwardedMessageIds = params.forwardedMessageIds
        self.hasTypeHeaders = params.hasTypeHeaders
        self.selectForumThreads = params.selectForumThreads
        self.requestPeerType = params.requestPeerType
        self.showPeerTypeRequirements = params.showPeerTypeRequirements
        self.hasCreation = params.hasCreation
        self.immediatelySwitchToContacts = params.immediatelySwitchToContacts
        self.immediatelyActivateMultipleSelection = params.immediatelyActivateMultipleSelection
        self.multipleSelectionLimit = params.multipleSelectionLimit
        var topPeers: [ChatListNodeTopPeer] = []
        if let (channel, monoforum) = params.channelDirectMessages {
            topPeers.append(.channelDirectMessages(channel: channel, monoforum: monoforum))
        }
        topPeers.append(contentsOf: params.suggestedPeers.map(ChatListNodeTopPeer.peer))
        self.topPeers = topPeers
        self.excludedPeerIds = params.excludedPeerIds
        
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))
        
        self._hasGlassStyle = true
        
        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        
        self.customTitle = params.title
        
        if let peerTypes = params.requestPeerType {
            if peerTypes.count == 1, let peerType = peerTypes.first {
                switch peerType {
                case let .user(user):
                    if let isBot = user.isBot, isBot {
                        self.customTitle = self.presentationData.strings.RequestPeer_ChooseBotTitle
                    } else {
                        self.customTitle = self.presentationData.strings.RequestPeer_ChooseUserTitle
                    }
                case .group:
                    self.customTitle = self.presentationData.strings.RequestPeer_ChooseGroupTitle
                case .channel:
                    self.customTitle = self.presentationData.strings.RequestPeer_ChooseChannelTitle
                case .createBot:
                    break
                }
            } else {
                self.customTitle = self.presentationData.strings.ChatImport_Title
            }
        }
        
        if let maxCount = params.multipleSelectionLimit {
            self.titleView = CounterControllerTitleView(theme: self.presentationData.theme, titleFontSize: self.presentationData.listsFontSize.baseDisplaySize)
            self.titleView?.title = CounterControllerTitle(title: self.customTitle ?? self.presentationData.strings.Conversation_ForwardTitle, counter: "0/\(maxCount)")
            self.navigationItem.titleView = self.titleView
        } else {
            self.title = self.customTitle ?? self.presentationData.strings.Conversation_ForwardTitle
        }
        
        if params.forumPeerId == nil {
            self.navigationPresentation = .modal
        }
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)
        
        self.scrollToTop = { [weak self] in
            if let strongSelf = self {
                if let searchContentNode = strongSelf.searchContentNode {
                    searchContentNode.updateExpansionProgress(1.0, animated: true)
                }
                strongSelf.peerSelectionNode.scrollToTop()
            }
        }
        
        self.presentationDataDisposable = ((params.updatedPresentationData?.signal ?? self.context.sharedContext.presentationData)
        |> deliverOnMainQueue).start(next: { [weak self] presentationData in
            if let strongSelf = self {
                let previousTheme = strongSelf.presentationData.theme
                let previousStrings = strongSelf.presentationData.strings
                
                strongSelf.presentationData = presentationData
                
                if previousTheme !== presentationData.theme || previousStrings !== presentationData.strings {
                    strongSelf.updateThemeAndStrings()
                }
            }
        })
        
        self.searchContentNode = NavigationBarSearchContentNode(theme: self.presentationData.theme, placeholder: self.presentationData.strings.Common_Search, activate: { [weak self] in
            self?.activateSearch()
        })
        self.navigationBar?.setContentNode(self.searchContentNode, animated: false)
        
        if params.immediatelyActivateMultipleSelection {
            Queue.mainQueue().after(0.1) {
                self.beginSelection()
            }
        } else if params.multipleSelection {
            self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Select, style: .plain, target: self, action: #selector(self.beginSelection))
        }
        
        if params.hasFilters {
            self._ready.set(.never())
            
            self.tabContainerNode = ChatListFilterTabContainerNode(context: self.context)
            self.reloadFilters()
            
            self.peerSelectionNode.mainContainerNode?.currentItemFilterUpdated = { [weak self] filter, fraction, transition, force in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.peerSelectionNode.bindSelectedChatSource()
                guard let layout = strongSelf.validLayout else {
                    return
                }
                guard let tabContainerData = strongSelf.tabContainerData else {
                    return
                }
                if force {
                    strongSelf.tabContainerNode?.cancelAnimations()
                }
                if let tabContainerNode = strongSelf.tabContainerNode {
                    tabContainerNode.update(size: CGSize(width: peerSelectionTabBand(layout).width, height: 44.0), sideInset: peerSelectionTabBand(layout).sideInset, filters: tabContainerData.0, selectedFilter: filter, isReordering: false, isEditing: false, canReorderAllChats: false, filtersLimit: tabContainerData.2, transitionFraction: fraction, presentationData: strongSelf.presentationData, transition: transition)
                }
            }
            
            self.tabContainerNode?.tabSelected = { [weak self] id, isDisabled in
                guard let strongSelf = self else {
                    return
                }
                if isDisabled {
                    let context = strongSelf.context
                    var replaceImpl: ((ViewController) -> Void)?
                    let controller = context.sharedContext.makePremiumLimitController(context: context, subject: .folders, count: strongSelf.tabContainerNode?.filtersCount ?? 0, forceDark: false, cancel: {}, action: {
                        let controller = context.sharedContext.makePremiumIntroController(context: context, source: .folders, forceDark: false, dismissed: nil)
                        replaceImpl?(controller)
                        return true
                    })
                    replaceImpl = { [weak controller] c in
                        controller?.replace(with: c)
                    }
                    strongSelf.peerSelectionNode.pushedController = controller
                    strongSelf.push(controller)
                } else {
                    strongSelf.selectTab(id: id)
                }
            }
        }
    }
    
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.openMessageFromSearchDisposable.dispose()
        self.forumPrivacyLookup.dispose()
        self.presentationDataDisposable?.dispose()
        self.filterDisposable.dispose()
    }
    
    private func updateThemeAndStrings() {
        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self.updateNavigationBarPresentationData(force: true, transition: .immediate)
        self.searchContentNode?.updateThemeAndPlaceholder(theme: self.presentationData.theme, placeholder: self.presentationData.strings.Common_Search)
        self.title = self.customTitle ?? self.presentationData.strings.Conversation_ForwardTitle
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)
        self.peerSelectionNode.updatePresentationData(self.presentationData)
    }

    /// The bar takes the pinned chats' colour while they are under it, as the chat list's header does
    /// (`ChatListNavigationBar`): a forward picker lists chats as the chat list's rows, pinned ones on their own background.
    private func updateNavigationBarPresentationData(force: Bool, transition: ContainedViewLayoutTransition) {
        let theme = self.presentationData.theme
        let edgeEffectColor = theme.list.plainBackgroundColor.mixedWith(theme.chatList.pinnedItemBackgroundColor, alpha: self.pinnedHeaderDisplayFraction)
        if !force, let navigationBarEdgeEffectColor = self.navigationBarEdgeEffectColor, navigationBarEdgeEffectColor.isEqual(edgeEffectColor) {
            return
        }
        self.navigationBarEdgeEffectColor = edgeEffectColor
        self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: self.presentationData, hideBackground: false, hideBadge: false, edgeEffectColor: edgeEffectColor), transition: transition)
    }

    func setSafeSelectionTitle(_ count: Int?) {
        guard let limit = self.multipleSelectionLimit, let previous = self.titleView else { return }
        if count == nil {
            guard previous.title.counter != nil else { return }
            previous.isHidden = true
            previous.accessibilityElementsHidden = true
            // A counter can retain animated subtitles and tint snapshots.
            let fresh = CounterControllerTitleView(theme: self.presentationData.theme, titleFontSize: self.presentationData.listsFontSize.baseDisplaySize)
            fresh.title = CounterControllerTitle(title: previous.title.title, counter: nil)
            self.titleView = fresh
            self.navigationItem.titleView = fresh
        } else if let count {
            previous.title = CounterControllerTitle(title: previous.title.title, counter: "\(count)/\(limit)")
        }
    }

    private func pushSelectionChild(_ child: ViewController, valid: (() -> Bool)?, upstreamLease: DeviceContactPresentationLease? = nil) {
        if let valid {
            guard valid(), let navigation = self.navigationController as? NavigationController else { return }
            let lease = self.peerSelectionNode.makePresentationLease(valid)
            if let upstreamLease, !upstreamLease.ownDerived(lease) { return }
            guard lease.ownPushed(child, navigation: navigation) else { return }
            self.peerSelectionNode.pushedController = child
            navigation.pushViewController(child, animated: false, completion: {})
        } else {
            self.peerSelectionNode.pushedController = child
            self.push(child)
        }
    }

    private func openPeerForSelection(_ peer: EnginePeer, threadId: Int64?, valid: (() -> Bool)? = nil, upstreamLease: DeviceContactPresentationLease? = nil) {
        guard valid?() != false, let peerSelected = self.peerSelected else {
            return
        }

        if case .community = peer, threadId == nil, self.selectForumThreads {
            guard let valid, valid() else { return }
            let selectionOptions = CommunityPeerSelectionOptions(
                filter: self.filter,
                requestPeerType: self.requestPeerType,
                excludedPeerIds: self.excludedPeerIds,
                originValid: valid,
                selectPeer: { [weak self] selectedPeer, recipientLease in
                    let joint = { valid() && recipientLease.isCurrent }
                    guard joint() else { return }
                    if let upstreamLease, !upstreamLease.ownDerived(recipientLease) { return }
                    self?.openPeerForSelection(selectedPeer, threadId: nil, valid: joint, upstreamLease: recipientLease)
                },
                selectDisabledPeer: { [weak self] selectedPeer, reason, childValid in
                    guard valid(), childValid() else { return }
                    self?.attemptSelection?(selectedPeer, nil, reason)
                }
            )
            let controller = self.context.sharedContext.makeCommunityPeerSelectionScreen(
                context: self.context,
                communityId: peer.id,
                selectionOptions: selectionOptions
            )
            self.pushSelectionChild(controller, valid: valid, upstreamLease: upstreamLease)
            return
        }

        if case let .channel(peer) = peer, peer.isForumOrMonoForum, threadId == nil, self.selectForumThreads {
            guard let valid, valid() else { return }
            let mainPeer: Signal<EnginePeer?, NoError>
            let linked = peer.isMonoForum ? peer.linkedMonoforumId : nil
            if let linked {
                mainPeer = self.context.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: linked)
                )
            } else {
                mainPeer = .single(EnginePeer.channel(peer))
            }

            let resolve: (DeviceContactPresentationLease?) -> Void = { [weak self] aliasLease in
                guard let self else { return }
                let current = { valid() && aliasLease?.isCurrent != false }
                guard current() else { return }
                let _ = (mainPeer |> deliverOnMainQueue).startStandalone(next: { [weak self] mainPeer in
                    guard let self, current() else {
                        return
                    }
                    guard case let .channel(mainChannel) = mainPeer,
                          mainChannel.id == (peer.isMonoForum ? (peer.linkedMonoforumId ?? peer.id) : peer.id) else {
                        return
                    }

                    // A forum lists its topics; a channel's direct messages list their threads only for the channel's
                    // admins (`mainChannel` is then the channel), anyone else writes to the chat itself.
                    if !peer.isMonoForum || mainChannel.hasPermission(.manageDirect) {
                        let displayPeer = EnginePeer(mainChannel)

                        let controller = PeerSelectionControllerImpl(
                            PeerSelectionControllerParams(
                                context: self.context,
                                updatedPresentationData: nil,
                                filter: self.filter,
                                forumPeerId: (peer.id, peer.isMonoForum),
                                hasFilters: false,
                                hasChatListSelector: false,
                                hasContactSelector: false,
                                hasGlobalSearch: false,
                                title: displayPeer.compactDisplayTitle,
                                attemptSelection: { [weak self] peer, threadId, reason in guard current() else { return }; self?.attemptSelection?(peer, threadId, reason) },
                                createNewGroup: nil,
                                pretendPresentedInModal: false,
                                multipleSelection: false,
                                forwardedMessageIds: [],
                                hasTypeHeaders: false,
                                selectForumThreads: false,
                                excludedPeerIds: self.excludedPeerIds
                            )
                        )
                        controller.peerSelected = { peer, threadId in guard current() else { return }; peerSelected(peer, threadId) }
                        self.pushSelectionChild(controller, valid: current, upstreamLease: aliasLease ?? upstreamLease)
                    } else if current() {
                        peerSelected(.channel(peer), threadId)
                    }
                })
            }
            // A contact-origin or community-origin selection may not have represented
            // this linked main title. Bind it to an exact live recipient gate before
            // fetching or presenting that title, including after the origin leaves.
            if let linked {
                let ids: Set<EnginePeer.Id> = [peer.id, linked]
                let gate = ArchiveCandidateListGate(engine: self.context.engine)
                gate.start()
                self.forumPrivacyLookup.set((gate.decisions(for: ids) |> take(1)).start(next: { receipt in
                    guard valid(), let proof = gate.confirmedAction(receipt, peers: ids) else { return }
                    let lease = DeviceContactPresentationLease(valid: { valid() && proof() })
                    if let upstreamLease, !upstreamLease.ownDerived(lease) { return }
                    gate.setCovered = { [weak lease] covered in if covered { lease?.revoke() } }
                    resolve(lease)
                }))
            } else {
                resolve(upstreamLease)
            }
        } else {
            peerSelected(peer, threadId)
        }
    }
    
    override public func loadDisplayNode() {
        self.navigationBar?.secondaryContentHeight = 44.0 + 10.0
        var nodeFilter = self.filter
        if self.selectForumThreads {
            nodeFilter.insert(.includeCommunities)
        }
        
        self.displayNode = PeerSelectionControllerNode(
            context: self.context,
            controller: self,
            presentationData: self.presentationData,
            filter: nodeFilter,
            forumPeerId: self.forumPeerId,
            hasFilters: self.hasFilters,
            hasChatListSelector: self.hasChatListSelector,
            hasContactSelector: self.hasContactSelector,
            hasGlobalSearch: self.hasGlobalSearch,
            forwardedMessageIds: self.forwardedMessageIds,
            hasTypeHeaders: self.hasTypeHeaders,
            requestPeerType: self.requestPeerType,
            showPeerTypeRequirements: self.showPeerTypeRequirements,
            hasCreation: self.hasCreation,
            createNewGroup: self.createNewGroup,
            topPeers: self.topPeers,
            excludedPeerIds: self.excludedPeerIds,
            present: { [weak self] c, a in
                self?.present(c, in: .window(.root), with: a)
            },
            presentInGlobalOverlay: { [weak self] c, a in
                self?.presentInGlobalOverlay(c, with: a)
            },
            dismiss: { [weak self] in
                self?.presentingViewController?.dismiss(animated: false, completion: nil)
            }
        )
        
        self.peerSelectionNode.navigationBar = self.navigationBar
        
        self.peerSelectionNode.pinnedHeaderDisplayFractionUpdated = { [weak self] fraction, transition in
            guard let self else {
                return
            }
            self.pinnedHeaderDisplayFraction = fraction
            self.updateNavigationBarPresentationData(force: false, transition: transition)
        }
        
        self.peerSelectionNode.requestSend = { [weak self] peers, peerMap, text, mode, forwardOptionsState, messageEffect in
            self?.multiplePeersSelected?(peers, peerMap, text, mode, forwardOptionsState, messageEffect)
        }
        
        self.peerSelectionNode.requestDeactivateSearch = { [weak self] in
            self?.deactivateSearch()
        }
        
        self.peerSelectionNode.requestActivateSearch = { [weak self] in
            self?.activateSearch()
        }
        
        self.peerSelectionNode.requestOpenValidatedPeer = { [weak self] peer, threadId, search, issuingValid in
            guard let self, issuingValid() else { return }
            let intent = UUID()
            self.scopedSelectionIntent = intent
            self.forumPrivacyLookup.set(nil)
            self.peerSelectionNode.retireSelectionLeases()
            let valid = { [weak self] in self?.scopedSelectionIntent == intent && issuingValid() }
            if search {
                self.openMessageFromSearchDisposable.set((_internal_storedMessageFromSearchPeer(postbox: self.context.account.postbox, peer: peer)
                |> deliverOnMainQueue).start(completed: { [weak self] in
                    guard valid() else { return }
                    self?.openPeerForSelection(peer, threadId: threadId, valid: valid)
                }))
            } else {
                self.openPeerForSelection(peer, threadId: threadId, valid: valid)
            }
        }

        self.peerSelectionNode.requestOpenDisabledPeer = { [weak self] peer, threadId, reason in
            if let strongSelf = self {
                strongSelf.scopedSelectionIntent = UUID()
                strongSelf.forumPrivacyLookup.set(nil)
                strongSelf.peerSelectionNode.retireSelectionLeases()
                strongSelf.attemptSelection?(peer, threadId, reason)
            }
        }
        
        var isProcessingContentOffsetChanged = false
        self.peerSelectionNode.contentOffsetChanged = { [weak self] offset in
            if isProcessingContentOffsetChanged {
                return
            }
            isProcessingContentOffsetChanged = true
            if let strongSelf = self, let searchContentNode = strongSelf.searchContentNode {
                searchContentNode.updateListVisibleContentOffset(offset)
                isProcessingContentOffsetChanged = false
            }
        }
        
        self.peerSelectionNode.contentScrollingEnded = { [weak self] listView in
            if let strongSelf = self, let searchContentNode = strongSelf.searchContentNode {
                return fixNavigationSearchableListNodeScrolling(listView, searchNode: searchContentNode)
            } else {
                return false
            }
        }
        
        self.displayNodeDidLoad()
        
        if !self.hasFilters {
            self._ready.set(self.peerSelectionNode.ready)
        }
    }
    
    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        
        self.didDisappear?()
    }
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        self.peerSelectionNode.mainContainerNode?.updateEnableAdjacentFilterLoading(true)
    }
    
    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        self.validLayout = layout
        
        super.containerLayoutUpdated(layout, transition: transition)
        
        self.peerSelectionNode.containerLayoutUpdated(layout, navigationBarHeight: self.cleanNavigationHeight, actualNavigationBarHeight: self.navigationLayout(layout: layout).navigationFrame.maxY, transition: transition)
        
        if let tabContainerNode = self.tabContainerNode, let mainContainerNode = self.peerSelectionNode.mainContainerNode {
            let tabContainerOffset: CGFloat = 0.0
            let navigationBarHeight = self.navigationBar?.frame.maxY ?? 0.0
            transition.updateFrame(node: tabContainerNode, frame: CGRect(origin: CGPoint(x: peerSelectionTabBand(layout).x, y: navigationBarHeight - self.additionalNavigationBarHeight - 44.0 - 8.0 + tabContainerOffset), size: CGSize(width: peerSelectionTabBand(layout).width, height: 44.0)))
            tabContainerNode.update(size: CGSize(width: peerSelectionTabBand(layout).width, height: 44.0), sideInset: peerSelectionTabBand(layout).sideInset, filters: self.tabContainerData?.0 ?? [], selectedFilter: mainContainerNode.currentItemFilter, isReordering: false, isEditing: false, canReorderAllChats: false, filtersLimit: self.tabContainerData?.2, transitionFraction: mainContainerNode.transitionFraction, presentationData: self.presentationData, transition: .animated(duration: 0.4, curve: .spring))
        }
    }
    
    @objc private func beginSelection() {
        self.navigationItem.rightBarButtonItem = nil
        self.peerSelectionNode.beginSelection()
    }
    
    @objc func cancelPressed() {
        if let customDismiss = self.customDismiss {
            customDismiss()
        } else {
            self.dismiss()
        }
    }
    
    private func activateSearch() {
        if self.displayNavigationBar {
            if let scrollToTop = self.scrollToTop {
                scrollToTop()
            }
            if let searchContentNode = self.searchContentNode {
                self.peerSelectionNode.activateSearch(placeholderNode: searchContentNode.placeholderNode)
            }
            self.setDisplayNavigationBar(false, transition: .animated(duration: 0.5, curve: .spring))
        }
    }
    
    private func deactivateSearch() {
        if !self.displayNavigationBar {
            if let searchContentNode = self.searchContentNode {
                self.peerSelectionNode.deactivateSearch(placeholderNode: searchContentNode.placeholderNode)
            }
        }
    }
    
    private var initializedFilters = false
    private(set) var chatListFiltersNonEmpty: Bool = false
    
    private func reloadFilters(firstUpdate: (() -> Void)? = nil) {
        let filterItems = chatListFilterItems(context: self.context)
        var notifiedFirstUpdate = false
        self.filterDisposable.set((combineLatest(queue: .mainQueue(),
            filterItems,
            self.context.account.postbox.peerView(id: self.context.account.peerId),
            self.context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false))
        )
        |> deliverOnMainQueue).start(next: { [weak self] countAndFilterItems, peerView, limits in
            guard let strongSelf = self else {
                return
            }
            
            let isPremium = peerView.peers[peerView.peerId]?.isPremium
            
            let (_, items) = countAndFilterItems
            var filterItems: [ChatListFilterTabEntry] = []
            
            for (filter, unreadCount, hasUnmutedUnread) in items {
                switch filter {
                    case .allChats:
                        if let isPremium = isPremium, !isPremium && filterItems.count > 0 {
                            filterItems.insert(.all(unreadCount: 0), at: 0)
                        } else {
                            filterItems.append(.all(unreadCount: 0))
                        }
                    case let .filter(id, title, _, _):
                        filterItems.append(.filter(id: id, text: title, unread: ChatListFilterTabEntryUnreadCount(value: unreadCount, hasUnmuted: hasUnmutedUnread)))
                }
            }
            
            let resolvedItems = filterItems
        
            var wasEmpty = false
            if let tabContainerData = strongSelf.tabContainerData {
                wasEmpty = tabContainerData.0.count <= 1 || tabContainerData.1
            } else {
                wasEmpty = true
            }
   
            var selectedEntryId = !strongSelf.initializedFilters ? .all : (strongSelf.peerSelectionNode.mainContainerNode?.currentItemFilter ?? .all)
            var resetCurrentEntry = false
            if !resolvedItems.contains(where: { $0.id == selectedEntryId }) {
                resetCurrentEntry = true
                if let tabContainerData = strongSelf.tabContainerData {
                    var found = false
                    if let index = tabContainerData.0.firstIndex(where: { $0.id == selectedEntryId }) {
                        // The tabs before the removed one, nearest first. `0 ..< index - 1` skipped the nearest and,
                        // for the first tab, was a reversed range that trapped (build 4374, 30 Oct).
                        for i in (0 ..< index).reversed() {
                            if resolvedItems.contains(where: { $0.id == tabContainerData.0[i].id }) {
                                selectedEntryId = tabContainerData.0[i].id
                                found = true
                                break
                            }
                        }
                    }
                    if !found {
                        selectedEntryId = .all
                    }
                } else {
                    selectedEntryId = .all
                }
            }
            let filtersLimit = isPremium == false ? limits.maxFoldersCount : nil
            strongSelf.tabContainerData = (resolvedItems, false, filtersLimit)
            var availableFilters: [ChatListContainerNodeFilter] = []
            var hasAllChats = false
            for item in items {
                switch item.0 {
                    case .allChats:
                        hasAllChats = true
                        if let isPremium = isPremium, !isPremium && availableFilters.count > 0 {
                            availableFilters.insert(.all, at: 0)
                        } else {
                            availableFilters.append(.all)
                        }
                    case .filter:
                        availableFilters.append(.filter(item.0))
                }
            }
            if !hasAllChats {
                availableFilters.insert(.all, at: 0)
            }
            strongSelf.peerSelectionNode.mainContainerNode?.updateAvailableFilters(availableFilters, limit: filtersLimit)
            
            if let mainContainerNode = strongSelf.peerSelectionNode.mainContainerNode {
                if isPremium == nil && items.isEmpty {
                    strongSelf.ready.set(mainContainerNode.currentItemNode.ready)
                } else if !strongSelf.initializedFilters {
                    if selectedEntryId != mainContainerNode.currentItemFilter {
                        // Weak: the completion is held by the container's pending item until that item is
                        // ready, so a strong capture of the container is a cycle if it never becomes ready.
                        mainContainerNode.switchToFilter(id: selectedEntryId, animated: false, completion: { [weak self, weak mainContainerNode] in
                            if let strongSelf = self, let mainContainerNode {
                                strongSelf.ready.set(mainContainerNode.currentItemNode.ready)
                            }
                        })
                    } else {
                        strongSelf.ready.set(mainContainerNode.currentItemNode.ready)
                    }
                    strongSelf.initializedFilters = true
                }
            }
            
            let isEmpty = resolvedItems.count <= 1
            
            strongSelf.chatListFiltersNonEmpty = !isEmpty
            if wasEmpty != isEmpty, strongSelf.displayNavigationBar {
                strongSelf.navigationBar?.setSecondaryContentNode(isEmpty ? nil : strongSelf.tabContainerNode, animated: false)
            }
            
            if let layout = strongSelf.validLayout {
                if wasEmpty != isEmpty {
                    strongSelf.containerLayoutUpdated(layout, transition: .immediate)
                } else if let tabContainerNode = strongSelf.tabContainerNode {
                    tabContainerNode.update(size: CGSize(width: peerSelectionTabBand(layout).width, height: 44.0), sideInset: peerSelectionTabBand(layout).sideInset, filters: resolvedItems, selectedFilter: selectedEntryId, isReordering: false, isEditing: false, canReorderAllChats: false, filtersLimit: filtersLimit, transitionFraction: 0.0, presentationData: strongSelf.presentationData, transition: .animated(duration: 0.4, curve: .spring))
                }
            }
            
            if !notifiedFirstUpdate {
                notifiedFirstUpdate = true
                firstUpdate?()
            }
            
            if resetCurrentEntry {
                //strongSelf.selectTab(id: selectedEntryId)
            }
        }))
    }
    
    private func selectTab(id: ChatListFilterTabEntryId) {
        let _ = (self.context.engine.peers.currentChatListFilters()
        |> deliverOnMainQueue).start(next: { [weak self] filters in
            guard let strongSelf = self else {
                return
            }
            let updatedFilter: ChatListFilter?
            switch id {
            case .all:
                updatedFilter = nil
            case let .filter(id):
                var found = false
                var foundValue: ChatListFilter?
                for filter in filters {
                    if filter.id == id {
                        foundValue = filter
                        found = true
                        break
                    }
                }
                if found {
                    updatedFilter = foundValue
                } else {
                    updatedFilter = nil
                }
            }
            if strongSelf.peerSelectionNode.mainContainerNode?.currentItemNode.chatListFilter?.id == updatedFilter?.id {
                strongSelf.scrollToTop?()
            } else {
                strongSelf.peerSelectionNode.mainContainerNode?.switchToFilter(id: updatedFilter.flatMap { .filter($0.id) } ?? .all)
            }
        })
    }
    
    override public func dismiss(completion: (() -> Void)? = nil) {
        guard let navigationController = self.navigationController as? NavigationController else {
            return
        }
        var viewControllers = navigationController.viewControllers
        viewControllers.removeAll(where: { $0 === self })
        if let pushedController = self.peerSelectionNode.pushedController {
            viewControllers.removeAll(where: { $0 === pushedController })
        }
        navigationController.setViewControllers(viewControllers, animated: true)
    }
}

/// Where the folder tabs go: across the full width with the side safe inset as their inset, or, when the insets
/// differ (iPhone Duo's side strip, whose top corner holds the status corner), in the band between them.
private func peerSelectionTabBand(_ layout: ContainerViewLayout) -> (x: CGFloat, width: CGFloat, sideInset: CGFloat) {
    if layout.safeInsets.left == layout.safeInsets.right {
        return (0.0, layout.size.width, layout.safeInsets.left)
    }
    return (layout.safeInsets.left, layout.size.width - layout.safeInsets.left - layout.safeInsets.right, 0.0)
}
