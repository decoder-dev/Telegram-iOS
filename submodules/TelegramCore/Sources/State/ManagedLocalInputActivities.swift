import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit


public struct PeerActivitySpace: Hashable {
    public enum Category: Equatable, Hashable {
        case global
        case thread(Int64)
        case voiceChat
    }
    
    public var peerId: PeerId
    public var category: Category
    
    public init(peerId: PeerId, category: Category) {
        self.peerId = peerId
        self.category = category
    }
}

struct PeerInputActivityRecord: Equatable {
    let activity: PeerInputActivity
    let updateId: Int32
}

/// AyuGram AyuForward — pushed down from SharedAccountContext (TelegramCore has no ForkExtrasSettings).
/// When enabled, copy-protected / locally-deleted messages are re-uploaded as new content (no author)
/// instead of `messages.forwardMessages` (which the server rejects for noforwards).
public enum ForkAyuForwardSettings {
    private static let value = Atomic<Bool>(value: true)
    public static var enabled: Bool {
        get { return value.with { $0 } }
        set { let _ = value.swap(newValue) }
    }
}

/// AyuGram Desktop "No Copy & Download Restrictions": allow saving stories / protected media
/// without Telegram Premium and despite `noforwards` / isForwardingDisabled.
public enum ForkBypassDownloadRestrictionsSettings {
    private static let value = Atomic<Bool>(value: false)
    public static var enabled: Bool {
        get { return value.with { $0 } }
        set { let _ = value.swap(newValue) }
    }
}

/// "Show 18+ Content" done on the client. The stock switch needs the server to allow it
/// (`canAdjustSensitiveContent`) and, in some countries, a face-scan age check; neither is available to this build,
/// so the switch did nothing. With this on, media and chats marked `sensitive` are shown without the blur or the age
/// prompt, and chats Telegram hides only from App Store clients for the `porn` reason open as they do on desktop.
public enum ForkSensitiveContentSettings {
    private static let value = Atomic<Bool>(value: false)
    /// Emits on change so content settings already handed out (`currentContentSettings`) update live.
    public static let enabledPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    public static var enabled: Bool {
        get { return value.with { $0 } }
        set {
            let _ = value.swap(newValue)
            enabledPromise.set(newValue)
        }
    }
    /// Restriction reasons the setting lifts.
    public static let liftedReasons: Set<String> = ["sensitive", "porn"]
}

/// AyuGram Local Telegram Premium: unlock client-side Premium-gated UX (stealth mode, HD stories,
/// sticker/emoji picker cosmetics, etc.) without touching the account's real, server-issued
/// Premium status. Never use this to alter anything the server itself enforces or verifies.
public enum ForkLocalPremiumSettings {
    private static let value = Atomic<Bool>(value: false)
    public static var enabled: Bool {
        get { return value.with { $0 } }
        set { let _ = value.swap(newValue) }
    }
}

/// Client-only Premium check for UI gates: true when the account actually has Premium, or the
/// user opted into AyuGram's Local Telegram Premium. Use only at UI decision points that merely
/// show/hide a lock — never for anything the server verifies (sends, quotas, badges to others).
public func forkEffectiveIsPremium(accountIsPremium: Bool) -> Bool {
    return accountIsPremium || ForkLocalPremiumSettings.enabled
}

/// AyuGram: allow screenshots in secret chats / secret media and suppress peer notify.
public enum ForkSecretScreenshotSettings {
    private static let value = Atomic<Bool>(value: false)
    public static var allow: Bool {
        get { return value.with { $0 } }
        set { let _ = value.swap(newValue) }
    }
}

/// Donutgram "allowProtectedScreenshots": screenshots and screen recording in chats and media that the sender
/// protected from copying (`noforwards`). Secret chats stay with `ForkSecretScreenshotSettings`.
public enum ForkProtectedScreenshotSettings {
    private static let value = Atomic<Bool>(value: false)
    public static var allow: Bool {
        get { return value.with { $0 } }
        set { let _ = value.swap(newValue) }
    }
}

/// AyuGram: expire-now button on TTL / secret media viewer.
public enum ForkExpireTtlSettings {
    private static let value = Atomic<Bool>(value: true)
    public static var enabled: Bool {
        get { return value.with { $0 } }
        set { let _ = value.swap(newValue) }
    }
}

/// Fork (Ghostgram) "Keep Self-Destructing Media": view-once and short-timer media (`containsSecretMedia`) in cloud
/// chats is not consumed when it is opened or played: no "opened" flag, no countdown, no deletion and nothing sent to
/// the sender. It is drawn without the blur. The sender learns of it only through "Mark as Opened"
/// (`TelegramEngine.Messages.reportSelfDestructingMediaOpened`). Secret chats are left as they are.
public enum ForkKeepSelfDestructingMediaSettings {
    private static let value = Atomic<Bool>(value: false)
    public static var enabled: Bool {
        get { return value.with { $0 } }
        set { let _ = value.swap(newValue) }
    }

    /// Whether opening `message` must leave it unconsumed.
    public static func keeps(_ message: Message) -> Bool {
        guard self.enabled else {
            return false
        }
        guard message.flags.contains(.Incoming), message.id.namespace == Namespaces.Message.Cloud, message.id.peerId.namespace != Namespaces.Peer.SecretChat else {
            return false
        }
        return message.containsSecretMedia
    }
}

