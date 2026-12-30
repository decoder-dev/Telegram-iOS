import Foundation

/// Local presentation/consent policy only. Price, eligibility and payment remain
/// server-authoritative. Adding Stars never authorizes sending a gift.
public struct BananaGiftCheckoutPolicy {
    public enum Balance: Equatable {
        case unknown
        case pending
        case known(value: Int64, nanos: Int32)
    }
    public enum Action: Equatable {
        case unavailable
        case checkBalance
        case topUp(missing: Int64)
        case send
    }
    public enum Stage: Equatable {
        case idle
        case topUp
        case confirming
        case preparing
        case submitted
        case sent
        case verificationRequired
        case unconfirmed
    }
    public enum PaymentResult {
        case confirmed
        case verificationRequired
        case definiteFailure
        case ambiguous
    }

    public private(set) var stage: Stage = .idle
    public private(set) var attemptId: UUID?
    public init() {}

    public static func action(price: Int64?, balance: Balance, available: Bool) -> Action {
        guard available, let price, price >= 0 else { return .unavailable }
        guard case let .known(value, nanos) = balance, value >= 0, nanos >= 0, nanos < 1_000_000_000 else { return .checkBalance }
        if value >= price { return .send }
        return .topUp(missing: price - value)
    }

    /// The server invoice must still agree with the exact Stars price the user confirmed.
    public static func matchesInvoice(currency: String, amounts: [Int64], confirmedPrice: Int64) -> Bool {
        guard currency == "XTR", !amounts.isEmpty, confirmedPrice >= 0 else { return false }
        var total: Int64 = 0
        for amount in amounts {
            guard amount >= 0 else { return false }
            let (updated, overflow) = total.addingReportingOverflow(amount)
            guard !overflow else { return false }
            total = updated
        }
        return total == confirmedPrice
    }

    @discardableResult public mutating func beginTopUp(action: Action) -> Bool {
        guard stage == .idle, case .topUp = action else { return false }
        stage = .topUp
        return true
    }

    public mutating func returnFromTopUp() {
        if stage == .topUp { stage = .idle }
    }

    @discardableResult public mutating func beginConfirmation(action: Action) -> Bool {
        guard stage == .idle, action == .send else { return false }
        stage = .confirming
        return true
    }

    public mutating func cancelConfirmation() {
        if stage == .confirming { stage = .idle }
    }

    /// A confirmed quote is not yet a submitted payment. Cancellation invalidates
    /// this generation before the asynchronous invoice can reach the payment API.
    @discardableResult public mutating func confirm(action: Action, snapshotMatches: Bool) -> UUID? {
        guard stage == .confirming else { return nil }
        guard action == .send, snapshotMatches else {
            stage = .idle
            return nil
        }
        let id = UUID()
        attemptId = id
        stage = .preparing
        return id
    }

    public static func matchesSnapshot<T: Equatable>(_ confirmed: T?, _ current: T?) -> Bool {
        guard let confirmed, let current else { return false }
        return confirmed == current
    }

    public mutating func cancelBeforeSubmission() {
        if stage == .topUp || stage == .confirming || stage == .preparing {
            stage = .idle
            attemptId = nil
        }
    }

    public mutating func failPreparation(id: UUID) {
        guard stage == .preparing, attemptId == id else { return }
        stage = .idle
        attemptId = nil
    }

    @discardableResult public mutating func submit(id: UUID, action: Action, snapshotMatches: Bool, visibleAuthorizedContext: Bool, invoiceMatches: Bool) -> Bool {
        guard stage == .preparing, attemptId == id else { return false }
        guard action == .send, snapshotMatches, visibleAuthorizedContext, invoiceMatches else {
            failPreparation(id: id)
            return false
        }
        stage = .submitted
        return true
    }

    public mutating func finish(id: UUID, _ result: PaymentResult) {
        guard stage == .submitted, attemptId == id else { return }
        attemptId = nil
        switch result {
        case .confirmed: stage = .sent
        case .verificationRequired: stage = .verificationRequired
        case .definiteFailure: stage = .idle
        case .ambiguous: stage = .unconfirmed
        }
    }

}

