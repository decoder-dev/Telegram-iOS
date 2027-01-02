import Foundation
import Postbox
internal import TelegramApi
import SwiftSignalKit
import Emoji

public enum EnqueueMessageGrouping {
    case none
    case auto
}

public enum EngineMessageReplyInnerSubject: Codable, Equatable {
    case todoItem(Int32)
    case pollOption(Data)

    private enum CodingKeys: String, CodingKey {
        case type = "t"
        case value = "v"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(Int32.self, forKey: .type)
        switch type {
        case 0:
            self = .todoItem(try container.decode(Int32.self, forKey: .value))
        case 1:
            self = .pollOption(try container.decode(Data.self, forKey: .value))
        default:
            self = .todoItem(try container.decode(Int32.self, forKey: .value))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .todoItem(id):
            try container.encode(Int32(0), forKey: .type)
            try container.encode(id, forKey: .value)
        case let .pollOption(data):
            try container.encode(Int32(1), forKey: .type)
            try container.encode(data, forKey: .value)
        }
    }
}

public struct EngineMessageReplyQuote: Codable, Equatable {
    private enum CodingKeys: String, CodingKey {
        case text = "t"
        case entities = "e"
        case media = "m"
        case offset = "o"
        case richText = "r"
    }
    
    public var text: String
    public var offset: Int?
    public var entities: [MessageTextEntity]
    public var media: Media?
    /// The fragments of a quote of a rich message, one per quoted text node, as sent in
    /// `quote_rich`. `text` and `entities` are then their flat form (`richReplyQuoteTextAndEntities`),
    /// which is what every display and search path reads.
    public var richText: [RichText]?
    
    public init(text: String, offset: Int?, entities: [MessageTextEntity], media: Media?, richText: [RichText]? = nil) {
        if text.isEmpty, let richText {
            let flat = richReplyQuoteTextAndEntities(richText)
            self.text = flat.text
            self.entities = entities.isEmpty ? flat.entities : entities
        } else {
            self.text = text
            self.entities = entities
        }
        self.offset = offset
        self.media = media
        self.richText = richText
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        self.text = try container.decode(String.self, forKey: .text)
        self.offset = (try container.decodeIfPresent(Int32.self, forKey: .offset)).flatMap(Int.init)
        self.entities = try container.decode([MessageTextEntity].self, forKey: .entities)
        
        if let mediaData = try container.decodeIfPresent(Data.self, forKey: .media) {
            self.media = PostboxDecoder(buffer: MemoryBuffer(data: mediaData)).decodeRootObject() as? Media
        } else {
            self.media = nil
        }
        
        if let richTextData = try container.decodeIfPresent(Data.self, forKey: .richText) {
            let richText = PostboxDecoder(buffer: MemoryBuffer(data: richTextData)).decodeObjectArrayWithDecoderForKey("f") as [RichText]
            // Older beta builds stored fragments under "r". Keep the plain quote text when no fragments can be read.
            self.richText = richText.isEmpty ? nil : richText
        } else {
            self.richText = nil
        }
        if self.text.isEmpty, let richText = self.richText {
            let flat = richReplyQuoteTextAndEntities(richText)
            self.text = flat.text
            if self.entities.isEmpty {
                self.entities = flat.entities
            }
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        
        try container.encode(self.text, forKey: .text)
        try container.encodeIfPresent(self.offset.flatMap(Int32.init(clamping:)), forKey: .offset)
        try container.encode(self.entities, forKey: .entities)
        if let media = self.media {
            let mediaEncoder = PostboxEncoder()
            mediaEncoder.encodeRootObject(media)
            try container.encode(mediaEncoder.makeData(), forKey: .media)
        }
        if let richText = self.richText {
            let richTextEncoder = PostboxEncoder()
            richTextEncoder.encodeObjectArray(richText, forKey: "f")
            try container.encode(richTextEncoder.makeData(), forKey: .richText)
        }
    }
    
    public static func ==(lhs: EngineMessageReplyQuote, rhs: EngineMessageReplyQuote) -> Bool {
        if lhs.text != rhs.text {
            return false
        }
        if lhs.offset != rhs.offset {
            return false
        }
        if lhs.entities != rhs.entities {
            return false
        }
        if lhs.richText != rhs.richText {
            return false
        }
        if let lhsMedia = lhs.media, let rhsMedia = rhs.media {
            if !lhsMedia.isEqual(to: rhsMedia) {
                return false
            }
        } else {
            if (lhs.media == nil) != (rhs.media == nil) {
                return false
            }
        }
        return true
    }
}

public struct EngineMessageReplySubject: Codable, Equatable {
    public var messageId: EngineMessage.Id
    public var quote: EngineMessageReplyQuote?
    public var innerSubject: EngineMessageReplyInnerSubject?
    
    public init(messageId: EngineMessage.Id, quote: EngineMessageReplyQuote?, innerSubject: EngineMessageReplyInnerSubject?) {
        self.messageId = messageId
        self.quote = quote
        self.innerSubject = innerSubject
    }
}

/// The reply a resend asks for: the stored attribute's, keeping its quote only if the original asked
/// for one. A cross-chat reply stores the replied message's text as a display-only quote
/// (`isQuote == false`), which the original send never sent.
func resentReplySubject(_ attribute: ReplyMessageAttribute) -> EngineMessageReplySubject {
    return EngineMessageReplySubject(messageId: attribute.messageId, quote: attribute.isQuote ? attribute.quote : nil, innerSubject: attribute.innerSubject)
}

public enum EnqueueMessage {
    case message(text: String, attributes: [MessageAttribute], inlineStickers: [MediaId: Media], mediaReference: AnyMediaReference?, threadId: Int64?, replyToMessageId: EngineMessageReplySubject?, replyToStoryId: StoryId?, localGroupingKey: Int64?, correlationId: Int64?, bubbleUpEmojiOrStickersets: [ItemCollectionId])
    case forward(source: MessageId, threadId: Int64?, grouping: EnqueueMessageGrouping, attributes: [MessageAttribute], correlationId: Int64?)
    
    public func withUpdatedReplyToMessageId(_ replyToMessageId: EngineMessageReplySubject?) -> EnqueueMessage {
        switch self {
        case let .message(text, attributes, inlineStickers, mediaReference, threadId, _, replyToStoryId, localGroupingKey, correlationId, bubbleUpEmojiOrStickersets):
            return .message(text: text, attributes: attributes, inlineStickers: inlineStickers, mediaReference: mediaReference, threadId: threadId, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, localGroupingKey: localGroupingKey, correlationId: correlationId, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets)
        case .forward:
            return self
        }
    }
    
    public func withUpdatedReplyToStoryId(_ replyToStoryId: StoryId?) -> EnqueueMessage {
        switch self {
        case let .message(text, attributes, inlineStickers, mediaReference, threadId, replyToMessageId, _, localGroupingKey, correlationId, bubbleUpEmojiOrStickersets):
            return .message(text: text, attributes: attributes, inlineStickers: inlineStickers, mediaReference: mediaReference, threadId: threadId, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, localGroupingKey: localGroupingKey, correlationId: correlationId, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets)
        case .forward:
            return self
        }
    }
    
    public func withUpdatedAttributes(_ f: ([MessageAttribute]) -> [MessageAttribute]) -> EnqueueMessage {
        switch self {
        case let .message(text, attributes, inlineStickers, mediaReference, threadId: threadId, replyToMessageId, replyToStoryId, localGroupingKey, correlationId, bubbleUpEmojiOrStickersets):
            return .message(text: text, attributes: f(attributes), inlineStickers: inlineStickers, mediaReference: mediaReference, threadId: threadId, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, localGroupingKey: localGroupingKey, correlationId: correlationId, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets)
        case let .forward(source, threadId, grouping, attributes, correlationId):
            return .forward(source: source, threadId: threadId, grouping: grouping, attributes: f(attributes), correlationId: correlationId)
        }
    }
    
    public func withUpdatedGroupingKey(_ f: (Int64?) -> Int64?) -> EnqueueMessage {
        switch self {
        case let .message(text, attributes, inlineStickers, mediaReference, threadId, replyToMessageId, replyToStoryId, localGroupingKey, correlationId, bubbleUpEmojiOrStickersets):
            return .message(text: text, attributes: attributes, inlineStickers: inlineStickers, mediaReference: mediaReference, threadId: threadId, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, localGroupingKey: f(localGroupingKey), correlationId: correlationId, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets)
        case .forward:
            return self
        }
    }

    public func withUpdatedCorrelationId(_ value: Int64?) -> EnqueueMessage {
        switch self {
        case let .message(text, attributes, inlineStickers, mediaReference, threadId, replyToMessageId, replyToStoryId, localGroupingKey, _, bubbleUpEmojiOrStickersets):
            return .message(text: text, attributes: attributes, inlineStickers: inlineStickers, mediaReference: mediaReference, threadId: threadId, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, localGroupingKey: localGroupingKey, correlationId: value, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets)
        case let .forward(source, threadId, grouping, attributes, _):
            return .forward(source: source, threadId: threadId, grouping: grouping, attributes: attributes, correlationId: value)
        }
    }
    
    public func withUpdatedThreadId(_ threadId: Int64?) -> EnqueueMessage {
        switch self {
        case let .message(text, attributes, inlineStickers, mediaReference, _, replyToMessageId, replyToStoryId, localGroupingKey, correlationId, bubbleUpEmojiOrStickersets):
            return .message(text: text, attributes: attributes, inlineStickers: inlineStickers, mediaReference: mediaReference, threadId: threadId, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, localGroupingKey: localGroupingKey, correlationId: correlationId, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets)
        case let .forward(source, _, grouping, attributes, correlationId):
            return .forward(source: source, threadId: threadId, grouping: grouping, attributes: attributes, correlationId: correlationId)
        }
    }
    
    public var groupingKey: Int64? {
        if case let .message(_, _, _, _, _, _, _, localGroupingKey, _, _) = self {
            return localGroupingKey
        } else {
            return nil
        }
    }
    
    public var attributes: [MessageAttribute] {
        switch self {
        case let .message(_, attributes, _, _, _, _, _, _, _, _):
            return attributes
        case let .forward(_, _, _, attributes, _):
            return attributes
        }
    }
}

private extension EnqueueMessage {
    var correlationId: Int64? {
        switch self {
        case let .message(_, _, _, _, _, _, _, _, correlationId, _):
            return correlationId
        case let .forward(_, _, _, _, correlationId):
            return correlationId
        }
    }
    
    var bubbleUpEmojiOrStickersets: [ItemCollectionId] {
        switch self {
        case let .message(_, _, _, _, _, _, _, _, _, bubbleUpEmojiOrStickersets):
            return bubbleUpEmojiOrStickersets
        case .forward:
            return []
        }
    }
}

/// A forward's local echo of `media` (widget-sandbox v0.2, design §4 call 10): a widget as the copy the server will make
/// (`TelegramMediaWidget.forwardedCopy`), anything else as it is.
func forwardedMediaForLocalEcho(_ media: Media) -> Media {
    if let widget = media as? TelegramMediaWidget {
        return widget.forwardedCopy()
    }
    return media
}

/// Whether a forward keeps its sender's header even under "hide sender names" (widget-sandbox v0.2, tgw-format.md: a
/// widget is never forwarded without its author; the server keeps the header): a message with a widget.
func forwardKeepsSenderHeader(media: [Media]) -> Bool {
    return media.contains(where: { $0 is TelegramMediaWidget })
}

func augmentMediaWithReference(_ mediaReference: AnyMediaReference) -> Media {
    if let file = mediaReference.media as? TelegramMediaFile {
        if file.partialReference != nil {
            return file
        } else {
            return file.withUpdatedPartialReference(mediaReference.partial)
        }
    } else if let image = mediaReference.media as? TelegramMediaImage {
        if image.partialReference != nil {
            return image
        } else {
            return image.withUpdatedPartialReference(mediaReference.partial)
        }
    } else {
        return mediaReference.media
    }
}

private func convertForwardedMediaForSecretChat(_ media: Media) -> Media {
    if let file = media as? TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)), partialReference: file.partialReference, resource: file.resource, previewRepresentations: file.previewRepresentations, videoThumbnails: file.videoThumbnails, immediateThumbnailData: file.immediateThumbnailData, mimeType: file.mimeType, size: file.size, attributes: file.attributes, alternativeRepresentations: [])
    } else if let image = media as? TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: Int64.min ... Int64.max)), representations: image.representations, immediateThumbnailData: image.immediateThumbnailData, reference: image.reference, partialReference: image.partialReference, flags: [])
    } else {
        return media
    }
}

