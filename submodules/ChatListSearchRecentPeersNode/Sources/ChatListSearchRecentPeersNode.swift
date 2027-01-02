import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import MergeLists
import HorizontalPeerItem
import ListSectionHeaderNode
import ContextUI
import AccountContext
import TelegramUIPreferences
import AnimationCache
import MultiAnimationRenderer
import Postbox

private func calculateItemCustomWidth(width: CGFloat) -> CGFloat {
    let itemInsets = UIEdgeInsets(top: 0.0, left: 6.0, bottom: 0.0, right: 6.0)
    let minimalItemWidth: CGFloat = width > 301.0 ? 70.0 : 60.0
    let effectiveWidth1 = width - 12.0 - 12.0
    let effectiveWidth = width - itemInsets.left - itemInsets.right
    
    let itemsPerRow = Int(effectiveWidth1 / minimalItemWidth)
    let itemWidth = floor(effectiveWidth1 / CGFloat(itemsPerRow))
    
    let itemsInRow = Int(effectiveWidth / itemWidth)
    let itemsInRowWidth = CGFloat(itemsInRow) * itemWidth
    let remainingWidth = max(0.0, effectiveWidth - itemsInRowWidth)
    
    let itemSpacing = floorToScreenPixels(remainingWidth / CGFloat(itemsInRow + 1))
    
    return itemWidth + itemSpacing
}

private struct ChatListSearchRecentPeersEntry: Comparable, Identifiable {
    let index: Int
    let peer: EnginePeer
    let presence: EnginePeer.Presence?
    let unreadBadge: (Int32, Bool)?
    let theme: PresentationTheme
    let strings: PresentationStrings
    let itemCustomWidth: CGFloat?
    var stableId: EnginePeer.Id {
        return self.peer.id
    }
    
    static func ==(lhs: ChatListSearchRecentPeersEntry, rhs: ChatListSearchRecentPeersEntry) -> Bool {
        if lhs.index != rhs.index {
            return false
        }
        if lhs.itemCustomWidth != rhs.itemCustomWidth {
            return false
        }
        if lhs.peer != rhs.peer {
            return false
        }
        if lhs.presence != rhs.presence {
            return false
        }
        if lhs.unreadBadge?.0 != rhs.unreadBadge?.0 {
            return false
        }
        if lhs.unreadBadge?.1 != rhs.unreadBadge?.1 {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        return true
    }
    
    static func <(lhs: ChatListSearchRecentPeersEntry, rhs: ChatListSearchRecentPeersEntry) -> Bool {
        return lhs.index < rhs.index
    }
    
    func item(
        accountPeerId: EnginePeer.Id,
        stateManager: AccountStateManager,
        energyUsageSettings: EnergyUsageSettings,
        contentSettings: ContentSettings,
        animationCache: AnimationCache,
        animationRenderer: MultiAnimationRenderer,
        resolveInlineStickers: @escaping ([Int64]) -> Signal<[Int64: TelegramMediaFile], NoError>,
        mode: HorizontalPeerItemMode,
        peerSelected: @escaping (EnginePeer) -> Void,
        peerContextAction: @escaping (EnginePeer, ASDisplayNode, ContextGesture?, CGPoint?) -> Void,
        isPeerSelected: @escaping (EnginePeer.Id) -> Bool
    ) -> ListViewItem {
        return HorizontalPeerItem(
            theme: self.theme,
            strings: self.strings,
            mode: mode,
            accountPeerId: accountPeerId,
            stateManager: stateManager,
            energyUsageSettings: energyUsageSettings,
            contentSettings: contentSettings,
            animationCache: animationCache,
            animationRenderer: animationRenderer,
            resolveInlineStickers: resolveInlineStickers,
            peer: self.peer,
            presence: self.presence,
            unreadBadge: self.unreadBadge,
            action: peerSelected,
            contextAction: { peer, node, gesture, location in
                peerContextAction(peer, node, gesture, location)
            },
            isPeerSelected: isPeerSelected,
            customWidth: self.itemCustomWidth
        )
    }
}

/// Exact loaded carousel destinations only: include every user identity represented
/// by a secret chat or its linked direct-message alias. No archive scan.
private struct PickerRecentProjection: Equatable {
    let identities: [Set<EnginePeer.Id>]
    init(_ peers: [EnginePeer]) { self.identities = peers.map(peerSelectionPrivacyCandidateIds) }
    var candidates: Set<EnginePeer.Id> { self.identities.reduce(into: []) { $0.formUnion($1) } }
    func visible(_ peers: [EnginePeer], hidden: Set<EnginePeer.Id>) -> [EnginePeer] {
        guard peers.count == self.identities.count else { return [] }
        return zip(peers, self.identities).compactMap { peer, ids in
            guard ids == peerSelectionPrivacyCandidateIds(peer), ids.isDisjoint(with: hidden) else { return nil }
            return peer
        }
    }
}

/// Raw top-peer and hydrated peer-view producers both stamp before a queue hop.
private final class PickerRecentSource {
    private struct Roster {
        let projection: PickerRecentProjection
        let stamp: ArchiveCandidateSourceEpoch.Stamp
        let memberEpoch: ArchiveCandidateSourceEpoch
        var member: (PickerRecentProjection, ArchiveCandidateSourceEpoch.Stamp)?
    }
    private let rosterEpoch = ArchiveCandidateSourceEpoch()
    private let current = Atomic<Roster?>(value: nil)
    var invalidated: (() -> Void)?

