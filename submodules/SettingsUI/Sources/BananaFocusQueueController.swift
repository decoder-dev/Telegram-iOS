import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import ChatListUI

private extension BananaFocusFilter {
    var label: String {
        let ru = ForkPresentationLanguage.prefersRussianStrings
        switch self {
        case .important: return ru ? "Важное" : "Important"
        case .unread: return ru ? "Непрочитанные" : "Unread"
        case .mentions: return ru ? "Упоминания" : "Mentions"
        case .drafts: return ru ? "Черновики" : "Drafts"
        }
    }
}

private final class FocusQueueArguments {
    let choose: () -> Void
    let openLater: () -> Void
    let openFolders: () -> Void
    let dismissTip: () -> Void
    let refresh: () -> Void
    let open: (EnginePeer) -> Void
    init(choose: @escaping () -> Void, openLater: @escaping () -> Void, openFolders: @escaping () -> Void, dismissTip: @escaping () -> Void, refresh: @escaping () -> Void, open: @escaping (EnginePeer) -> Void) {
        self.choose = choose
        self.openLater = openLater
        self.openFolders = openFolders
        self.dismissTip = dismissTip
        self.refresh = refresh
        self.open = open
    }
}

private enum FocusQueueEntry: ItemListNodeEntry {
    case filter(String, String)
    case later(String)
    case folders(String)
    case refresh(String)
    case empty(String)
    case peer(Int, EnginePeer, String, String)
    case info(String)
    case tip(String)
    case dismissTip(String)

