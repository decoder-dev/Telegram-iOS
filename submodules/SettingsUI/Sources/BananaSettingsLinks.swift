import Foundation
import UIKit
import Display
import ItemListUI
import AccountContext
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences

// Persist only stable row IDs. Resolve their current screen and localized title on demand.
enum BananaFavoriteSettings {
    private static func key(_ context: AccountContext) -> String {
        return "BananaGram.favoriteSettings.\(context.account.id.int64)"
    }

    static func ids(_ context: AccountContext) -> [Int32] {
        return (UserDefaults.standard.array(forKey: key(context)) as? [NSNumber] ?? []).map { $0.int32Value }
    }

    static func set(_ id: Int32, favorite: Bool, context: AccountContext) {
        var values = ids(context).filter { $0 != id }
        if favorite { values.insert(id, at: 0) }
        UserDefaults.standard.set(values.map { NSNumber(value: $0) }, forKey: key(context))
    }
}

struct BananaSettingsItemTag: ItemListItemTag {
    let id: Int32
    func isEqual(to other: ItemListItemTag) -> Bool {
        return (other as? BananaSettingsItemTag)?.id == self.id
    }
}

// Stable paths are independent of translated labels and never change preferences.
func bananaSettingsLinkTarget(_ path: String) -> (ForkExtrasControllerFocus, Int32?)? {
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2 || parts.count == 3, parts[0] == "bananagram" else { return nil }
    let focus: ForkExtrasControllerFocus
    switch parts[1] {
    case "general": focus = .top
    case "saving": focus = .ninja
    case "ghost": focus = .ghost
    case "privacy": focus = .privacy
    case "island": focus = .appearance
    // Pages from before the Extras regrouping; the controller routes an item id to the page that owns it now.
    case "appearance", "chatlist": focus = .chatList
    case "tab-search": focus = .tabSearch
    case "tabbar": focus = .tabBar
    case "chats", "messages": focus = .messages
    case "sending": focus = .messageSending
    case "actions": focus = .messageActions
    case "messages-more": focus = .messagesMore
    case "profile-more": focus = .profileMore
    case "voice": focus = .voiceAndRound
    case "media": focus = .media
    case "profile": focus = .profile
    case "network": focus = .network
    default: return nil
    }
    if parts.count == 3 {
        guard !parts[2].isEmpty, parts[2].allSatisfy({ $0.isASCII && $0.isNumber }), let id = Int32(parts[2]) else { return nil }
        return (focus, id)
    }
    return (focus, nil)
}

func bananaSettingsPage(_ focus: ForkExtrasControllerFocus) -> String {
    switch focus.resolvedCategory {
    case .top: return "general"
    case .ninja: return "saving"
    case .ghost: return "ghost"
    case .privacy: return "privacy"
    case .appearance: return "island"
    case .chatList: return "chatlist"
    case .tabSearch: return "tab-search"
    case .tabBar: return "tabbar"
    case .messages: return "messages"
    case .messageSending: return "sending"
    case .messageActions: return "actions"
    case .messagesMore: return "messages-more"
    case .profileMore: return "profile-more"
    case .voiceAndRound: return "voice"
    case .media: return "media"
    case .profile: return "profile"
    case .network: return "network"
    case .messageSaving, .messageFilters: return "saving"
    }
}

final class BananaSettingsLinkGesture: NSObject, UIGestureRecognizerDelegate {
    private weak var controller: ItemListController?
    private let context: AccountContext
    private let page: String
    private var didHighlight = false

    init(controller: ItemListController, context: AccountContext, focus: ForkExtrasControllerFocus) {
        self.controller = controller
        self.context = context
        self.page = bananaSettingsPage(focus)
        super.init()
        let gesture = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        gesture.delegate = self
        controller.displayNode.view.addGestureRecognizer(gesture)
    }

    func highlight(id: Int32?) {
        guard !didHighlight, let id, let controller else { return }
        controller.forEachItemNode { node in
            if let item = node as? ItemListItemNode, let tag = item.tag as? BananaSettingsItemTag, tag.id == id {
                self.didHighlight = true
                item.displayHighlight()
            }
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view {
            if current is UIControl || current is UITextField || current is UITextView { return false }
            if current === controller?.displayNode.view { break }
            view = current.superview
        }
        guard let controller else { return false }
        var found = false
        controller.forEachItemNode { node in
            if (node as? ItemListItemNode)?.tag is BananaSettingsItemTag,
               let touchedView = touch.view, touchedView === node.view || touchedView.isDescendant(of: node.view) {
                found = true
            }
        }
        return found
    }

    @objc private func pressed(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let controller else { return }
        var target: Int32?
        controller.forEachItemNode { node in
            if let tag = (node as? ItemListItemNode)?.tag as? BananaSettingsItemTag,
               node.view.bounds.contains(gesture.location(in: node.view)) { target = tag.id }
        }
        guard let target else { return }
        let data = context.sharedContext.currentPresentationData.with { $0 }
        let url = "tg://settings/bananagram/\(page)/\(target)"
        let sheet = ActionSheetController(presentationData: data)
        var actions: [ActionSheetItem] = [ActionSheetTextItem(title: url)]
        if forkExtrasSearchableRows(visibility: ForkExtrasSearchVisibility(settings: context.sharedContext.immediateForkExtrasSettings), isPad: UIDevice.current.userInterfaceIdiom == .pad).contains(where: { $0.id == target && bananaSettingsPage($0.focus) == self.page }) {
            let favorite = BananaFavoriteSettings.ids(context).contains(target)
            let russian = ForkPresentationLanguage.prefersRussianStrings
            let title = favorite ? (russian ? "Убрать из избранного" : "Remove from Favorites") : (russian ? "Добавить в избранное" : "Add to Favorites")
            actions.append(ActionSheetButtonItem(title: title, action: { [weak sheet, weak self] in
                sheet?.dismissAnimated()
                guard let self else { return }
                BananaFavoriteSettings.set(target, favorite: !favorite, context: self.context)
            }))
        }
        actions.append(ActionSheetButtonItem(title: data.strings.Conversation_LinkDialogCopy, action: { [weak sheet] in
                UIPasteboard.general.string = url
                sheet?.dismissAnimated()
            }))
        sheet.setItemGroups([
            ActionSheetItemGroup(items: actions),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, action: { [weak sheet] in sheet?.dismissAnimated() })])
        ])
        controller.present(sheet, in: .window(.root))
    }
}
