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

private extension ForkMessageBookmark.ReadingState {
    var label: String {
        let ru = ForkPresentationLanguage.prefersRussianStrings
        switch self {
        case .later: return ru ? "На потом" : "Later"
        case .done: return ru ? "Готово" : "Done"
        }
    }
}

private enum BookmarkFilter: Equatable {
    case all
    case tag(String)
    case reading(ForkMessageBookmark.ReadingState)
}

private final class ForkMessageBookmarksArguments {
    let chooseFilter: () -> Void
    let openBookmark: (ForkMessageBookmark) -> Void

    init(chooseFilter: @escaping () -> Void, openBookmark: @escaping (ForkMessageBookmark) -> Void) {
        self.chooseFilter = chooseFilter
        self.openBookmark = openBookmark
    }
}

private enum ForkMessageBookmarksEntry: ItemListNodeEntry {
    case filter(String, String)
    case empty(String)
    case bookmark(Int, ForkMessageBookmark)

    var section: ItemListSectionId { 0 }

    var stableId: Int32 {
        switch self {
        case .filter:
            return -2
        case .empty:
            return -1
        case let .bookmark(index, _):
            return Int32(index)
        }
    }

    static func <(lhs: ForkMessageBookmarksEntry, rhs: ForkMessageBookmarksEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! ForkMessageBookmarksArguments
        switch self {
        case let .filter(title, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: label, sectionId: self.section, style: .blocks, action: {
                arguments.chooseFilter()
            })
        case let .empty(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .bookmark(_, bookmark):
            let tags = ([bookmark.readingState?.label].compactMap { $0 } + bookmark.tags.map { "#\($0)" }).joined(separator: " ")
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: bookmark.chatTitle, label: tags, additionalDetailLabel: bookmark.snippet, sectionId: self.section, style: .blocks, action: {
                arguments.openBookmark(bookmark)
            })
        }
    }
}

