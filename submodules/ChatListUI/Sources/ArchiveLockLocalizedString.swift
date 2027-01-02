import Foundation
import AppBundle
import TelegramUIPreferences

/// Localized Archive-lock copy.
///
/// Telegram's in-app language often differs from the main bundle locale
/// (`NSLocalizedString` stays on English), and from the device language too. Prefer an explicit
/// RU/EN table keyed by the app's own presentation language, then by the device's, then fall back
/// to `en.lproj`.
public enum ArchiveLockLocalizedString {
    private static let translations: [String: [String: String]] = [
        "en": [
            "ArchiveLock.PasswordSection": "PASSWORD",
            "ArchiveLock.StorageError": "Could not save the password change securely. Nothing was changed. Try again.",
            "ArchiveLock.CloseRecovery": "Protected content is still hidden. Try again to return safely to chats.",
            "ArchiveLock.RetryClose": "Try Again",
            "ArchiveLock.LockArchive": "Lock Archive and Saved Messages",
            "ArchiveLock.KeepArchivedPolicy": "Archived chats always stay in the archive and remain muted. This is automatic and cannot be switched off here.",
            "ArchiveLock.LockNow": "Lock Now",
            "ArchiveLock.KeepInArchive": "Stay in Archive",
            "ArchiveLock.Footer": "Archive and Saved Messages are hidden. Tap Settings 10 times to reveal access, then enter the password or use biometrics. Access closes when leaving or backgrounding the app. Archived chats remain muted.",
            "ArchiveLock.EnterTitle": "Archive Password",
            "ArchiveLock.EnterText": "Enter the password to open Archive and Saved Messages",
            "IndividualChatLock.Title": "Locked Chat",
            "IndividualChatLock.Add": "Lock Chat",
            "IndividualChatLock.Remove": "Remove Chat Lock",
            "IndividualChatLock.Prompt": "Enter your password to open this chat.",
            "IndividualChatLock.SetupTitle": "Set Chat Password",
            "IndividualChatLock.SetupPrompt": "This password protects the chats you lock. You can manage it in Archive settings.",
            "ArchiveLock.Unlock": "Unlock",
            "ArchiveLock.PasswordPlaceholder": "Password",
            "ArchiveLock.SetTitle": "Set Archive Password",
            "ArchiveLock.SetText": "Archived chats stay muted and hidden from folders",
            "ArchiveLock.Continue": "Continue",
            "ArchiveLock.ConfirmTitle": "Confirm Password",
            "ArchiveLock.ConfirmText": "Re-enter the Archive password",
            "ArchiveLock.RemoveTitle": "Remove Archive Password",
            "ArchiveLock.RemoveText": "Enter the current password to disable the lock",
            "ArchiveLock.Remove": "Remove",
            "ArchiveLock.IncorrectPassword": "Incorrect password. %d attempts left.",
            "ArchiveLock.PasswordsDoNotMatch": "Passwords did not match. Try again.",
            "ArchiveLock.SetPassword": "Set Archive Password",
            "ArchiveLock.RemovePassword": "Remove Archive Password",
            "ArchiveLock.LockArchiveAction": "Lock Archive",
            "ArchiveLock.ChangePassword": "Change Password",
            "ArchiveLock.ChangeCurrentText": "Enter the current password to change it",
            "ArchiveLock.PasswordChanged": "Archive password changed",
            "ArchiveLock.TooManyAttempts": "Too many incorrect attempts. Try again in %d s.",
            "ArchiveLock.BiometricReason": "Unlock Archive and Saved Messages",
            "ArchiveLock.UseFaceId": "Unlock with Face ID",
            "ArchiveLock.UseTouchId": "Unlock with Touch ID",
            "ArchiveLock.LostTitle": "Archive Password Unavailable",
            "ArchiveLock.LostText": "This build cannot read the saved Archive password (it was stored by a differently signed install). Confirm it is you with the device passcode, then set a new password.",
            "ArchiveLock.LostReset": "Reset Password",
            "ArchiveLock.LostReason": "Reset the Archive password",
            "ArchiveLock.HiddenAccountsHeader": "HIDDEN ACCOUNTS",
            "ArchiveLock.LockTargetsHeader": "WHAT THE PASSWORD LOCKS",
            "ArchiveLock.LockTargetArchive": "Archive",
            "ArchiveLock.LockTargetSavedMessages": "Saved Messages",
            "ArchiveLock.LockTargetsFooter": "Locked items are hidden until you tap Settings 10 times and open only with the password. At least one stays locked.",
            "ArchiveLock.LockLessText": "Enter the password to lock less",
            "ArchiveLock.HiddenAccountsFooter": "Chosen accounts disappear from the account list, and their notifications and calls are hidden. To open one, tap Settings 10 times on this account, then tap the account and enter this Archive password. Everything is hidden again when the app goes to the background.",
            "ArchiveLock.HiddenAccountEnterText": "Enter the Archive password to open the hidden account",
            "ArchiveLock.ShowAccountText": "Enter the Archive password to show this account in the account list again",
            "ArchiveLock.ScreenTitle": "Protected Archive",
            "ArchiveLock.LockedArchiveTitle": "Archive Is Locked",
            "ArchiveLock.LockedSavedTitle": "Saved Messages Are Protected",
            "ArchiveLock.LockedHiddenTitle": "Account Is Hidden",
            "ArchiveLock.LockedSubtitle": "Enter the Archive password to open it",
            "ArchiveLock.LockedFooter": "Leaving the app locks it again.",
            "ArchiveLock.SavedNavigationTitle": "Saved Messages",
            "ArchiveLock.Close": "Close",
            "ArchiveLock.StatusOnTitle": "Protection On",
            "ArchiveLock.StatusOnBoth": "Archive and Saved Messages are protected",
            "ArchiveLock.StatusOnArchive": "The Archive is protected",
            "ArchiveLock.StatusOnSaved": "Saved Messages are protected",
            "ArchiveLock.StatusOffTitle": "Protection Off",
            "ArchiveLock.StatusOffText": "Archive and Saved Messages open without a password",
            "ArchiveLock.SettingsHeader": "SETTINGS",
            "ArchiveLock.ScopeRow": "What to Protect",
            "ArchiveLock.ScopeCountBoth": "2 items",
            "ArchiveLock.HiddenAccountsRow": "Hidden Accounts",
            "ArchiveLock.HiddenAccountsNone": "None",
            "ArchiveLock.OpenArchive": "Open Archive",
            "ArchiveLock.QuickHeader": "QUICK ACTIONS",
            "ArchiveLock.QuickFooter": "Unlocking needs the password or Face ID; protection resumes when the app goes to the background.",
            "ArchiveLock.ScopeTitle": "What to Protect",
            "ArchiveLock.ScopeIntro": "Choose what the Archive password closes. At least one stays protected.",
            "ArchiveLock.ScopeHeader": "SECTIONS",
            "ArchiveLock.ScopeArchive": "Chat Archive",
            "ArchiveLock.ScopeConfirmTitle": "Confirmation Required",
            "ArchiveLock.ScopeConfirmText": "Turning protection off for a section asks for the owner's password.",
            "ArchiveLock.HiddenIntro": "Hidden accounts do not appear in the account switcher, search or system suggestions.",
            "ArchiveLock.HiddenAccountsListHeader": "ACCOUNTS",
            "ArchiveLock.ProtectionHeader": "PROTECTION",
            "ArchiveLock.ChangeArchivePassword": "Change Archive Password",
            "ArchiveLock.PasswordOffHeader": "PASSWORD",
        ],
        "ru": [
            "ArchiveLock.PasswordSection": "ПАРОЛЬ",
            "ArchiveLock.StorageError": "Не удалось безопасно сохранить изменение пароля. Ничего не изменено. Попробуйте ещё раз.",
            "ArchiveLock.CloseRecovery": "Защищённые данные остаются скрыты. Повторите попытку, чтобы безопасно вернуться к чатам.",
            "ArchiveLock.RetryClose": "Повторить",
            "ArchiveLock.LockArchive": "Блокировать архив и «Избранное»",
            "ArchiveLock.KeepArchivedPolicy": "Архивированные чаты всегда остаются в архиве и без звука. Это происходит автоматически и не отключается здесь.",
            "ArchiveLock.LockNow": "Заблокировать сейчас",
            "ArchiveLock.KeepInArchive": "Оставаться в архиве",
            "ArchiveLock.Footer": "Архив и «Избранное» скрыты. Нажмите «Настройки» 10 раз, чтобы показать вход, затем введите пароль или используйте биометрию. При выходе или сворачивании приложения доступ закрывается. Архивированные чаты остаются без звука.",
            "ArchiveLock.EnterTitle": "Пароль архива",
            "ArchiveLock.EnterText": "Введите пароль, чтобы открыть архив и «Избранное»",
            "IndividualChatLock.Title": "Чат заблокирован",
            "IndividualChatLock.Add": "Заблокировать чат",
            "IndividualChatLock.Remove": "Снять блокировку чата",
            "IndividualChatLock.Prompt": "Введите пароль, чтобы открыть этот чат.",
            "IndividualChatLock.SetupTitle": "Установить пароль для чатов",
            "IndividualChatLock.SetupPrompt": "Пароль защищает заблокированные чаты. Изменить его можно в настройках архива.",
            "ArchiveLock.Unlock": "Разблокировать",
            "ArchiveLock.PasswordPlaceholder": "Пароль",
            "ArchiveLock.SetTitle": "Задать пароль архива",
            "ArchiveLock.SetText": "Архивированные чаты остаются без звука и скрыты из папок",
            "ArchiveLock.Continue": "Продолжить",
            "ArchiveLock.ConfirmTitle": "Подтвердите пароль",
            "ArchiveLock.ConfirmText": "Введите пароль архива ещё раз",
            "ArchiveLock.RemoveTitle": "Удалить пароль архива",
            "ArchiveLock.RemoveText": "Введите текущий пароль, чтобы отключить блокировку",
            "ArchiveLock.Remove": "Удалить",
            "ArchiveLock.IncorrectPassword": "Неверный пароль. Осталось попыток: %d.",
            "ArchiveLock.PasswordsDoNotMatch": "Пароли не совпадают. Попробуйте снова.",
            "ArchiveLock.SetPassword": "Задать пароль архива",
            "ArchiveLock.RemovePassword": "Удалить пароль архива",
            "ArchiveLock.LockArchiveAction": "Заблокировать архив",
            "ArchiveLock.ChangePassword": "Изменить пароль",
            "ArchiveLock.ChangeCurrentText": "Введите текущий пароль, чтобы изменить его",
            "ArchiveLock.PasswordChanged": "Пароль архива изменён",
            "ArchiveLock.TooManyAttempts": "Слишком много неверных попыток. Повторите через %d с.",
            "ArchiveLock.BiometricReason": "Разблокировать архив и «Избранное»",
            "ArchiveLock.UseFaceId": "Разблокировать Face ID",
            "ArchiveLock.UseTouchId": "Разблокировать Touch ID",
            "ArchiveLock.LostTitle": "Пароль архива недоступен",
            "ArchiveLock.LostText": "Эта сборка не может прочитать сохранённый пароль архива: его записала установка с другой подписью. Подтвердите, что это вы, код-паролем устройства и задайте новый пароль.",
            "ArchiveLock.LostReset": "Сбросить пароль",
            "ArchiveLock.LostReason": "Сброс пароля архива",
            "ArchiveLock.HiddenAccountsHeader": "СКРЫТЫЕ АККАУНТЫ",
            "ArchiveLock.LockTargetsHeader": "ЧТО БЛОКИРОВАТЬ",
            "ArchiveLock.LockTargetArchive": "Архив",
            "ArchiveLock.LockTargetSavedMessages": "Избранное",
            "ArchiveLock.LockTargetsFooter": "Заблокированное скрыто, пока не нажмёте «Настройки» 10 раз, и открывается только по паролю. Хотя бы одно остаётся заблокированным.",
            "ArchiveLock.LockLessText": "Введите пароль, чтобы блокировать меньше",
            "ArchiveLock.HiddenAccountsFooter": "Выбранных аккаунтов нет в списке аккаунтов, их уведомления и звонки скрыты. Чтобы открыть такой аккаунт, нажмите «Настройки» 10 раз на этом аккаунте, затем нажмите на нужный аккаунт и введите этот пароль архива. При сворачивании приложения всё снова скрывается.",
            "ArchiveLock.HiddenAccountEnterText": "Введите пароль архива, чтобы открыть скрытый аккаунт",
            "ArchiveLock.ShowAccountText": "Введите пароль архива, чтобы снова показывать этот аккаунт в списке аккаунтов",
            "ArchiveLock.ScreenTitle": "Защищённый архив",
            "ArchiveLock.LockedArchiveTitle": "Архив заблокирован",
            "ArchiveLock.LockedSavedTitle": "Избранное защищено",
            "ArchiveLock.LockedHiddenTitle": "Аккаунт скрыт",
            "ArchiveLock.LockedSubtitle": "Для открытия потребуется пароль архива",
            "ArchiveLock.LockedFooter": "Выход из приложения снова заблокирует доступ.",
            "ArchiveLock.SavedNavigationTitle": "Избранное",
            "ArchiveLock.Close": "Закрыть",
            "ArchiveLock.StatusOnTitle": "Защита активна",
            "ArchiveLock.StatusOnBoth": "Архив и «Избранное» защищены",
            "ArchiveLock.StatusOnArchive": "Архив защищён",
            "ArchiveLock.StatusOnSaved": "«Избранное» защищено",
            "ArchiveLock.StatusOffTitle": "Защита выключена",
            "ArchiveLock.StatusOffText": "Архив и «Избранное» открываются без пароля",
            "ArchiveLock.SettingsHeader": "НАСТРОЙКИ",
            "ArchiveLock.ScopeRow": "Что защищать",
            "ArchiveLock.ScopeCountBoth": "2 объекта",
            "ArchiveLock.HiddenAccountsRow": "Скрытые аккаунты",
            "ArchiveLock.HiddenAccountsNone": "Нет",
            "ArchiveLock.OpenArchive": "Открыть архив",
            "ArchiveLock.QuickHeader": "БЫСТРЫЕ ДЕЙСТВИЯ",
            "ArchiveLock.QuickFooter": "Разблокировка требует пароль или Face ID; после ухода в фон защита возобновляется.",
            "ArchiveLock.ScopeTitle": "Что защищать",
            "ArchiveLock.ScopeIntro": "Выберите разделы, которые необходимо закрыть паролем архива. Хотя бы один должен остаться.",
            "ArchiveLock.ScopeHeader": "РАЗДЕЛЫ",
            "ArchiveLock.ScopeArchive": "Архив чатов",
            "ArchiveLock.ScopeConfirmTitle": "Настройка требует подтверждения",
            "ArchiveLock.ScopeConfirmText": "Отключение защиты одного раздела запрашивает пароль владельца.",
            "ArchiveLock.HiddenIntro": "Скрытые аккаунты не отображаются в обычных переключателях, поиске и системных подсказках.",
            "ArchiveLock.HiddenAccountsListHeader": "УЧЁТНЫЕ ЗАПИСИ",
            "ArchiveLock.ProtectionHeader": "ЗАЩИТА",
            "ArchiveLock.ChangeArchivePassword": "Сменить пароль архива",
            "ArchiveLock.PasswordOffHeader": "ПАРОЛЬ",
        ],
    ]
    
