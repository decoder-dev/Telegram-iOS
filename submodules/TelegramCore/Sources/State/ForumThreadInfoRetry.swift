import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

// Forum topics and monoforum dialogs stored without their info because the request for it (`getForumTopicsByID`,
// `getSavedDialogsByID`) failed, in a push, a history fill or a chat-list page (`resolveForumThreads`). Postbox lists a
// thread only once it has an info, so such a topic stayed out of its forum's list until another message in it arrived or
// the channel's topics were reset: the request gave up (M5c's truth sessions found it). They are kept, across launches,
// in `PreferencesKeys.pendingForumThreadInfos`, and `managedForumThreadInfoRetries` asks again with the account's backoff
// until each is answered: its info stored, the server answering it deleted, or a permanent client error / unresolvable
// peer that cannot succeed on retry. Transient 5xx, network and `FLOOD_WAIT` answers keep retrying. A thread
// queued to refresh (`refresh`: a record the account reset kept, whose read may be older than the server's, since a
// topic's read carries no pts) is asked although it has an info, and the answer is written over it, a local read ahead of
// it kept (`storeFetchedForumThreads`).

/// The threads whose info is still to be asked for.
struct PendingForumThreadInfos: Codable, Equatable {
    struct Item: Codable, Hashable {
        var peerId: Int64
        var threadId: Int64
        /// Asked again although the thread has an info. An older build's entries have none: false.
        var refresh: Bool

        init(_ id: PeerAndBoundThreadId, refresh: Bool = false) {
            self.peerId = id.peerId.toInt64()
            self.threadId = id.threadId
            self.refresh = refresh
        }

        private enum CodingKeys: String, CodingKey {
            case peerId
            case threadId
            case refresh
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.peerId = try container.decode(Int64.self, forKey: .peerId)
            self.threadId = try container.decode(Int64.self, forKey: .threadId)
            self.refresh = try container.decodeIfPresent(Bool.self, forKey: .refresh) ?? false
        }

        var id: PeerAndBoundThreadId {
            return PeerAndBoundThreadId(peerId: PeerId(self.peerId), threadId: self.threadId)
        }
    }

    var items: [Item]
}

private func updatePendingForumThreadInfos(transaction: Transaction, _ f: ([PendingForumThreadInfos.Item]) -> [PendingForumThreadInfos.Item]) {
    transaction.updatePreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos, { entry in
        let current = entry?.get(PendingForumThreadInfos.self)?.items ?? []
        let updated = f(current)
        if updated == current {
            return entry
        }
        return PreferencesEntry(PendingForumThreadInfos(items: updated))
    })
}

/// `threadIds` of `peerId` whose info request failed: asked again in the background.
func addPendingForumThreadInfos(postbox: Postbox, peerId: PeerId, threadIds: [Int64]) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        Logger.shared.log("State", "forum thread infos \(threadIds) of \(peerId): the request failed, asked again in the background")
        addPendingForumThreadInfos(transaction: transaction, peerId: peerId, threadIds: threadIds)
    }
}

/// The same inside a transaction: the first launch's write registers the topics its page did not resolve with the
/// write (M8b), and the account reset the topics whose records it kept, to `refresh`.
func addPendingForumThreadInfos(transaction: Transaction, peerId: PeerId, threadIds: [Int64], refresh: Bool = false) {
    updatePendingForumThreadInfos(transaction: transaction, { current in
        var result = current
        for threadId in threadIds {
            let id = PeerAndBoundThreadId(peerId: peerId, threadId: threadId)
            if let index = result.firstIndex(where: { $0.id == id }) {
                if refresh && !result[index].refresh {
                    result[index].refresh = true
                }
            } else {
                result.append(PendingForumThreadInfos.Item(id, refresh: refresh))
            }
        }
        return result
    })
}

/// The most threads of one peer asked in one request; the rest wait for the next round.
private let forumThreadInfoRetryBatchLimit = 100