/// Fork (Ghostgram) "Bypass Content Restrictions": platform restrictions of chats, bots and messages
/// ("unavailable on your device") are ignored for every reason, not only the ones `ForkSensitiveContentSettings` lifts.
public enum ForkContentRestrictionsBypassSettings {
    private static let value = Atomic<Bool>(value: false)
    public static var enabled: Bool {
        get { return value.with { $0 } }
        set { let _ = value.swap(newValue) }
    }
}

/// AyuGram: keep banned/kicked chats in the chat list instead of dropping them.
public enum ForkKeepBannedChatsSettings {
    private static let defaults = UserDefaults(suiteName: "group.ph.teleg.Telegrapf") ?? .standard
    private static let key = "ForkKeepBannedChatsSettings.enabled.v1"
    public static var enabled: Bool {
        get { return (defaults.object(forKey: key) as? Bool) ?? true }
        set { defaults.set(newValue, forKey: key) }
    }
}

/// AyuGram Ghost Schedule Messages — delay-send when full Ghost Mode is active.
public enum ForkGhostScheduleSettings {
    /// Mirrored to UserDefaults like the other Ghost flags: the real setting arrives through an asynchronous read, and
    /// until then messages sent right after a cold launch would go out immediately instead of being delayed.
    private static let persistedKey = "ForkGhostScheduleSettings.enabled.v1"
    private static let value = Atomic<Bool>(value: UserDefaults.standard.bool(forKey: persistedKey))
    public static var enabled: Bool {
        get { return value.with { $0 } }
        set {
            let previous = value.swap(newValue)
            if previous != newValue {
                UserDefaults.standard.set(newValue, forKey: persistedKey)
            }
        }
    }
}

/// Bool flags read on scroll / bubble-layout paths. Atomic so Postbox/UI queues never race.
public enum ForkExtrasHotFlags {
    public struct State: Equatable {
        public var parallelDownloads: Bool = false
        public var hideAIButton: Bool = false
        public var hideRichTextEditor: Bool = false
        /// Hide sponsored / recommended ads (AyuGram disableAds). Default on.
        public var hideAds: Bool = true
        public var hideBlockedMessages: Bool = false
        public var hideReactionsBar: Bool = false
        /// Fork: "Use recent emoji in reactions" (Customization). Read where the reaction picker's
        /// item groups are assembled; off means the picker never pulls the recent-reactions list.
        public var useRecentEmojiInReactions: Bool = true
        public var compactChatList: Bool = false
        public var compactMessagePreview: Bool = false
        public var compactFolderNames: Bool = false
        public var hideFolderUnreadCount: Bool = false
        public var hidePrivateChatActivities: Bool = false
        public var hideAllChats: Bool = false
        public var rememberLastFolder: Bool = false
        public var hideTabBar: Bool = false
        public var showMessageSeconds: Bool = false
        public var wideChannelPosts: Bool = false
        public var stickerSizePercent: Int32 = 100
        public var doubleTapToEdit: Bool = false
        /// Regram port: 0 off, 1 react, 2 reply, 3 repeat, 4 translate, 6 edit.
        public var doubleTapAction: Int32 = 0
        public var showMessageId: Bool = false
        public var autoRevealSpoilers: Bool = false
        public var repeatMessageMenu: Bool = false
        /// Fork: send GIFs as silent looping videos where GIFs are banned (Donutgram c7bb578).
        public var sendBannedGifsAsVideo: Bool = false
        public var quickTranslateButton: Bool = false
        public var saveToCloudMenu: Bool = true
        public var selectFromAuthor: Bool = true
        public var downloadSpeedBoost: Bool = false
        public var outgoingPhotoQuality: Int32 = 0
        public var streamerMode: Bool = false
        public var hideStickerStatus: Bool = false
        public var pollResultsBeforeVoting: Bool = false
        public var downloadTikTok: Bool = false
        public var downloadYouTubeShorts: Bool = false
        public var signDownloadedMedia: Bool = false

