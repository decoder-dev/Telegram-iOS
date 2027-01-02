import Foundation
import UIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import Contacts
import Display
import TelegramUIPreferences
import AppBundle
import Sunrise
import PresentationStrings

public struct PresentationDateTimeFormat: Equatable {
    public let timeFormat: PresentationTimeFormat
    public let dateFormat: PresentationDateFormat
    public let dateSeparator: String
    public let dateSuffix: String
    public let requiresFullYear: Bool
    public let decimalSeparator: String
    public let groupingSeparator: String
    
    public init() {
        self.timeFormat = .regular
        self.dateFormat = .monthFirst
        self.dateSeparator = "."
        self.dateSuffix = ""
        self.requiresFullYear = false
        self.decimalSeparator = "."
        self.groupingSeparator = "."
    }
    
    public init(timeFormat: PresentationTimeFormat, dateFormat: PresentationDateFormat, dateSeparator: String, dateSuffix: String, requiresFullYear: Bool, decimalSeparator: String, groupingSeparator: String) {
        self.timeFormat = timeFormat
        self.dateFormat = dateFormat
        self.dateSeparator = dateSeparator
        self.dateSuffix = dateSuffix
        self.requiresFullYear = requiresFullYear
        self.decimalSeparator = decimalSeparator
        self.groupingSeparator = groupingSeparator
    }
}

public struct PresentationAppIcon: Equatable {
    public let name: String
    public let imageName: String
    public let isDefault: Bool
    public let isPremium: Bool
    
    public init(name: String, imageName: String, isDefault: Bool = false, isPremium: Bool = false) {
        self.name = name
        self.imageName = imageName
        self.isDefault = isDefault
        self.isPremium = isPremium
    }
}

public enum PresentationTimeFormat {
    case regular
    case military
}

public enum PresentationDateFormat {
    case monthFirst
    case dayFirst
}

public struct PresentationChatBubbleCorners: Equatable, Hashable {
    public var mainRadius: CGFloat
    public var auxiliaryRadius: CGFloat
    public var mergeBubbleCorners: Bool
    public var hasTails: Bool
    // Mirrors PresentationChatBubbleSettings.bubbleMode. Only the app's presentation data carries false: every other
    // constructor keeps the default, so surfaces outside the chat keep their bubbles.
    public var bubbleMode: Bool
    // Mirrors PresentationChatBubbleSettings.serifMessageFont: message text is set in New York.
    public var serifMessageText: Bool
    
    public init(mainRadius: CGFloat, auxiliaryRadius: CGFloat, mergeBubbleCorners: Bool, hasTails: Bool = true, bubbleMode: Bool = true, serifMessageText: Bool = false) {
        self.mainRadius = mainRadius
        self.auxiliaryRadius = auxiliaryRadius
        self.mergeBubbleCorners = mergeBubbleCorners
        self.hasTails = hasTails
        self.bubbleMode = bubbleMode
        self.serifMessageText = serifMessageText
    }
    
    /// The corners the app's presentation data takes from the stored settings.
    public init(settings: PresentationChatBubbleSettings) {
        self.init(mainRadius: CGFloat(settings.mainRadius), auxiliaryRadius: CGFloat(settings.auxiliaryRadius), mergeBubbleCorners: settings.mergeBubbleCorners, bubbleMode: settings.bubbleMode, serifMessageText: settings.serifMessageFont)
    }
}

/// Message-style tails with the user's selected corner geometry.
public func higChatBubbleCorners(from settings: PresentationChatBubbleSettings) -> PresentationChatBubbleCorners {
    let mainRadius = CGFloat(max(4, min(30, settings.mainRadius)))
    // Smooth auxiliary curve: starts equal to mainRadius at 4pt, grows at 40% rate.
    // Result: r=4→4, r=8→5, r=12→7, r=20→10, r=24→12, r=30→14
    let auxiliaryRadius = floor(4.0 + (mainRadius - 4.0) * 0.4)
    return PresentationChatBubbleCorners(
        mainRadius: mainRadius,
        auxiliaryRadius: min(mainRadius, max(0, auxiliaryRadius)),
        mergeBubbleCorners: settings.mergeBubbleCorners,
        hasTails: true
    )
}

public func forkNormalizedThemeSettings(_ settings: PresentationThemeSettings) -> PresentationThemeSettings {
    var updated = settings
    updated.automaticThemeSwitchSetting.force = false
    updated.automaticThemeSwitchSetting.trigger = .explicitNone
    return updated
}

public func forkSavedMessagesMenuTitle(_ strings: PresentationStrings) -> String {
    switch String(strings.primaryComponent.languageCode.prefix(2)).lowercased() {
    case "ru", "uk", "be": return "В Избранное"
    default: return "Save to Saved Messages"
    }
}

/// Title for the message context-menu entry that opens a message's saved edit history.
public func forkEditHistoryMenuTitle(_ strings: PresentationStrings) -> String {
    switch String(strings.primaryComponent.languageCode.prefix(2)).lowercased() {
    case "ru", "uk", "be":
        return "История изменений"
    default:
        return "Edit History"
    }
}

/// Customization row: whether recently-used emoji feed the reaction picker.
public func forkUseRecentEmojiInReactionsTitle(_ strings: PresentationStrings) -> String {
    switch String(strings.primaryComponent.languageCode.prefix(2)).lowercased() {
    case "ru", "uk", "be":
        return "Недавние эмодзи в реакциях"
    default:
        return "Recent Emoji in Reactions"
    }
}

public func forkUseRecentEmojiInReactionsInfo(_ strings: PresentationStrings) -> String {
    switch String(strings.primaryComponent.languageCode.prefix(2)).lowercased() {
    case "ru", "uk", "be":
        return "Показывать недавно использованные эмодзи при выборе реакции. Если выключено, доступны только стандартные реакции и те, что разрешены в канале."
    default:
        return "Offer recently used emoji when picking a reaction. When off, only the standard reactions — and whichever ones a channel allows — are available."
    }
}

/// Title for the Settings row that opens the fork's Extras screen. It used to sit inside Privacy
/// and Security, which is not where anyone looks for it — it now lives in the main Settings list
/// next to Developer Mode, and shares the same bilingual pattern.
public func forkExtrasSettingsTitle(_ strings: PresentationStrings) -> String {
    switch String(strings.primaryComponent.languageCode.prefix(2)).lowercased() {
    case "ru", "uk", "be":
        return "Дополнительно"
    default:
        return "Extras"
    }
}

/// Title for the Settings row that opens the debug screen. No entry exists for this in the
/// localisation catalogue, so it follows the same bilingual pattern as the fork's other custom
/// Settings strings.
public func forkDeveloperModeSettingsTitle(_ strings: PresentationStrings) -> String {
    switch String(strings.primaryComponent.languageCode.prefix(2)).lowercased() {
    case "ru", "uk", "be":
        return "Режим разработчика"
    default:
        return "Developer Mode"
    }
}

public func forkCustomizationSettingsTitle(_ strings: PresentationStrings) -> String {
    switch String(strings.primaryComponent.languageCode.prefix(2)).lowercased() {
    case "ru", "uk", "be":
        return "Кастомизация"
    default:
        return "Customization"
    }
}

public final class PresentationData: Equatable {
    public let strings: PresentationStrings
    public let theme: PresentationTheme
    public let autoNightModeTriggered: Bool
    public let chatWallpaper: TelegramWallpaper
    public let chatFontSize: PresentationFontSize
    public let chatBubbleCorners: PresentationChatBubbleCorners
    public let listsFontSize: PresentationFontSize
    public let dateTimeFormat: PresentationDateTimeFormat
    public let nameDisplayOrder: PresentationPersonNameOrder
    public let nameSortOrder: PresentationPersonNameOrder
    public let reduceMotion: Bool
    public let largeEmoji: Bool
    
    public init(strings: PresentationStrings, theme: PresentationTheme, autoNightModeTriggered: Bool, chatWallpaper: TelegramWallpaper, chatFontSize: PresentationFontSize, chatBubbleCorners: PresentationChatBubbleCorners, listsFontSize: PresentationFontSize, dateTimeFormat: PresentationDateTimeFormat, nameDisplayOrder: PresentationPersonNameOrder, nameSortOrder: PresentationPersonNameOrder, reduceMotion: Bool, largeEmoji: Bool) {
        self.strings = strings
        self.theme = theme
        self.autoNightModeTriggered = autoNightModeTriggered
        self.chatWallpaper = chatWallpaper
        self.chatFontSize = chatFontSize
        self.chatBubbleCorners = chatBubbleCorners
        self.listsFontSize = listsFontSize
        self.dateTimeFormat = dateTimeFormat
        self.nameDisplayOrder = nameDisplayOrder
        self.nameSortOrder = nameSortOrder
        self.reduceMotion = reduceMotion
        self.largeEmoji = largeEmoji
        
        if !theme.preview {
            // Settings icons follow the theme: BananaGram themes paint them in their accent, the others keep the stock colours.
            if theme.name.string.hasPrefix("BananaGram") {
                forkUpdateSettingsIconTint(ForkSettingsIconTint(fill: theme.list.itemCheckColors.fillColor, glyph: theme.list.itemCheckColors.foregroundColor))
            } else {
                forkUpdateSettingsIconTint(nil)
            }
        }
    }
    
