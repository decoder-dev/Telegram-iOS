import Foundation
import Postbox
import SwiftSignalKit
import MediaPreuploadRegistry


func localIdForResource(_ resource: MediaResource) -> Int64? {
    if let resource = resource as? LocalFileMediaResource {
        return resource.fileId
    }
    return nil
}

/// Telegram classifies round videos only for a small-part `inputFile` upload.
/// `inputFileBig` makes the server drop `round_message` and deliver a regular video.
func multipartUploadResultUsesBigFile(_ result: MultipartUploadResult) -> Bool {
    switch result {
        case .progress, .inputSecretFile:
            return false
        case let .inputFile(file):
            if case .inputFileBig = file {
                return true
            }
            return false
    }
}

func preuploadResultCanBeReused(_ result: MultipartUploadResult, forceNoBigParts: Bool) -> Bool {
    if forceNoBigParts && multipartUploadResultUsesBigFile(result) {
        return false
    }
    return true
}

private struct PreuploadKey: Hashable {
    let id: Int64
    let encrypted: Bool
}

private final class MessageMediaPreuploadManagerUploadContext {
    let disposable = MetaDisposable()
    let graceTimer = MetaDisposable()
    var progress: Float?
    var result: MultipartUploadResult?
    // nil ends the shared attempt and lets an active sender retry from its own resource.
    let subscribers = Bag<(MultipartUploadResult?) -> Void>()

    deinit {
        self.disposable.dispose()
        self.graceTimer.dispose()
    }
}

private final class MessageMediaPreuploadManagerContext {
    private let queue: Queue

    private var uploadContexts: [PreuploadKey: MessageMediaPreuploadManagerUploadContext] = [:]

    init(queue: Queue) {
        self.queue = queue

        assert(self.queue.isCurrent())
    }

    // Someone became interested again: cancel any pending grace-cancel.
    private func cancelGrace(_ context: MessageMediaPreuploadManagerUploadContext) {
        context.graceTimer.set(nil)
    }

    // Called after a holder/subscriber leaves the Bag. If no one is interested,
    // start a 1s timer; if still empty when it fires, cancel the upload and evict.
    private func scheduleGraceIfEmpty(id: PreuploadKey) {
        guard let context = self.uploadContexts[id] else {
            return
        }
        if context.subscribers.isEmpty {
            let queue = self.queue
            context.graceTimer.set((Signal<Void, NoError>.single(())
            |> delay(1.0, queue: queue)).start(next: { [weak self, weak context] in
                guard let strongSelf = self, let context, strongSelf.uploadContexts[id] === context else {
                    return
                }
                if context.subscribers.isEmpty {
                    context.disposable.dispose()
                    strongSelf.uploadContexts.removeValue(forKey: id)
                }
            }))
        }
    }

    func add(network: Network, postbox: Postbox, id: Int64, encrypt: Bool, tag: MediaResourceFetchTag?, source: Signal<EngineMediaResource.ResourceData, NoError>, onComplete: (()->Void)? = nil, forceNoBigParts: Bool = false, useLargerParts: Bool = false) -> Disposable {
        let queue = self.queue
        let id = PreuploadKey(id: id, encrypted: encrypt)
        let context: MessageMediaPreuploadManagerUploadContext
        if let existing = self.uploadContexts[id] {
            // A live (or in-grace) upload already exists for this resource: reuse it,
            // don't restart. A new holder revives a context that was in its grace window.
            context = existing
            self.cancelGrace(context)
        } else {
            context = MessageMediaPreuploadManagerUploadContext()
            self.uploadContexts[id] = context
            context.disposable.set(multipartUpload(network: network, postbox: postbox, source: .custom(source |> map { data in
                return data.mediaResourceData
            }), encrypt: encrypt, tag: tag, hintFileSize: nil, hintFileIsLarge: false, forceNoBigParts: forceNoBigParts, useLargerParts: useLargerParts).start(next: { [weak self, weak context] next in
                queue.async {
                    if let strongSelf = self, let context, strongSelf.uploadContexts[id] === context {
                        switch next {
                            case let .progress(value):
                                context.progress = value
                            default:
                                context.result = next
                                onComplete?()
                        }
                        for subscriber in context.subscribers.copyItems() {
                            subscriber(next)
                        }
                    }
                }
            }, error: { [weak self, weak context] _ in
                queue.async {
                    guard let self, let context, self.uploadContexts[id] === context else { return }
                    self.uploadContexts.removeValue(forKey: id)
                    onComplete?()
                    for subscriber in context.subscribers.copyItems() {
                        subscriber(nil)
                    }
                }
            }))
        }
        // The "need" holder occupies a Bag slot (the refcount) but ignores results.
        let index = context.subscribers.add({ _ in })
        return ActionDisposable { [weak self, weak context] in
            queue.async {
                guard let strongSelf = self, let context, strongSelf.uploadContexts[id] === context else {
                    return
                }
                context.subscribers.remove(index)
                strongSelf.scheduleGraceIfEmpty(id: id)
            }
        }
    }

