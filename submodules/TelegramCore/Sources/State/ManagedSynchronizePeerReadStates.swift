import Foundation
import Postbox
import SwiftSignalKit

private final class SynchronizePeerReadStatesContextImpl {
    private final class Operation {
        let operation: PeerReadStateSynchronizationOperation
        let disposable: Disposable
        
        init(
            operation: PeerReadStateSynchronizationOperation,
            disposable: Disposable
        ) {
            self.operation = operation
            self.disposable = disposable
        }
        
        deinit {
            self.disposable.dispose()
        }
    }
    
    private let queue: Queue
    private let network: Network
    private let postbox: Postbox
    private let stateManager: AccountStateManager
    
    private var ghostSettingsObserver: NSObjectProtocol?
    private var disposable: Disposable?
    
    private var currentState: [PeerId : PeerReadStateSynchronizationOperation] = [:]
    private var activeOperations: [PeerId: Operation] = [:]
    private var pendingOperations: [PeerId: PeerReadStateSynchronizationOperation] = [:]

    /// Consecutive failures per peer, and the timer that owns each peer while it waits.
    ///
    /// A failed operation used to be retried the instant it failed: the error path dropped the
    /// active operation and called `update()`, which found the same operation still sitting in
    /// `currentState` — it is only cleared once the sync succeeds — and started it again. Against
    /// a peer the server keeps rejecting that is a spin at the speed of the network. In one
    /// tester's log a single peer ran 191 retries with a median gap of 0.24 s, four requests a
    /// second going nowhere, on the radio, for as long as the failure lasted.
    private var failureCounts: [PeerId: Int] = [:]
    private var retryDisposables: [PeerId: MetaDisposable] = [:]
    private static let minimumRetryInterval: Double = 1.0
    private static let maximumRetryInterval: Double = 60.0
    
    init(queue: Queue, network: Network, postbox: Postbox, stateManager: AccountStateManager) {
        self.queue = queue
        self.network = network
        self.postbox = postbox
        self.stateManager = stateManager
        self.ghostSettingsObserver = NotificationCenter.default.addObserver(forName: ForkGhostModeSettings.didChangeNotification, object: nil, queue: nil, using: { [weak self] _ in
            self?.queue.async { [weak self] in self?.updateGhostLocalReads() }
        })
        self.updateGhostLocalReads()
        
        self.disposable = (postbox.synchronizePeerReadStatesView()
        |> deliverOn(self.queue)).start(next: { [weak self] view in
            guard let strongSelf = self else {
                return
            }
            strongSelf.currentState = view.operations
            strongSelf.update()
        })
    }
    
    deinit {
        self.disposable?.dispose()
        if let observer = self.ghostSettingsObserver { NotificationCenter.default.removeObserver(observer) }
        for (_, disposable) in self.retryDisposables {
            disposable.dispose()
        }
    }
    
    func dispose() {
    }
    
    private func updateGhostLocalReads() {
        let accountPeerId = self.stateManager.accountPeerId
        guard TelegramSimpleSettings.shared.hasGhostLocalReads(accountPeerId: accountPeerId.toInt64()) else { return }
        let _ = self.postbox.transaction({ transaction -> Void in
            // This also handles an exception being enabled while global Don't Read stays on.
            // The helper leaves all still-hidden chats untouched.
            bananaRestoreGhostLocalReads(transaction: transaction, accountPeerId: accountPeerId)
        }).start(completed: {
            // An open chat reads what it shows again (`ChatHistoryListNode`), now that its local read is gone: a read
            // made before this transaction would have been undone by it.
            NotificationCenter.default.post(name: ForkGhostModeSettings.ghostLocalReadsRestoredNotification, object: nil, userInfo: ["accountPeerId": accountPeerId.toInt64()])
        })
    }

