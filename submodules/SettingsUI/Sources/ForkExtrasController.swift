import Foundation
import Postbox
import UIKit
import UniformTypeIdentifiers
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext

private func forkExtrasAnchorPopover(_ controller: UIViewController, window: UIWindow?) {
    guard let window, let popover = controller.popoverPresentationController else {
        return
    }
    popover.sourceView = window
    popover.sourceRect = CGRect(origin: CGPoint(x: window.bounds.width / 2.0, y: window.bounds.size.height - 1.0), size: CGSize(width: 1.0, height: 1.0))
    popover.permittedArrowDirections = []
}

private func forkExtrasKeyWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    for scene in scenes {
        if let window = scene.windows.first(where: { $0.isKeyWindow }) {
            return window
        }
    }
    return scenes.first?.windows.first
}

func forkExtrasPresentNativeController(_ controller: UIViewController, context: AccountContext) {
    let window = context.sharedContext.mainWindow?.viewController?.view.window ?? forkExtrasKeyWindow()
    forkExtrasAnchorPopover(controller, window: window)
    context.sharedContext.applicationBindings.presentNativeController(controller)
}

/// A document picker keeps its delegate weakly. The delegate is tied to the picker it serves instead of living in a
/// singleton: when UIKit drops a presentation (the root controller is already presenting something), no callback
/// ever comes, and a singleton would have kept the account context, postbox and network alive until the next import.
private var forkDocumentPickerDelegateKey: UInt8 = 0

func forkAttachDocumentPickerDelegate(_ picker: UIDocumentPickerViewController, _ delegate: NSObject & UIDocumentPickerDelegate) {
    picker.delegate = delegate
    objc_setAssociatedObject(picker, &forkDocumentPickerDelegateKey, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
}

/// Document-picker bridge for MessageSaving JSON import (AyuGram DB import parity). One per picker.
private final class ForkExtrasMessageSavingImportPresenter: NSObject, UIDocumentPickerDelegate {
    private let replace: Bool
    private var context: AccountContext?
    private var present: ((ViewController) -> Void)?

    private init(replace: Bool, context: AccountContext, present: @escaping (ViewController) -> Void) {
        self.replace = replace
        self.context = context
        self.present = present
    }

    static func present(replace: Bool, context: AccountContext, present: @escaping (ViewController) -> Void) {
        // Includes JSON and folders so we can import either a bare records.json or a
        // full exportBundle() directory.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json, .folder], asCopy: false)
        forkAttachDocumentPickerDelegate(picker, ForkExtrasMessageSavingImportPresenter(replace: replace, context: context, present: present))
        picker.allowsMultipleSelection = false
        forkExtrasPresentNativeController(picker, context: context)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        // Released as soon as the picker is done: a singleton holding the context kept a logged-out
        // or switched-away account (postbox, network, media box) alive for the rest of the process.
        let replace = self.replace
        let context = self.context
        let present = self.present
        self.context = nil
        self.present = nil
        guard let url = urls.first, let context else {
            return
        }
        // Decoding the records and copying every attachment (possibly out of iCloud Drive) took
        // seconds on the main thread for a large store — enough for the watchdog to kill the app.
        DispatchQueue.global(qos: .userInitiated).async {
            let access = url.startAccessingSecurityScopedResource()
            let result = MessageSavingStore.importBundle(from: url, replace: replace)
            if access {
                url.stopAccessingSecurityScopedResource()
            }
            DispatchQueue.main.async {
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                switch result {
                case let .success(count):
                    let text = ForkExtrasLocalizedString.importMessageSavingDone.replacingOccurrences(of: "{count}", with: "\(count)")
                    let alert = textAlertController(context: context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})])
                    present?(alert)
                case .failure:
                    let alert = textAlertController(context: context, title: nil, text: ForkExtrasLocalizedString.importMessageSavingFailed, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})])
                    present?(alert)
                }
            }
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        self.context = nil
        self.present = nil
    }
}


private enum ForkExtrasLocalizedString {
    private static let translations: [String: [String: String]] = [
        "en": [
            "ForkExtras.wideTabBar": "Wide Tab Bar",
            "ForkExtras.integratedTabSearch": "Search Inside Tab Bar",
            "ForkExtras.tabSearchOnLeft": "Search on the Left",

            "ForkExtras.BottomFolders": "Folders at the Bottom",
            "ForkExtras.AvatarGlow": "Avatar Glow",
            "ForkExtras.ReactionGlow": "Reaction Glow",
            "ForkExtras.ContactsTab": "Contacts Tab",

            "ForkExtras.Title": "Extras",
            "ForkExtras.GhostModeMaster": "Ghost Mode",
            "ForkExtras.GhostDontReadMessages": "Don't Read Messages",
            "ForkExtras.GhostDontReadStories": "Don't Read Stories",
            "ForkExtras.GhostDontSendOnline": "Don't Send Online",
            "ForkExtras.GhostDontSendTyping": "Don't Send Typing",
            "ForkExtras.GhostGoOfflineAutomatically": "Go Offline Automatically",
            "ForkExtras.GhostGoOfflineAutomaticallyFooter": "Go offline again right after appearing online for a moment.",
            "ForkExtras.GhostReadOnInteract": "Read on Interact",
            "ForkExtras.GhostReadOnInteractFooter": "With Don't Read Messages on, replying or reacting marks the chat read and shows you online for a moment.",
            "ForkExtras.GhostAlertBeforeOpeningStory": "Alert Before Opening Story",
            "ForkExtras.GhostAlertBeforeOpeningStoryFooter": "Ask before opening a story.",
            "ForkExtras.GhostModeFooter": "Ghost Mode turns on every “Don't…” option and Go Offline Automatically. You can still change each one.",
            "ForkExtras.InstantPasscode": "Instant Passcode Lock",
            "ForkExtras.InstantPasscodeFooter": "Lock the app as soon as you leave it.",
            "ForkExtras.StreamerMode": "Streamer Mode",
            "ForkExtras.StreamerModeFooter": "Hides your phone number and username in profiles and at the top of Settings.",
            "ForkExtras.HideMentions": "Hide Mention Notifications",
            "ForkExtras.HideMentionsFooter": "No notifications when someone mentions you.",
            "ForkExtras.HidePinned": "Hide Pinned Notifications",
            "ForkExtras.HidePinnedFooter": "No notifications for pinned messages.",
            "ForkExtras.SessionBackup": "Back Up Sign-In to Keychain",
            "ForkExtras.SessionBackupFooter": "Keeps a copy of your sign-in in the iPhone Keychain, so you stay signed in after reinstalling the app.",
            "ForkExtras.CompactChatList": "Compact Chat List",
            "ForkExtras.CompactMessagePreview": "Compact Message Preview",
            "ForkExtras.CompactFolderNames": "Compact Folder Names",
            "ForkExtras.UIDensityFooter": "Fits more on the screen. Rows stay large enough to tap easily.",
            "ForkExtras.HideReactionsBar": "Hide Reactions",
            "ForkExtras.HideReactionsBarFooter": "Hides reactions under messages.",
            "ForkExtras.ShowDC": "Show Data Center & Registration Date",
            "ForkExtras.ShowProfileId": "Show Profile ID",
            "ForkExtras.PrivacyFooter": "Shows extra details on profiles.",
            "ForkExtras.AccentSaturation": "Accent Saturation",
            "ForkExtras.ConfirmBeforeCall": "Confirm Before Calling",
            "ForkExtras.SendWithReturnKey": "Send With Return Key",
            "ForkExtras.SendWithReturnKeyFooter": "Return sends the message instead of starting a new line.",
            "ForkExtras.ForceBuiltInMic": "Force Built-In Microphone",
            "ForkExtras.KeepAliveInBackground": "Keep App Alive in Background",
            "ForkExtras.KeepAliveInBackgroundFooter": "A silent sound keeps the app running, so calls and messages arrive while the screen is locked. This build has no push notifications. Uses more battery.",
            "ForkExtras.ForceBuiltInMicFooter": "Calls and voice messages use the iPhone microphone even when Bluetooth headphones are connected.",
            "ForkExtras.CallsFooter": "Ask before starting a call.",
            "ForkExtras.TranslationBackend": "Translation",
            "ForkExtras.TranscriptionBackend": "Voice Transcription",
            "ForkExtras.TranslationFooter": "Choose what translates messages and transcribes voice messages. Works without Telegram Premium.",
            "ForkExtras.ScrollToNextChat": "Swipe to Next Chat",
            "ForkExtras.ScrollToNextChatFooter": "Swipe up at the end of a chat to open the next unread one.",
            "ForkExtras.BackendDefault": "Default",
            "ForkExtras.BackendSystem": "System (Apple)",
            "ForkExtras.BackendApple": "On-Device (Apple)",
            "ForkExtras.SaveDeletedMessages": "Save Deleted Messages",
            "ForkExtras.SaveDeletedMessagesFooter": "Deleted messages, including ones that disappear after viewing, stay in the chat marked with 🧹. They are also in View Deleted.",
            "ForkExtras.SaveMessagesHistory": "Save Edit History",
            "ForkExtras.SaveMessagesHistoryFooter": "Keeps the earlier text when a message is edited. Open it from the message menu.",
            "ForkExtras.SaveMedia": "Save Media",
            "ForkExtras.SaveMediaFooter": "Keeps a copy of photos and files when a message is deleted or disappears. Find them in Saved Attachments.",
            "ForkExtras.SaveForBots": "Also Save Bot Messages",
            "ForkExtras.AyuForward": "Forward Anything",
            "ForkExtras.AyuForwardFooter": "Forward from channels that block forwarding, and forward deleted messages. Media is uploaded again, without the original author.",
            "ForkExtras.BypassDownloadRestrictions": "Save Stories & Protected Media",
            "ForkExtras.ShowSensitiveContent": "Show 18+ Content",
            "ForkExtras.ShowSensitiveContentFooter": "Shows 18+ media and chats without blur or an age check, including channels Telegram hides on iPhone. Applies to this phone only.",
            "ForkExtras.BypassDownloadRestrictionsFooter": "Save stories and protected media without Premium, even where forwarding is off. Protected stories no longer hide from screenshots and screen recording.",
            "ForkExtras.ProactiveSaveMedia": "Proactively Download Media",
            "ForkExtras.ProactiveSaveMediaFooter": "Downloads attachments right away, so they are saved before they can disappear or be deleted.",
            "ForkExtras.DeletedMessageMark": "Deleted Message Mark",
            "ForkExtras.DeletedMessageMarkFooter": "Shown next to the time of a kept deleted message.",
            "ForkExtras.EditedMessageMark": "Edited Message Mark",
            "ForkExtras.EditedMessageMarkFooter": "Shown instead of “edited”. Leave empty to keep the default.",
            "ForkExtras.LocalPremium": "Local Telegram Premium",
            "ForkExtras.LocalPremiumFooter": "Premium features that work on this device only: story Stealth Mode, HD stories, sticker effects. Not a subscription; others see no badge.",
            "ForkExtras.AutoFetchMtProxy": "Auto MTProxy",
            "ForkExtras.AutoFetchMtProxyFooter": "Connects through the fastest public MTProxy automatically. These servers aren't added to your saved list. They can't read your chats but can see your IP address.",
            "ForkExtras.HideBlockedMessages": "Hide Blocked Users",
            "ForkExtras.HideBlockedMessagesFooter": "Hides messages and typing from people you blocked.",
            "ForkExtras.GhostScheduleMessages": "Delay Sending in Ghost Mode",
            "ForkExtras.GhostScheduleMessagesFooter": "In full Ghost Mode, messages are sent after a short delay (about 12 seconds, longer for media), so you don't appear online.",
            "ForkExtras.AllowSecretScreenshots": "Screenshots in Secret Chats",
            "ForkExtras.AllowSecretScreenshotsFooter": "Take screenshots in secret chats and of disappearing media. The other person isn't notified.",
            "ForkExtras.ExpireTtlButton": "Expire Now Button",
            "ForkExtras.ExpireTtlButtonFooter": "Tap the flame on a disappearing photo or video to make it disappear now.",
            "ForkExtras.KeepBannedChats": "Keep Banned Chats",
            "ForkExtras.KeepBannedChatsFooter": "Chats you were removed or banned from stay in the chat list.",
            "ForkExtras.RegexFilters": "Message Filters",
            "ForkExtras.RegexFiltersCaseInsensitive": "Case Insensitive",
            "ForkExtras.RegexFiltersPatterns": "Patterns (one per line)",
            "ForkExtras.RegexFiltersFooter": "Hides messages whose text, buttons or links match a regular expression; a type matches as <type>N</type>. Import with a tg://ayu/filters/import/… link.",
            "ForkExtras.ExportMessageSaving": "Export Deleted and Edited",
            "ForkExtras.ImportMessageSaving": "Import Deleted and Edited",
            "ForkExtras.ImportMessageSavingMerge": "Merge with existing",
            "ForkExtras.ImportMessageSavingReplace": "Replace existing",
            "ForkExtras.MessageSavingDbFooter": "Save or restore the deleted messages, edit history and attachments kept on this device. Import also accepts a records.json file.",
            "ForkExtras.ExportMessageSavingDone": "Exported {count} records.",
            "ForkExtras.ExportMessageSavingFailed": "Could not create the export bundle.",
            "ForkExtras.ImportMessageSavingDone": "Imported {count} new records.",
            "ForkExtras.ImportMessageSavingFailed": "Could not import this file.",
            "ForkExtras.HubFooter": "All BananaGram features are here.",
            "ForkExtras.HubNinja": "History and Filters",
            "ForkExtras.HubNinjaLabel": "Deleted messages, filters, protected media",
            "ForkExtras.HubGhost": "Ghost",
            "ForkExtras.HubGhostLabel": "Reading, online status, typing",
            "ForkExtras.HubPrivacy": "Privacy",
            "ForkExtras.HubPrivacyLabel": "Lock, notifications, backup",
            "ForkExtras.HubChatList": "Chat List and Folders",
            "ForkExtras.HubChatListLabel": "List, folders",
            "ForkExtras.HubTabBar": "Tab Bar",
            "ForkExtras.HubTabBarLabel": "Tabs, search",
            "ForkExtras.HubMessages": "Messages and Composer",
            "ForkExtras.HubMessagesLabel": "Bubbles, sending, translation",
            "ForkExtras.HubMedia": "Calls and Audio",
            "ForkExtras.HubMediaLabel": "Calls, voice, music",
            "ForkExtras.HubProfile": "Profile and Effects",
            "ForkExtras.HubProfileLabel": "Profile details, glow, Premium",
            "ForkExtras.HubNetwork": "Network",
            "ForkExtras.HubNetworkLabel": "Proxy, downloads, background connection",
            "ForkExtras.HideAllChats": "Hide All Chats Tab",
            "ForkExtras.HideAllChatsFooter": "With folders, hide All Chats and show only your folders.",
            "ForkExtras.RememberLastFolder": "Remember Last Folder",
            "ForkExtras.RememberLastFolderFooter": "Open the last used folder after launch or switching accounts.",
            "ForkExtras.HideTabBar": "Hide Tab Bar",
            "ForkExtras.HideTabBarFooter": "Hides the bar at the bottom on iPhone. Settings then opens from the chat list. iPad always shows the bar.",
            "ForkExtras.ShowMessageSeconds": "Seconds in Timestamps",
            "ForkExtras.ShowMessageSecondsFooter": "Show seconds in message times.",
            "ForkExtras.WideChannelPosts": "Wide Channel Posts",
            "ForkExtras.WideChannelPostsFooter": "Messages use more of the screen width.",
            "ForkExtras.StickerSize": "Sticker Size",
            "ForkExtras.DoubleTapToEdit": "Double-Tap to Edit",
            "ForkExtras.DoubleTapToEditFooter": "Double-tap your own message to edit it.",
            "ForkExtras.QuickTranslate": "Quick Translate",
            "ForkExtras.QuickTranslateFooter": "Always show Translate in the message menu.",
            "ForkExtras.SaveToCloud": "Save to Saved Messages",
            "ForkExtras.SaveToCloudFooter": "Adds Save to Saved Messages to the message menu.",
            "ForkExtras.SelectFromAuthor": "Select from Author",
            "ForkExtras.SelectFromAuthorFooter": "Adds a menu action that selects this sender's loaded messages.",
            "ForkExtras.DownloadSpeedBoost": "Download Speed Boost",
            "ForkExtras.DownloadSpeedBoostFooter": "Downloads faster using more connections. Uses more data and battery.",
            "ForkExtras.OutgoingPhotoQuality": "Outgoing Photo Quality",
            "ForkExtras.OutgoingPhotoQualityDefault": "Default (1280)",
            "ForkExtras.OutgoingPhotoQualityBetter": "Better (1920)",
            "ForkExtras.OutgoingPhotoQualityMax": "Maximum (1920, best quality)",
            "ForkExtras.OutgoingPhotoQualityFooter": "Better and Maximum send photos up to 1920 px; Maximum also compresses less. In Low Power Mode or when the phone is hot, photos are sent at 1280 px.",
        ],
        "ru": [
            "ForkExtras.wideTabBar": "Широкая панель вкладок",
            "ForkExtras.integratedTabSearch": "Поиск внутри панели",
            "ForkExtras.tabSearchOnLeft": "Поиск слева",

            "ForkExtras.BottomFolders": "Папки снизу",
            "ForkExtras.AvatarGlow": "Свечение аватарок",
            "ForkExtras.ReactionGlow": "Свечение реакций",
            "ForkExtras.ContactsTab": "Вкладка «Контакты»",

            "ForkExtras.Title": "Дополнительно",
            "ForkExtras.GhostModeMaster": "Режим призрака",
            "ForkExtras.GhostDontReadMessages": "Не отмечать сообщения прочитанными",
            "ForkExtras.GhostDontReadStories": "Не отмечать истории просмотренными",
            "ForkExtras.GhostDontSendOnline": "Не показывать статус «В сети»",
            "ForkExtras.GhostDontSendTyping": "Не показывать «Печатает…»",
            "ForkExtras.GhostGoOfflineAutomatically": "Сразу уходить в офлайн",
            "ForkExtras.GhostGoOfflineAutomaticallyFooter": "Сразу уходить в офлайн после короткого появления в сети.",
            "ForkExtras.GhostReadOnInteract": "Читать при взаимодействии",
            "ForkExtras.GhostReadOnInteractFooter": "Если включено «Не отмечать сообщения прочитанными», ответ или реакция отмечает чат прочитанным и ненадолго показывает вас в сети.",
            "ForkExtras.GhostAlertBeforeOpeningStory": "Спрашивать перед открытием истории",
            "ForkExtras.GhostAlertBeforeOpeningStoryFooter": "Спрашивать перед открытием истории.",
            "ForkExtras.GhostModeFooter": "Режим призрака включает все пункты «Не…» и «Сразу уходить в офлайн». Каждый можно изменить отдельно.",
            "ForkExtras.InstantPasscode": "Мгновенная блокировка",
            "ForkExtras.InstantPasscodeFooter": "Блокировать приложение сразу, как только вы из него выходите.",
            "ForkExtras.StreamerMode": "Режим стримера",
            "ForkExtras.StreamerModeFooter": "Скрывает номер телефона и имя пользователя в профилях и вверху Настроек.",
            "ForkExtras.HideMentions": "Скрыть уведомления об упоминаниях",
            "ForkExtras.HideMentionsFooter": "Без уведомлений, когда вас упоминают.",
            "ForkExtras.HidePinned": "Скрыть уведомления о закреплении",
            "ForkExtras.HidePinnedFooter": "Без уведомлений о закреплённых сообщениях.",
            "ForkExtras.SessionBackup": "Резерв входа в Связке ключей",
            "ForkExtras.SessionBackupFooter": "Хранит копию входа в Связке ключей iPhone, чтобы после переустановки не входить заново.",
            "ForkExtras.CompactChatList": "Компактный список чатов",
            "ForkExtras.CompactMessagePreview": "Сообщения в одну строку",
            "ForkExtras.CompactFolderNames": "Компактные названия папок",
            "ForkExtras.UIDensityFooter": "На экране помещается больше. Строки остаются удобными для нажатия.",
            "ForkExtras.HideReactionsBar": "Скрыть реакции",
            "ForkExtras.HideReactionsBarFooter": "Скрывает реакции под сообщениями.",
            "ForkExtras.ShowDC": "Показать DC и дату регистрации",
            "ForkExtras.ShowProfileId": "Показать ID профиля",
            "ForkExtras.PrivacyFooter": "Показывает дополнительные сведения в профилях.",
            "ForkExtras.AccentSaturation": "Насыщенность акцента",
            "ForkExtras.ConfirmBeforeCall": "Подтверждать перед звонком",
            "ForkExtras.SendWithReturnKey": "Отправка по Enter",
            "ForkExtras.SendWithReturnKeyFooter": "Enter отправляет сообщение, а не переносит строку.",
            "ForkExtras.ForceBuiltInMic": "Только встроенный микрофон",
            "ForkExtras.KeepAliveInBackground": "Держать приложение в фоне",
            "ForkExtras.KeepAliveInBackgroundFooter": "Тихий звук не даёт приложению засыпать, поэтому звонки и сообщения приходят при заблокированном экране. В этой сборке нет push-уведомлений. Расходует больше батареи.",
            "ForkExtras.ForceBuiltInMicFooter": "Звонки и голосовые используют микрофон iPhone, даже если подключены Bluetooth-наушники.",
            "ForkExtras.CallsFooter": "Спрашивать перед началом звонка.",
            "ForkExtras.TranslationBackend": "Перевод",
            "ForkExtras.TranscriptionBackend": "Расшифровка голоса",
            "ForkExtras.TranslationFooter": "Выберите, чем переводить сообщения и расшифровывать голосовые. Работает без Telegram Premium.",
            "ForkExtras.ScrollToNextChat": "Свайп к следующему чату",
            "ForkExtras.ScrollToNextChatFooter": "Смахните вверх в конце чата, чтобы открыть следующий непрочитанный.",
            "ForkExtras.BackendDefault": "По умолчанию",
            "ForkExtras.BackendSystem": "Системный (Apple)",
            "ForkExtras.BackendApple": "На устройстве (Apple)",
            "ForkExtras.SaveDeletedMessages": "Сохранять удалённые",
            "ForkExtras.SaveDeletedMessagesFooter": "Удалённые сообщения, включая исчезающие после просмотра, остаются в чате с пометкой 🧹. Они есть и в «Удалённые».",
            "ForkExtras.SaveMessagesHistory": "История правок",
            "ForkExtras.SaveMessagesHistoryFooter": "Сохраняет прежний текст при правке. Открывается из меню сообщения.",
            "ForkExtras.SaveMedia": "Сохранять медиа",
            "ForkExtras.SaveMediaFooter": "Сохраняет копию фото и файлов, когда сообщение удаляют или оно исчезает. Они в «Сохранённых вложениях».",
            "ForkExtras.SaveForBots": "Также сохранять ботов",
            "ForkExtras.AyuForward": "Пересылать всё",
            "ForkExtras.AyuForwardFooter": "Пересылка из каналов с запретом пересылки и пересылка удалённых сообщений. Медиа загружается заново, без автора.",
            "ForkExtras.BypassDownloadRestrictions": "Сохранять истории и защищённые медиа",
            "ForkExtras.ShowSensitiveContent": "Показывать материалы 18+",
            "ForkExtras.ShowSensitiveContentFooter": "Показывает медиа и чаты 18+ без размытия и проверки возраста, включая каналы, которые Telegram скрывает на iPhone. Только на этом телефоне.",
            "ForkExtras.BypassDownloadRestrictionsFooter": "Сохраняйте истории и защищённые медиа без Premium, даже если пересылка запрещена. Защищённые истории больше не прячутся от скриншотов и записи экрана.",
            "ForkExtras.ProactiveSaveMedia": "Активно скачивать медиа",
            "ForkExtras.ProactiveSaveMediaFooter": "Скачивает вложения сразу, чтобы они сохранились до того, как исчезнут или будут удалены.",
            "ForkExtras.DeletedMessageMark": "Метка удалённого",
            "ForkExtras.DeletedMessageMarkFooter": "Показывается рядом со временем у сохранённого удалённого сообщения.",
            "ForkExtras.EditedMessageMark": "Метка изменённого",
            "ForkExtras.EditedMessageMarkFooter": "Показывается вместо «изменено». Оставьте пустым для стандартной метки.",
            "ForkExtras.LocalPremium": "Локальный Telegram Premium",
            "ForkExtras.LocalPremiumFooter": "Функции Premium, работающие только на этом устройстве: скрытый просмотр историй, HD-истории, эффекты стикеров. Это не подписка, значка у вас никто не увидит.",
            "ForkExtras.AutoFetchMtProxy": "Авто MTProxy",
            "ForkExtras.AutoFetchMtProxyFooter": "Автоматически подключается через самый быстрый публичный MTProxy. Эти серверы не попадают в сохранённые. Они не видят ваши чаты, но видят IP-адрес.",
            "ForkExtras.HideBlockedMessages": "Скрыть заблокированных",
            "ForkExtras.HideBlockedMessagesFooter": "Скрывает сообщения и набор текста от заблокированных.",
            "ForkExtras.GhostScheduleMessages": "Задержка отправки в режиме призрака",
            "ForkExtras.GhostScheduleMessagesFooter": "В полном режиме призрака сообщения уходят с небольшой задержкой (около 12 секунд, для медиа дольше), чтобы вы не появлялись в сети.",
            "ForkExtras.AllowSecretScreenshots": "Скриншоты в секретных чатах",
            "ForkExtras.AllowSecretScreenshotsFooter": "Скриншоты в секретных чатах и исчезающих медиа. Собеседник не получает уведомление.",
            "ForkExtras.ExpireTtlButton": "Кнопка «Удалить сейчас»",
            "ForkExtras.ExpireTtlButtonFooter": "Нажмите на пламя у исчезающего фото или видео, чтобы оно исчезло сразу.",
            "ForkExtras.KeepBannedChats": "Сохранять забаненные чаты",
            "ForkExtras.KeepBannedChatsFooter": "Чаты, из которых вас удалили или заблокировали, остаются в списке.",
            "ForkExtras.RegexFilters": "Фильтры сообщений",
            "ForkExtras.RegexFiltersCaseInsensitive": "Без учёта регистра",
            "ForkExtras.RegexFiltersPatterns": "Шаблоны (по одному в строке)",
            "ForkExtras.RegexFiltersFooter": "Скрывает сообщения, текст, кнопки или ссылки которых подходят под регулярное выражение; тип — как <type>N</type>. Импорт — по ссылке tg://ayu/filters/import/…",
            "ForkExtras.ExportMessageSaving": "Экспорт удалённых и правок",
            "ForkExtras.ImportMessageSaving": "Импорт удалённых и правок",
            "ForkExtras.ImportMessageSavingMerge": "Объединить с текущей",
            "ForkExtras.ImportMessageSavingReplace": "Заменить текущую",
            "ForkExtras.MessageSavingDbFooter": "Сохраните или восстановите удалённые сообщения, историю правок и вложения с этого устройства. Импорт также принимает файл records.json.",
            "ForkExtras.ExportMessageSavingDone": "Экспортировано записей: {count}.",
            "ForkExtras.ExportMessageSavingFailed": "Не удалось создать пакет экспорта.",
            "ForkExtras.ImportMessageSavingDone": "Добавлено новых записей: {count}.",
            "ForkExtras.ImportMessageSavingFailed": "Не удалось импортировать файл.",
            "ForkExtras.HubFooter": "Все функции BananaGram собраны здесь.",
            "ForkExtras.HubNinja": "История и фильтры",
            "ForkExtras.HubNinjaLabel": "Удалённые, фильтры, защищённые медиа",
            "ForkExtras.HubGhost": "Невидимка",
            "ForkExtras.HubGhostLabel": "Прочтение, статус в сети, набор",
            "ForkExtras.HubPrivacy": "Приватность",
            "ForkExtras.HubPrivacyLabel": "Блокировка, уведомления, бэкап",
            "ForkExtras.HubChatList": "Список чатов и папки",
            "ForkExtras.HubChatListLabel": "Список, папки",
            "ForkExtras.HubTabBar": "Панель вкладок",
            "ForkExtras.HubTabBarLabel": "Вкладки, поиск",
            "ForkExtras.HubMessages": "Сообщения и ввод",
            "ForkExtras.HubMessagesLabel": "Пузыри, отправка, перевод",
            "ForkExtras.HubMedia": "Звонки и звук",
            "ForkExtras.HubMediaLabel": "Звонки, голосовые, музыка",
            "ForkExtras.HubProfile": "Профиль и эффекты",
            "ForkExtras.HubProfileLabel": "Сведения профиля, свечение, Premium",
            "ForkExtras.HubNetwork": "Сеть",
            "ForkExtras.HubNetworkLabel": "Прокси, загрузки, работа в фоне",
            "ForkExtras.HideAllChats": "Скрыть «Все чаты»",
            "ForkExtras.HideAllChatsFooter": "Если есть папки, скрыть «Все чаты» и показывать только папки.",
            "ForkExtras.RememberLastFolder": "Запоминать последнюю папку",
            "ForkExtras.RememberLastFolderFooter": "Открывать последнюю папку после запуска или смены аккаунта.",
            "ForkExtras.HideTabBar": "Скрыть панель вкладок",
            "ForkExtras.HideTabBarFooter": "Скрывает нижнюю панель на iPhone. Настройки открываются из списка чатов. На iPad панель видна всегда.",
            "ForkExtras.ShowMessageSeconds": "Секунды во времени",
            "ForkExtras.ShowMessageSecondsFooter": "Показывать секунды во времени сообщений.",
            "ForkExtras.WideChannelPosts": "Широкие посты",
            "ForkExtras.WideChannelPostsFooter": "Сообщения занимают больше ширины экрана.",
            "ForkExtras.StickerSize": "Размер стикеров",
            "ForkExtras.DoubleTapToEdit": "Двойной тап — править",
            "ForkExtras.DoubleTapToEditFooter": "Дважды нажмите своё сообщение, чтобы изменить его.",
            "ForkExtras.QuickTranslate": "Быстрый перевод",
            "ForkExtras.QuickTranslateFooter": "Всегда показывать «Перевести» в меню сообщения.",
            "ForkExtras.SaveToCloud": "В Избранное",
            "ForkExtras.SaveToCloudFooter": "Добавляет в меню сообщения пункт «В Избранное».",
            "ForkExtras.SelectFromAuthor": "Выбрать от автора",
            "ForkExtras.SelectFromAuthorFooter": "Добавляет в меню пункт, который выделяет загруженные сообщения этого отправителя.",
            "ForkExtras.DownloadSpeedBoost": "Ускорить загрузки",
            "ForkExtras.DownloadSpeedBoostFooter": "Загрузка быстрее за счёт нескольких соединений. Расходует больше трафика и батареи.",
            "ForkExtras.OutgoingPhotoQuality": "Качество исходящих фото",
            "ForkExtras.OutgoingPhotoQualityDefault": "Обычное (1280)",
            "ForkExtras.OutgoingPhotoQualityBetter": "Лучше (1920)",
            "ForkExtras.OutgoingPhotoQualityMax": "Максимум (1920, лучшее качество)",
            "ForkExtras.OutgoingPhotoQualityFooter": "«Лучше» и «Максимум» отправляют фото до 1920 px, «Максимум» ещё и сжимает слабее. В режиме энергосбережения или при нагреве фото уходят в 1280 px.",
        ],
    ]
    