/// AyuForward: remap to local MediaIds and strip cloud photo/document reuse hooks so PendingMessageManager
/// actually re-uploads instead of calling inputMediaPhoto/Document with the noforwards source ids.
/// Prefer a zero-copy `LocalFileReferenceMediaResource` over sync `copyResourceData` inside the Postbox write.
private func convertMediaForAyuForward(_ media: Media, mediaBox: MediaBox) -> Media {
    if let file = media as? TelegramMediaFile {
        let resource: TelegramMediaResource
        // One size for both. The filesystem fallback used to be handed to the resource while the
        // file below kept `file.size`, so a file that arrived without a size produced a resource
        // that knew how big it was and a TelegramMediaFile that did not.
        var resolvedSize = file.size
        if let path = mediaBox.completedResourcePath(file.resource) {
            resolvedSize = file.size ?? ((try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value)
            resource = LocalFileReferenceMediaResource(
                localFilePath: path,
                randomId: Int64.random(in: Int64.min ... Int64.max),
                isUniquelyReferencedTemporaryFile: false,
                size: resolvedSize
            )
        } else {
            resource = file.resource
        }
        return TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)),
            partialReference: nil,
            resource: resource,
            previewRepresentations: file.previewRepresentations,
            videoThumbnails: file.videoThumbnails,
            immediateThumbnailData: file.immediateThumbnailData,
            mimeType: file.mimeType,
            size: resolvedSize,
            attributes: file.attributes,
            alternativeRepresentations: []
        )
    } else if let image = media as? TelegramMediaImage {
        let representations: [TelegramMediaImageRepresentation] = image.representations.map { representation in
            if let path = mediaBox.completedResourcePath(representation.resource) {
                let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
                let localResource = LocalFileReferenceMediaResource(
                    localFilePath: path,
                    randomId: Int64.random(in: Int64.min ... Int64.max),
                    isUniquelyReferencedTemporaryFile: false,
                    size: size
                )
                return TelegramMediaImageRepresentation(
                    dimensions: representation.dimensions,
                    resource: localResource,
                    progressiveSizes: representation.progressiveSizes,
                    immediateThumbnailData: representation.immediateThumbnailData,
                    hasVideo: representation.hasVideo,
                    isPersonal: representation.isPersonal
                )
            } else {
                return representation
            }
        }
        return TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: Int64.min ... Int64.max)),
            representations: representations,
            videoRepresentations: image.videoRepresentations,
            immediateThumbnailData: image.immediateThumbnailData,
            reference: nil,
            partialReference: nil,
            // The Live Photo flag and its paired video travel with the copy: an AyuForward of a live
            // photo arrived as a plain still.
            flags: image.flags,
            video: image.video.flatMap { convertMediaForAyuForward($0, mediaBox: mediaBox) as? TelegramMediaFile }
        )
    } else {
        return media
    }
}

/// Cloud messages that cannot use `messages.forwardMessages` and must be re-uploaded as new content.
private func messageNeedsAyuForwardReupload(_ message: Message, transaction: Transaction) -> Bool {
    guard ForkAyuForwardSettings.enabled else {
        return false
    }
    if message.isCopyProtected() || message.isLocallyDeleted || message.containsSecretMedia {
        return true
    }
    // 1:1 "restrict saving content" lives on CachedUserData, not on Message.flags / group/channel
    // flags — `Message.isCopyProtected()` does not see it. Without this gate the UI still offers
    // Forward (AyuForward on) but enqueue keeps a vanilla `.forward` that the server rejects.
    if message.id.peerId.namespace == Namespaces.Peer.CloudUser,
       let cached = transaction.getPeerCachedData(peerId: message.id.peerId) as? CachedUserData,
       cached.flags.contains(.copyProtectionEnabled) || cached.flags.contains(.myCopyProtectionEnabled) {
        return true
    }
    // View-once / ≤60s self-destruct (including text-only) — server rejects vanilla forward.
    if let timeout = message.minAutoremoveOrClearTimeout, timeout <= 60 || timeout == viewOnceTimeout {
        return true
    }
    return false
}

private func filterMessageAttributesForOutgoingMessage(_ attributes: [MessageAttribute]) -> [MessageAttribute] {
    return attributes.filter { attribute in
        switch attribute {
        case _ as TextEntitiesMessageAttribute:
            return true
        case _ as RichTextMessageAttribute:
            return true
        case _ as InlineBotMessageAttribute:
            return true
        case _ as OutgoingMessageInfoAttribute:
            return false
        case _ as OutgoingContentInfoMessageAttribute:
            return true
        case _ as ReplyMarkupMessageAttribute:
            return true
        case _ as OutgoingChatContextResultMessageAttribute:
            return true
        case _ as AutoremoveTimeoutMessageAttribute:
            return true
        case _ as NotificationInfoMessageAttribute:
            return true
        case _ as OutgoingScheduleInfoMessageAttribute:
            return true
        case _ as OutgoingQuickReplyMessageAttribute:
            return true
        case _ as EmbeddedMediaStickersMessageAttribute:
            return true
        case _ as EmojiSearchQueryMessageAttribute:
            return true
        case _ as ForwardOptionsMessageAttribute:
            return true
        case _ as SendAsMessageAttribute:
            return true
        case _ as MediaSpoilerMessageAttribute:
            return true
        case _ as WebpagePreviewMessageAttribute:
            return true
        case _ as InvertMediaMessageAttribute:
            return true
        case _ as EffectMessageAttribute:
            return true
        case _ as ForwardVideoTimestampAttribute:
            return true
        case _ as PaidStarsMessageAttribute:
            return true
        case _ as SuggestedPostMessageAttribute:
            return true
        case _ as SourceReferenceMessageAttribute:
            // AyuForward → Saved Messages: keep source peer association through outgoing filter.
            return true
        case _ as EphemeralOutgoingMessageAttribute:
            assertionFailure("EphemeralOutgoingMessageAttribute must be routed before normal outgoing enqueue")
            return false
        default:
            return false
        }
    }
}

/// The attributes an outgoing message stores for the ones it was requested with. A media timer is
/// requested as `AutoremoveTimeoutMessageAttribute`: a secret chat stores it as-is in place of the
/// chat's own timer, any other chat stores it as `AutoclearTimeoutMessageAttribute` beside the chat's
/// auto-delete period (`peerAutoremoveTimeout`).
func outgoingMessageAttributes(requestedAttributes: [MessageAttribute], isSecretChat: Bool, peerAutoremoveTimeout: Int32?) -> [MessageAttribute] {
    var peerAutoremoveTimeout = peerAutoremoveTimeout
    var attributes: [MessageAttribute] = []
    for attribute in filterMessageAttributesForOutgoingMessage(requestedAttributes) {
        if let attribute = attribute as? AutoremoveTimeoutMessageAttribute {
            if isSecretChat {
                peerAutoremoveTimeout = nil
                attributes.append(attribute)
            } else {
                attributes.append(AutoclearTimeoutMessageAttribute(timeout: attribute.timeout, countdownBeginTime: nil))
            }
        } else {
            attributes.append(attribute)
        }
    }
    if let peerAutoremoveTimeout = peerAutoremoveTimeout {
        attributes.append(AutoremoveTimeoutMessageAttribute(timeout: peerAutoremoveTimeout, countdownBeginTime: nil))
    }
    return attributes
}

/// What a resent message requests in place of `attribute`, which the failed message stores in the
/// form `outgoingMessageAttributes` produced; nil when it is not requested again.
func resentMessageRequestedAttribute(_ attribute: MessageAttribute, isSecretChat: Bool) -> MessageAttribute? {
    if attribute is PaidStarsMessageAttribute {
        return nil
    }
    if let attribute = attribute as? AutoclearTimeoutMessageAttribute {
        // The media timer of a cloud chat, which is requested in its autoremove form.
        return AutoremoveTimeoutMessageAttribute(timeout: attribute.timeout, countdownBeginTime: nil)
    }
    if attribute is AutoremoveTimeoutMessageAttribute && !isSecretChat {
        // The chat's auto-delete period, derived again when the message is enqueued. Requested, it
        // would become a media timer.
        return nil
    }
    return attribute
}

/// What a forward requests when the server cannot forward it and it is sent as a copy, a new message
/// with the source's content: the source is not a cloud message, or the destination is a secret chat.
/// The copy takes the source's content and the forward's own attributes, which say how and where it
/// is sent. Nothing else the source stores is requested: its timer belongs to its chat and would
/// become a media timer in a cloud chat or override a secret chat's own, and its paid stars, send-as
/// peer and schedule are the source chat's. `hidesCaption` drops the formatting of a caption the
/// forward hides.
func forwardCopyRequestedAttributes(sourceAttributes: [MessageAttribute], forwardAttributes: [MessageAttribute], hidesCaption: Bool) -> [MessageAttribute] {
    let contentAttributes = sourceAttributes.filter { attribute in
        switch attribute {
        case _ as TextEntitiesMessageAttribute:
            return !hidesCaption
        case _ as RichTextMessageAttribute:
            return true
        case _ as InlineBotMessageAttribute:
            return true
        case _ as OutgoingContentInfoMessageAttribute:
            return true
        case _ as ReplyMarkupMessageAttribute:
            return true
        case _ as OutgoingChatContextResultMessageAttribute:
            return true
        case _ as EmbeddedMediaStickersMessageAttribute:
            return true
        case _ as EmojiSearchQueryMessageAttribute:
            return true
        case _ as MediaSpoilerMessageAttribute:
            return true
        case _ as WebpagePreviewMessageAttribute:
            return true
        case _ as InvertMediaMessageAttribute:
            return true
        default:
            return false
        }
    }
    return contentAttributes + forwardAttributes
}

/// The attributes a forwarded message stores from the forward's request and from its source: one of
/// each kind, the request's where both have one. A resent forward requests what the failed one
/// stored, which already includes the source's; and the sender reads the last paid stars a message
/// stores, which must be the destination's price rather than what the source was paid.
func forwardedMessageAttributes(requestedAttributes: [MessageAttribute], sourceAttributes: [MessageAttribute], forwardedMessageIds: Set<MessageId>?) -> [MessageAttribute] {
    let requested = filterMessageAttributesForForwardedMessage(requestedAttributes)
    let requestedKinds = Set(requested.map { ObjectIdentifier(type(of: $0)) })
    let source = filterMessageAttributesForForwardedMessage(sourceAttributes, forwardedMessageIds: forwardedMessageIds).filter { attribute in
        return !requestedKinds.contains(ObjectIdentifier(type(of: attribute)))
    }
    return requested + source
}

/// The local grouping key of a forwarded message: an album stays one album, under a key of its own
/// so it does not join the source's.
func forwardGroupingKey(grouping: EnqueueMessageGrouping, sourceGroupingKey: Int64?, generatedKeys: inout [Int64: Int64]) -> Int64? {
    switch grouping {
    case .none:
        return nil
    case .auto:
        guard let sourceGroupingKey = sourceGroupingKey else {
            return nil
        }
        if let generatedKey = generatedKeys[sourceGroupingKey] {
            return generatedKey
        }
        let generatedKey = Int64.random(in: Int64.min ... Int64.max)
        generatedKeys[sourceGroupingKey] = generatedKey
        return generatedKey
    }
}

private func filterMessageAttributesForEphemeralOutgoingMessage(_ attributes: [MessageAttribute]) -> [MessageAttribute] {
    return attributes.filter { attribute in
        switch attribute {
        case _ as TextEntitiesMessageAttribute:
            return true
        case _ as RichTextMessageAttribute:
            return true
        case _ as EmbeddedMediaStickersMessageAttribute:
            return true
        case _ as EmojiSearchQueryMessageAttribute:
            return true
        case _ as MediaSpoilerMessageAttribute:
            return true
        case _ as WebpagePreviewMessageAttribute:
            return true
        case _ as InvertMediaMessageAttribute:
            return true
        case _ as ForwardVideoTimestampAttribute:
            return true
        default:
            return false
        }
    }
}