    public func withUpdated(theme: PresentationTheme) -> PresentationData {
        return PresentationData(strings: self.strings, theme: theme, autoNightModeTriggered: self.autoNightModeTriggered, chatWallpaper: self.chatWallpaper, chatFontSize: self.chatFontSize, chatBubbleCorners: self.chatBubbleCorners, listsFontSize: self.listsFontSize, dateTimeFormat: self.dateTimeFormat, nameDisplayOrder: self.nameDisplayOrder, nameSortOrder: self.nameSortOrder, reduceMotion: self.reduceMotion, largeEmoji: self.largeEmoji)
    }
    
    public func withUpdated(chatWallpaper: TelegramWallpaper) -> PresentationData {
        return PresentationData(strings: self.strings, theme: self.theme, autoNightModeTriggered: self.autoNightModeTriggered, chatWallpaper: chatWallpaper, chatFontSize: self.chatFontSize, chatBubbleCorners: self.chatBubbleCorners, listsFontSize: self.listsFontSize, dateTimeFormat: self.dateTimeFormat, nameDisplayOrder: self.nameDisplayOrder, nameSortOrder: self.nameSortOrder, reduceMotion: self.reduceMotion, largeEmoji: self.largeEmoji)
    }
    
    public func withUpdate(listsFontSize: PresentationFontSize) -> PresentationData {
        return PresentationData(strings: self.strings, theme: self.theme, autoNightModeTriggered: self.autoNightModeTriggered, chatWallpaper: self.chatWallpaper, chatFontSize: self.chatFontSize, chatBubbleCorners: self.chatBubbleCorners, listsFontSize: listsFontSize, dateTimeFormat: self.dateTimeFormat, nameDisplayOrder: self.nameDisplayOrder, nameSortOrder: self.nameSortOrder, reduceMotion: self.reduceMotion, largeEmoji: self.largeEmoji)
    }
    
    public static func ==(lhs: PresentationData, rhs: PresentationData) -> Bool {
        return lhs.strings === rhs.strings && lhs.theme === rhs.theme && lhs.autoNightModeTriggered == rhs.autoNightModeTriggered && lhs.chatWallpaper == rhs.chatWallpaper && lhs.chatFontSize == rhs.chatFontSize && lhs.chatBubbleCorners == rhs.chatBubbleCorners && lhs.listsFontSize == rhs.listsFontSize && lhs.dateTimeFormat == rhs.dateTimeFormat && lhs.reduceMotion == rhs.reduceMotion && lhs.largeEmoji == rhs.largeEmoji
    }
}

