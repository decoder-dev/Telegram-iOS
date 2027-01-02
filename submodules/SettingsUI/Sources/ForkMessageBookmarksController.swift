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

private struct BookmarkFilter: Equatable {
    var tag: String?
    var reading: ForkMessageBookmark.ReadingState?
}


private final class ForkMessageBookmarksArguments {
    let updateQuery: (String) -> Void
    let chooseTag: () -> Void
    let chooseReading: () -> Void
    let openBookmark: (ForkMessageBookmark) -> Void

    init(updateQuery: @escaping (String) -> Void, chooseTag: @escaping () -> Void, chooseReading: @escaping () -> Void, openBookmark: @escaping (ForkMessageBookmark) -> Void) {
        self.updateQuery = updateQuery
        self.chooseTag = chooseTag
        self.chooseReading = chooseReading
        self.openBookmark = openBookmark
    }
}

private enum ForkMessageBookmarksEntry: ItemListNodeEntry {
    case search(String)
    case tag(String, String)
    case reading(String, String)
    case empty(String)
    case bookmark(Int, ForkMessageBookmark)
    case recentScope(String)

    var section: ItemListSectionId {
        switch self {
        case .search, .tag, .reading: return 0
        case .empty, .bookmark: return 1
        case .recentScope: return 2
        }
    }

    var stableId: String {
        switch self {
        case .search: return "search"
        case .tag: return "tag"
        case .reading: return "reading"
        case .empty: return "empty"
        case .recentScope: return "recentScope"
        case let .bookmark(_, bookmark): return "bookmark." + bookmark.identity
        }
    }

    private var order: Int {
        switch self {
        case .search: return -4
        case .tag: return -3
        case .reading: return -2
        case .empty: return -1
        case let .bookmark(index, _): return index
        case .recentScope: return Int.max
        }
    }

    static func <(lhs: ForkMessageBookmarksEntry, rhs: ForkMessageBookmarksEntry) -> Bool {
        return lhs.order < rhs.order
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! ForkMessageBookmarksArguments
        switch self {
        case let .search(query):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(), text: query, placeholder: ForkPresentationLanguage.prefersRussianStrings ? "Поиск закладок" : "Search Bookmarks", type: .regular(capitalization: false, autocorrection: false), clearType: .always, sectionId: self.section, textUpdated: arguments.updateQuery, action: {})
        case let .tag(title, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: label, sectionId: self.section, style: .blocks, action: arguments.chooseTag)
        case let .reading(title, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: label, sectionId: self.section, style: .blocks, action: arguments.chooseReading)
        case let .empty(text), let .recentScope(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .bookmark(_, bookmark):
            let tags = ([bookmark.readingState?.label].compactMap { $0 } + bookmark.tags.map { "#\($0)" }).joined(separator: " ")
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: bookmark.chatTitle, label: tags, labelStyle: .multilineDetailText, additionalDetailLabel: bookmark.snippet, sectionId: self.section, style: .blocks, action: {
                arguments.openBookmark(bookmark)
            })
        }
    }
}

/// Mirror Telegram's forum-aware navigation: opening a bare channel peer opens its topic list,
/// not the saved message's topic.
private func bookmarkNavigateLocation(peer: EnginePeer, threadId: Int64?) -> NavigateToChatControllerParams.Location {
    if case let .channel(channel) = peer, channel.isForumOrMonoForum, let threadId {
        return .replyThread(ChatReplyThreadMessage(peerId: peer.id, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: channel.isMonoForum, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false))
    }
    return .peer(peer)
}