private func transientEphemeralOutgoingAttribute(_ attributes: [MessageAttribute]) -> EphemeralOutgoingMessageAttribute? {
    for attribute in attributes {
        if let attribute = attribute as? EphemeralOutgoingMessageAttribute, attribute.randomId == 0, attribute.state == .sending {
            return attribute
        }
    }
    return nil
}

private func ephemeralReplyTargetBotPeerId(transaction: Transaction, accountPeerId: PeerId, replySubject: EngineMessageReplySubject) -> PeerId? {
    guard replySubject.messageId.namespace == Namespaces.Message.EphemeralLocal, replySubject.messageId.id > 0, let replyMessage = transaction.getMessage(replySubject.messageId) else {
        return nil
    }
    return ephemeralReplyBotPeerId(replyMessage, accountPeerId: accountPeerId)
}

/// The `EphemeralLocal` message that `message`, which was not routed as an ephemeral message, replies to: no bot could
/// be resolved for it (`ephemeralReplyBotPeerId`: the bot is not stored, or the message is gone), so the reply has
/// nowhere to go and is not sent. Not sent rather than sent without the reply: the user wrote it as an ephemeral reply,
/// visible to the bot only, and without the reply it would be a normal message, visible to everyone in the chat. The UI
/// does not offer such a reply; this is the send path's guard.
func unroutableEphemeralReplyTarget(_ message: EnqueueMessage) -> MessageId? {
    if case let .message(_, _, _, _, _, replyToMessageId, _, _, _, _) = message, let replyToMessageId, replyToMessageId.messageId.namespace == Namespaces.Message.EphemeralLocal {
        return replyToMessageId.messageId
    }
    return nil
}

private func ephemeralBotPeerIdForEnqueuedMessage(transaction: Transaction, accountPeerId: PeerId, message: EnqueueMessage) -> PeerId? {
    switch message {
    case let .message(_, attributes, _, _, _, replyToMessageId, _, _, _, _):
        if let attribute = transientEphemeralOutgoingAttribute(attributes) {
            return attribute.botPeerId
        }
        if let replyToMessageId, replyToMessageId.messageId.namespace == Namespaces.Message.EphemeralLocal {
            return ephemeralReplyTargetBotPeerId(transaction: transaction, accountPeerId: accountPeerId, replySubject: replyToMessageId)
        }
        return nil
    case .forward:
        return nil
    }
}

private func replyMessageAttributeForEphemeralOutgoingMessage(transaction: Transaction, peerId: PeerId, replySubject: EngineMessageReplySubject?) -> ReplyMessageAttribute? {
    guard let replySubject else {
        return nil
    }

    if replySubject.messageId.namespace == Namespaces.Message.EphemeralLocal {
        guard replySubject.messageId.id > 0 else {
            return nil
        }
        return ReplyMessageAttribute(messageId: replySubject.messageId, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
    }

    guard replySubject.messageId.namespace == Namespaces.Message.Cloud else {
        return nil
    }

    var threadMessageId: MessageId?
    var quote = replySubject.quote
    let isQuote = quote != nil
    if let replyMessage = transaction.getMessage(replySubject.messageId) {
        if replyMessage.id.namespace == Namespaces.Message.Cloud, let threadId = replyMessage.threadId {
            threadMessageId = MessageId(peerId: replyMessage.id.peerId, namespace: Namespaces.Message.Cloud, id: Int32(clamping: threadId))
        }
        if quote == nil, replySubject.messageId.peerId != peerId {
            let nsText = replyMessage.text as NSString
            var replyMedia: Media?
            for media in replyMessage.media {
                switch media {
                case _ as TelegramMediaImage, _ as TelegramMediaFile:
                    replyMedia = media
                default:
                    break
                }
            }
            if let richText = replyMessage.richText {
                // A rich message has no `text`: show the head of its page instead. Display only, like the
                // flat quote below: `isQuote` was settled above and only `isQuote` quotes are sent.
                quote = richText.instantPage.wholeRichReplyQuote(maxLength: quoteMaxLength(appConfig: currentAppConfiguration(transaction: transaction)), media: replyMedia)
            } else {
                quote = EngineMessageReplyQuote(text: replyMessage.text, offset: nil, entities: messageTextEntitiesInRange(entities: replyMessage.textEntitiesAttribute?.entities ?? [], range: NSRange(location: 0, length: nsText.length), onlyQuoteable: true), media: replyMedia)
            }
        }
    }

    return ReplyMessageAttribute(messageId: replySubject.messageId, threadMessageId: threadMessageId, quote: quote, isQuote: isQuote, innerSubject: replySubject.innerSubject)
}

private func generateEphemeralOutgoingRandomId() -> Int64 {
    while true {
        let value = Int64.random(in: Int64.min ... Int64.max)
        if value != 0 {
            return value
        }
    }
}

private func enqueueEphemeralOutgoingMessage(transaction: Transaction, account: Account, peerId: PeerId, transformedMedia: Bool, message: EnqueueMessage, botPeerId: PeerId, isWelcomeTemplate: Bool = false) -> MessageId? {
    guard case let .message(text, requestedAttributes, inlineStickers, mediaReference, threadId, replyToMessageId, _, _, correlationId, bubbleUpEmojiOrStickersets) = message else {
        return nil
    }
    guard transaction.getPeer(peerId).flatMap(apiInputPeer) != nil else {
        return nil
    }
    if !isWelcomeTemplate && transaction.getPeer(botPeerId).flatMap(apiInputUser) == nil {
        return nil
    }

    for (_, file) in inlineStickers {
        transaction.storeMediaIfNotPresent(media: file)
    }

    var flags = StoreMessageFlags()
    flags.insert(.Sending)
    if isWelcomeTemplate {
        flags.insert(.Incoming)
    }

    let randomId = generateEphemeralOutgoingRandomId()
    var infoFlags = OutgoingMessageInfoFlags()
    if transformedMedia {
        infoFlags.insert(.transformedMedia)
    }

    var partialReference: PartialMediaReference?
    if let mediaReference {
        partialReference = mediaReference.partial
    }

    var attributes: [MessageAttribute] = filterMessageAttributesForEphemeralOutgoingMessage(requestedAttributes)
    attributes.append(OutgoingMessageInfoAttribute(uniqueId: randomId, flags: infoFlags, acknowledged: false, correlationId: correlationId, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets, partialReference: partialReference))
    attributes.append(EphemeralOutgoingMessageAttribute(botPeerId: botPeerId, randomId: randomId, state: .sending, isWelcomeTemplate: isWelcomeTemplate))

    if let replyAttribute = replyMessageAttributeForEphemeralOutgoingMessage(transaction: transaction, peerId: peerId, replySubject: replyToMessageId) {
        attributes.append(replyAttribute)
    }

    var mediaList: [Media] = []
    if let mediaReference {
        mediaList.append(augmentMediaWithReference(mediaReference))
    }

    if let file = mediaReference?.media as? TelegramMediaFile, file.isVoice || file.isInstantVideo {
        if peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup {
            attributes.append(ConsumableContentMessageAttribute(consumed: false))
        }
    }

    let localId = generateEphemeralLocalMessageId(peerId: peerId, transaction: transaction, namespace: isWelcomeTemplate ? Namespaces.Message.WelcomeMessageLocal : Namespaces.Message.EphemeralLocal)
    var timestamp = Int32(account.network.context.globalTime())
    if isWelcomeTemplate {
        timestamp += 1
    }
    let storeMessage = StoreMessage(id: localId, customStableId: nil, globallyUniqueId: randomId, groupingKey: nil, threadId: threadId, timestamp: timestamp, flags: flags, tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: isWelcomeTemplate ? peerId : account.peerId, text: text, attributes: attributes, media: mediaList)
    let _ = transaction.addMessages([storeMessage], location: .Random)
    markPendingEphemeralSend(transaction: transaction, peerId: peerId)

    return localId
}

private func filterMessageAttributesForForwardedMessage(_ attributes: [MessageAttribute], forwardedMessageIds: Set<MessageId>? = nil) -> [MessageAttribute] {
    return attributes.filter { attribute in
        switch attribute {
            case _ as TextEntitiesMessageAttribute:
                return true
            case _ as RichTextMessageAttribute:
                return true
            case _ as InlineBotMessageAttribute:
                return true
            case _ as NotificationInfoMessageAttribute:
                return true
            case _ as OutgoingScheduleInfoMessageAttribute:
                return true
            case _ as OutgoingQuickReplyMessageAttribute:
                return true
            case _ as ForwardOptionsMessageAttribute:
                return true
            case _ as SendAsMessageAttribute:
                return true
            case _ as MediaSpoilerMessageAttribute:
                return true
            case _ as InvertMediaMessageAttribute:
                return true
            case _ as PaidStarsMessageAttribute:
                return true
            case let attribute as ReplyMessageAttribute:
                if attribute.quote != nil {
                    return true
                }
                if let forwardedMessageIds = forwardedMessageIds {
                    return forwardedMessageIds.contains(attribute.messageId)
                } else {
                    return false
                }
            default:
                return false
        }
    }
}

func opportunisticallyTransformMessageWithMedia(network: Network, postbox: Postbox, transformOutgoingMessageMedia: TransformOutgoingMessageMedia, mediaReference: AnyMediaReference, userInteractive: Bool) -> Signal<AnyMediaReference?, NoError> {
    return transformOutgoingMessageMedia(postbox, network, mediaReference, userInteractive)
    |> timeout(2.0, queue: Queue.concurrentDefaultQueue(), alternate: .single(nil))
}

/// The message a forward of `id` sends again as a new one: a message the server does not know by an id of its own. A
/// sending copy kept for its Cloud id is the server's message by that id, and is forwarded as it.
func forwardSourceId(transaction: Transaction, sourceMessage: Message) -> MessageId? {
    let id = sentMessageReferenceId(transaction: transaction, messageId: sourceMessage.id)
    if id.namespace == Namespaces.Message.Cloud || Namespaces.Message.allEphemeral.contains(id.namespace) {
        return id
    }
    return nil
}

func forwardedMessageToBeReuploaded(transaction: Transaction, id: MessageId) -> Message? {
    if let message = transaction.getMessage(id) {
        if forwardSourceId(transaction: transaction, sourceMessage: message) == nil {
            return message
        }
        // AyuForward: cloud messages that cannot use messages.forwardMessages — re-upload as new content.
        if messageNeedsAyuForwardReupload(message, transaction: transaction) {
            return message
        }
        return nil
    } else {
        return nil
    }
}

/// Image/file payloads AyuForward can re-upload. Prefer top-level media; also take webpage
/// embeds so a link-preview photo/file is not left as an empty reupload.
private func ayuForwardCandidateMedia(from sourceMessage: Message) -> [Media] {
    var result: [Media] = []
    for media in sourceMessage.media {
        if media is TelegramMediaImage || media is TelegramMediaFile {
            result.append(media)
        } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
            if let image = content.image {
                result.append(image)
            }
            if let file = content.file {
                result.append(file)
            }
        }
    }
    return result
}

