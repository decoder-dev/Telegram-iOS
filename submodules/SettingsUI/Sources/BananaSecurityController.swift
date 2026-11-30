import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext

/// BananaGram → Security: switches that stop the steps accounts are stolen through (a login QR passed off as a "vote",
/// the login code typed into a site, a bot or a mini app, the phone number handed to a bot, phishing links, fake
/// "Telegram support"), and the state of the two defences Telegram itself has (two-step verification, sessions).
public enum BananaSecurityStrings {
    private static var ru: Bool {
        return ForkPresentationLanguage.prefersRussianStrings
    }

    static var title: String { ru ? "Защита" : "Protection" }
    static var hubLabel: String { ru ? "Защита от угона" : "Takeover protection" }
    static var screenTitle: String { ru ? "Защита BananaGram" : "BananaGram Protection" }
    static var statusHeader: String { ru ? "АККАУНТ" : "ACCOUNT" }
    static var twoStep: String { ru ? "Двухэтапная проверка" : "Two-Step Verification" }
    static var twoStepOn: String { ru ? "Включена" : "On" }
    static var twoStepOff: String { ru ? "Выключена" : "Off" }
    static var sessions: String { ru ? "Активные сессии" : "Active Sessions" }
    static var statusFooter: String {
        ru ? "Без облачного пароля один украденный код отдаёт аккаунт целиком, и угонщик ставит свой пароль. Включите его и проверяйте список сеансов: незнакомый сеанс завершайте сразу."
           : "Without a cloud password one stolen code gives the whole account away, and the thief sets a password of their own. Turn it on and check your sessions: end any you do not recognise at once."
    }
    // One short line per switch (Apple HIG: concise rows); why each matters is in the footer.
    static var protectionsHeader: String { ru ? "ЗАЩИТА ОТ ОБМАНА" : "SCAM PROTECTION" }
    static var blockQrLogin: String { ru ? "Запретить QR-вход" : "Block QR Login" }
    static var blockQrLoginText: String {
        ru ? "Сканер QR не подключит чужое устройство."
           : "The QR scanner won't sign in another device."
    }
    static var guardLoginCodes: String { ru ? "Защитить код входа" : "Protect Login Code" }
    static var guardLoginCodesText: String {
        ru ? "Сообщение со свежим кодом входа не отправится."
           : "A message with a fresh login code won't be sent."
    }
    static var blockPhoneSharing: String { ru ? "Не передавать мой номер" : "Don't Share My Number" }
    static var blockPhoneSharingText: String {
        ru ? "Кнопка «Поделиться номером» не отдаст номер."
           : "Share My Number buttons won't send your number."
    }
    static var warnMiniApps: String { ru ? "Предупреждать в Mini Apps" : "Warn in Mini Apps" }
    static var warnMiniAppsText: String {
        ru ? "Напомнит не вводить код и пароль."
           : "A reminder never to enter a code or password."
    }
    static var confirmExternalLinks: String { ru ? "Подтверждать ссылки" : "Confirm Links" }
    static var confirmExternalLinksText: String {
        ru ? "Покажет настоящий адрес сайта перед переходом."
           : "Shows a site's real address before it opens."
    }
    static var flagFakeSupport: String { ru ? "Предупреждать о поддержке" : "Warn About Fake Support" }
    static var flagFakeSupportText: String {
        ru ? "Предупредит в чате «поддержки» без галочки."
           : "Warns in unverified “support” chats."
    }
    static var protectionsFooter: String {
        ru ? "Telegram никогда не просит код, пароль, номер или скан QR в чате, на сайте или в боте. Любая такая просьба — попытка угона."
           : "Telegram never asks for a code, a password, your number or a QR scan in a chat, on a site or in a bot. Any such request is a takeover attempt."
    }
    static var lockHeader: String { ru ? "ЕСЛИ ТЕЛЕФОН ОТНИМУТ" : "IF YOUR PHONE IS TAKEN" }
    static var panicShake: String { ru ? "Блокировка встряхиванием" : "Shake to Lock" }
    static var panicShakeText: String {
        ru ? "Три встряхивания заблокируют приложение и спрячут скрытые аккаунты."
           : "Three shakes lock the app and hide hidden accounts."
    }
    static var lockFooter: String {
        ru ? "Код под принуждением открывает приложение как обычно, но сначала прячет или удаляет то, что вы выбрали. Встряхивание только блокирует, ничего не удаляя."
           : "The duress passcode opens the app as usual, but first hides or removes what you chose. Shaking only locks; nothing is deleted."
    }

