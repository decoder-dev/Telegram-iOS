import Foundation
import UIKit
import AVFoundation
import Display
import TelegramCore
import AccountContext
import MediaResources
import DualRoundVideoFile
import DualRoundVideoModel
import DualRoundVideoMessageData

/// Where `makeMessage` puts the file and its pictures: the account's media box (a test records the calls instead).
protocol DualVideoMessageResourceStore {
    func moveResourceData(id: EngineMediaResource.Id, fromTempPath: String)
    func storeResourceData(id: EngineMediaResource.Id, data: Data)
    func storeCachedRepresentation(resource: EngineMediaResource, representation: EngineMediaResourceRepresentation, data: Data)
}

private struct EngineResourceStore: DualVideoMessageResourceStore {
    let resources: TelegramEngine.Resources

    func moveResourceData(id: EngineMediaResource.Id, fromTempPath: String) {
        self.resources.moveResourceData(id: id, fromTempPath: fromTempPath)
    }

    func storeResourceData(id: EngineMediaResource.Id, data: Data) {
        self.resources.storeResourceData(id: id, data: data)
    }

    func storeCachedRepresentation(resource: EngineMediaResource, representation: EngineMediaResourceRepresentation, data: Data) {
        self.resources.storeCachedRepresentation(resource: resource, representation: representation, data: data)
    }
}

/// Stage only a cloned temp file and the bounded previews. No account resource is
/// published during slow AVFoundation decoding/encoding. The main-queue owner check,
/// resource handoff and enqueue callback form one non-suspending operation.
private final class PendingCameraResources: DualVideoMessageResourceStore {
    private var files: [(EngineMediaResource.Id, String)] = []
    private var thumbnails: [(EngineMediaResource.Id, Data)] = []
    private var representations: [(EngineMediaResource, EngineMediaResourceRepresentation, Data)] = []

    func moveResourceData(id: EngineMediaResource.Id, fromTempPath: String) { self.files.append((id, fromTempPath)) }
    func storeResourceData(id: EngineMediaResource.Id, data: Data) { self.thumbnails.append((id, data)) }
    func storeCachedRepresentation(resource: EngineMediaResource, representation: EngineMediaResourceRepresentation, data: Data) { self.representations.append((resource, representation, data)) }
    func publish(to store: DualVideoMessageResourceStore) {
        for (id, path) in self.files { store.moveResourceData(id: id, fromTempPath: path) }
        self.files.removeAll()
        for (id, data) in self.thumbnails { store.storeResourceData(id: id, data: data) }
        for (r, rep, data) in self.representations { store.storeCachedRepresentation(resource: r, representation: rep, data: data) }
    }
    deinit { for (_, path) in self.files { try? FileManager.default.removeItem(atPath: path) } }
}

