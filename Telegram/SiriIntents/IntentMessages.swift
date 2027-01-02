import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import Contacts
import Intents
import TelegramUIPreferences

extension MessageId {
    init?(string: String) {
        let components = string.components(separatedBy: "_")
        if components.count == 3, let peerIdValue = Int64(components[0]), let namespaceValue = Int32(components[1]), let idValue = Int32(components[2]) {
            self.init(peerId: PeerId(peerIdValue), namespace: namespaceValue, id: idValue)
        } else {
            return nil
        }
    }
}

/// The `INMessage.identifier` handed to Siri for a message; `MessageId.init(string:)` parses it back.
func intentMessageIdentifier(_ id: MessageId) -> String {
    return "\(id.peerId.toInt64())_\(id.namespace)_\(id.id)"
}

func intentMessageIsReadable(_ message: Message, accountPeerId: PeerId) -> Bool {
    if message.flags.contains(.Incoming) {
        return true
    }
    return message.id.peerId == accountPeerId && message.flags.contains(.WasScheduled)
}

/// A live account's authorized Postbox state and its persisted protection, not
/// a presentation/session unlock, decide whether a peer can be read by Siri.
private func siriReadPeerPermitted(transaction: Transaction, accountPeerId: PeerId, peerId: PeerId) -> Bool {
    guard let state = transaction.getState() as? AuthorizedAccountState, state.peerId == accountPeerId,
          unreadMessagesIncludePeer(peerId) else {
        return false
    }
    if let entry = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings),
       entry.get(ChatArchiveSettings.self) == nil {
        return false
    }
    return !archiveNotificationShouldRedact(transaction: transaction, peerId: peerId)
}

/// Do not construct a protected peer's history view or trigger its hole fill.
func siriUnreadAllowedPeerIds(postbox: Postbox, accountPeerId: PeerId, candidates: Set<PeerId>) -> Signal<Set<PeerId>, NoError> {
    return postbox.transaction { transaction in
        return Set(candidates.filter {
            siriReadPeerPermitted(transaction: transaction, accountPeerId: accountPeerId, peerId: $0)
        })
    }
}

/// Resolve current data only after checking current policy in the same transaction.
/// A peer may become protected, read, deleted or edited while Siri waits on history.
@available(iOSApplicationExtension 10.0, iOS 10.0, *)
func siriMessagesForPublication(postbox: Postbox, accountPeerId: PeerId, ids: [MessageId], requireUnread: Bool) -> Signal<[INMessage], NoError> {
    return postbox.transaction { transaction -> [INMessage] in
        var messages: [INMessage] = []
        var seen = Set<MessageId>()
        for id in ids where seen.insert(id).inserted {
            guard siriReadPeerPermitted(transaction: transaction, accountPeerId: accountPeerId, peerId: id.peerId),
                  let telegramMessage = transaction.getMessage(id),
                  intentMessageIsReadable(telegramMessage, accountPeerId: accountPeerId) else {
                continue
            }
            if requireUnread {
                guard transaction.getPeerChatListIndex(id.peerId)?.0 == .root,
                      let state = transaction.getCombinedPeerReadState(id.peerId), state.count != 0,
                      state.states.contains(where: { $0.0 == id.namespace }),
                      !state.isIncomingMessageIndexRead(telegramMessage.index),
                      let peer = transaction.getPeer(id.peerId) else {
                    continue
                }
                // Reapply the actual chat-list mute policy. A chat muted during
                // the scan must not be spoken in the unfiltered unread response.
                let notificationsPeerId = peer.notificationSettingsPeerId ?? peer.id
                guard let notificationPeer = transaction.getPeer(notificationsPeerId),
                      !resolvedIsRemovedFromTotalUnreadCount(globalSettings: transaction.getGlobalNotificationSettings(), peer: notificationPeer, peerSettings: transaction.getPeerNotificationSettings(id: notificationsPeerId)) else {
                    continue
                }
            }
            if let message = messageWithTelegramMessage(telegramMessage) {
                messages.append(message)
            }
        }
        return messages.sorted { $0.dateSent!.compare($1.dateSent!) == .orderedDescending }
    }
}

@available(iOSApplicationExtension 10.0, iOS 10.0, *)
func getMessages(account: Account, ids: [MessageId]) -> Signal<[INMessage], NoError> {
    return siriMessagesForPublication(postbox: account.postbox, accountPeerId: account.peerId, ids: ids, requireUnread: false)
}