/// The fork ships its additional EN/RU phrases locally, using the active app
/// language (rather than the system device language). No recipient data persists.
public enum BananaGiftCheckoutCopy {
    public static func russian(_ language: String) -> Bool { language.lowercased().hasPrefix("ru") }
    public static func title(_ language: String) -> String { russian(language) ? "Предпросмотр подарка" : "Gift preview" }
    public static func notSent(_ language: String) -> String { russian(language) ? "Ещё не отправлен" : "Not sent yet" }
    public static func topUp(_ language: String) -> String { russian(language) ? "Пополнить баланс звёзд" : "Get more Stars" }
    public static func checkBalance(_ language: String) -> String { russian(language) ? "Проверить баланс" : "Check Stars balance" }
    public static func pending(_ language: String) -> String { russian(language) ? "Баланс обновляется. Отправка пока недоступна." : "Balance is updating. Sending is not available yet." }
    public static func unavailableBalance(_ language: String) -> String { russian(language) ? "Баланс неизвестен. Проверьте его перед отправкой." : "Balance unavailable. Check it before sending." }
    public static func balance(_ language: String, balance: String, price: String) -> String {
        russian(language) ? "Баланс: ★ \(balance)   Стоимость: ★ \(price)" : "Balance: ★ \(balance)   Price: ★ \(price)"
    }
    public static func price(_ language: String, price: String) -> String {
        russian(language) ? "Стоимость: ★ \(price)" : "Price: ★ \(price)"
    }
    public static func insufficient(_ language: String, missing: String) -> String {
        russian(language) ? "Не хватает ★ \(missing). Пополните баланс, затем подтвердите отправку." : "★ \(missing) needed. Top up, then review and confirm sending."
    }
    public static func starGift(_ language: String) -> String { russian(language) ? "Подарок за звёзды" : "Star gift" }
    public static func includedUpgrade(_ language: String) -> String { russian(language) ? "Улучшение включено" : "Upgrade included" }
    public static func starsUnit(_ language: String, amount: Int64) -> String {
        if russian(language) {
            let lastTwo = amount % 100
            if lastTwo >= 11 && lastTwo <= 14 { return "звёзд" }
            switch amount % 10 {
            case 1: return "звезда"
            case 2...4: return "звезды"
            default: return "звёзд"
            }
        }
        return amount == 1 ? "Star" : "Stars"
    }
    public static func confirmation(_ language: String, gift: String, recipient: String, price: String, amount: Int64, isSelf: Bool) -> String {
        let amountText = "★ \(price) \(starsUnit(language, amount: amount))"
        if russian(language) {
            return isSelf ? "\(gift) для себя (\(recipient)). Стоимость: \(amountText). Подтвердить покупку?" : "\(gift). Получатель: \(recipient). Стоимость: \(amountText). Подтвердить отправку?"
        }
        return isSelf ? "\(gift) for yourself (\(recipient)). Price: \(amountText). Confirm purchase?" : "\(gift). Recipient: \(recipient). Price: \(amountText). Confirm sending?"
    }
    public static func confirmButton(_ language: String, isSelf: Bool) -> String {
        if russian(language) { return isSelf ? "Подтвердить покупку" : "Подтвердить отправку" }
        return isSelf ? "Confirm purchase" : "Confirm send"
    }
    public static func preparing(_ language: String) -> String { russian(language) ? "Проверяем стоимость и баланс. Можно отменить." : "Checking price and balance. You can cancel." }
    public static func submitted(_ language: String) -> String { russian(language) ? "Оплата обрабатывается. Дождитесь результата." : "Payment is processing. Wait for the result." }
    public static func submittedStorePurchase(_ language: String) -> String { russian(language) ? "Покупка обрабатывается в App Store. Можно закрыть экран и проверить статус покупки позже." : "App Store purchase processing. You can close and check its status later." }
    public static func unconfirmed(_ language: String) -> String { russian(language) ? "Статус оплаты неизвестен. Проверьте чат и историю звёзд перед повторной попыткой." : "Payment status is unknown. Check the chat and Stars history before trying again." }
    public static func unconfirmedTitle(_ language: String) -> String { russian(language) ? "Статус оплаты неизвестен" : "Payment not confirmed" }
    public static func verification(_ language: String) -> String {
        russian(language) ? "Оплата требует подтверждения. Подарок ещё не подтверждён; проверьте баланс и статус подарка перед повторной попыткой." : "Payment requires verification. The gift is not confirmed; check your balance and gift status before trying again."
    }
    public static func priceChanged(_ language: String) -> String { russian(language) ? "Стоимость подарка изменилась. Обновите экран подарка и проверьте цену перед повторной отправкой." : "The gift price changed. Reopen the gift and review the price before trying again." }
    public static func verificationTitle(_ language: String) -> String { russian(language) ? "Требуется подтверждение" : "Verification required" }
}