        public init(
            hideAds: Bool = true,
            hideBlockedMessages: Bool = false,
            hideReactionsBar: Bool = false,
            useRecentEmojiInReactions: Bool = true,
            compactChatList: Bool = false,
            compactMessagePreview: Bool = false,
            compactFolderNames: Bool = false,
            hideFolderUnreadCount: Bool = false,
            hidePrivateChatActivities: Bool = false,
            hideAllChats: Bool = false,
            rememberLastFolder: Bool = false,
            hideTabBar: Bool = false,
            showMessageSeconds: Bool = false,
            wideChannelPosts: Bool = false,
            stickerSizePercent: Int32 = 100,
            doubleTapToEdit: Bool = false,
            doubleTapAction: Int32 = 0,
            showMessageId: Bool = false,
            autoRevealSpoilers: Bool = false,
            repeatMessageMenu: Bool = false,
            sendBannedGifsAsVideo: Bool = false,
            quickTranslateButton: Bool = false,
            saveToCloudMenu: Bool = true,
            selectFromAuthor: Bool = true,
            downloadSpeedBoost: Bool = false,
            outgoingPhotoQuality: Int32 = 0,
            streamerMode: Bool = false,
            hideStickerStatus: Bool = false,
            pollResultsBeforeVoting: Bool = false,
            downloadTikTok: Bool = false,
            downloadYouTubeShorts: Bool = false,
            signDownloadedMedia: Bool = false
        ) {
            self.hideAds = hideAds
            self.hideBlockedMessages = hideBlockedMessages
            self.hideReactionsBar = hideReactionsBar
            self.useRecentEmojiInReactions = useRecentEmojiInReactions
            self.compactChatList = compactChatList
            self.compactMessagePreview = compactMessagePreview
            self.compactFolderNames = compactFolderNames
            self.hideFolderUnreadCount = hideFolderUnreadCount
            self.hidePrivateChatActivities = hidePrivateChatActivities
            self.hideAllChats = hideAllChats
            self.rememberLastFolder = rememberLastFolder
            self.hideTabBar = hideTabBar
            self.showMessageSeconds = showMessageSeconds
            self.wideChannelPosts = wideChannelPosts
            self.stickerSizePercent = stickerSizePercent
            self.doubleTapToEdit = doubleTapToEdit
            self.doubleTapAction = doubleTapAction
            self.showMessageId = showMessageId
            self.autoRevealSpoilers = autoRevealSpoilers
            self.repeatMessageMenu = repeatMessageMenu
            self.sendBannedGifsAsVideo = sendBannedGifsAsVideo
            self.quickTranslateButton = quickTranslateButton
            self.saveToCloudMenu = saveToCloudMenu
            self.selectFromAuthor = selectFromAuthor
            self.downloadSpeedBoost = downloadSpeedBoost
            self.outgoingPhotoQuality = outgoingPhotoQuality
            self.streamerMode = streamerMode
            self.hideStickerStatus = hideStickerStatus
            self.pollResultsBeforeVoting = pollResultsBeforeVoting
            self.downloadTikTok = downloadTikTok
            self.downloadYouTubeShorts = downloadYouTubeShorts
            self.signDownloadedMedia = signDownloadedMedia
        }
    }

    private static let state = Atomic<State>(value: State())

    public static var current: State {
        return state.with { $0 }
    }

    /// Posted when a setting that changes the size of chat list rows changes, so open lists rebuild their rows.
    public static let compactLayoutDidChangeNotification = Notification.Name("ForkExtrasHotFlags.compactLayoutDidChange")

    /// Posted when "Hide the All Chats tab" changes.
    public static let hideAllChatsDidChangeNotification = Notification.Name("ForkExtrasHotFlags.hideAllChatsDidChange")
    public static let didChangeNotification = Notification.Name("ForkExtrasHotFlags.didChange")

    public static var changes: Signal<State, NoError> {
        return Signal { subscriber in
            let observer = NotificationCenter.default.addObserver(forName: didChangeNotification, object: nil, queue: nil) { _ in
                subscriber.putNext(current)
            }
            subscriber.putNext(current)
            return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
        }
        |> distinctUntilChanged
    }

