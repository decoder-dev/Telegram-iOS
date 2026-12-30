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
        case waitingForResult
        case sent
        case verificationRequired
        case unconfirmed
    }
    public enum PreviewStatus: Equatable {
        case notSent
        case processing
        case notConfirmed
        case previousProcessing
        case previousNotConfirmed
        case sent
        case purchased
        case purchasedNotDelivered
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

    public func isAwaitingResult(id: UUID) -> Bool {
        return (stage == .submitted || stage == .waitingForResult) && attemptId == id
    }

    /// The authorized request is still live. The sheet may be dismissed, not retried.
    @discardableResult public mutating func allowLeavingAfterWait(id: UUID) -> Bool {
        guard stage == .submitted, attemptId == id else { return false }
        stage = .waitingForResult
        return true
    }

    public func previewStatus(isSelf: Bool) -> PreviewStatus {
        switch stage {
        case .idle, .topUp, .confirming, .preparing: return .notSent
        case .submitted, .waitingForResult: return .processing
        case .verificationRequired, .unconfirmed: return .notConfirmed
        case .sent: return isSelf ? .purchased : .sent
        }
    }

    public mutating func finish(id: UUID, _ result: PaymentResult) {
        guard isAwaitingResult(id: id) else { return }
        attemptId = nil
        switch result {
        case .confirmed: stage = .sent
        case .verificationRequired: stage = .verificationRequired
        case .definiteFailure: stage = .idle
        case .ambiguous: stage = .unconfirmed
        }
    }

}

/// Process-memory guard. No message text, entity data, display names or persistent
/// records. The same account/recipient/gift cannot be charged again while its
/// previous result is unresolved (even if the price or payment method changes).
public struct BananaGiftPendingLedger {
    public struct Key: Hashable {
        public let account: Int64
        public let recipient: Int64
        public let item: String
        public let price: Int64
        public let currency: String

        public init(account: Int64, recipient: Int64, item: String, price: Int64, currency: String) {
            self.account = account
            self.recipient = recipient
            self.item = item
            self.price = price
            self.currency = currency
        }
    }
    public enum Status: Equatable { case inFlight, unconfirmed }
    public struct Entry: Equatable {
        public let key: Key
        public let id: UUID
        public var status: Status
    }
    private var entries: [Key: Entry] = [:]
    public var hasCapacity: Bool { entries.count < 64 }
    public init() {}

    public func pending(for key: Key) -> Entry? {
        return entries.values.first {
            $0.key.account == key.account && $0.key.recipient == key.recipient && $0.key.item == key.item
        }
    }

    @discardableResult public mutating func reserve(key: Key, id: UUID) -> Bool {
        // Do not evict outstanding requests: bounded memory is safer than allowing a duplicate.
        guard hasCapacity, pending(for: key) == nil else { return false }
        entries[key] = Entry(key: key, id: id, status: .inFlight)
        return true
    }

    @discardableResult public mutating func markUnconfirmed(key: Key, id: UUID) -> Bool {
        guard var entry = entries[key], entry.id == id, entry.status == .inFlight else { return false }
        entry.status = .unconfirmed
        entries[key] = entry
        return true
    }

    @discardableResult public mutating func resolve(key: Key, id: UUID) -> Bool {
        guard let entry = entries[key], entry.id == id else { return false }
        entries.removeValue(forKey: key)
        return true
    }

    /// Only a finished request with unknown delivery may be acknowledged. A still
    /// running request cannot be cleared by a second purchase tap.
    @discardableResult public mutating func acknowledge(key: Key, id: UUID) -> Bool {
        guard let entry = entries[key], entry.id == id, entry.status == .unconfirmed else { return false }
        entries.removeValue(forKey: key)
        return true
    }
}

/// The fork ships its additional EN/RU phrases locally, using the active app
/// language (rather than the system device language). No recipient data persists.
public enum BananaGiftCheckoutCopy {
    public static func russian(_ language: String) -> Bool { language.lowercased().hasPrefix("ru") }
    public static func title(_ language: String) -> String { russian(language) ? "Предпросмотр подарка" : "Gift preview" }
    public static func notSent(_ language: String) -> String { russian(language) ? "Ещё не отправлен" : "Not sent yet" }
    public static func previewStatus(_ status: BananaGiftCheckoutPolicy.PreviewStatus, _ language: String) -> String {
        switch status {
        case .notSent: return notSent(language)
        case .processing: return russian(language) ? "Оплата обрабатывается" : "Payment processing"
        case .notConfirmed: return russian(language) ? "Отправка не подтверждена" : "Delivery not confirmed"
        case .previousProcessing: return russian(language) ? "Предыдущая оплата обрабатывается" : "Previous gift payment processing"
        case .previousNotConfirmed: return russian(language) ? "Предыдущая отправка не подтверждена" : "Previous gift delivery not confirmed"
        case .sent: return russian(language) ? "Подарок отправлен" : "Gift sent"
        case .purchased: return russian(language) ? "Покупка подтверждена" : "Purchase confirmed"
        case .purchasedNotDelivered: return russian(language) ? "Покупка в App Store завершена. Доставка не подтверждена." : "App Store purchase complete. Gift delivery not confirmed."
        }
    }
    public static func longWait(_ language: String) -> String {
        russian(language) ? "Оплата ещё обрабатывается. Можно закрыть экран, проверить чат и историю звёзд позже. Не отправляйте подарок повторно." : "Payment is still processing. You can close and check the chat and Stars history later. Do not send this gift again."
    }
    public static func closeAndCheckLater(_ language: String) -> String { russian(language) ? "Закрыть и проверить позже" : "Close and check later" }
    public static func reviewStatus(_ language: String) -> String { russian(language) ? "Проверить статус оплаты" : "Review payment status" }
    public static func acknowledgement(_ language: String) -> String { russian(language) ? "Я проверил историю" : "I checked history" }
    public static func pendingLimit(_ language: String) -> String {
        russian(language) ? "Есть неподтверждённые платежи. Проверьте историю перед новой покупкой." : "There are unresolved gift payments. Review your history before another purchase."
    }
    public static func reviewWarning(_ language: String) -> String {
        russian(language) ? "Предыдущая отправка не подтверждена. Проверьте чат и историю покупок или звёзд. Повторная отправка может списать оплату снова. Подтвердите только после проверки." : "The previous delivery is not confirmed. Check the chat and purchase or Stars history. Another send may charge again. Only acknowledge after checking."
    }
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