    func upload(network: Network, postbox: Postbox, source: MultipartUploadSource, encrypt: Bool, tag: MediaResourceFetchTag?, hintFileSize: Int64?, hintFileIsLarge: Bool, forceNoBigParts: Bool, useLargerParts: Bool = false) -> Signal<MultipartUploadResult, MultipartUploadError> {
        let queue = self.queue
        return Signal { [weak self] subscriber in
            func startDirectUpload() -> Disposable {
                return multipartUpload(network: network, postbox: postbox, source: source, encrypt: encrypt, tag: tag, hintFileSize: hintFileSize, hintFileIsLarge: hintFileIsLarge, forceNoBigParts: forceNoBigParts, useLargerParts: useLargerParts).start(next: { next in
                    subscriber.putNext(next)
                }, error: { error in
                    subscriber.putError(error)
                }, completed: {
                    subscriber.putCompletion()
                })
            }
            if let strongSelf = self {
                if case let .resource(resource) = source, let id = localIdForResource(resource.resource).map({ PreuploadKey(id: $0, encrypted: encrypt) }), let context = strongSelf.uploadContexts[id] {
                    strongSelf.cancelGrace(context)
                    if let result = context.result {
                        if !preuploadResultCanBeReused(result, forceNoBigParts: forceNoBigParts) {
                            // Live preupload started without forceNoBigParts and finished as
                            // inputFileBig. Round videos must re-upload with small parts.
                            strongSelf.scheduleGraceIfEmpty(id: id)
                            return startDirectUpload()
                        }
                        subscriber.putNext(.progress(1.0))
                        subscriber.putNext(result)
                        subscriber.putCompletion()
                        // No Bag entry added; if nothing else is interested, resume grace.
                        strongSelf.scheduleGraceIfEmpty(id: id)
                        return EmptyDisposable
                    } else if let progress = context.progress {
                        subscriber.putNext(.progress(progress))
                    }
                    let fallback = MetaDisposable()
                    let subscriberIndex = Atomic<Int?>(value: nil)
                    let releaseFallbackSubscriber = { [weak self, weak context] in
                        queue.async {
                            guard let subscriberIndex = subscriberIndex.with({ $0 }) else {
                                return
                            }
                            if let strongSelf = self, let context, strongSelf.uploadContexts[id] === context {
                                context.subscribers.remove(subscriberIndex)
                                strongSelf.scheduleGraceIfEmpty(id: id)
                            }
                        }
                    }
                    let index = context.subscribers.add({ next in
                        guard let next else {
                            fallback.set(startDirectUpload())
                            releaseFallbackSubscriber()
                            return
                        }
                        if !preuploadResultCanBeReused(next, forceNoBigParts: forceNoBigParts) {
                            fallback.set(startDirectUpload())
                            releaseFallbackSubscriber()
                            return
                        }
                        subscriber.putNext(next)
                        switch next {
                            case .inputFile, .inputSecretFile:
                                subscriber.putCompletion()
                            case .progress:
                                break
                        }
                    })
                    let _ = subscriberIndex.swap(index)
                    return ActionDisposable { [weak self, weak context] in
                        fallback.dispose()
                        queue.async {
                            if let strongSelf = self, let context, strongSelf.uploadContexts[id] === context {
                                context.subscribers.remove(index)
                                strongSelf.scheduleGraceIfEmpty(id: id)
                            }
                        }
                    }
                } else {
                    return startDirectUpload()
                }
            } else {
                subscriber.putError(.generic)
                return EmptyDisposable
            }
        } |> runOn(self.queue)
    }
}

final class MessageMediaPreuploadManager {
    private let impl: QueueLocalObject<MessageMediaPreuploadManagerContext>

    /// Media-level pre-upload: keyed by `MediaId`, parks a CLOUD `EngineMedia`.
    /// Sits above `impl`'s byte-level contexts — a media context's byte step goes through
    /// `upload(...)`, so the two share one transfer wherever `localIdForResource` resolves.
    let mediaRegistry: PreuploadRegistry<MediaId, EngineMedia>

    init() {
        let queue = Queue()
        self.impl = QueueLocalObject<MessageMediaPreuploadManagerContext>(queue: queue, generate: {
            return MessageMediaPreuploadManagerContext(queue: queue)
        })
        self.mediaRegistry = PreuploadRegistry<MediaId, EngineMedia>(scheduler: QueuePreuploadScheduler(queue: queue))
    }

    @discardableResult
    func add(network: Network, postbox: Postbox, id: Int64, encrypt: Bool, tag: MediaResourceFetchTag?, source: Signal<EngineMediaResource.ResourceData, NoError>, onComplete:(()->Void)? = nil, forceNoBigParts: Bool = false, useLargerParts: Bool = false) -> Disposable {
        let disposable = MetaDisposable()
        self.impl.with { context in
            disposable.set(context.add(network: network, postbox: postbox, id: id, encrypt: encrypt, tag: tag, source: source, onComplete: onComplete, forceNoBigParts: forceNoBigParts, useLargerParts: useLargerParts))
        }
        return disposable
    }

    func upload(network: Network, postbox: Postbox, source: MultipartUploadSource, encrypt: Bool, tag: MediaResourceFetchTag?, hintFileSize: Int64?, hintFileIsLarge: Bool, forceNoBigParts: Bool, useLargerParts: Bool = false) -> Signal<MultipartUploadResult, MultipartUploadError> {
        return Signal<Signal<MultipartUploadResult, MultipartUploadError>, MultipartUploadError> { subscriber in
            self.impl.with { context in
                subscriber.putNext(context.upload(network: network, postbox: postbox, source: source, encrypt: encrypt, tag: tag, hintFileSize: hintFileSize, hintFileIsLarge: hintFileIsLarge, forceNoBigParts: forceNoBigParts, useLargerParts: useLargerParts))
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
        |> switchToLatest
    }
}