/// Which chats "read my messages" looks at: private chats, groups and channels. Secret chats
/// stay out (their messages cannot be read or replied to from the extension).
func unreadMessagesIncludePeer(_ peerId: PeerId) -> Bool {
    switch peerId.namespace {
    case Namespaces.Peer.CloudUser, Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel:
        return true
    default:
        return false
    }
}

/// The first emission of `signal` that `isSettled` accepts, or, if none arrives within
/// `timeout` seconds, the latest emission so far. A hole-filling view emits an empty
/// loading state first and the filled one once the network has answered; the scan wants
/// the filled one but must not come back empty-handed if the fill never completes.
func firstSettledValue<T>(_ signal: Signal<T, NoError>, isSettled: @escaping (T) -> Bool, timeout: Double) -> Signal<T, NoError> {
    return Signal { subscriber in
        let latest = Atomic<T?>(value: nil)
        let disposable = MetaDisposable()
        let timer = Timer(timeout: timeout, repeat: false, completion: {
            disposable.dispose()
            if let value = latest.with({ $0 }) {
                subscriber.putNext(value)
            }
            subscriber.putCompletion()
        }, queue: Queue.concurrentDefaultQueue())
        disposable.set(signal.start(next: { value in
            if isSettled(value) {
                timer.invalidate()
                subscriber.putNext(value)
                subscriber.putCompletion()
            } else {
                let _ = latest.swap(value)
            }
        }, completed: {
            timer.invalidate()
            if let value = latest.with({ $0 }) {
                subscriber.putNext(value)
            }
            subscriber.putCompletion()
        }))
        timer.start()
        return ActionDisposable {
            timer.invalidate()
            disposable.dispose()
        }
    }
}

/// The views the unread scan reads: the main chat list, and one chat's newest messages.
struct UnreadMessagesViews {
    var postbox: Postbox
    var accountPeerId: PeerId
    var chatList: Signal<ChatListView, NoError>
    var history: (PeerId, MessageHistoryViewReadState?) -> Signal<MessageHistoryView, NoError>
}

/// How long the scan waits for a view to settle. Each chat list or history fill is one
/// network round trip; Siri gives the extension about ten seconds in total.
private let unreadMessagesSettleTimeout: Double = 3.0

/// "Read my messages" on a live account: the account's hole-filling views, settled. The
/// raw store views emit nothing beneath a hole and never fill it, so a chat list or a chat
/// whose top is not loaded would otherwise read as "no new messages".
@available(iOSApplicationExtension 10.0, iOS 10.0, *)
func unreadMessages(account: Account) -> Signal<[INMessage], NoError> {
    return unreadMessages(views: UnreadMessagesViews(
        postbox: account.postbox,
        accountPeerId: account.peerId,
        chatList: firstSettledValue(account.viewTracker.tailChatListView(groupId: .root, count: 20) |> map { $0.0 }, isSettled: { view in
            return !view.entries.contains(where: { entry in
                if case .HoleEntry = entry {
                    return true
                }
                return false
            })
        }, timeout: unreadMessagesSettleTimeout),
        history: { peerId, fixedCombinedReadStates in
            return firstSettledValue(account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 10, fixedCombinedReadStates: fixedCombinedReadStates, orderStatistics: .combinedLocation) |> map { $0.0 }, isSettled: { !$0.isLoading }, timeout: unreadMessagesSettleTimeout)
        }
    ))
}

/// The same scan over the raw store, for tests; a store without holes reads the same.
@available(iOSApplicationExtension 10.0, iOS 10.0, *)
func unreadMessages(postbox: Postbox, accountPeerId: PeerId) -> Signal<[INMessage], NoError> {
    return unreadMessages(views: UnreadMessagesViews(
        postbox: postbox,
        accountPeerId: accountPeerId,
        chatList: postbox.tailChatListView(groupId: .root, count: 20, summaryComponents: ChatListEntrySummaryComponents()) |> take(1) |> map { $0.0 },
        history: { peerId, fixedCombinedReadStates in
            return postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 10, fixedCombinedReadStates: fixedCombinedReadStates, topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: .combinedLocation) |> take(1) |> map { $0.0 }
        }
    ))
}