    public static func update(_ next: State) {
        let previous = state.swap(next)
        if previous != next {
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
        if previous.compactChatList != next.compactChatList || previous.compactMessagePreview != next.compactMessagePreview || previous.compactFolderNames != next.compactFolderNames || previous.hideFolderUnreadCount != next.hideFolderUnreadCount {
            NotificationCenter.default.post(name: compactLayoutDidChangeNotification, object: nil)
        }
        if previous.hideAllChats != next.hideAllChats {
            NotificationCenter.default.post(name: hideAllChatsDidChangeNotification, object: nil)
        }
    }

    /// The current value of "Hide the All Chats tab", re-emitted when it changes.
    public static var hideAllChatsSignal: Signal<Bool, NoError> {
        let signal: Signal<Bool, NoError> = Signal { subscriber in
            subscriber.putNext(ForkExtrasHotFlags.hideAllChats)
            let observer = NotificationCenter.default.addObserver(forName: hideAllChatsDidChangeNotification, object: nil, queue: nil, using: { _ in
                subscriber.putNext(ForkExtrasHotFlags.hideAllChats)
            })
            return ActionDisposable {
                NotificationCenter.default.removeObserver(observer)
            }
        }
        return signal |> distinctUntilChanged
    }

    public static var hideAds: Bool {
        get { return state.with { $0.hideAds } }
        set { let _ = state.modify { var s = $0; s.hideAds = newValue; return s } }
    }
    public static var hideBlockedMessages: Bool {
        get { return state.with { $0.hideBlockedMessages } }
        set { let _ = state.modify { var s = $0; s.hideBlockedMessages = newValue; return s } }
    }
    public static var hideReactionsBar: Bool {
        get { return state.with { $0.hideReactionsBar } }
        set { let _ = state.modify { var s = $0; s.hideReactionsBar = newValue; return s } }
    }
    public static var useRecentEmojiInReactions: Bool {
        get { return state.with { $0.useRecentEmojiInReactions } }
        set { let _ = state.modify { var s = $0; s.useRecentEmojiInReactions = newValue; return s } }
    }
    public static var compactChatList: Bool {
        get { return state.with { $0.compactChatList } }
        set { let _ = state.modify { var s = $0; s.compactChatList = newValue; return s } }
    }
    public static var compactFolderNames: Bool {
        get { return state.with { $0.compactFolderNames } }
        set { let _ = state.modify { var s = $0; s.compactFolderNames = newValue; return s } }
    }
    public static var hideFolderUnreadCount: Bool {
        get { return state.with { $0.hideFolderUnreadCount } }
        set { let _ = state.modify { var s = $0; s.hideFolderUnreadCount = newValue; return s } }
    }
    public static var hidePrivateChatActivities: Bool {
        get { return state.with { $0.hidePrivateChatActivities } }
        set { let _ = state.modify { var s = $0; s.hidePrivateChatActivities = newValue; return s } }
    }
    public static var compactMessagePreview: Bool {
        get { return state.with { $0.compactMessagePreview } }
        set { let _ = state.modify { var s = $0; s.compactMessagePreview = newValue; return s } }
    }
    public static var hideAllChats: Bool {
        get { return state.with { $0.hideAllChats } }
        set { let _ = state.modify { var s = $0; s.hideAllChats = newValue; return s } }
    }
    public static var rememberLastFolder: Bool {
        get { return state.with { $0.rememberLastFolder } }
        set { let _ = state.modify { var s = $0; s.rememberLastFolder = newValue; return s } }
    }
    public static var hideTabBar: Bool {
        get { return state.with { $0.hideTabBar } }
        set { let _ = state.modify { var s = $0; s.hideTabBar = newValue; return s } }
    }

    /// HIG: the tab bar is primary navigation. iPad always keeps it.
    public static func hidesTabBar(_ enabled: Bool = ForkExtrasHotFlags.hideTabBar, isPad: Bool) -> Bool {
        return enabled && !isPad
    }
    public static var showMessageSeconds: Bool {
        get { return state.with { $0.showMessageSeconds } }
        set { let _ = state.modify { var s = $0; s.showMessageSeconds = newValue; return s } }
    }
    public static var wideChannelPosts: Bool {
        get { return state.with { $0.wideChannelPosts } }
        set { let _ = state.modify { var s = $0; s.wideChannelPosts = newValue; return s } }
    }
    public static var stickerSizePercent: Int32 {
        get { return state.with { $0.stickerSizePercent } }
        set { let _ = state.modify { var s = $0; s.stickerSizePercent = newValue; return s } }
    }
    public static var doubleTapToEdit: Bool {
        get { return state.with { $0.doubleTapToEdit } }
        set { let _ = state.modify { var s = $0; s.doubleTapToEdit = newValue; return s } }
    }
    public static var doubleTapAction: Int32 {
        get { return state.with { $0.doubleTapAction } }
        set { let _ = state.modify { var s = $0; s.doubleTapAction = newValue; return s } }
    }
    public static var showMessageId: Bool {
        get { return state.with { $0.showMessageId } }
        set { let _ = state.modify { var s = $0; s.showMessageId = newValue; return s } }
    }
    public static var autoRevealSpoilers: Bool {
        get { return state.with { $0.autoRevealSpoilers } }
        set { let _ = state.modify { var s = $0; s.autoRevealSpoilers = newValue; return s } }
    }
    public static var repeatMessageMenu: Bool {
        get { return state.with { $0.repeatMessageMenu } }
        set { let _ = state.modify { var s = $0; s.repeatMessageMenu = newValue; return s } }
    }
    public static var sendBannedGifsAsVideo: Bool {
        get { return state.with { $0.sendBannedGifsAsVideo } }
        set { let _ = state.modify { var s = $0; s.sendBannedGifsAsVideo = newValue; return s } }
    }
    public static var quickTranslateButton: Bool {
        get { return state.with { $0.quickTranslateButton } }
        set { let _ = state.modify { var s = $0; s.quickTranslateButton = newValue; return s } }
    }
    public static var saveToCloudMenu: Bool {
        get { return state.with { $0.saveToCloudMenu } }
        set { let _ = state.modify { var s = $0; s.saveToCloudMenu = newValue; return s } }
    }
    public static var selectFromAuthor: Bool {
        get { return state.with { $0.selectFromAuthor } }
        set { let _ = state.modify { var s = $0; s.selectFromAuthor = newValue; return s } }
    }
    public static var downloadSpeedBoost: Bool {
        get { return state.with { $0.downloadSpeedBoost } }
        set { let _ = state.modify { var s = $0; s.downloadSpeedBoost = newValue; return s } }
    }
    public static var outgoingPhotoQuality: Int32 {
        get { return state.with { $0.outgoingPhotoQuality } }
        set { let _ = state.modify { var s = $0; s.outgoingPhotoQuality = newValue; return s } }
    }
    public static var streamerMode: Bool {
        get { return state.with { $0.streamerMode } }
        set { let _ = state.modify { var s = $0; s.streamerMode = newValue; return s } }
    }
    public static var hideStickerStatus: Bool {
        get { return state.with { $0.hideStickerStatus } }
        set { let _ = state.modify { var s = $0; s.hideStickerStatus = newValue; return s } }
    }
    public static var pollResultsBeforeVoting: Bool {
        get { return state.with { $0.pollResultsBeforeVoting } }
        set { let _ = state.modify { var s = $0; s.pollResultsBeforeVoting = newValue; return s } }
    }
    public static var downloadTikTok: Bool {
        get { return state.with { $0.downloadTikTok } }
        set { let _ = state.modify { var s = $0; s.downloadTikTok = newValue; return s } }
    }
    public static var downloadYouTubeShorts: Bool {
        get { return state.with { $0.downloadYouTubeShorts } }
        set { let _ = state.modify { var s = $0; s.downloadYouTubeShorts = newValue; return s } }
    }
    public static var signDownloadedMedia: Bool {
        get { return state.with { $0.signDownloadedMedia } }
        set { let _ = state.modify { var s = $0; s.signDownloadedMedia = newValue; return s } }
    }
}

/// Account-scoped blocked peers used by AyuGram message filters.
/// A revision lets UI caches invalidate without copying the full set on every row layout.
public enum ForkBlockedPeersFilter {
    private struct Snapshot {
        var peerIds: Set<PeerId>
        var revision: UInt64
    }

