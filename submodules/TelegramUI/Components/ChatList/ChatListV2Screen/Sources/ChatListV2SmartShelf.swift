import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import TelegramPresentationData
import AccountContext
import ComponentFlow

/// A visible, account-scoped projection of the All Chats page's existing local
/// window. It does not own a chat-list/history subscription or a polling timer.
final class ChatListV2SmartShelfState {
    private let context: AccountContext
    private weak var page: ChatListV2PageData?
    private let activeDisposable = MetaDisposable()
    private let bookmarksSettingDisposable = MetaDisposable()
    private let protectionDisposable = MetaDisposable()
    private let privacyPresentationDisposable = MetaDisposable()
    private var requiredProtectionRevision: String?
    private var isPrivacyPresentationReady: Bool {
        return self.requiredProtectionRevision == nil || self.page?.current?.protectionPresentationRevision == self.requiredProtectionRevision
    }
    private var bookmarkObserver: NSObjectProtocol?
    private var importantObserver: NSObjectProtocol?
    private var showsImportant = false
    private var visible = false
    private var presentationEligible = false
    private var foregroundUnlocked = false
    private var active = false
    private var bookmarksEnabled = false
    private var chats: [BananaSmartShelfChat] = []
    private var laterIds: [EnginePeer.Id] = []
    private var subscribedIds = Set<EnginePeer.Id>()
    private var subscribedLaterIds = Set<EnginePeer.Id>()
    private var checkedProtection: Set<Int64>?
    private var checkedLaterIds = Set<Int64>()
    private var generation = 0
    private(set) var destinations: [BananaSmartShelfDestination] = []
    var onChange: (() -> Void)?

    init(context: AccountContext) {
        self.context = context
    }

    deinit {
        self.activeDisposable.dispose()
        self.bookmarksSettingDisposable.dispose()
        self.protectionDisposable.dispose()
        self.privacyPresentationDisposable.dispose()
        if let bookmarkObserver = self.bookmarkObserver {
            NotificationCenter.default.removeObserver(bookmarkObserver)
        }
        if let importantObserver = self.importantObserver {
            NotificationCenter.default.removeObserver(importantObserver)
        }
    }