    private static func languageCode() -> String {
        return ForkPresentationLanguage.prefersRussianStrings ? "ru" : "en"
    }
    
    static func string(forKey key: String) -> String {
        let code = languageCode()
        if let value = translations[code]?[key] {
            return value
        }
        return translations["en"]?[key] ?? key
    }
    
    static var title: String { string(forKey: "ForkExtras.Title") }
    static var ghostModeMaster: String { string(forKey: "ForkExtras.GhostModeMaster") }
    static var ghostDontReadMessages: String { string(forKey: "ForkExtras.GhostDontReadMessages") }
    static var ghostDontReadStories: String { string(forKey: "ForkExtras.GhostDontReadStories") }
    static var ghostDontSendOnline: String { string(forKey: "ForkExtras.GhostDontSendOnline") }
    static var ghostDontSendTyping: String { string(forKey: "ForkExtras.GhostDontSendTyping") }
    static var ghostGoOfflineAutomatically: String { string(forKey: "ForkExtras.GhostGoOfflineAutomatically") }
    static var ghostGoOfflineAutomaticallyFooter: String { string(forKey: "ForkExtras.GhostGoOfflineAutomaticallyFooter") }
    static var ghostReadOnInteract: String { string(forKey: "ForkExtras.GhostReadOnInteract") }
    static var ghostReadOnInteractFooter: String { string(forKey: "ForkExtras.GhostReadOnInteractFooter") }
    static var ghostAlertBeforeOpeningStory: String { string(forKey: "ForkExtras.GhostAlertBeforeOpeningStory") }
    static var ghostAlertBeforeOpeningStoryFooter: String { string(forKey: "ForkExtras.GhostAlertBeforeOpeningStoryFooter") }
    static var ghostModeFooter: String { string(forKey: "ForkExtras.GhostModeFooter") }
    static var instantPasscode: String { string(forKey: "ForkExtras.InstantPasscode") }
    static var instantPasscodeFooter: String { string(forKey: "ForkExtras.InstantPasscodeFooter") }
    static var streamerMode: String { string(forKey: "ForkExtras.StreamerMode") }
    static var streamerModeFooter: String { string(forKey: "ForkExtras.StreamerModeFooter") }
    static var hideMentions: String { string(forKey: "ForkExtras.HideMentions") }
    static var hideMentionsFooter: String { string(forKey: "ForkExtras.HideMentionsFooter") }
    static var hidePinned: String { string(forKey: "ForkExtras.HidePinned") }
    static var hidePinnedFooter: String { string(forKey: "ForkExtras.HidePinnedFooter") }
    static var sessionBackup: String { string(forKey: "ForkExtras.SessionBackup") }
    static var sessionBackupFooter: String { string(forKey: "ForkExtras.SessionBackupFooter") }
    static var compactChatList: String { string(forKey: "ForkExtras.CompactChatList") }
    static var compactMessagePreview: String { string(forKey: "ForkExtras.CompactMessagePreview") }
    static var compactFolderNames: String { string(forKey: "ForkExtras.CompactFolderNames") }
    static var uiDensityFooter: String { string(forKey: "ForkExtras.UIDensityFooter") }
    static var hideReactionsBar: String { string(forKey: "ForkExtras.HideReactionsBar") }
    static var hideReactionsBarFooter: String { string(forKey: "ForkExtras.HideReactionsBarFooter") }
    static var showDC: String { string(forKey: "ForkExtras.ShowDC") }
    static var showProfileId: String { string(forKey: "ForkExtras.ShowProfileId") }
    static var privacyFooter: String { string(forKey: "ForkExtras.PrivacyFooter") }
    static var accentSaturation: String { string(forKey: "ForkExtras.AccentSaturation") }
    static var confirmBeforeCall: String { string(forKey: "ForkExtras.ConfirmBeforeCall") }
    static var sendWithReturnKey: String { string(forKey: "ForkExtras.SendWithReturnKey") }
    static var sendWithReturnKeyFooter: String { string(forKey: "ForkExtras.SendWithReturnKeyFooter") }
    static var forceBuiltInMic: String { string(forKey: "ForkExtras.ForceBuiltInMic") }
    static var forceBuiltInMicFooter: String { string(forKey: "ForkExtras.ForceBuiltInMicFooter") }
    static var keepAliveInBackground: String { string(forKey: "ForkExtras.KeepAliveInBackground") }
    static var keepAliveInBackgroundFooter: String { string(forKey: "ForkExtras.KeepAliveInBackgroundFooter") }
    static var callsFooter: String { string(forKey: "ForkExtras.CallsFooter") }
    static var translationBackend: String { string(forKey: "ForkExtras.TranslationBackend") }
    static var transcriptionBackend: String { string(forKey: "ForkExtras.TranscriptionBackend") }
    static var translationFooter: String { string(forKey: "ForkExtras.TranslationFooter") }
    static var scrollToNextChat: String { string(forKey: "ForkExtras.ScrollToNextChat") }
    static var scrollToNextChatFooter: String { string(forKey: "ForkExtras.ScrollToNextChatFooter") }
    static var saveDeletedMessages: String { string(forKey: "ForkExtras.SaveDeletedMessages") }
    static var saveDeletedMessagesFooter: String { string(forKey: "ForkExtras.SaveDeletedMessagesFooter") }
    static var saveMessagesHistory: String { string(forKey: "ForkExtras.SaveMessagesHistory") }
    static var saveMessagesHistoryFooter: String { string(forKey: "ForkExtras.SaveMessagesHistoryFooter") }
    static var saveMedia: String { string(forKey: "ForkExtras.SaveMedia") }
    static var saveMediaFooter: String { string(forKey: "ForkExtras.SaveMediaFooter") }
    static var saveForBots: String { string(forKey: "ForkExtras.SaveForBots") }
    static var ayuForward: String { string(forKey: "ForkExtras.AyuForward") }
    static var ayuForwardFooter: String { string(forKey: "ForkExtras.AyuForwardFooter") }
    static var bypassDownloadRestrictions: String { string(forKey: "ForkExtras.BypassDownloadRestrictions") }
    static var showSensitiveContent: String { string(forKey: "ForkExtras.ShowSensitiveContent") }
    static var showSensitiveContentFooter: String { string(forKey: "ForkExtras.ShowSensitiveContentFooter") }
    static var bypassDownloadRestrictionsFooter: String { string(forKey: "ForkExtras.BypassDownloadRestrictionsFooter") }
    static var proactiveSaveMedia: String { string(forKey: "ForkExtras.ProactiveSaveMedia") }
    static var proactiveSaveMediaFooter: String { string(forKey: "ForkExtras.ProactiveSaveMediaFooter") }
    static var deletedMessageMark: String { string(forKey: "ForkExtras.DeletedMessageMark") }
    static var deletedMessageMarkFooter: String { string(forKey: "ForkExtras.DeletedMessageMarkFooter") }
    static var editedMessageMark: String { string(forKey: "ForkExtras.EditedMessageMark") }
    static var editedMessageMarkFooter: String { string(forKey: "ForkExtras.EditedMessageMarkFooter") }
    static var localPremium: String { string(forKey: "ForkExtras.LocalPremium") }
    static var localPremiumFooter: String { string(forKey: "ForkExtras.LocalPremiumFooter") }
    static var autoFetchMtProxy: String { string(forKey: "ForkExtras.AutoFetchMtProxy") }
    static var autoFetchMtProxyFooter: String { string(forKey: "ForkExtras.AutoFetchMtProxyFooter") }
    static var hideBlockedMessages: String { string(forKey: "ForkExtras.HideBlockedMessages") }
    static var hideBlockedMessagesFooter: String { string(forKey: "ForkExtras.HideBlockedMessagesFooter") }
    static var ghostScheduleMessages: String { string(forKey: "ForkExtras.GhostScheduleMessages") }
    static var ghostScheduleMessagesFooter: String { string(forKey: "ForkExtras.GhostScheduleMessagesFooter") }
    static var allowSecretScreenshots: String { string(forKey: "ForkExtras.AllowSecretScreenshots") }
    static var allowSecretScreenshotsFooter: String { string(forKey: "ForkExtras.AllowSecretScreenshotsFooter") }
    static var expireTtlButton: String { string(forKey: "ForkExtras.ExpireTtlButton") }
    static var expireTtlButtonFooter: String { string(forKey: "ForkExtras.ExpireTtlButtonFooter") }
    static var keepBannedChats: String { string(forKey: "ForkExtras.KeepBannedChats") }
    static var keepBannedChatsFooter: String { string(forKey: "ForkExtras.KeepBannedChatsFooter") }
    static var regexFilters: String { string(forKey: "ForkExtras.RegexFilters") }
    static var regexFiltersCaseInsensitive: String { string(forKey: "ForkExtras.RegexFiltersCaseInsensitive") }
    static var regexFiltersPatterns: String { string(forKey: "ForkExtras.RegexFiltersPatterns") }
    static var regexFiltersFooter: String { string(forKey: "ForkExtras.RegexFiltersFooter") }
    static var exportMessageSaving: String { string(forKey: "ForkExtras.ExportMessageSaving") }
    static var importMessageSaving: String { string(forKey: "ForkExtras.ImportMessageSaving") }
    static var importMessageSavingMerge: String { string(forKey: "ForkExtras.ImportMessageSavingMerge") }
    static var importMessageSavingReplace: String { string(forKey: "ForkExtras.ImportMessageSavingReplace") }
    static var messageSavingDbFooter: String { string(forKey: "ForkExtras.MessageSavingDbFooter") }
    static var exportMessageSavingDone: String { string(forKey: "ForkExtras.ExportMessageSavingDone") }
    static var exportMessageSavingFailed: String { string(forKey: "ForkExtras.ExportMessageSavingFailed") }
    static var importMessageSavingDone: String { string(forKey: "ForkExtras.ImportMessageSavingDone") }
    static var importMessageSavingFailed: String { string(forKey: "ForkExtras.ImportMessageSavingFailed") }
    static var hubFooter: String { string(forKey: "ForkExtras.HubFooter") }
    static var hubNinja: String { string(forKey: "ForkExtras.HubNinja") }
    static var hubNinjaLabel: String { string(forKey: "ForkExtras.HubNinjaLabel") }
    static var hubGhost: String { string(forKey: "ForkExtras.HubGhost") }
    static var hubGhostLabel: String { string(forKey: "ForkExtras.HubGhostLabel") }
    static var hubPrivacy: String { string(forKey: "ForkExtras.HubPrivacy") }
    static var hubPrivacyLabel: String { string(forKey: "ForkExtras.HubPrivacyLabel") }
    static var hubChatList: String { string(forKey: "ForkExtras.HubChatList") }
    static var hubChatListLabel: String { string(forKey: "ForkExtras.HubChatListLabel") }
    static var hubTabBar: String { string(forKey: "ForkExtras.HubTabBar") }
    static var hubTabBarLabel: String { string(forKey: "ForkExtras.HubTabBarLabel") }
    static var hubMessages: String { string(forKey: "ForkExtras.HubMessages") }
    static var hubMessagesLabel: String { string(forKey: "ForkExtras.HubMessagesLabel") }
    static var hubMedia: String { string(forKey: "ForkExtras.HubMedia") }
    static var hubMediaLabel: String { string(forKey: "ForkExtras.HubMediaLabel") }
    static var hubProfile: String { string(forKey: "ForkExtras.HubProfile") }
    static var hubProfileLabel: String { string(forKey: "ForkExtras.HubProfileLabel") }
    static var hubNetwork: String { string(forKey: "ForkExtras.HubNetwork") }
    static var hubNetworkLabel: String { string(forKey: "ForkExtras.HubNetworkLabel") }
    static var hideAllChats: String { string(forKey: "ForkExtras.HideAllChats") }
    static var hideAllChatsFooter: String { string(forKey: "ForkExtras.HideAllChatsFooter") }
    static var rememberLastFolder: String { string(forKey: "ForkExtras.RememberLastFolder") }
    static var rememberLastFolderFooter: String { string(forKey: "ForkExtras.RememberLastFolderFooter") }
    static var hideTabBar: String { string(forKey: "ForkExtras.HideTabBar") }
    static var hideTabBarFooter: String { string(forKey: "ForkExtras.HideTabBarFooter") }
    static var showMessageSeconds: String { string(forKey: "ForkExtras.ShowMessageSeconds") }
    static var showMessageSecondsFooter: String { string(forKey: "ForkExtras.ShowMessageSecondsFooter") }
    static var wideChannelPosts: String { string(forKey: "ForkExtras.WideChannelPosts") }
    static var wideChannelPostsFooter: String { string(forKey: "ForkExtras.WideChannelPostsFooter") }
    static var stickerSize: String { string(forKey: "ForkExtras.StickerSize") }
    static var doubleTapToEdit: String { string(forKey: "ForkExtras.DoubleTapToEdit") }
    static var doubleTapToEditFooter: String { string(forKey: "ForkExtras.DoubleTapToEditFooter") }
    static var quickTranslate: String { string(forKey: "ForkExtras.QuickTranslate") }
    static var quickTranslateFooter: String { string(forKey: "ForkExtras.QuickTranslateFooter") }
    static var saveToCloud: String { string(forKey: "ForkExtras.SaveToCloud") }
    static var saveToCloudFooter: String { string(forKey: "ForkExtras.SaveToCloudFooter") }
    static var selectFromAuthor: String { string(forKey: "ForkExtras.SelectFromAuthor") }
    static var selectFromAuthorFooter: String { string(forKey: "ForkExtras.SelectFromAuthorFooter") }
    static var downloadSpeedBoost: String { string(forKey: "ForkExtras.DownloadSpeedBoost") }
    static var downloadSpeedBoostFooter: String { string(forKey: "ForkExtras.DownloadSpeedBoostFooter") }
    static var outgoingPhotoQuality: String { string(forKey: "ForkExtras.OutgoingPhotoQuality") }
    static var outgoingPhotoQualityDefault: String { string(forKey: "ForkExtras.OutgoingPhotoQualityDefault") }
    static var outgoingPhotoQualityBetter: String { string(forKey: "ForkExtras.OutgoingPhotoQualityBetter") }
    static var outgoingPhotoQualityMax: String { string(forKey: "ForkExtras.OutgoingPhotoQualityMax") }
    static var outgoingPhotoQualityFooter: String { string(forKey: "ForkExtras.OutgoingPhotoQualityFooter") }
    static var backendDefault: String { string(forKey: "ForkExtras.BackendDefault") }
    static var backendSystem: String { string(forKey: "ForkExtras.BackendSystem") }
    static var backendApple: String { string(forKey: "ForkExtras.BackendApple") }
}

