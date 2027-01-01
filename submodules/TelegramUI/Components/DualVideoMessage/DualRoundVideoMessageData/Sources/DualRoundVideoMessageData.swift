import Foundation
import TelegramCore
import DualRoundVideoModel

public extension TelegramMediaVideoDisplayMetadata {
    /// The events as the file's attribute keeps them.
    init(_ events: [DualRoundVideoDisplayEvent]) {
        self.init(events: events.map { event in
            let data: TelegramMediaVideoDisplayMetadata.Data
            switch event.data {
            case let .trackMap(primary, secondary):
                data = .trackMap(primary: Rect(primary), secondary: secondary.map(Rect.init))
            case let .layout(swapped, pip):
                data = .layout(swapped: swapped, pip: pip)
            case let .shape(shape):
                data = .shape(Shape(shape))
            case let .pipMove(x, y):
                data = .pipMove(x: x, y: y)
            case let .pipCorner(left, bottom):
                data = .pipCorner(left: left, bottom: bottom)
            }
            return Event(pts: event.pts, isInstant: event.isInstant, data: data)
        })
    }
}

/// Nil is reserved for an ordinary file. For an unknown or ambiguous composition, no crop is trusted.
private var unavailableDisplayLayout: DualRoundVideoMessageLayout {
    return .failed(DualRoundVideoDisplayEvents(events: [], frameWidth: 1, frameHeight: 1, duration: 0))
}

private struct VideoAttributeInfo {
    var duration: Double
    var width: Int
    var height: Int
    var isRound: Bool
    var metadata: TelegramMediaVideoDisplayMetadata?
}

private func videoAttributes(_ file: TelegramMediaFile) -> [VideoAttributeInfo] {
    return file.attributes.compactMap { attribute in
        guard case let .Video(duration, size, flags, _, _, _, metadata) = attribute else { return nil }
        return VideoAttributeInfo(duration: duration, width: Int(size.width), height: Int(size.height), isRound: flags.contains(.instantRoundVideo), metadata: metadata)
    }
}

/// Check the *whole* list before consulting the convenient first-video/round getters.
/// A second video attribute or a marker on a non-round/video-sticker/animated/audio file is not a
/// round-video representation this build can safely present. Even a plausible rect must be hidden.
private func isUnambiguousRound(_ file: TelegramMediaFile, _ descriptors: [VideoAttributeInfo]) -> Bool {
    return descriptors.count == 1 && descriptors[0].isRound && !file.isSticker && !file.isVideoSticker && !file.isAnimated && !file.isVoice && !file.isMusic
}

/// For message-only callers, such as geometry, enforce exactly one selected marked video (or an
/// unambiguous legacy local video); never apply one attachment's metadata to a different file.
public func dualRoundVideoMessageLayout(of message: EngineMessage) -> DualRoundVideoMessageLayout? {
    let files = message.media.compactMap { $0 as? TelegramMediaFile }
    let marked = files.filter { VideoRawExportPolicy.requiresComposition($0) }
    if marked.count == 1 {
        return dualRoundVideoMessageLayout(of: marked[0], in: message)
    } else if marked.count > 1 {
        return unavailableDisplayLayout
    }
    if VideoRawExportPolicy.hasLegacyMarker(message.attributes) {
        if files.count == 1 {
            return dualRoundVideoMessageLayout(of: files[0], in: message)
        }
        // No usable file was selected for this layout.
        return unavailableDisplayLayout
    }
    // Nested media wrappers can carry a marked file too. No untrusted raw fallback.
    return VideoRawExportPolicy.requiresComposition(message._asMessage()) ? unavailableDisplayLayout : nil
}