/// Build a media reference for AyuForward reupload, remapping to local MediaIds so PendingMessageManager
/// uploads instead of calling forwardMessages. Prefers a `.message` back-reference over `.standalone` so a
/// stale/expired file reference on the not-yet-locally-cached source resource can still self-heal via
/// `revalidateMediaResourceReference` (see the inner comment below for why this matters).
private func ayuForwardMediaReference(account: Account, transaction: Transaction, sourceMessage: Message) -> AnyMediaReference? {
    // Locally deleted: prefer durable Saved Attachments before remapping stale cloud media ids.
    if sourceMessage.isLocallyDeleted {
        if let path = sourceMessage.locallyDeletedMediaPath
            ?? MessageSavingAttachments.existingCopyPath(message: sourceMessage, mediaBox: account.postbox.mediaBox),
           FileManager.default.fileExists(atPath: path),
           let reference = ayuForwardMediaReferenceFromLocalPath(path, account: account) {
            return reference
        }
    }
    for media in ayuForwardCandidateMedia(from: sourceMessage) {
        let convertedMedia = convertMediaForAyuForward(media, mediaBox: account.postbox.mediaBox)
        // Keep a back-reference to the source message rather than going `.standalone`.
        //
        // When the source resource isn't in mediaBox yet (mediaBox.completedResourcePath == nil
        // inside convertMediaForAyuForward), the *original* cloud resource — with its embedded
        // fileReference bytes — is kept as-is and PendingMessageManager has to fetch it over the
        // network before it can reupload. Telegram's file references expire, and the generic
        // fetch layer (MultipartFetch/FetchV2) knows how to transparently refresh an expired one
        // via `revalidateMediaResourceReference` — but only if it can trace the resource back to
        // a message/peer. `revalidateMediaResourceReference`'s `.standalone` branch only handles
        // sticker-pack attributes and otherwise fails outright, so a `.standalone` reference here
        // turns a normally self-healing FILE_REFERENCE_EXPIRED into a hard failure: the whole
        // enqueued message gets marked .Failed on the spot.
        //
        // That is why AyuForward-reuploaded sends have needed a manual second "Forward" tap to go
        // through: the first attempt fails outright on a stale reference, and by the second
        // attempt mediaBox usually already has the bytes cached (from the failed attempt's own
        // partial fetch, or from the user reopening the message), so `completedResourcePath`
        // succeeds and the zero-copy local-file branch is used instead, needing no fetch at all.
        //
        // Wiring a `.message` reference here (mirroring the vanilla-forward path's
        // `augmentMediaWithReference(.message(message: MessageReference(sourceMessage), media:))`)
        // lets `revalidateMediaResourceReference` hit its `.message` branch, refetch the source
        // message, and patch in a fresh reference within the *same* send attempt.
        //
        // `MessageReference(sourceMessage)` needs the source peer (with accessHash) in
        // `message.peers`. Search / partial history snapshots sometimes omit it — recover from
        // the transaction so we do not silently fall back to `.standalone`.
        var messageReference = MessageReference(sourceMessage)
        if messageReference.peer == nil,
           let peer = transaction.getPeer(sourceMessage.id.peerId) ?? sourceMessage.peers[sourceMessage.id.peerId] {
            messageReference = MessageReference(
                peer: peer,
                author: sourceMessage.author,
                id: sourceMessage.id,
                timestamp: sourceMessage.timestamp,
                incoming: sourceMessage.flags.contains(.Incoming),
                secret: sourceMessage.containsSecretMedia,
                threadId: sourceMessage.threadId
            )
        }
        if messageReference.peer != nil {
            return .message(message: messageReference, media: convertedMedia)
        }
        return .standalone(media: convertedMedia)
    }
    // Cloud media gone / unsupported — fall back to Saved Attachments / mediaPath.
    let path = sourceMessage.locallyDeletedMediaPath
        ?? MessageSavingAttachments.existingCopyPath(message: sourceMessage, mediaBox: account.postbox.mediaBox)
    if let path, FileManager.default.fileExists(atPath: path), let reference = ayuForwardMediaReferenceFromLocalPath(path, account: account) {
        return reference
    }
    return nil
}

/// Load a local attachment for AyuForward. Prefer MediaBox path references over reading whole files into RAM
/// when the file is already present as a MediaBox resource; otherwise store via mapped read for modest sizes.
private func ayuForwardMediaReferenceFromLocalPath(_ path: String, account: Account) -> AnyMediaReference? {
    guard FileManager.default.fileExists(atPath: path) else {
        return nil
    }
    // Bound sync read — huge videos should already be in mediaBox from save-media; skip if oversized.
    let attrs = try? FileManager.default.attributesOfItem(atPath: path)
    let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    if fileSize <= 0 || fileSize > 64 * 1024 * 1024 {
        // Still try MediaBox-friendly LocalFileReference when possible without loading bytes.
        if fileSize > 0, fileSize <= 512 * 1024 * 1024 {
            let resource = LocalFileReferenceMediaResource(localFilePath: path, randomId: Int64.random(in: Int64.min ... Int64.max), size: fileSize)
            let ext = (path as NSString).pathExtension.lowercased()
            if ["jpg", "jpeg", "png", "webp", "heic", "gif"].contains(ext) {
                let representation = TelegramMediaImageRepresentation(
                    dimensions: PixelDimensions(width: 1280, height: 1280),
                    resource: resource,
                    progressiveSizes: [],
                    immediateThumbnailData: nil,
                    hasVideo: false,
                    isPersonal: false
                )
                let image = TelegramMediaImage(
                    imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: Int64.min ... Int64.max)),
                    representations: [representation],
                    immediateThumbnailData: nil,
                    reference: nil,
                    partialReference: nil,
                    flags: []
                )
                return .standalone(media: image)
            }
            let mime: String
            switch ext {
            case "mp4", "m4v": mime = "video/mp4"
            case "mov": mime = "video/quicktime"
            case "mp3": mime = "audio/mpeg"
            case "ogg", "opus": mime = "audio/ogg"
            default: mime = "application/octet-stream"
            }
            var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: (path as NSString).lastPathComponent)]
            if mime.hasPrefix("video/") {
                attributes.append(.Video(duration: 0.0, size: PixelDimensions(width: 1280, height: 720), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil))
            }
            let file = TelegramMediaFile(
                fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)),
                partialReference: nil,
                resource: resource,
                previewRepresentations: [],
                videoThumbnails: [],
                immediateThumbnailData: nil,
                mimeType: mime,
                size: fileSize,
                attributes: attributes,
                alternativeRepresentations: []
            )
            return .standalone(media: file)
        }
        return nil
    }
    if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: [.mappedIfSafe]) {
        let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max), size: Int64(data.count))
        account.postbox.mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
        let ext = (path as NSString).pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "webp", "heic", "gif"].contains(ext) {
            let representation = TelegramMediaImageRepresentation(
                dimensions: PixelDimensions(width: 1280, height: 1280),
                resource: resource,
                progressiveSizes: [],
                immediateThumbnailData: nil,
                hasVideo: false,
                isPersonal: false
            )
            let image = TelegramMediaImage(
                imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: Int64.min ... Int64.max)),
                representations: [representation],
                immediateThumbnailData: nil,
                reference: nil,
                partialReference: nil,
                flags: []
            )
            return .standalone(media: image)
        } else {
            let mime: String
            switch ext {
            case "mp4", "m4v": mime = "video/mp4"
            case "mov": mime = "video/quicktime"
            case "mp3": mime = "audio/mpeg"
            case "ogg", "opus": mime = "audio/ogg"
            case "webp": mime = "image/webp"
            default: mime = "application/octet-stream"
            }
            var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: (path as NSString).lastPathComponent)]
            if mime.hasPrefix("video/") {
                attributes.append(.Video(duration: 0.0, size: PixelDimensions(width: 1280, height: 720), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil))
            }
            let file = TelegramMediaFile(
                fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)),
                partialReference: nil,
                resource: resource,
                previewRepresentations: [],
                videoThumbnails: [],
                immediateThumbnailData: nil,
                mimeType: mime,
                size: Int64(data.count),
                attributes: attributes,
                alternativeRepresentations: []
            )
            return .standalone(media: file)
        }
    }
    return nil
}

private func opportunisticallyTransformOutgoingMedia(network: Network, postbox: Postbox, transformOutgoingMessageMedia: TransformOutgoingMessageMedia, messages: [EnqueueMessage], userInteractive: Bool) -> Signal<[(Bool, EnqueueMessage)], NoError> {
    var hasMedia = false
    loop: for message in messages {
        switch message {
            case let .message(_, _, _, mediaReference, _, _, _, _, _, _):
                if mediaReference != nil {
                    hasMedia = true
                    break loop
                }
            case .forward:
                break
        }
    }
    
    if !hasMedia {
        return .single(messages.map { (true, $0) })
    }
    
    var signals: [Signal<(Bool, EnqueueMessage), NoError>] = []
    for message in messages {
        switch message {
            case let .message(text, attributes, inlineStickers, mediaReference, threadId, replyToMessageId, replyToStoryId, localGroupingKey, correlationId, bubbleUpEmojiOrStickersets):
                if let mediaReference = mediaReference {
                    signals.append(opportunisticallyTransformMessageWithMedia(network: network, postbox: postbox, transformOutgoingMessageMedia: transformOutgoingMessageMedia, mediaReference: mediaReference, userInteractive: userInteractive)
                    |> map { result -> (Bool, EnqueueMessage) in
                        return (result != nil, .message(text: text, attributes: attributes, inlineStickers: inlineStickers, mediaReference: result ?? mediaReference, threadId: threadId, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, localGroupingKey: localGroupingKey, correlationId: correlationId, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets))
                    })
                } else {
                    signals.append(.single((false, message)))
                }
            case .forward:
                signals.append(.single((false, message)))
        }
    }
    return combineLatest(signals)
}

/// Optional for contacts selected under an Archive privacy grant. The same
/// admission is carried across transforms into the sole committing transaction.
public struct ContactMessageDestination: Equatable {
    public let accountId: Int64
    public let peerId: PeerId
    public let threadId: Int64?
    public let storyId: StoryId?
    public let paidStars: StarsAmount?
    public init(accountId: Int64, peerId: PeerId, threadId: Int64?, storyId: StoryId?, paidStars: StarsAmount?) {
        self.accountId = accountId; self.peerId = peerId; self.threadId = threadId; self.storyId = storyId; self.paidStars = paidStars
    }
    func matches(account: Account, peer: PeerId, messages: [(Bool, EnqueueMessage)]) -> Bool {
        guard self.accountId == account.id.int64, self.peerId == peer, !messages.isEmpty else { return false }
        return messages.allSatisfy { _, message in
            guard case let .message(_, attributes, _, _, thread, _, story, _, _, _) = message,
                  thread == self.threadId, story == self.storyId else { return false }
            let amount = attributes.compactMap { ($0 as? PaidStarsMessageAttribute)?.stars }
            return amount == (self.paidStars.map { [$0] } ?? [])
        }
    }
}

public final class ContactEnqueueAdmission {
    public let isCurrent: () -> Bool
    private let owner: Int64
    private let allows: (Transaction, PeerId) -> Bool
    private let didBind = Atomic<Bool>(value: false)
    private var target: ContactMessageDestination?
    private var quotedCount: Int?
    private var attempt: Atomic<Bool>?
    public init(accountId: Int64, isCurrent: @escaping () -> Bool, allows: @escaping (Transaction, PeerId) -> Bool) {
        self.owner = accountId; self.isCurrent = isCurrent; self.allows = allows
    }
    public func bound(to target: ContactMessageDestination, source: @escaping () -> Bool) -> ContactEnqueueAdmission? {
        guard self.target == nil, self.owner == target.accountId, self.isCurrent(), source(), !self.didBind.swap(true) else { return nil }
        let grant = ContactEnqueueAdmission(accountId: self.owner, isCurrent: { self.isCurrent() && source() }, allows: self.allows)
        grant.target = target
        grant.attempt = Atomic(value: false)
        return grant
    }
    public func quoting(count: Int) -> ContactEnqueueAdmission? {
        guard count > 0, self.isCurrent(), let target = self.target, let attempt = self.attempt else { return nil }
        let grant = ContactEnqueueAdmission(accountId: self.owner, isCurrent: self.isCurrent, allows: self.allows)
        grant.target = target; grant.quotedCount = count; grant.attempt = attempt
        return grant
    }
    func admits(account: Account, peer: PeerId, messages: [(Bool, EnqueueMessage)], transaction: Transaction) -> Bool {
        guard let target = self.target, let attempt = self.attempt, self.quotedCount == messages.count,
              target.matches(account: account, peer: peer, messages: messages), self.isCurrent(), self.allows(transaction, peer), self.isCurrent() else { return false }
        // Every continuation (including a replayed payment callback) shares one
        // attempt. Consume only after all actual transaction checks pass.
        return !attempt.swap(true)
    }
}

public func enqueueMessages(account: Account, peerId: PeerId, messages: [EnqueueMessage]) -> Signal<[MessageId?], NoError> {
    enqueueMessages(account: account, peerId: peerId, messages: messages, contactAdmission: nil)
}