/// The wait before the pending infos are asked again after the `failures`-th failure in a row: 200 ms per failure, at
/// most 5 s (the account machine's `retryDelay`).
func forumThreadInfoRetryDelay(failures: Int) -> Double {
    return min(5.0, 0.2 * Double(failures))
}

/// Permanent 400/403 client answers: retrying cannot succeed, so the pending entry is settled.
private let forumThreadInfoPermanentRpcErrors: Set<String> = [
    "CHANNEL_INVALID",
    "CHANNEL_PRIVATE",
    "TOPIC_ID_INVALID",
    "PEER_ID_INVALID",
    "INPUT_USER_DEACTIVATED",
    "CHAT_ID_INVALID",
    "CHAT_ADMIN_REQUIRED",
    "USER_BANNED_IN_CHANNEL",
    "PEER_ID_NOT_SUPPORTED",
]

/// After this many unknown (neither permanent nor transient) failures, the item is settled.
private let forumThreadInfoUnknownErrorRetryLimit = 8

func forumThreadInfoRetryErrorIsPermanent(_ error: MTRpcError) -> Bool {
    let text = error.errorDescription ?? ""
    if text.hasPrefix("FLOOD_") {
        return false
    }
    if forumThreadInfoPermanentRpcErrors.contains(text) {
        return true
    }
    return error.errorCode == 400 || error.errorCode == 403
}

func forumThreadInfoRetryErrorIsTransient(_ error: MTRpcError) -> Bool {
    let text = error.errorDescription ?? ""
    if text.hasPrefix("FLOOD_") {
        return true
    }
    if error.errorCode >= 500 || error.errorCode < 0 {
        return true
    }
    return false
}

/// A failed retry leaves the topic missing. New updates for that same topic would otherwise
/// immediately restart both requests. Only an isolated permanent failure identifies a topic.
final class ForumThreadInfoCooldown {
    private struct Key: Hashable {
        let accountPeerId: PeerId
        let topic: PeerAndBoundThreadId
    }

    private let deadlines = Atomic<[Key: Double]>(value: [:])

    func recordFailure(accountPeerId: PeerId, peerId: PeerId, threadIds: [Int64], error: MTRpcError, now: Double = ProcessInfo.processInfo.systemUptime) {
        guard threadIds.count == 1, let threadId = threadIds.first, forumThreadInfoRetryErrorIsPermanent(error) else {
            return
        }
        let key = Key(accountPeerId: accountPeerId, topic: PeerAndBoundThreadId(peerId: peerId, threadId: threadId))
        let _ = self.deadlines.modify { current in
            var deadlines = current.filter { $0.value > now }
            if deadlines.count < 256 || deadlines[key] != nil {
                deadlines[key] = now + 60.0
            }
            return deadlines
        }
    }

    func shouldDefer(accountPeerId: PeerId, topic: PeerAndBoundThreadId, now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        let key = Key(accountPeerId: accountPeerId, topic: topic)
        return self.deadlines.with { ($0[key] ?? 0.0) > now }
    }
}

let forumThreadInfoCooldown = ForumThreadInfoCooldown()

private enum ForumThreadInfoRetryAnswer {
    case success(Peer, [Int64], FetchedForumThreads)
    case failure(Peer, [Int64], MTRpcError)
}