/// Fork (Regram): list of this account's bookmarked messages. Filter by tag; tap to jump back to the message or remove it.
public func forkMessageBookmarksController(context: AccountContext) -> ViewController {
    let russian = ForkPresentationLanguage.prefersRussianStrings
    let accountPeerId = context.account.peerId
    let selectedFilter = ValuePromise<BookmarkFilter>(.all, ignoreRepeated: true)
    let refresh = ValuePromise<Int>(0)
    let refreshCounter = Atomic<Int>(value: 0)

    var presentImpl: ((ViewController) -> Void)?
    var navigationControllerImpl: (() -> NavigationController?)?

    var protectedIds = Set<EnginePeer.Id>()
    func visibleBookmarks() -> [ForkMessageBookmark] {
        return ForkMessageBookmarks.all(accountPeerId: accountPeerId).filter { !protectedIds.contains(EnginePeer.Id($0.peerId)) }
    }
    let arguments = ForkMessageBookmarksArguments(
        chooseFilter: {
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            var tags: [String] = []
            for bookmark in visibleBookmarks() {
                for tag in bookmark.tags where !tags.contains(tag) {
                    tags.append(tag)
                }
            }
            let sheet = ActionSheetController(presentationData: presentationData)
            var items: [ActionSheetItem] = []
            items.append(ActionSheetButtonItem(title: russian ? "Все" : "All", color: .accent, action: { [weak sheet] in
                sheet?.dismissAnimated()
                selectedFilter.set(.all)
            }))
            for state in [ForkMessageBookmark.ReadingState.later, .done] {
                items.append(ActionSheetButtonItem(title: state.label, color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    selectedFilter.set(.reading(state))
                }))
            }
            for tag in tags {
                items.append(ActionSheetButtonItem(title: "#\(tag)", color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    selectedFilter.set(.tag(tag))
                }))
            }
            sheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                })
            ])])
            presentImpl?(sheet)
        },
        openBookmark: { bookmark in
            guard !protectedIds.contains(EnginePeer.Id(bookmark.peerId)) else { return }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let sheet = ActionSheetController(presentationData: presentationData)
            func changeState(_ state: ForkMessageBookmark.ReadingState?) {
                guard !protectedIds.contains(EnginePeer.Id(bookmark.peerId)) else { return }
                ForkMessageBookmarks.setReadingState(accountPeerId: accountPeerId, identity: bookmark.identity, state: state)
                refresh.set(refreshCounter.modify { $0 + 1 })
            }
            let nextState: ForkMessageBookmark.ReadingState = bookmark.readingState == .later ? .done : .later
            var actions: [ActionSheetItem] = [
                ActionSheetTextItem(title: bookmark.snippet, parseMarkdown: false),
                ActionSheetButtonItem(title: russian ? "Перейти к сообщению" : "Go to message", color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    let peerId = EnginePeer.Id(bookmark.peerId)
                    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                    |> deliverOnMainQueue).startStandalone(next: { peer in
                        guard !protectedIds.contains(peerId), let peer, let navigationController = navigationControllerImpl?() else {
                            return
                        }
                        let messageId = EngineMessage.Id(peerId: peerId, namespace: bookmark.messageNamespace, id: bookmark.messageId)
                        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), useExisting: true))
                    })
                }),
                ActionSheetButtonItem(title: nextState.label, color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    changeState(nextState)
                })
            ]
            if bookmark.readingState != nil {
                actions.append(ActionSheetButtonItem(title: russian ? "Снять отметку" : "Clear Status", color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    changeState(nil)
                }))
            }
            actions.append(ActionSheetButtonItem(title: russian ? "Удалить закладку" : "Remove bookmark", color: .destructive, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    ForkMessageBookmarks.remove(accountPeerId: accountPeerId, identity: bookmark.identity)
                    let next = refreshCounter.modify { $0 + 1 }
                    refresh.set(next)
                }))
            sheet.setItemGroups([ActionSheetItemGroup(items: actions), ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                })
            ])])
            presentImpl?(sheet)
        }
    )

    let signal = combineLatest(
        context.sharedContext.presentationData,
        selectedFilter.get(),
        refresh.get()
        |> mapToSignal { _ -> Signal<Set<EnginePeer.Id>, NoError> in
            let candidates = Set(ForkMessageBookmarks.all(accountPeerId: accountPeerId).map { EnginePeer.Id($0.peerId) })
            return protectedChatPeerIds(engine: context.engine, candidates: candidates)
        }
    )
    |> deliverOnMainQueue
    |> map { presentationData, filter, locked -> (ItemListControllerState, (ItemListNodeState, Any)) in
        protectedIds = locked
        var bookmarks = visibleBookmarks()
        var label = russian ? "Все" : "All"
        switch filter {
        case .all: break
        case let .tag(tag):
            label = "#" + tag
            bookmarks.removeAll { !$0.tags.contains(tag) }
        case let .reading(state):
            label = state.label
            bookmarks.removeAll { $0.readingState != state }
        }
        var entries: [ForkMessageBookmarksEntry] = []
        entries.append(.filter(russian ? "Фильтр" : "Filter", label))
        if bookmarks.isEmpty && filter != .all {
            entries.append(.empty(russian ? "Нет совпадений. Выберите другой фильтр." : "No matches. Choose another filter."))
        } else if bookmarks.isEmpty {
            entries.append(.empty(russian ? "Закладок пока нет. Добавьте их из меню сообщения." : "No bookmarks yet. Add them from a message's menu."))
        } else {
            for (index, bookmark) in bookmarks.enumerated() {
                entries.append(.bookmark(index, bookmark))
            }
        }
        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(russian ? "Закладки" : "Bookmarks"),
            leftNavigationButton: nil,
            rightNavigationButton: nil,
            backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back)
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: entries,
            style: .blocks
        )
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    navigationControllerImpl = { [weak controller] in
        return controller?.navigationController as? NavigationController
    }
    return controller
}