// Keep core controls readable when an older Russian pack lacks newer keys.
// Downloaded translations always win. Other languages retain their normal fallback.
private let russianInterfaceFallback: [String: String] = [
    "Common.Cancel": "Отмена",
    "Common.Edit": "Изм.",
    "Common.Done": "Готово",
    "Common.Close": "Закрыть",
    "Common.Delete": "Удалить",
    "Common.Search": "Поиск",
    "Common.Back": "Назад",
    "Common.More": "Ещё",
    "State.Connecting": "Соединение…",
    "State.connecting": "соединение…",
    "State.ConnectingToProxy": "Подключение к прокси…",
    "State.ConnectingToProxyInfo": "Нажмите для настройки",
    "State.Updating": "Обновление…",
    "State.WaitingForNetwork": "Ожидание сети",
    "ChatState.Connecting": "соединение…",
    "ChatState.ConnectingToProxy": "подключение к прокси…",
    "ChatState.Updating": "обновление…",
    "ChatState.WaitingForNetwork": "ожидание сети…",
    "DialogList.TabTitle": "Чаты",
    "DialogList.Title": "Чаты",
    "DialogList.SearchLabel": "Поиск сообщений и людей",
    "DialogList.SearchLabelCompact": "Поиск",
    "DialogList.SearchSectionDialogs": "Чаты и контакты",
    "DialogList.SearchSectionChats": "Чаты",
    "DialogList.SearchSectionGlobal": "Глобальный поиск",
    "DialogList.SearchSectionMessages": "Сообщения",
    "DialogList.SearchSectionRecent": "Недавние",
    "DialogList.SearchSectionTopics": "Темы",
    "DialogList.SearchSectionMessagesIn": "Сообщения в %@",
    "DialogList.SearchSectionPublicPosts": "Публичные посты",
    "DialogList.Draft": "Черновик",
    "DialogList.SavedMessages": "Избранное",
    "Contacts.TabTitle": "Контакты",
    "Contacts.Title": "Контакты",
    "Calls.TabTitle": "Звонки",
    "CallSettings.RecentCalls": "Недавние звонки",
    "Settings.Title": "Настройки",
    "Settings.MyProfile": "Мой профиль",
    "Settings.MyStories": "Мои истории",
    "Settings.SetPhoto": "Выбрать фото",
    "Settings.SetProfilePhoto": "Выбрать фотографию",
    "Settings.SetProfilePhotoOrVideo": "Выбрать фото или видео",
    "Settings.SetNewProfilePhotoOrVideo": "Выбрать новое фото или видео",
    "Settings.SetUsername": "Выбрать имя пользователя",
    "Settings.PhoneNumber": "Изменить номер",
    "Settings.NotificationsAndSounds": "Уведомления и звуки",
    "Settings.PrivacySettings": "Конфиденциальность",
    "Settings.Devices": "Устройства",
    "Settings.ChatFolders": "Папки с чатами",
    "Settings.SavedMessages": "Избранное",
    "Settings.Proxy": "Прокси",
    "Settings.ProxyConnecting": "Соединение…",
    "AuthSessions.DevicesTitle": "Устройства",
    "ChatList.Archive": "Архив",
    "Appearance.Other": "Прочее",
    "Appearance.AppIcon": "Значок приложения",
    "Appearance.AppIconDefault": "По умолчанию",
    "Appearance.TextSizeSetting": "Размер текста",
    "Appearance.TextSize.Automatic": "Системный",
    "Appearance.TextSize.Title": "Размер текста",
    "Appearance.TextSize.UseSystem": "Системный размер текста",
    "Appearance.TextSize.Apply": "Применить",
    "Appearance.TextSize.FontDefault": "По умолчанию",
    "Appearance.BubbleCornersSetting": "Углы сообщений",
    "Appearance.BubbleCorners.Title": "Углы сообщений",
    "Appearance.BubbleCorners.AdjustAdjacent": "Сглаживать соседние углы",
    "Appearance.BubbleCorners.Apply": "Применить",
    "AppearanceSettings.Animations": "Анимации",
    "Appearance.SendWithCmdEnter": "Отправлять по ⌘+Enter",
    "Appearance.ShowNextMediaOnTap": "Листать фото по нажатию",
    "Appearance.ShowNextMediaOnTapInfo": "Нажимайте у края экрана, чтобы переходить между фотографиями.",
    "ChatSettings.StickersAndReactions": "Стикеры и эмодзи",
    "Settings.YourColor": "Ваш цвет",
    "Appearance.PreviewReplyAuthor": "Саша",
    "Appearance.PreviewReplyText": "Доброе утро! 👋",
    "Appearance.PreviewIncomingText": "Знаешь, который час?",
    "Appearance.PreviewOutgoingText": "В Токио утро 😎",
    "Themes.Title": "Темы для чатов",
    "Settings.ChatBackground": "Обои для чатов",
    "ChatList.ArchivedChatsTitle": "Архив чатов",
    "ChatList.Tabs.All": "Все",
    "ChatList.Tabs.AllChats": "Все чаты",
    "ChatList.FolderAllChats": "Все чаты",
    "ChatList.ContextMenuBadgeNew": "НОВОЕ",
    "ChatList.Search.FilterChats": "Чаты",
    "ChatList.Search.FilterTopics": "Темы",
    "ChatList.Search.FilterMedia": "Медиа",
    "ChatList.Search.FilterLinks": "Ссылки",
    "ChatList.Search.FilterFiles": "Файлы",
    "ChatList.Search.FilterMusic": "Музыка",
    "ChatList.Search.FilterVoice": "Голосовые",
    "ChatList.Search.FilterDownloads": "Загрузки",
    "ChatList.Search.FilterChannels": "Каналы",
    "ChatList.Search.FilterApps": "Приложения",
    "ChatList.Search.FilterPublicPosts": "Публичные посты",
    "ChatList.Search.FilterGlobalPosts": "Посты",
    "ChatList.Search.SectionRecommendedChannels": "Похожие каналы",
    "ChatList.Search.SectionLocalChannels": "Мои каналы",
    "ChatList.Search.SectionActionShowLess": "Свернуть",
    "ChatList.Search.SectionActionShowMore": "Показать ещё",
    "ChatList.Search.SectionPopularApps": "Популярные приложения",
    "ChatList.Search.SectionRecentApps": "Мои приложения",
    "ChatList.Search.SectionApps": "Приложения",
    "ChatList.ClearSearchHistory.Confirm": "Очистить",
    "ChatSearch.SearchPlaceholder": "Поиск",
    "WebSearch.RecentSectionTitle": "Недавние",
    "WebSearch.RecentSectionClear": "Очистить",
    "Conversation.InputTextPlaceholder": "Сообщение",
    "Conversation.PinnedMessage": "Закреплённое сообщение",
    "Conversation.SavedMessages": "Избранное",
    "Conversation.ReplyMessagePanelTitle": "Ответ для %@",
    "Conversation.Search": "Поиск",
    "Conversation.FilePhotoOrVideo": "Фото или видео",
    "Conversation.FileICloudDrive": "iCloud Drive",
    "Chat.ReplyPanel.ReplyTo": "В ответ: %@",
    "Chat.ReplyPanel.AccessibilityReplyToMessageFrom": "Ответ на сообщение от %@",
    "Chat.ReplyPanel.AccessibilityReplyToYourMessage": "Ответ на ваше сообщение",
    "Chat.ReplyPanel.AccessibilityReplyToMessage": "Ответ на сообщение",
    "MediaPicker.Send": "Отправить",
    "MediaPicker.AddCaption": "Добавить подпись…",
    "AttachmentMenu.PhotoOrVideo": "Фото или видео",
    "VoiceOver.Navigation.Compose": "Новое сообщение",
    "VoiceOver.Navigation.Search": "Поиск",
    "VoiceOver.Navigation.ProxySettings": "Настройки прокси",
    "VoiceOver.Keyboard": "Клавиатура",
    "VoiceOver.Stickers": "Стикеры",
    "EmojiInput.TabEmoji": "Эмодзи",
    "Compose.NewMessage": "Новое сообщение",
    "News.Title": "Новости",
    "PeerInfo.SavedMessagesTabTitle": "Избранное",
    "Chat.SavedMessagesTabInfoText": "Сообщения, которые вы отправили в [Избранное]()",
    "Conversation.ChecksTooltip.Read": "Прочитано",
    "Channel.NotificationLoading": "Загрузка…",
    "Chat.ContextMenuReadDate.ReadAvailablePrefix": "Прочитано",
    "Chat.ContextMenuReadDate.ReadAvailableBadge": "Узнать когда",
    "Chat.ContextMenuReadDate.ReadFormat": "Прочитано %@",
    "Chat.PrivateMessageEditTimestamp.Date": "Изменено %@",
    "Chat.PrivateMessageEditTimestamp.TodayAt": "Изменено сегодня в %@",
    "Chat.PrivateMessageEditTimestamp.YesterdayAt": "Изменено вчера в %@",
    "Chat.PrivateMessageSeenTimestamp.Date": "Прочитано %@",
    "Chat.PrivateMessageSeenTimestamp.TodayAt": "Прочитано сегодня в %@",
    "Chat.PrivateMessageSeenTimestamp.YesterdayAt": "Прочитано вчера в %@",
    "Chat.PrivateMessageSentTimestamp.Date": "Отправлено %@",
    "Chat.PrivateMessageSentTimestamp.TodayAt": "Отправлено сегодня в %@",
    "Chat.PrivateMessageSentTimestamp.YesterdayAt": "Отправлено вчера в %@",
    "VoiceOver.Media.PlaybackRate": "Скорость воспроизведения",
    "VoiceOver.Media.PlaybackRateNormal": "Обычная",
    "VoiceOver.Media.PlaybackRateFast": "Быстрая",
    "VoiceOver.Media.PlaybackRateChange": "Коснитесь дважды, чтобы изменить",
    "VoiceOver.Media.PlaybackStop": "Остановить воспроизведение",
    "VoiceOver.Media.PlaybackPlay": "Воспроизвести",
    "VoiceOver.Media.PlaybackPause": "Пауза",
    "VoiceOver.Media.PreviousTrack": "Предыдущий трек",
    "VoiceOver.Media.NextTrack": "Следующий трек",
    "VoiceOver.Media.PlaybackOrder": "Порядок воспроизведения",
    "VoiceOver.Media.PlaybackOrderRegular": "По порядку",
    "VoiceOver.Media.PlaybackOrderReversed": "В обратном порядке",
    "VoiceOver.Media.PlaybackOrderShuffle": "Вперемешку",
    "VoiceOver.Media.Repeat": "Повтор",
    "VoiceOver.Media.RepeatAll": "Все треки",
    "VoiceOver.Media.RepeatOne": "Один трек",
    "Conversation.ContextMenuCopy": "Скопировать",
    "Conversation.ContextMenuDelete": "Удалить",
    "Conversation.ContextMenuForward": "Переслать",
    "Conversation.ContextMenuMore": "Ещё…",
    "Conversation.ContextMenuReply": "Ответить",
    "Conversation.ContextMenuSelect": "Выбрать",
    "Conversation.ContextMenuQuote": "Цитировать",
    "PeerInfo.ButtonMessage": "Написать",
    "PeerInfo.ButtonDiscuss": "Обсудить",
    "PeerInfo.ButtonCall": "Звонок",
    "PeerInfo.ButtonVideoCall": "Видео",
    "PeerInfo.ButtonMute": "Без звука",
    "PeerInfo.ButtonUnmute": "Со звуком",
    "PeerInfo.ButtonMore": "Ещё",
    "PeerInfo.ButtonSearch": "Поиск",
    "PeerInfo.ButtonLeave": "Выйти",
    "PeerInfo.ButtonStop": "Стоп",
    "PeerInfo.ButtonAddMember": "Добавить",
    "PeerInfo.ButtonVoiceChat": "Голосовой чат",
    "PeerInfo.ButtonLiveStream": "Эфир",
    "Month.GenJanuary": "января",
    "Month.GenFebruary": "февраля",
    "Month.GenMarch": "марта",
    "Month.GenApril": "апреля",
    "Month.GenMay": "мая",
    "Month.GenJune": "июня",
    "Month.GenJuly": "июля",
    "Month.GenAugust": "августа",
    "Month.GenSeptember": "сентября",
    "Month.GenOctober": "октября",
    "Month.GenNovember": "ноября",
    "Month.GenDecember": "декабря",
    "Weekday.ShortMonday": "пн",
    "Weekday.ShortTuesday": "вт",
    "Weekday.ShortWednesday": "ср",
    "Weekday.ShortThursday": "чт",
    "Weekday.ShortFriday": "пт",
    "Weekday.ShortSaturday": "сб",
    "Weekday.ShortSunday": "вс",
    "Date.ChatDateHeader": "%2$@ %1$@",
    "Date.ChatDateHeaderYear": "%2$@ %1$@ %3$@",
    "Weekday.Today": "Сегодня",
    "Weekday.Yesterday": "Вчера",
    "Presence.online": "в сети",
    "LastSeen.Lately": "был(а) недавно",
]

private func primaryStringsDictionary(_ localization: Localization, languageCode: String) -> [String: String] {
    var result = dictFromLocalization(localization)
    if languageCode == "ru" {
        result.merge(russianInterfaceFallback, uniquingKeysWith: { downloaded, _ in downloaded })
    }
    return result
}

private let presentationFallbackStrings: PresentationStrings = {
    #if targetEnvironment(simulator)
    // The offline simulator fixture cannot download a language pack.
    let arguments = ProcessInfo.processInfo.arguments
    if arguments.contains("--ui-test"), let index = arguments.firstIndex(of: "--ui-test-language"),
       arguments.indices.contains(index + 1), arguments[index + 1] == "ru" {
        let russian = PresentationStrings.Component(languageCode: "ru", localizedName: "Русский", pluralizationRulesCode: nil, dict: russianInterfaceFallback)
        return PresentationStrings(primaryComponent: russian, secondaryComponent: defaultPresentationStrings.primaryComponent, groupingSeparator: "\u{00a0}")
    }
    #endif
    return defaultPresentationStrings
}()