    private static let snapshots = Atomic<[PeerId: Snapshot]>(value: [:])
    private static let updatesRevision = Atomic<UInt64>(value: 0)
    private static let updatesPromise = ValuePromise<UInt64>(0, ignoreRepeated: true)

    public static func update(accountPeerId: PeerId, peerIds: Set<PeerId>) {
        var didChange = false
        let _ = snapshots.modify { current in
            var next = current
            if let previous = current[accountPeerId], previous.peerIds == peerIds {
                return current
            }
            didChange = true
            let revision = (current[accountPeerId]?.revision ?? 0) &+ 1
            next[accountPeerId] = Snapshot(peerIds: peerIds, revision: revision)
            return next
        }
        if didChange {
            var revision: UInt64 = 0
            let _ = updatesRevision.modify { current in
                revision = current &+ 1
                return revision
            }
            updatesPromise.set(revision)
        }
    }

    public static var updates: Signal<UInt64, NoError> {
        return updatesPromise.get()
    }

    public static func snapshot(accountPeerId: PeerId) -> (peerIds: Set<PeerId>, revision: UInt64) {
        return snapshots.with { snapshots in
            guard let snapshot = snapshots[accountPeerId] else {
                return ([], 0)
            }
            return (snapshot.peerIds, snapshot.revision)
        }
    }

    public static func contains(accountPeerId: PeerId, peerId: PeerId) -> Bool {
        return snapshots.with { $0[accountPeerId]?.peerIds.contains(peerId) ?? false }
    }

    public static func containsSnapshot(accountPeerId: PeerId, peerId: PeerId) -> (contains: Bool, revision: UInt64) {
        return snapshots.with { snapshots in
            guard let snapshot = snapshots[accountPeerId] else {
                return (false, 0)
            }
            return (snapshot.peerIds.contains(peerId), snapshot.revision)
        }
    }
}

/// Pushed down from SharedAccountContext.swift's ForkExtrasSettings subscription — this module
/// has no visibility into ForkExtrasSettings, same pattern as ManagedAudioSessionImpl.forceBuiltInMic.
/// Mirrors AyuGram's granular Ghost Mode toggles.
public enum ForkGhostModeSettings {
    public static let didChangeNotification = Notification.Name("ForkGhostModeSettings.didChange")
    /// Chats read only on this device went back to the server's read state (Don't Read was turned off, or a chat was
    /// exempted). Posted once that transaction is done; `userInfo["accountPeerId"]` is the account's peer id as Int64.
    public static let ghostLocalReadsRestoredNotification = Notification.Name("ForkGhostModeSettings.ghostLocalReadsRestored")
    public struct State: Equatable {
        public var suppressOutgoingActivity: Bool = false
        public var suppressOnline: Bool = false
        public var suppressMessageReads: Bool = false
        public var suppressStoryViews: Bool = false
            public var goOfflineAutomatically: Bool = false
            /// Prefs push overrides at startup. Default off so Don't Read stays quiet until the user opts in.
            public var readOnInteract: Bool = false
            public var interactOverrideActive: Bool = false
            public var interactOverrideGeneration: Int = 0
            /// The account and chat the open override window belongs to (`PeerId.toInt64()`). Reads are allowed only
            /// there and online only for that account (31 Oct audit, C-7: the window used to allow reads in every chat
            /// of every account for its 1.5 s).
            public var interactOverrideAccountPeerId: Int64? = nil
            public var interactOverridePeerId: Int64? = nil

            public init(
                suppressOutgoingActivity: Bool = false,
                suppressOnline: Bool = false,
                suppressMessageReads: Bool = false,
                suppressStoryViews: Bool = false,
                goOfflineAutomatically: Bool = false,
                readOnInteract: Bool = false,
                interactOverrideActive: Bool = false,
                interactOverrideGeneration: Int = 0
            ) {
            self.suppressOutgoingActivity = suppressOutgoingActivity
            self.suppressOnline = suppressOnline
            self.suppressMessageReads = suppressMessageReads
            self.suppressStoryViews = suppressStoryViews
            self.goOfflineAutomatically = goOfflineAutomatically
            self.readOnInteract = readOnInteract
            self.interactOverrideActive = interactOverrideActive
            self.interactOverrideGeneration = interactOverrideGeneration
        }
    }

    /// Last applied preference flags, readable synchronously at launch. The real settings arrive
    /// through an asynchronous shared-data read, and until then every flag read as off: a cold
    /// launch could report the user online and undo device-only reads before they landed.
    private static let persistedPreferencesKey = "ForkGhostModeSettings.preferences.v1"

    private static func loadPersistedState() -> State {
        guard let values = UserDefaults.standard.dictionary(forKey: persistedPreferencesKey) as? [String: Bool] else {
            return State()
        }
        return State(
            suppressOutgoingActivity: values["typing"] ?? false,
            suppressOnline: values["online"] ?? false,
            suppressMessageReads: values["reads"] ?? false,
            suppressStoryViews: values["stories"] ?? false,
            goOfflineAutomatically: values["autoOffline"] ?? false,
            readOnInteract: values["readOnInteract"] ?? false
        )
    }

    private static let state = Atomic<State>(value: loadPersistedState())

    public static var current: State {
        return state.with { $0 }
    }