    func start(page: ChatListV2PageData, eligible: Bool) {
        guard !self.visible else { return }
        self.visible = true
        self.presentationEligible = eligible
        self.page = page
        self.privacyPresentationDisposable.set(ArchiveProtectionPresentationFence.requiredRevision(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId).startStrict(next: { [weak self] revision in
            guard let self, self.requiredProtectionRevision != revision else { return }
            self.requiredProtectionRevision = revision
            self.generation += 1
            self.protectionDisposable.set(nil)
            self.checkedProtection = nil
            self.checkedLaterIds = []
            self.subscribedIds = []
            self.subscribedLaterIds = []
            self.chats = []
            self.setDestinations([])
            if self.isPrivacyPresentationReady, let source = self.page?.current?.smartShelfSource {
                self.update(source: source)
            }
        }))
        self.activeDisposable.set((combineLatest(
            self.context.sharedContext.applicationBindings.applicationIsActive,
            self.context.sharedContext.appLockContext.isPasscodeLocked
        )
        |> map { active, locked in active && !locked }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] active in
            guard let self else { return }
            self.foregroundUnlocked = active
            self.setActive(active)
        }))
    }

    /// Called by the header layout for folder/search/edit changes. The actual
    /// subscription starts/stops on the next main turn, never reentrantly inside
    /// ComponentFlow's layout pass. The header's current visibility guard is
    /// applied immediately, independently of this resource lifecycle.
    func setPresentationEligible(_ eligible: Bool) {
        guard self.presentationEligible != eligible else { return }
        self.presentationEligible = eligible
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.setActive(self.foregroundUnlocked)
        }
    }

    func stop() {
        self.visible = false
        self.foregroundUnlocked = false
        self.activeDisposable.set(nil)
        self.privacyPresentationDisposable.set(nil)
        self.setActive(false)
        self.requiredProtectionRevision = nil
        self.page = nil
    }

    private func setActive(_ requested: Bool) {
        let active = requested && self.visible && self.presentationEligible
        guard active != self.active else { return }
        self.active = active
        if active {
            // Read once before projecting the current source. Preference changes reproject the
            // same cached, protection-checked metadata; no chat scan/subscription is restarted.
            self.showsImportant = BananaSmartShelfImportant.isEnabled(accountId: self.context.account.id.int64)
            self.importantObserver = NotificationCenter.default.addObserver(forName: BananaSmartShelfImportant.didChangeNotification, object: nil, queue: .main) { [weak self] notification in
                guard let self, self.active,
                      let account = notification.object as? NSNumber,
                      account.int64Value == self.context.account.id.int64 else { return }
                let enabled = BananaSmartShelfImportant.isEnabled(accountId: account.int64Value)
                guard self.showsImportant != enabled else { return }
                self.showsImportant = enabled
                self.updateDestinations()
            }
            self.page?.onSmartShelfSourceUpdated = { [weak self] source in
                self?.update(source: source)
            }
            if let source = self.page?.current?.smartShelfSource {
                self.update(source: source)
            }
            // Existing preference stream, scoped to this visible controller.
            self.bookmarksSettingDisposable.set((forkExtrasSettings(accountManager: self.context.sharedContext.accountManager)
            |> map { $0.messageBookmarks }
            |> distinctUntilChanged
            |> deliverOnMainQueue).startStrict(next: { [weak self] enabled in
                guard let self, self.active else { return }
                self.bookmarksEnabled = enabled
                self.updateBookmarks()
            }))
            self.bookmarkObserver = NotificationCenter.default.addObserver(forName: ForkMessageBookmarks.didChangeNotification, object: nil, queue: .main) { [weak self] notification in
                guard let self, self.active,
                      let account = notification.object as? NSNumber,
                      account.int64Value == self.context.account.peerId.toInt64() else { return }
                self.updateBookmarks()
            }
        } else {
            self.page?.onSmartShelfSourceUpdated = nil
            self.bookmarksSettingDisposable.set(nil)
            self.protectionDisposable.set(nil)
            if let bookmarkObserver = self.bookmarkObserver {
                NotificationCenter.default.removeObserver(bookmarkObserver)
                self.bookmarkObserver = nil
            }
            if let importantObserver = self.importantObserver {
                NotificationCenter.default.removeObserver(importantObserver)
                self.importantObserver = nil
            }
            self.showsImportant = false
            self.generation += 1
            self.chats = []
            self.laterIds = []
            self.bookmarksEnabled = false
            self.subscribedIds = []
            self.subscribedLaterIds = []
            self.checkedProtection = nil
            self.checkedLaterIds = []
            self.setDestinations([])
        }
    }

    private func update(source: EngineChatList) {
        guard self.active, self.isPrivacyPresentationReady else { return }
        // The page publishes only its ready recent edge, not each relocated
        // window while scrolling. Match the Focus Queue's same bounded metadata.
        var seen = Set<EnginePeer.Id>()
        var chats: [BananaSmartShelfChat] = []
        for item in source.items.prefix(BananaFocusFilter.maxSourceChats) {
            guard let peer = item.renderedPeer.peer, bananaFocusPeerIsEligible(peer),
                  seen.insert(peer.id).inserted else { continue }
            chats.append(BananaSmartShelfChat(peerId: peer.id.toInt64(), metadata: BananaFocusMetadata(
                unread: item.readCounters?.isUnread ?? false,
                mentions: item.hasUnseenMentions,
                draft: item.draft != nil || item.mediaDraftContentType != nil,
                muted: item.isMuted,
                protected: false
            )))
        }
        guard self.chats != chats else { return }
        self.chats = chats
        self.refreshProtection()
    }

    private func updateBookmarks() {
        guard self.active else { return }
        let ids = self.bookmarksEnabled ? ForkMessageBookmarks.recentLaterPeerIds(accountPeerId: self.context.account.peerId) : []
        guard ids != self.laterIds else { return }
        self.laterIds = ids
        self.refreshProtection()
    }

    private func refreshProtection() {
        guard self.active, self.isPrivacyPresentationReady else { return }
        // Include all loaded candidates (not just currently unread ones), so
        // an ordinary read/draft change reuses the same protection subscription.
        // Bookmarks are a second bounded set of explicit known peer IDs.
        let later = Set(self.laterIds)
        let ids = Set(self.chats.map { EnginePeer.Id($0.peerId) }).union(later)
        if ids == self.subscribedIds && later == self.subscribedLaterIds {
            self.updateDestinations()
            return
        }
        self.subscribedIds = ids
        self.subscribedLaterIds = later
        self.generation += 1
        let generation = self.generation
        // Fail closed until the exact current account/candidate set is checked.
        self.checkedProtection = nil
        self.checkedLaterIds = []
        self.updateDestinations()
        guard !ids.isEmpty else {
            self.protectionDisposable.set(nil)
            return
        }
        self.protectionDisposable.set((bananaFocusRestrictedPeerIds(engine: self.context.engine, candidates: ids, verifyPeerIds: later)
        |> deliverOnMainQueue).startStrict(next: { [weak self] restricted in
            guard let self, self.active, self.generation == generation else { return }
            self.checkedProtection = Set(restricted.map { $0.toInt64() })
            self.checkedLaterIds = Set(later.subtracting(restricted).map { $0.toInt64() })
            self.updateDestinations()
        }))
    }

    private func updateDestinations() {
        guard self.isPrivacyPresentationReady else { self.setDestinations([]); return }
        let accountId = self.context.account.id.int64
        let input = BananaSmartShelfInput(accountId: accountId, chats: self.chats, laterPeerIds: self.laterIds.map { $0.toInt64() })
        self.setDestinations(input.destinations(accountId: accountId, protectedPeerIds: self.checkedProtection, eligibleLaterPeerIds: self.checkedLaterIds, showsImportant: self.showsImportant))
    }

    private func setDestinations(_ destinations: [BananaSmartShelfDestination]) {
        guard self.destinations != destinations else { return }
        self.destinations = destinations
        self.onChange?()
    }
}