private func makePresentationStrings(_ settings: LocalizationSettings?, groupingSeparator: String) -> PresentationStrings {
    guard let settings else { return presentationFallbackStrings }
    let primary = settings.primaryComponent
    return PresentationStrings(
        primaryComponent: PresentationStrings.Component(
            languageCode: primary.languageCode,
            localizedName: primary.localizedName,
            pluralizationRulesCode: primary.customPluralizationCode,
            dict: primaryStringsDictionary(primary.localization, languageCode: primary.languageCode)
        ),
        secondaryComponent: settings.secondaryComponent.map {
            PresentationStrings.Component(languageCode: $0.languageCode, localizedName: $0.localizedName, pluralizationRulesCode: $0.customPluralizationCode, dict: dictFromLocalization($0.localization))
        },
        groupingSeparator: groupingSeparator
    )
}

public func dictFromLocalization(_ value: Localization) -> [String: String] {
    var dict: [String: String] = [:]
    for entry in value.entries {
        switch entry {
            case let .string(key, value):
                dict[key] = value
            case let .pluralizedString(key, zero, one, two, few, many, other):
                if let zero = zero {
                    dict["\(key)_zero"] = zero
                }
                if let one = one {
                    dict["\(key)_1"] = one
                }
                if let two = two {
                    dict["\(key)_2"] = two
                }
                if let few = few {
                    dict["\(key)_3_10"] = few
                }
                if let many = many {
                    dict["\(key)_many"] = many
                }
                dict["\(key)_any"] = other
        }
    }
    return dict
}

private func currentDateTimeFormat() -> PresentationDateTimeFormat {
    let locale = Locale.current
    let dateFormatter = DateFormatter()
    dateFormatter.locale = locale
    dateFormatter.dateStyle = .none
    dateFormatter.timeStyle = .medium
    dateFormatter.timeZone = TimeZone.current
    let dateString = dateFormatter.string(from: Date())
    
    let timeFormat: PresentationTimeFormat
    if dateString.contains(dateFormatter.amSymbol) || dateString.contains(dateFormatter.pmSymbol) {
        timeFormat = .regular
    } else {
        timeFormat = .military
    }
    
    let dateFormat: PresentationDateFormat
    var dateSeparator = "/"
    var dateSuffix = ""
    var requiresFullYear = false
    if let dateString = DateFormatter.dateFormat(fromTemplate: "MdY", options: 0, locale: locale) {
        for separator in [". ", ".", "/", "-", "/"] {
            if dateString.contains(separator) {
                if separator == ". " {
                    dateSuffix = "."
                    dateSeparator = "."
                    requiresFullYear = true
                } else {
                    dateSeparator = separator
                }
                break
            }
        }
        if dateString.contains("M\(dateSeparator)d") {
            dateFormat = .monthFirst
        } else {
            dateFormat = .dayFirst
        }
    } else {
        dateFormat = .dayFirst
    }

    let decimalSeparator = locale.decimalSeparator ?? "."
    let groupingSeparator = locale.groupingSeparator ?? ""
    return PresentationDateTimeFormat(timeFormat: timeFormat, dateFormat: dateFormat, dateSeparator: dateSeparator, dateSuffix: dateSuffix, requiresFullYear: requiresFullYear, decimalSeparator: decimalSeparator, groupingSeparator: groupingSeparator)
}

private func currentPersonNameSortOrder() -> PresentationPersonNameOrder {
    switch CNContactsUserDefaults.shared().sortOrder {
        case .givenName:
            return .firstLast
        default:
            return .lastFirst
    }
}

public final class InitialPresentationDataAndSettings {
    public let presentationData: PresentationData
    public let automaticMediaDownloadSettings: MediaAutoDownloadSettings
    public let autodownloadSettings: AutodownloadSettings
    public let callListSettings: CallListSettings
    public let inAppNotificationSettings: InAppNotificationSettings
    public let mediaInputSettings: MediaInputSettings
    public let mediaDisplaySettings: MediaDisplaySettings
    public let stickerSettings: StickerSettings
    public let chatSettings: ChatSettings
    public let experimentalUISettings: ExperimentalUISettings
    
    public init(presentationData: PresentationData, automaticMediaDownloadSettings: MediaAutoDownloadSettings, autodownloadSettings: AutodownloadSettings, callListSettings: CallListSettings, inAppNotificationSettings: InAppNotificationSettings, mediaInputSettings: MediaInputSettings, mediaDisplaySettings: MediaDisplaySettings, stickerSettings: StickerSettings, chatSettings: ChatSettings, experimentalUISettings: ExperimentalUISettings) {
        self.presentationData = presentationData
        self.automaticMediaDownloadSettings = automaticMediaDownloadSettings
        self.autodownloadSettings = autodownloadSettings
        self.callListSettings = callListSettings
        self.inAppNotificationSettings = inAppNotificationSettings
        self.mediaInputSettings = mediaInputSettings
        self.mediaDisplaySettings = mediaDisplaySettings
        self.stickerSettings = stickerSettings
        self.chatSettings = chatSettings
        self.experimentalUISettings = experimentalUISettings
    }
}

