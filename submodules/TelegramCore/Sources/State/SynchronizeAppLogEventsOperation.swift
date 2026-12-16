import Foundation
import Postbox
import SwiftSignalKit
import MtProtoKit

func appLogEventSize(_ operation: SynchronizeAppLogEventsOperation) -> Int? {
    return (try? JSONEncoder().encode(operation))?.count
}

func _internal_addAppLogEvent(postbox: Postbox, time: Double = Date().timeIntervalSince1970, type: String, peerId: PeerId? = nil, data: JSON = .dictionary([:])) {
    guard ForkTelegramStatisticsSettings.enabled else { return }
    let tag: PeerOperationLogTag = OperationLogTags.SynchronizeAppLogEvents
    let peerId = PeerId(0)
    let _ = (postbox.transaction { transaction in
        AppLogEventCollection.perform(owner: postbox, identifiers: [collectionId]) {
            transaction.operationLogAddEntry(peerId: PeerId(0), tag: OperationLogTags.SynchronizeAppLogEvents, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: operation)
            if collectionId != nil || !AppLogEventCollection.allowsLegacyEvents {
                trimAppLogEvents(transaction: transaction, owner: postbox, now: Date().timeIntervalSince1970)
            }
        }
    }).start()
}

func _internal_addAppLogEvent(transaction: Transaction, time: Double, type: String, data: JSON) {
    guard ForkTelegramStatisticsSettings.enabled else { return }
    let tag: PeerOperationLogTag = OperationLogTags.SynchronizeAppLogEvents
    let peerId = PeerId(0)
    transaction.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeAppLogEventsOperation(content: .add(time: time, type: type, peerId: peerId, data: data)))
}

public func invokeAppLogEventsSynchronization(postbox: Postbox) {
    let collectionId = AppLogEventCollection.currentIdentifier(owner: postbox)
    guard AppLogEventCollection.allows(owner: postbox, identifier: collectionId) else { return }
    let tag = OperationLogTags.SynchronizeAppLogEvents
    let peerId = PeerId(0)
    let _ = (postbox.transaction { transaction in
        AppLogEventCollection.perform(owner: postbox, identifiers: [collectionId]) {
            var syncIndices: [Int32] = []
            transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag) { entry in
                if let operation = entry.contents as? SynchronizeAppLogEventsOperation, case .sync = operation.content {
                    syncIndices.append(entry.tagLocalIndex)
                }
                return true
            }
            for index in syncIndices {
                let _ = transaction.operationLogRemoveEntry(peerId: peerId, tag: tag, tagLocalIndex: index)
            }
            transaction.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeAppLogEventsOperation(content: .sync, collectionId: collectionId))
        }
    }).start()
}