    public static func update(_ f: (State) -> State) {
        let _ = state.modify(f)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    /// Replace preference-backed fields in one atomic write (keeps interact-override intact).
    public static func applyPreferences(
        suppressOutgoingActivity: Bool,
        suppressOnline: Bool,
        suppressMessageReads: Bool,
        suppressStoryViews: Bool,
        goOfflineAutomatically: Bool,
        readOnInteract: Bool
    ) {
        update { current in
            var next = current
            next.suppressOutgoingActivity = suppressOutgoingActivity
            next.suppressOnline = suppressOnline
            next.suppressMessageReads = suppressMessageReads
            next.suppressStoryViews = suppressStoryViews
            next.goOfflineAutomatically = goOfflineAutomatically
            next.readOnInteract = readOnInteract
            return next
        }
        UserDefaults.standard.set([
            "typing": suppressOutgoingActivity,
            "online": suppressOnline,
            "reads": suppressMessageReads,
            "stories": suppressStoryViews,
            "autoOffline": goOfflineAutomatically,
            "readOnInteract": readOnInteract
        ], forKey: persistedPreferencesKey)
    }

    /// Don't Send Typing — suppress typing / upload / sticker activity.
    public static var suppressOutgoingActivity: Bool {
        get { return state.with { $0.suppressOutgoingActivity } }
        set { update { var s = $0; s.suppressOutgoingActivity = newValue; return s } }
    }
    /// Don't Send Online — never report online (unless briefly overridden by read-on-interact).
    public static var suppressOnline: Bool {
        get { return state.with { $0.suppressOnline } }
        set { update { var s = $0; s.suppressOnline = newValue; return s } }
    }
    /// Don't Read Messages — suppress read receipts / seen reactions while browsing.
    public static var suppressMessageReads: Bool {
        get { return state.with { $0.suppressMessageReads } }
        set { update { var s = $0; s.suppressMessageReads = newValue; return s } }
    }
    /// Don't Read Stories — suppress story view increments.
    public static var suppressStoryViews: Bool {
        get { return state.with { $0.suppressStoryViews } }
        set { update { var s = $0; s.suppressStoryViews = newValue; return s } }
    }
    /// Go Offline Automatically — after reporting online, immediately flip back to offline.
    public static var goOfflineAutomatically: Bool {
        get { return state.with { $0.goOfflineAutomatically } }
        set { update { var s = $0; s.goOfflineAutomatically = newValue; return s } }
    }
    /// Read on Interact — when set with dont-read, interactions briefly allow reads + online blink.
    public static var readOnInteract: Bool {
        get { return state.with { $0.readOnInteract } }
        set { update { var s = $0; s.readOnInteract = newValue; return s } }
    }
    /// Temporary override window opened by `beginReadOnInteractOverride()`.
    public static var interactOverrideActive: Bool {
        get { return state.with { $0.interactOverrideActive } }
        set { update { var s = $0; s.interactOverrideActive = newValue; return s } }
    }

    /// Duration of the read-on-interact override window (online blink + allowed reads).
    public static let readOnInteractOverrideDuration: TimeInterval = 1.5

    /// Call when the user sends/reacts in a chat and Read on Interact is enabled. The window allows reads in that chat of
    /// that account and online for that account, nothing else.
    public static func beginReadOnInteractOverride(accountPeerId: PeerId, peerId: PeerId, duration: TimeInterval = ForkGhostModeSettings.readOnInteractOverrideDuration) {
        var generation: Int?
        update { current in
            guard current.readOnInteract else {
                return current
            }
            var next = current
            next.interactOverrideActive = true
            next.interactOverrideGeneration += 1
            next.interactOverrideAccountPeerId = accountPeerId.toInt64()
            next.interactOverridePeerId = peerId.toInt64()
            generation = next.interactOverrideGeneration
            return next
        }
        guard let generation else {
            return
        }
        Queue.mainQueue().after(duration) {
            update { current in
                guard current.interactOverrideGeneration == generation else {
                    return current
                }
                var next = current
                next.interactOverrideActive = false
                next.interactOverrideAccountPeerId = nil
                next.interactOverridePeerId = nil
                return next
            }
        }
    }

    /// Exceptions are scoped to the signed-in account and chat. Legacy shared exceptions are
    /// deliberately not granted to every account: users must opt in again for each account.
    private static let exceptionsKey = "ForkGhostModeSettings.exceptionPeers.v2"
    private static let exceptionWriteLock = NSLock()
    private static let exceptionPeers = Atomic<[String: Set<Int64>]>(value: loadExceptionPeers())

    private static func loadExceptionPeers() -> [String: Set<Int64>] {
        let stored = UserDefaults.standard.dictionary(forKey: exceptionsKey) ?? [:]
        var result: [String: Set<Int64>] = [:]
        for (account, peers) in stored {
            if let peers = peers as? [NSNumber] {
                result[account] = Set(peers.map { $0.int64Value })
            }
        }
        return result
    }

    public static func isException(accountPeerId: PeerId, peerId: PeerId) -> Bool {
        return exceptionPeers.with { $0[String(accountPeerId.toInt64())]?.contains(peerId.toInt64()) ?? false }
    }

    public static func exceptionPeerIds(accountPeerId: PeerId) -> [PeerId] {
        return exceptionPeers.with { ($0[String(accountPeerId.toInt64())] ?? []).sorted().map { PeerId($0) } }
    }

    /// The chats of an account where reads go through while Don't Read is on: its exceptions and, while a Read on
    /// Interact window is open for it, that window's chat.
    public static func readPermittedPeerIds(accountPeerId: PeerId) -> [PeerId] {
        var result = exceptionPeerIds(accountPeerId: accountPeerId)
        let current = state.with { $0 }
        if current.interactOverrideActive, current.interactOverrideAccountPeerId == accountPeerId.toInt64(), let peerId = current.interactOverridePeerId, !result.contains(PeerId(peerId)) {
            result.append(PeerId(peerId))
        }
        return result
    }

    /// True while a Read on Interact window is open for this account.
    public static func interactOverrideActive(accountPeerId: PeerId) -> Bool {
        let current = state.with { $0 }
        return current.interactOverrideActive && current.interactOverrideAccountPeerId == accountPeerId.toInt64()
    }

    private static func interactOverrideAllowsReads(accountPeerId: PeerId, peerId: PeerId) -> Bool {
        let current = state.with { $0 }
        return current.interactOverrideActive && current.interactOverrideAccountPeerId == accountPeerId.toInt64() && current.interactOverridePeerId == peerId.toInt64()
    }

    public static func setException(accountPeerId: PeerId, peerId: PeerId, _ value: Bool) {
        exceptionWriteLock.lock()
        let updated = exceptionPeers.modify { current in
            var next = current
            let account = String(accountPeerId.toInt64())
            var peers = next[account] ?? []
            if value {
                peers.insert(peerId.toInt64())
            } else {
                peers.remove(peerId.toInt64())
            }
            next[account] = peers
            return next
        }
        UserDefaults.standard.set(updated.mapValues { $0.sorted().map { NSNumber(value: $0) } }, forKey: exceptionsKey)
        exceptionWriteLock.unlock()
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    public static func shouldSuppressMessageReads(accountPeerId: PeerId, peerId: PeerId) -> Bool {
        return shouldSuppressMessageReads && !isException(accountPeerId: accountPeerId, peerId: peerId) && !interactOverrideAllowsReads(accountPeerId: accountPeerId, peerId: peerId)
    }

    public static func suppressesOutgoingActivity(accountPeerId: PeerId, peerId: PeerId) -> Bool {
        return suppressOutgoingActivity && !isException(accountPeerId: accountPeerId, peerId: peerId)
    }

    /// True when Don't Read is on, for a read not tied to one chat. A Read on Interact window does not lift it: the window
    /// belongs to one chat (`shouldSuppressMessageReads(accountPeerId:peerId:)`).
    public static var shouldSuppressMessageReads: Bool {
        return state.with { $0.suppressMessageReads }
    }

    /// Emit for every policy change, including changes to exceptions while the global flag stays on.
    public static var automaticContentReadPermissionsChanged: Signal<Void, NoError> {
        return Signal { subscriber in
            let observer = NotificationCenter.default.addObserver(forName: didChangeNotification, object: nil, queue: nil) { _ in
                subscriber.putNext(())
            }
            subscriber.putNext(())
            return ActionDisposable {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }

    /// True when Don't Send Online is on, for a status not tied to one account.
    public static var shouldSuppressOnline: Bool {
        return state.with { $0.suppressOnline }
    }

    /// True when Don't Send Online is on and no Read on Interact window is open for this account.
    public static func shouldSuppressOnline(accountPeerId: PeerId) -> Bool {
        return state.with { $0.suppressOnline } && !interactOverrideActive(accountPeerId: accountPeerId)
    }
}

private final class ManagedLocalTypingActivitiesContext {
    private var disposables: [PeerActivitySpace: (PeerInputActivityRecord, MetaDisposable)] = [:]
    
    func update(activities: [PeerActivitySpace: [(PeerId, PeerInputActivityRecord)]]) -> (start: [(PeerActivitySpace, PeerInputActivityRecord?, MetaDisposable)], dispose: [MetaDisposable]) {
        var start: [(PeerActivitySpace, PeerInputActivityRecord?, MetaDisposable)] = []
        var dispose: [MetaDisposable] = []
        
        var validPeerIds = Set<PeerActivitySpace>()
        for (peerId, record) in activities {
            if let activity = record.first?.1 {
                validPeerIds.insert(peerId)
                
                let currentRecord = self.disposables[peerId]
                if currentRecord == nil || currentRecord!.0 != activity {
                    if let disposable = currentRecord?.1 {
                        dispose.append(disposable)
                    }
                    
                    let disposable = MetaDisposable()
                    start.append((peerId, activity, disposable))
                    
                    self.disposables[peerId] = (activity, disposable)
                }
            }
        }
        
        var removePeerIds: [PeerActivitySpace] = []
        for key in self.disposables.keys {
            if !validPeerIds.contains(key) {
                removePeerIds.append(key)
            }
        }
        
        for peerId in removePeerIds {
            dispose.append(self.disposables[peerId]!.1)
            self.disposables.removeValue(forKey: peerId)
        }
        
        return (start, dispose)
    }
    
    func dispose() {
        for (_, record) in self.disposables {
            record.1.dispose()
        }
        self.disposables.removeAll()
    }
}

func managedLocalTypingActivities(activities: Signal<[PeerActivitySpace: [(PeerId, PeerInputActivityRecord)]], NoError>, postbox: Postbox, network: Network, accountPeerId: PeerId) -> Signal<Void, NoError> {
    return Signal { subscriber in
        let context = Atomic(value: ManagedLocalTypingActivitiesContext())
        let disposable = activities.start(next: { activities in
            let (start, dispose) = context.with { context in
                return context.update(activities: activities)
            }
            
            for disposable in dispose {
                disposable.dispose()
            }
            
            for (peerId, activity, disposable) in start {
                var threadId: Int64?
                switch peerId.category {
                case let .thread(id):
                    threadId = id
                default:
                    break
                }
                disposable.set(requestActivity(postbox: postbox, network: network, accountPeerId: accountPeerId, peerId: peerId.peerId, threadId: threadId, activity: activity?.activity).start())
            }
        })
        return ActionDisposable {
            disposable.dispose()
            
            context.with { context -> Void in
                context.dispose()
            }
        }
    }
}

private func actionFromActivity(_ activity: PeerInputActivity?) -> Api.SendMessageAction {
    if let activity = activity {
        switch activity {
            case .typingText:
                return .sendMessageTypingAction
            case .recordingVoice:
                return .sendMessageRecordAudioAction
            case .playingGame:
                return .sendMessageGamePlayAction
            case let .uploadingFile(progress):
                return .sendMessageUploadDocumentAction(.init(progress: progress))
            case let .uploadingPhoto(progress):
                return .sendMessageUploadPhotoAction(.init(progress: progress))
            case let .uploadingVideo(progress):
                return .sendMessageUploadVideoAction(.init(progress: progress))
            case .recordingInstantVideo:
                return .sendMessageRecordRoundAction
            case let .uploadingInstantVideo(progress):
                return .sendMessageUploadRoundAction(.init(progress: progress))
            case .speakingInGroupCall:
                return .speakingInGroupCallAction
            case .choosingSticker:
                return .sendMessageChooseStickerAction
            case let .interactingWithEmoji(emoticon, messageId, interaction):
                return .sendMessageEmojiInteraction(.init(emoticon: emoticon, msgId: messageId.id, interaction: interaction?.apiDataJson ?? .dataJSON(.init(data: ""))))
            case let .seeingEmojiInteraction(emoticon):
                return .sendMessageEmojiInteractionSeen(.init(emoticon: emoticon))
        }
    } else {
        return .sendMessageCancelAction
    }
}

private func requestActivity(postbox: Postbox, network: Network, accountPeerId: PeerId, peerId: PeerId, threadId: Int64?, activity: PeerInputActivity?) -> Signal<Void, NoError> {
    if let activity, BananaActivityHiding.hides(activity), !ForkGhostModeSettings.isException(accountPeerId: accountPeerId, peerId: peerId) {
        return .complete()
    }
    if ForkGhostModeSettings.suppressesOutgoingActivity(accountPeerId: accountPeerId, peerId: peerId) {
        // Everything except the group-call speaking indicator. This function is the single
        // chokepoint for outgoing activity, which is why the gate belongs here — but
        // `.speakingInGroupCall` also passes through it, driving the live "is talking" highlight
        // other participants see (acquired in PresentationGroupCall). Suppressing that does not
        // hide typing, it breaks a running voice chat: the setting is about not advertising that
        // you are composing a message, not about going silent in a call you already joined.
        var isGroupCallSpeaking = false
        if let activity, case .speakingInGroupCall = activity {
            isGroupCallSpeaking = true
        }
        if !isGroupCallSpeaking {
            return .complete()
        }
    }
    return postbox.transaction { transaction -> Signal<Void, NoError> in
        if let peer = transaction.getPeer(peerId) {
            if peerId == accountPeerId {
                return .complete()
            }
            if let channel = peer as? TelegramChannel, case .broadcast = channel.info {
                if let activity = activity {
                    switch activity {
                    case .speakingInGroupCall:
                        break
                    default:
                        return .complete()
                    }
                }
            }
            if let _ = peer as? TelegramUser {
                if let presence = transaction.getPeerPresence(peerId: peerId) as? TelegramUserPresence {
                    switch presence.status {
                    case .none, .lastWeek, .lastMonth:
                        return .complete()
                    case .recently:
                        break
                    case let .present(statusTimestamp):
                        let timestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
                        if statusTimestamp < timestamp - 30 {
                            return .complete()
                        }
                    }
                } else {
                    return .complete()
                }
            }
            
            if let inputPeer = apiInputPeer(peer) {
                var flags: Int32 = 0
                let topMessageId = threadId.flatMap { Int32(clamping: $0) }
                if topMessageId != nil {
                    flags |= 1 << 0
                }
                return network.request(Api.functions.messages.setTyping(flags: flags, peer: inputPeer, topMsgId: topMessageId, action: actionFromActivity(activity)))
                |> `catch` { _ -> Signal<Api.Bool, NoError> in
                    return .single(.boolFalse)
                }
                |> mapToSignal { _ -> Signal<Void, NoError> in
                    return .complete()
                }
            } else if let peer = peer as? TelegramSecretChat, activity == .typingText {
                let _ = PeerId(peer.id.toInt64())
                return network.request(Api.functions.messages.setEncryptedTyping(peer: .inputEncryptedChat(.init(chatId: Int32(peer.id.id._internalGetInt64Value()), accessHash: peer.accessHash)), typing: .boolTrue))
                |> `catch` { _ -> Signal<Api.Bool, NoError> in
                    return .single(.boolFalse)
                }
                |> mapToSignal { _ -> Signal<Void, NoError> in
                    return .complete()
                }
            } else {
                return .complete()
            }
        } else {
            return .complete()
        }
    } |> switchToLatest
}
