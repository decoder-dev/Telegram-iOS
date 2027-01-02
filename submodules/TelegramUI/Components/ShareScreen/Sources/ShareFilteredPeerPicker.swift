import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import PresentationDataUtils
import AccountContext
import LocalizedPeerData

/// The stock import/group-creation pickers render their own unprojected names. When
/// the account has protected peers, keep the operation available without mounting that
/// address book. No previously selected names, device contacts, network search or
/// snapshots are bridged into this controller; one local page/query is classified at a time.
public final class ShareFilteredPeerPicker: ViewController, PeerSelectionController, UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate {
    public enum Mode: Equatable { case members, importUser, importGroup, importEither }
    private let context: AccountContext
    private let mode: Mode
    private let data: PresentationData
    private let visible: (Set<EnginePeer.Id>) -> Signal<Set<EnginePeer.Id>, NoError>
    private let current: () -> Bool
    private let create: (() -> Void)?
    private let table = UITableView(frame: .zero, style: .plain)
    private let search = UISearchBar()
    private let page = MetaDisposable()
    private let action = MetaDisposable()
    private var epoch = UUID()
    private var rows: [EnginePeer] = []
    private var picked: [EnginePeer.Id] = []
    public var memberIdsSelected: (([EnginePeer.Id]) -> Void)?
    public var customDismiss: (() -> Void)?
    public var peerSelected: ((EnginePeer, Int64?) -> Void)?
    public var multiplePeersSelected: (([EnginePeer], [EnginePeer.Id: EnginePeer], NSAttributedString, AttachmentTextInputPanelSendMode, ChatInterfaceForwardOptionsState?, ChatSendMessageActionSheetController.SendParameters?) -> Void)?
    public var inProgress = false { didSet {
        self.table.isUserInteractionEnabled = !self.inProgress
        self.search.isUserInteractionEnabled = !self.inProgress
        self.refreshButtons()
    } }