public func currentPresentationDataAndSettings(accountManager: AccountManager<TelegramAccountManagerTypes>, systemUserInterfaceStyle: WindowUserInterfaceStyle) -> Signal<InitialPresentationDataAndSettings, NoError> {
    struct InternalData {
        var localizationSettings: PreferencesEntry?
        var presentationThemeSettings: PreferencesEntry?
        var automaticMediaDownloadSettings: PreferencesEntry?
        var autodownloadSettings: PreferencesEntry?
        var callListSettings: PreferencesEntry?
        var inAppNotificationSettings: PreferencesEntry?
        var mediaInputSettings: PreferencesEntry?
        var mediaDisplaySettings: PreferencesEntry?
        var experimentalUISettings: PreferencesEntry?
        var contactSynchronizationSettings: PreferencesEntry?
        var stickerSettings: PreferencesEntry?
        var chatSettings: PreferencesEntry?
        
        init(
            localizationSettings: PreferencesEntry?,
            presentationThemeSettings: PreferencesEntry?,
            automaticMediaDownloadSettings: PreferencesEntry?,
            autodownloadSettings: PreferencesEntry?,
            callListSettings: PreferencesEntry?,
            inAppNotificationSettings: PreferencesEntry?,
            mediaInputSettings: PreferencesEntry?,
            mediaDisplaySettings: PreferencesEntry?,
            experimentalUISettings: PreferencesEntry?,
            contactSynchronizationSettings: PreferencesEntry?,
            stickerSettings: PreferencesEntry?,
            chatSettings: PreferencesEntry?
        ) {
            self.localizationSettings = localizationSettings
            self.presentationThemeSettings = presentationThemeSettings
            self.automaticMediaDownloadSettings = automaticMediaDownloadSettings
            self.autodownloadSettings = autodownloadSettings
            self.callListSettings = callListSettings
            self.inAppNotificationSettings = inAppNotificationSettings
            self.mediaInputSettings = mediaInputSettings
            self.mediaDisplaySettings = mediaDisplaySettings
            self.experimentalUISettings = experimentalUISettings
            self.contactSynchronizationSettings = contactSynchronizationSettings
            self.stickerSettings = stickerSettings
            self.chatSettings = chatSettings
        }
    }
    
    return accountManager.transaction { transaction -> InternalData in
        let localizationSettings = transaction.getSharedData(SharedDataKeys.localizationSettings)
        let presentationThemeSettings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.presentationThemeSettings)
        let automaticMediaDownloadSettings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings)
        let autodownloadSettings = transaction.getSharedData(SharedDataKeys.autodownloadSettings)
        let callListSettings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.callListSettings)
        let inAppNotificationSettings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.inAppNotificationSettings)
        let mediaInputSettings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.mediaInputSettings)
        let mediaDisplaySettings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.mediaDisplaySettings)
        let experimentalUISettings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings)
        let contactSynchronizationSettings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.contactSynchronizationSettings)
        let stickerSettings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.stickerSettings)
        let chatSettings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.chatSettings)
        
        return InternalData(
            localizationSettings: localizationSettings,
            presentationThemeSettings: presentationThemeSettings,
            automaticMediaDownloadSettings: automaticMediaDownloadSettings,
            autodownloadSettings: autodownloadSettings,
            callListSettings: callListSettings,
            inAppNotificationSettings: inAppNotificationSettings,
            mediaInputSettings: mediaInputSettings,
            mediaDisplaySettings: mediaDisplaySettings,
            experimentalUISettings: experimentalUISettings,
            contactSynchronizationSettings: contactSynchronizationSettings,
            stickerSettings: stickerSettings,
            chatSettings: chatSettings
        )
    }
    |> deliverOn(Queue(name: "PresentationData-Load", qos: .userInteractive))
    |> map { internalData -> InitialPresentationDataAndSettings in
        let localizationSettings: LocalizationSettings?
        if let current = internalData.localizationSettings?.get(LocalizationSettings.self) {
            localizationSettings = current
        } else {
            localizationSettings = nil
        }
        
        var themeSettings: PresentationThemeSettings
        if let current = internalData.presentationThemeSettings?.get(PresentationThemeSettings.self) {
            themeSettings = current
        } else {
            themeSettings = PresentationThemeSettings.defaultSettings
        }
        themeSettings = forkNormalizedThemeSettings(themeSettings)
        
        let automaticMediaDownloadSettings: MediaAutoDownloadSettings
        if let value = internalData.automaticMediaDownloadSettings?.get(MediaAutoDownloadSettings.self) {
            automaticMediaDownloadSettings = value
        } else {
            automaticMediaDownloadSettings = MediaAutoDownloadSettings.defaultSettings
        }
        
        let autodownloadSettings: AutodownloadSettings
        if let value = internalData.autodownloadSettings?.get(AutodownloadSettings.self) {
            autodownloadSettings = value
        } else {
            autodownloadSettings = .defaultSettings
        }
        
        let callListSettings: CallListSettings
        if let value = internalData.callListSettings?.get(CallListSettings.self) {
            callListSettings = value
        } else {
            callListSettings = CallListSettings.defaultSettings
        }
        
        let inAppNotificationSettings: InAppNotificationSettings
        if let value = internalData.inAppNotificationSettings?.get(InAppNotificationSettings.self) {
            inAppNotificationSettings = value
        } else {
            inAppNotificationSettings = InAppNotificationSettings.defaultSettings
        }
        
        let mediaInputSettings: MediaInputSettings
        if let value = internalData.mediaInputSettings?.get(MediaInputSettings.self) {
            mediaInputSettings = value
        } else {
            mediaInputSettings = MediaInputSettings.defaultSettings
        }
        
        let mediaDisplaySettings: MediaDisplaySettings
        if let value = internalData.mediaDisplaySettings?.get(MediaDisplaySettings.self) {
            mediaDisplaySettings = value
        } else {
            mediaDisplaySettings = MediaDisplaySettings.defaultSettings
        }
        
        let stickerSettings: StickerSettings
        if let value = internalData.stickerSettings?.get(StickerSettings.self) {
            stickerSettings = value
        } else {
            stickerSettings = StickerSettings.defaultSettings
        }
        
        let chatSettings: ChatSettings
        if let value = internalData.chatSettings?.get(ChatSettings.self) {
            chatSettings = value
        } else {
            chatSettings = ChatSettings.defaultSettings
        }
        
        let experimentalUISettings: ExperimentalUISettings = internalData.experimentalUISettings?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
        
        let contactSettings: ContactSynchronizationSettings = internalData.contactSynchronizationSettings?.get(ContactSynchronizationSettings.self) ?? ContactSynchronizationSettings.defaultSettings
        
        if !themeSettings.chatBubbleSettings.bubbleMode {
            let autoNightModeTriggered = automaticThemeShouldSwitchNow(AutomaticThemeSwitchParameters(settings: themeSettings.automaticThemeSwitchSetting), systemUserInterfaceStyle: systemUserInterfaceStyle)
            let presentationData = bubblelessPresentationData(mediaBox: accountManager.mediaBox, themeSettings: themeSettings, autoNightModeTriggered: autoNightModeTriggered, localizationSettings: localizationSettings, nameDisplayOrder: contactSettings.nameDisplayOrder)
            return InitialPresentationDataAndSettings(presentationData: presentationData, automaticMediaDownloadSettings: automaticMediaDownloadSettings, autodownloadSettings: autodownloadSettings, callListSettings: callListSettings, inAppNotificationSettings: inAppNotificationSettings, mediaInputSettings: mediaInputSettings, mediaDisplaySettings: mediaDisplaySettings, stickerSettings: stickerSettings, chatSettings: chatSettings, experimentalUISettings: experimentalUISettings)
        }
        
        let effectiveTheme: PresentationThemeReference
        var preferredBaseTheme: TelegramBaseTheme?
        let parameters = AutomaticThemeSwitchParameters(settings: themeSettings.automaticThemeSwitchSetting)
        let autoNightModeTriggered: Bool
        if automaticThemeShouldSwitchNow(parameters, systemUserInterfaceStyle: systemUserInterfaceStyle) {
            effectiveTheme = themeSettings.automaticThemeSwitchSetting.theme
            autoNightModeTriggered = true
            
            if let baseTheme = themeSettings.themePreferredBaseTheme[effectiveTheme.index], [.night, .tinted].contains(baseTheme) {
                preferredBaseTheme = baseTheme
            } else {
                preferredBaseTheme = .night
            }
        } else {
            effectiveTheme = themeSettings.theme
            autoNightModeTriggered = false
            
            if let baseTheme = themeSettings.themePreferredBaseTheme[effectiveTheme.index], [.classic, .day].contains(baseTheme) {
                preferredBaseTheme = baseTheme
            }
        }
        
        let effectiveColors = themeSettings.themeSpecificAccentColors[effectiveTheme.index]
        let theme = makePresentationTheme(mediaBox: accountManager.mediaBox, themeReference: effectiveTheme, baseTheme: preferredBaseTheme, accentColor: effectiveColors?.colorFor(baseTheme: preferredBaseTheme ?? .day), bubbleColors: effectiveColors?.customBubbleColors ?? [], baseColor: effectiveColors?.baseColor) ?? defaultPresentationTheme
        
        var effectiveChatWallpaper: TelegramWallpaper = (themeSettings.themeSpecificChatWallpapers[coloredThemeIndex(reference: effectiveTheme, accentColor: effectiveColors)] ?? themeSettings.themeSpecificChatWallpapers[effectiveTheme.index]) ?? theme.chat.defaultWallpaper
        if case .builtin = effectiveChatWallpaper {
            effectiveChatWallpaper = defaultBuiltinWallpaper(data: .legacy, colors: legacyBuiltinWallpaperGradientColors.map(\.rgb))
        }
        
        let dateTimeFormat = currentDateTimeFormat()
        let stringsValue = makePresentationStrings(localizationSettings, groupingSeparator: dateTimeFormat.groupingSeparator)
        let nameDisplayOrder = contactSettings.nameDisplayOrder
        let nameSortOrder = currentPersonNameSortOrder()
        
        let (chatFontSize, listsFontSize) = resolveFontSize(settings: themeSettings)
        
        let chatBubbleCorners = higChatBubbleCorners(from: themeSettings.chatBubbleSettings)
        
        return InitialPresentationDataAndSettings(presentationData: PresentationData(strings: stringsValue, theme: theme, autoNightModeTriggered: autoNightModeTriggered, chatWallpaper: effectiveChatWallpaper, chatFontSize: chatFontSize, chatBubbleCorners: chatBubbleCorners, listsFontSize: listsFontSize, dateTimeFormat: dateTimeFormat, nameDisplayOrder: nameDisplayOrder, nameSortOrder: nameSortOrder, reduceMotion: themeSettings.reduceMotion || UIAccessibility.isReduceMotionEnabled, largeEmoji: themeSettings.largeEmoji), automaticMediaDownloadSettings: automaticMediaDownloadSettings, autodownloadSettings: autodownloadSettings, callListSettings: callListSettings, inAppNotificationSettings: inAppNotificationSettings, mediaInputSettings: mediaInputSettings, mediaDisplaySettings: mediaDisplaySettings, stickerSettings: stickerSettings, chatSettings: chatSettings, experimentalUISettings: experimentalUISettings)
    }
}

private var first = true

private func roundTimeToDay(_ timestamp: Int32) -> Int32 {
    let calendar = Calendar.current
    let offset = 0
    let components = calendar.dateComponents([.hour, .minute, .second], from: Date(timeIntervalSince1970: Double(timestamp + Int32(offset))))
    return Int32(components.hour! * 60 * 60 + components.minute! * 60 + components.second!)
}

private enum PreparedAutomaticThemeSwitchTrigger {
    case explicitNone
    case explicitForce
    case system
    case time(fromSeconds: Int32, toSeconds: Int32)
    case brightness(threshold: Double)
}

private struct AutomaticThemeSwitchParameters {
    let trigger: PreparedAutomaticThemeSwitchTrigger
    let theme: PresentationThemeReference
    