/// Plain, compact content strip. It shares the existing header panel's layout;
/// there is no extra tab, glass effect, separate scrolling area or overlay.
final class ChatListV2SmartShelfComponent: Component {
    typealias EnvironmentType = Empty
    let destinations: [BananaSmartShelfDestination]
    let theme: PresentationTheme
    let russian: Bool
    let baseFontSize: CGFloat
    let action: (BananaSmartShelfDestination) -> Void

    init(destinations: [BananaSmartShelfDestination], theme: PresentationTheme, russian: Bool, baseFontSize: CGFloat, action: @escaping (BananaSmartShelfDestination) -> Void) {
        self.destinations = destinations
        self.theme = theme
        self.russian = russian
        self.baseFontSize = baseFontSize
        self.action = action
    }

    static func ==(lhs: ChatListV2SmartShelfComponent, rhs: ChatListV2SmartShelfComponent) -> Bool {
        return lhs.destinations == rhs.destinations && lhs.theme === rhs.theme && lhs.russian == rhs.russian && lhs.baseFontSize == rhs.baseFontSize
    }

    final class View: UIView {
        private var component: ChatListV2SmartShelfComponent?
        private weak var state: EmptyComponentState?
        private var buttons: [BananaSmartShelfDestination: UIButton] = [:]

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.isAccessibilityElement = false
            NotificationCenter.default.addObserver(self, selector: #selector(self.contentSizeChanged(_:)), name: UIContentSizeCategory.didChangeNotification, object: nil)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func contentSizeChanged(_ notification: Notification) {
            self.state?.updated(transition: .immediate, isLocal: true)
        }