private enum ForkExtrasDestination: Equatable {
    case focusQueue
    case tabSearch
    case proxy
    case security
    case accountOrder
    /// Scene 40/45: the connection status screen (route, state, the selected server's last response).
    case connectionCheck
    case barkNotifications
    /// The two pages split off Messages and composer, so that screen shows what a chat looks like and links to the rest.
    case messageSending
    case messageActions
    case voiceAndRound
    case callRecordings
    /// Less used Messages and Profile switches, one level deeper (Apple HIG: few settings up front).
    case messagesMore
    case profileMore
    /// The message long-press menu editor, its own screen (ForkMessageMenuController).
    case messageMenu
    /// Version, updates from GitHub, settings backup and the local data reset (BananaAboutController).
    case about
    /// The Deleted Messages page: saved deleted messages of every chat.
    case deletedMessages
}

private final class ForkExtrasControllerArguments {
    let updateSimpleMode: (Bool) -> Void
    let updateImportantShelf: (Bool) -> Void
    let updateGhostModeMaster: (Bool) -> Void
    let updateGhostReadOnInteract: (Bool) -> Void
    let openAccentSaturation: () -> Void
    let openTranslationBackend: () -> Void
    let openTranscriptionBackend: () -> Void
    let updateScrollToNextChatDisabled: (Bool) -> Void
    let updateDeletedMessageMark: (String) -> Void
    let updateEditedMessageMark: (String) -> Void
    let updateGhostScheduleMessages: (Bool) -> Void
    let updateRegexFilterPatternsText: (String) -> Void
    let updateTextReplacementRulesText: (String) -> Void
    let exportMessageSavingDatabase: () -> Void
    let importMessageSavingDatabase: () -> Void
    let openDestination: (ForkExtrasDestination) -> Void
    let updateMusicPolicy: (Int32, Bool) -> Void
    let openCategory: (ForkExtrasControllerFocus) -> Void
    let context: AccountContext
    let openBrandTheme: (Bool) -> Void
    let updateCallsTab: (Bool) -> Void
    let updateAppearance: (WritableKeyPath<ForkExtrasSettings, Bool>, Bool) -> Void
    let openStickerSize: () -> Void
    let openOutgoingPhotoQuality: () -> Void
    let openIntChoice: (Int32) -> Void

    init(
        updateSimpleMode: @escaping (Bool) -> Void,
        updateImportantShelf: @escaping (Bool) -> Void,
        updateGhostModeMaster: @escaping (Bool) -> Void,
        updateGhostReadOnInteract: @escaping (Bool) -> Void,
        openAccentSaturation: @escaping () -> Void,
        openTranslationBackend: @escaping () -> Void,
        openTranscriptionBackend: @escaping () -> Void,
        updateScrollToNextChatDisabled: @escaping (Bool) -> Void,
        updateDeletedMessageMark: @escaping (String) -> Void,
        updateEditedMessageMark: @escaping (String) -> Void,
        updateGhostScheduleMessages: @escaping (Bool) -> Void,
        updateTextReplacementRulesText: @escaping (String) -> Void,
        updateRegexFilterPatternsText: @escaping (String) -> Void,
        exportMessageSavingDatabase: @escaping () -> Void,
        importMessageSavingDatabase: @escaping () -> Void,
        openDestination: @escaping (ForkExtrasDestination) -> Void,
        updateMusicPolicy: @escaping (Int32, Bool) -> Void,
        openCategory: @escaping (ForkExtrasControllerFocus) -> Void,
        context: AccountContext,
        openBrandTheme: @escaping (Bool) -> Void,
        updateCallsTab: @escaping (Bool) -> Void,
        updateAppearance: @escaping (WritableKeyPath<ForkExtrasSettings, Bool>, Bool) -> Void,
        openStickerSize: @escaping () -> Void,
        openOutgoingPhotoQuality: @escaping () -> Void,
        openIntChoice: @escaping (Int32) -> Void
    ) {
        self.updateSimpleMode = updateSimpleMode
        self.updateImportantShelf = updateImportantShelf
        self.updateGhostModeMaster = updateGhostModeMaster
        self.updateGhostReadOnInteract = updateGhostReadOnInteract
        self.openAccentSaturation = openAccentSaturation
        self.openTranslationBackend = openTranslationBackend
        self.openTranscriptionBackend = openTranscriptionBackend
        self.updateScrollToNextChatDisabled = updateScrollToNextChatDisabled
        self.updateDeletedMessageMark = updateDeletedMessageMark
        self.updateEditedMessageMark = updateEditedMessageMark
        self.updateGhostScheduleMessages = updateGhostScheduleMessages
        self.updateRegexFilterPatternsText = updateRegexFilterPatternsText
        self.updateTextReplacementRulesText = updateTextReplacementRulesText
        self.exportMessageSavingDatabase = exportMessageSavingDatabase
        self.importMessageSavingDatabase = importMessageSavingDatabase
        self.openDestination = openDestination
        self.updateMusicPolicy = updateMusicPolicy
        self.openCategory = openCategory
        self.context = context
        self.openBrandTheme = openBrandTheme
        self.updateCallsTab = updateCallsTab
        self.updateAppearance = updateAppearance
        self.openStickerSize = openStickerSize
        self.openOutgoingPhotoQuality = openOutgoingPhotoQuality
        self.openIntChoice = openIntChoice
    }
}

private enum ForkExtrasSection: Int32 {
    case hub
    case ghost
    case lock
    case notifications
    case backup
    case uiDensity
    case privacy
    case calls
    case translation
    case navigation
    case messageSaving
    case messageFilters
    case smallThings
    case premium
    case proxy
    case folders
    case appearance
    case chatExtras
    case downloads
    case audio
    case developer
    case archive
    case backgroundConnection
    // Extras groups use separate section identifiers for interface, privacy and communication.
    case hubCard
    case hubLook
    case hubCommunication
    // The Network page's connection card (scene 40).
    case connectionStatus
    // Message Saving opens with the link to Deleted Messages, a block of its own.
    case deletedMessages
}

private enum ForkExtrasEntry: ItemListNodeEntry {
    case destination(Int32, String, ForkExtrasDestination)
    case audioHeader
    case musicPolicy(Int32, String, Bool)
    case designHeader(Int32, String)
    case designFooter(Int32, String)
    case brandTheme(Bool)
    case profileV2(Bool)
    case profileCover(Bool)

    /// The Extras screens that are made of explicit blocks, each block listing its rows in display order. A block is a
    /// rounded section: its header (16xx) first, its switches, and the footer that explains them last. Footers used to
    /// sit between switches inside a block, which made the screen read as one run-together list. Rows are grouped by the
    /// window they change, so a setting is where the thing it affects is.
    private static let regroupedCategories: [(focus: ForkExtrasControllerFocus, groups: [[Int32]])] = [
        (.chatList, [
            [1602, 50, 51, 53],
            [1601, 52, 1499, 1546, 1547, 1548, 1549, 2703],
            [59, 60],
            [61, 62],
            [1512],
            [1773, 1774, 1790],
            [1930],
            [2038, 2039],
            [1961, 1963],
            [2420, 2421]
        ]),
        (.tabBar, [
            [63, 64],
            [1507],
            [1502, 1503],
            [1504, 1599]
        ]),
        (.tabSearch, [
            [1598],
            [1505, 1506]
        ]),
        (.appearance, [[1716, 2719], [1618, 1531, 1532, 1553, 1619], [1597]]),
        // Scene 38: the input panel opens Messages. Scene 39: round videos and voice open Media, calls follow.
        (.messages, [
            [2200, 2201, 2043],
            [1605, 65, 1557, 1558, 67, 69, 68],
            [1508, 1509, 1735, 54, 1521, 1550, 1519],
            [1720, 1711, 1703, 1713, 1719, 1717, 1718, 1791],
            [88, 89],
            [85, 2300, 2301, 2302, 86, 87],
            [2036, 2037]
        ]),
        (.messagesMore, [
            [1931],
            [1940, 1941, 1942, 1943],
            [1944],
            [1721, 1542, 1712, 1700, 1701, 1702],
            [1533],
            [1518],
            [1607, 1510, 1513, 1517],
            [1825, 1826, 1827, 1828],
            [1960, 1962, 1964]
        ]),
        (.messageSending, [
            [1850, 2101, 2102, 1851, 1852, 1853],
            [1606, 1710, 81, 82],
            [98, 99],
            [1511, 1520, 2040, 2041],
            [2304, 2305],
            [2450, 2451, 2452, 2453]
        ]),
        (.messageActions, [
            [2320],
            [1802],
            [1800, 1801, 1803],
            [92, 93],
            [94, 95],
            [96, 97],
            [1910, 1911]
        ]),
        (.voiceAndRound, [
            [2440, 2441, 2447, 2442, 2443, 2444, 2445, 2446],
            [2460, 2461, 2462, 2463, 2464, 2465, 2466, 2467, 2468],
            [2042, 1515, 1516, 1559, 1612]
        ]),
        (.media, [
            [2202],
            [1608, 2499, 80, 84],
            [83],
            [2455, 2456],
            [1613, 1554, 1555, 1556, 1614, 1982],
            [1750, 1751, 1752, 1753, 1754, 1755, 2021, 1757, 1758],
            [1860, 1861, 1862, 1863, 1864, 1865],
            [1912, 1913, 1914],
            [2381, 2382],
            [2000, 2001, 2002, 2003, 2004]
        ]),
        (.profile, [
            [2470, 2469, 2472, 2471],
            [55, 56, 1551, 1714, 2020, 1552, 1543, 58],
            [1739, 1731, 1732, 1730, 1733, 1734, 1980, 1981, 2106],
            [2034, 2035],
            [2362, 2363, 2364],
            [2457, 2458],
            [2044]
        ]),
        (.profileMore, [
            [1740, 1736, 1737, 1738],
            [1603, 1500, 1501, 1541, 2022, 57],
            [1604, 140, 141]
        ]),
        (.ghost, [[1560, 1561, 1562], [1770, 1771, 1772]]),
        (.privacy, [
            [28, 2032, 29],
            [30, 31],
            [2360, 2361],
            [2045, 32, 34],
            [2046, 38, 1775, 40, 39, 41],
            [2430, 2431],
            [42, 43]
        ])
    ]

    private static let interfaceGroups: [[Int32]] = regroupedCategories.flatMap { $0.groups }

    /// The screen that owns a row after the regrouping, so links and search results made when the rows were spread over
    /// the old Interface and Chats screens still open on the right page.
    static func regroupedOwner(of id: Int32) -> ForkExtrasControllerFocus? {
        return regroupedCategories.first(where: { category in category.groups.contains(where: { $0.contains(id) }) })?.focus
    }

    case simpleMode(Bool)
    case importantShelf(Bool)
    case hubAppearance
    case hubNinja
    case hubGhost
    case hubPrivacy
    case hubChatList
    case hubTabBar
    case hubMessages
    case hubMedia
    case hubProfile
    case hubNetwork
    case hubCard
    case hubSectionsHeader
    case hubLookHeader
    case hubCommunicationHeader
    /// Network page (scene 40): how the app connects right now. `detail` is the proxy's kind and host, never a secret.
    case connectionStatus(title: String, detail: String, viaProxy: Bool)
    case ghostModeMaster(Bool)
    case ghostReadOnInteract(Bool)
    case ghostScheduleMessages(Bool)
    case accentSaturation(Int32)
    case translationBackend(ForkTranslationBackend)
    /// A translation service's API key: id, title, the stored key and the setting it writes.
    case translationApiKey(Int32, String, String, ForkTranslationAPIKeys.Service)
    case transcriptionBackend(ForkTranscriptionBackend)
    case scrollToNextChat(Bool)
    case deletedMessageMark(String)
    case editedMessageMark(String)
    case exportMessageSavingDatabase
    case importMessageSavingDatabase
    case regexFiltersPatterns(String)
    case textReplacementRules(String)
    case regexFiltersFooter(Int)
    case tabPreview(Int32, BananaTabBarLayout, CGFloat)
    case callsTab(Bool)
    case appearanceToggle(Int32, String, Bool, WritableKeyPath<ForkExtrasSettings, Bool>)
    /// A plain on/off row for one setting: its id (stable: links, search and the screen's grouping use it), the
    /// section it is drawn in outside the regrouped screens, its title, its value and the setting it writes.
    case settingToggle(Int32, ForkExtrasSection, String, Bool, WritableKeyPath<ForkExtrasSettings, Bool>)
    /// The plain explanation under a block: its id, its section outside the regrouped screens, and its text.
    case settingFooter(Int32, ForkExtrasSection, String)
    case stickerSize(Int32)
    /// A row that opens a list of numeric choices (id, title, current value's label); `openIntChoice` picks by id.
    case intChoice(Int32, String, String)
    case outgoingPhotoQuality(Int32)
    case visualPhoneNumber(String)

    var section: ItemListSectionId {
        if let group = Self.interfaceGroups.firstIndex(where: { $0.contains(self.stableId) }) {
            return Int32(100 + group)
        }
        switch self {
        case let .settingToggle(_, section, _, _, _), let .settingFooter(_, section, _):
            return section.rawValue
        case let .destination(_, _, destination):
            switch destination {
            case .proxy: return ForkExtrasSection.proxy.rawValue
            case .security: return ForkExtrasSection.hub.rawValue
            case .focusQueue: return ForkExtrasSection.hubCommunication.rawValue
            case .accountOrder: return ForkExtrasSection.hubLook.rawValue
            case .connectionCheck, .barkNotifications: return ForkExtrasSection.proxy.rawValue
            case .callRecordings: return ForkExtrasSection.calls.rawValue
            case .messageSending, .messageActions, .voiceAndRound, .messagesMore, .profileMore, .tabSearch, .messageMenu: return ForkExtrasSection.appearance.rawValue
            case .about: return ForkExtrasSection.backup.rawValue
            case .deletedMessages: return ForkExtrasSection.deletedMessages.rawValue
            }
        case .audioHeader, .musicPolicy: return ForkExtrasSection.audio.rawValue
        case .designHeader, .designFooter, .brandTheme: return 100
        case .hubCommunicationHeader, .hubNinja, .hubMessages, .hubMedia, .hubNetwork:
            return ForkExtrasSection.hubCommunication.rawValue
        case .hubSectionsHeader, .hubGhost, .hubPrivacy:
            return ForkExtrasSection.hub.rawValue
        case .hubLookHeader, .hubAppearance, .hubChatList, .hubTabBar, .hubProfile:
            return ForkExtrasSection.hubLook.rawValue
        case .hubCard, .simpleMode:
            return ForkExtrasSection.hubCard.rawValue
        case .connectionStatus:
            return ForkExtrasSection.connectionStatus.rawValue
        case .ghostModeMaster, .ghostReadOnInteract, .ghostScheduleMessages:
            return ForkExtrasSection.ghost.rawValue
        case .accentSaturation:
            return ForkExtrasSection.privacy.rawValue
        case .translationBackend, .translationApiKey, .transcriptionBackend:
            return ForkExtrasSection.translation.rawValue
        case .scrollToNextChat:
            return ForkExtrasSection.navigation.rawValue
        case .deletedMessageMark, .editedMessageMark, .exportMessageSavingDatabase, .importMessageSavingDatabase:
            return ForkExtrasSection.messageSaving.rawValue
        case .regexFiltersPatterns, .regexFiltersFooter:
            return ForkExtrasSection.messageFilters.rawValue
        case .textReplacementRules:
            return ForkExtrasSection.appearance.rawValue
        case .tabPreview, .callsTab, .appearanceToggle, .visualPhoneNumber, .intChoice, .stickerSize, .profileV2, .profileCover, .importantShelf:
            return ForkExtrasSection.appearance.rawValue
        case .outgoingPhotoQuality:
            return ForkExtrasSection.chatExtras.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case let .destination(id, _, _): return id
        case .audioHeader: return 2000
        case let .musicPolicy(id, _, _): return id
        case let .designHeader(id, _): return id
        case let .designFooter(id, _): return id
        case let .brandTheme(dark): return dark ? 1611 : 1610
        case .profileV2: return 2469
        case .profileCover: return 2472
        case let .tabPreview(id, _, _): return id
        case .callsTab: return 1503
        case let .appearanceToggle(id, _, _, _): return id
        case let .settingToggle(id, _, _, _, _): return id
        case let .settingFooter(id, _, _): return id
        case let .intChoice(id, _, _): return id
        case .simpleMode: return 2701
        case .importantShelf: return 2703
        case .hubAppearance: return 1540
        case .hubNinja: return 0
        case .hubGhost: return 1
        case .hubPrivacy: return 2
        case .hubChatList: return 3
        case .hubMessages: return 4
        case .hubTabBar: return 7
        case .hubMedia: return 8
        case .hubProfile: return 23
        case .hubNetwork: return 5
        case .hubCard: return 1996
        // Not 2110: that id is the round video countdown, whose block placed this card at the end of the Network page.
        case .connectionStatus: return 2109
        case .hubSectionsHeader: return 1997
        case .hubLookHeader: return 1998
        case .hubCommunicationHeader: return 1999
        case .ghostModeMaster: return 9
        case .ghostReadOnInteract: return 16
        case .ghostScheduleMessages: return 20
        case .accentSaturation: return 57
        case .stickerSize: return 69
        case .translationBackend: return 85
        case let .translationApiKey(id, _, _, _): return id
        case .transcriptionBackend: return 86
        case .scrollToNextChat: return 88
        case .outgoingPhotoQuality: return 98
        case .visualPhoneNumber: return 1737
        case .deletedMessageMark: return 123
        case .editedMessageMark: return 125
        case .exportMessageSavingDatabase: return 127
        case .importMessageSavingDatabase: return 128
        case .regexFiltersPatterns: return 136
        case .textReplacementRules: return 2452
        case .regexFiltersFooter: return 137
        }
    }

