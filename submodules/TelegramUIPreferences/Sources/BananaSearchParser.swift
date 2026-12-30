import Foundation

public enum BananaSearchCategory: String, CaseIterable, Equatable {
    case media, files, links, music, voice, instantVideo
}

public struct BananaSearchIntent: Equatable {
    public let category: BananaSearchCategory
    public let query: String
}

/// Deliberately local and deterministic. Only an explicit supported request is understood;
/// ordinary speech, names and arbitrary search text remain literal. The UI displays the
/// corresponding existing native filter for an explicit tap before applying this result.
public enum BananaSearchParser {
    public static let maxCharacters = 256
    public static func parse(_ input: String) -> BananaSearchIntent? {
        guard input.utf8.count <= 2048, input.count <= maxCharacters else { return nil }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes: [(String, BananaSearchCategory)] = [
            ("type:round video", .instantVideo), ("find round videos", .instantVideo), ("show round videos", .instantVideo), ("найди кружки", .instantVideo), ("покажи кружки", .instantVideo),
            ("type:media", .media), ("find photos", .media), ("show photos", .media), ("find videos", .media), ("show media", .media), ("найди фото", .media), ("покажи медиа", .media), ("найди видео", .media),
            ("type:files", .files), ("find files", .files), ("show files", .files), ("найди файлы", .files), ("покажи файлы", .files), ("найди документы", .files),
            ("type:links", .links), ("find links", .links), ("show links", .links), ("найди ссылки", .links), ("покажи ссылки", .links),
            ("type:music", .music), ("find music", .music), ("show music", .music), ("найди музыку", .music), ("покажи музыку", .music),
            ("type:voice", .voice), ("find voice messages", .voice), ("show voice messages", .voice), ("найди голосовые", .voice), ("покажи голосовые", .voice)
        ]
        for (phrase, category) in prefixes {
            guard let range = text.range(of: phrase, options: [.caseInsensitive, .anchored]) else { continue }
            let suffix = text[range.upperBound...]
            guard suffix.isEmpty || suffix.first?.isWhitespace == true else { continue }
            let query = String(suffix).trimmingCharacters(in: .whitespacesAndNewlines)
            return BananaSearchIntent(category: category, query: query)
        }
        return nil
    }
}