@available(iOSApplicationExtension 10.0, iOS 10.0, *)
func unreadMessages(views: UnreadMessagesViews) -> Signal<[INMessage], NoError> {
    return views.chatList
    |> take(1)
    |> mapToSignal { view -> Signal<[INMessage], NoError> in
        var candidates: [(PeerId, CombinedPeerReadState)] = []
        var holes = 0
        var excluded = 0
        for entry in view.entries {
            guard case let .MessageEntry(entryData) = entry else {
                holes += 1
                continue
            }
            let peerId = entryData.index.messageIndex.id.peerId
            guard unreadMessagesIncludePeer(peerId), !entryData.isRemovedFromTotalUnreadCount,
                  let readState = entryData.readState, readState.state.count != 0 else {
                excluded += 1
                continue
            }
            candidates.append((peerId, readState.state))
        }
        return siriUnreadAllowedPeerIds(postbox: views.postbox, accountPeerId: views.accountPeerId, candidates: Set(candidates.map { $0.0 }))
        |> mapToSignal { allowed -> Signal<[INMessage], NoError> in
            var signals: [Signal<[MessageId], NoError>] = []
            for (peerId, readState) in candidates where allowed.contains(peerId) {
                signals.append(views.history(peerId, .peer([peerId: readState]))
                |> take(1)
                |> map { view -> [MessageId] in
                    // Keep only IDs from the settled history. Do not convert a stale
                    // message body, sender, or group name to an OS Intents object.
                    let ids = view.entries.compactMap { entry -> MessageId? in
                        guard intentMessageIsReadable(entry.message, accountPeerId: views.accountPeerId),
                              !readState.isIncomingMessageIndexRead(entry.message.index) else {
                            return nil
                        }
                        return entry.message.id
                    }
                    Logger.shared.log("SiriIntents", "unreadMessages history entries: \(view.entries.count), loading: \(view.isLoading), holeLater: \(view.holeLater), unread candidates: \(ids.count)")
                    return ids
                })
            }
            // Metadata-only diagnostics: no peer/message IDs, bodies, or read-marker values.
            Logger.shared.log("SiriIntents", "unreadMessages chat list: \(view.entries.count) entries, \(holes) holes, \(excluded) ineligible, \(candidates.count - signals.count) protected/unavailable, \(signals.count) scanned")
            guard !signals.isEmpty else { return .single([]) }
            return combineLatest(signals)
            |> mapToSignal { results -> Signal<[INMessage], NoError> in
                return siriMessagesForPublication(postbox: views.postbox, accountPeerId: views.accountPeerId, ids: results.flatMap { $0 }, requireUnread: true)
            }
        }
    }
}

@available(iOSApplicationExtension 10.0, iOS 10.0, *)
struct CallRecord {
    let identifier: String
    let date: Date
    let caller: INPerson
    let duration: Int32?
    let unseen: Bool
    
    @available(iOSApplicationExtension 11.0, iOS 11.0, *)
    var intentCall: INCallRecord {
        return INCallRecord(identifier: self.identifier, dateCreated: self.date, caller: self.caller, callRecordType: .missed, callCapability: .audioCall, callDuration: self.duration.flatMap(Double.init), unseen: self.unseen)
    }
}

@available(iOSApplicationExtension 10.0, iOS 10.0, *)
func missedCalls(account: Account) -> Signal<[CallRecord], NoError> {
    return account.viewTracker.callListView(type: .missed, index: MessageIndex.absoluteUpperBound(), count: 30)
    |> take(1)
    |> mapToSignal { view -> Signal<[CallRecord], NoError> in
        return account.postbox.transaction { transaction -> [CallRecord] in
            var calls: [CallRecord] = []
            for entry in view.entries {
                switch entry {
                    case let .message(_, messages):
                        for message in messages {
                            // Callers from a password-locked Archive are not handed to Siri.
                            if archiveNotificationShouldRedact(transaction: transaction, peerId: message.id.peerId) {
                                continue
                            }
                            if let call = callWithTelegramMessage(message, account: account) {
                                calls.append(call)
                            }
                        }
                    default:
                        break
                }
            }
            return calls.sorted { $0.date.compare($1.date) == .orderedDescending }
        }
    }
}