    private func scheduleRetry(peerId: PeerId, operation: PeerReadStateSynchronizationOperation) {
        let failureCount = (self.failureCounts[peerId] ?? 0) + 1
        self.failureCounts[peerId] = failureCount
        let retryDelay = min(
            SynchronizePeerReadStatesContextImpl.maximumRetryInterval,
            SynchronizePeerReadStatesContextImpl.minimumRetryInterval * pow(2.0, Double(failureCount - 1))
        )
        Logger.shared.log("SynchronizePeerReadStates", "\(peerId): operation retry \(operation) in \(retryDelay)s (failure \(failureCount))")

        let disposable = MetaDisposable()
        self.retryDisposables[peerId] = disposable
        disposable.set((Signal<Never, NoError>.complete()
        |> delay(retryDelay, queue: self.queue)).start(completed: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.retryDisposables.removeValue(forKey: peerId)
            strongSelf.update()
        }))
    }

    private func update() {
        let peerIds = Set(self.currentState.keys).union(Set(self.pendingOperations.keys))
        
        for peerId in peerIds {
            if self.retryDisposables[peerId] != nil {
                // A backoff timer owns this peer and will call back here when it expires. Whatever
                // the newest operation is by then, `currentState` will still be holding it.
                continue
            }
            var maybeOperation: PeerReadStateSynchronizationOperation?
            if let operation = self.currentState[peerId] {
                maybeOperation = operation
                if ForkInstrumentation.isEnabled {
                    Logger.shared.log("SynchronizePeerReadStates", "\(peerId): take new operation \(operation)")
                }
            } else if let operation = self.pendingOperations[peerId] {
                maybeOperation = operation
                self.pendingOperations.removeValue(forKey: peerId)
                if ForkInstrumentation.isEnabled {
                    Logger.shared.log("SynchronizePeerReadStates", "\(peerId): retrieve pending operation \(operation)")
                }
            }

            if let operation = maybeOperation {
                if let current = self.activeOperations[peerId] {
                    if current.operation != operation {
                        if ForkInstrumentation.isEnabled {
                            Logger.shared.log("SynchronizePeerReadStates", "\(peerId): store pending operation \(operation) (active is \(current.operation))")
                        }
                        self.pendingOperations[peerId] = operation
                    } else {
                        if ForkInstrumentation.isEnabled {
                            Logger.shared.log("SynchronizePeerReadStates", "\(peerId): do nothing, no change in \(operation)")
                        }
                    }
                } else {
                    if ForkInstrumentation.isEnabled {
                        Logger.shared.log("SynchronizePeerReadStates", "\(peerId): begin operation \(operation)")
                    }
                    let operationDisposable = MetaDisposable()
                    let activeOperation = Operation(
                        operation: operation,
                        disposable: operationDisposable
                    )
                    self.activeOperations[peerId] = activeOperation
                    let signal: Signal<Never, PeerReadStateValidationError>
                    switch operation {
                    case .Validate:
                        signal = synchronizePeerReadState(network: self.network, postbox: self.postbox, stateManager: self.stateManager, peerId: peerId, push: false, validate: true)
                        |> ignoreValues
                    case let .Push(_, thenSync):
                        signal = synchronizePeerReadState(network: self.network, postbox: self.postbox, stateManager: stateManager, peerId: peerId, push: true, validate: thenSync)
                        |> ignoreValues
                    }
                    let queue = self.queue
                    operationDisposable.set((signal
                    |> deliverOn(self.queue)).start(error: { [weak self, weak activeOperation, weak operationDisposable] _ in
                        guard let strongSelf = self else {
                            return
                        }
                        if let activeOperation = activeOperation {
                            if let current = strongSelf.activeOperations[peerId], current === activeOperation {
                                strongSelf.activeOperations.removeValue(forKey: peerId)
                                strongSelf.scheduleRetry(peerId: peerId, operation: operation)
                            }
                        }
                    }, completed: { [weak self, weak activeOperation] in
                        guard let strongSelf = self else {
                            return
                        }
                        if let activeOperation = activeOperation {
                            if let current = strongSelf.activeOperations[peerId], current === activeOperation {
                                if ForkInstrumentation.isEnabled {
                                    Logger.shared.log("SynchronizePeerReadStates", "\(peerId): operation completed \(operation)")
                                }
                                strongSelf.activeOperations.removeValue(forKey: peerId)
                                strongSelf.failureCounts.removeValue(forKey: peerId)
                                strongSelf.update()
                            }
                        }
                    }))
                }
            }
        }
    }
}

private final class SynchronizePeerReadStatesStatesContext {
    private let queue: Queue
    private let impl: QueueLocalObject<SynchronizePeerReadStatesContextImpl>
    
    init(network: Network, postbox: Postbox, stateManager: AccountStateManager) {
        self.queue = Queue()
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return SynchronizePeerReadStatesContextImpl(queue: queue, network: network, postbox: postbox, stateManager: stateManager)
        })
    }
    
    func dispose() {
        self.impl.with { impl in
            impl.dispose()
        }
    }
}

/// On the core path (the Lean sync core on) the stored operations go to the read state's machine, which runs them (M6a,
/// `syncCoreReadStateOperations`); otherwise each runs here.
func managedSynchronizePeerReadStates(network: Network, postbox: Postbox, stateManager: AccountStateManager) -> Signal<Void, NoError> {
    if stateManager.usesLeanSyncCore {
        return syncCoreReadStateOperations(postbox: postbox, stateManager: stateManager)
    }
    return Signal { _ in
        let context = SynchronizePeerReadStatesStatesContext(network: network, postbox: postbox, stateManager: stateManager)
        
        return ActionDisposable {
            context.dispose()
        }
    }
}

/// The core path's feed: each state of the synchronize-read-state table, every operation with the chat's local mark,
/// handed to the read state's machine (`AccountStateManager.showReadStates`).
private func syncCoreReadStateOperations(postbox: Postbox, stateManager: AccountStateManager) -> Signal<Void, NoError> {
    return Signal { _ in
        let disposable = (postbox.synchronizePeerReadStatesView()
        |> mapToSignal { view -> Signal<[SyncCoreReadStateSlot: SyncCoreReadStateStored], NoError> in
            let operations = view.operations
            return postbox.transaction { transaction -> [SyncCoreReadStateSlot: SyncCoreReadStateStored] in
                var stored: [SyncCoreReadStateSlot: SyncCoreReadStateStored] = [:]
                for (peerId, operation) in operations {
                    stored[SyncCoreReadStateSlot(peerId: peerId, threadId: nil)] = syncCoreStoredReadState(transaction: transaction, peerId: peerId, operation: operation)
                }
                return stored
            }
        }).start(next: { stored in
            stateManager.showReadStates(stored, threads: false)
        })
        return ActionDisposable {
            disposable.dispose()
        }
    }
}