    public static var blockedTitle: String { ru ? "Заблокировано" : "Blocked" }
    public static var openSettings: String { ru ? "Настройки безопасности" : "Security Settings" }
    public static var qrLoginBlocked: String {
        ru ? "Вход по QR-коду запрещён в BananaGram → Защита. Если кто-то просит отсканировать QR для «голосования» или «проверки», это угон аккаунта."
           : "QR code login is blocked in BananaGram → Protection. Anyone asking you to scan a QR to \"vote\" or \"verify\" is stealing the account."
    }
    public static var loginCodeBlocked: String {
        ru ? "В сообщении код входа в Telegram. Его не отправляют никому, даже «поддержке»: с ним заходят в ваш аккаунт."
           : "This message holds your Telegram login code. It is never sent to anyone, not even \"support\": it signs into your account."
    }
    public static var phoneSharingBlocked: String {
        ru ? "Отправка своего номера запрещена в BananaGram → Защита. Номер просят, чтобы начать вход в ваш аккаунт."
           : "Sharing your number is blocked in BananaGram → Protection. The number is asked for to start a login to your account."
    }
    public static var miniAppWarningTitle: String { ru ? "Мини-приложение" : "Mini App" }
    public static func miniAppWarning(name: String) -> String {
        return ru ? "«\(name)» — стороннее приложение. Никогда не вводите в нём код из Telegram, облачный пароль или номер: так угоняют аккаунты."
                  : "\"\(name)\" is a third-party app. Never enter a Telegram code, your cloud password or your number in it: that is how accounts are stolen."
    }
    public static var fakeSupportTitle: String { ru ? "Осторожно" : "Be Careful" }
    public static func fakeSupportWarning(name: String) -> String {
        return ru ? "«\(name)» — не официальный аккаунт Telegram: у него нет отметки проверки. Настоящая поддержка не пишет первой и не просит коды, пароли и номер."
                  : "\"\(name)\" is not an official Telegram account: it is not verified. Real support never writes first and never asks for codes, passwords or your number."
    }
}

/// A name that pretends to be Telegram staff: the account is a user, not verified, not Telegram's service account, and
/// its name contains one of the words such accounts use.
public func bananaSecurityLooksLikeFakeSupport(peer: EnginePeer) -> Bool {
    guard case let .user(user) = peer, !peer.isVerified, user.id.id._internalGetInt64Value() != 777000 else {
        return false
    }
    let name = "\(user.firstName ?? "") \(user.lastName ?? "") \(user.addressName ?? "")".lowercased()
    let markers = ["telegram", "телеграм", "безопасност", "security", "support", "поддержк", "служба", "модерац", "moderat", "verification", "верификац", "notification", "уведомлен"]
    return markers.contains(where: { name.contains($0) })
}

/// A message text holding a login code: 5 or 6 digits in a row, compared with the codes Telegram's service account sent
/// in the last 15 minutes.
public func bananaSecurityTextContainsLoginCode(_ text: String, codes: Set<String>) -> Bool {
    if codes.isEmpty {
        return false
    }
    let digitsOnly = text.filter { $0.isNumber }
    for code in codes where text.contains(code) || digitsOnly.contains(code) {
        return true
    }
    return false
}

/// The login codes in a service message ("Login code: 12345", "Код для входа в Telegram: 12345").
public func bananaSecurityLoginCodes(inServiceText text: String) -> Set<String> {
    var result = Set<String>()
    var current = ""
    for character in text + " " {
        if character.isASCII && character.isNumber {
            current.append(character)
        } else {
            if current.count == 5 || current.count == 6 {
                result.insert(current)
            }
            current = ""
        }
    }
    return result
}

/// The alert shown instead of something Security forbids, with a way to its settings.
public func bananaSecurityBlockedController(context: AccountContext, text: String, openSettings: (() -> Void)?) -> ViewController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    var actions: [TextAlertAction] = []
    if let openSettings {
        actions.append(TextAlertAction(type: .genericAction, title: BananaSecurityStrings.openSettings, action: {
            openSettings()
        }))
    }
    actions.append(TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {}))
    return textAlertController(context: context, title: BananaSecurityStrings.blockedTitle, text: text, actions: actions)
}

private final class BananaSecurityArguments {
    let update: (WritableKeyPath<ForkExtrasSettings, Bool>, Bool) -> Void
    let openTwoStep: () -> Void
    let openSessions: () -> Void
    let openDuressPasscode: () -> Void

    init(update: @escaping (WritableKeyPath<ForkExtrasSettings, Bool>, Bool) -> Void, openTwoStep: @escaping () -> Void, openSessions: @escaping () -> Void, openDuressPasscode: @escaping () -> Void) {
        self.update = update
        self.openTwoStep = openTwoStep
        self.openSessions = openSessions
        self.openDuressPasscode = openDuressPasscode
    }
}