public func enqueueMessages(account: Account, peerId: PeerId, messages: [EnqueueMessage], contactAdmission: ContactEnqueueAdmission?) -> Signal<[MessageId?], NoError> {
    guard contactAdmission?.isCurrent() != false else { return .complete() }
    // Fork (Donutgram c7bb578): GIFs to a chat that bans them go out as silent videos when the
    // setting is on; otherwise this passes `messages` through synchronously.
    // Fork (Ghostgram): word replacement and anti-caps run first, on the text the user sent.
    return forkApplyOutgoingTextRules(account: account, peerId: peerId, messages: messages)
    |> mapToSignal { messages -> Signal<[EnqueueMessage], NoError> in
        guard contactAdmission?.isCurrent() != false else { return .complete() }
        return forkPrepareBannedGifVideos(account: account, peerId: peerId, messages: messages)
    }
    |> mapToSignal { messages -> Signal<[MessageId?], NoError> in
        guard contactAdmission?.isCurrent() != false else { return .complete() }
        return enqueuePreparedMessages(account: account, peerId: peerId, messages: messages, contactAdmission: contactAdmission)
    }
}

private func enqueuePreparedMessages(account: Account, peerId: PeerId, messages: [EnqueueMessage], contactAdmission: ContactEnqueueAdmission?) -> Signal<[MessageId?], NoError> {
    let scheduledBatch = messages.allSatisfy { message in
        message.attributes.contains { attribute in
            guard let schedule = attribute as? OutgoingScheduleInfoMessageAttribute else { return false }
            return schedule.scheduleTime != scheduleWhenOnlineTimestamp
        }
    }
    let signal: Signal<[(Bool, EnqueueMessage)], NoError>
    if !scheduledBatch, let transformOutgoingMessageMedia = account.transformOutgoingMessageMedia {
        signal = opportunisticallyTransformOutgoingMedia(network: account.network, postbox: account.postbox, transformOutgoingMessageMedia: transformOutgoingMessageMedia, messages: messages, userInteractive: true)
    } else {
        signal = .single(messages.map { (false, $0) })
    }
    return signal
    |> mapToSignal { messages -> Signal<[MessageId?], NoError> in
        return account.postbox.transaction { transaction -> ([MessageId?], [MessageId]) in
            guard contactAdmission?.admits(account: account, peer: peerId, messages: messages, transaction: transaction) != false else { return ([], []) }
            var resultIds = Array<MessageId?>(repeating: nil, count: messages.count)
            var ephemeralMessageIds: [MessageId] = []
            var normalMessages: [(Bool, EnqueueMessage)] = []
            var normalMessageIndices: [Int] = []

            for i in 0 ..< messages.count {
                let (transformedMedia, message) = messages[i]
                if let botPeerId = ephemeralBotPeerIdForEnqueuedMessage(transaction: transaction, accountPeerId: account.peerId, message: message) {
                    if let messageId = enqueueEphemeralOutgoingMessage(transaction: transaction, account: account, peerId: peerId, transformedMedia: transformedMedia, message: message, botPeerId: botPeerId) {
                        resultIds[i] = messageId
                        ephemeralMessageIds.append(messageId)
                    }
                } else if let replyTargetId = unroutableEphemeralReplyTarget(message) {
                    Logger.shared.log("EnqueueMessage", "not sending a reply to ephemeral message \(replyTargetId): no bot to send it to")
                } else {
                    normalMessages.append((transformedMedia, message))
                    normalMessageIndices.append(i)
                }
            }

            if !normalMessages.isEmpty {
                let normalIds = enqueueMessages(transaction: transaction, account: account, peerId: peerId, messages: normalMessages)
                for i in 0 ..< min(normalIds.count, normalMessageIndices.count) {
                    resultIds[normalMessageIndices[i]] = normalIds[i]
                }
            }

            return (resultIds, ephemeralMessageIds)
        }
        |> map { resultIds, ephemeralMessageIds -> [MessageId?] in
            for messageId in ephemeralMessageIds {
                let _ = _internal_sendEphemeralOutgoingMessage(account: account, messageId: messageId).startStandalone()
            }
            return resultIds
        }
    }
}