    init(settings: AutomaticThemeSwitchSetting) {
        let trigger: PreparedAutomaticThemeSwitchTrigger
        if settings.force {
            trigger = .explicitForce
        } else {
            switch settings.trigger {
                case .system:
                    trigger = .system
                case .explicitNone:
                    trigger = .explicitNone
                case let .timeBased(setting):
                    let fromValue: Int32
                    let toValue: Int32
                    switch setting {
                        case let .automatic(latitude, longitude, _):
                            let calculator = EDSunriseSet(date: Date(), timezone: TimeZone.current, latitude: latitude, longitude: longitude)!
                            fromValue = roundTimeToDay(Int32(calculator.sunset.timeIntervalSince1970))
                            toValue = roundTimeToDay(Int32(calculator.sunrise.timeIntervalSince1970))
                        case let .manual(fromSeconds, toSeconds):
                            fromValue = fromSeconds
                            toValue = toSeconds
                    }
                    trigger = .time(fromSeconds: fromValue, toSeconds: toValue)
                case let .brightness(threshold):
                    trigger = .brightness(threshold: threshold)
            }
        }
        self.trigger = trigger
        self.theme = settings.theme
    }
}

private func automaticThemeShouldSwitchNow(_ parameters: AutomaticThemeSwitchParameters, systemUserInterfaceStyle: WindowUserInterfaceStyle) -> Bool {
    switch parameters.trigger {
        case .explicitNone:
            return false
        case .explicitForce:
            return true
        case .system:
            return systemUserInterfaceStyle == .dark
        case let .time(fromValue, toValue):
            let roundedTimestamp = roundTimeToDay(Int32(Date().timeIntervalSince1970))
            if roundedTimestamp >= fromValue || roundedTimestamp <= toValue {
                return true
            } else {
                return false
            }
        case let .brightness(threshold):
            return mainWindowScreen.brightness <= CGFloat(threshold)
    }
}

private func automaticThemeShouldSwitch(_ settings: AutomaticThemeSwitchSetting, systemUserInterfaceStyle: WindowUserInterfaceStyle) -> Signal<Bool, NoError> {
    if settings.force {
        return .single(true)
    } else if case .explicitNone = settings.trigger {
        return .single(false)
    } else {
        return Signal { subscriber in
            let parameters = AutomaticThemeSwitchParameters(settings: settings)
            subscriber.putNext(automaticThemeShouldSwitchNow(parameters, systemUserInterfaceStyle: systemUserInterfaceStyle))
            
            let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: true, completion: {
                subscriber.putNext(automaticThemeShouldSwitchNow(parameters, systemUserInterfaceStyle: systemUserInterfaceStyle))
            }, queue: Queue.mainQueue())
            timer.start()
            
            return ActionDisposable {
                timer.invalidate()
            }
        }
        |> runOn(Queue.mainQueue())
        |> distinctUntilChanged
    }
}

// The reported UIDevice.batteryLevel (0...1, or -1 when unknown) as a whole percentage: rounded, never truncated,
// which in Float arithmetic would turn 0.53 into 52.
public func batteryPercentage(level: Float) -> Int? {
    if level < 0.0 {
        return nil
    }
    return Int((level * 100.0).rounded())
}

// Automatic power saving turns on once the reported battery percentage is at or below the threshold. iOS reports the
// level in 5% steps (a status bar 43% arrives as 0.45), so the setting picks the threshold in 5% steps too
// (`EnergyUsageBatteryLevelItem`): "When Below 15%", the default, turns on at a reported 15%.
public func automaticEnergyUsageShouldBeOn(activationThreshold: Int32, batteryLevel: Float) -> Bool {
    if activationThreshold <= 4 {
        return false
    } else if activationThreshold >= 96 {
        return true
    } else {
        if let percentage = batteryPercentage(level: batteryLevel) {
            return percentage <= Int(activationThreshold)
        } else {
            return false
        }
    }
}

public func automaticEnergyUsageShouldBeOnNow(settings: MediaAutoDownloadSettings) -> Bool {
    return automaticEnergyUsageShouldBeOn(activationThreshold: settings.energyUsageSettings.activationThreshold, batteryLevel: UIDevice.current.batteryLevel)
}

public func automaticEnergyUsageShouldBeOn(settings: MediaAutoDownloadSettings) -> Signal<Bool, NoError> {
    if settings.energyUsageSettings.activationThreshold <= 4 {
        return .single(false)
    } else if settings.energyUsageSettings.activationThreshold >= 96 {
        return .single(true)
    } else {
        return Signal { subscriber in
            subscriber.putNext(automaticEnergyUsageShouldBeOnNow(settings: settings))
            
            let observer = NotificationCenter.default.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: OperationQueue.main, using: { _ in
                subscriber.putNext(automaticEnergyUsageShouldBeOnNow(settings: settings))
            })
            
            return ActionDisposable {
                NotificationCenter.default.removeObserver(observer)
            }
        }
        |> runOn(Queue.mainQueue())
        |> distinctUntilChanged
    }
}

private func serviceColor(for data: Signal<MediaResourceData, NoError>) -> Signal<UIColor, NoError> {
    return data
    |> mapToSignal { data -> Signal<UIColor, NoError> in
        if data.complete, let image = UIImage(contentsOfFile: data.path) {
            return serviceColor(from: .single(image))
        }
        return .complete()
    }
}

public func averageColor(from image: UIImage) -> UIColor {
    let context = DrawingContext(size: CGSize(width: 1.0, height: 1.0), scale: 1.0, clear: false)!
    context.withFlippedContext({ context in
        if let cgImage = image.cgImage {
            context.draw(cgImage, in: CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0))
        }
    })
    return context.colorAt(CGPoint())
}

public func serviceColor(from image: Signal<UIImage?, NoError>) -> Signal<UIColor, NoError> {
    return image
    |> mapToSignal { image -> Signal<UIColor, NoError> in
        if let image = image {
            return .single(serviceColor(with: averageColor(from: image)))
        }
        return .complete()
    }
}

public func serviceColor(for wallpaper: (TelegramWallpaper, UIImage?)) -> UIColor {
    switch wallpaper.0 {
        case .builtin:
            return UIColor(rgb: 0x748391, alpha: 0.45)
        case let .color(color):
            return serviceColor(with: UIColor(argb: color))
        case let .gradient(gradient):
            if gradient.colors.count == 2 {
                let mixedColor = UIColor(argb: gradient.colors[0]).mixedWith(UIColor(argb: gradient.colors[1]), alpha: 0.5)
                return serviceColor(with: mixedColor)
            } else {
                return UIColor(rgb: 0x000000, alpha: 0.3)
            }
        case .image:
            if let image = wallpaper.1 {
                return serviceColor(with: averageColor(from: image))
            } else {
                return UIColor(rgb: 0x000000, alpha: 0.3)
            }
        case let .file(file):
            if wallpaper.0.isPattern {
                if file.settings.colors.count >= 1 && file.settings.colors.count <= 2 {
                    var mixedColor = UIColor(argb: file.settings.colors[0])
                    if file.settings.colors.count >= 2 {
                        mixedColor = mixedColor.mixedWith(UIColor(argb: file.settings.colors[1]), alpha: 0.5)
                    }
                    return serviceColor(with: mixedColor)
                } else {
                    return UIColor(rgb: 0x000000, alpha: 0.3)
                }
            } else if let image = wallpaper.1 {
                return serviceColor(with: averageColor(from: image))
            } else {
                return UIColor(rgb: 0x000000, alpha: 0.3)
            }
        case .emoticon:
            return UIColor(rgb: 0x000000, alpha: 0.3)
    }
}

public func serviceColor(with color: UIColor) -> UIColor {
    var hue:  CGFloat = 0.0
    var saturation: CGFloat = 0.0
    var brightness: CGFloat = 0.0
    var alpha: CGFloat = 0.0
    if color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) {
        if saturation > 0.0 {
            saturation = min(1.0, saturation + 0.05 + 0.1 * (1.0 - saturation))
        }
        brightness = max(0.0, brightness * 0.65)
        alpha = 0.4
        return UIColor(hue: hue, saturation: saturation, brightness: brightness, alpha: alpha)
    }
    return color
}

private var serviceBackgroundColorForWallpaper: (TelegramWallpaper, UIColor)?