    /// Rows added later whose stable id (kept for settings links) does not follow the row they are shown after.
    /// The list diff merges sorted lists, so `<` has to agree with the display order or rows that appear and
    /// disappear (the regex filter rows) get inserted next to stale copies and are drawn twice.
    private static let positionOverrides: [Int32: Double] = [
        // Only the display order changes. Existing links keep their stable ids.
        2701: -18.0,
        1996: -17.0,
        1998: -16.0, 1540: -15.0, 3: -14.0, 7: -13.0, 23: -12.0, 2100: -11.0,
        1997: -10.0, 2: -9.0, 1: -8.0, 1995: -7.0,
        1999: -6.0, 2702: -5.5, 4: -5.0, 0: -4.0, 8: -3.0, 5: -2.0,
        2109: 137.0,   // The Network page's connection card opens the page.
        2103: 144.3,
        2104: 144.5,
        // 146 now belongs to Network; its original stable order is appropriate there.
        147: 133.3,     // Show 18+ Content, after Hide Blocked Messages
        148: 133.6,
        2432: 133.7,    // Bypass Content Restrictions, after Show 18+ Content
        2433: 133.8,
        2340: 109.0,    // Deleted Messages opens Message Saving.
        2341: 111.2,    // Save My Deleted Messages and Save Messages from Notifications follow Save Deleted Messages.
        2342: 111.4,
        2343: 111.6,
        2344: 111.8,
    ]
    
    private var sortPosition: Double {
        if let index = Self.interfaceGroups.flatMap({ $0 }).firstIndex(of: self.stableId) {
            return Double(1000 + index)
        }
        return Self.positionOverrides[self.stableId] ?? Double(self.stableId)
    }
    
    static func <(lhs: ForkExtrasEntry, rhs: ForkExtrasEntry) -> Bool {
        return lhs.sortPosition < rhs.sortPosition
    }

    /// The row's title for Settings search, or nil for headers, footers and rows search should not offer.
    func searchTitle() -> String? {
        switch self {
        case let .musicPolicy(_, title, _), let .appearanceToggle(_, title, _, _), let .settingToggle(_, _, title, _, _), let .intChoice(_, title, _):
            return title
        case .importantShelf:
            return ForkPresentationLanguage.prefersRussianStrings ? "Показывать «Важное»" : "Show Important"
        case .profileV2:
            return "Profile v2"
        case .profileCover:
            return ForkPresentationLanguage.prefersRussianStrings ? "Большая обложка" : "Large Profile Cover"
        case .callsTab:
            return ForkPresentationLanguage.prefersRussianStrings ? "Вкладка «Звонки»" : "Calls Tab"
        case .ghostModeMaster: return ForkExtrasLocalizedString.ghostModeMaster
        case .ghostReadOnInteract: return ForkExtrasLocalizedString.ghostReadOnInteract
        case .ghostScheduleMessages: return ForkExtrasLocalizedString.ghostScheduleMessages
        case .accentSaturation: return ForkExtrasLocalizedString.accentSaturation
        case .translationBackend: return ForkExtrasLocalizedString.translationBackend
        case .transcriptionBackend: return ForkExtrasLocalizedString.transcriptionBackend
        case .scrollToNextChat: return ForkExtrasLocalizedString.scrollToNextChat
        case .deletedMessageMark: return ForkExtrasLocalizedString.deletedMessageMark
        case .editedMessageMark: return ForkExtrasLocalizedString.editedMessageMark
        case .exportMessageSavingDatabase: return ForkExtrasLocalizedString.exportMessageSaving
        case .importMessageSavingDatabase: return ForkExtrasLocalizedString.importMessageSaving
        case .stickerSize: return ForkExtrasLocalizedString.stickerSize
        case .outgoingPhotoQuality: return ForkExtrasLocalizedString.outgoingPhotoQuality
        case .visualPhoneNumber: return ForkPresentationLanguage.prefersRussianStrings ? "Показываемый номер" : "Displayed number"
        default:
            return nil
        }
    }


    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! ForkExtrasControllerArguments
        switch self {
        case let .destination(_, title, destination):
            let icon: UIImage?
            let detail: String?
            switch destination {
            // Icons only on the hub (Protection, Account Order), as iOS Settings draws them on its top level; rows that
            // lead on from inside a page (Proxy, Connection check, the Messages and Media sub-pages) have none.
            case .security: icon = renderSettingsSymbolIcon(systemName: "checkmark.shield.fill", color: .systemGreen); detail = nil
            case .accountOrder: icon = renderSettingsSymbolIcon(systemName: "person.2.fill", color: .systemIndigo); detail = nil
            case .focusQueue: icon = renderSettingsSymbolIcon(systemName: "tray.fill", color: .systemBlue); detail = nil
            case .proxy, .connectionCheck, .barkNotifications, .messageSending, .messageActions, .voiceAndRound, .messagesMore, .profileMore, .tabSearch, .messageMenu: icon = nil; detail = nil
            case .about: icon = renderSettingsSymbolIcon(systemName: "info.circle.fill", color: .systemGray); detail = nil
            case .deletedMessages, .callRecordings: icon = nil; detail = nil
            }
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: icon, title: title, label: "", additionalDetailLabel: detail, sectionId: self.section, style: .blocks, action: {
                arguments.openDestination(destination)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case .audioHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: ForkPresentationLanguage.prefersRussianStrings ? "ЗВУК И ЗАПИСЬ" : "AUDIO AND RECORDING", sectionId: self.section)
        case let .musicPolicy(id, title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateMusicPolicy(id, value)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .designFooter(_, text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .designHeader(_, title):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: title.uppercased(), sectionId: self.section)
        case let .brandTheme(dark):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: dark ? "BananaGram Graphite" : "BananaGram Cream", label: ForkPresentationLanguage.prefersRussianStrings ? "Предпросмотр" : "Preview", sectionId: self.section, style: .blocks, action: { arguments.openBrandTheme(dark) }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .profileV2(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: ForkPresentationLanguage.prefersRussianStrings ? "Новый профиль" : "Profile v2", value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                GhostSettings.profileV2 = value
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .profileCover(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: ForkPresentationLanguage.prefersRussianStrings ? "Большая обложка" : "Large Profile Cover", value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                GhostSettings.profileCover = value
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .tabPreview(_, layout, fontSize):
            return BananaTabBarPreviewItem(context: arguments.context, theme: presentationData.theme, strings: presentationData.strings, sectionId: self.section, layout: layout, fontSize: fontSize)
        case let .callsTab(value):
            // The fork's own label next to "Contacts Tab": the language pack's Calls_TabTitle is the bare tab name.
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: ForkPresentationLanguage.prefersRussianStrings ? "Вкладка «Звонки»" : "Calls Tab", value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateCallsTab, tag: BananaSettingsItemTag(id: self.stableId))
        case let .settingFooter(_, _, text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .settingToggle(_, _, title, value, keyPath):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateAppearance(keyPath, value)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .appearanceToggle(id, title, value, keyPath):
            let description: String?
            switch id {
            case 1518:
                description = ForkPresentationLanguage.prefersRussianStrings ? "Открывает поиск в текущем чате вместо поиска публичных постов." : "Searches the current chat instead of public posts."
            case 1520:
                description = ForkPresentationLanguage.prefersRussianStrings ? "Отправляет GIF беззвучным видео, если GIF запрещены, а видео разрешены." : "Sends GIFs as silent videos where GIFs are banned but videos are allowed."
            case 1533:
                description = ForkPresentationLanguage.prefersRussianStrings ? "Скрывает значки упоминаний. Их уведомления следуют настройкам чата и темы." : "Hides mention badges. Mention notifications follow chat and topic settings."
            default:
                description = nil
            }
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, text: description, value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateAppearance(keyPath, value)
            }, tag: BananaSettingsItemTag(id: self.stableId), rowWideToggle: id == 1827)
        case let .importantShelf(enabled):
            let ru = ForkPresentationLanguage.prefersRussianStrings
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: ru ? "Показывать «Важное»" : "Show Important", text: ru ? "Быстрый переход под поиском в списке чатов. Черновики и «Ответить позже» остаются." : "A shortcut below Search in the chat list. Drafts and Reply Later are unchanged.", value: enabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateImportantShelf, tag: BananaSettingsItemTag(id: self.stableId), rowWideToggle: true)
        case let .simpleMode(enabled):
            let ru = ForkPresentationLanguage.prefersRussianStrings
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: ru ? "Простой режим настроек" : "Simple Settings", text: ru ? "Оставляет основные разделы. Все настройки сохраняются; поиск и избранное работают как прежде." : "Shows everyday sections. All preferences are retained; search and favorites still work.", value: enabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateSimpleMode, rowWideToggle: true)
        case .hubAppearance:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesSettings.appearance, title: ForkPresentationLanguage.prefersRussianStrings ? "Оформление" : "Appearance", label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openCategory(.appearance)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case .hubNinja:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesSettings.savedMessages, title: ForkExtrasLocalizedString.hubNinja, label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openCategory(.ninja)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case .hubGhost:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesSettings.stories, title: ForkExtrasLocalizedString.hubGhost, label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openCategory(.ghost)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case .hubPrivacy:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesSettings.security, title: ForkExtrasLocalizedString.hubPrivacy, label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openCategory(.privacy)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case .hubChatList:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesSettings.chatFolders, title: ForkExtrasLocalizedString.hubChatList, label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openCategory(.chatList)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case .hubTabBar:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesSettings.topics, title: ForkExtrasLocalizedString.hubTabBar, label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openCategory(.tabBar)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case .hubMessages:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesSettings.messages, title: ForkExtrasLocalizedString.hubMessages, label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openCategory(.messages)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case .hubMedia:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesSettings.voices, title: ForkExtrasLocalizedString.hubMedia, label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openCategory(.media)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case .hubProfile:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesSettings.myProfile, title: ForkExtrasLocalizedString.hubProfile, label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openCategory(.profile)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case .hubCard:
            let russian = ForkPresentationLanguage.prefersRussianStrings
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: renderSettingsSymbolIcon(systemName: "sparkles", color: .systemYellow), title: russian ? "Дополнительные функции" : "Extra Features", titleFont: .bold, label: "", additionalDetailLabel: russian ? "Тонкая настройка клиента" : "Fine-tune the client", sectionId: self.section, style: .blocks, disclosureStyle: .none, action: nil, tag: BananaSettingsItemTag(id: self.stableId))
        case let .connectionStatus(title, detail, viaProxy):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: renderSettingsSymbolIcon(systemName: viaProxy ? "shield.fill" : "wifi", color: viaProxy ? .systemGreen : .systemBlue), title: title, titleFont: .bold, label: "", additionalDetailLabel: detail, sectionId: self.section, style: .blocks, action: {
                arguments.openDestination(.proxy)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case .hubSectionsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: ForkPresentationLanguage.prefersRussianStrings ? "КОНФИДЕНЦИАЛЬНОСТЬ" : "PRIVACY", sectionId: self.section)
        case .hubCommunicationHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: ForkPresentationLanguage.prefersRussianStrings ? "ОБЩЕНИЕ" : "COMMUNICATION", sectionId: self.section)
        case .hubLookHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: ForkPresentationLanguage.prefersRussianStrings ? "ИНТЕРФЕЙС" : "INTERFACE", sectionId: self.section)
        case .hubNetwork:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesSettings.proxy, title: ForkExtrasLocalizedString.hubNetwork, label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openCategory(.network)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .ghostModeMaster(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: ForkExtrasLocalizedString.ghostModeMaster, value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateGhostModeMaster(value)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .ghostReadOnInteract(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: ForkExtrasLocalizedString.ghostReadOnInteract, value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateGhostReadOnInteract(value)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .ghostScheduleMessages(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: ForkExtrasLocalizedString.ghostScheduleMessages, value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateGhostScheduleMessages(value)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .accentSaturation(percent):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: ForkExtrasLocalizedString.accentSaturation, label: "\(percent)%", sectionId: self.section, style: .blocks, action: {
                arguments.openAccentSaturation()
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .translationBackend(backend):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: ForkExtrasLocalizedString.translationBackend, label: forkTranslationBackendTitle(backend), sectionId: self.section, style: .blocks, action: {
                arguments.openTranslationBackend()
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .translationApiKey(_, title, value, service):
            // Typed in a secure field: the key is the user's own and should not show up in screenshots or recordings.
            // Kept in the Keychain, not with the other settings (`ForkTranslationAPIKeys`).
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: title, textColor: presentationData.theme.list.itemPrimaryTextColor), text: value, placeholder: ForkPresentationLanguage.prefersRussianStrings ? "Ключ API" : "API Key", type: .password, spacing: 10.0, clearType: .always, maxLength: 128, tag: BananaSettingsItemTag(id: self.stableId), sectionId: self.section, textUpdated: { value in
                ForkTranslationAPIKeys.setKey(value, for: service)
            }, action: {})
        case let .transcriptionBackend(backend):
            let label: String
            switch backend {
            case .default:
                label = ForkExtrasLocalizedString.backendDefault
            case .apple:
                label = ForkExtrasLocalizedString.backendApple
            }
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: ForkExtrasLocalizedString.transcriptionBackend, label: label, sectionId: self.section, style: .blocks, action: {
                arguments.openTranscriptionBackend()
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .scrollToNextChat(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: ForkExtrasLocalizedString.scrollToNextChat, value: !value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateScrollToNextChatDisabled(!value)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .deletedMessageMark(value):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: ForkExtrasLocalizedString.deletedMessageMark, textColor: presentationData.theme.list.itemPrimaryTextColor), text: value, placeholder: "🧹", type: .regular(capitalization: false, autocorrection: false), spacing: 10.0, clearType: .always, maxLength: 8, sectionId: self.section, textUpdated: { value in
                arguments.updateDeletedMessageMark(value)
            }, action: {})
        case let .editedMessageMark(value):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: ForkExtrasLocalizedString.editedMessageMark, textColor: presentationData.theme.list.itemPrimaryTextColor), text: value, placeholder: "", type: .regular(capitalization: false, autocorrection: false), spacing: 10.0, clearType: .always, maxLength: 8, sectionId: self.section, textUpdated: { value in
                arguments.updateEditedMessageMark(value)
            }, action: {})
        case .exportMessageSavingDatabase:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: ForkExtrasLocalizedString.exportMessageSaving, kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.exportMessageSavingDatabase()
            })
        case .importMessageSavingDatabase:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: ForkExtrasLocalizedString.importMessageSaving, kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.importMessageSavingDatabase()
            })
        case let .regexFiltersPatterns(value):
            return ItemListMultilineInputItem(presentationData: presentationData, systemStyle: .glass, text: value, placeholder: ForkExtrasLocalizedString.regexFiltersPatterns, maxLength: ItemListMultilineInputItemTextLimit(value: 4000, display: false), sectionId: self.section, style: .blocks, capitalization: false, autocorrection: false, textUpdated: { value in
                arguments.updateRegexFilterPatternsText(value)
            })
        case let .textReplacementRules(value):
            let russian = ForkPresentationLanguage.prefersRussianStrings
            return ItemListMultilineInputItem(presentationData: presentationData, systemStyle: .glass, text: value, placeholder: russian ? "Правила замены текста" : "Text replacement rules", maxLength: ItemListMultilineInputItemTextLimit(value: 4000, display: false), sectionId: self.section, style: .blocks, capitalization: false, autocorrection: false, textUpdated: { value in
                arguments.updateTextReplacementRulesText(value)
            })
        case let .regexFiltersFooter(unusable):
            var text = ForkExtrasLocalizedString.regexFiltersFooter
            if unusable > 0 {
                text += "\n\n" + (ForkPresentationLanguage.prefersRussianStrings ? "Не работают шаблонов: \(unusable) (неверное выражение, длиннее 512 символов, сверх лимита 64 или слишком медленное — такое отключается до перезапуска)." : "Patterns that will not work: \(unusable) (invalid expression, longer than 512 characters, past the limit of 64, or too slow, which is turned off until restart).")
            }
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .intChoice(id, title, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: label, sectionId: self.section, style: .blocks, action: {
                arguments.openIntChoice(id)
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .stickerSize(percent):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: ForkExtrasLocalizedString.stickerSize, label: "\(percent)%", sectionId: self.section, style: .blocks, action: {
                arguments.openStickerSize()
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .outgoingPhotoQuality(value):
            // The row shows the short name; the choices, which open from it, keep their pixel sizes.
            let russian = ForkPresentationLanguage.prefersRussianStrings
            let label: String
            switch value {
            case 2:
                label = russian ? "Максимум" : "Maximum"
            case 1:
                label = russian ? "Лучше" : "Better"
            default:
                label = russian ? "Обычное" : "Default"
            }
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: ForkExtrasLocalizedString.outgoingPhotoQuality, label: label, sectionId: self.section, style: .blocks, action: {
                arguments.openOutgoingPhotoQuality()
            }, tag: BananaSettingsItemTag(id: self.stableId))
        case let .visualPhoneNumber(value):
            let accountManager = arguments.context.sharedContext.accountManager
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: ForkPresentationLanguage.prefersRussianStrings ? "Номер" : "Number", textColor: presentationData.theme.list.itemPrimaryTextColor), text: value, placeholder: "+888 0156 2794", type: .regular(capitalization: false, autocorrection: false), spacing: 10.0, clearType: .always, maxLength: 24, tag: BananaSettingsItemTag(id: self.stableId), sectionId: self.section, textUpdated: { value in
                let _ = updateForkExtrasSettingsInteractively(accountManager: accountManager) { current in
                    var updated = current
                    updated.visualPhoneNumber = value
                    return updated
                }.start()
            }, action: {})
        }
    }
}

private func forkTranslationBackendTitle(_ backend: ForkTranslationBackend) -> String {
    switch backend {
    case .default:
        return ForkExtrasLocalizedString.backendDefault
    case .system:
        return ForkExtrasLocalizedString.backendSystem
    case .google:
        return "Google"
    case .deepl:
        return "DeepL"
    case .yandex:
        return ForkPresentationLanguage.prefersRussianStrings ? "Яндекс" : "Yandex"
    }
}

/// Donutgram's sticker shapes: stock, rounded (12 pt) and more rounded (22 pt).
private func forkVisualLabelOptions(russian: Bool) -> [(String, Int32)] {
    return [(russian ? "Без метки" : "None", 0), ("SCAM", 1), ("FAKE", 2), ("SUPPORT", 3), ("BOT", 4)]
}

private func forkLocalVerificationOptions(russian: Bool) -> [(String, Int32)] {
    return BananaLocalVerificationBadge.allCases.map { badge in
        (badge == .none ? (russian ? "Выключено" : "Off") : badge.title, badge.rawValue)
    }
}

private func forkStickerShapeOptions(russian: Bool) -> [(String, Int32)] {
    return [
        (russian ? "Обычная" : "Default", 0),
        (russian ? "Скруглённая" : "Rounded", 1),
        (russian ? "Сильно скруглённая" : "More rounded", 2),
    ]
}

/// Donutgram's double-tap seek steps; 0 turns double-tap seeking off.
private func forkVoiceChangerPresetOptions(russian: Bool) -> [(String, Int32)] {
    return [
        (russian ? "Анонимный" : "Anonymous", 0),
        (russian ? "Женский" : "Female", 1),
        (russian ? "Мужской" : "Male", 2),
        (russian ? "Детский" : "Child", 3),
        (russian ? "Робот" : "Robot", 4),
        (russian ? "Доктор Ливси" : "Doctor Livesey", 6),
        (russian ? "Свой" : "Custom", 5),
    ]
}

private func forkVoiceChangerPitchOptions(russian: Bool) -> [(String, Int32)] {
    return [Int32(-12), -9, -7, -5, -3, -2, -1, 0, 1, 2, 3, 5, 7, 9, 12].map { value -> (String, Int32) in
        if value == 0 {
            return (russian ? "Без изменений" : "Unchanged", value)
        }
        let sign = value > 0 ? "+" : "−"
        return ("\(sign)\(abs(value)) " + (russian ? "пт." : "st"), value)
    }
}

private func forkEqualizerGainOptions(russian: Bool) -> [(String, Int32)] {
    return [Int32(-12), -9, -6, -4, -2, 0, 2, 4, 6, 9, 12].map { value -> (String, Int32) in
        if value == 0 {
            return ("0 " + (russian ? "дБ" : "dB"), value)
        }
        return ((value > 0 ? "+" : "−") + "\(abs(value)) " + (russian ? "дБ" : "dB"), value)
    }
}

private func forkVoiceChangerAmountOptions(russian: Bool) -> [(String, Int32)] {
    return [Int32(0), 10, 25, 40, 60, 80].map { value -> (String, Int32) in
        return (value == 0 ? (russian ? "Выключено" : "Off") : "\(value)%", value)
    }
}

private func forkDoubleTapSeekOptions(russian: Bool) -> [(String, Int32)] {
    return [Int32(0), 5, 10, 15, 30].map { seconds -> (String, Int32) in
        if seconds == 0 {
            return (russian ? "Выключено" : "Off", seconds)
        }
        return (russian ? "\(seconds) с" : "\(seconds) s", seconds)
    }
}

/// What a double tap on a message does (Regram). The values are `ForkExtrasSettings.doubleTapAction`.
private func forkDoubleTapActionOptions(russian: Bool) -> [(String, Int32)] {
    return [
        (russian ? "По умолчанию" : "Default", 0),
        (russian ? "Поставить реакцию" : "React", 1),
        (russian ? "Ответить" : "Reply", 2),
        (russian ? "Повторить" : "Repeat", 3),
        (russian ? "Перевести" : "Translate", 4),
        (russian ? "Изменить" : "Edit", 6),
    ]
}

/// Regram's default send formatting: the style added to the plain parts of an outgoing text message.
private func forkSendFormattingOptions(russian: Bool) -> [(String, Int32)] {
    return [
        (russian ? "Выключено" : "Off", 0),
        (russian ? "Жирный" : "Bold", 1),
        (russian ? "Курсив" : "Italic", 2),
        (russian ? "Подчёркнутый" : "Underline", 3),
        (russian ? "Зачёркнутый" : "Strikethrough", 4),
        (russian ? "Скрытый" : "Spoiler", 5),
    ]
}

