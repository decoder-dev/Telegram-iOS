import Postbox

/// Packed video is an internal playback representation. Its unmasked pixels must not leave
/// the app as an original, preview frame, live-photo pair or alternative quality.
public enum VideoRawExportPolicy {
    /// Scan *all* video attributes. An empty or unrecognised, but present, display envelope
    /// still requires the compositor. Neither a round flag nor a Premium flag authenticates it.
    public static func requiresComposition(_ media: Media) -> Bool {
        var remaining = 128
        // No allocations for ordinary leaves; bound *visits* (including aliases/cycles),
        // not just unique identities, so a malformed graph cannot force an unbounded scan.
        func check(_ value: Media) -> Bool {
            guard remaining > 0 else { return true }
            remaining -= 1
            if let file = value as? TelegramMediaFile {
                if case let .message(parent)? = file.partialReference, parent.requiresCompositionForRawExport { return true }
                if file.attributes.contains(where: {
                    if case let .Video(_, _, _, _, _, _, metadata) = $0 { return metadata != nil }
                    return false
                }) { return true }
                return file.alternativeRepresentations.contains(where: check)
            } else if let image = value as? TelegramMediaImage {
                if case let .message(parent)? = image.partialReference, parent.requiresCompositionForRawExport { return true }
                return image.video.map(check) ?? false
            } else if let page = value as? TelegramMediaWebpage, case let .Loaded(content) = page.content {
                return (content.file.map(check) ?? false) || (content.image.map(check) ?? false)
            } else if let paid = value as? TelegramMediaPaidContent {
                return paid.extendedMedia.contains {
                    if case let .full(media) = $0 { return check(media) }
                    return false
                }
            } else if let invoice = value as? TelegramMediaInvoice, case let .full(media)? = invoice.extendedMedia {
                return check(media)
            }
            return false
        }
        return check(media)
    }

    /// Do not parse the legacy authoring payload in order to decide privacy. Its *presence*
    /// is enough, even if an older build doesn't know the schema or the data is corrupt.
    public static func hasLegacyMarker(_ attributes: [MessageAttribute]) -> Bool {
        return attributes.contains { ($0 as? DerivedDataMessageAttribute)?.data["dualRoundVideo"] != nil }
    }

    public static func requiresComposition(_ message: Message) -> Bool {
        return hasLegacyMarker(message.attributes) || message.effectiveMedia.contains(where: requiresComposition)
    }

    public static func requiresComposition(_ reference: AnyMediaReference) -> Bool {
        if case let .message(parent, _) = reference, parent.requiresCompositionForRawExport { return true }
        return requiresComposition(reference.media)
    }
}