        private func title(_ destination: BananaSmartShelfDestination, russian: Bool) -> String {
            switch destination {
            case .replyLater: return russian ? "Ответить позже" : "Reply Later"
            case .drafts: return russian ? "Черновики" : "Drafts"
            case .important: return russian ? "Важное" : "Important"
            }
        }

        func update(component: ChatListV2SmartShelfComponent, availableSize: CGSize, state: EmptyComponentState, transition: ComponentTransition) -> CGSize {
            self.component = component
            self.state = state
            let background = component.theme.chatList.backgroundColor.withAlphaComponent(1.0)
            self.backgroundColor = background
            // Leave headroom for the navigation shadow over the shelf and 8-bit rendering.
            let foreground = component.theme.list.itemAccentColor.readableThemeColor(on: background, minimumRatio: 4.7)
            let font = UIFont.systemFont(ofSize: CGFloat(BananaSmartShelfLayout.fontPointSize(appResolvedSize: Double(component.baseFontSize), preferredSubheadlineSize: Double(UIFont.preferredFont(forTextStyle: .subheadline).pointSize))), weight: .semibold)
            let width = availableSize.width
            let count = component.destinations.count
            guard count > 0 else {
                // Also remove stale accessibility targets if the same view instance is updated
                // to empty before the header removes its zero-height panel.
                for button in self.buttons.values { button.removeFromSuperview() }
                self.buttons.removeAll()
                self.accessibilityElements = []
                return CGSize(width: width, height: 0.0)
            }
            let equalWidth = width / CGFloat(count)
            let titles = component.destinations.map { self.title($0, russian: component.russian) }
            let horizontal = BananaSmartShelfLayout.fitsInline(width: Double(width), titleWidths: titles.map { title in
                Double((title as NSString).size(withAttributes: [.font: font]).width)
            })
            var y: CGFloat = 0.0
            var height: CGFloat = 0.0
            var ordered: [UIButton] = []
            for (index, destination) in component.destinations.enumerated() {
                let button: UIButton
                if let current = self.buttons[destination] {
                    button = current
                } else {
                    button = UIButton(type: .system)
                    button.titleLabel?.numberOfLines = 0
                    button.titleLabel?.textAlignment = .center
                    button.titleLabel?.lineBreakMode = .byWordWrapping
                    button.accessibilityIdentifier = "banana.shelf." + destination.rawValue
                    button.addTarget(self, action: #selector(self.tapped(_:)), for: .touchUpInside)
                    self.buttons[destination] = button
                    self.addSubview(button)
                }
                let title = titles[index]
                button.setTitle(title, for: .normal)
                button.setTitleColor(foreground, for: .normal)
                button.titleLabel?.font = font
                button.accessibilityLabel = title
                button.accessibilityTraits = .button
                let cellWidth = horizontal ? equalWidth : width
                button.titleLabel?.preferredMaxLayoutWidth = max(1.0, cellWidth - 20.0)
                let textHeight = (title as NSString).boundingRect(with: CGSize(width: max(1.0, cellWidth - 20.0), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil).height
                let cellHeight = max(44.0, ceil(textHeight) + 14.0)
                let column = self.effectiveUserInterfaceLayoutDirection == .rightToLeft ? count - index - 1 : index
                let x = horizontal ? CGFloat(column) * equalWidth : 0.0
                transition.setFrame(view: button, frame: CGRect(x: x, y: y, width: cellWidth, height: cellHeight))
                if horizontal {
                    height = max(height, cellHeight)
                } else {
                    y += cellHeight
                    height = y
                }
                ordered.append(button)
            }
            for destination in Array(self.buttons.keys) where !component.destinations.contains(destination) {
                self.buttons.removeValue(forKey: destination)?.removeFromSuperview()
            }
            self.accessibilityElements = ordered
            return CGSize(width: width, height: height)
        }

        @objc private func tapped(_ sender: UIButton) {
            guard let destination = self.buttons.first(where: { $0.value === sender })?.key else { return }
            self.component?.action(destination)
        }
    }

    func makeView() -> View {
        return View(frame: .zero)
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, transition: transition)
    }
}
