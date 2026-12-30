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
        case paying
        case sent
        case verificationRequired
    }
    public enum PaymentResult {
        case confirmed
        case verificationRequired
        case failed
    }

    public private(set) var stage: Stage = .idle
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

    @discardableResult public mutating func confirm(action: Action) -> Bool {
        guard stage == .confirming else { return false }
        guard action == .send else {
            stage = .idle
            return false
        }
        stage = .paying
        return true
    }

    public mutating func finish(_ result: PaymentResult) {
        guard stage == .paying else { return }
        switch result {
        case .confirmed: stage = .sent
        case .verificationRequired: stage = .verificationRequired
        case .failed: stage = .idle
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
    public static func confirmation(_ language: String, price: String, isSelf: Bool) -> String {
        if russian(language) { return isSelf ? "Купить этот подарок за ★ \(price)?" : "Отправить этот подарок за ★ \(price)?" }
        return isSelf ? "Buy this gift for ★ \(price)?" : "Send this gift for ★ \(price)?"
    }
    public static func verification(_ language: String) -> String {
        russian(language) ? "Оплата требует подтверждения. Подарок ещё не подтверждён; проверьте баланс и статус подарка перед повторной попыткой." : "Payment requires verification. The gift is not confirmed; check your balance and gift status before trying again."
    }
    public static func priceChanged(_ language: String) -> String { russian(language) ? "Стоимость подарка изменилась. Обновите экран подарка и проверьте цену перед повторной отправкой." : "The gift price changed. Reopen the gift and review the price before trying again." }
    public static func verificationTitle(_ language: String) -> String { russian(language) ? "Требуется подтверждение" : "Verification required" }
}