    static func accepts(_ recent: RecentPeers, picker: Bool) -> Bool {
        if case .disabled = recent { return picker }
        return true
    }

    func recordRoster(_ peers: [EnginePeer]) -> ArchiveCandidateSourceEpoch.Stamp {
        let projection = PickerRecentProjection(peers)
        var changed = false
        let value = self.current.modify { previous in
            if let previous, previous.projection == projection { return previous }
            changed = true
            let stamp = self.rosterEpoch.advance()
            return Roster(projection: projection, stamp: stamp, memberEpoch: ArchiveCandidateSourceEpoch(boundTo: stamp), member: nil)
        }!
        if changed { self.notifyInvalidation() }
        return value.stamp
    }

    func recordMembers(_ peers: [EnginePeer], roster: ArchiveCandidateSourceEpoch.Stamp) -> ArchiveCandidateSourceEpoch.Stamp? {
        let projection = PickerRecentProjection(peers)
        var result: ArchiveCandidateSourceEpoch.Stamp?
        var changed = false
        _ = self.current.modify { current in
            guard var current, current.stamp == roster, roster.isCurrent else { return current }
            if let member = current.member, member.0 == projection {
                result = member.1
                return current
            }
            changed = true
            let stamp = current.memberEpoch.advance()
            current.member = (projection, stamp)
            result = stamp
            return current
        }
        if changed { self.notifyInvalidation() }
        return result
    }