public func chatServiceBackgroundColor(wallpaper: TelegramWallpaper, mediaBox: MediaBox) -> Signal<UIColor, NoError> {
    if wallpaper == serviceBackgroundColorForWallpaper?.0, let color = serviceBackgroundColorForWallpaper?.1 {
        return .single(color)
    } else {
        switch wallpaper {
        case .builtin:
            return .single(UIColor(rgb: 0x000000, alpha: 0.2))
        case let .color(color):
            return .single(serviceColor(with: UIColor(argb: color)))
        case let .gradient(gradient):
            if gradient.colors.count == 2 {
                let mixedColor = UIColor(argb: gradient.colors[0]).mixedWith(UIColor(argb: gradient.colors[1]), alpha: 0.5)
                return .single(
                    serviceColor(with: mixedColor))
            } else {
                return .single(UIColor(rgb: 0x000000, alpha: 0.3))
            }
        case let .image(representations, _):
            if let largest = largestImageRepresentation(representations) {
                return Signal<UIColor, NoError> { subscriber in
                    let fetch = mediaBox.fetchedResource(largest.resource, parameters: nil).start()
                    let data = serviceColor(for: mediaBox.resourceData(largest.resource)).start(next: { next in
                        subscriber.putNext(next)
                    }, completed: {
                        subscriber.putCompletion()
                    })
                    return ActionDisposable {
                        fetch.dispose()
                        data.dispose()
                    }
                }
                |> afterNext { color in
                    serviceBackgroundColorForWallpaper = (wallpaper, color)
                }
            } else {
                return .single(UIColor(rgb: 0x000000, alpha: 0.3))
            }
        case let .file(file):
            if wallpaper.isPattern {
                if file.settings.colors.count >= 1 && file.settings.colors.count <= 2 {
                    var mixedColor = UIColor(argb: file.settings.colors[0])
                    if file.settings.colors.count >= 2 {
                        mixedColor = mixedColor.mixedWith(UIColor(argb: file.settings.colors[1]), alpha: 0.5)
                    }
                    return .single(serviceColor(with: mixedColor))
                } else {
                    return .single(UIColor(rgb: 0x000000, alpha: 0.3))
                }
            } else {
                return Signal<UIColor, NoError> { subscriber in
                    let data = serviceColor(for: mediaBox.resourceData(file.file.resource)).start(next: { next in
                        subscriber.putNext(next)
                    }, completed: {
                        subscriber.putCompletion()
                    })
                    return ActionDisposable {
                        data.dispose()
                    }
                }
                |> afterNext { color in
                    serviceBackgroundColorForWallpaper = (wallpaper, color)
                }
            }
        case .emoticon:
            return .single(UIColor(rgb: 0x000000, alpha: 0.3))
        }
    }
}

public func updatedPresentationData(accountManager: AccountManager<TelegramAccountManagerTypes>, applicationInForeground: Signal<Bool, NoError>, systemUserInterfaceStyle: Signal<WindowUserInterfaceStyle, NoError>) -> Signal<PresentationData, NoError> {
    return combineLatest(accountManager.sharedData(keys: [SharedDataKeys.localizationSettings, ApplicationSpecificSharedDataKeys.presentationThemeSettings, ApplicationSpecificSharedDataKeys.contactSynchronizationSettings]), systemUserInterfaceStyle, systemBodyFontSize(), isReduceMotionEnabled())
    |> mapToSignal { sharedData, systemUserInterfaceStyle, systemFontSize, systemReduceMotion -> Signal<PresentationData, NoError> in
        var themeSettings: PresentationThemeSettings
        if let current = sharedData.entries[ApplicationSpecificSharedDataKeys.presentationThemeSettings]?.get(PresentationThemeSettings.self) {
            themeSettings = current
        } else {
            themeSettings = PresentationThemeSettings.defaultSettings
        }
        themeSettings = forkNormalizedThemeSettings(themeSettings)
        
        let contactSettings: ContactSynchronizationSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.contactSynchronizationSettings]?.get(ContactSynchronizationSettings.self) ?? ContactSynchronizationSettings.defaultSettings
        
        if !themeSettings.chatBubbleSettings.bubbleMode {
            return applicationInForeground
            |> mapToSignal { inForeground -> Signal<PresentationData, NoError> in
                if inForeground {
                    return automaticThemeShouldSwitch(themeSettings.automaticThemeSwitchSetting, systemUserInterfaceStyle: systemUserInterfaceStyle)
                    |> distinctUntilChanged
                    |> map { autoNightModeTriggered in
                        let localizationSettings = sharedData.entries[SharedDataKeys.localizationSettings]?.get(LocalizationSettings.self)
                        return bubblelessPresentationData(mediaBox: accountManager.mediaBox, themeSettings: themeSettings, autoNightModeTriggered: autoNightModeTriggered, localizationSettings: localizationSettings, nameDisplayOrder: contactSettings.nameDisplayOrder)
                    }
                } else {
                    return .complete()
                }
            }
        }
        
        var currentColors = themeSettings.themeSpecificAccentColors[themeSettings.theme.index]
        if let colors = currentColors, colors.baseColor == .theme {
            currentColors = nil
        }
        let themeSpecificWallpaper = (themeSettings.themeSpecificChatWallpapers[coloredThemeIndex(reference: themeSettings.theme, accentColor: currentColors)] ?? themeSettings.themeSpecificChatWallpapers[themeSettings.theme.index])
        
        let currentWallpaper: TelegramWallpaper
        if let themeSpecificWallpaper = themeSpecificWallpaper {
            currentWallpaper = themeSpecificWallpaper
        } else {
            let theme = makePresentationTheme(mediaBox: accountManager.mediaBox, themeReference: themeSettings.theme, accentColor: currentColors?.color, bubbleColors: currentColors?.customBubbleColors ?? [], wallpaper: currentColors?.wallpaper, baseColor: currentColors?.baseColor) ?? defaultPresentationTheme
            currentWallpaper = theme.chat.defaultWallpaper
        }
        
        return (.single(defaultServiceBackgroundColor)
        |> then(chatServiceBackgroundColor(wallpaper: currentWallpaper, mediaBox: accountManager.mediaBox)))
        |> mapToSignal { serviceBackgroundColor in
            return applicationInForeground
            |> mapToSignal { inForeground -> Signal<PresentationData, NoError> in
                if inForeground {
                    return automaticThemeShouldSwitch(themeSettings.automaticThemeSwitchSetting, systemUserInterfaceStyle: systemUserInterfaceStyle)
                    |> distinctUntilChanged
                    |> map { autoNightModeTriggered in
                        var effectiveTheme: PresentationThemeReference
                        var effectiveChatWallpaper = currentWallpaper
                        var effectiveColors = currentColors
                        
                        var switchedToNightModeWallpaper = false
                        var preferredBaseTheme: TelegramBaseTheme?
                        if autoNightModeTriggered {
                            let automaticTheme = themeSettings.automaticThemeSwitchSetting.theme
                            effectiveColors = themeSettings.themeSpecificAccentColors[automaticTheme.index]
                            
                            if automaticTheme == .builtin(.night) && effectiveColors == nil {
                                effectiveColors = PresentationThemeAccentColor(baseColor: .blue)
                            }
                            
                            let themeSpecificWallpaper = (themeSettings.themeSpecificChatWallpapers[coloredThemeIndex(reference: automaticTheme, accentColor: effectiveColors)] ?? themeSettings.themeSpecificChatWallpapers[automaticTheme.index])
                            
                            if let themeSpecificWallpaper = themeSpecificWallpaper {
                                effectiveChatWallpaper = themeSpecificWallpaper
                                switchedToNightModeWallpaper = true
                            }
                            effectiveTheme = automaticTheme
                            if let baseTheme = themeSettings.themePreferredBaseTheme[effectiveTheme.index], [.night, .tinted].contains(baseTheme) {
                                preferredBaseTheme = baseTheme
                            } else {
                                preferredBaseTheme = .night
                            }
                        } else {
                            effectiveTheme = themeSettings.theme
                            if let baseTheme = themeSettings.themePreferredBaseTheme[effectiveTheme.index], [.classic, .day].contains(baseTheme) {
                                preferredBaseTheme = baseTheme
                            }
                        }
                        
                        if case .builtin = effectiveChatWallpaper {
                            effectiveChatWallpaper = defaultBuiltinWallpaper(data: .legacy, colors: legacyBuiltinWallpaperGradientColors.map(\.rgb))
                        }
                        
                        if let colors = effectiveColors, colors.baseColor == .theme {
                            effectiveColors = nil
                        }
                        
                        let themeValue = makePresentationTheme(mediaBox: accountManager.mediaBox, themeReference: effectiveTheme, baseTheme: preferredBaseTheme, accentColor: effectiveColors?.colorFor(baseTheme: preferredBaseTheme ?? .day), bubbleColors: effectiveColors?.customBubbleColors ?? [], wallpaper: effectiveColors?.wallpaper, baseColor: effectiveColors?.baseColor, serviceBackgroundColor: serviceBackgroundColor) ?? defaultPresentationTheme
                        
                        if autoNightModeTriggered && !switchedToNightModeWallpaper {
                            switch effectiveChatWallpaper {
                                case .builtin, .color, .gradient:
                                    effectiveChatWallpaper = themeValue.chat.defaultWallpaper
                                case .file:
                                    if effectiveChatWallpaper.isPattern {
                                        effectiveChatWallpaper = themeValue.chat.defaultWallpaper
                                    }
                                default:
                                    break
                            }
                        }
                        
                        let localizationSettings: LocalizationSettings?
                        if let current = sharedData.entries[SharedDataKeys.localizationSettings]?.get(LocalizationSettings.self) {
                            localizationSettings = current
                        } else {
                            localizationSettings = nil
                        }
                        
                        let dateTimeFormat = currentDateTimeFormat()
                        let stringsValue = makePresentationStrings(localizationSettings, groupingSeparator: dateTimeFormat.groupingSeparator)
                        let nameDisplayOrder = contactSettings.nameDisplayOrder
                        let nameSortOrder = currentPersonNameSortOrder()
                        
                        let (chatFontSize, listsFontSize) = resolveFontSize(settings: themeSettings, systemFontSize: systemFontSize)
                        
                        let chatBubbleCorners = higChatBubbleCorners(from: themeSettings.chatBubbleSettings)
                        
                        return PresentationData(strings: stringsValue, theme: themeValue, autoNightModeTriggered: autoNightModeTriggered, chatWallpaper: effectiveChatWallpaper, chatFontSize: chatFontSize, chatBubbleCorners: chatBubbleCorners, listsFontSize: listsFontSize, dateTimeFormat: dateTimeFormat, nameDisplayOrder: nameDisplayOrder, nameSortOrder: nameSortOrder, reduceMotion: themeSettings.reduceMotion || systemReduceMotion, largeEmoji: themeSettings.largeEmoji)
                    }
                } else {
                    return .complete()
                }
            }
        }
    }
}

