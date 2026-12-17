import Foundation
import UIKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import AppBundle

private struct ChannelNewsEntry: ItemListNodeEntry {
    let id: EngineMessage.Id?
    let timestamp: Int32
    let title: String
    let preview: String

    var section: ItemListSectionId { 0 }
    var stableId: EnginePeer.Id? { self.id?.peerId }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.timestamp != rhs.timestamp {
            return lhs.timestamp > rhs.timestamp
        }
        guard let left = lhs.id, let right = rhs.id else {
            return lhs.id == nil && rhs.id != nil
        }
        return left < right
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        guard let id = self.id else {
            return ItemListTextItem(presentationData: presentationData, text: .plain(self.title), sectionId: self.section)
        }
        let open = arguments as! (EngineMessage.Id) -> Void
        return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: self.title, label: "", additionalDetailLabel: self.preview, sectionId: self.section, style: .blocks, action: { open(id) })
    }
}

/// Local subscriptions only. Never requests a feed for an account without server access.
public func bananaChannelNewsController(context: AccountContext) -> ViewController {
    let icon = UIImage(bundleImageName: "Chat List/Tabs/IconNews")?.withRenderingMode(.alwaysTemplate)
    let filter = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: [], include: { peer, _, _, _, _ in
        guard let channel = peer as? TelegramChannel, case .broadcast = channel.info else { return false }
        return channel.participationStatus == .member && channel.restrictionInfo == nil
    })
    let preference = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings))
    let posts = combineLatest(context.account.viewTracker.tailChatListView(groupId: .root, filterPredicate: filter, count: 100), preference)
    |> map { result, value -> [ChannelNewsEntry] in
        let locks = value?.get(ChatArchiveSettings.self) ?? .default
        var entries: [ChannelNewsEntry] = []
        for entry in result.0.entries {
            guard case let .MessageEntry(data) = entry, let channel = data.renderedPeer.peer as? TelegramChannel,
                  case .broadcast = channel.info, channel.participationStatus == .member, channel.restrictionInfo == nil,
                  !locks.locksPeer(channel.id), let message = data.messages.max(by: { $0.timestamp < $1.timestamp }),
                  message.id.peerId == channel.id, message.id.namespace == Namespaces.Message.Cloud else { continue }
            let spoiler = message.attributes.contains { attribute in
                guard let entities = attribute as? TextEntitiesMessageAttribute else { return false }
                return entities.entities.contains(where: { $0.type == .Spoiler })
            }
            let preview = spoiler ? "•••" : String(message.text.prefix(150)).replacingOccurrences(of: "\n", with: " ")
            entries.append(ChannelNewsEntry(id: message.id, timestamp: message.timestamp, title: channel.title, preview: preview))
        }
        return entries.sorted()
    }
    |> distinctUntilChanged
    var navigation: (() -> NavigationController?)?
    let open: (EngineMessage.Id) -> Void = { id in
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id.peerId))
        |> deliverOnMainQueue).startStandalone(next: { peer in
            guard let peer, let controller = navigation?(), !ArchiveLockSession.shared.isLockedArchivedPeer(id.peerId) else { return }
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: controller, context: context, chatLocation: .peer(peer), subject: .message(id: .id(id), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), useExisting: true))
        })
    }
    let signal = combineLatest(context.sharedContext.presentationData, posts)
    |> deliverOnMainQueue
    |> map { data, posts -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let russian = ForkPresentationLanguage.prefersRussianStrings
        let title = data.strings.News_Title
        let description = posts.isEmpty
            ? (russian ? "Здесь появятся публикации каналов, на которые вы подпишетесь." : "Posts from channels you join will appear here.")
            : (russian ? "Последние публикации из ваших каналов" : "Latest posts from your channels")
        let header = ChannelNewsEntry(id: nil, timestamp: Int32.max, title: description, preview: "")
        let presentation = ItemListPresentationData(data)
        let state = ItemListControllerState(presentationData: presentation, title: .text(title), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: data.strings.Common_Back), tabBarItem: ItemListControllerTabBarItem(title: title, image: icon, selectedImage: icon))
        return (state, (ItemListNodeState(presentationData: presentation, entries: [header] + posts, style: .blocks), open))
    }
    let controller = ItemListController(context: context, state: signal)
    controller.tabBarItem.title = context.sharedContext.currentPresentationData.with { $0 }.strings.News_Title
    controller.tabBarItem.image = icon
    controller.tabBarItem.selectedImage = icon
    navigation = { [weak controller] in controller?.navigationController as? NavigationController }
    return controller
}