    private func notifyInvalidation() {
        Queue.mainQueue().async { [weak self] in self?.invalidated?() }
    }
}

private struct ChatListSearchRecentNodeTransition {
    let deletions: [ListViewDeleteItem]
    let insertions: [ListViewInsertItem]
    let updates: [ListViewUpdateItem]
    let firstTime: Bool
    let animated: Bool
}

private func preparedRecentPeersTransition(
    accountPeerId: EnginePeer.Id,
    stateManager: AccountStateManager,
    energyUsageSettings: EnergyUsageSettings,
    contentSettings: ContentSettings,
    animationCache: AnimationCache,
    animationRenderer: MultiAnimationRenderer,
    resolveInlineStickers: @escaping ([Int64]) -> Signal<[Int64: TelegramMediaFile], NoError>,
    mode: HorizontalPeerItemMode,
    peerSelected: @escaping (EnginePeer) -> Void,
    peerContextAction: @escaping (EnginePeer, ASDisplayNode, ContextGesture?, CGPoint?) -> Void,
    isPeerSelected: @escaping (EnginePeer.Id) -> Bool,
    share: Bool = false,
    from fromEntries: [ChatListSearchRecentPeersEntry],
    to toEntries: [ChatListSearchRecentPeersEntry],
    firstTime: Bool,
    animated: Bool
) -> ChatListSearchRecentNodeTransition {
    let (deleteIndices, indicesAndItems, updateIndices) = mergeListsStableWithUpdates(leftList: fromEntries, rightList: toEntries)
    
    let deletions = deleteIndices.map { ListViewDeleteItem(index: $0, directionHint: nil) }
    let insertions = indicesAndItems.map { ListViewInsertItem(index: $0.0, previousIndex: $0.2, item: $0.1.item(
        accountPeerId: accountPeerId,
        stateManager: stateManager,
        energyUsageSettings: energyUsageSettings,
        contentSettings: contentSettings,
        animationCache: animationCache,
        animationRenderer: animationRenderer,
        resolveInlineStickers: resolveInlineStickers,
        mode: mode,
        peerSelected: peerSelected,
        peerContextAction: peerContextAction,
        isPeerSelected: isPeerSelected
    ), directionHint: .Down) }
    let updates = updateIndices.map { ListViewUpdateItem(index: $0.0, previousIndex: $0.2, item: $0.1.item(
        accountPeerId: accountPeerId,
        stateManager: stateManager,
        energyUsageSettings: energyUsageSettings,
        contentSettings: contentSettings,
        animationCache: animationCache,
        animationRenderer: animationRenderer,
        resolveInlineStickers: resolveInlineStickers,
        mode: mode,
        peerSelected: peerSelected,
        peerContextAction: peerContextAction,
        isPeerSelected: isPeerSelected
    ), directionHint: nil) }
    
    return ChatListSearchRecentNodeTransition(deletions: deletions, insertions: insertions, updates: updates, firstTime: firstTime, animated: animated)
}

public final class ChatListSearchRecentPeersNode: ASDisplayNode {
    private var theme: PresentationTheme
    private var strings: PresentationStrings
    private let themeAndStringsPromise: Promise<(PresentationTheme, PresentationStrings)>
    private let mode: HorizontalPeerItemMode
    private let listView: ListView
    private let pickerGate: ArchiveCandidateListGate?
    private var pickerInputStamp: ArchiveCandidateSourceEpoch.Stamp?
    private let share: Bool
    
    private let peerSelected: (EnginePeer) -> Void
    private let peerContextAction: (EnginePeer, ASDisplayNode, ContextGesture?, CGPoint?) -> Void
    private let isPeerSelected: (EnginePeer.Id) -> Bool
    
    private let disposable = MetaDisposable()
    private let itemCustomWidthValuePromise: ValuePromise<CGFloat?> = ValuePromise(nil, ignoreRepeated: true)

    private var items: [ListViewItem] = []
    private var queuedTransitions: [(ChatListSearchRecentNodeTransition, ArchiveCandidateListGate.Receipt?)] = []
    
    private let ready = Promise<Bool>()
    private var didSetReady: Bool = false
    public var isReady: Signal<Bool, NoError> {
        return self.ready.get()
    }
    