/// Group of simple call-invitation texts for exactly the recipients and amounts
/// confirmed by the caller. All-or-none privacy admission happens after any held
/// queue, inside the transaction which writes the outgoing messages.
public func enqueueConfirmedCallInviteLinks(account: Account, link: String, recipients: [PeerId: [MessageAttribute]], permit: @escaping (Transaction) -> Bool) -> Signal<Bool, NoError> {
    guard !link.isEmpty, !recipients.isEmpty else { return .single(false) }
    let ordered = recipients.keys.sorted { $0.toInt64() < $1.toInt64() }
    let prepared = ordered.map { id -> Signal<[EnqueueMessage], NoError> in
        let message = EnqueueMessage.message(text: link, attributes: recipients[id] ?? [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        return forkApplyOutgoingTextRules(account: account, peerId: id, messages: [message])
    }
    return combineLatest(prepared) |> take(1) |> mapToSignal { groups in
        guard groups.count == ordered.count, groups.allSatisfy({ $0.count == 1 }) else { return .single(false) }
        return account.postbox.transaction { transaction -> Bool in
            guard permit(transaction) else { return false }
            var complete = true
            for (id, messages) in zip(ordered, groups) {
                let result = enqueueMessages(transaction: transaction, account: account, peerId: id, messages: messages.map { (false, $0) })
                if result.count != 1 || result[0] == nil { complete = false }
            }
            return complete
        }
    }
}

public func enqueueWelcomeMessages(account: Account, peerId: PeerId, messages: [EnqueueMessage]) -> Signal<[MessageId?], NoError> {
    enqueueWelcomeMessages(account: account, peerId: peerId, messages: messages, contactAdmission: nil)
}

public func enqueueWelcomeMessages(account: Account, peerId: PeerId, messages: [EnqueueMessage], contactAdmission: ContactEnqueueAdmission?) -> Signal<[MessageId?], NoError> {
    guard contactAdmission?.isCurrent() != false else { return .complete() }
    let signal: Signal<[(Bool, EnqueueMessage)], NoError>
    if let transformOutgoingMessageMedia = account.transformOutgoingMessageMedia {
        signal = opportunisticallyTransformOutgoingMedia(network: account.network, postbox: account.postbox, transformOutgoingMessageMedia: transformOutgoingMessageMedia, messages: messages, userInteractive: true)
    } else {
        signal = .single(messages.map { (false, $0) })
    }
    return signal
    |> mapToSignal { messages -> Signal<[MessageId?], NoError> in
        return account.postbox.transaction { transaction -> ([MessageId?], [MessageId]) in
            guard contactAdmission?.admits(account: account, peer: peerId, messages: messages, transaction: transaction) != false else { return ([], []) }
            var resultIds = Array<MessageId?>(repeating: nil, count: messages.count)
            var pendingMessageIds: [MessageId] = []
            for i in 0 ..< messages.count {
                let (transformedMedia, message) = messages[i]
                if let messageId = enqueueEphemeralOutgoingMessage(transaction: transaction, account: account, peerId: peerId, transformedMedia: transformedMedia, message: message, botPeerId: peerId, isWelcomeTemplate: true) {
                    resultIds[i] = messageId
                    pendingMessageIds.append(messageId)
                }
            }
            return (resultIds, pendingMessageIds)
        }
        |> map { resultIds, pendingMessageIds -> [MessageId?] in
            for messageId in pendingMessageIds {
                let _ = _internal_sendEphemeralOutgoingMessage(account: account, messageId: messageId).startStandalone()
            }
            return resultIds
        }
    }
}

public func resendMessages(account: Account, messageIds: [MessageId]) -> Signal<Void, NoError> {
    return account.postbox.transaction { transaction -> Void in
        var removeMessageIds: [MessageId] = []
        for (peerId, ids) in messagesIdsGroupedByPeerId(messageIds) {
            var sendPaidMessageStars: StarsAmount?
            let peer = transaction.getPeer(peerId)
            if let user = peer as? TelegramUser, user.flags.contains(.requireStars) {
                if let cachedUserData = transaction.getPeerCachedData(peerId: user.id) as? CachedUserData {
                    sendPaidMessageStars = cachedUserData.sendPaidMessageStars
                }
            } else if let channel = peer as? TelegramChannel {
                if channel.flags.contains(.isCreator) || channel.adminRights != nil {
                } else {
                    sendPaidMessageStars = channel.sendPaidMessageStars
                }
            }
            
            var messages: [EnqueueMessage] = []
            for id in ids {
                if let message = transaction.getMessage(id), !message.flags.contains(.Incoming) {
                    removeMessageIds.append(id)
                    
                    var filteredAttributes: [MessageAttribute] = []
                    var replyToMessageId: EngineMessageReplySubject?
                    var replyToStoryId: StoryId?
                    var bubbleUpEmojiOrStickersets: [ItemCollectionId] = []
                    var forwardSource: MessageId?
                    inner: for attribute in message.attributes {
                        if let attribute = attribute as? ReplyMessageAttribute {
                            replyToMessageId = resentReplySubject(attribute)
                        } else if let attribute = attribute as? ReplyStoryAttribute {
                            replyToStoryId = attribute.storyId
                        } else if let attribute = attribute as? OutgoingMessageInfoAttribute {
                            bubbleUpEmojiOrStickersets = attribute.bubbleUpEmojiOrStickersets
                            continue inner
                        } else if let attribute = attribute as? ForwardSourceInfoAttribute {
                            forwardSource = attribute.messageId
                        } else if let attribute = resentMessageRequestedAttribute(attribute, isSecretChat: peerId.namespace == Namespaces.Peer.SecretChat) {
                            filteredAttributes.append(attribute)
                        }
                    }
                    
                    if let sendPaidMessageStars {
                        filteredAttributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
                    }

                    if let forwardSource = forwardSource {
                        messages.append(.forward(source: forwardSource, threadId: nil, grouping: .auto, attributes: filteredAttributes, correlationId: nil))
                    } else {
                        messages.append(.message(text: message.text, attributes: filteredAttributes, inlineStickers: [:], mediaReference: message.media.first.flatMap(AnyMediaReference.standalone), threadId: message.threadId, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, localGroupingKey: message.groupingKey, correlationId: nil, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets))
                    }
                }
            }
            let _ = enqueueMessages(transaction: transaction, account: account, peerId: peerId, messages: messages.map { (false, $0) })
        }
        _internal_deleteMessages(transaction: transaction, mediaBox: account.postbox.mediaBox, ids: removeMessageIds, deleteMedia: false)
    }
}

func enqueueMessages(transaction: Transaction, account: Account, peerId: PeerId, messages: [(Bool, EnqueueMessage)], disableAutoremove: Bool = false, transformGroupingKeysWithPeerId: Bool = false) -> [MessageId?] {
    if bananaGhostDropsScreenshotNotifications(messages) { return messages.map { _ in nil } }
    let allowedIndices = messages.indices.filter { !bananaGhostDropsScreenshotNotifications([messages[$0]]) }
    if allowedIndices.count != messages.count {
        let ids = enqueueMessages(transaction: transaction, account: account, peerId: peerId,
            messages: allowedIndices.map { messages[$0] }, disableAutoremove: disableAutoremove,
            transformGroupingKeysWithPeerId: transformGroupingKeysWithPeerId)
        var result = Array<MessageId?>(repeating: nil, count: messages.count)
        for (index, id) in zip(allowedIndices, ids) { result[index] = id }
        return result
    }
    // Capture the user's original send intent before Ghost Mode adds its short scheduling delay.
    let endsSuspiciousPeerState = peerId.namespace == Namespaces.Peer.CloudUser
        && messages.contains(where: { !$0.1.attributes.contains(where: { $0 is OutgoingScheduleInfoMessageAttribute }) })
    // Covers multi-peer forwards and sends outside ChatController too. Existing
    // dates and quick replies remain untouched; secret chats cannot schedule.
    let scheduleTime = Int32(account.network.context.globalTime()) + 12
    // Ghost "send without sound": a message that already says how to notify keeps it.
    let ghostSendsSilently = bananaGhostSendsSilently()
    let messages = messages.map { entry -> (Bool, EnqueueMessage) in
        return (entry.0, entry.1.withUpdatedAttributes { attributes in
            var updatedAttributes = attributes
            if ghostSendsSilently && !updatedAttributes.contains(where: { $0 is NotificationInfoMessageAttribute }) {
                updatedAttributes.append(NotificationInfoMessageAttribute(flags: .muted))
            }
            guard bananaGhostScheduleAllowed(peerNamespace: peerId.namespace,
                hasUserSchedule: attributes.contains(where: { $0 is OutgoingScheduleInfoMessageAttribute }),
                isQuickReply: attributes.contains(where: { $0 is OutgoingQuickReplyMessageAttribute })) else { return updatedAttributes }
            return updatedAttributes + [OutgoingScheduleInfoMessageAttribute(scheduleTime: scheduleTime, repeatPeriod: nil)]
        })
    }
    /**
     * If it is a support account, mark messages as read here as they are
     * not marked as read when chat is opened.
     **/
    if account.isSupportUser && !ForkGhostModeSettings.shouldSuppressMessageReads(accountPeerId: account.peerId, peerId: peerId) {
        let namespace: MessageId.Namespace
        if peerId.namespace == Namespaces.Peer.SecretChat {
            namespace = Namespaces.Message.SecretIncoming
        } else {
            namespace = Namespaces.Message.Cloud
        }
        if let index = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: namespace) {
            let _ = transaction.applyInteractiveReadMaxIndex(index)
        }
    }
    
    // Sending to a user whose chat still shows the report/block panel ends its suspicious state
    // (`CachedUserData.isSuspiciousPeer`): only the report and block flags go, so an Add Contact
    // offer stays. A user-scheduled message changes nothing; Ghost's short automatic delay still counts as a reply.
    if endsSuspiciousPeerState {
        transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, current in
            guard let current = current as? CachedUserData, current.isSuspiciousPeer, var peerStatusSettings = current.peerStatusSettings, peerStatusSettings.botInviterId == nil else {
                return current
            }
            peerStatusSettings.flags.subtract(.suspiciousPeer)
            return current.withUpdatedPeerStatusSettings(peerStatusSettings)
        })
    }
    
    var forwardedMessageIds = Set<MessageId>()
    for (_, message) in messages {
        if case let .forward(sourceId, _, _, _, _) = message {
            forwardedMessageIds.insert(sourceId)
        }
    }
    
    var localGroupingKeyBySourceKey: [Int64: Int64] = [:]
    
    var updatedMessages: [(Bool, EnqueueMessage)] = []
    outer: for (transformedMedia, message) in messages {
        var updatedMessage = message
        // A reply to a message that exists only locally goes out as a message that quotes it.
        if let quotedMessage = BananaDeletedReplyQuote.quotedMessage(transaction: transaction, peerId: peerId, message: updatedMessage) {
            updatedMessage = quotedMessage
        }
        if transformGroupingKeysWithPeerId {
            updatedMessage = updatedMessage.withUpdatedGroupingKey { groupingKey -> Int64? in
                if let groupingKey = groupingKey {
                    return groupingKey &+ peerId.toInt64()
                } else {
                    return nil
                }
            }
        }
        
        switch message {
            case let .message(_, attributes, _, _, threadId, replyToMessageId, _, _, _, _):
                if let replyToMessageId = replyToMessageId, (replyToMessageId.messageId.peerId != peerId && peerId.namespace == Namespaces.Peer.SecretChat), let replyMessage = transaction.getMessage(replyToMessageId.messageId) {
                    var canBeForwarded = true
                    if replyMessage.id.namespace != Namespaces.Message.Cloud {
                        canBeForwarded = false
                    }
                    inner: for media in replyMessage.media {
                        if media is TelegramMediaAction {
                            canBeForwarded = false
                            break inner
                        }
                    }
                    if canBeForwarded {
                        updatedMessages.append((true, .forward(source: replyToMessageId.messageId, threadId: threadId, grouping: .none, attributes: attributes, correlationId: nil)))
                    }
                }
            case let .forward(sourceId, threadId, grouping, requestedAttributes, correlationId):
                if let sourceMessage = forwardedMessageToBeReuploaded(transaction: transaction, id: sourceId) {
                    // A forced local re-upload (including to/from a secret chat or a saved
                    // attachment) can discard the display timeline. Never enqueue that atlas
                    // as a new ordinary video. The ordinary server-forward path is separate.
                    guard !VideoRawExportPolicy.requiresComposition(sourceMessage) else { continue outer }
                    var mediaReference: AnyMediaReference?
                    if sourceMessage.id.peerId.namespace == Namespaces.Peer.SecretChat {
                        if let media = sourceMessage.media.first {
                            mediaReference = .standalone(media: media)
                        }
                    } else if messageNeedsAyuForwardReupload(sourceMessage, transaction: transaction) {
                        // AyuForward: re-upload without author (noforwards / deleted / view-once).
                        mediaReference = ayuForwardMediaReference(account: account, transaction: transaction, sourceMessage: sourceMessage)
                    }

                    var text = sourceMessage.text
                    for attribute in requestedAttributes {
                        if let options = attribute as? ForwardOptionsMessageAttribute, options.hideCaptions {
                            if sourceMessage.media.contains(where: { $0 is TelegramMediaImage || $0 is TelegramMediaFile }) {
                                text = ""
                            }
                        }
                    }

                    // Nothing representable (unsupported media / missing bytes + empty caption) —
                    // skip rather than fall through to vanilla `.forward` (server rejects noforwards
                    // with a Failed bubble that looks like "didn't work first time") or MESSAGE_EMPTY.
                    if messageNeedsAyuForwardReupload(sourceMessage, transaction: transaction), mediaReference == nil, text.isEmpty, !sourceMessage.attributes.contains(where: { $0 is RichTextMessageAttribute }) {
                        // A rich message has no plain text or media: its content is the page in the attribute
                        // kept below, so it is not "nothing representable".
                        continue outer
                    }

                    var attributes = filterMessageAttributesForOutgoingMessage(sourceMessage.attributes)
                    for attribute in requestedAttributes {
                        if attribute is ForwardOptionsMessageAttribute || attribute is DeletedMessageAttribute {
                            continue
                        }
                        if attribute is OutgoingScheduleInfoMessageAttribute
                            || attribute is NotificationInfoMessageAttribute
                            || attribute is OutgoingContentInfoMessageAttribute
                            || attribute is PaidStarsMessageAttribute
                            || attribute is OutgoingQuickReplyMessageAttribute {
                            attributes.append(attribute)
                        }
                    }
                    // Do not carry source chat TTL / view-once into the re-uploaded copy.
                    attributes.removeAll {
                        $0 is AutoremoveTimeoutMessageAttribute
                            || $0 is AutoclearTimeoutMessageAttribute
                            || $0 is ConsumableContentMessageAttribute
                    }

                    // Saved Messages (Избранное): associate with the source peer topic. applyUpdateMessage
                    // preserves local threadId; SourceReference mirrors the normal forward→Saved path.
                    // No ForwardSourceInfo / forwardInfo — AyuForward is authorless.
                    var effectiveThreadId = threadId
                    if peerId == account.peerId {
                        if effectiveThreadId == nil {
                            effectiveThreadId = sourceMessage.id.peerId.toInt64()
                        }
                        if !attributes.contains(where: { $0 is SourceReferenceMessageAttribute }) {
                            attributes.append(SourceReferenceMessageAttribute(messageId: sourceMessage.id))
                        }
                    }

                    let localGroupingKey: Int64?
                    switch grouping {
                    case .none:
                        localGroupingKey = nil
                    case .auto:
                        localGroupingKey = sourceMessage.groupingKey
                    }

                    // Forum topic roots use message ids (fit in Int32). Saved Messages topics use PeerId
                    // thread ids — never synthesize replyTo from those.
                    let replyToMessageId: EngineMessageReplySubject?
                    if peerId != account.peerId, let effectiveThreadId, effectiveThreadId > 0, effectiveThreadId <= Int64(Int32.max) {
                        replyToMessageId = EngineMessageReplySubject(
                            messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(effectiveThreadId)),
                            quote: nil,
                            innerSubject: nil
                        )
                    } else {
                        replyToMessageId = nil
                    }

                    updatedMessages.append((true, .message(
                        text: text,
                        attributes: attributes,
                        inlineStickers: [:],
                        mediaReference: mediaReference,
                        threadId: effectiveThreadId,
                        replyToMessageId: replyToMessageId,
                        replyToStoryId: nil,
                        localGroupingKey: localGroupingKey,
                        correlationId: correlationId,
                        bubbleUpEmojiOrStickersets: []
                    )))
                    continue outer
                }
        }
        updatedMessages.append((transformedMedia, updatedMessage))
    }
    
    if let peer = transaction.getPeer(peerId), let accountPeer = transaction.getPeer(account.peerId) {
        let peerPresence = transaction.getPeerPresence(peerId: peerId)
        
        var storeMessages: [StoreMessage] = []
        var timestamp = Int32(account.network.context.globalTime())
        switch peerId.namespace {
            case Namespaces.Peer.CloudChannel, Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudUser:
                if let topIndex = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: Namespaces.Message.Cloud) {
                    timestamp = max(timestamp, topIndex.timestamp)
                }
            default:
                break
        }
        
        var addedHashtags: [String] = []
        var emojiItems: [RecentEmojiItem] = []
        
        var globallyUniqueIds: [Int64] = []
        for (transformedMedia, message) in updatedMessages {
            if case let .message(_, requestedAttributes, _, _, _, replyToMessageId, _, _, _, _) = message {
                if requestedAttributes.contains(where: { $0 is EphemeralOutgoingMessageAttribute }) {
                    assertionFailure("Ephemeral outgoing messages must be routed before normal enqueue")
                    continue
                }
                if replyToMessageId?.messageId.namespace == Namespaces.Message.EphemeralLocal {
                    assertionFailure("Normal outgoing messages must not reply to EphemeralLocal")
                    continue
                }
            } else if case let .forward(_, _, _, requestedAttributes, _) = message, requestedAttributes.contains(where: { $0 is EphemeralOutgoingMessageAttribute }) {
                assertionFailure("Ephemeral outgoing forwards are not supported")
                continue
            }

            var attributes: [MessageAttribute] = []
            var flags = StoreMessageFlags()
            flags.insert(.Unsent)
            
            var randomId: Int64 = 0
            arc4random_buf(&randomId, 8)
            var infoFlags = OutgoingMessageInfoFlags()
            if transformedMedia {
                infoFlags.insert(.transformedMedia)
            }
            
            var partialReference: PartialMediaReference?
            if case let .message(_, _, _, mediaReference, _, _, _, _, _, _) = message {
                partialReference = mediaReference?.partial
            }
            attributes.append(OutgoingMessageInfoAttribute(uniqueId: randomId, flags: infoFlags, acknowledged: false, correlationId: message.correlationId, bubbleUpEmojiOrStickersets: message.bubbleUpEmojiOrStickersets, partialReference: partialReference))
            globallyUniqueIds.append(randomId)
            
            switch message {
                case let .message(text, requestedAttributes, inlineStickers, mediaReference, threadId, replyToMessageId, replyToStoryId, localGroupingKey, _, _):
                    for (_, file) in inlineStickers {
                        transaction.storeMediaIfNotPresent(media: file)
                    }
                
                    for emoji in text.emojis {
                        if emoji.isSingleEmoji {
                            if !emojiItems.contains(where: { $0.content == .text(emoji) }) {
                                emojiItems.append(RecentEmojiItem(.text(emoji)))
                            }
                        }
                    }
                
                    var peerAutoremoveTimeout: Int32?
                    if let peer = peer as? TelegramSecretChat {
                        var isAction = false
                        if let _ = mediaReference?.media as? TelegramMediaAction {
                            isAction = true
                        }
                        if !disableAutoremove, let messageAutoremoveTimeout = peer.messageAutoremoveTimeout, !isAction {
                            peerAutoremoveTimeout = messageAutoremoveTimeout
                        }
                    } else if let cachedData = transaction.getPeerCachedData(peerId: peer.id), !disableAutoremove {
                        var isScheduled = false
                        for attribute in requestedAttributes {
                            if let _ = attribute as? OutgoingScheduleInfoMessageAttribute {
                                isScheduled = true
                            }
                        }
                        
                        if !isScheduled {
                            var messageAutoremoveTimeout: Int32?
                            if let cachedData = cachedData as? CachedUserData {
                                if case let .known(value) = cachedData.autoremoveTimeout {
                                    messageAutoremoveTimeout = value?.effectiveValue
                                }
                            } else if let cachedData = cachedData as? CachedGroupData {
                                if case let .known(value) = cachedData.autoremoveTimeout {
                                    messageAutoremoveTimeout = value?.effectiveValue
                                }
                            } else if let cachedData = cachedData as? CachedChannelData {
                                if case let .known(value) = cachedData.autoremoveTimeout {
                                    messageAutoremoveTimeout = value?.effectiveValue
                                }
                            }
                            
                            if let messageAutoremoveTimeout = messageAutoremoveTimeout {
                                peerAutoremoveTimeout = messageAutoremoveTimeout
                            }
                        }
                    }
                    
                    for attribute in forkOutgoingMessageAttributes(filterMessageAttributesForOutgoingMessage(requestedAttributes)) {
                        if let attribute = attribute as? AutoremoveTimeoutMessageAttribute {
                            if let _ = peer as? TelegramSecretChat {
                                peerAutoremoveTimeout = nil
                                attributes.append(attribute)
                            } else {
                                attributes.append(AutoclearTimeoutMessageAttribute(timeout: attribute.timeout, countdownBeginTime: nil))
                            }
                        } else {
                            attributes.append(attribute)
                        }
                    }
                    
                    if let peerAutoremoveTimeout = peerAutoremoveTimeout {
                        attributes.append(AutoremoveTimeoutMessageAttribute(timeout: peerAutoremoveTimeout, countdownBeginTime: nil))
                    }
                        
                    if let replyToMessageId = replyToMessageId {
                        var threadMessageId: MessageId?
                        var quote = replyToMessageId.quote
                        let isQuote = quote != nil
                        if let replyMessage = transaction.getMessage(replyToMessageId.messageId) {
                            if replyMessage.id.namespace == Namespaces.Message.Cloud, let threadId = replyMessage.threadId {
                                threadMessageId = MessageId(peerId: replyMessage.id.peerId, namespace: Namespaces.Message.Cloud, id: Int32(clamping: threadId))
                            }
                            if quote == nil, replyToMessageId.messageId.peerId != peerId {
                                let nsText = replyMessage.text as NSString
                                var replyMedia: Media?
                                for m in replyMessage.media {
                                    switch m {
                                    case _ as TelegramMediaImage, _ as TelegramMediaFile:
                                        replyMedia = m
                                    default:
                                        break
                                    }
                                }
                                if let richText = replyMessage.richText {
                                    // A rich message has no `text`: show the head of its page instead. Display only, like the
                                    // flat quote below: `isQuote` was settled above and only `isQuote` quotes are sent.
                                    quote = richText.instantPage.wholeRichReplyQuote(maxLength: quoteMaxLength(appConfig: currentAppConfiguration(transaction: transaction)), media: replyMedia)
                                } else {
                                    quote = EngineMessageReplyQuote(text: replyMessage.text, offset: nil, entities: messageTextEntitiesInRange(entities: replyMessage.textEntitiesAttribute?.entities ?? [], range: NSRange(location: 0, length: nsText.length), onlyQuoteable: true), media: replyMedia)
                                }
                            }
                        }
                        // A reply to a sending copy kept for its Cloud id names that id, which the server knows it by.
                        attributes.append(ReplyMessageAttribute(messageId: sentMessageReferenceId(transaction: transaction, messageId: replyToMessageId.messageId), threadMessageId: threadMessageId, quote: quote, isQuote: isQuote, innerSubject: replyToMessageId.innerSubject))
                    }
                    if let replyToStoryId = replyToStoryId {
                        attributes.append(ReplyStoryAttribute(storyId: replyToStoryId))
                    }
                    var mediaList: [Media] = []
                    if let mediaReference = mediaReference, !(ForkMessageVisibility.removeLinkPreviews && mediaReference.media is TelegramMediaWebpage) {
                        let augmentedMedia = augmentMediaWithReference(mediaReference)
                        mediaList.append(augmentedMedia)
                    }
                    
                    if let file = mediaReference?.media as? TelegramMediaFile, file.isVoice || file.isInstantVideo {
                        if peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup || peerId.namespace == Namespaces.Peer.SecretChat {
                            attributes.append(ConsumableContentMessageAttribute(consumed: false))
                        }
                    }
                    
                    var entitiesAttribute: TextEntitiesMessageAttribute?
                    for attribute in attributes {
                        if let attribute = attribute as? TextEntitiesMessageAttribute {
                            entitiesAttribute = attribute
                            var maybeNsText: NSString?
                            for entity in attribute.entities {
                                if case .Hashtag = entity.type {
                                    let nsText: NSString
                                    if let maybeNsText = maybeNsText {
                                        nsText = maybeNsText
                                    } else {
                                        nsText = text as NSString
                                        maybeNsText = nsText
                                    }
                                    var entityRange = NSRange(location: entity.range.lowerBound, length: entity.range.upperBound - entity.range.lowerBound)
                                    if entityRange.location + entityRange.length > nsText.length {
                                        entityRange.location = max(0, nsText.length - entityRange.length)
                                        entityRange.length = nsText.length - entityRange.location
                                    }
                                    if entityRange.length > 1 {
                                        entityRange.location += 1
                                        entityRange.length -= 1
                                        let hashtag = nsText.substring(with: entityRange)
                                        addedHashtags.append(hashtag)
                                    }
                                } else if case let .CustomEmoji(_, fileId) = entity.type {
                                    let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                                    if let file = inlineStickers[mediaId] as? TelegramMediaFile {
                                        emojiItems.append(RecentEmojiItem(.file(file)))
                                    } else if let file = transaction.getMedia(mediaId) as? TelegramMediaFile {
                                        emojiItems.append(RecentEmojiItem(.file(file)))
                                    }
                                }
                            }
                            break
                        }
                    }
                                    
                    let (tags, globalTags) = tagsForStoreMessage(incoming: false, attributes: attributes, media: mediaList, textEntities: entitiesAttribute?.entities, isPinned: false)
                    
                    var localTags: LocalMessageTags = []
                    for media in mediaList {
                        if let media = media as? TelegramMediaMap, media.liveBroadcastingTimeout != nil {
                            localTags.insert(.OutgoingLiveLocation)
                        }
                    }
                    
                    var messageNamespace = Namespaces.Message.Local
                    var effectiveTimestamp = timestamp
                    var sendAsPeer: Peer?
                    for attribute in attributes {
                        if let attribute = attribute as? OutgoingScheduleInfoMessageAttribute {
                            if attribute.scheduleTime == scheduleWhenOnlineTimestamp, let presence = peerPresence as? TelegramUserPresence, case let .present(statusTimestamp) = presence.status, statusTimestamp >= timestamp {
                            } else {
                                messageNamespace = Namespaces.Message.ScheduledLocal
                                effectiveTimestamp = attribute.scheduleTime
                            }
                        } else if attribute is OutgoingQuickReplyMessageAttribute {
                            messageNamespace = Namespaces.Message.QuickReplyLocal
                            effectiveTimestamp = 0
                        } else if let attribute = attribute as? SendAsMessageAttribute {
                            if let peer = transaction.getPeer(attribute.peerId) {
                                sendAsPeer = peer
                            }
                        }
                    }
                
                    var authorId: PeerId?
                    if let sendAsPeer = sendAsPeer {
                        if let peer = peer as? TelegramChannel, case let .broadcast(info) = peer.info {
                            if info.flags.contains(.messagesShouldHaveProfiles) {
                                authorId = sendAsPeer.id
                            } else {
                                authorId = peer.id
                            }
                        } else {
                            authorId = sendAsPeer.id
                        }
                    } else if let peer = peer as? TelegramChannel {
                        if case .broadcast = peer.info {
                            authorId = peer.id
                        } else if case .group = peer.info, peer.hasPermission(.canBeAnonymous) {
                            authorId = peer.id
                        } else {
                            authorId = account.peerId
                        }
                    }  else {
                        authorId = account.peerId
                    }
                    
                    if messageNamespace != Namespaces.Message.ScheduledLocal {
                        attributes.removeAll(where: { $0 is OutgoingScheduleInfoMessageAttribute })
                    }
                    if messageNamespace != Namespaces.Message.QuickReplyLocal {
                        attributes.removeAll(where: { $0 is OutgoingQuickReplyMessageAttribute })
                    }
                                        
                    if let peer = peer as? TelegramChannel {
                        switch peer.info {
                            case let .broadcast(info):
                                if messageNamespace != Namespaces.Message.ScheduledLocal && messageNamespace != Namespaces.Message.QuickReplyLocal {
                                    attributes.append(ViewCountMessageAttribute(count: 1))
                                }
                                if info.flags.contains(.messagesShouldHaveProfiles) {
                                    if sendAsPeer == nil {
                                        authorId = account.peerId
                                    }
                                }
                                if info.flags.contains(.messagesShouldHaveSignatures) {
                                    if let sendAsPeer {
                                        if sendAsPeer.id == peerId {
                                        } else {
                                            attributes.append(AuthorSignatureMessageAttribute(signature: sendAsPeer.debugDisplayTitle))
                                        }
                                    } else {
                                        attributes.append(AuthorSignatureMessageAttribute(signature: accountPeer.debugDisplayTitle))
                                    }
                                }
                            case .group:
                                break
                        }
                    }
                    
                    var threadId: Int64? = threadId
                    if threadId == nil {
                        if let replyToMessageId = replyToMessageId {
                            if let message = transaction.getMessage(replyToMessageId.messageId) {
                                if let threadIdValue = message.threadId {
                                    if threadIdValue == 1 {
                                        if let peer = transaction.getPeer(message.id.peerId), peer.isForum {
                                            threadId = threadIdValue
                                        } else {
                                            if let channel = message.peers[message.id.peerId] as? TelegramChannel, case .group = channel.info {
                                                threadId = Int64(replyToMessageId.messageId.id)
                                            }
                                        }
                                    } else {
                                        threadId = threadIdValue
                                    }
                                } else if let channel = message.peers[message.id.peerId] as? TelegramChannel, case .group = channel.info {
                                    threadId = Int64(replyToMessageId.messageId.id)
                                }
                            }
                        }
                    }
                
                    if threadId == nil, let peer = transaction.getPeer(peerId), (peer is TelegramChannel), peer.isForum {
                        threadId = 1
                    }
                    
                    storeMessages.append(StoreMessage(peerId: peerId, namespace: messageNamespace, customStableId: nil, globallyUniqueId: randomId, groupingKey: localGroupingKey, threadId: threadId, timestamp: effectiveTimestamp, flags: flags, tags: tags, globalTags: globalTags, localTags: localTags, forwardInfo: nil, authorId: authorId, text: text, attributes: attributes, media: mediaList))
                case let .forward(source, threadId, grouping, requestedAttributes, _):
                    let sourceMessage = transaction.getMessage(source)
                    // Prefer message.author, then peers snapshot, then live Postbox peer — a missing
                    // author used to silently drop the forward (no Failed bubble), which looked like
                    // "Forward did nothing until I try again" after the peer finished loading.
                    let sourceAuthor: Peer? = sourceMessage.flatMap { message in
                        message.author
                            ?? message.peers[message.id.peerId]
                            ?? transaction.getPeer(message.id.peerId)
                    }
                    if let sourceMessage = sourceMessage, let author = sourceAuthor {
                        var messageText = sourceMessage.text
                        
                        if let peer = peer as? TelegramSecretChat {
                            var isAction = false
                            for media in sourceMessage.media {
                                if let _ = media as? TelegramMediaAction {
                                    isAction = true
                                }
                            }
                            if !disableAutoremove, let messageAutoremoveTimeout = peer.messageAutoremoveTimeout, !isAction {
                                attributes.append(AutoremoveTimeoutMessageAttribute(timeout: messageAutoremoveTimeout, countdownBeginTime: nil))
                            }
                        } else if let cachedData = transaction.getPeerCachedData(peerId: peer.id), !disableAutoremove {
                            var isScheduled = false
                            for attribute in attributes {
                                if let _ = attribute as? OutgoingScheduleInfoMessageAttribute {
                                    isScheduled = true
                                    break
                                }
                            }
                            
                            if !isScheduled {
                                var messageAutoremoveTimeout: Int32?
                                if let cachedData = cachedData as? CachedUserData {
                                    if case let .known(value) = cachedData.autoremoveTimeout {
                                        messageAutoremoveTimeout = value?.effectiveValue
                                    }
                                } else if let cachedData = cachedData as? CachedGroupData {
                                    if case let .known(value) = cachedData.autoremoveTimeout {
                                        messageAutoremoveTimeout = value?.effectiveValue
                                    }
                                } else if let cachedData = cachedData as? CachedChannelData {
                                    if case let .known(value) = cachedData.autoremoveTimeout {
                                        messageAutoremoveTimeout = value?.effectiveValue
                                    }
                                }
                                
                                if let messageAutoremoveTimeout = messageAutoremoveTimeout {
                                    attributes.append(AutoremoveTimeoutMessageAttribute(timeout: messageAutoremoveTimeout, countdownBeginTime: nil))
                                }
                            }
                        }
                        
                        var forwardInfo: StoreMessageForwardInfo?
                        
                        var hideSendersNames = false
                        var hideCaptions = false
                        for attribute in requestedAttributes {
                            if let attribute = attribute as? ForwardOptionsMessageAttribute {
                                hideSendersNames = attribute.hideNames
                                hideCaptions = attribute.hideCaptions
                                break
                            }
                        }
                        
                        if sourceMessage.media.contains(where: { $0 is TelegramMediaWidget }) {
                            hideSendersNames = false
                        }
                        var hidesCaption = false
                        if hideCaptions {
                            for media in sourceMessage.media {
                                if media is TelegramMediaImage || media is TelegramMediaFile {
                                    messageText = ""
                                    hidesCaption = true
                                    break
                                }
                            }
                        }
                        
                        if let sourceId = forwardSourceId(transaction: transaction, sourceMessage: sourceMessage), peerId.namespace != Namespaces.Peer.SecretChat {
                            attributes.append(ForwardSourceInfoAttribute(messageId: sourceId))

                            if sourceId.namespace == Namespaces.Message.Cloud && peerId == account.peerId {
                                attributes.append(SourceReferenceMessageAttribute(messageId: sourceId))
                            }
                            
                            attributes.append(contentsOf: forwardedMessageAttributes(requestedAttributes: requestedAttributes, sourceAttributes: sourceMessage.attributes, forwardedMessageIds: forwardedMessageIds))

                            let ephemeralParams = ephemeralForwardParams(sourceMessage)
                            let ephemeralBotPeerId = ephemeralParams?.botPeerId
                            if sourceMessage.id.namespace == Namespaces.Message.EphemeralLocal {
                                attributes.removeAll(where: { $0 is InlineBotMessageAttribute })
                            } else if sourceMessage.id.namespace == Namespaces.Message.EphemeralAnchored, let inlineBotPeerId = ephemeralParams?.inlineBotPeerId, !attributes.contains(where: { $0 is InlineBotMessageAttribute }) {
                                attributes.append(InlineBotMessageAttribute(peerId: inlineBotPeerId, title: nil))
                            }
                            
                            var sourceReplyMarkup: ReplyMarkupMessageAttribute? = nil
                            var sourceSentViaBot = ephemeralBotPeerId != nil
                            for attribute in attributes {
                                if let attribute = attribute as? ReplyMarkupMessageAttribute {
                                    sourceReplyMarkup = attribute
                                } else if let _ = attribute as? InlineBotMessageAttribute {
                                    sourceSentViaBot = true
                                }
                            }
                            
                            if let sourceReplyMarkup = sourceReplyMarkup {
                                var rows: [ReplyMarkupRow] = []
                                loop: for row in sourceReplyMarkup.rows {
                                    var buttons: [ReplyMarkupButton] = []
                                    for button in row.buttons {
                                        if case .url = button.action {
                                            buttons.append(button)
                                        } else if case .urlAuth = button.action {
                                            buttons.append(button)
                                        } else if case let .switchInline(samePeer, query, peerTypes) = button.action, sourceSentViaBot {
                                            let samePeer = samePeer && peerId == sourceMessage.id.peerId
                                            let updatedButton = ReplyMarkupButton(title: button.titleWhenForwarded ?? button.title, titleWhenForwarded: button.titleWhenForwarded,  action: .switchInline(samePeer: samePeer, query: query, peerTypes: peerTypes), style: button.style)
                                            buttons.append(updatedButton)
                                        } else {
                                            rows.removeAll()
                                            break loop
                                        }
                                    }
                                    rows.append(ReplyMarkupRow(buttons: buttons))
                                }
                                
                                if !rows.isEmpty {
                                    attributes.append(ReplyMarkupMessageAttribute(rows: rows, flags: sourceReplyMarkup.flags, placeholder: sourceReplyMarkup.placeholder))
                                }
                            }
                            
                            if hideSendersNames && !forwardKeepsSenderHeader(media: sourceMessage.media) {
                                
                            } else if sourceMessage.id.namespace == Namespaces.Message.EphemeralLocal {
                                forwardInfo = StoreMessageForwardInfo(authorId: ephemeralParams?.authorId ?? author.id, sourceId: nil, sourceMessageId: nil, date: sourceMessage.timestamp, authorSignature: nil, psaType: nil, flags: [])
                            } else if let sourceForwardInfo = sourceMessage.forwardInfo {
                                forwardInfo = StoreMessageForwardInfo(authorId: sourceForwardInfo.author?.id, sourceId: sourceForwardInfo.source?.id, sourceMessageId: sourceForwardInfo.sourceMessageId, date: sourceForwardInfo.date, authorSignature: sourceForwardInfo.authorSignature, psaType: nil, flags: [])
                            } else {
                                if sourceMessage.id.peerId != account.peerId {
                                    var sourceId = ephemeralParams?.sourceId
                                    var sourceMessageId = ephemeralParams?.sourceMessageId
                                    if ephemeralParams == nil, case let .channel(peer) = messageMainPeer(EngineMessage(sourceMessage)), case .broadcast = peer.info {
                                        sourceId = peer.id
                                        sourceMessageId = sourceMessage.id
                                    }

                                    var authorSignature: String?
                                    for attribute in sourceMessage.attributes {
                                        if let attribute = attribute as? AuthorSignatureMessageAttribute {
                                            authorSignature = attribute.signature
                                            break
                                        }
                                    }

                                    let psaType: String? = nil

                                    let forwardAuthorId = ephemeralParams?.authorId ?? author.id
                                    forwardInfo = StoreMessageForwardInfo(authorId: forwardAuthorId, sourceId: sourceId, sourceMessageId: sourceMessageId, date: sourceMessage.timestamp, authorSignature: authorSignature, psaType: psaType, flags: [])
                                } else {
                                    forwardInfo = nil
                                }
                            }
                            
                            for attribute in requestedAttributes {
                                if attribute is ForwardVideoTimestampAttribute {
                                    attributes.append(attribute)
                                }
                            }
                        } else {
                            // A copy into a secret chat, whose own timer is already in `attributes`. The requested
                            // attributes are not necessarily the forward's own: a reply that quotes another chat's
                            // message becomes a forward carrying the reply's attributes.
                            attributes.append(contentsOf: filterMessageAttributesForOutgoingMessage(forwardCopyRequestedAttributes(sourceAttributes: sourceMessage.attributes, forwardAttributes: [], hidesCaption: hidesCaption)))
                        }
                                                
                        var messageNamespace = Namespaces.Message.Local
                        var entitiesAttribute: TextEntitiesMessageAttribute?
                        var effectiveTimestamp = timestamp
                        var sendAsPeer: Peer?
                        var threadId: Int64? = threadId
                        for attribute in attributes {
                            if let attribute = attribute as? TextEntitiesMessageAttribute {
                                entitiesAttribute = attribute
                            } else if let attribute = attribute as? OutgoingScheduleInfoMessageAttribute {
                                if attribute.scheduleTime == scheduleWhenOnlineTimestamp, let presence = peerPresence as? TelegramUserPresence, case let .present(statusTimestamp) = presence.status, statusTimestamp >= timestamp {
                                } else {
                                    messageNamespace = Namespaces.Message.ScheduledLocal
                                    effectiveTimestamp = attribute.scheduleTime
                                }
                            } else if attribute is OutgoingQuickReplyMessageAttribute {
                                messageNamespace = Namespaces.Message.QuickReplyLocal
                                effectiveTimestamp = 0
                            } else if let attribute = attribute as? ReplyMessageAttribute {
                                if let threadMessageId = attribute.threadMessageId {
                                    threadId = Int64(threadMessageId.id)
                                }
                            } else if let attribute = attribute as? SendAsMessageAttribute {
                                if let peer = transaction.getPeer(attribute.peerId) {
                                    sendAsPeer = peer
                                }
                            }
                        }
                        
                        let authorId: PeerId?
                        if let sendAsPeer = sendAsPeer {
                            authorId = sendAsPeer.id
                        } else if let peer = peer as? TelegramChannel {
                            if case .broadcast = peer.info {
                                authorId = peer.id
                            } else if case .group = peer.info, peer.hasPermission(.canBeAnonymous) {
                                authorId = peer.id
                            } else {
                                authorId = account.peerId
                            }
                        }  else {
                            authorId = account.peerId
                        }
                        
                        if messageNamespace != Namespaces.Message.ScheduledLocal {
                            attributes.removeAll(where: { $0 is OutgoingScheduleInfoMessageAttribute })
                        }
                        if messageNamespace != Namespaces.Message.QuickReplyLocal {
                            attributes.removeAll(where: { $0 is OutgoingQuickReplyMessageAttribute })
                        }
                        
                        let (tags, globalTags) = tagsForStoreMessage(incoming: false, attributes: attributes, media: sourceMessage.media, textEntities: entitiesAttribute?.entities, isPinned: false)
                        
                        let localGroupingKey = forwardGroupingKey(grouping: grouping, sourceGroupingKey: sourceMessage.groupingKey, generatedKeys: &localGroupingKeyBySourceKey)
                        
                        var augmentedMediaList = sourceMessage.media.map { media -> Media in
                            return forwardedMediaForLocalEcho(augmentMediaWithReference(.message(message: MessageReference(sourceMessage), media: media)))
                        }
                        
                        if peerId.namespace == Namespaces.Peer.SecretChat {
                            augmentedMediaList = augmentedMediaList.map(convertForwardedMediaForSecretChat)
                        }
                        
                        if threadId == nil, let peer = transaction.getPeer(peerId), peer.isForum {
                            threadId = 1
                        }
                                                
                        storeMessages.append(StoreMessage(peerId: peerId, namespace: messageNamespace, customStableId: nil, globallyUniqueId: randomId, groupingKey: localGroupingKey, threadId: threadId, timestamp: effectiveTimestamp, flags: flags, tags: tags, globalTags: globalTags, localTags: [], forwardInfo: forwardInfo, authorId: authorId, text: messageText, attributes: attributes, media: augmentedMediaList))
                    }
            }
        }
        var messageIds: [MessageId?] = []
        if !storeMessages.isEmpty {
            for emojiItem in emojiItems {
                if let entry = CodableEntry(emojiItem) {
                    let id: RecentEmojiItemId
                    switch emojiItem.content {
                    case let .file(file):
                        id = RecentEmojiItemId(file.fileId)
                    case let .text(text):
                        id = RecentEmojiItemId(text)
                    }
                    transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.LocalRecentEmoji, item: OrderedItemListEntry(id: id.rawValue, contents: entry), removeTailIfCountExceeds: 20)
                }
            }
            
            let globallyUniqueIdToMessageId = transaction.addMessages(storeMessages, location: .Random)
            for globallyUniqueId in globallyUniqueIds {
                messageIds.append(globallyUniqueIdToMessageId[globallyUniqueId])
            }
            
            if peerId.namespace == Namespaces.Peer.CloudUser {
                if case .notIncluded = transaction.getPeerChatListInclusion(peerId) {
                    transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
                }
            }
        }
        for hashtag in addedHashtags {
            addRecentlyUsedHashtag(transaction: transaction, string: hashtag)
        }
        return messageIds
    } else {
        return []
    }
}