    public init(context: AccountContext, mode: Mode, title: String, visible: @escaping (Set<EnginePeer.Id>) -> Signal<Set<EnginePeer.Id>, NoError>, current: @escaping () -> Bool, create: (() -> Void)? = nil) {
        self.context = context
        self.mode = mode
        self.visible = visible
        self.current = current
        self.create = create
        self.data = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.data))
        self.title = title
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(title: self.data.strings.Common_Cancel, style: .plain, target: self, action: #selector(self.cancelPressed))
        self.refreshButtons()
    }
    required public init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.page.dispose(); self.action.dispose() }

    private func refreshButtons() {
        if self.mode == .members {
            let done = UIBarButtonItem(title: self.data.strings.Common_Done, style: .done, target: self, action: #selector(self.donePressed))
            done.isEnabled = !self.picked.isEmpty && !self.inProgress
            self.navigationItem.rightBarButtonItem = done
        } else if self.create != nil {
            let add = UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(self.createPressed))
            add.accessibilityLabel = self.data.strings.ChatImport_CreateGroupAlertTitle
            add.isEnabled = !self.inProgress
            self.navigationItem.rightBarButtonItem = add
        }
    }

    @objc private func cancelPressed() { self.customDismiss?() }
    @objc private func createPressed() { guard !self.inProgress, self.current() else { return }; self.create?() }
    @objc private func donePressed() {
        let targets = self.picked
        let epoch = self.epoch
        guard !targets.isEmpty, !self.inProgress, self.current() else { return }
        self.action.set((self.visible(Set(targets)) |> deliverOnMainQueue).start(next: { [weak self] allowed in
            guard let self, self.current(), self.epoch == epoch, self.picked == targets, Set(targets).isSubset(of: allowed) else { return }
            self.memberIdsSelected?(targets)
        }))
    }

    public override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = self.data.theme.list.plainBackgroundColor
        self.table.backgroundColor = self.data.theme.list.plainBackgroundColor
        self.table.rowHeight = UITableView.automaticDimension
        self.table.estimatedRowHeight = 54
        self.table.dataSource = self
        self.table.delegate = self
        self.table.keyboardDismissMode = .onDrag
        self.table.contentInsetAdjustmentBehavior = .never
        self.search.delegate = self
        self.search.placeholder = self.data.strings.Common_Search
        self.search.searchBarStyle = .minimal
        self.displayNode.view.addSubview(self.table)
        self.displayNode.view.addSubview(self.search)
        self.displayNodeDidLoad()
        self.reload("")
    }

    public override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        let leading = layout.safeInsets.left
        let width = max(0, layout.size.width - leading - layout.safeInsets.right)
        let h = max(52, self.search.sizeThatFits(CGSize(width: width, height: 80)).height)
        self.search.frame = CGRect(x: leading, y: top, width: width, height: h)
        self.table.frame = CGRect(x: leading, y: top + h, width: width, height: max(0, layout.size.height - top - h))
        let bottom = layout.insets(options: .input).bottom
        self.table.contentInset.bottom = bottom
        self.table.verticalScrollIndicatorInsets.bottom = bottom
    }

    public func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) { self.reload(searchText) }
    public func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }

    private func eligible(_ peer: EnginePeer) -> Bool {
        switch peer {
        case let .user(user):
            return self.mode != .importGroup && user.botInfo == nil && peer.id != self.context.account.peerId
        case let .legacyGroup(group):
            guard self.mode == .importGroup || self.mode == .importEither else { return false }
            if case .creator = group.role { return true }
            return false
        case let .channel(channel):
            guard self.mode == .importGroup || self.mode == .importEither else { return false }
            if case .group = channel.info { return channel.hasPermission(.changeInfo) && (channel.flags.contains(.isCreator) || channel.adminRights != nil) }
            return false
        default: return false
        }
    }

    private func reload(_ raw: String) {
        self.epoch = UUID()
        let epoch = self.epoch
        self.page.set(nil)
        self.action.set(nil)
        self.rows = []
        self.table.reloadData()
        guard self.current() else { return }
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates: Signal<[EnginePeer], NoError>
        if query.isEmpty {
            candidates = self.context.engine.messages.chatListPeers(group: .root, filterPredicate: nil, count: 150)
                |> take(1) |> map { peers, _ in peers }
        } else {
            candidates = self.context.engine.contacts.searchLocalPeers(query: query, includeArchived: true)
                |> take(1) |> map { peers in peers.compactMap(\.peer) }
        }
        self.page.set((candidates |> deliverOnMainQueue
        |> mapToSignal { [weak self] peers -> Signal<[EnginePeer], NoError> in
            guard let self, self.current(), self.epoch == epoch else { return .single([]) }
            var seen = Set<EnginePeer.Id>()
            let candidates = Array(peers.lazy.filter { seen.insert($0.id).inserted && self.eligible($0) }.prefix(150))
            let groups = candidates.map(ShareScreenState.displayIdentity)
            return self.visible(Set(groups.flatMap { $0 })) |> map { sharePresentationProjection(candidates, identities: groups, visible: $0) }
        } |> deliverOnMainQueue).start(next: { [weak self] rows in
            guard let self, self.current(), self.epoch == epoch else { return }
            self.rows = rows
            self.table.reloadData()
        }))
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { self.rows.count }
    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "recipient") ?? UITableViewCell(style: .default, reuseIdentifier: "recipient")
        cell.textLabel?.text = nil
        cell.accessibilityLabel = nil
        cell.accessoryType = .none
        cell.accessibilityTraits = [.button]
        guard self.current(), self.rows.indices.contains(indexPath.row) else { return cell }
        let peer = self.rows[indexPath.row]
        let title = peer.displayTitle(strings: self.data.strings, displayOrder: self.data.nameDisplayOrder)
        cell.textLabel?.text = title
        cell.textLabel?.font = .preferredFont(forTextStyle: .body)
        cell.textLabel?.adjustsFontForContentSizeCategory = true
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.textColor = self.data.theme.list.itemPrimaryTextColor
        cell.backgroundColor = self.data.theme.list.plainBackgroundColor
        cell.accessibilityLabel = title
        if self.picked.contains(peer.id) { cell.accessoryType = .checkmark; cell.accessibilityTraits.insert(.selected) }
        return cell
    }
    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard !self.inProgress, self.current(), self.rows.indices.contains(indexPath.row) else { return }
        let item = self.rows[indexPath.row]
        let ids = ShareScreenState.displayIdentity(item)
        let epoch = self.epoch
        self.action.set((self.visible(ids) |> deliverOnMainQueue).start(next: { [weak self] allowed in
            guard let self, self.current(), self.epoch == epoch, ids.isSubset(of: allowed), self.rows.indices.contains(indexPath.row), self.rows[indexPath.row].id == item.id else { return }
            if self.mode == .members {
                if let i = self.picked.firstIndex(of: item.id) { self.picked.remove(at: i) } else { self.picked.append(item.id) }
                self.table.reloadRows(at: [indexPath], with: .none)
                self.refreshButtons()
            } else {
                self.peerSelected?(item, nil)
            }
        }))
    }
}
