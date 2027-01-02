import Foundation

/// A suggestion always targets one complete Character immediately before a
/// UTF-16 caret. Do not copy the draft prefix (or its attributed attachments)
/// on every geometry update. A caret in the middle of a surrogate, flag or
/// joined grapheme must not replace part of that character.
public func chatTextInputPrecedingComposedCharacter(in string: NSString, caretOffset: Int) -> (range: NSRange, value: String)? {
    let end = min(string.length, max(0, caretOffset))
    guard end > 0 else {
        return nil
    }
    let composed = string.rangeOfComposedCharacterSequence(at: end - 1)
    guard NSMaxRange(composed) == end else {
        return nil
    }
    // Foundation provides the containing composed sequence, so this is only
    // the local sequence, not an attributed substring up to the caret.
    guard let character = string.substring(with: composed).last else {
        return nil
    }
    let value = String(character)
    let length = (value as NSString).length
    guard length > 0, length <= composed.length else {
        return nil
    }
    return (NSRange(location: end - length, length: length), value)
}