/// Regram's default video quality: the version a gallery video starts in when several are offered.
private func forkVideoQualityOptions(russian: Bool) -> [(String, Int32)] {
    return [
        (russian ? "Авто" : "Auto", 0),
        (russian ? "Наилучшее из доступных" : "Highest available", 1),
        (russian ? "Наименьшее из доступных" : "Lowest available", 2),
    ]
}

private func forkIntChoiceLabel(_ options: [(String, Int32)], _ value: Int32) -> String {
    return options.first(where: { $0.1 == value })?.0 ?? ""
}

private func forkExtrasControllerEntries(settings: ForkExtrasSettings, autoFetchPublicMtProxy: Bool, showCallsTab: Bool, mediaInputSettings: MediaInputSettings, focus: ForkExtrasControllerFocus, contentSize: CGFloat = 17.0, accountPeerId: Int64? = nil, accountRecordId: Int64? = nil, connectionSummary: (viaProxy: Bool, detail: String)? = nil, simpleMode: Bool = false, importantShelf: Bool = false, isPad: Bool = UIDevice.current.userInterfaceIdiom == .pad) -> [ForkExtrasEntry] {
    let category = focus.resolvedCategory
    if category == .top {
        // Keep existing item identifiers so search results and shared links still work.
        let hubEntries: [ForkExtrasEntry] = [
            .simpleMode(simpleMode),
            .hubLookHeader,
            .hubAppearance,
            .hubChatList,
            .hubTabBar,
            .hubProfile,
            .destination(2100, ForkPresentationLanguage.prefersRussianStrings ? "Порядок аккаунтов" : "Account Order", .accountOrder),
            .hubSectionsHeader,
            .hubPrivacy,
            .hubGhost,
            .destination(1995, BananaSecurityStrings.title, .security),
            .hubCommunicationHeader,
            .destination(2702, ForkPresentationLanguage.prefersRussianStrings ? "Фокус" : "Focus Queue", .focusQueue),
            .hubMessages,
            .hubNinja,
            .hubMedia,
            .hubNetwork,
            .destination(2380, ForkPresentationLanguage.prefersRussianStrings ? "О BananaGram" : "About BananaGram", .about),
        ]
        return hubEntries.filter { BananaSimpleMode.includesHubItem($0.stableId, enabled: simpleMode) }
    }

    let russian = ForkPresentationLanguage.prefersRussianStrings
    var entries: [ForkExtrasEntry] = []
    switch category {
    case .ghost:
        entries = [
            .ghostModeMaster(settings.isFullGhostMode),
            .settingToggle(10, .ghost, ForkExtrasLocalizedString.ghostDontReadMessages, settings.ghostDontReadMessages, \.ghostDontReadMessages),
            .settingToggle(11, .ghost, ForkExtrasLocalizedString.ghostDontReadStories, settings.ghostDontReadStories, \.ghostDontReadStories),
            .settingToggle(12, .ghost, ForkExtrasLocalizedString.ghostDontSendOnline, settings.ghostDontSendOnline, \.ghostDontSendOnline),
            .settingToggle(13, .ghost, ForkExtrasLocalizedString.ghostDontSendTyping, settings.ghostDontSendTyping, \.ghostDontSendTyping),
            .appearanceToggle(1560, russian ? "Скрывать «печатает…»" : "Hide “typing…”", settings.hideTypingText, \.hideTypingText),
            .appearanceToggle(1561, russian ? "Скрывать «записывает…»" : "Hide “Recording…”", settings.hideTypingVoice, \.hideTypingVoice),
            .appearanceToggle(1562, russian ? "Скрывать «отправляет…»" : "Hide “Sending…”", settings.hideTypingFiles, \.hideTypingFiles),
            .settingToggle(14, .ghost, ForkExtrasLocalizedString.ghostGoOfflineAutomatically, settings.ghostGoOfflineAutomatically, \.ghostGoOfflineAutomatically),
            .settingFooter(15, .ghost, ForkExtrasLocalizedString.ghostGoOfflineAutomaticallyFooter),
            .ghostReadOnInteract(settings.ghostReadOnInteract),
            .settingFooter(17, .ghost, ForkExtrasLocalizedString.ghostReadOnInteractFooter),
            .settingToggle(18, .ghost, ForkExtrasLocalizedString.ghostAlertBeforeOpeningStory, settings.ghostAlertBeforeOpeningStory, \.ghostAlertBeforeOpeningStory),
            .ghostScheduleMessages(settings.ghostScheduleMessages),
            .settingFooter(21, .ghost, ForkExtrasLocalizedString.ghostScheduleMessagesFooter),
            .settingFooter(22, .ghost, ForkExtrasLocalizedString.ghostModeFooter),
            .appearanceToggle(1770, russian ? "Отправлять без звука" : "Send Without Sound", settings.ghostSendWithoutSound, \.ghostSendWithoutSound),
            .appearanceToggle(1771, russian ? "Предлагать «Не отмечать истории просмотренными»" : "Suggest Don't Read Stories", settings.ghostSuggestForStories, \.ghostSuggestForStories),
            .designFooter(1772, russian ? "«Без звука» работает только в полном режиме призрака. Перед историей приложение спросит, скрыть ли ваш просмотр." : "Send without sound works only in full Ghost Mode. Before a story opens, you're asked whether to hide your view."),
        ]
    case .privacy:
        entries = [
            .appearanceToggle(2032, russian ? "Скрыть номер в заголовке чата" : "Hide Phone Number in Chat Title", settings.hidePhoneNumberInChatTitle, \.hidePhoneNumberInChatTitle),
            .settingToggle(28, .lock, ForkExtrasLocalizedString.streamerMode, settings.streamerMode, \.streamerMode),
            .settingFooter(29, .lock, ForkExtrasLocalizedString.streamerModeFooter),
            .settingToggle(30, .lock, ForkExtrasLocalizedString.instantPasscode, settings.instantPasscodeLock, \.instantPasscodeLock),
            .settingFooter(31, .lock, ForkExtrasLocalizedString.instantPasscodeFooter),
            .appearanceToggle(2360, russian ? "API ID в «Устройствах»" : "API ID in Devices", settings.showSessionApiId, \.showSessionApiId),
            .designFooter(2361, russian ? "В «Устройствах» у каждого сеанса виден API ID приложения. Приложения, которые Telegram не считает официальными, помечены." : "In Devices, each session shows its app's API ID. Apps that Telegram doesn't consider official are marked."),
            .designHeader(2045, russian ? "Уведомления" : "Notifications"),
            .settingToggle(32, .notifications, ForkExtrasLocalizedString.hideMentions, settings.hideMentionNotifications, \.hideMentionNotifications),
            .settingToggle(34, .notifications, ForkExtrasLocalizedString.hidePinned, settings.hidePinnedNotifications, \.hidePinnedNotifications),
            .designHeader(2046, russian ? "Секретные чаты и исчезающие медиа" : "Secret chats and disappearing media"),
            .settingToggle(38, .smallThings, ForkExtrasLocalizedString.allowSecretScreenshots, settings.allowSecretScreenshots, \.allowSecretScreenshots),
            .settingFooter(39, .smallThings, ForkExtrasLocalizedString.allowSecretScreenshotsFooter),
            .appearanceToggle(1775, russian ? "Скриншоты в защищённых чатах" : "Screenshots in Protected Chats", settings.allowProtectedScreenshots, \.allowProtectedScreenshots),
            .appearanceToggle(2430, russian ? "Не сжигать исчезающие медиа" : "Keep Self-Destructing Media", settings.keepSelfDestructingMedia, \.keepSelfDestructingMedia),
            .designFooter(2431, russian ? "Одноразовые и короткие по таймеру медиа открываются без размытия и не исчезают, а отправитель об этом не узнаёт. Сообщить: удерживайте медиа → «Отметить открытым»." : "View-once and short-timer media open without the blur and stay, and the sender isn’t told. To tell them, press and hold the media and choose Mark as Opened."),
            .settingToggle(40, .smallThings, ForkExtrasLocalizedString.expireTtlButton, settings.expireTtlButton, \.expireTtlButton),
            .settingFooter(41, .smallThings, ForkExtrasLocalizedString.expireTtlButtonFooter),
            .settingToggle(42, .smallThings, ForkExtrasLocalizedString.keepBannedChats, settings.keepBannedChats, \.keepBannedChats),
            .settingFooter(43, .smallThings, ForkExtrasLocalizedString.keepBannedChatsFooter),
        ]
    case .chatList:
        entries = [
            .designHeader(1602, russian ? "Список чатов" : "Chat list"),
            .settingToggle(50, .uiDensity, ForkExtrasLocalizedString.compactChatList, settings.compactChatList, \.compactChatList),
            .settingToggle(51, .uiDensity, ForkExtrasLocalizedString.compactMessagePreview, settings.compactMessagePreview, \.compactMessagePreview),
            .settingFooter(53, .uiDensity, ForkExtrasLocalizedString.uiDensityFooter),
            .designHeader(1601, russian ? "Папки" : "Folders"),
            .settingToggle(52, .uiDensity, ForkExtrasLocalizedString.compactFolderNames, settings.compactFolderNames, \.compactFolderNames),
            .appearanceToggle(1499, ForkExtrasLocalizedString.string(forKey: "ForkExtras.BottomFolders"), settings.bottomChatFoldersEnabled, \.bottomChatFoldersEnabled),
            .appearanceToggle(1546, russian ? "Скрыть «Соединение…» в заголовке" : "Hide Connecting… in the Title", settings.chatListHidesConnectionStatus, \.chatListHidesConnectionStatus),
            .appearanceToggle(1547, russian ? "Скрыть эмодзи-статус в заголовке" : "Hide Emoji Status in the Title", settings.chatListHidesEmojiStatus, \.chatListHidesEmojiStatus),
            .appearanceToggle(1548, russian ? "Заголовок по центру" : "Centered Title", settings.chatListCentersTitle, \.chatListCentersTitle),
            .appearanceToggle(1549, russian ? "Скрыть поиск в списке чатов" : "Hide Search in the Chat List", settings.chatListHidesSearch, \.chatListHidesSearch),
            .importantShelf(importantShelf),
            .settingToggle(59, .folders, ForkExtrasLocalizedString.hideAllChats, settings.hideAllChats, \.hideAllChats),
            .settingFooter(60, .folders, ForkExtrasLocalizedString.hideAllChatsFooter),
            .settingToggle(61, .folders, ForkExtrasLocalizedString.rememberLastFolder, settings.rememberLastFolder, \.rememberLastFolder),
            .settingFooter(62, .folders, ForkExtrasLocalizedString.rememberLastFolderFooter),
            .appearanceToggle(1512, russian ? "Скрыть подсказки о днях рождения" : "Hide Birthday Banners", settings.hideBirthdayNotifications, \.hideBirthdayNotifications),
            .appearanceToggle(1773, russian ? "Скрыть истории" : "Hide Stories", settings.hideStories, \.hideStories),
            .appearanceToggle(1774, russian ? "Скрыть архив" : "Hide Archive", settings.hideArchive, \.hideArchive),
            .appearanceToggle(1790, russian ? "Отключить камеру по свайпу" : "No Story Camera on Swipe", settings.disableStoryCameraSwipe, \.disableStoryCameraSwipe),
            .appearanceToggle(1930, russian ? "Отключить создание историй" : "Disable Story Creation", settings.disableStoryCreation, \.disableStoryCreation),
            .appearanceToggle(2038, russian ? "Скрывать черновик пустого ответа" : "Hide Empty Reply Drafts", settings.hideEmptyReplyDrafts, \.hideEmptyReplyDrafts),
            .designFooter(2039, russian ? "Если выбран ответ, но текст не введён, в списке чатов видно последнее сообщение вместо «Черновик». Выбранный ответ сохраняется." : "When a reply is chosen without any text, the chat list shows the last message instead of Draft. The reply stays chosen."),
            .appearanceToggle(1961, russian ? "Без счётчиков на папках" : "No Unread Counts on Folders", settings.hideFolderUnreadCount, \.hideFolderUnreadCount),
            .appearanceToggle(1963, russian ? "Скрыть «печатает…» в личных чатах" : "Hide Typing Status in Private Chats", settings.hidePrivateChatActivities, \.hidePrivateChatActivities),
            .appearanceToggle(2420, russian ? "Закреплять сверх лимита" : "Pin Beyond the Limit", settings.pinBeyondLimit, \.pinBeyondLimit),
            .designFooter(2421, russian ? "Когда лимит закреплённых чатов исчерпан, чат закрепляется только на этом устройстве — под остальными закреплёнными во «Всех чатах»." : "Once Telegram's pinned chat limit is reached, a chat is pinned on this device only, below the other pinned chats in All Chats."),
        ]
    case .tabBar, .tabSearch:
        let layout = BananaTabBarLayout(hidden: ForkExtrasHotFlags.hidesTabBar(settings.hideTabBar, isPad: isPad), contacts: settings.showContactsTab, calls: showCallsTab, wide: settings.wideTabBar, integratedSearch: settings.integratedTabSearch, searchOnLeft: settings.tabSearchOnLeft)
        if category == .tabSearch {
            entries = [
                .tabPreview(1598, layout, contentSize),
                .appearanceToggle(1505, ForkExtrasLocalizedString.string(forKey: "ForkExtras.integratedTabSearch"), settings.integratedTabSearch, \.integratedTabSearch),
                .appearanceToggle(1506, ForkExtrasLocalizedString.string(forKey: "ForkExtras.tabSearchOnLeft"), settings.tabSearchOnLeft, \.tabSearchOnLeft),
            ]
        } else {
            entries = [.tabPreview(1507, layout, contentSize)]
            if !isPad {
                entries.append(.settingToggle(63, .folders, ForkExtrasLocalizedString.hideTabBar, settings.hideTabBar, \.hideTabBar))
                entries.append(.settingFooter(64, .folders, ForkExtrasLocalizedString.hideTabBarFooter))
            }
            entries.append(contentsOf: [
                .appearanceToggle(1502, ForkExtrasLocalizedString.string(forKey: "ForkExtras.ContactsTab"), settings.showContactsTab, \.showContactsTab),
                .callsTab(showCallsTab),
                .appearanceToggle(1504, ForkExtrasLocalizedString.string(forKey: "ForkExtras.wideTabBar"), settings.wideTabBar, \.wideTabBar),
                .destination(1599, ForkExtrasControllerFocus.tabSearch.title, .tabSearch)
            ])
        }
    case .appearance:
        entries = [
            .appearanceToggle(1716, russian ? "Только моя тема приложения" : "Use My App Theme Only", settings.disableCustomBackgrounds, \.disableCustomBackgrounds),
            .designFooter(2719, russian ? "Темы и обои собеседников не меняют ваш чат. Отключите, только если хотите использовать общие темы и обои." : "Conversation themes and wallpapers do not change your chat. Turn off only if you want to use shared themes and wallpapers."),
            .designHeader(1618, russian ? "Бананчик наверху" : "Banana island"),
            .appearanceToggle(1531, russian ? "Показывать бананчик" : "Show Banana Island", settings.bananaIslandEnabled, \.bananaIslandEnabled),
            .appearanceToggle(1532, russian ? "Подпись BananaGram" : "BananaGram Label", settings.bananaIslandShowsName, \.bananaIslandShowsName),
            .appearanceToggle(1553, russian ? "Остров как у иконки" : "Island Matches the App Icon", settings.bananaIslandFollowsIcon, \.bananaIslandFollowsIcon),
            .appearanceToggle(1597, russian ? "Тактильный отклик интерфейса" : "Interaction Haptics", settings.interactionHaptics, \.interactionHaptics),
            .designFooter(1619, russian ? "Значок над экраном приложения на устройствах с Dynamic Island. Цвета соответствуют теме." : "An app badge on devices with Dynamic Island. Colors follow your theme."),
        ]
    case .messages:
        entries = [
            .destination(2200, russian ? "Ввод и отправка" : "Input and Sending", .messageSending),
            .destination(2201, russian ? "Действия с сообщениями" : "Message Actions", .messageActions),
            .designHeader(1605, russian ? "Отображение" : "Display"),
            .settingToggle(65, .appearance, ForkExtrasLocalizedString.showMessageSeconds, settings.showMessageSeconds, \.showMessageSeconds),
            .settingToggle(67, .appearance, ForkExtrasLocalizedString.wideChannelPosts, settings.wideChannelPosts, \.wideChannelPosts),
            .settingFooter(68, .appearance, ForkExtrasLocalizedString.wideChannelPostsFooter),
            .stickerSize(settings.stickerSizePercent),
            .appearanceToggle(1508, russian ? "Счётчик пересылок в каналах" : "Channel Forward Count", settings.showChannelForwardCount, \.showChannelForwardCount),
            .appearanceToggle(1557, russian ? "Цитировать удалённое в ответе" : "Quote Deleted Messages in Replies", settings.quoteRepliesToDeleted, \.quoteRepliesToDeleted),
            .appearanceToggle(1558, russian ? "Точные счётчики (без «1,2K»)" : "Exact Counts (No “1.2K”)", settings.exactCounts, \.exactCounts),
            .appearanceToggle(1509, russian ? "Скрыть платные реакции" : "Hide Paid Reactions", settings.hidePaidReactions, \.hidePaidReactions),
            .appearanceToggle(1735, russian ? "Скрыть кнопку подарка" : "Hide the Gift Button", settings.hideGiftButton, \.hideGiftButton),
            .settingToggle(54, .privacy, ForkExtrasLocalizedString.hideReactionsBar, settings.hideReactionsBar, \.hideReactionsBar),
            .appearanceToggle(1521, russian ? "Недавние эмодзи в реакциях" : "Recent Emoji in Reactions", settings.useRecentEmojiInReactions, \.useRecentEmojiInReactions),
            .appearanceToggle(1550, russian ? "Итоги опроса до голосования" : "Poll Results Before Voting", settings.pollResultsBeforeVoting, \.pollResultsBeforeVoting),
            .appearanceToggle(1703, russian ? "Скрыть премиум-эмодзи в ответах" : "Hide Premium Emoji in Replies", settings.hidePremiumReplyEmoji, \.hidePremiumReplyEmoji),
            .appearanceToggle(1519, russian ? "Дата оригинала у пересланных" : "Original Date on Forwards", settings.showOriginalForwardDate, \.showOriginalForwardDate),
            .designHeader(1720, russian ? "Вид чата" : "Chat look"),
            .appearanceToggle(1711, russian ? "Ответы без цвета имени" : "Replies Without Name Colors", settings.disableColoredReplies, \.disableColoredReplies),
            .appearanceToggle(1713, russian ? "Аватарки в упоминаниях" : "Avatars in Mentions", settings.mentionAvatars, \.mentionAvatars),
            .appearanceToggle(1719, russian ? "Скрыть кнопку «Поделиться»" : "Hide the Share Button", settings.hideShareButton, \.hideShareButton),
            .appearanceToggle(1717, russian ? "Канал: кнопка «Обсудить»" : "Channel: Discuss Button", settings.channelBottomDiscuss, \.channelBottomDiscuss),
            .appearanceToggle(1718, russian ? "Канал: скрыть нижнюю кнопку" : "Channel: Hide Bottom Button", settings.hideChannelBottomButton, \.hideChannelBottomButton),
            .appearanceToggle(1791, russian ? "«В начало чата» в меню аватарки" : "Jump to Start in the Avatar Menu", settings.jumpToStartInChatMenu, \.jumpToStartInChatMenu),
            .scrollToNextChat(settings.scrollToNextChatDisabled),
            .settingFooter(89, .navigation, ForkExtrasLocalizedString.scrollToNextChatFooter),
            .appearanceToggle(2036, russian ? "Показывать скрытых админов" : "Show Hidden Admin Badges", settings.showHiddenAdminBadges, \.showHiddenAdminBadges),
            .designFooter(2037, russian ? "Админ или владелец с невидимым титулом (пробелы или пустые символы) получает обычную метку «админ» или «владелец»." : "An admin or owner whose title is invisible (spaces or blank characters) gets the standard admin or owner badge."),
            .translationBackend(settings.translationBackend),
            .appearanceToggle(2302, russian ? "Резервный переводчик" : "Automatic Fallback", settings.translationFallback, \.translationFallback),
            .transcriptionBackend(settings.transcriptionBackend),
            .settingFooter(87, .translation, settings.translationBackend.isThirdParty || settings.translationFallback ? (russian ? "Текст для перевода уходит в Google, DeepL или Яндекс, когда переводят они. Если переводчик не сработал, резервный пробует следующий." : "Text you translate goes to Google, DeepL or Yandex when they translate it. If a translator fails, Automatic Fallback tries the next one.") : ForkExtrasLocalizedString.translationFooter),
            .destination(2043, russian ? "Ещё о сообщениях" : "More Message Settings", .messagesMore),
        ]
        // A key row shows while its service can be used: chosen above, or next in line with Automatic Fallback.
        if settings.translationBackend == .deepl || settings.translationFallback {
            entries.append(.translationApiKey(2300, "DeepL", ForkTranslationAPIKeys.key(.deepl), .deepl))
        }
        if settings.translationBackend == .yandex || settings.translationFallback {
            entries.append(.translationApiKey(2301, russian ? "Яндекс" : "Yandex", ForkTranslationAPIKeys.key(.yandex), .yandex))
        }
    case .messagesMore:
        entries = [
            .appearanceToggle(1533, russian ? "Убрать пинги" : "Remove Mention Pings", settings.removePings, \.removePings),
            .appearanceToggle(1542, russian ? "Скрыть время у стикеров" : "Hide Time on Stickers", settings.hideStickerStatus, \.hideStickerStatus),
            .appearanceToggle(1700, russian ? "Ответ на стикер: скрыть цвета" : "Sticker Replies: Hide Colors", settings.hideStickerReplyColors, \.hideStickerReplyColors),
            .appearanceToggle(1701, russian ? "Ответ на стикер: скрыть эмодзи" : "Sticker Replies: Hide Emoji", settings.hideStickerReplyEmoji, \.hideStickerReplyEmoji),
            .appearanceToggle(1702, russian ? "Ответ на стикер: скрыть фон" : "Sticker Replies: Hide Background", settings.hideStickerReplyBackground, \.hideStickerReplyBackground),
            .appearanceToggle(1825, russian ? "Выбор папки после вступления" : "Choose a Folder After Joining", settings.chooseFolderAfterJoin, \.chooseFolderAfterJoin),
            .appearanceToggle(1826, russian ? "Недавние чаты по «Назад»" : "Recent Chats on Back", settings.recentChatsMenu, \.recentChatsMenu),
            .appearanceToggle(1827, russian ? "Закладки сообщений с тегами" : "Message Bookmarks with Tags", settings.messageBookmarks, \.messageBookmarks),
            .appearanceToggle(1828, russian ? "Локальное имя группы или канала" : "Local Group or Channel Name", settings.localGroupAlias, \.localGroupAlias),
            .designHeader(1721, russian ? "Стикеры" : "Stickers"),
            .appearanceToggle(1712, russian ? "Скрыть галочки у стикеров" : "Hide Checks on Stickers", settings.hideStickerChecks, \.hideStickerChecks),
            .appearanceToggle(1931, russian ? "Канал: скрыть реакции под постами" : "Channel: Hide Reactions Under Posts", settings.hideChannelPostReactions, \.hideChannelPostReactions),
            .appearanceToggle(1940, russian ? "Отключить служебные сообщения" : "Hide Service Messages", settings.hideServiceMessages, \.hideServiceMessages),
            .appearanceToggle(1941, russian ? "Подтверждать реакции без вступления" : "Confirm Reactions Before Joining", settings.confirmReactionsInUnjoinedChats, \.confirmReactionsInUnjoinedChats),
            .appearanceToggle(1942, russian ? "Подтверждать ссылки Telegram" : "Confirm Telegram Links", settings.confirmTelegramLinks, \.confirmTelegramLinks),
            .appearanceToggle(1944, russian ? "Подтверждать ссылки «поделиться»" : "Confirm Share Links", settings.confirmShareLinks, \.confirmShareLinks),
            .appearanceToggle(1943, russian ? "Подтверждать вход из предпросмотра" : "Confirm Entering a Chat Preview", settings.confirmChatPreviewEntry, \.confirmChatPreviewEntry),
            .appearanceToggle(1518, russian ? "Хэштег ищет в этом чате" : "Hashtags Search This Chat", settings.hashtagsPreferCurrentChat, \.hashtagsPreferCurrentChat),
            .appearanceToggle(1960, russian ? "Отзыв всех пригласительных ссылок" : "Bulk Revoke Invite Links", settings.inviteLinksBulkRevoke, \.inviteLinksBulkRevoke),
            .appearanceToggle(1962, russian ? "Подтверждать открепление сообщений" : "Confirm Before Unpinning Messages", settings.confirmUnpin, \.confirmUnpin),
            .appearanceToggle(1964, russian ? "Держаться последнего сообщения" : "Stay at the Latest Message", settings.stayAtLatestMessageAfterRefresh, \.stayAtLatestMessageAfterRefresh),
            .designHeader(1607, russian ? "Боты и служебные сообщения" : "Bots and service messages"),
            .appearanceToggle(1510, russian ? "Скрыть «через бота»" : "Hide \"via bot\"", settings.hideViaBot, \.hideViaBot),
            .appearanceToggle(1513, russian ? "Скрыть панель автоматизации бота" : "Hide Bot Automation Panel", settings.hideBotAutomation, \.hideBotAutomation),
            .appearanceToggle(1517, russian ? "Без приветственного стикера" : "No Greeting Sticker", settings.hideGreetingSticker, \.hideGreetingSticker),
        ]
    case .messageSending:
        entries = [
            .appearanceToggle(1710, russian ? "Запятая после упоминания" : "Comma After Mention", settings.commaAfterMention, \.commaAfterMention),
            .designHeader(1606, russian ? "Отправка и правка" : "Sending and editing"),
            .settingToggle(81, .calls, ForkExtrasLocalizedString.sendWithReturnKey, settings.sendWithReturnKey, \.sendWithReturnKey),
            .settingFooter(82, .calls, ForkExtrasLocalizedString.sendWithReturnKeyFooter),
            .outgoingPhotoQuality(settings.outgoingPhotoQuality),
            .settingFooter(99, .chatExtras, ForkExtrasLocalizedString.outgoingPhotoQualityFooter),
            .appearanceToggle(1511, russian ? "Отправлять без превью ссылок" : "Send Without Link Previews", settings.removeLinkPreviews, \.removeLinkPreviews),
            .appearanceToggle(1520, russian ? "Запрещённые GIF как видео" : "Send Banned GIFs as Video", settings.sendBannedGifsAsVideo, \.sendBannedGifsAsVideo),
            .appearanceToggle(2040, russian ? "Обход запрета стикеров" : "Bypass Sticker Restrictions", settings.bypassStickerRestrictions, \.bypassStickerRestrictions),
            .designFooter(2041, russian ? "Где стикеры запрещены, а видео разрешены, стикер уходит коротким видео без звука: анимированный — целиком, обычный — секундным роликом." : "Where stickers are restricted but videos are allowed, a sticker goes out as a short silent video: an animated one as it plays, a static one as a one-second clip."),
            .designHeader(1850, russian ? "Панель ввода" : "Input panel"),
            .appearanceToggle(2101, russian ? "Скрыть функции ИИ" : "Hide AI Features", settings.hideAIButton, \.hideAIButton),
            .appearanceToggle(2102, russian ? "Скрыть разворачивание редактора" : "Hide Expanded Editor", settings.hideRichTextEditor, \.hideRichTextEditor),
            .intChoice(1851, russian ? "Формат по умолчанию" : "Default Formatting", forkIntChoiceLabel(forkSendFormattingOptions(russian: russian), settings.defaultSendFormatting)),
            .appearanceToggle(1852, russian ? "Упоминание долгим нажатием на аватар" : "Mention by Long-Pressing an Avatar", settings.avatarLongPressMention, \.avatarLongPressMention),
            .designFooter(1853, russian ? "При скрытом ИИ копируется исходный текст. Формат по умолчанию применяется только к обычному тексту." : "With AI hidden, Copy takes the original text. Default formatting applies only to plain text."),
            .appearanceToggle(2304, russian ? "Перевод перед отправкой" : "Translate Before Sending", settings.translateBeforeSending, \.translateBeforeSending),
            .designFooter(2305, russian ? "В меню кнопки «Отправить» появляется «Перевести»: текст заменяется переводом, язык запоминается для чата. Перевод выполняет выбранный переводчик." : "Adds Translate to the Send button's menu: the text is replaced with its translation, and the language is remembered for the chat. Uses your chosen translator."),
            .designHeader(2450, russian ? "Правила текста" : "Text rules"),
            .appearanceToggle(2451, russian ? "Антикапс" : "Anti-Caps", settings.antiCaps, \.antiCaps),
            .textReplacementRules(settings.textReplacementRules.joined(separator: "\n")),
            .designFooter(2453, russian ? "Антикапс: ТЕКСТ КАПСОМ становится обычным. Замена: одно правило в строке, «слово = замена». Ссылки, упоминания и код не меняются, ботам текст уходит как есть." : "Anti-Caps turns ALL CAPS into normal text. Replacement: one “word = replacement” rule per line. Links, mentions and code stay as they are; bots get it as typed."),
        ]
    case .messageActions:
        entries = [
            .destination(2320, russian ? "Меню сообщения" : "Message Menu", .messageMenu),
            .intChoice(1802, russian ? "Двойное касание" : "Double-Tap Action", forkIntChoiceLabel(forkDoubleTapActionOptions(russian: russian), settings.doubleTapAction)),
            .appearanceToggle(1800, russian ? "ID сообщения в группах и каналах" : "Message ID in Groups and Channels", settings.showMessageId, \.showMessageId),
            .appearanceToggle(1801, russian ? "Раскрывать спойлеры сразу" : "Reveal Spoilers Automatically", settings.autoRevealSpoilers, \.autoRevealSpoilers),
            .appearanceToggle(1803, russian ? "Меню: повторить и переслать без автора" : "Menu: Repeat and Forward Without Author", settings.repeatMessageMenu, \.repeatMessageMenu),
            .settingToggle(92, .chatExtras, ForkExtrasLocalizedString.quickTranslate, settings.quickTranslateButton, \.quickTranslateButton),
            .settingFooter(93, .chatExtras, ForkExtrasLocalizedString.quickTranslateFooter),
            .settingToggle(94, .chatExtras, ForkExtrasLocalizedString.saveToCloud, settings.saveToCloudMenu, \.saveToCloudMenu),
            .settingFooter(95, .chatExtras, ForkExtrasLocalizedString.saveToCloudFooter),
            .settingToggle(96, .chatExtras, ForkExtrasLocalizedString.selectFromAuthor, settings.selectFromAuthor, \.selectFromAuthor),
            .settingFooter(97, .chatExtras, ForkExtrasLocalizedString.selectFromAuthorFooter),
            .designHeader(1910, russian ? "Скриншот сообщений" : "Message Shot"),
            .appearanceToggle(1911, russian ? "Пункт «Скриншот» в меню сообщения" : "“Screenshot” in the Message Menu", settings.messageShot, \.messageShot),
        ]
    case .media:
        entries = [
            .destination(2202, russian ? "Голосовые и кружки" : "Voice and Round Videos", .voiceAndRound),
            .designHeader(1608, russian ? "Звонки" : "Calls"),
            .destination(2499, russian ? "Записи видеозвонков" : "Video Call Recordings", .callRecordings),
            .settingToggle(80, .calls, ForkExtrasLocalizedString.confirmBeforeCall, settings.confirmBeforeCall, \.confirmBeforeCall),
            .settingFooter(84, .calls, ForkExtrasLocalizedString.forceBuiltInMicFooter),
            .settingToggle(83, .calls, ForkExtrasLocalizedString.forceBuiltInMic, settings.forceBuiltInMic, \.forceBuiltInMic),
            .appearanceToggle(2455, russian ? "Не просить оценить звонок" : "No Call Rating Prompt", settings.disableCallRating, \.disableCallRating),
            .designFooter(2456, russian ? "Сейчас Telegram сам не просит оценить звонок, так что переключатель понадобится, если окно оценки вернётся. Оценить звонок можно из его сообщения в чате." : "Telegram does not ask to rate calls at the moment; this switch takes effect if the rating sheet comes back. You can still rate a call from its message in the chat."),
            .designHeader(1613, russian ? "Ссылки TikTok и Shorts" : "TikTok and Shorts links"),
            .appearanceToggle(1554, russian ? "Скачивать TikTok" : "Download TikTok", settings.downloadTikTok, \.downloadTikTok),
            .designFooter(1982, russian ? "Если TikTok откажет в загрузке, запрос пойдёт через tikwm.com. Сервис увидит ссылку на пост без параметров шаринга и ваш IP." : "If TikTok refuses the download, the request goes through tikwm.com. The service sees the post link without sharing parameters and your IP address."),
            .appearanceToggle(1555, russian ? "Скачивать YouTube Shorts" : "Download YouTube Shorts", settings.downloadYouTubeShorts, \.downloadYouTubeShorts),
            .appearanceToggle(1556, russian ? "Подпись «Скачано с…»" : "“Downloaded from…” Caption", settings.signDownloadedMedia, \.signDownloadedMedia),
            .designFooter(1614, russian ? "Сообщение, в котором только ссылка, уходит видео или фото вместо ссылки. Если скачать не удалось, отправляется сама ссылка." : "A message that is only a link goes out as the video or photos instead. If the download fails, the link itself is sent."),
            .designHeader(1750, russian ? "Стикеры и воспроизведение" : "Stickers and playback"),
            .appearanceToggle(1751, russian ? "Только добавленные стикеры" : "Only Added Stickers", settings.onlyAddedStickers, \.onlyAddedStickers),
            .appearanceToggle(1752, russian ? "Без лимита недавних стикеров" : "Unlimited Recent Stickers", settings.infiniteRecentStickers, \.infiniteRecentStickers),
            .intChoice(1753, russian ? "Форма стикеров" : "Sticker Shape", forkIntChoiceLabel(forkStickerShapeOptions(russian: russian), settings.stickerShape)),
            .appearanceToggle(1754, russian ? "Пауза медиа при сворачивании" : "Pause Media in Background", settings.autoPauseMediaInBackground, \.autoPauseMediaInBackground),
            .intChoice(1755, russian ? "Перемотка двойным касанием" : "Double-Tap Seek", forkIntChoiceLabel(forkDoubleTapSeekOptions(russian: russian), settings.doubleTapSeekSeconds)),
            .appearanceToggle(2021, russian ? "Отправлять стикеры анонимно" : "Send Stickers Anonymously", settings.anonymousStickers, \.anonymousStickers),
            .appearanceToggle(1757, russian ? "Ускорить загрузку файлов" : "Faster Uploads", settings.accelerateUpload, \.accelerateUpload),
            .designHeader(1860, russian ? "Ссылки и медиа" : "Links and media"),
            .appearanceToggle(1861, russian ? "Исправлять превью ссылок" : "Fix Link Previews", settings.fixLinkPreviews, \.fixLinkPreviews),
            .appearanceToggle(1862, russian ? "Сохранять стикеры в Фото" : "Save Stickers to Photos", settings.saveStickerToPhotos, \.saveStickerToPhotos),
            .appearanceToggle(1863, russian ? "Сведения о медиа в меню" : "Media Info in the Menu", settings.showMediaInfo, \.showMediaInfo),
            .intChoice(1864, russian ? "Качество видео по умолчанию" : "Default Video Quality", forkIntChoiceLabel(forkVideoQualityOptions(russian: russian), settings.defaultVideoQuality)),
            .designFooter(1865, russian ? "Превью X, Instagram, TikTok и других берутся у сервисов-зеркал, ссылка не меняется. Анимированные стикеры сохраняются как GIF." : "Previews for X, Instagram, TikTok and others come from mirror services; the link stays the same. Animated stickers are saved as GIFs."),
            .designFooter(1758, russian ? "«Только добавленные» скрывает популярные наборы. Ускоренная загрузка не действует в секретных чатах." : "Only added stickers hides trending packs. Faster uploads don't apply in secret chats."),
            .audioHeader,
            .musicPolicy(2001, russian ? "Пауза музыки при записи видео" : "Pause music when recording video", mediaInputSettings.pauseMusicOnRecording),
            .musicPolicy(2002, russian ? "Пауза музыки при записи голосового" : "Pause music when recording voice messages", mediaInputSettings.pauseMusicOnVoiceRecording),
            .musicPolicy(2003, russian ? "Пауза музыки при прослушивании голосового" : "Pause music when playing voice messages", mediaInputSettings.pauseMusicOnVoicePlayback),
            .settingFooter(2004, .audio, ForkPresentationLanguage.prefersRussianStrings ? "Выберите, когда ставить музыку на паузу. Звонки всегда важнее." : "Choose when music pauses. Calls always take priority."),
            .designHeader(1912, russian ? "Энергосбережение" : "Power saving"),
            .appearanceToggle(1913, russian ? "Режим энергосбережения всегда" : "Always Use Power Saving", settings.powerSaving, \.powerSaving),
            .designFooter(1914, russian ? "Как «Данные и память → Энергосбережение», но при любом заряде: без автовоспроизведения, анимаций и фоновых загрузок." : "Like Data and Storage → Power Saving, at any battery level: no autoplay, animations or background downloads."),
            .appearanceToggle(2381, russian ? "Усиленное энергосбережение" : "Enhanced Power Saving", settings.enhancedPowerSaving, \.enhancedPowerSaving),
            .designFooter(2382, russian ? "Выключает автовоспроизведение, анимированные стикеры и эмодзи, эффекты сообщений, движение обоев, размытие, снег и свечение. Выключите — всё вернётся." : "Turns off autoplay, animated stickers and emoji, message effects, wallpaper motion, blur, snow and glow. Turn it off to get your settings back."),
        ]
    case .voiceAndRound:
        entries = [
            .designHeader(2440, russian ? "Смена голоса" : "Voice Changer"),
            .appearanceToggle(2441, russian ? "Менять голос в голосовых" : "Change Voice in Voice Messages", settings.voiceChangerEnabled, \.voiceChangerEnabled),
            .appearanceToggle(2447, russian ? "Менять голос в звонках" : "Change Voice in Calls", settings.voiceChangerInCallsEnabled, \.voiceChangerInCallsEnabled),
        ]
        if settings.voiceChangerEnabled || settings.voiceChangerInCallsEnabled {
            entries.append(.intChoice(2442, russian ? "Голос" : "Voice", forkIntChoiceLabel(forkVoiceChangerPresetOptions(russian: russian), settings.voiceChangerPreset)))
            if settings.voiceChangerPreset == 5 {
                entries.append(contentsOf: [
                    .intChoice(2443, russian ? "Высота" : "Pitch", forkIntChoiceLabel(forkVoiceChangerPitchOptions(russian: russian), settings.voiceChangerPitch)),
                    .intChoice(2444, russian ? "Реверберация" : "Reverb", forkIntChoiceLabel(forkVoiceChangerAmountOptions(russian: russian), settings.voiceChangerReverb)),
                    .intChoice(2445, russian ? "Эхо" : "Echo", forkIntChoiceLabel(forkVoiceChangerAmountOptions(russian: russian), settings.voiceChangerEcho)),
                ])
            }
        }
        entries.append(.designFooter(2446, russian ? "Выбранный голос применяется к вашему микрофону. Изменения настроек действуют с новой записи или звонка." : "The chosen voice effect applies to your microphone. Setting changes take effect on the next recording or call."))
        entries.append(contentsOf: [
            .designHeader(2460, russian ? "Эквалайзер" : "Equalizer"),
            .appearanceToggle(2461, russian ? "Эквалайзер при прослушивании" : "Playback Equalizer", settings.equalizerEnabled, \.equalizerEnabled),
        ])
        if settings.equalizerEnabled {
            entries.append(contentsOf: [
                .intChoice(2462, russian ? "60 Гц" : "60 Hz", forkIntChoiceLabel(forkEqualizerGainOptions(russian: russian), settings.equalizerBand60)),
                .intChoice(2463, russian ? "230 Гц" : "230 Hz", forkIntChoiceLabel(forkEqualizerGainOptions(russian: russian), settings.equalizerBand230)),
                .intChoice(2464, russian ? "910 Гц" : "910 Hz", forkIntChoiceLabel(forkEqualizerGainOptions(russian: russian), settings.equalizerBand910)),
                .intChoice(2465, russian ? "3,6 кГц" : "3.6 kHz", forkIntChoiceLabel(forkEqualizerGainOptions(russian: russian), settings.equalizerBand3600)),
                .intChoice(2466, russian ? "14 кГц" : "14 kHz", forkIntChoiceLabel(forkEqualizerGainOptions(russian: russian), settings.equalizerBand14000)),
                .appearanceToggle(2467, russian ? "Также для видео" : "Videos Too", settings.equalizerVideos, \.equalizerVideos),
            ])
        }
        entries.append(.designFooter(2468, russian ? "Звук голосовых, музыки и кружков проходит через эквалайзер на этом устройстве. Собеседники слышат запись без изменений." : "Voice messages, music and round videos play through the equalizer on this device. Nothing changes for anyone else."))
        entries += [
            .designHeader(2042, russian ? "Прослушивание и отправка" : "Playback and sending"),
            .appearanceToggle(1515, russian ? "Останавливать после голосового" : "Stop After a Voice Message", settings.stopAfterVoice, \.stopAfterVoice),
            .appearanceToggle(1516, russian ? "Останавливать после кружка" : "Stop After a Round Video", settings.stopAfterRoundVideo, \.stopAfterRoundVideo),
            .appearanceToggle(1559, russian ? "Подтверждать отправку записи" : "Confirm Sending Recordings", settings.confirmVoiceSend, \.confirmVoiceSend),
            .designFooter(1612, russian ? "Музыка как голосовое: откройте меню трека в разделе «Вложения → Музыка»." : "To send music as a voice message, open the track's menu in Attach → Music."),
        ]
    case .profile:
        entries = [
            .designHeader(2470, russian ? "Оформление профиля" : "Profile Appearance"),
            .profileV2(GhostSettings.profileV2),
            .profileCover(GhostSettings.profileCover),
            .designFooter(2471, russian ? "Большая обложка показывает фото на всю ширину. В компактном виде подарки вращаются вокруг аватара и сливаются в Dynamic Island. Вступает в силу при открытии профиля." : "Large Cover shows a full-width photo. In compact view, gifts orbit the avatar and merge into Dynamic Island. Changes apply the next time the profile opens."),
            .settingToggle(55, .privacy, ForkExtrasLocalizedString.showDC, settings.showDC, \.showDC),
            .settingToggle(56, .privacy, ForkExtrasLocalizedString.showProfileId, settings.showProfileId, \.showProfileId),
            .appearanceToggle(1551, russian ? "Точное время «был(а) в сети»" : "Exact Last Seen Time", settings.exactLastSeen, \.exactLastSeen),
            .appearanceToggle(1714, russian ? "«Был(а) в сети» — сколько назад" : "Relative Last Seen", settings.relativeLastSeen, \.relativeLastSeen),
            .appearanceToggle(2020, russian ? "Примерный «был(а) в сети»" : "Approximate Last Seen", settings.approximateLastSeen, \.approximateLastSeen),
            .appearanceToggle(1552, russian ? "Серая точка у тех, кто не в сети" : "Grey Dot for Offline Contacts", settings.showsOfflineDot, \.showsOfflineDot),
            .appearanceToggle(1543, russian ? "Исчезнувшие подарки" : "Disappeared Gifts", settings.showDisappearedGifts, \.showDisappearedGifts),
            .appearanceToggle(2034, russian ? "Без автозапуска музыки профиля" : "No Profile Music Autoplay", settings.disableProfileMusicAutoplay, \.disableProfileMusicAutoplay),
            .designFooter(2035, russian ? "Плейлист закреплённой в профиле музыки открывается на паузе. Трек можно включить вручную." : "A profile's pinned music opens its playlist paused. You can start a track yourself."),
            .settingFooter(58, .privacy, ForkExtrasLocalizedString.privacyFooter),
            .designHeader(1739, russian ? "Профиль" : "Profile"),
            .appearanceToggle(1731, russian ? "ID в формате Bot API" : "ID in Bot API Format", settings.profileIdBotApiFormat, \.profileIdBotApiFormat),
            .appearanceToggle(1732, russian ? "Взаимный контакт" : "Mutual Contact", settings.showMutualContact, \.showMutualContact),
            .appearanceToggle(1730, russian ? "Дата создания чата" : "Chat Creation Date", settings.showChatCreationDate, \.showChatCreationDate),
            .appearanceToggle(1733, russian ? "Скрыть премиум-статусы" : "Hide Premium Statuses", settings.hidePremiumStatuses, \.hidePremiumStatuses),
            .appearanceToggle(1734, russian ? "Скрыть верификацию" : "Hide Verification", settings.hideVerification, \.hideVerification),
            .appearanceToggle(1980, russian ? "Оставаться после продажи подарка" : "Stay After Selling a Gift", settings.disableGiftStarsRedirect, \.disableGiftStarsRedirect),
            .intChoice(1981, russian ? "Визуальная метка (только у вас)" : "Visual Label (Only Visible to You)", forkIntChoiceLabel(forkVisualLabelOptions(russian: russian), settings.visualLabels[accountPeerId ?? 0] ?? 0)),
            .intChoice(2106, russian ? "Локальный значок верификации" : "Local Verification Badge", forkIntChoiceLabel(forkLocalVerificationOptions(russian: russian), accountRecordId.flatMap { settings.localVerificationBadges[$0] } ?? 0)),
            .appearanceToggle(2362, russian ? "Дата вступления в группу" : "Group Join Date", settings.showGroupJoinDate, \.showGroupJoinDate),
            .appearanceToggle(2363, russian ? "Сообщения человека в группах" : "Person's Messages in Groups", settings.showMessagesFromMember, \.showMessagesFromMember),
            .designFooter(2364, russian ? "В информации о группе видно, когда вы вступили. В профиле из группы есть «Сообщения в этом чате», а «Сообщения в общих группах» ищет по общим группам." : "A group's info shows when you joined it. A profile opened from a group offers Messages in This Chat; Messages in Common Groups searches the groups you share."),
            .appearanceToggle(2457, russian ? "Примерная дата регистрации" : "Estimated Registration Date", settings.estimateRegistrationDate, \.estimateRegistrationDate),
            .designFooter(2458, russian ? "В профиле видно, когда аккаунт, скорее всего, создан. Оценка по ID на устройстве, без запросов в сеть. Если дату сообщает Telegram, показывается она." : "A profile shows when the account was most likely created, estimated from its ID on the device with no network requests. A date Telegram gives itself is shown instead."),
            .destination(2044, russian ? "Ещё о профиле" : "More Profile Settings", .profileMore),
        ]
    case .profileMore:
        entries = [
            .designHeader(1740, russian ? "Мой номер" : "My number"),
            .appearanceToggle(1736, russian ? "Показывать другой номер" : "Show a Different Number", settings.visualPhoneEnabled, \.visualPhoneEnabled),
            .visualPhoneNumber(settings.visualPhoneNumber),
            .designFooter(1738, russian ? "Меняется только номер, показанный в вашем профиле на этом устройстве. Настоящий номер не меняется." : "Only the number shown in your own profile on this device changes. Your real number stays the same."),
            .designHeader(1603, russian ? "Эффекты" : "Effects"),
            .appearanceToggle(1500, ForkExtrasLocalizedString.string(forKey: "ForkExtras.AvatarGlow"), settings.avatarGlowEnabled, \.avatarGlowEnabled),
            .appearanceToggle(1501, ForkExtrasLocalizedString.string(forKey: "ForkExtras.ReactionGlow"), settings.reactionGlowEnabled, \.reactionGlowEnabled),
            .appearanceToggle(1541, russian ? "Снег" : "Snow", settings.snowEnabled, \.snowEnabled),
            .appearanceToggle(2022, russian ? "Профиль раскрывается из шапки чата" : "Profile Expands Out of the Chat Header", settings.profileExpansionAnimation, \.profileExpansionAnimation),
            .accentSaturation(settings.accentColorSaturation),
            .designHeader(1604, russian ? "Локальные функции Premium" : "Local Premium features"),
            .settingToggle(140, .premium, ForkExtrasLocalizedString.localPremium, settings.localPremium, \.localPremium),
            .settingFooter(141, .premium, ForkExtrasLocalizedString.localPremiumFooter),
        ]
    case .ninja, .messageSaving, .messageFilters:
        entries = [
            .destination(2340, russian ? "Удалённые сообщения" : "Deleted Messages", .deletedMessages),
            .settingToggle(110, .messageSaving, ForkExtrasLocalizedString.saveDeletedMessages, settings.saveDeletedMessages, \.saveDeletedMessages),
            .settingFooter(111, .messageSaving, ForkExtrasLocalizedString.saveDeletedMessagesFooter),
            .settingToggle(2341, .messageSaving, russian ? "Сохранять мои удалённые" : "Save My Deleted Messages", settings.saveMyDeletedMessages, \.saveMyDeletedMessages),
            .settingFooter(2342, .messageSaving, russian ? "Ваши сообщения, удалённые на этом устройстве, тоже попадут в «Удалённые сообщения», но из чата исчезнут. Удалённые в другом месте сохраняются всегда." : "Your messages that you delete on this device also go to Deleted Messages, but still leave the chat. Ones deleted elsewhere are always kept."),
            .settingToggle(2343, .messageSaving, russian ? "Сохранять из уведомлений" : "Save Messages from Notifications", settings.saveMessagesFromNotifications, \.saveMessagesFromNotifications),
            .settingFooter(2344, .messageSaving, russian ? "Сообщения, удалённые пока приложение закрыто, сохраняются по уведомлению о них. Работает вместе с «Сохранять удалённые»." : "Messages deleted while the app is closed are kept using their notification. Works together with Save Deleted Messages."),
            .settingToggle(112, .messageSaving, ForkExtrasLocalizedString.saveMessagesHistory, settings.saveMessagesHistory, \.saveMessagesHistory),
            .settingFooter(113, .messageSaving, ForkExtrasLocalizedString.saveMessagesHistoryFooter),
            .settingToggle(114, .messageSaving, ForkExtrasLocalizedString.saveMedia, settings.saveMedia, \.saveMedia),
            .settingFooter(115, .messageSaving, ForkExtrasLocalizedString.saveMediaFooter),
            .settingToggle(116, .messageSaving, ForkExtrasLocalizedString.saveForBots, settings.saveForBots, \.saveForBots),
            .settingToggle(117, .messageSaving, ForkExtrasLocalizedString.ayuForward, settings.ayuForward, \.ayuForward),
            .settingFooter(118, .messageSaving, ForkExtrasLocalizedString.ayuForwardFooter),
            .settingToggle(119, .messageSaving, ForkExtrasLocalizedString.bypassDownloadRestrictions, settings.bypassDownloadRestrictions, \.bypassDownloadRestrictions),
            .settingFooter(120, .messageSaving, ForkExtrasLocalizedString.bypassDownloadRestrictionsFooter),
            .settingToggle(121, .messageSaving, ForkExtrasLocalizedString.proactiveSaveMedia, settings.proactiveSaveMedia, \.proactiveSaveMedia),
            .settingFooter(122, .messageSaving, ForkExtrasLocalizedString.proactiveSaveMediaFooter),
            .deletedMessageMark(settings.deletedMessageMark),
            .settingFooter(124, .messageSaving, ForkExtrasLocalizedString.deletedMessageMarkFooter),
            .editedMessageMark(settings.editedMessageMark),
            .settingFooter(126, .messageSaving, ForkExtrasLocalizedString.editedMessageMarkFooter),
            .exportMessageSavingDatabase,
            .importMessageSavingDatabase,
            .settingFooter(129, .messageSaving, ForkExtrasLocalizedString.messageSavingDbFooter),
            .settingToggle(132, .messageFilters, ForkExtrasLocalizedString.hideBlockedMessages, settings.hideBlockedMessages, \.hideBlockedMessages),
            .settingFooter(133, .messageFilters, ForkExtrasLocalizedString.hideBlockedMessagesFooter),
            .settingToggle(147, .messageFilters, ForkExtrasLocalizedString.showSensitiveContent, settings.showSensitiveContent, \.showSensitiveContent),
            .settingFooter(148, .messageFilters, ForkExtrasLocalizedString.showSensitiveContentFooter),
            .settingToggle(2432, .messageFilters, russian ? "Обходить ограничения контента" : "Bypass Content Restrictions", settings.bypassContentRestrictions, \.bypassContentRestrictions),
            .settingFooter(2433, .messageFilters, russian ? "Чаты, боты и сообщения с пометкой «недоступно на вашем устройстве» открываются при любой причине. Открытые чаты обновятся при следующем входе." : "Chats, bots and messages marked “unavailable on your device” open as usual, whatever the reason. Chats already open update when you open them again."),
            .settingToggle(134, .messageFilters, ForkExtrasLocalizedString.regexFilters, settings.regexMessageFiltersEnabled, \.regexMessageFiltersEnabled),
        ]
        if settings.regexMessageFiltersEnabled {
            entries.append(contentsOf: [
                .settingToggle(135, .messageFilters, ForkExtrasLocalizedString.regexFiltersCaseInsensitive, settings.regexMessageFiltersCaseInsensitive, \.regexMessageFiltersCaseInsensitive),
                .regexFiltersPatterns(settings.regexMessageFilterPatterns.joined(separator: "\n")),
            ])
        }
        entries.append(.regexFiltersFooter(settings.regexMessageFiltersEnabled ? ForkRegexMessageFilters.unusablePatternCount(settings.regexMessageFilterPatterns) : 0))
    case .network:
        entries = []
        entries += [
            .destination(138, ForkPresentationLanguage.prefersRussianStrings ? "Прокси" : "Proxy", .proxy),
            .destination(139, russian ? "Проверка подключения" : "Connection Check", .connectionCheck),
            .destination(2501, russian ? "Уведомления через Bark" : "Bark Notifications", .barkNotifications),

            .settingToggle(144, .downloads, ForkExtrasLocalizedString.downloadSpeedBoost, settings.downloadSpeedBoost, \.downloadSpeedBoost),
            .settingToggle(2103, .downloads, russian ? "Параллельные загрузки" : "Parallel Downloads", settings.parallelDownloads, \.parallelDownloads),
            .settingFooter(2104, .downloads, russian ? "Выбранные файлы скачиваются одновременно и делят соединение." : "Files you select download at the same time and share your connection."),
            .settingFooter(145, .downloads, ForkExtrasLocalizedString.downloadSpeedBoostFooter),
            .settingToggle(146, .backgroundConnection, ForkExtrasLocalizedString.keepAliveInBackground, settings.keepAliveInBackground, \.keepAliveInBackground),
            .settingFooter(149, .backgroundConnection, ForkExtrasLocalizedString.keepAliveInBackgroundFooter),
        ]
    case .top:
        break
    }
    return entries.sorted()
}

