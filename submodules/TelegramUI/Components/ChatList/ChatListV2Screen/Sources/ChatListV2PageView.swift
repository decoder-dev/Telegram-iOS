import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramPresentationData
import TelegramUIPreferences
import ChatListUI
import CoreList
import ChatListV2Model
import ChatListV2ListHost
import ListViewItemCoreListHost
import ItemListUI

/// One folder page: the list host and its data (design sections 7 and 8). Moves the Postbox window ahead of the user
/// (`chatListV2WindowRequest`), from the loaded rows and from a flight's planned rest.
final class ChatListV2PageView: UIView {
    let listView: ChatListV2ListView
    let data: ChatListV2PageData
    /// Taps and highlight on the hosted rows (`ListViewImpl`'s 0.08 s highlight, a touch that stopped moving content
    /// selects nothing); the tapped row does what its `selected(listView:)` does (`ChatListItem.activate`).
    let selectionRecognizer: ListViewItemCoreListSelectionRecognizer

    /// The first rows were applied.
    let contentsReady = ValuePromise<Bool>(false, ignoreRepeated: true)
    /// The history preload's items (`ChatListNode.preloadItems`).
    let preloadItems = Promise<[ChatHistoryPreloadItem]>([])
    private var lastVisibleRange: ClosedRange<Int>?
    private var visibleRowsRefreshScheduled = false
    private lazy var messageCounterContext: Int = ObjectIdentifier(self).hashValue

    /// Called once, right after the first pass with rows (the screen puts the list at its initial offset).
    var onFirstContent: (() -> Void)?
    /// The empty list's actions (`ChatListEmptyNode`): its button, its secondary button, the archive's settings.
    var onEmptyAction: ((ChatListFilter?) -> Void)?
    var onSecondaryEmptyAction: (() -> Void)?
    var onOpenArchiveSettings: (() -> Void)?
    /// The list became empty once loaded (`ChatListContainerItemNode.becameEmpty`: the archive closes).
    var onBecameEmpty: (() -> Void)?

    private var emptyState: ChatListNodeEmptyState?
    private var emptyNode: ChatListEmptyNode?
    private var shimmerNode: ChatListShimmerNode?
    /// Forwarded after the page's own handling.
    var onFlightChanged: ((ScrollFlight?) -> Void)?

    private var layout: (size: CGSize, insets: UIEdgeInsets)?
    /// The last pass the list was given: its size, its insets and the update whose items it carried (`updateRevision`).
    /// A layout that changes none of them is not passed on, as ListView returns early from a transaction that changes
    /// neither its size nor its insets (LV:2009): every pass diffs all the rows, and the screen lays every page out on each
    /// frame of the inline forum's back swipe, where re-diffing both lists cost about half of each frame (2026-11-27).
    private var listedPass: (size: CGSize, insets: UIEdgeInsets, revision: Int)?
    /// Bumped for every update this page is handed (`apply`).
    private var updateRevision = 0
    private var requiredProtectionRevision: String?
    private var appliedProtectionRevision: String?
    private var protectionPresentationDisposable: Disposable?
    private var privacyRetryPending = false

    private var privacyMaskPrior: (hidden: Bool, accessibilityHidden: Bool, interactionEnabled: Bool)?

    private func updateProtectionPresentation() {
        let blocked = self.requiredProtectionRevision != nil && self.requiredProtectionRevision != self.appliedProtectionRevision
        if blocked, self.privacyMaskPrior == nil {
            self.privacyMaskPrior = (self.listView.isHidden, self.listView.accessibilityElementsHidden, self.listView.isUserInteractionEnabled)
            self.listView.isHidden = true
            self.listView.accessibilityElementsHidden = true
            self.listView.isUserInteractionEnabled = false
        } else if !blocked, let prior = self.privacyMaskPrior {
            self.privacyMaskPrior = nil
            self.listView.isHidden = prior.hidden
            self.listView.accessibilityElementsHidden = prior.accessibilityHidden
            self.listView.isUserInteractionEnabled = prior.interactionEnabled
        }
    }

