import Foundation
import AppBundle
import TelegramCore
import TelegramPresentationData

public struct AnvaStrings {
    private let strings: PresentationStrings
    private let bundledLocalization: Bundle?

    init(strings: PresentationStrings) {
        self.strings = strings
        let languageCodes = [strings.primaryComponent.languageCode, strings.baseLanguageCode]
        self.bundledLocalization = languageCodes.lazy.compactMap { code -> Bundle? in
            switch code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first {
            case "ru":
                return Self.russianBundle
            case "zh":
                return Self.chineseBundle
            default:
                return nil
            }
        }.first
    }

    private static let englishBundle = getAppBundle().url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init(url:))
    private static let russianBundle = getAppBundle().url(forResource: "ru", withExtension: "lproj").flatMap(Bundle.init(url:))
    private static let chineseBundle = getAppBundle().url(forResource: "zh-Hans", withExtension: "lproj").flatMap(Bundle.init(url:))

    private func localized(_ key: String, fallbackValue: String? = nil) -> String {
        let legacyKey = "Anva." + String(key.dropFirst("BotThreads.".count))
        if let value = self.strings.primaryComponent.dict[key] ?? self.strings.primaryComponent.dict[legacyKey]
            ?? self.strings.secondaryComponent?.dict[key] ?? self.strings.secondaryComponent?.dict[legacyKey] {
            return value
        }
        let fallback = fallbackValue ?? Self.englishBundle?.localizedString(forKey: key, value: nil, table: "BotThreads")
        return self.bundledLocalization?.localizedString(forKey: key, value: fallback, table: "BotThreads") ?? fallback ?? key
    }

    public static func newThreadMenuTitle(strings: PresentationStrings) -> String {
        return Self(strings: strings).localized("BotThreads.NewThreadMenuAction", fallbackValue: strings.Chat_NewThreadInfo_Title)
    }

    public static func messageActionsTitle(strings: PresentationStrings) -> String {
        return Self(strings: strings).localized("BotThreads.MessageActions", fallbackValue: "Message Actions")
    }

    var homeTitle: String {
        return self.localized("BotThreads.Home")
    }

    var draftLabel: String {
        return self.strings.DialogList_Draft
    }

    func draftMediaLabel(_ mediaType: EngineChatList.MediaDraftContentType) -> String {
        switch mediaType {
        case .audio:
            return self.strings.Message_Audio
        case .video:
            return self.strings.Message_VideoMessage
        }
    }

    var markAllAsRead: String {
        return self.localized("BotThreads.MarkAllAsRead", fallbackValue: self.strings.ChatList_Context_MarkAllAsRead)
    }

    var botsTitle: String {
        return self.localized("BotThreads.Bots")
    }

    var managedBotsEmptyTitle: String {
        return self.localized("BotThreads.ManagedBotsEmpty")
    }

    var managedBotsErrorTitle: String {
        return self.localized("BotThreads.ManagedBotsError")
    }

    var searchPlaceholder: String {
        return self.localized("BotThreads.SearchPlaceholder")
    }

    var messageSearchResults: String {
        return self.localized("BotThreads.MessageSearchResults")
    }

    var emptyTitle: String {
        return self.localized("BotThreads.EmptyTitle")
    }

    var emptyBody: String {
        return self.localized("BotThreads.EmptyBody")
    }

    var emptyAction: String {
        return self.localized("BotThreads.EmptyAction")
    }

    var noResults: String {
        return self.localized("BotThreads.NoResults")
    }

    var unknownBot: String {
        return self.localized("BotThreads.Bot")
    }

    var noMessages: String {
        return self.localized("BotThreads.NoMessages")
    }

    func youPrefix(_ text: String) -> String {
        return self.localized("BotThreads.YouPrefix").replacingOccurrences(of: "%@", with: text)
    }

    var pin: String {
        return self.strings.ChatList_Context_Pin
    }

    var unpin: String {
        return self.strings.ChatList_Context_Unpin
    }

    var rename: String {
        return self.localized("BotThreads.Rename")
    }

    var remove: String {
        return self.localized("BotThreads.Remove")
    }

    var renameTitle: String {
        return self.localized("BotThreads.RenameTitle")
    }

    var renamePlaceholder: String {
        return self.localized("BotThreads.RenamePlaceholder")
    }

    var cancel: String {
        return self.strings.Common_Cancel
    }

    var save: String {
        return self.strings.Common_Save
    }

    var close: String {
        return self.strings.Common_Close
    }

    var pickerTitle: String {
        return self.localized("BotThreads.EmptyAction")
    }

    var pickerBotSubtitle: String {
        return self.localized("BotThreads.Bot")
    }

    var pickerEmptyTitle: String {
        return self.localized("BotThreads.PickerEmptyTitle")
    }

    func mediaLabel(for media: EngineMedia) -> String {
        switch media {
        case .image:
            return self.localized("BotThreads.MediaPhoto")
        case let .file(file):
            if file.isVideoSticker || file.isAnimatedSticker || file.isSticker {
                return self.localized("BotThreads.MediaSticker")
            } else if file.isAnimated {
                return "[GIF]"
            } else if file.isVideo {
                return self.localized("BotThreads.MediaVideo")
            } else if file.isVoice {
                return self.localized("BotThreads.MediaVoice")
            } else if file.isMusic {
                return self.localized("BotThreads.MediaAudio")
            } else {
                return self.localized("BotThreads.MediaFile")
            }
        case .geo:
            return self.localized("BotThreads.MediaLocation")
        case .contact:
            return self.localized("BotThreads.MediaContact")
        case .poll:
            return self.localized("BotThreads.MediaPoll")
        case .webpage:
            return self.localized("BotThreads.MediaLink")
        case .todo:
            return self.localized("BotThreads.MediaChecklist")
        case .story:
            return self.localized("BotThreads.MediaStory")
        case .invoice:
            return self.localized("BotThreads.MediaInvoice")
        case .dice:
            return self.localized("BotThreads.MediaDice")
        case .game:
            return self.localized("BotThreads.MediaGame")
        case .action:
            return ""
        case .widget, .expiredContent, .unsupported, .webFile, .giveaway, .giveawayResults, .paidContent, .liveStream, .custom:
            return self.localized("BotThreads.MediaMessage")
        }
    }

    func formatTimestamp(_ timestamp: Int32, now: Int32 = Int32(Date().timeIntervalSince1970)) -> String {
        if timestamp <= 0 {
            return ""
        }
        let delta = now - timestamp
        if delta >= 0 && delta < 60 {
            return self.localized("BotThreads.JustNow")
        }

        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let nowDate = Date(timeIntervalSince1970: TimeInterval(now))
        let calendar = Calendar.current

        if calendar.isDate(date, inSameDayAs: nowDate) {
            return AnvaStrings.timeFormatter.string(from: date)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: nowDate), calendar.isDate(date, inSameDayAs: yesterday) {
            return self.localized("BotThreads.Yesterday")
        }

        let dateYear = calendar.component(.year, from: date)
        let nowYear = calendar.component(.year, from: nowDate)
        if dateYear == nowYear {
            return AnvaStrings.monthDayFormatter.string(from: date)
        }
        return AnvaStrings.yearMonthDayFormatter.string(from: date)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd"
        return formatter
    }()

    private static let yearMonthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/MM/dd"
        return formatter
    }()
}