public enum ForkExtrasControllerFocus {
    case top
    case appearance
    case ninja
    case ghost
    case privacy
    case chatList
    case tabBar
    case tabSearch
    case messages
    case messageSending
    case messageActions
    case messagesMore
    case voiceAndRound
    case media
    case profile
    case profileMore
    case network
    case messageSaving
    case messageFilters

    var resolvedCategory: ForkExtrasControllerFocus {
        switch self {
        case .messageSaving, .messageFilters:
            return .ninja
        default:
            return self
        }
    }

    var title: String {
        switch self.resolvedCategory {
        case .appearance:
            return ForkPresentationLanguage.prefersRussianStrings ? "Оформление" : "Appearance"
        case .ninja:
            return ForkExtrasLocalizedString.hubNinja
        case .ghost:
            return ForkExtrasLocalizedString.hubGhost
        case .privacy:
            return ForkExtrasLocalizedString.hubPrivacy
        case .chatList:
            return ForkExtrasLocalizedString.hubChatList
        case .tabSearch:
            return ForkPresentationLanguage.prefersRussianStrings ? "Поиск на панели" : "Tab Bar Search"
        case .tabBar:
            return ForkExtrasLocalizedString.hubTabBar
        case .messages:
            return ForkExtrasLocalizedString.hubMessages
        case .messageSending:
            return ForkPresentationLanguage.prefersRussianStrings ? "Ввод и отправка" : "Input and Sending"
        case .messageActions:
            return ForkPresentationLanguage.prefersRussianStrings ? "Действия с сообщениями" : "Message Actions"
        case .voiceAndRound:
            return ForkPresentationLanguage.prefersRussianStrings ? "Голосовые и кружки" : "Voice and Round Videos"
        case .messagesMore:
            return ForkPresentationLanguage.prefersRussianStrings ? "Ещё о сообщениях" : "More Message Settings"
        case .profileMore:
            return ForkPresentationLanguage.prefersRussianStrings ? "Ещё о профиле" : "More Profile Settings"
        case .media:
            return ForkExtrasLocalizedString.hubMedia
        case .profile:
            return ForkExtrasLocalizedString.hubProfile
        case .network:
            return ForkExtrasLocalizedString.hubNetwork
        default:
            return ForkExtrasLocalizedString.title
        }
    }
}