private func resolveFontSize(settings: PresentationThemeSettings, systemFontSize: CGFloat? = nil) -> (chat: PresentationFontSize, lists: PresentationFontSize) {
    let fontSize: PresentationFontSize
    let listsFontSize: PresentationFontSize
    if settings.useSystemFont {
        let pointSize = systemFontSize ?? UIFont.preferredFont(forTextStyle: .body).pointSize
        fontSize = PresentationFontSize(systemFontSize: pointSize)
        listsFontSize = fontSize
    } else {
        fontSize = settings.fontSize.manualSelection
        listsFontSize = settings.listsFontSize.manualSelection
    }
    return (fontSize, listsFontSize)
}

public func defaultPresentationData() -> PresentationData {
    let dateTimeFormat = currentDateTimeFormat()
    let nameDisplayOrder: PresentationPersonNameOrder = .firstLast
    let nameSortOrder = currentPersonNameSortOrder()
    
    let themeSettings = PresentationThemeSettings.defaultSettings
    
    let (chatFontSize, listsFontSize) = resolveFontSize(settings: themeSettings)
    
    let chatBubbleCorners = higChatBubbleCorners(from: themeSettings.chatBubbleSettings)
    
    return PresentationData(strings: defaultPresentationStrings, theme: defaultPresentationTheme, autoNightModeTriggered: false, chatWallpaper: defaultPresentationTheme.chat.defaultWallpaper, chatFontSize: chatFontSize, chatBubbleCorners: chatBubbleCorners, listsFontSize: listsFontSize, dateTimeFormat: dateTimeFormat, nameDisplayOrder: nameDisplayOrder, nameSortOrder: nameSortOrder, reduceMotion: themeSettings.reduceMotion || UIAccessibility.isReduceMotionEnabled, largeEmoji: themeSettings.largeEmoji)
}

public extension PresentationData {
    func withFontSizes(chatFontSize: PresentationFontSize, listsFontSize: PresentationFontSize) -> PresentationData {
        return PresentationData(strings: self.strings, theme: self.theme, autoNightModeTriggered: self.autoNightModeTriggered, chatWallpaper: self.chatWallpaper, chatFontSize: chatFontSize, chatBubbleCorners: self.chatBubbleCorners, listsFontSize: listsFontSize, dateTimeFormat: self.dateTimeFormat, nameDisplayOrder: self.nameDisplayOrder, nameSortOrder: self.nameSortOrder, reduceMotion: self.reduceMotion, largeEmoji: self.largeEmoji)
    }
    
    func withChatBubbleCorners(_ chatBubbleCorners: PresentationChatBubbleCorners) -> PresentationData {
        return PresentationData(strings: self.strings, theme: self.theme, autoNightModeTriggered: self.autoNightModeTriggered, chatWallpaper: self.chatWallpaper, chatFontSize: self.chatFontSize, chatBubbleCorners: chatBubbleCorners, listsFontSize: self.listsFontSize, dateTimeFormat: self.dateTimeFormat, nameDisplayOrder: self.nameDisplayOrder, nameSortOrder: self.nameSortOrder, reduceMotion: self.reduceMotion, largeEmoji: self.largeEmoji)
    }
    
    func withStrings(_ strings: PresentationStrings) -> PresentationData {
        return PresentationData(strings: strings, theme: self.theme, autoNightModeTriggered: self.autoNightModeTriggered, chatWallpaper: self.chatWallpaper, chatFontSize: self.chatFontSize, chatBubbleCorners: chatBubbleCorners, listsFontSize: self.listsFontSize, dateTimeFormat: self.dateTimeFormat, nameDisplayOrder: self.nameDisplayOrder, nameSortOrder: self.nameSortOrder, reduceMotion: self.reduceMotion, largeEmoji: self.largeEmoji)
    }
}

public func themeDisplayName(strings: PresentationStrings, reference: PresentationThemeReference) -> String {
    let name: String
    switch reference {
    case let .builtin(theme):
        switch theme {
        case .dayClassic:
            name = strings.Appearance_ThemeCarouselClassic
        case .day:
            name = strings.Appearance_ThemeCarouselDay
        case .night:
            name = strings.Appearance_ThemeCarouselNewNight
        case .nightAccent:
            name = strings.Appearance_ThemeCarouselTintedNight
        case .neutral:
            name = strings.Appearance_ThemeCarouselNeutral
        case .neutralNight:
            name = strings.Appearance_ThemeCarouselNeutralNight
        case .bananaGramCream:
            name = "BananaGram Cream"
        case .bananaGramGraphite:
            name = "BananaGram Graphite"
        case .bananaGramSnow:
            name = "New Year Light"
        case .bananaGramHalloween:
            name = "New Year Dark"
        }
    case let .local(theme):
        name = theme.title
    case let .cloud(theme):
        if let emoticon = theme.theme.emoticon {
            name = emoticon
        } else {
            name = theme.theme.title
        }
    }
    return name
}

// Shared strings for the local shadow-ban UI. Other languages use English until translated.
public func arenaShadowBanString(_ text: String, strings: PresentationStrings) -> String {
    if strings.primaryComponent.languageCode.lowercased().hasPrefix("ru") {
        return text
    }
    let english: [String: String] = [
        "Теневой бан": "Shadow ban",
        "Убрать из теневого бана": "Remove shadow ban",
        "Добавлен в теневой бан": "Added to shadow ban",
        "Удален из теневого бана": "Removed from shadow ban",
        "Спрятать скрытые сообщения": "Hide shadow-banned messages",
        "Показать скрытые сообщения": "Show shadow-banned messages",
        "Скрытое сообщение": "Hidden message",
        "Автор в теневом бане": "Author is shadow-banned",
        "Сообщение скрыто теневым баном": "Message hidden by shadow ban"
    ]
    return english[text] ?? text
}

private func bubblelessPresentationData(mediaBox: MediaBox, themeSettings: PresentationThemeSettings, autoNightModeTriggered: Bool, localizationSettings: LocalizationSettings?, nameDisplayOrder: PresentationPersonNameOrder) -> PresentationData {
    let theme = makeBubblelessPresentationTheme(mediaBox: mediaBox, themeSettings: themeSettings, autoNightModeTriggered: autoNightModeTriggered)

    let dateTimeFormat = currentDateTimeFormat()
    let stringsValue = makePresentationStrings(localizationSettings, groupingSeparator: dateTimeFormat.groupingSeparator)
    let nameSortOrder = currentPersonNameSortOrder()

    let (chatFontSize, listsFontSize) = resolveFontSize(settings: themeSettings)

    let chatBubbleCorners = PresentationChatBubbleCorners(settings: themeSettings.chatBubbleSettings)

    return PresentationData(strings: stringsValue, theme: theme, autoNightModeTriggered: autoNightModeTriggered, chatWallpaper: bubblelessChatWallpaper(theme: theme), chatFontSize: chatFontSize, chatBubbleCorners: chatBubbleCorners, listsFontSize: listsFontSize, dateTimeFormat: dateTimeFormat, nameDisplayOrder: nameDisplayOrder, nameSortOrder: nameSortOrder, reduceMotion: themeSettings.reduceMotion, largeEmoji: themeSettings.largeEmoji)
}
