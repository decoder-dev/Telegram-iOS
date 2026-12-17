import Foundation
import TelegramCore

private let newsWordPattern = try? NSRegularExpression(pattern: "[\\p{L}\\p{M}\\p{N}]+")

public func newsSearchMatchRanges(in text: String, queryWords: [String]) -> [NSRange] {
    guard !queryWords.isEmpty, let newsWordPattern else {
        return []
    }
    let string = text as NSString
    let fullRange = NSRange(location: 0, length: string.length)
    return newsWordPattern.matches(in: text, range: fullRange).compactMap { word in
        return queryWords
            .map { string.range(of: $0, options: [.anchored, .caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: word.range) }
            .filter { $0.location != NSNotFound }
            .max { $0.length < $1.length }
    }
}

public func newsSearchSnippetStart(_ text: String, firstMatchOffset: Int) -> Int {
    guard firstMatchOffset > 24, let newsWordPattern else {
        return 0
    }
    let origin = min(firstMatchOffset, text.utf16.count)
    let leadingText = NSRange(location: 0, length: origin)
    return newsWordPattern.matches(in: text, range: leadingText).last { origin - $0.range.location > 12 }?.range.location ?? 0
}

public func newsPreviewTextSuffix(_ text: String, entities: [MessageTextEntity], from start: Int) -> (text: String, entities: [MessageTextEntity]) {
    let string = text as NSString
    guard start > 0 else {
        return (text, entities)
    }
    guard start < string.length else {
        return ("", [])
    }
    let character = string.rangeOfComposedCharacterSequence(at: start)
    let cut = character.location == start ? start : NSMaxRange(character)
    let shiftedEntities: [MessageTextEntity] = entities.compactMap { entity in
        guard entity.range.upperBound > cut else {
            return nil
        }
        if entity.range.lowerBound < cut {
            switch entity.type {
            case .CustomEmoji, .FormattedDate:
                return nil
            default:
                break
            }
        }
        return MessageTextEntity(range: max(0, entity.range.lowerBound - cut) ..< (entity.range.upperBound - cut), type: entity.type)
    }
    return (string.substring(from: cut), shiftedEntities)
}

/// A post's text cut to `maxLength` UTF-16 units (the unit entity ranges count in), with its entities cut to
/// match. A feed row shows three lines and is built on the main thread as it scrolls in, where building and
/// typesetting the whole of a long post cost as much as the rest of the row.
///
/// The cut never splits a composed character. An entity that runs past it is shortened, except a custom emoji
/// or a formatted date, which stand for their whole range and are dropped.
public func newsPreviewTextPrefix(_ text: String, entities: [MessageTextEntity], maxLength: Int) -> (text: String, entities: [MessageTextEntity]) {
    let string = text as NSString
    guard string.length > maxLength else {
        return (text, entities)
    }
    let cut = string.rangeOfComposedCharacterSequence(at: max(0, maxLength)).location
    var result: [MessageTextEntity] = []
    for entity in entities {
        if entity.range.lowerBound >= cut {
            continue
        }
        if entity.range.upperBound <= cut {
            result.append(entity)
            continue
        }
        switch entity.type {
        case .CustomEmoji, .FormattedDate:
            continue
        default:
            result.append(MessageTextEntity(range: entity.range.lowerBound ..< cut, type: entity.type))
        }
    }
    return (string.substring(to: cut), result)
}