    var section: ItemListSectionId {
        switch self {
        case .filter, .later, .folders, .refresh: return 0
        case .tip, .dismissTip: return 1
        case .empty, .peer: return 2
        case .info: return 3
        }
    }
    var stableId: String {
        switch self {
        case .filter: return "filter"
        case .later: return "later"
        case .folders: return "folders"
        case .refresh: return "refresh"
        case .empty: return "empty"
        case let .peer(_, peer, _, _): return "peer." + String(peer.id.toInt64())
        case .info: return "info"
        case .tip: return "tip"
        case .dismissTip: return "dismissTip"
        }
    }
    private var order: Int {
        switch self {
        case .filter: return -7
        case .later: return -6
        case .folders: return -5
        case .refresh: return -4
        case .tip: return -3
        case .dismissTip: return -2
        case .empty: return -1
        case let .peer(index, _, _, _): return index
        case .info: return Int.max
        }
    }
    static func <(lhs: Self, rhs: Self) -> Bool { lhs.order < rhs.order }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let a = arguments as! FocusQueueArguments
        switch self {
        case let .filter(title, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: label, sectionId: self.section, style: .blocks, action: a.choose)
        case let .later(title):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: "", sectionId: self.section, style: .blocks, action: a.openLater)
        case let .folders(title):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: "", sectionId: self.section, style: .blocks, action: a.openFolders)
        case let .peer(_, peer, title, reasons):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: reasons, labelStyle: .multilineDetailText, sectionId: self.section, style: .blocks, action: { a.open(peer) })
        case let .refresh(title):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: a.refresh)
        case let .dismissTip(title):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: a.dismissTip)
        case let .empty(text), let .info(text), let .tip(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

/// Openable, bounded snapshot of recent chat-list metadata. No message body is read for
/// ranking. The lock preference stays observed only for this controller's lifetime.
public func bananaFocusQueueController(context: AccountContext, initialFilter: BananaFocusFilter = .important) -> ViewController {
    let ru = ForkPresentationLanguage.prefersRussianStrings
    let selectedFilter = ValuePromise<BananaFocusFilter>(initialFilter, ignoreRepeated: true)
    let tipAccountId = context.account.id.int64
    let showTip = ValuePromise<Bool>(BananaContextualTip.focusQueue.shouldPresent(accountId: tipAccountId), ignoreRepeated: true)
    let refresh = ValuePromise<Int>(0, ignoreRepeated: true)
    var refreshGeneration = 0
    var snapshotReady = false
    var protectedPeers = Set<EnginePeer.Id>()
    var navigation: (() -> NavigationController?)?
    var presentImpl: ((ViewController) -> Void)?

    let arguments = FocusQueueArguments(choose: {
        let data = context.sharedContext.currentPresentationData.with { $0 }
        let sheet = ActionSheetController(presentationData: data)
        let items: [ActionSheetItem] = BananaFocusFilter.allCases.map { choice in
            ActionSheetButtonItem(title: choice.label, action: { [weak sheet] in
                sheet?.dismissAnimated()
                selectedFilter.set(choice)
            })
        }
        sheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in sheet?.dismissAnimated() })
        ])])
        presentImpl?(sheet)
    }, openLater: {
        navigation?()?.pushViewController(forkMessageBookmarksController(context: context, initialReading: .later, recentOnly: true))
    }, openFolders: {
        navigation?()?.pushViewController(chatListFilterPresetListController(context: context, mode: .default))
    }, dismissTip: {
        BananaContextualTip.focusQueue.dismiss(accountId: tipAccountId)
        showTip.set(false)
    }, refresh: {
        snapshotReady = false
        refreshGeneration += 1
        refresh.set(refreshGeneration)
    }, open: { peer in
        guard snapshotReady, !protectedPeers.contains(peer.id), !ArchiveLockSession.shared.isLockedArchivedPeer(peer.id, accountId: context.account.id.int64, accountPeerId: context.account.peerId),
              let nav = navigation?() else { return }
        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: nav, context: context, chatLocation: .peer(peer), keepStack: .always))
    })

    let snapshot = refresh.get()
    |> mapToSignal { generation -> Signal<([EngineChatList.Item], Set<EnginePeer.Id>, Bool, Int), NoError> in
        let readySnapshot = context.engine.messages.chatList(group: .root, count: BananaFocusFilter.maxSourceChats)
        |> filter { !$0.isLoading }
        |> take(1)
        |> mapToSignal { list -> Signal<([EngineChatList.Item], Set<EnginePeer.Id>, Bool, Int), NoError> in
            let items = Array(list.items.prefix(BananaFocusFilter.maxSourceChats))
            let candidates = Set(items.map { $0.renderedPeer.peerId })
            return bananaFocusRestrictedPeerIds(engine: context.engine, candidates: candidates, verifyPeerIds: candidates)
            |> map { (items, $0, false, generation) }
        }
        // A new explicit refresh cancels the previous bounded metadata subscription.
        return Signal<([EngineChatList.Item], Set<EnginePeer.Id>, Bool, Int), NoError>.single(([], [], true, generation))
        |> then(readySnapshot)
    }

    let signal = combineLatest(context.sharedContext.presentationData, selectedFilter.get(), snapshot, showTip.get())
    |> deliverOnMainQueue
    |> filter { _, _, checked, _ in checked.3 == refreshGeneration }
    |> map { data, selection, checked, tipVisible -> (ItemListControllerState, (ItemListNodeState, Any)) in
        snapshotReady = !checked.2
        if snapshotReady { protectedPeers = checked.1 }
        var entries: [FocusQueueEntry] = [
            .filter(ru ? "Показывать" : "Show", selection.label),
            .later(ru ? "Ответить позже" : "Reply Later"),
            .folders(ru ? "Создать свои папки" : "Custom Chat Folders"),
            .refresh(ru ? "Обновить" : "Refresh")
        ]
        if tipVisible {
            entries.append(.tip(ru ? "Совет: нажмите и удерживайте сообщение, чтобы отметить его «Ответить позже»." : "Tip: Touch and hold a message to mark it Reply Later."))
            entries.append(.dismissTip(ru ? "Понятно" : "Got It"))
        }
        var seen = Set<EnginePeer.Id>()
        var count = 0
        for item in checked.0 {
            guard count < BananaFocusFilter.maxVisibleChats, let peer = item.renderedPeer.peer,
                  bananaFocusPeerIsEligible(peer), seen.insert(peer.id).inserted else { continue }
            let metadata = BananaFocusMetadata(
                unread: item.readCounters?.isUnread ?? false,
                mentions: item.hasUnseenMentions,
                draft: item.draft != nil || item.mediaDraftContentType != nil,
                muted: item.isMuted,
                protected: checked.1.contains(peer.id) || peer.id.namespace == Namespaces.Peer.SecretChat
            )
            guard selection.matches(metadata) else { continue }
            var reasons: [String] = []
            if metadata.mentions { reasons.append(ru ? "Упоминание" : "Mention") }
            if metadata.draft { reasons.append(ru ? "Черновик" : "Draft") }
            if metadata.unread { reasons.append(ru ? "Непрочитано" : "Unread") }
            entries.append(.peer(count, peer, peer.displayTitle(strings: data.strings, displayOrder: data.nameDisplayOrder), reasons.joined(separator: " · ")))
            count += 1
        }
        if checked.2 {
            entries.append(.empty(ru ? "Ожидаем локальный список чатов. Если он недоступен, откройте обычный список чатов." : "Waiting for the local chat list. If unavailable, open the regular Chats list."))
        } else if count == 0 {
            entries.append(.empty(ru ? "Нет подходящих недавних чатов." : "No matching recent chats."))
        }
        entries.append(.info(ru ? "При открытии или обновлении проверяются до 100 недавних чатов; показываются до 50 совпадений. Защищённые и секретные чаты не показываются." : "Checks up to 100 recent chats when opened or refreshed, and shows up to 50 matches. Protected and secret chats are not shown."))
        let presentation = ItemListPresentationData(data)
        let state = ItemListControllerState(presentationData: presentation, title: .text(ru ? "Фокус" : "Focus Queue"), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: data.strings.Common_Back))
        return (state, (ItemListNodeState(presentationData: presentation, entries: entries, style: .blocks), arguments))
    }
    let controller = ItemListController(context: context, state: signal)
    navigation = { [weak controller] in controller?.navigationController as? NavigationController }
    presentImpl = { [weak controller] sheet in controller?.present(sheet, in: .window(.root)) }
    return controller
}