    public init(
        accountId: Int64,
        accountPeerId: EnginePeer.Id,
        stateManager: AccountStateManager,
        energyUsageSettings: EnergyUsageSettings,
        contentSettings: ContentSettings,
        animationCache: AnimationCache,
        animationRenderer: MultiAnimationRenderer,
        resolveInlineStickers: @escaping ([Int64]) -> Signal<[Int64: TelegramMediaFile], NoError>,
        theme: PresentationTheme,
        mode: HorizontalPeerItemMode,
        strings: PresentationStrings,
        peerSelected: @escaping (EnginePeer) -> Void, peerContextAction: @escaping (EnginePeer, ASDisplayNode, ContextGesture?, CGPoint?) -> Void, isPeerSelected: @escaping (EnginePeer.Id) -> Bool, share: Bool = false,
        peerFilter: ((EnginePeer) -> Bool)? = nil,
        displayUnreadBadges: Bool = true,
        pickerContext: AccountContext? = nil)
    {
        self.theme = theme
        self.strings = strings
        self.themeAndStringsPromise = Promise((self.theme, self.strings))
        self.mode = mode
        self.share = share
        self.peerSelected = peerSelected
        self.peerContextAction = peerContextAction
        self.isPeerSelected = isPeerSelected
        
        self.pickerGate = pickerContext.map { ArchiveCandidateListGate(engine: $0.engine) }
        self.listView = ListViewImpl()
        self.listView.preloadPages = false
        self.listView.transform = CATransform3DMakeRotation(-CGFloat.pi / 2.0, 0.0, 0.0, 1.0)
        self.listView.accessibilityPageScrolledString = { row, count in
            return strings.VoiceOver_ScrollStatus(row, count).string
        }
        
        super.init()
        
        self.addSubnode(self.listView)
        let pickerGate = self.pickerGate
        if let pickerGate {
            pickerGate.setCovered = { [weak self] covered in self?.setPickerCovered(covered) }
            pickerGate.start()
        }
        
        let peersDisposable = DisposableSet()
        
        typealias Recent = ([EnginePeer], [EnginePeer.Id: (Int32, Bool)], [EnginePeer.Id: EnginePeer.Presence])
        typealias Stamp = ArchiveCandidateSourceEpoch.Stamp
        typealias StampedRecent = (Recent, Stamp?)
        typealias DisplayInput = (Recent, CGFloat?, (PresentationTheme, PresentationStrings), ArchiveCandidateListGate.Receipt?)

        let pickerSource = pickerGate.map { _ in PickerRecentSource() }
        pickerSource?.invalidated = { [weak self] in
            // A superseded callback must not cover an already-fresh paint.
            guard let self, let stamp = self.pickerInputStamp, !stamp.isCurrent else { return }
            self.pickerInputStamp = nil
            self.pickerGate?.beginReplacement()
        }
        let selectedRecent = _internal_recentPeers(accountPeerId: accountPeerId, postbox: stateManager.postbox, includeArchived: true)
        |> filter { PickerRecentSource.accepts($0, picker: pickerSource != nil) }
        |> mapToSignal { recent -> Signal<([EnginePeer], Stamp?), NoError> in
            if let pickerSource {
                let peers: [EnginePeer]
                switch recent {
                case .disabled:
                    peers = []
                case let .peers(raw):
                    // contacts.getTopPeers is limited to 50. Stamp exactly the
                    // bounded identities before starting any further reads.
                    var seen = Set<EnginePeer.Id>()
                    peers = raw.prefix(50).filter { !$0.isDeleted && seen.insert($0.id).inserted }.map { EnginePeer($0) }.filter { peerFilter?($0) ?? true }
                }
                return .single((peers, pickerSource.recordRoster(peers)))
            }
            switch recent {
            case .disabled:
                return .single(([], nil))
            case let .peers(peers):
                return stateManager.postbox.transaction { transaction -> [EnginePeer] in
                    return peers.filter { !$0.isDeleted && (peerFilter?(EnginePeer($0)) ?? true) && !archiveSearchShouldHide(transaction: transaction, peerId: $0.id, accountId: accountId) }.map { EnginePeer($0) }
                }
                |> map { ($0, nil as Stamp?) }
            }
        }
        let recent: Signal<StampedRecent, NoError> = selectedRecent
        |> mapToSignal { peers, roster -> Signal<StampedRecent, NoError> in
            if peers.isEmpty {
                if let pickerSource, let roster {
                    guard let stamp = pickerSource.recordMembers([], roster: roster) else { return .complete() }
                    return .single((([], [:], [:]), stamp))
                }
                return .single((([], [:], [:]), nil))
            }
            // Only the picker consumes hydrated peer views on their producer
            // queue: stamps must invalidate before Main can service a stale tap.
            return combineLatest(queue: pickerSource == nil ? .mainQueue() : nil,
                peers.map { stateManager.postbox.peerView(id: $0.id) }
            )
            |> mapToSignal { peerViews -> Signal<StampedRecent, NoError> in
                let views = pickerSource == nil ? peerViews : peerViews.filter { peerView in
                    guard let peer = peerViewMainPeer(peerView) else { return false }
                    // The top-peer cache is a server correspondent list. A
                    // corrupt secret-chat ID that resolves only to its regular
                    // user must not bypass the actual original membership.
                    return peer.id == peerView.peerId && !peer.isDeleted && (peerFilter?(EnginePeer(peer)) ?? true)
                }
                let stamp: Stamp?
                if let pickerSource, let roster {
                    let represented = views.compactMap { peerViewMainPeer($0).map { EnginePeer($0) } }
                    guard let current = pickerSource.recordMembers(represented, roster: roster) else { return .complete() }
                    stamp = current
                } else {
                    stamp = nil
                }
                if pickerSource != nil && views.isEmpty { return .single((([], [:], [:]), stamp)) }
                return stateManager.postbox.combinedView(keys: views.map { item -> EngineRawPostboxViewKey in
                    let key = EngineRawPostboxViewKey.unreadCounts(items: [EngineRawUnreadMessageCountsItem.peer(id: item.peerId, handleThreads: true)])
                    return key
                })
                |> map { unreadViews -> [EnginePeer.Id: Int] in
                    var result: [EnginePeer.Id: Int] = [:]
                    for item in views {
                        let key = EngineRawPostboxViewKey.unreadCounts(items: [EngineRawUnreadMessageCountsItem.peer(id: item.peerId, handleThreads: true)])

                        if let view = unreadViews.views[key] as? EngineRawUnreadMessageCountsView {
                            result[item.peerId] = Int(view.count(for: .peer(id: item.peerId, handleThreads: true)) ?? 0)
                        } else {
                            result[item.peerId] = 0
                        }
                    }
                    return result
                }
                |> map { unreadCounts in
                    var peers: [EnginePeer] = []
                    var unread: [EnginePeer.Id: (Int32, Bool)] = [:]
                    var presences: [EnginePeer.Id: EnginePeer.Presence] = [:]
                    for peerView in views {
                        if let peer = peerViewMainPeer(peerView) {
                            var isMuted: Bool = false
                            if let notificationSettings = peerView.notificationSettings as? TelegramPeerNotificationSettings {
                                switch notificationSettings.muteState {
                                case .muted:
                                    isMuted = true
                                default:
                                    break
                                }
                            }

                            let unreadCount = unreadCounts[peerView.peerId]
                            if let unreadCount, unreadCount > 0 {
                                unread[peerView.peerId] = (Int32(unreadCount), isMuted)
                            }

                            if let presence = peerView.peerPresences[peer.id] {
                                presences[peer.id] = EnginePeer.Presence(presence)
                            }

                            peers.append(EnginePeer(peer))
                        }
                    }
                    return ((peers, unread, presences), stamp)
                }
            }
        }

        let previous: Atomic<[ChatListSearchRecentPeersEntry]> = Atomic(value: [])
        let firstTime:Atomic<Bool> = Atomic(value: true)
        let displayInput = combineLatest(queue: .mainQueue(), recent, self.itemCustomWidthValuePromise.get(), self.themeAndStringsPromise.get()) |> deliverOnMainQueue
        let renderedInput: Signal<DisplayInput, NoError>
        if let pickerGate {
            renderedInput = displayInput |> mapToSignal { [weak self] input, width, theme -> Signal<DisplayInput, NoError> in
                let (peers, stamp) = input
                guard let self, let stamp, stamp.isCurrent else { return .complete() }
                self.pickerInputStamp = stamp
                let projection = PickerRecentProjection(peers.0)
                return pickerGate.decisions(for: projection.candidates, contentStamp: stamp) |> map { receipt in
                    let visible = projection.visible(peers.0, hidden: receipt.hidden)
                    let ids = Set(visible.map(\.id))
                    let data: Recent = (visible, peers.1.filter { ids.contains($0.key) }, peers.2.filter { ids.contains($0.key) })
                    return (data, width, theme, receipt)
                }
            }
        } else {
            renderedInput = displayInput |> map { input, width, theme in (input.0, width, theme, nil) }
        }
        peersDisposable.add(renderedInput.startStrict(next: { [weak self] peers, itemCustomWidth, themeAndStrings, receipt in
            if let strongSelf = self {
                var entries: [ChatListSearchRecentPeersEntry] = []
                for peer in peers.0 {
                    entries.append(ChatListSearchRecentPeersEntry(index: entries.count, peer: peer, presence: peers.2[peer.id], unreadBadge: displayUnreadBadges ? peers.1[peer.id] : nil, theme: themeAndStrings.0, strings: themeAndStrings.1, itemCustomWidth: itemCustomWidth))
                }
                
                let animated = !firstTime.swap(false)
                
                let transition = preparedRecentPeersTransition(
                    accountPeerId: accountPeerId,
                    stateManager: stateManager,
                    energyUsageSettings: energyUsageSettings,
                    contentSettings: contentSettings,
                    animationCache: animationCache,
                    animationRenderer: animationRenderer,
                    resolveInlineStickers: resolveInlineStickers,
                    mode: mode,
                    peerSelected: { [weak strongSelf] peer in
                        if pickerGate != nil && strongSelf?.hasPickerPaintedPeer(peer.id, expectedIds: peerSelectionPrivacyCandidateIds(peer)) != true { return }
                        peerSelected(peer)
                    },
                    peerContextAction: { [weak strongSelf] peer, node, gesture, location in
                        if pickerGate != nil && strongSelf?.hasPickerPaintedPeer(peer.id, expectedIds: peerSelectionPrivacyCandidateIds(peer)) != true { return }
                        peerContextAction(peer, node, gesture, location)
                    },
                    isPeerSelected: isPeerSelected,
                    from: previous.swap(entries),
                    to: entries,
                    firstTime: !animated,
                    animated: animated
                )

                strongSelf.enqueueTransition(transition, receipt: receipt)
            }
        }))
        if case .actionSheet = mode {
            peersDisposable.add(_internal_managedUpdatedRecentPeers(accountPeerId: accountPeerId, postbox: stateManager.postbox, network: stateManager.network).startStrict())
        }
        self.disposable.set(peersDisposable)
    }
    