/// Only the settings which determine whether a searchable conditional row is displayed.
/// Do not retain actual message filter text, personal identifiers, API keys, or other setting values.
public struct ForkExtrasSearchVisibility: Equatable {
    private let voiceMessages: Bool
    private let voiceCalls: Bool
    private let customVoice: Bool
    private let equalizer: Bool
    private let regex: Bool

    public init(settings: ForkExtrasSettings) {
        self.voiceMessages = settings.voiceChangerEnabled
        self.voiceCalls = settings.voiceChangerInCallsEnabled
        self.customVoice = (settings.voiceChangerEnabled || settings.voiceChangerInCallsEnabled) && settings.voiceChangerPreset == 5
        self.equalizer = settings.equalizerEnabled
        self.regex = settings.regexMessageFiltersEnabled
    }

    fileprivate var searchSettings: ForkExtrasSettings {
        // Reuse the actual row builder with only the conditions that affect search. Its titles
        // do not depend on private values; the default translation backend never reads API keys.
        var settings = ForkExtrasSettings.defaultSettings
        settings.voiceChangerEnabled = self.voiceMessages
        settings.voiceChangerInCallsEnabled = self.voiceCalls
        settings.voiceChangerPreset = self.customVoice ? 5 : 0
        settings.equalizerEnabled = self.equalizer
        settings.regexMessageFiltersEnabled = self.regex
        return settings
    }

    /// A stale shared link, recent result, or favorite can target a child whose prerequisite
    /// has since been switched off. Open the existing parent control, never enable it.
    public func visibleTarget(for id: Int32, isPad: Bool) -> Int32? {
        switch id {
        case 63 where isPad:
            return nil
        case 2442 where !self.voiceMessages && !self.voiceCalls:
            return 2441
        case 2443...2445 where !self.customVoice:
            return (self.voiceMessages || self.voiceCalls) ? 2442 : 2441
        case 2462...2467 where !self.equalizer:
            return 2461
        case 135, 136:
            return self.regex ? id : 134
        default:
            return id
        }
    }
}

/// Search only rows currently reachable. Tests also exercise both iPhone and iPad visibility.
public func forkExtrasSearchableRows(visibility: ForkExtrasSearchVisibility, isPad: Bool) -> [(id: Int32, title: String, focus: ForkExtrasControllerFocus)] {
    var result: [(id: Int32, title: String, focus: ForkExtrasControllerFocus)] = []
    var seen = Set<Int32>()
    let categories: [ForkExtrasControllerFocus] = [.ninja, .ghost, .privacy, .appearance, .chatList, .tabBar, .tabSearch, .messages, .messageSending, .messageActions, .messagesMore, .voiceAndRound, .media, .profile, .profileMore, .network]
    for focus in categories {
        let entries = forkExtrasControllerEntries(settings: visibility.searchSettings, autoFetchPublicMtProxy: false, showCallsTab: true, mediaInputSettings: .defaultSettings, focus: focus, isPad: isPad)
        for entry in entries {
            guard let title = entry.searchTitle(), !title.isEmpty, seen.insert(entry.stableId).inserted else {
                continue
            }
            result.append((entry.stableId, title, focus))
        }
    }
    return result
}