/// A recorded dual round video as a message: the side-by-side `.mp4` as a round video whose video attribute carries
/// the layout as the server's display metadata (layer 239), which every device draws the message from.
public enum DualVideoMessageEnqueue {
    public static func messageAttributes(isViewOnce: Bool) -> [EngineMessage.Attribute] {
        var attributes: [EngineMessage.Attribute] = []
        if isViewOnce {
            attributes.append(AutoremoveTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: nil))
        }
        return attributes
    }

    /// The message for a recorded file, off the main queue. The recorder's own file (`isFinished` false: a single part,
    /// untrimmed) is finished for sending first (`DualRoundVideoFileFinisher`: fast start), into a file of its own; should
    /// that fail, the recorder's file goes as it is. Then the drawn preview, the sent file's side track and video
    /// timescale (the display metadata is measured against them; without either it fails closed), then
    /// `makeMessage`. The file at `fileURL` stays where it is (its owner removes it). Nil when the file has no video
    /// track.
    static func prepareMessage(context: AccountContext, fileURL: URL, isFinished: Bool, metadata: DualRoundVideoMetadata, isViewOnce: Bool, ownerPermits: @escaping @MainActor () -> Bool, destinationPermits: @escaping @MainActor () -> Bool, publish: @escaping @MainActor (EnqueueMessage) -> Void) async -> Bool {
        guard BananaDualVideoCapturePolicy.rawAtlasDeliveryVerified,
              DualVideoMessageAvailability.isRecordingEnabled(context: context) else { return false }
        var sentURL = fileURL
        var finishedURL: URL?
        if !isFinished {
            let url = fileURL.deletingLastPathComponent().appendingPathComponent("dual-round-\(UUID().uuidString).mp4")
            do {
                try await DualRoundVideoFileFinisher.finish(AVURLAsset(url: fileURL), timeRange: nil, to: url)
                sentURL = url
                finishedURL = url
            } catch {
                try? FileManager.default.removeItem(at: url)
            }
        }
        // Production microphone authorization does not guarantee audio was actually captured.
        let asset = AVURLAsset(url: sentURL)
        guard let audio = try? await asset.loadTracks(withMediaType: .audio), !audio.isEmpty else {
            if let finishedURL { try? FileManager.default.removeItem(at: finishedURL) }
            return false
        }
        let previewImage = await DualRoundVideoPreviewImage.make(fileURL: sentURL, metadata: metadata)
        let sides = await DualRoundVideoFileReader.sides(of: sentURL)
        let timescale = await DualRoundVideoFileReader.videoTimescale(of: sentURL)
        if sides == nil || timescale == nil {
            Logger.shared.log("DualVideoMessageCamera", "cannot send without display metadata: side track \(sides == nil ? "missing" : "read"), video timescale \(timescale.flatMap { "\($0)" } ?? "missing")")
        }
        let staged = PendingCameraResources()
        let message = self.makeMessage(resources: staged, fileURL: sentURL, metadata: metadata, sides: sides, timescale: timescale, previewImage: previewImage, isViewOnce: isViewOnce)
        if let finishedURL {
            // The media box has its copy.
            try? FileManager.default.removeItem(at: finishedURL)
        }
        guard let message else { return false }
        return await MainActor.run {
            guard ownerPermits(), DualVideoMessageAvailability.isRecordingEnabled(context: context) else { return false }
            let now = DualVideoMessageFeatures.current(context: context, isDualSupported: AVCaptureMultiCamSession.isMultiCamSupported)

            return BananaCaptureOwnerLease.publishIfAllowed(owner: ownerPermits(), destination: destinationPermits(), content: now.permitsRecording(metadata)) {
                staged.publish(to: EngineResourceStore(resources: context.engine.resources))
                publish(message)
            }
        }
    }

    /// Puts a copy of the file at `fileURL` into the media box and builds the message; nil when the file has no video
    /// track. `previewImage` (`DualRoundVideoPreviewImage`, the message drawn at its start) is its thumbnail (which the
    /// server drops) and the drawn start the chat's preview and the chat list show while the message is sent
    /// (`CachedDualRoundVideoStartRepresentation`, on the local file only: it does not follow the message to its cloud
    /// id). The video's first frame is left to be made from the file, its two sides. The file itself
    /// stays where it is: the screen's preview plays it until the screen has gone, and its owner removes it then.
    /// (Should the copy fail, no message is made.) `sides` and `timescale` are the file's own
    /// (`DualRoundVideoFileReader`): the video attribute's display metadata is `metadata` against them, no message without
    /// either.
    static func makeMessage(resources: DualVideoMessageResourceStore, fileURL: URL, metadata: DualRoundVideoMetadata, sides: DualRoundVideoSideTimeline?, timescale: Int32?, previewImage: UIImage?, isViewOnce: Bool) -> EnqueueMessage? {
        let asset = AVURLAsset(url: fileURL)
        guard let track = asset.tracks(withMediaType: .video).first else {
            return nil
        }
        // Never enqueue a raw multi-picture atlas without its interpretation. Check before
        // writing anything into the media box; if a copy fails, the user's original stays put.
        guard let sides, let timescale, timescale > 0,
              metadata.duration.isFinite, metadata.duration > 0,
              let events = DualRoundVideoDisplayEncoding.events(of: metadata, sides: sides, timescale: timescale),
              !events.isEmpty, events.count <= DualRoundVideoDisplayEncoding.maxEvents else { return nil }
        let displayMetadata = TelegramMediaVideoDisplayMetadata(events)
        let naturalSize = track.naturalSize
        guard naturalSize.width.isFinite, naturalSize.height.isFinite,
              naturalSize.width >= 1, naturalSize.height >= 1,
              naturalSize.width <= 16384, naturalSize.height <= 16384 else { return nil }
        let dimensions = PixelDimensions(width: Int32(naturalSize.width.rounded()), height: Int32(naturalSize.height.rounded()))
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value

        // A clone on the same volume: no time, no space.
        let copyURL = fileURL.deletingLastPathComponent().appendingPathComponent("send-\(Int64.random(in: 1 ... Int64.max)).mp4")
        do {
            try FileManager.default.copyItem(at: fileURL, to: copyURL)
        } catch {
            try? FileManager.default.removeItem(at: copyURL)
            return nil
        }
        let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
        resources.moveResourceData(id: EngineMediaResource.Id(resource.id), fromTempPath: copyURL.path)

        var previewRepresentations: [TelegramMediaImageRepresentation] = []
        if let previewImage {
            let thumbnailResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
            let pixelSize = CGSize(width: previewImage.size.width * previewImage.scale, height: previewImage.size.height * previewImage.scale)
            let thumbnailSize = pixelSize.aspectFitted(CGSize(width: 320.0, height: 320.0))
            if let thumbnailData = self.scaled(previewImage, to: thumbnailSize).jpegData(compressionQuality: 0.4) {
                resources.storeResourceData(id: EngineMediaResource.Id(thumbnailResource.id), data: thumbnailData)
                previewRepresentations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(thumbnailSize), resource: thumbnailResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
            }
            // Under its own key only. The first frame's is the file's whole frame, which the previews cut (any device
            // makes it from the file), and the one picture TelegramCore carries to the sent file's cloud id
            // (`applyMediaResourceChanges`): a drawn start there was cut as a whole frame once the message was sent.
            if let drawnStartData = previewImage.jpegData(compressionQuality: 0.7) {
                resources.storeCachedRepresentation(resource: EngineMediaResource(resource), representation: CachedDualRoundVideoStartRepresentation(), data: drawnStartData)
            }
        }

        let media = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)), partialReference: nil, resource: resource, previewRepresentations: previewRepresentations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: fileSize, attributes: [.FileName(fileName: "video.mp4"), .Video(duration: metadata.duration, size: dimensions, flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil, displayMetadata: displayMetadata)], alternativeRepresentations: [])
        return .message(text: "", attributes: self.messageAttributes(isViewOnce: isViewOnce), inlineStickers: [:], mediaReference: .standalone(media: media), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
    }

    private static func scaled(_ image: UIImage, to size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: CGPoint(), size: size))
        }
    }
}