private enum BananaSecuritySection: Int32 {
    case protections
    case status
    case lock
}

private enum BananaSecurityEntry: ItemListNodeEntry {
    case statusHeader
    case twoStep(Bool?)
    case sessions(Int?)
    case statusFooter
    case protectionsHeader
    case toggle(id: Int32, title: String, text: String, value: Bool, keyPath: WritableKeyPath<ForkExtrasSettings, Bool>)
    case protectionsFooter
    case lockHeader
    case duressPasscode(Bool)
    case panicShake(Bool)
    case lockFooter

    var section: ItemListSectionId {
        switch self {
        case .statusHeader, .twoStep, .sessions, .statusFooter:
            return BananaSecuritySection.status.rawValue
        case .protectionsHeader, .toggle, .protectionsFooter:
            return BananaSecuritySection.protections.rawValue
        case .lockHeader, .duressPasscode, .panicShake, .lockFooter:
            return BananaSecuritySection.lock.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .protectionsHeader:
            return 0
        case let .toggle(id, _, _, _, _):
            return 10 + id
        case .protectionsFooter:
            return 100
        case .lockHeader:
            return 200
        case .duressPasscode:
            return 201
        case .panicShake:
            return 202
        case .lockFooter:
            return 203
        case .statusHeader:
            return 1000
        case .twoStep:
            return 1001
        case .sessions:
            return 1002
        case .statusFooter:
            return 1003
        }
    }

    static func ==(lhs: BananaSecurityEntry, rhs: BananaSecurityEntry) -> Bool {
        switch (lhs, rhs) {
        case (.statusHeader, .statusHeader), (.statusFooter, .statusFooter), (.protectionsHeader, .protectionsHeader), (.protectionsFooter, .protectionsFooter), (.lockHeader, .lockHeader), (.lockFooter, .lockFooter):
            return true
        case let (.duressPasscode(l), .duressPasscode(r)):
            return l == r
        case let (.panicShake(l), .panicShake(r)):
            return l == r
        case let (.twoStep(l), .twoStep(r)):
            return l == r
        case let (.sessions(l), .sessions(r)):
            return l == r
        case let (.toggle(lid, ltitle, ltext, lvalue, _), .toggle(rid, rtitle, rtext, rvalue, _)):
            return lid == rid && ltitle == rtitle && ltext == rtext && lvalue == rvalue
        default:
            return false
        }
    }

    static func <(lhs: BananaSecurityEntry, rhs: BananaSecurityEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! BananaSecurityArguments
        switch self {
        case .statusHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: BananaSecurityStrings.statusHeader, sectionId: self.section)
        case let .twoStep(value):
            let label: String
            if let value {
                label = value ? BananaSecurityStrings.twoStepOn : BananaSecurityStrings.twoStepOff
            } else {
                label = ""
            }
            // Off is the one state worth noticing: it is drawn as a red badge.
            let labelStyle: ItemListDisclosureLabelStyle
            if value == false {
                labelStyle = .badge(presentationData.theme.list.itemDestructiveColor)
            } else {
                labelStyle = .text
            }
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .legacy, title: BananaSecurityStrings.twoStep, label: label, labelStyle: labelStyle, sectionId: self.section, style: .blocks, action: {
                arguments.openTwoStep()
            })
        case let .sessions(count):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .legacy, title: BananaSecurityStrings.sessions, label: count.flatMap { "\($0)" } ?? "", sectionId: self.section, style: .blocks, action: {
                arguments.openSessions()
            })
        case .statusFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(BananaSecurityStrings.statusFooter), sectionId: self.section)
        case .protectionsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: BananaSecurityStrings.protectionsHeader, sectionId: self.section)
        case let .toggle(_, title, text, value, keyPath):
            // Switches inside a page carry no icons (iOS Settings): the title and its one-line explanation say it all.
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .legacy, title: title, text: text, value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update(keyPath, value)
            })
        case .protectionsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(BananaSecurityStrings.protectionsFooter), sectionId: self.section)
        case .lockHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: BananaSecurityStrings.lockHeader, sectionId: self.section)
        case let .duressPasscode(isSet):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .legacy, title: DuressPasscodeStrings.title, label: isSet ? DuressPasscodeStrings.on : DuressPasscodeStrings.off, sectionId: self.section, style: .blocks, action: {
                arguments.openDuressPasscode()
            })
        case let .panicShake(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .legacy, title: BananaSecurityStrings.panicShake, text: BananaSecurityStrings.panicShakeText, value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update(\.panicShakeLock, value)
            })
        case .lockFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(BananaSecurityStrings.lockFooter), sectionId: self.section)
        }
    }
}