    private func applyListPass(size: CGSize, insets: UIEdgeInsets, update: ChatListV2PageUpdate?, transition: CoreListTransition, scrollToOffset: CGFloat? = nil, direction: CoreListScrollTarget.Direction? = nil) -> Bool {
        let revision = update?.protectionPresentationRevision
        if let required = self.requiredProtectionRevision, self.appliedProtectionRevision == required, revision != required {
            // A queued stale pass can never uncover earlier rows.
            self.appliedProtectionRevision = nil
            self.updateProtectionPresentation()
        }
        let replace = self.requiredProtectionRevision != nil && revision == self.requiredProtectionRevision && self.appliedProtectionRevision != revision
        guard self.listView.update(size: size, insets: insets, items: update?.items ?? [], transition: transition, scrollToOffset: scrollToOffset, direction: direction, replaceForPrivacy: replace) else {
            if !self.privacyRetryPending {
                self.privacyRetryPending = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.privacyRetryPending = false
                    if let current = self.data.current { self.apply(current) }
                }
            }
            return false
        }
        self.appliedProtectionRevision = revision
        self.updateProtectionPresentation()
        return true
    }
    var layoutInsets: UIEdgeInsets? {
        return self.layout?.insets
    }
    /// Dragging pinned rows in edit mode.
    private var rowReorder: ChatListV2RowReorder?
    /// The two-finger selection drag.
    private var selectionPan: ChatListV2SelectionPan?
    /// `ListViewImpl`'s vertical scroll indicator: shown while the list moves, gone 0.1 s after it stops (0.3 s fade).
    private let scrollIndicator = UIImageView()
    private var scrollIndicatorColor: UIColor?
    private var scrollIndicatorHideTimer: Foundation.Timer?
    private var hasContent = false
    /// A scroll near the top asked for a window at the top first: its pass scrolls there.
    private var pendingTopScroll: (offset: CGFloat, transition: CoreListTransition)?
    /// A keyboard step's chat waiting for the window around it (`ChatListNode.selectChat`'s `.scroll` location).
    private var pendingChatScroll: EngineChatList.Item.Index?
    private var isFirstLayout = true

    init(data: ChatListV2PageData, preloadMargin: CGFloat) {
        self.listView = ChatListV2ListView(preloadMargin: preloadMargin)
        self.data = data
        self.selectionRecognizer = ListViewItemCoreListSelectionRecognizer(list: self.listView.coreList)

        super.init(frame: CGRect())

        // The chat side list scrolls only as far as its rows reach (`ChatListContainerItemNode`).
        self.listView.keepsMinimalScrollHeight = !data.interactionHost.isSideList
        // VoiceOver's page status (CIN:331-333).
        let strings = data.interactionHost.currentState.presentationData.strings
        self.listView.accessibilityPageScrolledString = { row, count in
            return strings.VoiceOver_ScrollStatus(row, count).string
        }
        self.addSubview(self.listView)
        let context = data.interactionHost.context
        // No dispatch/delay: begin() publishes on main before Done dismisses.
        self.protectionPresentationDisposable = ArchiveProtectionPresentationFence.requiredRevision(accountId: context.account.id.int64, accountPeerId: context.account.peerId).startStrict(next: { [weak self] revision in
            guard let self else { return }
            self.requiredProtectionRevision = revision
            self.updateProtectionPresentation()
        })
        self.listView.coreList.scrollGestureHostView.addGestureRecognizer(self.selectionRecognizer)
        // The rows' swipe recognizers make a scroll view's pan wait for them; this names CoreList's pan as one.
        self.listView.coreList.physicsScrollEngine?.panGestureRecognizer.name = itemListRevealListScrollPanName
        self.selectionRecognizer.onSelected = { [weak self] identity in
            guard let self, let items = self.data.current?.items, let item = items.first(where: { $0.identity == identity }) as? ListViewItemCoreListItem else {
                return
            }
            // `ChatListItem.selected(listView:)`: the recognizer told the node `selected()` (a row in edit mode, whose
            // node cannot be selected, heard `tapped()` there instead and reports nothing).
            (item.listItem as? ChatListItem)?.activate()
        }

        self.data.onUpdate = { [weak self] update in
            self?.apply(update)
        }
        self.rowReorder = ChatListV2RowReorder(page: self)
        self.selectionPan = ChatListV2SelectionPan(page: self)
        self.scrollIndicator.isUserInteractionEnabled = false
        self.scrollIndicator.alpha = 0.0
        self.addSubview(self.scrollIndicator)
        self.listView.onLoadedRangeChanged = { [weak self] _ in
            self?.updateWindow(plannedRestIndex: nil)
        }
        self.listView.onFlightChanged = { [weak self] flight in
            guard let self else {
                return
            }
            if let flight {
                self.updateWindow(plannedRestIndex: self.plannedRestIndex(flight))
            }
            self.onFlightChanged?(flight)
        }
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.protectionPresentationDisposable?.dispose()
        self.data.interactionHost.context.account.viewTracker.endMessageCounterContext(context: self.messageCounterContext)
    }

    /// The page shown or hidden: its visible rows' counters are confirmed only while shown (`ChatListNode`).
    func setIsShown(_ isShown: Bool) {
        self.data.interactionHost.context.account.viewTracker.updateMessageCounterContextShown(context: self.messageCounterContext, isShown: isShown)
    }

    private typealias LoadedRow = (index: Int, entry: ChatListNodeEntry, frame: CGRect)

    /// The loaded rows' entries and presented frames. Never kept across scroll frames,
    /// data passes, or privacy presentation generations.
    private func loadedRows() -> [LoadedRow] {
        guard let current = self.data.current, let range = self.listView.loadedRange else {
            return []
        }
        let coreList = self.listView.coreList
        var result: [LoadedRow] = []
        result.reserveCapacity(min(range.count, current.entries.count))
        for index in range where index < current.entries.count {
            guard let view = coreList.loadedItemView(at: index) else {
                continue
            }
            result.append((index, current.entries[index], coreList.presentedFrame(of: view)))
        }
        return result
    }

    /// The rows on screen changed (a scroll frame, a pass): as `ChatListNode.displayedItemRangeChanged` does over them,
    /// confirm their unread counters, refresh non-contacts' story stats, and hide a revealed hidden row once none is on
    /// screen. Runs when the visible range changes.
    func visibleRowsMaybeChanged(force: Bool = false) {
        guard let layout = self.layout else {
            return
        }
        // Offset reports and flight ticks run at the display's rate (including
        // ProMotion). The indicator and visible-range check use exactly the same
        // presented row geometry; sampling the loaded range twice added work to
        // every frame even when the visible row identities had not changed.
        let rows = self.loadedRows()
        self.updateScrollIndicator(rows: rows, layout: layout)
        let viewport = CGRect(x: 0.0, y: layout.insets.top, width: layout.size.width, height: max(0.0, layout.size.height - layout.insets.top - layout.insets.bottom))
        let isVisible: (LoadedRow) -> Bool = { row in row.frame.height > 0.0 && row.frame.intersects(viewport) }
        guard let first = rows.first(where: isVisible)?.index, let last = rows.last(where: isVisible)?.index else {
            return
        }
        let range = first ... last
        if !force && range == self.lastVisibleRange {
            return
        }
        self.lastVisibleRange = range
        let host = self.data.interactionHost
        var refreshStoryPeerIds: [EnginePeer.Id] = []
        var isHiddenItemVisible = false
        var messageCounterThreads: [(peerId: EnginePeer.Id, threadId: Int64?)] = []
        // Only walk the visible entries for effects after the existing range
        // guard; there is no per-frame intermediate filtered row array.
        for row in rows where isVisible(row) {
            switch row.entry {
            case let .PeerEntry(peerEntry):
                if let peer = peerEntry.peer.chatMainPeer, !peerEntry.isContact, case let .user(user) = peer {
                    refreshStoryPeerIds.append(user.id)
                }
                var counterThreadId: Int64?
                if case let .forum(_, _, threadId, _, _) = peerEntry.index {
                    counterThreadId = threadId
                }
                messageCounterThreads.append((peerEntry.peer.peerId, counterThreadId))
            default:
                break
            }
        }
        // A hidden row counts from the row just above the first visible one, collapsed too, as the old list counted it: it
        // has no height until the page's data catches up with its reveal, and a pass in between undid the reveal
        // (`chatListV2CountsHiddenRow`).
        for row in rows where chatListV2CountsHiddenRow(index: row.index, firstVisible: first, lastVisible: last) {
            switch row.entry {
            case let .PeerEntry(peerEntry):
                if let threadInfo = peerEntry.threadInfo, threadInfo.isHidden {
                    isHiddenItemVisible = true
                }
            case .GroupReferenceEntry:
                isHiddenItemVisible = true
            default:
                break
            }
        }
        if !isHiddenItemVisible && host.currentState.hiddenItemShouldBeTemporaryRevealed {
            host.updateState { state in
                var state = state
                state.hiddenItemShouldBeTemporaryRevealed = false
                return state
            }
        }
        if !refreshStoryPeerIds.isEmpty {
            host.context.account.viewTracker.refreshStoryStatsForPeerIds(peerIds: refreshStoryPeerIds)
        }
        host.context.account.viewTracker.updateVisibleMessageCounters(context: self.messageCounterContext, threads: messageCounterThreads)
    }

    /// Whether a hidden row (the archive hidden by default, a hidden General topic) is loaded and not revealed
    /// (`ChatListNode.hasItemsToBeRevealed`).
    func hasItemsToBeRevealed() -> Bool {
        if self.data.interactionHost.currentState.hiddenItemShouldBeTemporaryRevealed {
            return false
        }
        guard let current = self.data.current, let range = self.listView.loadedRange else {
            return false
        }
        let coreList = self.listView.coreList
        // Overscroll-action checks need only the currently hosted entries' hidden
        // status, not even one presented frame. Preserve the same loaded-view
        // condition and hidden archive/topic policy, with an early match exit.
        for index in range where index < current.entries.count {
            guard coreList.loadedItemView(at: index) != nil else {
                continue
            }
            switch current.entries[index] {
            case let .PeerEntry(peerEntry):
                if peerEntry.threadInfo?.isHidden == true {
                    return true
                }
            case let .GroupReferenceEntry(data):
                if data.hiddenByDefault {
                    return true
                }
            default:
                break
            }
        }
        return false
    }

    /// `ChatListNode.revealScrollHiddenItem`: the overscroll reveals the hidden row, with a medium haptic.
    func revealScrollHiddenItem() {
        guard self.hasItemsToBeRevealed() else {
            return
        }
        HapticFeedback().impact(.medium)
        self.data.interactionHost.updateState { state in
            var state = state
            state.hiddenItemShouldBeTemporaryRevealed = true
            return state
        }
    }

    /// The header's pinned tint (`ChatListNode`'s `pinnedScrollFraction`): how far the pinned rows on screen reach under
    /// the header, 0…1; `live`: where they are drawn this frame (the tint's per-frame tracking through flights and
    /// animated passes).
    func pinnedScrollFraction(live: Bool = false) -> CGFloat {
        // The side list doesn't colour its pinned rows, nor the header above them (CLN:3619).
        guard let layout = self.layout, layout.insets.top > 0.0, !self.data.interactionHost.isSideList else {
            return 0.0
        }
        var maxPinnedOffset: CGFloat = 0.0
        if let range = self.listView.loadedRange {
            let coreList = self.listView.coreList
            // Only the pinned rows are measured (this runs every frame while the rows move).
            for index in range {
                guard let view = coreList.loadedItemView(at: index), let item = ((view as? ListViewItemCoreListView)?.itemNode as? ChatListItemNode)?.item, item.isPinned else {
                    continue
                }
                if case let .groupReference(groupReference) = item.content, groupReference.hiddenByDefault {
                    continue
                }
                let frame = live ? self.listView.liveFrame(of: view) : coreList.presentedFrame(of: view)
                maxPinnedOffset = max(maxPinnedOffset, frame.maxY)
            }
        }
        maxPinnedOffset = max(0.0, maxPinnedOffset)
        if maxPinnedOffset < layout.insets.top {
            return maxPinnedOffset / layout.insets.top
        } else {
            return 1.0
        }
    }

    func update(size: CGSize, insets: UIEdgeInsets, transition: CoreListTransition) {
        self.layout = (size, insets)
        self.layoutEmptyNodes(transition: .immediate)
        self.listView.frame = CGRect(origin: CGPoint(), size: size)
        // Each side its own, as ListView passes them (`ChatListControllerNode` adds `safeInsets.left`/`.right`): iPhone Duo's
        // folded portrait has a strip on the right only, and the rows keep to the band beside it.
        self.data.updateSideInsets(left: insets.left, right: insets.right)
        // The first layout can come after the first update (whose `apply` had no layout): it takes that update's colour.
        self.listView.topFillColor = self.data.current?.topFillColor
        let listInsets = UIEdgeInsets(top: insets.top, left: 0.0, bottom: insets.bottom, right: 0.0)
        if let listedPass = self.listedPass, listedPass.size == size, listedPass.insets == listInsets, listedPass.revision == self.updateRevision {
            // Nothing the list has not laid out already; what follows its reports still takes this layout's transition.
            self.listView.reportLayout(transition: transition)
        } else {
            guard self.applyListPass(size: size, insets: listInsets, update: self.data.current, transition: transition) else { return }
            self.listedPass = (size, listInsets, self.updateRevision)
        }
        if self.isFirstLayout {
            self.isFirstLayout = false
            // The data usually arrives before the first layout (it starts with the screen).
            if let current = self.data.current {
                self.didApply(current)
            }
        }
    }

    private func apply(_ update: ChatListV2PageUpdate) {
        self.updateRevision += 1
        guard let layout = self.layout else {
            return
        }
        let listInsets = UIEdgeInsets(top: layout.insets.top, left: 0.0, bottom: layout.insets.bottom, right: 0.0)
        #if DEBUG
        let debugStart = CACurrentMediaTime()
        defer {
            if ChatListV2DebugSwitches.scrollTrace {
                NSLog("CL-WINDOW apply count=%ld hasLater=%d hasEarlier=%d flight=%d ms=%.1f at %.4f", update.items.count, update.hasLater ? 1 : 0, update.hasEarlier ? 1 : 0, self.listView.coreList.isScrollFlightActive ? 1 : 0, (CACurrentMediaTime() - debugStart) * 1000.0, CACurrentMediaTime())
            }
        }
        #endif
        // Before the pass, which lays the fill out against the first row.
        self.listView.topFillColor = update.topFillColor
        if let pendingTopScroll = self.pendingTopScroll, !update.hasLater {
            self.pendingTopScroll = nil
            guard self.applyListPass(size: layout.size, insets: listInsets, update: update, transition: pendingTopScroll.transition, scrollToOffset: pendingTopScroll.offset, direction: .backward) else { return }
        } else {
            // A change the user made moves the rows into place as ListView's insertion animation did (0.4 s spring,
            // LV:7); data traffic applies at once (`chatListV2AnimatesUpdate`).
            guard self.applyListPass(size: layout.size, insets: listInsets, update: update, transition: update.isAnimated ? ChatListV2PageView.userChangeTransition : .immediate) else { return }
        }
        self.listedPass = (layout.size, listInsets, self.updateRevision)
        // A keyboard step's chat outside the window: scrolled to once a window holds it, dropped when the requested window
        // came without it (an update of the old window in between keeps it).
        if let pendingChatScroll = self.pendingChatScroll {
            if let row = update.chatIndices.firstIndex(of: pendingChatScroll) {
                self.pendingChatScroll = nil
                self.scrollAndFlash(row: row)
            } else if !self.data.isRequestPending {
                self.pendingChatScroll = nil
            }
        }
        self.didApply(update)
    }

    private func didApply(_ update: ChatListV2PageUpdate) {
        self.preloadItems.set(.single(update.preloadItems))
        self.updateEmptyState(update.emptyState)
        self.scheduleVisibleRowsRefresh()
        if !self.hasContent && !update.items.isEmpty {
            self.hasContent = true
            self.onFirstContent?()
        }
        self.contentsReady.set(true)
        self.updateWindow(plannedRestIndex: nil)
    }

    /// Multiple data passes in the same main-queue turn already report the
    /// latest loaded entries when their callbacks run. Keep exactly one forced
    /// refresh pending, rearming before any reentrant state effect so the next
    /// data pass is never lost. This is not a scroll throttle or a privacy delay.
    private func scheduleVisibleRowsRefresh() {
        guard !self.visibleRowsRefreshScheduled else {
            return
        }
        self.visibleRowsRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.visibleRowsRefreshScheduled = false
            self.visibleRowsMaybeChanged(force: true)
        }
    }

    /// The indicator (ListView.swift:4594-4712, 920-945), from the visible rows' presented frames.
    func updateScrollIndicator() {
        guard let layout = self.layout else {
            return
        }
        self.updateScrollIndicator(rows: self.loadedRows(), layout: layout)
    }

    private func updateScrollIndicator(rows: [LoadedRow], layout: (size: CGSize, insets: UIEdgeInsets)) {
        let theme = self.data.interactionHost.currentState.presentationData.theme
        if self.scrollIndicatorColor != theme.list.scrollIndicatorColor {
            self.scrollIndicatorColor = theme.list.scrollIndicatorColor
            self.scrollIndicator.image = generateStretchableFilledCircleImage(diameter: 3.0, color: theme.list.scrollIndicatorColor)
        }
        let top = rows.first(where: { $0.frame.height > 0.0 && $0.frame.maxY >= layout.insets.top })
        let bottom = rows.last(where: { $0.frame.height > 0.0 && $0.frame.minY <= layout.size.height - layout.insets.bottom })
        var frame: CGRect?
        if let top, let bottom, let count = self.data.current?.items.count {
            let insets = ChatListV2EdgeInsets(top: layout.insets.top, bottom: layout.insets.bottom)
            frame = chatListV2ScrollIndicatorFrame(size: layout.size, insets: insets, indicatorInsets: insets, sideInset: layout.insets.right, topItem: ChatListV2ScrollIndicatorItem(index: top.index, offset: top.frame.minY, height: top.frame.height), bottomItem: ChatListV2ScrollIndicatorItem(index: bottom.index, offset: bottom.frame.maxY, height: bottom.frame.height), itemCount: count, followsOverscroll: true)
        }
        if let frame {
            if self.scrollIndicator.isHidden {
                self.scrollIndicator.isHidden = false
            }
            if self.scrollIndicator.frame != frame {
                self.scrollIndicator.frame = frame
            }
        } else if !self.scrollIndicator.isHidden {
            self.scrollIndicator.isHidden = true
        }
        // The fade sets model alpha to zero when it begins. Only the first
        // moving tick after that needs to interrupt it and restore opacity.
        if self.listView.isMoving && self.scrollIndicator.alpha != 1.0 {
            self.scrollIndicator.layer.removeAnimation(forKey: "opacity")
            self.scrollIndicator.alpha = 1.0
        }
        if self.scrollIndicator.alpha != 0.0 {
            self.scheduleScrollIndicatorHide()
        }
    }

    /// Checks every 0.1 s, so the end of any motion (a drag, a flight, a programmatic scroll) fades it. One timer: every
    /// offset report and flight tick asks, and a pending check already re-arms itself while the list moves.
    private func scheduleScrollIndicatorHide() {
        if self.scrollIndicatorHideTimer != nil {
            return
        }
        let timer = Foundation.Timer(timeInterval: 0.1, repeats: false, block: { [weak self] _ in
            guard let self else {
                return
            }
            self.scrollIndicatorHideTimer = nil
            if self.listView.isMoving {
                self.scheduleScrollIndicatorHide()
                return
            }
            self.scrollIndicator.alpha = 0.0
            self.scrollIndicator.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3)
        })
        self.scrollIndicatorHideTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// A theme or language change (`ChatListContainerItemNode.updatePresentationData`, CIN:328-338): the rows follow their
    /// entries; the VoiceOver page status and the empty state are the page's own.
    func updatePresentationData(_ presentationData: PresentationData) {
        let strings = presentationData.strings
        self.listView.accessibilityPageScrolledString = { row, count in
            return strings.VoiceOver_ScrollStatus(row, count).string
        }
        self.emptyNode?.updatePresentationData(presentationData)
    }

    /// The empty and loading states (`ChatListContainerItemNode`, its `isEmptyUpdated`): a loading list shows the
    /// shimmer, an empty one `ChatListEmptyNode` (not in "Show Unread", which ends instead).
    private func updateEmptyState(_ state: ChatListNodeEmptyState) {
        if self.emptyState == state {
            return
        }
        self.emptyState = state
        let interaction = self.data.interactionHost
        let context = interaction.context
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let filter = self.data.filter
        let location = interaction.location
        let transition: ContainedViewLayoutTransition = .animated(duration: 0.25, curve: .easeInOut)

        var needsShimmer = false
        var needsEmpty = false
        var isLoading = false
        var hasOnlyArchive = false
        var hasOnlyGeneralThread = false
        switch state {
        case let .empty(isLoadingValue, _):
            if isLoadingValue {
                needsShimmer = true
                isLoading = true
            } else {
                needsEmpty = !self.data.isUnreadOnly
                self.onBecameEmpty?()
            }
        case let .notEmpty(_, onlyArchive, onlyGeneralThread):
            needsEmpty = onlyArchive || onlyGeneralThread
            hasOnlyArchive = onlyArchive
            hasOnlyGeneralThread = onlyGeneralThread
        }

        if needsEmpty {
            if let emptyNode = self.emptyNode {
                emptyNode.updateIsLoading(isLoading)
            } else {
                let subject: ChatListEmptyNode.Subject
                if let filter {
                    var showEdit = true
                    if case let .filter(_, _, _, data) = filter, data.excludeRead && data.includePeers.peers.isEmpty && data.includePeers.pinnedPeers.isEmpty {
                        showEdit = false
                    }
                    subject = .filter(showEdit: showEdit)
                } else if case .forum = location {
                    subject = .forum(hasGeneral: hasOnlyGeneralThread)
                } else if case .chatList(groupId: .archive) = location {
                    subject = .archive
                } else {
                    subject = .chats(hasArchive: hasOnlyArchive)
                }
                let emptyNode = ChatListEmptyNode(context: context, subject: subject, isLoading: isLoading, hidesButton: self.data.interactionHost.isSideList, presentationData: presentationData, action: { [weak self] in
                    self?.onEmptyAction?(filter)
                }, secondaryAction: { [weak self] in
                    self?.onSecondaryEmptyAction?()
                }, openArchiveSettings: { [weak self] in
                    self?.onOpenArchiveSettings?()
                })
                self.emptyNode = emptyNode
                self.addSubview(emptyNode.view)
                self.layoutEmptyNodes(transition: .immediate)
                emptyNode.alpha = 0.0
                transition.updateAlpha(node: emptyNode, alpha: 1.0)
            }
        } else if let emptyNode = self.emptyNode {
            self.emptyNode = nil
            transition.updateAlpha(node: emptyNode, alpha: 0.0, completion: { [weak emptyNode] _ in
                emptyNode?.view.removeFromSuperview()
            })
        }

        if needsShimmer {
            if self.shimmerNode == nil {
                let shimmerNode = ChatListShimmerNode()
                self.shimmerNode = shimmerNode
                self.insertSubview(shimmerNode.view, belowSubview: self.listView)
                self.layoutEmptyNodes(transition: .immediate)
            }
        } else if let shimmerNode = self.shimmerNode {
            self.shimmerNode = nil
            transition.updateAlpha(node: shimmerNode, alpha: 0.0, completion: { [weak shimmerNode] _ in
                shimmerNode?.view.removeFromSuperview()
            })
            self.listView.alpha = 0.0
            transition.updateAlpha(layer: self.listView.layer, alpha: 1.0)
        }
    }

    /// The empty node over the list, the shimmer under it from the top inset (`layoutEmptyShimmerEffectNode`).
    private func layoutEmptyNodes(transition: ContainedViewLayoutTransition) {
        guard let layout = self.layout else {
            return
        }
        if let emptyNode = self.emptyNode {
            transition.updateFrame(node: emptyNode, frame: CGRect(origin: CGPoint(), size: layout.size))
            emptyNode.updateLayout(size: layout.size, insets: layout.insets, transition: transition)
            let offset: CGFloat
            if case let .known(value) = self.listView.offset {
                offset = value
            } else {
                offset = layout.insets.top
            }
            emptyNode.updateScrollingOffset(navigationHeight: layout.insets.top, offset: offset, transition: transition)
        }
        if let shimmerNode = self.shimmerNode {
            let context = self.data.interactionHost.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            shimmerNode.update(context: context, animationCache: context.animationCache, animationRenderer: context.animationRenderer, size: layout.size, isInlineMode: false, presentationData: presentationData, transition: .immediate)
            transition.updateFrame(node: shimmerNode, frame: CGRect(origin: CGPoint(x: 0.0, y: layout.insets.top), size: layout.size))
        }
    }

    /// Scroll to top's motion (design section 8): the 0.5 s spring at which CoreList and ComponentFlow emit the same
    /// system spring, so the header opening on it lands with the content.
    static var scrollToTopTransition: CoreListTransition {
        return UIAccessibility.isReduceMotionEnabled ? .immediate : .spring(duration: 0.5)
    }

    /// ListView's insertion animation (`insertionAnimationDuration`, a 0.4 s spring), for the changes a user makes.
    static var userChangeTransition: CoreListTransition {
        return UIAccessibility.isReduceMotionEnabled ? .immediate : CoreListTransition(animation: .curve(duration: 0.4, curve: .spring))
    }

    /// To the top of the list, the search field shown; through a window at the top when this one is not.
    func scrollToTop() {
        self.scroll(toOffsetNearTop: 0.0, transition: ChatListV2PageView.scrollToTopTransition)
    }

    /// To a reference offset near the top (the header's range), through a window at the top when this one is not.
    func scroll(toOffsetNearTop offset: CGFloat, transition: CoreListTransition) {
        guard let current = self.data.current else {
            return
        }
        if current.hasLater {
            // Waits for the top window, unless that window was already requested and has come (then it is this one).
            if self.data.requestTop() || self.data.isRequestPending {
                self.pendingTopScroll = (offset, transition)
            } else {
                self.listView.scroll(toOffset: offset, transition: transition)
            }
        } else {
            self.listView.scroll(toOffset: offset, transition: transition)
        }
    }

    /// A keyboard step's row comes to the middle and flashes its highlight (CLN:3660-3664, a `.center` scroll).
    private func scrollAndFlash(row: Int) {
        self.listView.scroll(toRowAt: row, transition: ChatListV2PageView.scrollToTopTransition)
        if let view = self.listView.coreList.loadedItemView(at: row) as? ListViewItemCoreListView, let itemNode = view.itemNode as? ChatListItemNode {
            itemNode.flashHighlight()
        }
    }

    /// Brings the chat at `index` to the middle of the list (`.scroll(index:, scrollPosition: .center(.top), animated:
    /// true)`), through a window around it when this one does not hold it.
    func scroll(toChat index: EngineChatList.Item.Index) {
        guard let current = self.data.current else {
            return
        }
        if let row = current.chatIndices.firstIndex(of: index) {
            self.scrollAndFlash(row: row)
        } else if self.data.requestWindow(around: index) || self.data.isRequestPending {
            self.pendingChatScroll = index
        }
    }

    /// `ChatListNode.selectChat` (CLN:4001-4135), the keyboard's chat shortcuts: the chat above or below the open one, the
    /// nearest unread one, a chat by id, or the n-th from the top. The list scrolls to it and it opens.
    func selectChat(_ option: ChatListSelectionOption) {
        let host = self.data.interactionHost
        guard let interaction = host.interaction, let current = self.data.current else {
            return
        }
        let engine = host.context.engine
        var openPeerId: EnginePeer.Id?
        if case let .peer(peerId)? = interaction.highlightedChatLocation?.location {
            openPeerId = peerId
        }
        switch option {
        case .previous(unread: false), .next(unread: false):
            let chats: [EnginePeer.Id?] = current.entries.map { entry in
                if case let .PeerEntry(peerEntry) = entry {
                    return peerEntry.peer.peerId
                }
                return nil
            }
            let step: ChatListV2ChatStep
            if case .previous = option {
                step = .previous
            } else {
                step = .next
            }
            guard let row = chatListV2SteppedChatIndex(chats: chats, current: openPeerId, step: step), case let .PeerEntry(peerEntry) = current.entries[row], let peer = peerEntry.peer.peer else {
                return
            }
            self.scrollAndFlash(row: row)
            host.peerSelected?(peer, nil, false, false, nil)
        case .previous(unread: true), .next(unread: true):
            guard case let .chatList(groupId) = host.location else {
                return
            }
            var openIndex: EngineChatList.Item.Index?
            if let openPeerId {
                for entry in current.entries {
                    if case let .PeerEntry(peerEntry) = entry, peerEntry.peer.peerId == openPeerId {
                        openIndex = peerEntry.index
                        break
                    }
                }
            }
            let position: EngineChatList.RelativePosition
            if let openIndex {
                if case .previous = option {
                    position = .earlier(than: openIndex)
                } else {
                    position = .later(than: openIndex)
                }
            } else {
                position = .later(than: nil)
            }
            // `ChatListNode.relativeUnreadChatListIndex`: `filtered` is true for the only unread count style there is.
            let _ = (engine.messages.getRelativeUnreadChatListIndex(filtered: true, position: position, groupId: groupId)
            |> mapToSignal { index -> Signal<(EngineChatList.Item.Index, EnginePeer)?, NoError> in
                guard case let .chatList(chatListIndex) = index else {
                    return .single(nil)
                }
                return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: chatListIndex.messageIndex.id.peerId))
                |> map { peer -> (EngineChatList.Item.Index, EnginePeer)? in
                    return peer.flatMap { peer in
                        return (.chatList(chatListIndex), peer)
                    }
                }
            }
            |> deliverOnMainQueue).startStandalone(next: { [weak self] indexAndPeer in
                guard let self, let (index, peer) = indexAndPeer else {
                    return
                }
                self.scroll(toChat: index)
                self.data.interactionHost.peerSelected?(peer, nil, false, false, nil)
            })
        case let .peerId(peerId):
            let _ = (engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                guard let self, let peer else {
                    return
                }
                self.data.interactionHost.peerSelected?(peer, nil, false, false, nil)
            })
        case let .index(index):
            guard index < 10, case let .chatList(groupId) = host.location else {
                return
            }
            let _ = (chatListViewForLocation(chatListLocation: .chatList(groupId: groupId), location: .initial(count: 10, filter: self.data.filter), account: host.context.account, shouldLoadCanMessagePeer: false, unreadOnly: self.data.isUnreadOnly)
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] update in
                guard let self else {
                    return
                }
                let items = update.list.items
                guard let position = chatListV2NumberedChatIndex(index: index, count: items.count), let peer = items[position].renderedPeer.peer else {
                    return
                }
                self.scroll(toChat: items[position].index)
                self.data.interactionHost.peerSelected?(peer, nil, false, false, nil)
            })
        }
    }

    /// The inline forum over this list and its slide's progress (CLN:3903-3970): the loaded rows lay themselves out again
    /// at once, in the turn that moved the forum, as `ChatListNode.updateLayout`'s synchronous `.ForceUpdate` did, so
    /// they follow a back swipe frame by frame. `animated`: the forum opens, closes or settles, and the rows fold their
    /// avatars into the column (or back) on ListView's insertion animation, as the old list's `.AnimateInsertion` did.
    /// Rows made later read the location as they are built. Not through the page's data: its updates land on a later
    /// main-queue turn, so the rows trailed the forum by a frame or more, and one still on its way at a release laid them
    /// out closed before the release's animation.
    func setInlineNavigationLocation(_ location: ChatListHighlightedLocation?, animated: Bool) {
        guard self.data.setInlineNavigationLocation(location) else {
            return
        }
        let transition: CoreListTransition = animated ? ChatListV2PageView.userChangeTransition : .immediate
        for view in self.listView.coreList.loadedItemViews {
            (view as? ListViewItemCoreListView)?.relayout(transition: transition)
        }
    }

    /// The open chat's highlight changed (`ChatListNode.updateSelectedChatLocation`): the loaded rows redraw theirs.
    func updateHighlightedRows(transition: ContainedViewLayoutTransition) {
        for view in self.listView.coreList.loadedItemViews {
            if let itemNode = (view as? ListViewItemCoreListView)?.itemNode as? ChatListItemNode {
                itemNode.updateIsHighlighted(transition: transition)
            }
        }
    }

    private func updateWindow(plannedRestIndex: Int?) {
        guard !self.data.isRequestPending, let current = self.data.current, let loadedRange = self.listView.loadedRange else {
            return
        }
        guard let request = chatListV2WindowRequest(count: current.items.count, hasLater: current.hasLater, hasEarlier: current.hasEarlier, loadedRange: loadedRange, plannedRestIndex: plannedRestIndex) else {
            return
        }
        // Not inside the list's pass or callback.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.data.isRequestPending else {
                return
            }
            #if DEBUG
            if ChatListV2DebugSwitches.scrollTrace {
                NSLog("CL-WINDOW request %@ count=%ld loaded=%@ planned=%@ at %.4f", "\(request)", current.items.count, "\(loadedRange)", plannedRestIndex.map { "\($0)" } ?? "nil", CACurrentMediaTime())
            }
            #endif
            self.data.request(request)
        }
    }

    /// The display index a flight comes to rest on: the row now at the viewport's edge in the flight's direction, moved
    /// by the travel over the loaded rows' average height.
    private func plannedRestIndex(_ flight: ScrollFlight) -> Int? {
        let coreList = self.listView.coreList
        guard let loadedRange = self.listView.loadedRange, let layout = self.layout else {
            return nil
        }
        let travel = flight.settledOffset - coreList.currentScrollOffset
        let loadedCount = loadedRange.count
        guard loadedCount > 0 else {
            return nil
        }
        let averageHeight = max(1.0, coreList.settledContentHeight / CGFloat(loadedCount))
        let edgeY = travel > 0.0 ? layout.size.height - layout.insets.bottom : layout.insets.top
        var edgeIndex = travel > 0.0 ? loadedRange.upperBound : loadedRange.lowerBound
        for index in loadedRange {
            guard let view = coreList.loadedItemView(at: index) else {
                continue
            }
            let frame = coreList.presentedFrame(of: view)
            if frame.minY <= edgeY && frame.maxY > edgeY {
                edgeIndex = index
                break
            }
        }
        return edgeIndex + Int((travel / averageHeight).rounded())
    }
}