@available(iOSApplicationExtension 10.0, iOS 10.0, *)
private func callWithTelegramMessage(_ telegramMessage: Message, account: Account) -> CallRecord? {
    guard let author = telegramMessage.author, let user = telegramMessage.peers[author.id] as? TelegramUser else {
        return nil
    }
    
    let identifier = intentMessageIdentifier(telegramMessage.id)
    let personHandle: INPersonHandle
    if #available(iOSApplicationExtension 10.2, iOS 10.2, *) {
        var type: INPersonHandleType
        var label: INPersonHandleLabel?
        if let username = user.addressName {
            label = INPersonHandleLabel(rawValue: "@\(username)")
            type = .unknown
        } else if let phone = user.phone {
            label = INPersonHandleLabel(rawValue: formatPhoneNumber(phone))
            type = .phoneNumber
        } else {
            label = nil
            type = .unknown
        }
        personHandle = INPersonHandle(value: user.phone ?? "", type: type, label: label)
    } else {
        personHandle = INPersonHandle(value: user.phone ?? "", type: .phoneNumber)
    }
    
    let caller = INPerson(personHandle: personHandle, nameComponents: nil, displayName: user.nameOrPhone, image: nil, contactIdentifier: nil, customIdentifier: "tg\(user.id.toInt64())")
    let date = Date(timeIntervalSince1970: TimeInterval(telegramMessage.timestamp))
    
    var duration: Int32?
    for media in telegramMessage.media {
        if let action = media as? TelegramMediaAction, case let .phoneCall(_, _, callDuration, _) = action.action {
            duration = callDuration
        }
    }
    
    return CallRecord(identifier: identifier, date: date, caller: caller, duration: duration, unseen: true)
}

/// The Siri-facing sender of a message: its author when that is a user (the Telegram service
/// account excepted), or the channel itself for a channel post. Anything else has no sender
/// Siri could name, and such a message is not read out.
@available(iOSApplicationExtension 10.0, iOS 10.0, *)
private func intentSender(for author: Peer) -> INPerson? {
    let personIdentifier = "tg\(author.id.toInt64())"
    if let user = author as? TelegramUser {
        if user.id.id._internalGetInt64Value() == 777000 {
            return nil
        }
        // The same builder recipient resolution uses: Siri matches the sender it read from
        // against the recipient of a reply by handle.
        return personWithUser(stableId: personIdentifier, user: user)
    } else if author is TelegramChannel {
        return personWithPeer(stableId: personIdentifier, peer: author)
    } else {
        return nil
    }
}

/// The name Siri prefixes a message with when it was posted in a group ("Alice in Weekend
/// Ride"). Private chats and channels have none: there the sender is the conversation. Nor
/// does a message the group itself wrote (an anonymous admin), whose sender already is the
/// group.
private func intentGroupName(for chatPeer: Peer?, author: Peer) -> String? {
    if let chatPeer, chatPeer.id == author.id {
        return nil
    }
    switch chatPeer {
    case let group as TelegramGroup:
        return group.title
    case let channel as TelegramChannel:
        if case .group = channel.info {
            return channel.title
        }
        return nil
    default:
        return nil
    }
}

@available(iOSApplicationExtension 10.0, iOS 10.0, *)
func messageWithTelegramMessage(_ telegramMessage: Message) -> INMessage? {
    guard let author = telegramMessage.author, let sender = intentSender(for: author) else {
        return nil
    }
    let groupName = intentGroupName(for: telegramMessage.peers[telegramMessage.id.peerId], author: author)
    
    let identifier = intentMessageIdentifier(telegramMessage.id)
    let date = Date(timeIntervalSince1970: TimeInterval(telegramMessage.timestamp))
    
    let message: INMessage
    if #available(iOSApplicationExtension 11.0, iOS 11.0, *) {
        var messageType: INMessageType = .text
        loop: for media in telegramMessage.media {
            if media is TelegramMediaImage {
                messageType = .mediaImage
                break loop
            }
            else if let file = media as? TelegramMediaFile {
                if file.isVideo {
                    messageType = .mediaVideo
                    break loop
                } else if file.isMusic {
                    messageType = .mediaAudio
                    break loop
                } else if file.isVoice {
                    messageType = .mediaAudio
                    break loop
                } else if file.isSticker || file.isAnimatedSticker {
                    messageType = .sticker
                    break loop
                } else if file.isAnimated {
                    messageType = .mediaVideo
                    break loop
                } else if #available(iOSApplicationExtension 12.0, iOS 12.0, *) {
                    messageType = .file
                    break loop
                }
            } else if media is TelegramMediaMap {
                messageType = .mediaLocation
                break loop
            } else if media is TelegramMediaContact {
                messageType = .mediaAddressCard
                break loop
            }
        }
        
        if telegramMessage.text.isEmpty && messageType == .text {
            return nil
        }
    
        message = INMessage(identifier: identifier, conversationIdentifier: "\(telegramMessage.id.peerId.toInt64())", content: telegramMessage.text, dateSent: date, sender: sender, recipients: [], groupName: groupName.flatMap { INSpeakableString(spokenPhrase: $0) }, messageType: messageType)
    } else {
        if telegramMessage.text.isEmpty {
            return nil
        }
        message = INMessage(identifier: identifier, content: telegramMessage.text, dateSent: date, sender: sender, recipients: [])
    }
    
    return message
}