public func forkExtrasController(context: AccountContext, focus: ForkExtrasControllerFocus = .top, focusItemId: Int32? = nil) -> ViewController {
    if focus != .network && focusItemId == 146 {
        return forkExtrasController(context: context, focus: .network, focusItemId: 146)
    }
    // Rows moved between screens when Extras was regrouped by window; links and search results keep their old page.
    if let id = focusItemId, let owner = ForkExtrasEntry.regroupedOwner(of: id), owner != focus.resolvedCategory {
        return forkExtrasController(context: context, focus: owner, focusItemId: id)
    }
    if let id = focusItemId, id == 1610 || id == 1611 {
        return bananaGramThemePreviewController(context: context, dark: id == 1611) ?? themeSettingsController(context: context)
    }
    // Preserve already shared links to the former automatic-proxy switch.
    if focus == .network && focusItemId == 142 {
        return context.sharedContext.makeProxySettingsController(context: context)
    }
    let updateDisposable = MetaDisposable()
    /// Debounce regex pattern edits — each keystroke must not rewrite AccountManager + rebuild history filters.
    let regexPatternsDisposable = MetaDisposable()
    let textRulesDisposable = MetaDisposable()
    var presentControllerImpl: ((ViewController) -> Void)?
    var pushControllerImpl: ((ViewController) -> Void)?

    /// With `selected` (the current value's title) a setting's value is chosen on a list with a checkmark, pushed like
    /// iOS Settings does it (Apple HIG: action sheets are for actions). Without it, the options are actions in a sheet.
    func presentPicker(title: String, options: [(String, () -> Void)], destructiveTitles: Set<String> = [], selected: String? = nil) {
        if let selected {
            pushControllerImpl?(forkChoiceController(context: context, title: title, options: options.map { $0.0 }, selectedIndex: options.firstIndex(where: { $0.0 == selected }), select: { index in
                options[index].1()
            }))
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: title)]
        for (optionTitle, action) in options {
            let color: ActionSheetButtonColor = destructiveTitles.contains(optionTitle) ? .destructive : .accent
            items.append(ActionSheetButtonItem(title: optionTitle, color: color, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                action()
            }))
        }
        actionSheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })])
        ])
        presentControllerImpl?(actionSheet)
    }

    let simpleMode = ValuePromise<Bool>(BananaSimpleMode.isEnabled(accountId: context.account.id.int64), ignoreRepeated: true)
    let importantShelf = ValuePromise<Bool>(BananaSmartShelfImportant.isEnabled(accountId: context.account.id.int64), ignoreRepeated: true)
    let arguments = ForkExtrasControllerArguments(
        updateSimpleMode: { enabled in
            BananaSimpleMode.setEnabled(enabled, accountId: context.account.id.int64)
            simpleMode.set(enabled)
        },
        updateImportantShelf: { enabled in
            BananaSmartShelfImportant.setEnabled(enabled, accountId: context.account.id.int64)
            importantShelf.set(enabled)
        },
        updateGhostModeMaster: { value in
            updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                var updated = current
                updated.setFullGhostMode(value)
                return updated
            }.start())
        },
        updateGhostReadOnInteract: { value in
            updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                var updated = current
                updated.ghostReadOnInteract = value
                if value {
                    updated.ghostScheduleMessages = false
                }
                return updated
            }.start())
        },
        openAccentSaturation: {
            let percents: [Int32] = [0, 25, 50, 75, 100]
            presentPicker(title: ForkExtrasLocalizedString.accentSaturation, options: percents.map { percent in
                ("\(percent)%", {
                    updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                        var updated = current
                        updated.accentColorSaturation = percent
                        return updated
                    }.start())
                })
            }, selected: "\(context.sharedContext.immediateForkExtrasSettings.accentColorSaturation)%")
        },
        openTranslationBackend: {
            var backends: [ForkTranslationBackend] = [.default]
            // Apple's on-device translation needs iOS 18; offering it earlier selected an engine that never ran.
            if #available(iOS 18.0, *) {
                backends.append(.system)
            }
            backends.append(contentsOf: [.google, .deepl, .yandex])
            let options: [(String, () -> Void)] = backends.map { backend in
                (forkTranslationBackendTitle(backend), {
                    updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                        var updated = current
                        updated.translationBackend = backend
                        return updated
                    }.start())
                })
            }
            let translationBackend = forkTranslationBackendTitle(context.sharedContext.immediateForkExtrasSettings.translationBackend)
            presentPicker(title: ForkExtrasLocalizedString.translationBackend, options: options, selected: translationBackend)
        },
        openTranscriptionBackend: {
            presentPicker(title: ForkExtrasLocalizedString.transcriptionBackend, options: [
                (ForkExtrasLocalizedString.backendDefault, {
                    updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                        var updated = current
                        updated.transcriptionBackend = .default
                        return updated
                    }.start())
                }),
                (ForkExtrasLocalizedString.backendApple, {
                    updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                        var updated = current
                        updated.transcriptionBackend = .apple
                        return updated
                    }.start())
                })
            ], selected: context.sharedContext.immediateForkExtrasSettings.transcriptionBackend == .apple ? ForkExtrasLocalizedString.backendApple : ForkExtrasLocalizedString.backendDefault)
        },
        updateScrollToNextChatDisabled: { value in
            updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                var updated = current
                updated.scrollToNextChatDisabled = value
                return updated
            }.start())
        },
        updateDeletedMessageMark: { value in
            updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                var updated = current
                updated.deletedMessageMark = value
                return updated
            }.start())
        },
        updateEditedMessageMark: { value in
            updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                var updated = current
                updated.editedMessageMark = value
                return updated
            }.start())
        },
        updateGhostScheduleMessages: { value in
            updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                var updated = current
                updated.ghostScheduleMessages = value
                if value {
                    updated.ghostReadOnInteract = false
                }
                return updated
            }.start())
        },
        updateTextReplacementRulesText: { value in
            textRulesDisposable.set((
                Signal<String, NoError>.single(value)
                |> delay(0.4, queue: Queue.mainQueue())
                |> mapToSignal { value in
                    return updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                        var updated = current
                        let rules = value
                            .split(whereSeparator: { $0.isNewline })
                            .map { String($0).trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                        if updated.textReplacementRules == rules {
                            return updated
                        }
                        updated.textReplacementRules = rules
                        return updated
                    }
                }
            ).start())
        },
        updateRegexFilterPatternsText: { value in
            regexPatternsDisposable.set((
                Signal<String, NoError>.single(value)
                |> delay(0.4, queue: Queue.mainQueue())
                |> mapToSignal { value in
                    return updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                        var updated = current
                        let patterns = value
                            .split(whereSeparator: { $0.isNewline })
                            .map { String($0).trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                        // Skip no-op writes (avoids filter recompile + sharedData fan-out while typing).
                        if updated.regexMessageFilterPatterns == patterns {
                            return updated
                        }
                        updated.regexMessageFilterPatterns = patterns
                        return updated
                    }
                }
            ).start())
        },
        exportMessageSavingDatabase: {
            // Encoding the store and copying every saved attachment runs off the main thread: with
            // a few GB of media it blocked the UI long enough for the watchdog to kill the app.
            DispatchQueue.global(qos: .userInitiated).async {
            MessageSavingStore.flush()
            let exportedUrl = MessageSavingStore.exportBundle()
            let exportedRecordCount = MessageSavingStore.recordCount
            DispatchQueue.main.async {
            guard let url = exportedUrl else {
                // Was a silent no-op — with a failed bundle the row looked simply dead.
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let alert = textAlertController(context: context, title: nil, text: ForkExtrasLocalizedString.exportMessageSavingFailed, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})])
                presentControllerImpl?(alert)
                return
            }
            // Folder URL: AirDrop / "Save to Files" accept it. Import the folder itself (not a
            // zip — the picker does not open archives).
            let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            activity.completionWithItemsHandler = { _, _, _, _ in
                try? FileManager.default.removeItem(at: url)
                // The bundle existed with `exportedRecordCount` records whether or not the user
                // shared it — tell them, so an empty/short backup is caught before a restore.
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let text = ForkExtrasLocalizedString.exportMessageSavingDone.replacingOccurrences(of: "{count}", with: "\(exportedRecordCount)")
                let alert = textAlertController(context: context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})])
                presentControllerImpl?(alert)
            }
            forkExtrasPresentNativeController(activity, context: context)
            }
            }
        },
        importMessageSavingDatabase: {
            presentPicker(
                title: ForkExtrasLocalizedString.importMessageSaving,
                options: [
                    (ForkExtrasLocalizedString.importMessageSavingMerge, {
                        ForkExtrasMessageSavingImportPresenter.present(replace: false, context: context, present: { presentControllerImpl?($0) })
                    }),
                    (ForkExtrasLocalizedString.importMessageSavingReplace, {
                        ForkExtrasMessageSavingImportPresenter.present(replace: true, context: context, present: { presentControllerImpl?($0) })
                    }),
                ],
                destructiveTitles: [ForkExtrasLocalizedString.importMessageSavingReplace]
            )
        },
        openDestination: { destination in
            switch destination {
            case .proxy: pushControllerImpl?(context.sharedContext.makeProxySettingsController(context: context))
            case .security: pushControllerImpl?(bananaSecurityController(context: context))
            case .accountOrder: pushControllerImpl?(accountOrderController(context: context))
            case .tabSearch: pushControllerImpl?(forkExtrasController(context: context, focus: .tabSearch))
            case .messageSending: pushControllerImpl?(forkExtrasController(context: context, focus: .messageSending))
            case .messageActions: pushControllerImpl?(forkExtrasController(context: context, focus: .messageActions))
            case .messageMenu: pushControllerImpl?(forkMessageMenuController(context: context))
            case .callRecordings: pushControllerImpl?(bananaRecordingsController(context: context))
            case .voiceAndRound: pushControllerImpl?(forkExtrasController(context: context, focus: .voiceAndRound))
            case .messagesMore: pushControllerImpl?(forkExtrasController(context: context, focus: .messagesMore))
            case .profileMore: pushControllerImpl?(forkExtrasController(context: context, focus: .profileMore))
            case .focusQueue: pushControllerImpl?(bananaFocusQueueController(context: context))
            case .about: pushControllerImpl?(bananaAboutController(context: context))
            case .deletedMessages: pushControllerImpl?(messageSavingDeletedChatsController(context: context))
            case .barkNotifications:
                BarkNotificationSettings.present(context: context)
            case .connectionCheck:
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let proxySettings: Signal<ProxySettings, NoError> = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings])
                |> map { sharedData -> ProxySettings in
                    return sharedData.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? .defaultSettings
                }
                // The screen's own checker, kept alive by its signal: pings the saved servers as the proxy list does.
                let statusesContext = ProxyServersStatuses(network: context.account.network, servers: proxySettings
                |> map { proxySettings -> [ProxyServerSettings] in
                    return proxySettings.servers.filter { !proxySettings.automaticServers.contains($0) }
                })
                let statuses = statusesContext.statuses()
                |> map { value -> [ProxyServerSettings: ProxyServerStatus] in
                    let _ = statusesContext
                    return value
                }
                pushControllerImpl?(proxyConnectionStatusController(presentationData: presentationData, updatedPresentationData: context.sharedContext.presentationData, proxySettings: proxySettings, statuses: statuses, connectionStatus: context.account.network.connectionStatus, network: context.account.network))
            }
        },
        updateMusicPolicy: { id, value in
            updateDisposable.set(updateMediaInputSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
                switch id {
                case 2001: return current.withUpdatedPauseMusicOnRecording(value)
                case 2002: return current.withUpdatedVoiceMusicPolicy(recording: value)
                case 2003: return current.withUpdatedVoiceMusicPolicy(playback: value)
                default: return current
                }
            }).start())
        },
        openCategory: { category in
            pushControllerImpl?(forkExtrasController(context: context, focus: category))
        },
        context: context,
        openBrandTheme: { dark in
            if let controller = bananaGramThemePreviewController(context: context, dark: dark) {
                pushControllerImpl?(controller)
            }
        },
        updateCallsTab: { value in
            updateDisposable.set(updateCallListSettingsInteractively(accountManager: context.sharedContext.accountManager) { $0.withUpdatedShowTab(value) }.start())
        },
        updateAppearance: { keyPath, value in
            // Also writes Power Saving and Reduce Motion, and keeps what they were to put them back.
            if keyPath == \ForkExtrasSettings.enhancedPowerSaving {
                updateDisposable.set(setForkEnhancedPowerSaving(accountManager: context.sharedContext.accountManager, enabled: value).start())
                return
            }
            updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                var updated = current
                updated[keyPath: keyPath] = value
                return updated
            }.start())
        },
        openStickerSize: {
            let percents: [Int32] = [50, 75, 100, 125, 150]
            presentPicker(title: ForkExtrasLocalizedString.stickerSize, options: percents.map { percent in
                ("\(percent)%", {
                    updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                        var updated = current
                        updated.stickerSizePercent = percent
                        return updated
                    }.start())
                })
            }, selected: "\(context.sharedContext.immediateForkExtrasSettings.stickerSizePercent)%")
        },
        openOutgoingPhotoQuality: {
            presentPicker(title: ForkExtrasLocalizedString.outgoingPhotoQuality, options: [
                (ForkExtrasLocalizedString.outgoingPhotoQualityDefault, {
                    updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                        var updated = current
                        updated.outgoingPhotoQuality = 0
                        return updated
                    }.start())
                }),
                (ForkExtrasLocalizedString.outgoingPhotoQualityBetter, {
                    updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                        var updated = current
                        updated.outgoingPhotoQuality = 1
                        return updated
                    }.start())
                }),
                (ForkExtrasLocalizedString.outgoingPhotoQualityMax, {
                    updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                        var updated = current
                        updated.outgoingPhotoQuality = 2
                        return updated
                    }.start())
                }),
            ], selected: [ForkExtrasLocalizedString.outgoingPhotoQualityDefault, ForkExtrasLocalizedString.outgoingPhotoQualityBetter, ForkExtrasLocalizedString.outgoingPhotoQualityMax][Int(max(0, min(2, context.sharedContext.immediateForkExtrasSettings.outgoingPhotoQuality)))])
        },
        openIntChoice: { id in
            let russian = ForkPresentationLanguage.prefersRussianStrings
            if id == 2106 {
                presentPicker(title: russian ? "Локальный значок (виден только вам)" : "Local badge (only visible to you)", options: forkLocalVerificationOptions(russian: russian).map { option in
                    (option.0, {
                        updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                            var updated = current
                            let accountId = context.account.id.int64
                            if option.1 == 0 { updated.localVerificationBadges.removeValue(forKey: accountId) }
                            else { updated.localVerificationBadges[accountId] = option.1 }
                            return updated
                        }.start())
                    })
                }, selected: forkLocalVerificationOptions(russian: russian).first(where: { $0.1 == (context.sharedContext.immediateForkExtrasSettings.localVerificationBadges[context.account.id.int64] ?? 0) })?.0)
                return
            }
            if id == 1981 {
                presentPicker(title: russian ? "Визуальная метка" : "Visual label", options: forkVisualLabelOptions(russian: russian).map { option in
                    (option.0, {
                        updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                            var updated = current
                            let accountId = context.account.peerId.toInt64()
                            if option.1 == 0 { updated.visualLabels.removeValue(forKey: accountId) }
                            else { updated.visualLabels[accountId] = option.1 }
                            return updated
                        }.start())
                    })
                }, selected: forkVisualLabelOptions(russian: russian).first(where: { $0.1 == (context.sharedContext.immediateForkExtrasSettings.visualLabels[context.account.peerId.toInt64()] ?? 0) })?.0)
                return
            }
            let title: String
            let options: [(String, Int32)]
            let keyPath: WritableKeyPath<ForkExtrasSettings, Int32>
            switch id {
            case 1753:
                title = russian ? "Форма стикеров" : "Sticker shape"
                options = forkStickerShapeOptions(russian: russian)
                keyPath = \.stickerShape
            case 1755:
                title = russian ? "Перемотка двойным касанием" : "Double-tap seek"
                options = forkDoubleTapSeekOptions(russian: russian)
                keyPath = \.doubleTapSeekSeconds
            case 1802:
                title = russian ? "Двойное касание" : "Double-tap action"
                options = forkDoubleTapActionOptions(russian: russian)
                keyPath = \.doubleTapAction
            case 1851:
                title = russian ? "Формат по умолчанию" : "Default formatting"
                options = forkSendFormattingOptions(russian: russian)
                keyPath = \.defaultSendFormatting
            case 1864:
                title = russian ? "Качество видео по умолчанию" : "Default video quality"
                options = forkVideoQualityOptions(russian: russian)
                keyPath = \.defaultVideoQuality
            case 2462:
                title = russian ? "60 Гц" : "60 Hz"
                options = forkEqualizerGainOptions(russian: russian)
                keyPath = \.equalizerBand60
            case 2463:
                title = russian ? "230 Гц" : "230 Hz"
                options = forkEqualizerGainOptions(russian: russian)
                keyPath = \.equalizerBand230
            case 2464:
                title = russian ? "910 Гц" : "910 Hz"
                options = forkEqualizerGainOptions(russian: russian)
                keyPath = \.equalizerBand910
            case 2465:
                title = russian ? "3,6 кГц" : "3.6 kHz"
                options = forkEqualizerGainOptions(russian: russian)
                keyPath = \.equalizerBand3600
            case 2466:
                title = russian ? "14 кГц" : "14 kHz"
                options = forkEqualizerGainOptions(russian: russian)
                keyPath = \.equalizerBand14000
            case 2442:
                title = russian ? "Голос" : "Voice"
                options = forkVoiceChangerPresetOptions(russian: russian)
                keyPath = \.voiceChangerPreset
            case 2443:
                title = russian ? "Высота голоса" : "Pitch"
                options = forkVoiceChangerPitchOptions(russian: russian)
                keyPath = \.voiceChangerPitch
            case 2444:
                title = russian ? "Реверберация" : "Reverb"
                options = forkVoiceChangerAmountOptions(russian: russian)
                keyPath = \.voiceChangerReverb
            case 2445:
                title = russian ? "Эхо" : "Echo"
                options = forkVoiceChangerAmountOptions(russian: russian)
                keyPath = \.voiceChangerEcho
            default:
                return
            }
            presentPicker(title: title, options: options.map { option in
                (option.0, {
                    updateDisposable.set(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                        var updated = current
                        updated[keyPath: keyPath] = option.1
                        return updated
                    }.start())
                })
            }, selected: options.first(where: { $0.1 == context.sharedContext.immediateForkExtrasSettings[keyPath: keyPath] })?.0 ?? "")
        }
    )

    let previewSize: Signal<CGFloat, NoError> = (focus == .tabBar || focus == .tabSearch) ? systemBodyFontSize() : .single(17.0)
    let signal = combineLatest(
        previewSize,
        context.sharedContext.presentationData,
        forkExtrasSettings(accountManager: context.sharedContext.accountManager),
        context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings, ApplicationSpecificSharedDataKeys.callListSettings, ApplicationSpecificSharedDataKeys.mediaInputSettings]),
        combineLatest(simpleMode.get(), importantShelf.get())
    )
    |> deliverOnMainQueue
    |> map { contentSize, presentationData, settings, sharedData, localPreferences -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let (simpleMode, importantShelf) = localPreferences
        let proxySettings = sharedData.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? .defaultSettings
        // The Network page shows how the app connects: the active proxy's kind and host (no secret, no password).
        let connectionSummary: (viaProxy: Bool, detail: String)
        if let server = proxySettings.effectiveActiveServer {
            let kind: String
            switch server.connection {
            case .socks5:
                kind = "SOCKS5"
            case .mtp:
                kind = "MTProto"
            case .web:
                kind = "WEB"
            case .vless:
                kind = "VLESS"
            }
            connectionSummary = (true, "\(kind) · \(server.host)")
        } else {
            connectionSummary = (false, ForkPresentationLanguage.prefersRussianStrings ? "Без прокси" : "No proxy")
        }
        let entries = forkExtrasControllerEntries(settings: settings, autoFetchPublicMtProxy: proxySettings.autoFetchPublicMtProxy, showCallsTab: (sharedData.entries[ApplicationSpecificSharedDataKeys.callListSettings]?.get(CallListSettings.self) ?? .defaultSettings).showTab, mediaInputSettings: sharedData.entries[ApplicationSpecificSharedDataKeys.mediaInputSettings]?.get(MediaInputSettings.self) ?? .defaultSettings, focus: focus, contentSize: contentSize, accountPeerId: context.account.peerId.toInt64(), accountRecordId: context.account.id.int64, connectionSummary: connectionSummary, simpleMode: simpleMode, importantShelf: importantShelf)
        let focusedSection: ItemListSectionId?
        switch focus {
        case .messageSaving:
            focusedSection = ForkExtrasSection.messageSaving.rawValue
        case .messageFilters:
            focusedSection = ForkExtrasSection.messageFilters.rawValue
        default:
            focusedSection = nil
        }
        let initialScrollToItem: ListViewScrollToItem?
        let scrollTarget = focusItemId.flatMap { ForkExtrasSearchVisibility(settings: settings).visibleTarget(for: $0, isPad: UIDevice.current.userInterfaceIdiom == .pad) }
        if let scrollTarget, let index = entries.firstIndex(where: { $0.stableId == scrollTarget }) {
            initialScrollToItem = ListViewScrollToItem(index: index, position: .top(0.0), animated: false, curve: .Default(duration: 0.0), directionHint: .Down)
        } else if let focusedSection, let index = entries.firstIndex(where: { $0.section == focusedSection }) {
            initialScrollToItem = ListViewScrollToItem(index: index, position: .top(0.0), animated: false, curve: .Default(duration: 0.0), directionHint: .Down)
        } else {
            initialScrollToItem = nil
        }
        let shortcut: ItemListNavigationButton?
        if focus == .messageSending {
            let ru = ForkPresentationLanguage.prefersRussianStrings
            shortcut = ItemListNavigationButton(content: .text(ru ? "Вложения" : "Attachments"), style: .regular, enabled: true, action: {
                let key = BananaAttachmentPreference.key(accountId: context.account.id.int64)
                let saved = UserDefaults.standard.string(forKey: key) ?? ""
                let choices: [(String, String)] = [
                    ("", ru ? "По умолчанию" : "Default"),
                    ("file", ru ? "Файл" : "File"),
                    ("audio", ru ? "Аудио" : "Audio"),
                    ("location", ru ? "Геопозиция" : "Location"),
                    ("contact", ru ? "Контакт" : "Contact"),
                    ("poll", ru ? "Опрос" : "Poll"),
                    ("todo", ru ? "Список дел" : "Checklist")
                ]
                pushControllerImpl?(forkChoiceController(context: context, title: ru ? "После галереи" : "After Gallery", options: choices.map { $0.1 }, selectedIndex: choices.firstIndex(where: { $0.0 == saved }) ?? 0, select: { index in
                    guard choices.indices.contains(index) else { return }
                    UserDefaults.standard.set(choices[index].0, forKey: key)
                }))
            })
        } else if focus == .top {
            shortcut = ItemListNavigationButton(content: .text(ForkPresentationLanguage.prefersRussianStrings ? "Избранное" : "Favorites"), style: .regular, enabled: true, action: {
                let sheet = ActionSheetController(presentationData: presentationData)
                let rows = forkExtrasSearchableRows(visibility: ForkExtrasSearchVisibility(settings: context.sharedContext.immediateForkExtrasSettings), isPad: UIDevice.current.userInterfaceIdiom == .pad)
                var items: [ActionSheetItem] = []
                for id in BananaFavoriteSettings.ids(context) {
                    guard let row = rows.first(where: { $0.id == id }) else { continue }
                    items.append(ActionSheetButtonItem(title: row.title, action: { [weak sheet] in
                        sheet?.dismissAnimated()
                        pushControllerImpl?(forkExtrasController(context: context, focus: row.focus, focusItemId: id))
                    }))
                }
                if items.isEmpty {
                    items.append(ActionSheetTextItem(title: ForkPresentationLanguage.prefersRussianStrings ? "Удерживайте название настройки BananaGram, чтобы добавить её в избранное." : "Touch and hold a BananaGram setting to add it to Favorites."))
                }
                sheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
                    ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in sheet?.dismissAnimated() })
                ])])
                presentControllerImpl?(sheet)
            })
        } else {
            shortcut = nil
        }
        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(focus.title),
            leftNavigationButton: nil,
            rightNavigationButton: shortcut,
            backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back)
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: entries,
            style: .blocks,
            initialScrollToItem: initialScrollToItem
        )
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    let linkGesture = BananaSettingsLinkGesture(controller: controller, context: context, focus: focus)
    controller.afterTransactionCompleted = {
        // The callback owns its gesture target; the target only weakly references the controller.
        linkGesture.highlight(id: focusItemId.flatMap { ForkExtrasSearchVisibility(settings: context.sharedContext.immediateForkExtrasSettings).visibleTarget(for: $0, isPad: UIDevice.current.userInterfaceIdiom == .pad) })
    }
    presentControllerImpl = { [weak controller] presented in
        controller?.present(presented, in: .window(.root))
    }
    pushControllerImpl = { [weak controller] next in
        (controller?.navigationController as? NavigationController)?.pushViewController(next)
    }
    return controller
}