/// Account-specific bookmarks, with independent tag/status facets and local text search.
public func forkMessageBookmarksController(context: AccountContext, initialReading: ForkMessageBookmark.ReadingState? = nil, recentOnly: Bool = false) -> ViewController {
    let russian = ForkPresentationLanguage.prefersRussianStrings
    let accountPeerId = context.account.peerId
    let initialFilter = BookmarkFilter(tag: nil, reading: initialReading)
    let selectedFilter = ValuePromise<BookmarkFilter>(initialFilter, ignoreRepeated: true)
    let currentFilter = Atomic<BookmarkFilter>(value: initialFilter)
    let searchQuery = ValuePromise<String>("", ignoreRepeated: true)

    func updateFilter(_ update: (inout BookmarkFilter) -> Void) {
        selectedFilter.set(currentFilter.modify { value in
            var updated = value
            update(&updated)
            return updated
        })
    }
    let refresh = ValuePromise<Int>(0)
    let refreshCounter = Atomic<Int>(value: 0)

    var presentImpl: ((ViewController) -> Void)?
    var navigationControllerImpl: (() -> NavigationController?)?

    var protectedIds = Set<EnginePeer.Id>()
    // The protection result belongs to this exact snapshot. Do not reread newer bookmarks
    // for a search keystroke while their peer IDs still have no protection decision.
    var checkedBookmarks: [ForkMessageBookmark] = []
    var checkedIdentities = Set<String>()
    var activeBookmarkSheet: (identity: String, peerId: EnginePeer.Id, dismiss: () -> Void)?
    var dismissTagSheet: (() -> Void)?
    func visibleBookmarks() -> [ForkMessageBookmark] {
        return checkedBookmarks.filter { !protectedIds.contains(EnginePeer.Id($0.peerId)) }
    }
    let arguments = ForkMessageBookmarksArguments(
        updateQuery: { searchQuery.set($0) },
        chooseTag: {
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            var tags: [String] = []
            for bookmark in visibleBookmarks() {
                for tag in bookmark.tags where !tags.contains(tag) {
                    tags.append(tag)
                }
            }
            let sheet = ActionSheetController(presentationData: presentationData)
            if recentOnly { dismissTagSheet = { [weak sheet] in sheet?.dismissAnimated() } }
            var items: [ActionSheetItem] = []
            items.append(ActionSheetButtonItem(title: russian ? "Все" : "All", color: .accent, action: { [weak sheet] in
                sheet?.dismissAnimated()
                updateFilter { $0.tag = nil }
            }))
            for tag in tags {
                items.append(ActionSheetButtonItem(title: "#\(tag)", color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    updateFilter { $0.tag = tag }
                }))
            }
            sheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                })
            ])])
            presentImpl?(sheet)
        },
        chooseReading: {
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let sheet = ActionSheetController(presentationData: presentationData)
            var items: [ActionSheetItem] = [
                ActionSheetButtonItem(title: russian ? "Все" : "All", color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    updateFilter { $0.reading = nil }
                })
            ]
            for state in [ForkMessageBookmark.ReadingState.later, .done] {
                items.append(ActionSheetButtonItem(title: state.label, color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    updateFilter { $0.reading = state }
                }))
            }
            sheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in sheet?.dismissAnimated() })
            ])])
            presentImpl?(sheet)
        },
        openBookmark: { bookmark in
            guard !recentOnly || checkedIdentities.contains(bookmark.identity), !protectedIds.contains(EnginePeer.Id(bookmark.peerId)) else { return }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let sheet = ActionSheetController(presentationData: presentationData)
            if recentOnly {
                activeBookmarkSheet = (bookmark.identity, EnginePeer.Id(bookmark.peerId), { [weak sheet] in sheet?.dismissAnimated() })
            }
            func changeState(_ state: ForkMessageBookmark.ReadingState?) {
                guard !recentOnly || checkedIdentities.contains(bookmark.identity), !protectedIds.contains(EnginePeer.Id(bookmark.peerId)) else { return }
                activeBookmarkSheet = nil
                ForkMessageBookmarks.setReadingState(accountPeerId: accountPeerId, identity: bookmark.identity, state: state)
                refresh.set(refreshCounter.modify { $0 + 1 })
            }
            let nextState: ForkMessageBookmark.ReadingState = bookmark.readingState == .later ? .done : .later
            var actions: [ActionSheetItem] = [
                ActionSheetTextItem(title: bookmark.snippet, parseMarkdown: false),
                ActionSheetButtonItem(title: russian ? "Перейти к сообщению" : "Go to message", color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    activeBookmarkSheet = nil
                    let peerId = EnginePeer.Id(bookmark.peerId)
                    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                    |> deliverOnMainQueue).startStandalone(next: { peer in
                        guard !recentOnly || checkedIdentities.contains(bookmark.identity), !protectedIds.contains(peerId),
                              !ArchiveLockSession.shared.isLockedArchivedPeer(peerId, accountId: context.account.id.int64, accountPeerId: context.account.peerId), let peer,
                              !recentOnly || bananaFocusPeerIsEligible(peer),
                              let navigationController = navigationControllerImpl?() else {
                            return
                        }
                        let messageId = EngineMessage.Id(peerId: peerId, namespace: bookmark.messageNamespace, id: bookmark.messageId)
                        let location = bookmarkNavigateLocation(peer: peer, threadId: bookmark.threadId)
                        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: location, subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), useExisting: true))
                    })
                }),
                ActionSheetButtonItem(title: nextState.label, color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    changeState(nextState)
                })
            ]
            let reminderAccountId = context.account.id.int64
            let reminderPeerId = accountPeerId.toInt64()
            if bookmark.readingState == .later {
                let scheduledDate = BananaBookmarkReminders.scheduledDate(accountId: reminderAccountId, accountPeerId: reminderPeerId, identity: bookmark.identity)
                let scheduled = scheduledDate != nil
                let scheduling = BananaBookmarkReminders.isScheduling(accountId: reminderAccountId, accountPeerId: reminderPeerId, identity: bookmark.identity)
                if let scheduledDate {
                    let formatted = DateFormatter.localizedString(from: scheduledDate, dateStyle: .medium, timeStyle: .short)
                    actions.append(ActionSheetTextItem(title: (russian ? "Напоминание: " : "Reminder: ") + formatted, parseMarkdown: false))
                }
                if scheduling {
                    actions.append(ActionSheetTextItem(title: russian ? "Проверяем напоминание…" : "Checking reminder…"))
                }
                if scheduled || scheduling {
                    actions.append(ActionSheetButtonItem(title: russian ? "Отменить напоминание" : "Cancel Reminder", action: { [weak sheet] in
                        sheet?.dismissAnimated()
                        BananaBookmarkReminders.cancel(accountId: reminderAccountId, accountPeerId: reminderPeerId, identity: bookmark.identity)
                    }))
                }
                actions.append(ActionSheetButtonItem(title: scheduled ? (russian ? "Изменить напоминание" : "Change Reminder") : (russian ? "Напомнить" : "Remind Me"), color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    let choices = ActionSheetController(presentationData: presentationData)
                    guard !recentOnly || checkedIdentities.contains(bookmark.identity), !protectedIds.contains(EnginePeer.Id(bookmark.peerId)) else { return }
                    if recentOnly {
                        activeBookmarkSheet = (bookmark.identity, EnginePeer.Id(bookmark.peerId), { [weak choices] in choices?.dismissAnimated() })
                    }
                    let durations: [(String, TimeInterval)] = [
                        (russian ? "Через 1 час" : "In 1 Hour", 3600),
                        (russian ? "Через 3 часа" : "In 3 Hours", 10800),
                        (russian ? "Через 24 часа" : "In 24 Hours", 86400)
                    ]
                    var items: [ActionSheetItem] = [ActionSheetTextItem(title: scheduled ? (russian ? "Прежнее напоминание действует, пока новое не принято. Уведомление не содержит текста сообщения или названия чата." : "The previous reminder stays active until the new one is accepted. The notification contains no message or chat name.") : (russian ? "Локальное напоминание без текста сообщения или названия чата." : "A local reminder without the message text or chat name."))]
                    for (label, delay) in durations {
                        items.append(ActionSheetButtonItem(title: label, action: { [weak choices] in
                            choices?.dismissAnimated()
                            let peerId = EnginePeer.Id(bookmark.peerId)
                            BananaBookmarkReminders.schedule(accountId: reminderAccountId, accountPeerId: reminderPeerId, identity: bookmark.identity, delay: delay, russian: russian, stillEligible: {
                                guard !recentOnly || checkedIdentities.contains(bookmark.identity), !protectedIds.contains(peerId), !ArchiveLockSession.shared.isLockedArchivedPeer(peerId, accountId: context.account.id.int64, accountPeerId: context.account.peerId),
                                      let current = ForkMessageBookmarks.find(accountPeerId: accountPeerId, peerId: bookmark.peerId, messageNamespace: bookmark.messageNamespace, messageId: bookmark.messageId) else { return false }
                                return current.readingState == .later
                            }, completion: { ok in
                                let text: String
                                if ok, let date = BananaBookmarkReminders.scheduledDate(accountId: reminderAccountId, accountPeerId: reminderPeerId, identity: bookmark.identity) {
                                    text = (russian ? "Напоминание запланировано." : "Reminder Scheduled.") + "\n" + DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short)
                                } else if ok {
                                    text = russian ? "Активного напоминания больше нет." : "There is no longer an active reminder."
                                } else {
                                    text = russian ? "Не удалось запланировать напоминание. Проверьте разрешения на уведомления и число активных напоминаний." : "Could not schedule reminder. Check notification permissions and the number of active reminders."
                                }
                                presentImpl?(textAlertController(context: context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]))
                            })
                        }))
                    }
                    choices.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
                        ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak choices] in choices?.dismissAnimated() })
                    ])])
                    presentImpl?(choices)
                }))
            }
            if bookmark.readingState != nil {
                actions.append(ActionSheetButtonItem(title: russian ? "Снять отметку" : "Clear Status", color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    changeState(nil)
                }))
            }
            actions.append(ActionSheetButtonItem(title: russian ? "Удалить закладку" : "Remove bookmark", color: .destructive, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    guard !recentOnly || checkedIdentities.contains(bookmark.identity), !protectedIds.contains(EnginePeer.Id(bookmark.peerId)) else { return }
                    activeBookmarkSheet = nil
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
        searchQuery.get(),
        refresh.get()
        |> mapToSignal { _ -> Signal<([ForkMessageBookmark], Set<EnginePeer.Id>), NoError> in
            let all = ForkMessageBookmarks.all(accountPeerId: accountPeerId)
            let snapshot = recentOnly ? Array(all.prefix(BananaFocusFilter.maxSourceChats)) : all
            let candidates = Set(snapshot.map { EnginePeer.Id($0.peerId) })
            let restrictions = recentOnly ? bananaFocusRestrictedPeerIds(engine: context.engine, candidates: candidates, verifyPeerIds: candidates) : protectedChatPeerIds(engine: context.engine, candidates: candidates)
            let checked = restrictions |> map { (snapshot, $0) }
            // An explicit refresh must not keep the previous checked preview while
            // new peer protection is unknown. Full library retains existing behavior.
            if recentOnly {
                return Signal<([ForkMessageBookmark], Set<EnginePeer.Id>), NoError>.single(([], []))
                |> then(checked)
            }
            return checked
        }
    )
    |> deliverOnMainQueue
    |> map { presentationData, filter, query, checked -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let nextIdentities = recentOnly ? Set(checked.0.map { $0.identity }) : Set<String>()
        if recentOnly {
            if let active = activeBookmarkSheet, !nextIdentities.contains(active.identity) || checked.1.contains(active.peerId) {
                active.dismiss()
                activeBookmarkSheet = nil
            }
            if protectedIds != checked.1 || checkedIdentities != nextIdentities {
                dismissTagSheet?()
                dismissTagSheet = nil
            }
        }
        checkedBookmarks = checked.0
        protectedIds = checked.1
        checkedIdentities = nextIdentities
        let bookmarks = visibleBookmarks().filter { $0.matches(query: query, tag: filter.tag, readingState: filter.reading) }
        let all = russian ? "Все" : "All"
        var entries: [ForkMessageBookmarksEntry] = [
            .search(query),
            .tag(russian ? "Теги" : "Tags", filter.tag.map { "#" + $0 } ?? all),
            .reading(russian ? "Статус" : "Status", filter.reading?.label ?? all)
        ]
        if bookmarks.isEmpty, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || filter.tag != nil || filter.reading != nil {
            entries.append(.empty(russian ? "Нет совпадений. Измените поиск или фильтры." : "No matches. Change your search or filters."))
        } else if bookmarks.isEmpty {
            entries.append(.empty(russian ? "Закладок пока нет. Добавьте их из меню сообщения." : "No bookmarks yet. Add them from a message's menu."))
        } else {
            for (index, bookmark) in bookmarks.enumerated() {
                entries.append(.bookmark(index, bookmark))
            }
        }
        if recentOnly {
            entries.append(.recentScope(russian ? "До 100 недавних закладок. Чтобы открыть всю библиотеку, нажмите и удерживайте сообщение, затем выберите «Закладки»." : "Up to 100 recent bookmarks. For the full library, touch and hold a message, then choose Bookmarks."))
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
