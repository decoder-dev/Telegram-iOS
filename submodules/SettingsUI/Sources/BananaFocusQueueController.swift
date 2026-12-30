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
    let open: (EnginePeer) -> Void
    init(choose: @escaping () -> Void, openLater: @escaping () -> Void, openFolders: @escaping () -> Void, dismissTip: @escaping () -> Void, open: @escaping (EnginePeer) -> Void) {
        self.choose = choose
        self.openLater = openLater
        self.openFolders = openFolders
        self.dismissTip = dismissTip
        self.open = open
    }
}

private enum FocusQueueEntry: ItemListNodeEntry {
    case filter(String, String)
    case later(String)
    case folders(String)
    case empty(String)
    case peer(Int, EnginePeer, String, String)
    case info(String)
    case tip(String)
    case dismissTip(String)

    var section: ItemListSectionId {
        switch self {
        case .filter, .later, .folders: return 0
        case .empty, .peer: return 1
        case .info: return 2
        case .tip, .dismissTip: return 3
        }
    }
    var stableId: String {
        switch self {
        case .filter: return "filter"
        case .later: return "later"
        case .folders: return "folders"
        case .empty: return "empty"
        case let .peer(_, peer, _, _): return "peer." + String(peer.id.toInt64())
        case .info: return "info"
        case .tip: return "tip"
        case .dismissTip: return "dismissTip"
        }
    }
    private var order: Int {
        switch self {
        case .filter: return -4
        case .later: return -3
        case .folders: return -2
        case .empty: return -1
        case let .peer(index, _, _, _): return index
        case .info: return Int.max - 2
        case .tip: return Int.max - 1
        case .dismissTip: return Int.max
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
        case let .dismissTip(title):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: "", sectionId: self.section, style: .blocks, action: a.dismissTip)
        case let .empty(text), let .info(text), let .tip(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

/// Openable, bounded snapshot of recent chat-list metadata. No message body is read for
/// ranking. The lock preference stays observed only for this controller's lifetime.
public func bananaFocusQueueController(context: AccountContext) -> ViewController {
    let ru = ForkPresentationLanguage.prefersRussianStrings
    let selectedFilter = ValuePromise<BananaFocusFilter>(.important, ignoreRepeated: true)
    let showTip = ValuePromise<Bool>(BananaContextualTip.focusQueue.claimPresentation(accountId: context.account.id.int64), ignoreRepeated: true)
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
        navigation?()?.pushViewController(forkMessageBookmarksController(context: context, initialReading: .later))
    }, openFolders: {
        navigation?()?.pushViewController(chatListFilterPresetListController(context: context, mode: .default))
    }, dismissTip: {
        showTip.set(false)
    }, open: { peer in
        guard !protectedPeers.contains(peer.id), !ArchiveLockSession.shared.isLockedArchivedPeer(peer.id),
              let nav = navigation?() else { return }
        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: nav, context: context, chatLocation: .peer(peer), keepStack: .always))
    })

    let readySnapshot = context.engine.messages.chatList(group: .root, count: BananaFocusFilter.maxSourceChats)
    |> filter { !$0.isLoading }
    |> take(1)
    |> mapToSignal { list -> Signal<([EngineChatList.Item], Set<EnginePeer.Id>, Bool), NoError> in
        let items = Array(list.items.prefix(BananaFocusFilter.maxSourceChats))
        let candidates = Set(items.map { $0.renderedPeer.peerId })
        return protectedChatPeerIds(engine: context.engine, candidates: candidates)
        |> map { (items, $0, false) }
    }
    let snapshot = Signal<([EngineChatList.Item], Set<EnginePeer.Id>, Bool), NoError>.single(([], [], true))
    |> then(readySnapshot)

    let signal = combineLatest(context.sharedContext.presentationData, selectedFilter.get(), snapshot, showTip.get())
    |> deliverOnMainQueue
    |> map { data, selection, checked, tipVisible -> (ItemListControllerState, (ItemListNodeState, Any)) in
        protectedPeers = checked.1
        var entries: [FocusQueueEntry] = [
            .filter(ru ? "Показывать" : "Show", selection.label),
            .later(ru ? "Ответить позже" : "Reply Later"),
            .folders(ru ? "Создать свои папки" : "Custom Chat Folders")
        ]
        var seen = Set<EnginePeer.Id>()
        var count = 0
        for item in checked.0 {
            guard count < BananaFocusFilter.maxVisibleChats, let peer = item.renderedPeer.peer,
                  !peer.isDeleted, seen.insert(peer.id).inserted else { continue }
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
        entries.append(.info(ru ? "При открытии проверяются до 100 недавних чатов; показываются до 50 совпадений. Защищённые и секретные чаты не показываются." : "Checks up to 100 recent chats when opened and shows up to 50 matches. Protected and secret chats are not shown."))
        if tipVisible {
            entries.append(.tip(ru ? "Совет: нажмите и удерживайте сообщение, чтобы отметить его «Ответить позже»." : "Tip: Touch and hold a message to mark it Reply Later."))
            entries.append(.dismissTip(ru ? "Понятно" : "Got It"))
        }
        let presentation = ItemListPresentationData(data)
        let state = ItemListControllerState(presentationData: presentation, title: .text(ru ? "Фокус" : "Focus Queue"), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: data.strings.Common_Back))
        return (state, (ItemListNodeState(presentationData: presentation, entries: entries, style: .blocks), arguments))
    }
    let controller = ItemListController(context: context, state: signal)
    navigation = { [weak controller] in controller?.navigationController as? NavigationController }
    presentImpl = { [weak controller] sheet in controller?.present(sheet, in: .window(.root)) }
    return controller
}