    private func setPickerCovered(_ covered: Bool) {
        self.listView.isHidden = covered
        self.listView.accessibilityElementsHidden = covered
        self.listView.isUserInteractionEnabled = !covered
        // An unresolved private roster remains a ready, empty-looking shell.
        if covered && !self.didSetReady {
            self.ready.set(.single(true))
            self.didSetReady = true
        }
    }

    private func finishPickerTransition(_ receipt: ArchiveCandidateListGate.Receipt?) {
        guard let gate = self.pickerGate, let receipt else { return }
        let _ = gate.didPaint(receipt, beforeUncover: {
            if self.listView.isHidden { self.listView.retireArchiveCandidateArtifacts() }
        })
    }

    private func enqueueTransition(_ transition: ChatListSearchRecentNodeTransition, receipt: ArchiveCandidateListGate.Receipt?) {
        self.queuedTransitions.append((transition, receipt))
        self.dequeueTransitions()
    }
    
    private func dequeueTransitions() {
        while !self.queuedTransitions.isEmpty {
            let (transition, receipt) = self.queuedTransitions.removeFirst()
            
            var options = ListViewDeleteAndInsertOptions()
            if transition.firstTime || (self.pickerGate != nil && self.listView.isHidden) {
                options.insert(.PreferSynchronousResourceLoading)
                options.insert(.PreferSynchronousDrawing)
                options.insert(.Synchronous)
                options.insert(.LowLatency)
            } else if transition.animated {
                options.insert(.AnimateInsertion)
            }
            self.listView.transaction(deleteIndices: transition.deletions, insertIndicesAndItems: transition.insertions, updateIndicesAndItems: transition.updates, options: options, updateOpaqueState: nil, completion: { [weak self] _ in
                guard let self else {
                    return
                }
                self.finishPickerTransition(receipt)
                if !self.didSetReady {
                    self.ready.set(.single(true))
                    self.didSetReady = true
                }
                if !self.listView.preloadPages {
                    Queue.mainQueue().after(0.5) {
                        self.listView.preloadPages = true
                    }
                }
            })
        }
    }
    