/// One attempt at `items`: each peer's threads still without an info asked by id, the answers stored
/// (`storeFetchedForumThreads`), and every thread answered (stored, or deleted on the server), or with an info already,
/// or of a peer that cannot have threads any more, dropped from the pending set. False when a request failed, or a
/// thread's peer is not stored yet (kept, M7b's D5).
private func retryForumThreadInfos(accountPeerId: PeerId, postbox: Postbox, network: Network, items: [PendingForumThreadInfos.Item], unknownFailureCounts: Atomic<[PeerAndBoundThreadId: Int]>) -> Signal<Bool, NoError> {
    return postbox.transaction { transaction -> ([(Peer, Api.InputPeer, [Int64], [Api.InputPeer]?)], [PendingForumThreadInfos.Item], Bool) in
        var requests: [PeerId: [Int64]] = [:]
        var settled: [PendingForumThreadInfos.Item] = []
        var keptUnstored = false
        for item in items {
            let id = item.id
            let peer = transaction.getPeer(id.peerId)
            if peer == nil {
                // Not stored yet (M7b's D5: a forum first seen in a batch is pending before the batch's commit stores
                // it): kept, and asked again after the backoff.
                keptUnstored = true
                continue
            } else if !peerCanHaveForumThreads(peer) || (!item.refresh && transaction.getMessageHistoryThreadInfo(peerId: id.peerId, threadId: id.threadId) != nil) {
                settled.append(item)
            } else if peer.flatMap(apiInputPeer) == nil {
                // Stored but not nameable: retrying cannot build an input peer.
                settled.append(item)
                Logger.shared.log("State", "forum thread info retry settled: peer cannot be named")
                continue
            } else if requests[id.peerId, default: []].count >= forumThreadInfoRetryBatchLimit {
                // Asked in the next round, which the answered ones leaving the pending set starts.
                continue
            } else {
                requests[id.peerId, default: []].append(id.threadId)
            }
        }
        var result: [(Peer, Api.InputPeer, [Int64], [Api.InputPeer]?)] = []
        for (peerId, threadIds) in requests {
            guard let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) else {
                continue
            }
            if let channel = peer as? TelegramChannel, channel.flags.contains(.isMonoforum) {
                var resolvedThreadIds: [Int64] = []
                var inputThreadPeers: [Api.InputPeer] = []
                for threadId in threadIds {
                    if let inputThreadPeer = transaction.getPeer(PeerId(threadId)).flatMap(apiInputPeer) {
                        resolvedThreadIds.append(threadId)
                        inputThreadPeers.append(inputThreadPeer)
                    } else if let item = items.first(where: { $0.peerId == peerId.toInt64() && $0.threadId == threadId }) {
                        settled.append(item)
                    }
                }
                if inputThreadPeers.isEmpty {
                    Logger.shared.log("State", "forum thread info retry settled: monoforum thread peers unresolved")
                    continue
                }
                result.append((peer, inputPeer, resolvedThreadIds, inputThreadPeers))
            } else {
                result.append((peer, inputPeer, threadIds, nil))
            }
        }
        return (result, settled, keptUnstored)
    }
    |> mapToSignal { requests, settled, keptUnstored -> Signal<Bool, NoError> in
        let signals: [Signal<ForumThreadInfoRetryAnswer, NoError>] = requests.map { peer, inputPeer, threadIds, inputThreadPeers in
            let request: Signal<FetchedForumThreads, MTRpcError>
            if let inputThreadPeers {
                request = network.request(Api.functions.messages.getSavedDialogsByID(flags: 1 << 1, parentPeer: inputPeer, ids: inputThreadPeers))
                |> map { FetchedForumThreads(savedDialogs: $0) }
            } else {
                request = network.request(Api.functions.messages.getForumTopicsByID(peer: inputPeer, topics: threadIds.map { Int32(clamping: $0) }))
                |> map { FetchedForumThreads(forumTopics: $0) }
            }
            return request
            |> map { result -> ForumThreadInfoRetryAnswer in
                return .success(peer, threadIds, result)
            }
            |> `catch` { error -> Signal<ForumThreadInfoRetryAnswer, NoError> in
                return .single(.failure(peer, threadIds, error))
            }
        }
        let answers: Signal<[ForumThreadInfoRetryAnswer], NoError> = signals.isEmpty ? .single([]) : combineLatest(signals)
        return answers
        |> mapToSignal { results -> Signal<[ForumThreadInfoRetryAnswer], NoError> in
            // The stories the answered topics' top messages show are resolved before they are stored (the truth
            // server's stories wait, 2026-11-06).
            let successes: [(Peer, FetchedForumThreads)?] = results.map { answer in
                if case let .success(peer, _, fetched) = answer {
                    return (peer, fetched)
                }
                return nil
            }
            return resolveFetchedForumThreadsStories(postbox: postbox, source: .network(network), accountPeerId: accountPeerId, results: successes)
            |> map { _ in results }
        }
        |> mapToSignal { results -> Signal<Bool, NoError> in
            return postbox.transaction { transaction -> Bool in
                var answered: [(Peer, [Int64], FetchedForumThreads)] = []
                var done = Set(settled.map(\.id))
                var retryNeeded = keptUnstored
                for result in results {
                    switch result {
                    case let .success(peer, threadIds, fetched):
                        answered.append((peer, threadIds, fetched))
                        for threadId in threadIds {
                            done.insert(PeerAndBoundThreadId(peerId: peer.id, threadId: threadId))
                        }
                    case let .failure(peer, threadIds, error):
                        if forumThreadInfoRetryErrorIsPermanent(error) {
                            forumThreadInfoCooldown.recordFailure(accountPeerId: accountPeerId, peerId: peer.id, threadIds: threadIds, error: error)
                            Logger.shared.log("State", "forum thread info retry settled permanent error \(error.errorCode)")
                            for threadId in threadIds {
                                done.insert(PeerAndBoundThreadId(peerId: peer.id, threadId: threadId))
                            }
                        } else if forumThreadInfoRetryErrorIsTransient(error) {
                            retryNeeded = true
                        } else {
                            var reachedLimit = false
                            let _ = unknownFailureCounts.modify { current in
                                var counts = current
                                for threadId in threadIds {
                                    let id = PeerAndBoundThreadId(peerId: peer.id, threadId: threadId)
                                    let next = (counts[id] ?? 0) + 1
                                    counts[id] = next
                                    if next >= forumThreadInfoUnknownErrorRetryLimit {
                                        reachedLimit = true
                                        done.insert(id)
                                    }
                                }
                                return counts
                            }
                            if reachedLimit {
                                Logger.shared.log("State", "forum thread info retry settled unknown error \(error.errorCode)")
                            } else {
                                retryNeeded = true
                            }
                        }
                    }
                }
                storeFetchedForumThreads(transaction: transaction, accountPeerId: accountPeerId, results: answered.map { ($0.0, $0.2) })
                if !done.isEmpty {
                    updatePendingForumThreadInfos(transaction: transaction, { current in
                        return current.filter { !done.contains($0.id) }
                    })
                }
                return !retryNeeded
            }
        }
    }
}