private func bananaSecurityEntries(settings: ForkExtrasSettings, hasTwoStep: Bool?, sessionsCount: Int?, hasDuressPasscode: Bool) -> [BananaSecurityEntry] {
    var entries: [BananaSecurityEntry] = []
    entries.append(.protectionsHeader)
    entries.append(.toggle(id: 0, title: BananaSecurityStrings.blockQrLogin, text: BananaSecurityStrings.blockQrLoginText, value: settings.securityBlockQrLogin, keyPath: \.securityBlockQrLogin))
    entries.append(.toggle(id: 1, title: BananaSecurityStrings.guardLoginCodes, text: BananaSecurityStrings.guardLoginCodesText, value: settings.securityGuardLoginCodes, keyPath: \.securityGuardLoginCodes))
    entries.append(.toggle(id: 2, title: BananaSecurityStrings.blockPhoneSharing, text: BananaSecurityStrings.blockPhoneSharingText, value: settings.securityBlockPhoneSharing, keyPath: \.securityBlockPhoneSharing))
    entries.append(.toggle(id: 3, title: BananaSecurityStrings.warnMiniApps, text: BananaSecurityStrings.warnMiniAppsText, value: settings.securityWarnMiniApps, keyPath: \.securityWarnMiniApps))
    entries.append(.toggle(id: 4, title: BananaSecurityStrings.confirmExternalLinks, text: BananaSecurityStrings.confirmExternalLinksText, value: settings.securityConfirmExternalLinks, keyPath: \.securityConfirmExternalLinks))
    entries.append(.toggle(id: 5, title: BananaSecurityStrings.flagFakeSupport, text: BananaSecurityStrings.flagFakeSupportText, value: settings.securityFlagFakeSupport, keyPath: \.securityFlagFakeSupport))
    entries.append(.protectionsFooter)
    entries.append(.lockHeader)
    entries.append(.duressPasscode(hasDuressPasscode))
    entries.append(.panicShake(settings.panicShakeLock))
    entries.append(.lockFooter)
    entries.append(.statusHeader)
    entries.append(.twoStep(hasTwoStep))
    entries.append(.sessions(sessionsCount))
    entries.append(.statusFooter)
    return entries
}

public func bananaSecurityController(context: AccountContext) -> ViewController {
    var pushControllerImpl: ((ViewController) -> Void)?
    let actionsDisposable = DisposableSet()

    let activeSessionsContext = context.engine.privacy.activeSessions()
    let webSessionsContext = context.engine.privacy.webSessions()

    let hasTwoStep = Promise<Bool?>(nil)
    let twoStepState: Signal<Bool?, NoError> = context.engine.auth.twoStepVerificationConfiguration()
    |> map { configuration -> Bool? in
        if case .set = configuration {
            return true
        } else {
            return false
        }
    }
    hasTwoStep.set(Signal<Bool?, NoError>.single(nil) |> then(twoStepState))

    let arguments = BananaSecurityArguments(
        update: { keyPath, value in
            actionsDisposable.add(updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
                var updated = current
                updated[keyPath: keyPath] = value
                return updated
            }.start())
        },
        openTwoStep: {
            pushControllerImpl?(privacyAndSecurityController(context: context, activeSessionsContext: activeSessionsContext, webSessionsContext: webSessionsContext))
        },
        openSessions: {
            pushControllerImpl?(recentSessionsController(context: context, activeSessionsContext: activeSessionsContext, webSessionsContext: webSessionsContext, websitesOnly: false))
        },
        openDuressPasscode: {
            pushControllerImpl?(duressPasscodeController(context: context))
        }
    )

    // The duress passcode lives in the Keychain; its row is read again whenever this screen comes back into view.
    let duressPasscodeIsSet = ValuePromise<Bool>(DuressPasscodeKeychain.kind() != nil, ignoreRepeated: true)

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        forkExtrasSettings(accountManager: context.sharedContext.accountManager),
        hasTwoStep.get(),
        activeSessionsContext.state |> map { state -> Int? in
            return state.sessions.isEmpty ? nil : state.sessions.count
        } |> distinctUntilChanged,
        duressPasscodeIsSet.get()
    )
    |> map { presentationData, settings, hasTwoStep, sessionsCount, hasDuressPasscode -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(BananaSecurityStrings.screenTitle), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: bananaSecurityEntries(settings: settings, hasTwoStep: hasTwoStep, sessionsCount: sessionsCount, hasDuressPasscode: hasDuressPasscode), style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }
    |> afterDisposed {
        actionsDisposable.dispose()
    }

    let controller = ItemListController(context: context, state: signal)
    controller.didAppear = { _ in
        duressPasscodeIsSet.set(DuressPasscodeKeychain.kind() != nil)
    }
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    return controller
}