    deinit {
        self.disposable.dispose()
    }
    
    public func updateThemeAndStrings(theme: PresentationTheme, strings: PresentationStrings) {
        if self.theme !== theme || self.strings !== strings {
            self.theme = theme
            self.strings = strings
            self.themeAndStringsPromise.set(.single((self.theme, self.strings)))
        }
    }
    
    override public func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        return CGSize(width: constrainedSize.width, height: 86.0)
    }
    
    public func updateLayout(size: CGSize, leftInset: CGFloat, rightInset: CGFloat) {        
        var insets = UIEdgeInsets()
        insets.top += leftInset
        insets.bottom += rightInset
        
        var itemCustomWidth: CGFloat?
        if self.share {
            insets.top = 7.0
            insets.bottom = 7.0
            
            itemCustomWidth = calculateItemCustomWidth(width: size.width)
        }
        
        
        self.listView.bounds = CGRect(x: 0.0, y: 0.0, width: 92.0, height: size.width)
        self.listView.position = CGPoint(x: size.width / 2.0, y: 92.0 / 2.0)
        self.listView.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous], scrollToItem: nil, updateSizeAndInsets: ListViewUpdateSizeAndInsets(size: CGSize(width: 92.0, height: size.width), insets: insets, duration: 0.0, curve: .Default(duration: nil)), stationaryItemRange: nil, updateOpaqueState: nil, completion: { _ in })
        self.itemCustomWidthValuePromise.set(itemCustomWidth)
    }
    
    /// The top-peers row uses a placeholder entry; its independently loaded
    /// horizontal cells are the rendered source for picker actions.
    public func hasPickerPaintedPeer(_ id: EnginePeer.Id, expectedIds: Set<EnginePeer.Id>? = nil) -> Bool {
        guard !self.isHidden, !self.listView.isHidden, self.pickerGate?.permits(id) != false else { return false }
        return self.listView.visibleItemNodes().contains { node in
            guard !node.isHidden, node.index != nil, let itemNode = node as? HorizontalPeerItemNode else { return false }
            guard let rendered = itemNode.item?.peer, rendered.id == id else { return false }
            return expectedIds == nil || expectedIds == peerSelectionPrivacyCandidateIds(rendered)
        }
    }

    public func viewAndPeerAtPoint(_ point: CGPoint) -> (UIView, EnginePeer.Id)? {
        let adjustedPoint = self.view.convert(point, to: self.listView.view)
        var selectedItemNode: ASDisplayNode?
        self.listView.forEachItemNode { itemNode in
            if itemNode.frame.contains(adjustedPoint) {
                selectedItemNode = itemNode
            }
        }
        if let selectedItemNode = selectedItemNode as? HorizontalPeerItemNode, let peer = selectedItemNode.item?.peer {
            return (selectedItemNode.view, peer.id)
        }
        return nil
    }
    
    public func updateSelectedPeers(animated: Bool) {
        self.listView.forEachItemNode { itemNode in
            if let itemNode = itemNode as? HorizontalPeerItemNode {
                itemNode.updateSelection(animated: animated)
            }
        }
    }
}