/// Asks again, with the account's backoff, for the infos of every pending thread, until none is left; new ones start a
/// new round. Runs while the account does (`managedServiceViews`).
func managedForumThreadInfoRetries(accountPeerId: PeerId, postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    let unknownFailureCounts = Atomic<[PeerAndBoundThreadId: Int]>(value: [:])
    func attempt(_ items: [PendingForumThreadInfos.Item]) -> Signal<Void, NoError> {
        return retryForumThreadInfos(accountPeerId: accountPeerId, postbox: postbox, network: network, items: items, unknownFailureCounts: unknownFailureCounts)
        |> castError(Void.self)
        |> mapToSignal { allAnswered -> Signal<Void, Void> in
            if allAnswered {
                return .complete()
            }
            // The answered ones left the pending set, which starts a new round; the rest waits out the backoff.
            return .fail(Void())
        }
        |> retry(forumThreadInfoRetryDelay(failures: 1), maxDelay: forumThreadInfoRetryDelay(failures: Int.max), onQueue: Queue.concurrentDefaultQueue())
    }
    return postbox.preferencesView(keys: [PreferencesKeys.pendingForumThreadInfos])
    |> map { view -> [PendingForumThreadInfos.Item] in
        return view.values[PreferencesKeys.pendingForumThreadInfos]?.get(PendingForumThreadInfos.self)?.items ?? []
    }
    |> distinctUntilChanged
    |> mapToSignal { items -> Signal<Void, NoError> in
        if items.isEmpty {
            return .complete()
        }
        return attempt(items)
    }
}