public func dualRoundVideoMessageLayout(of file: TelegramMediaFile, in message: EngineMessage?) -> DualRoundVideoMessageLayout? {
    let descriptors = videoAttributes(file)
    if descriptors.contains(where: { $0.metadata != nil }) {
        guard isUnambiguousRound(file, descriptors), let metadata = descriptors[0].metadata,
              !metadata.isMalformed, !metadata.events.isEmpty, metadata.events.count <= DualRoundVideoDisplayEncoding.maxEvents else {
            return unavailableDisplayLayout
        }
        let attr = descriptors[0]
        let events = DualRoundVideoDisplayEvents(events: metadata.events.map(DualRoundVideoDisplayEvent.init), frameWidth: attr.width, frameHeight: attr.height, duration: attr.duration)
        if case .valid = events.check() { return .events(events) }
        return .failed(events)
    }

    // A pre-wire entry is attached to one exact local round video. Reject duplicates, quotes
    // that refer to another file, and alternative/nested representations without their own map.
    if let message, VideoRawExportPolicy.hasLegacyMarker(message.attributes) {
        let files = message.media.compactMap { $0 as? TelegramMediaFile }
        guard files.count == 1, files[0].fileId == file.fileId, files[0].resource.id == file.resource.id,
              isUnambiguousRound(file, descriptors) else { return unavailableDisplayLayout }
        let entries = message.attributes.compactMap { ($0 as? DerivedDataMessageAttribute)?.data[DualRoundVideoMetadata.derivedDataKey] }
        guard entries.count == 1, var metadata = DualRoundVideoMetadata.decodeIfSupported(entries[0].data) else {
            return unavailableDisplayLayout
        }
        metadata.reactions = []
        return .recorded(metadata)
    }
    if VideoRawExportPolicy.requiresComposition(file) || (message.map { VideoRawExportPolicy.requiresComposition($0._asMessage()) } ?? false) {
        return unavailableDisplayLayout
    }
    return nil
}

public extension DualRoundVideoDisplayEvents {
    /// A supplied layout's event table is meaningful only for a single, unambiguous video descriptor.
    init?(_ value: TelegramMediaVideoDisplayMetadata, file: TelegramMediaFile) {
        let descriptors = videoAttributes(file)
        guard isUnambiguousRound(file, descriptors), !value.isMalformed, !value.events.isEmpty,
              value.events.count <= DualRoundVideoDisplayEncoding.maxEvents else { return nil }
        let attr = descriptors[0]
        self.init(events: value.events.map(DualRoundVideoDisplayEvent.init), frameWidth: attr.width, frameHeight: attr.height, duration: attr.duration)
    }
}

private extension TelegramMediaVideoDisplayMetadata.Rect {
    init(_ rect: DualRoundVideoDisplayRect) {
        self.init(x: rect.x, y: rect.y, w: rect.w, h: rect.h)
    }
}

private extension TelegramMediaVideoDisplayMetadata.Shape {
    init(_ shape: DualRoundVideoShape) {
        switch shape {
        case .circle:
            self = .circle
        case .heart:
            self = .heart
        case .hexagon:
            self = .hexagon
        case .squircle:
            self = .squircle
        }
    }
}

private extension DualRoundVideoDisplayEvent {
    init(_ event: TelegramMediaVideoDisplayMetadata.Event) {
        func rect(_ rect: TelegramMediaVideoDisplayMetadata.Rect) -> DualRoundVideoDisplayRect {
            return DualRoundVideoDisplayRect(x: rect.x, y: rect.y, w: rect.w, h: rect.h)
        }
        let data: DualRoundVideoDisplayEvent.Data
        switch event.data {
        case let .trackMap(primary, secondary):
            data = .trackMap(primary: rect(primary), secondary: secondary.map(rect))
        case let .layout(swapped, pip):
            data = .layout(swapped: swapped, pip: pip)
        case let .shape(shape):
            switch shape {
            case .circle:
                data = .shape(.circle)
            case .heart:
                data = .shape(.heart)
            case .hexagon:
                data = .shape(.hexagon)
            case .squircle:
                data = .shape(.squircle)
            }
        case let .pipMove(x, y):
            data = .pipMove(x: x, y: y)
        case let .pipCorner(left, bottom):
            data = .pipCorner(left: left, bottom: bottom)
        }
        self.init(pts: event.pts, isInstant: event.isInstant, data: data)
    }
}