    private static func languageCode() -> String {
        // Use the same app-language fallback as the other fork menus. An
        // unsupported app language must not fall back to a different device language.
        return ForkPresentationLanguage.prefersRussianStrings ? "ru" : "en"
    }
    
    public static func string(forKey key: String) -> String {
        let code = languageCode()
        if let value = translations[code]?[key] {
            return value
        }
        if let value = translations["en"]?[key] {
            return value
        }
        let bundle = getAppBundle()
        let value = NSLocalizedString(key, tableName: "Localizable", bundle: bundle, value: "", comment: "")
        if !value.isEmpty && value != key {
            return value
        }
        if let path = bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "en"),
           let dict = NSDictionary(contentsOfFile: path) as? [String: String],
           let english = dict[key] {
            return english
        }
        return key
    }
    
    public static var keepArchivedPolicy: String { string(forKey: "ArchiveLock.KeepArchivedPolicy") }
    public static var keepInArchive: String { string(forKey: "ArchiveLock.KeepInArchive") }
    public static var passwordSection: String { string(forKey: "ArchiveLock.PasswordSection") }
    public static var storageError: String { string(forKey: "ArchiveLock.StorageError") }
    public static var closeRecovery: String { string(forKey: "ArchiveLock.CloseRecovery") }
    public static var retryClose: String { string(forKey: "ArchiveLock.RetryClose") }
    public static var lockArchive: String { string(forKey: "ArchiveLock.LockArchive") }
    public static var lockNow: String { string(forKey: "ArchiveLock.LockNow") }
    public static var screenTitle: String { string(forKey: "ArchiveLock.ScreenTitle") }
    public static var lockedArchiveTitle: String { string(forKey: "ArchiveLock.LockedArchiveTitle") }
    public static var lockedSavedTitle: String { string(forKey: "ArchiveLock.LockedSavedTitle") }
    public static var lockedHiddenTitle: String { string(forKey: "ArchiveLock.LockedHiddenTitle") }
    public static var lockedSubtitle: String { string(forKey: "ArchiveLock.LockedSubtitle") }
    public static var lockedFooter: String { string(forKey: "ArchiveLock.LockedFooter") }
    public static var savedNavigationTitle: String { string(forKey: "ArchiveLock.SavedNavigationTitle") }
    public static var close: String { string(forKey: "ArchiveLock.Close") }
    public static var statusOnTitle: String { string(forKey: "ArchiveLock.StatusOnTitle") }
    public static var statusOnBoth: String { string(forKey: "ArchiveLock.StatusOnBoth") }
    public static var statusOnArchive: String { string(forKey: "ArchiveLock.StatusOnArchive") }
    public static var statusOnSaved: String { string(forKey: "ArchiveLock.StatusOnSaved") }
    public static var statusOffTitle: String { string(forKey: "ArchiveLock.StatusOffTitle") }
    public static var statusOffText: String { string(forKey: "ArchiveLock.StatusOffText") }
    public static var settingsHeader: String { string(forKey: "ArchiveLock.SettingsHeader") }
    public static var scopeRow: String { string(forKey: "ArchiveLock.ScopeRow") }
    public static var scopeCountBoth: String { string(forKey: "ArchiveLock.ScopeCountBoth") }
    public static var hiddenAccountsRow: String { string(forKey: "ArchiveLock.HiddenAccountsRow") }
    public static var hiddenAccountsNone: String { string(forKey: "ArchiveLock.HiddenAccountsNone") }
    public static var openArchive: String { string(forKey: "ArchiveLock.OpenArchive") }
    public static var quickHeader: String { string(forKey: "ArchiveLock.QuickHeader") }
    public static var quickFooter: String { string(forKey: "ArchiveLock.QuickFooter") }
    public static var scopeTitle: String { string(forKey: "ArchiveLock.ScopeTitle") }
    public static var scopeIntro: String { string(forKey: "ArchiveLock.ScopeIntro") }
    public static var scopeHeader: String { string(forKey: "ArchiveLock.ScopeHeader") }
    public static var scopeArchive: String { string(forKey: "ArchiveLock.ScopeArchive") }
    public static var scopeConfirmTitle: String { string(forKey: "ArchiveLock.ScopeConfirmTitle") }
    public static var scopeConfirmText: String { string(forKey: "ArchiveLock.ScopeConfirmText") }
    public static var hiddenIntro: String { string(forKey: "ArchiveLock.HiddenIntro") }
    public static var hiddenAccountsListHeader: String { string(forKey: "ArchiveLock.HiddenAccountsListHeader") }
    public static var protectionHeader: String { string(forKey: "ArchiveLock.ProtectionHeader") }
    public static var changeArchivePassword: String { string(forKey: "ArchiveLock.ChangeArchivePassword") }
    public static var passwordOffHeader: String { string(forKey: "ArchiveLock.PasswordOffHeader") }
    public static var footer: String { string(forKey: "ArchiveLock.Footer") }
    public static var hiddenAccountsHeader: String { string(forKey: "ArchiveLock.HiddenAccountsHeader") }
    public static var lockTargetsHeader: String { string(forKey: "ArchiveLock.LockTargetsHeader") }
    public static var lockTargetArchive: String { string(forKey: "ArchiveLock.LockTargetArchive") }
    public static var lockTargetSavedMessages: String { string(forKey: "ArchiveLock.LockTargetSavedMessages") }
    public static var lockTargetsFooter: String { string(forKey: "ArchiveLock.LockTargetsFooter") }
    public static var lockLessText: String { string(forKey: "ArchiveLock.LockLessText") }
    public static var hiddenAccountsFooter: String { string(forKey: "ArchiveLock.HiddenAccountsFooter") }
    public static var hiddenAccountEnterText: String { string(forKey: "ArchiveLock.HiddenAccountEnterText") }
    public static var showAccountText: String { string(forKey: "ArchiveLock.ShowAccountText") }
    public static var enterTitle: String { string(forKey: "ArchiveLock.EnterTitle") }
    public static var enterText: String { string(forKey: "ArchiveLock.EnterText") }
    static var individualChatTitle: String { string(forKey: "IndividualChatLock.Title") }
    static var individualChatAdd: String { string(forKey: "IndividualChatLock.Add") }
    static var individualChatRemove: String { string(forKey: "IndividualChatLock.Remove") }
    static var individualChatPrompt: String { string(forKey: "IndividualChatLock.Prompt") }
    static var individualChatSetupTitle: String { string(forKey: "IndividualChatLock.SetupTitle") }
    static var individualChatSetupPrompt: String { string(forKey: "IndividualChatLock.SetupPrompt") }
    public static var unlock: String { string(forKey: "ArchiveLock.Unlock") }
    public static var passwordPlaceholder: String { string(forKey: "ArchiveLock.PasswordPlaceholder") }
    public static var setTitle: String { string(forKey: "ArchiveLock.SetTitle") }
    public static var setText: String { string(forKey: "ArchiveLock.SetText") }
    public static var continueAction: String { string(forKey: "ArchiveLock.Continue") }
    public static var confirmTitle: String { string(forKey: "ArchiveLock.ConfirmTitle") }
    public static var confirmText: String { string(forKey: "ArchiveLock.ConfirmText") }
    public static var removeTitle: String { string(forKey: "ArchiveLock.RemoveTitle") }
    public static var removeText: String { string(forKey: "ArchiveLock.RemoveText") }
    public static var remove: String { string(forKey: "ArchiveLock.Remove") }
    public static var setPassword: String { string(forKey: "ArchiveLock.SetPassword") }
    public static var removePassword: String { string(forKey: "ArchiveLock.RemovePassword") }
    public static var lockArchiveAction: String { string(forKey: "ArchiveLock.LockArchiveAction") }
    public static var changePassword: String { string(forKey: "ArchiveLock.ChangePassword") }
    public static var changeCurrentText: String { string(forKey: "ArchiveLock.ChangeCurrentText") }
    public static var passwordChanged: String { string(forKey: "ArchiveLock.PasswordChanged") }
    public static var biometricReason: String { string(forKey: "ArchiveLock.BiometricReason") }
    public static var useFaceId: String { string(forKey: "ArchiveLock.UseFaceId") }
    public static var useTouchId: String { string(forKey: "ArchiveLock.UseTouchId") }
    public static var lostTitle: String { string(forKey: "ArchiveLock.LostTitle") }
    public static var lostText: String { string(forKey: "ArchiveLock.LostText") }
    public static var lostReset: String { string(forKey: "ArchiveLock.LostReset") }
    public static var lostReason: String { string(forKey: "ArchiveLock.LostReason") }

    public static func incorrectPassword(attemptsLeft: Int) -> String {
        return String(format: string(forKey: "ArchiveLock.IncorrectPassword"), attemptsLeft)
    }

    public static func tooManyAttempts(seconds: Int) -> String {
        return String(format: string(forKey: "ArchiveLock.TooManyAttempts"), seconds)
    }

    public static var passwordsDoNotMatch: String { string(forKey: "ArchiveLock.PasswordsDoNotMatch") }
}
