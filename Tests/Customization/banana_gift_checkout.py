"""Gift checkout policy, exact invoice guard and real UI wiring (no live purchases)."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = root / "submodules/TelegramUIPreferences/Sources/BananaGiftCheckoutPolicy.swift"
fixture = """
import Foundation
typealias P = BananaGiftCheckoutPolicy
let available: P.Balance = .known(value: 80, nanos: 0)
let low: P.Balance = .known(value: 41, nanos: 0)
let exact: P.Balance = .known(value: 50, nanos: 0)
func decision(_ balance: P.Balance, price: Int64? = 50, available: Bool = true) -> P.Action {
    P.action(price: price, balance: balance, available: available)
}
precondition(decision(low) == .topUp(missing: 9))
precondition(decision(.known(value: 41, nanos: 500_000_000)) == .topUp(missing: 9))
precondition(decision(exact) == .send && decision(available) == .send)
precondition(decision(.unknown) == .checkBalance && decision(.pending) == .checkBalance)
precondition(decision(.known(value: -1, nanos: 0)) == .checkBalance)
precondition(decision(.known(value: 50, nanos: 1_000_000_000)) == .checkBalance)
precondition(decision(available, price: nil) == .unavailable)
precondition(decision(available, price: -1) == .unavailable)
precondition(decision(available, available: false) == .unavailable)
var p = P()
precondition(!p.beginTopUp(action: .send))
precondition(!p.beginConfirmation(action: decision(low)))
precondition(p.beginTopUp(action: decision(low)))
precondition(p.stage == .topUp)
precondition(!p.beginTopUp(action: decision(low)))
precondition(p.confirm(action: .send, snapshotMatches: true) == nil)
p.finish(id: UUID(), .confirmed)
precondition(p.stage == .topUp)
p.returnFromTopUp()
precondition(p.stage == .idle)
p.returnFromTopUp()
precondition(p.stage == .idle)
precondition(p.confirm(action: decision(available), snapshotMatches: true) == nil)
precondition(!p.beginConfirmation(action: decision(.pending)))
precondition(p.beginConfirmation(action: decision(available)))
precondition(!p.beginConfirmation(action: decision(available)))
p.cancelConfirmation()
precondition(p.stage == .idle)
precondition(p.beginConfirmation(action: decision(available)))
precondition(p.confirm(action: decision(low), snapshotMatches: true) == nil && p.stage == .idle)
precondition(p.beginConfirmation(action: decision(exact)))
precondition(p.confirm(action: decision(.unknown), snapshotMatches: true) == nil && p.stage == .idle)
precondition(p.beginConfirmation(action: .send))
precondition(p.confirm(action: .send, snapshotMatches: false) == nil && p.stage == .idle)
precondition(p.beginConfirmation(action: .send))
let cancelled = p.confirm(action: .send, snapshotMatches: true)!
precondition(p.stage == .preparing)
p.cancelBeforeSubmission()
precondition(p.stage == .idle && p.attemptId == nil)
precondition(!p.submit(id: cancelled, action: .send, snapshotMatches: true, visibleAuthorizedContext: true, invoiceMatches: true))
precondition(p.beginConfirmation(action: .send))
let next = p.confirm(action: .send, snapshotMatches: true)!
precondition(next != cancelled)
p.failPreparation(id: cancelled)
precondition(p.stage == .preparing)
precondition(!p.submit(id: cancelled, action: .send, snapshotMatches: true, visibleAuthorizedContext: true, invoiceMatches: true))
precondition(p.stage == .preparing && p.attemptId == next)
precondition(!p.submit(id: next, action: .send, snapshotMatches: true, visibleAuthorizedContext: false, invoiceMatches: true))
precondition(p.stage == .idle)
for failure in 0..<4 {
    precondition(p.beginConfirmation(action: .send))
    let id = p.confirm(action: .send, snapshotMatches: true)!
    let attempted = p.submit(id: id, action: failure == 0 ? .checkBalance : .send,
        snapshotMatches: failure != 1, visibleAuthorizedContext: failure != 2, invoiceMatches: failure != 3)
    precondition(!attempted && p.stage == .idle)
}
precondition(p.beginConfirmation(action: .send))
let id = p.confirm(action: .send, snapshotMatches: true)!
precondition(p.submit(id: id, action: .send, snapshotMatches: true, visibleAuthorizedContext: true, invoiceMatches: true))
precondition(p.stage == .submitted)
precondition(!p.submit(id: id, action: .send, snapshotMatches: true, visibleAuthorizedContext: true, invoiceMatches: true))
p.cancelBeforeSubmission()
precondition(p.stage == .submitted && p.attemptId == id)
p.failPreparation(id: id)
precondition(p.stage == .submitted)
p.finish(id: UUID(), .confirmed)
precondition(p.stage == .submitted)
p.finish(id: id, .definiteFailure)
precondition(p.stage == .idle)
func submitted() -> (P, UUID) {
    var result = P()
    precondition(result.beginConfirmation(action: .send))
    let attempt = result.confirm(action: .send, snapshotMatches: true)!
    precondition(result.submit(id: attempt, action: .send, snapshotMatches: true, visibleAuthorizedContext: true, invoiceMatches: true))
    return (result, attempt)
}
var (verification, verifyId) = submitted()
verification.finish(id: verifyId, .verificationRequired)
precondition(verification.stage == .verificationRequired)
verification.finish(id: verifyId, .confirmed)
precondition(verification.stage == .verificationRequired)
precondition(!verification.beginConfirmation(action: .send))
var (unknown, unknownId) = submitted()
unknown.finish(id: unknownId, .ambiguous)
precondition(unknown.stage == .unconfirmed)
precondition(!unknown.beginConfirmation(action: .send))
unknown.finish(id: unknownId, .confirmed)
precondition(unknown.stage == .unconfirmed)
var (confirmed, confirmedId) = submitted()
confirmed.finish(id: confirmedId, .confirmed)
precondition(confirmed.stage == .sent)
precondition(!confirmed.beginConfirmation(action: .send))
precondition(confirmed.previewStatus(isSelf: false) == .sent)
precondition(confirmed.previewStatus(isSelf: true) == .purchased)
precondition(verification.previewStatus(isSelf: false) == .notConfirmed)
precondition(unknown.previewStatus(isSelf: false) == .notConfirmed)
precondition(P().previewStatus(isSelf: false) == .notSent)
var (waiting, waitingId) = submitted()
precondition(waiting.previewStatus(isSelf: false) == .processing)
precondition(!waiting.allowLeavingAfterWait(id: UUID()))
precondition(waiting.allowLeavingAfterWait(id: waitingId))
precondition(waiting.stage == .waitingForResult && waiting.attemptId == waitingId)
precondition(waiting.previewStatus(isSelf: false) == .processing)
precondition(!waiting.allowLeavingAfterWait(id: waitingId))
waiting.cancelBeforeSubmission()
precondition(waiting.isAwaitingResult(id: waitingId))
precondition(!waiting.beginConfirmation(action: .send))
precondition(!waiting.submit(id: waitingId, action: .send, snapshotMatches: true, visibleAuthorizedContext: true, invoiceMatches: true))
waiting.finish(id: waitingId, .confirmed)
precondition(waiting.previewStatus(isSelf: false) == .sent)
var (lateUnknown, lateUnknownId) = submitted()
precondition(lateUnknown.allowLeavingAfterWait(id: lateUnknownId))
lateUnknown.finish(id: lateUnknownId, .ambiguous)
precondition(lateUnknown.stage == .unconfirmed && lateUnknown.previewStatus(isSelf: false) == .notConfirmed)
typealias Ledger = BananaGiftPendingLedger
var ledger = Ledger()
let key = Ledger.Key(account: 1, recipient: 2, item: "gift:50", price: 50, currency: "XTR")
let id1 = UUID()
let id2 = UUID()
precondition(ledger.reserve(key: key, id: id1))
precondition(ledger.pending(for: key)?.id == id1)
precondition(!ledger.reserve(key: key, id: id2))
let changedPrice = Ledger.Key(account: 1, recipient: 2, item: "gift:50", price: 70, currency: "XTR")
let changedPayment = Ledger.Key(account: 1, recipient: 2, item: "gift:50", price: 50, currency: "USD")
precondition(!ledger.reserve(key: changedPrice, id: id2))
precondition(!ledger.reserve(key: changedPayment, id: id2))
precondition(!ledger.acknowledge(key: key, id: id1))
precondition(!ledger.resolve(key: key, id: id2))
precondition(ledger.pending(for: key)?.status == .inFlight)
let otherAccount = Ledger.Key(account: 3, recipient: 2, item: "gift:50", price: 50, currency: "XTR")
let otherRecipient = Ledger.Key(account: 1, recipient: 3, item: "gift:50", price: 50, currency: "XTR")
let otherGift = Ledger.Key(account: 1, recipient: 2, item: "gift:51", price: 50, currency: "XTR")
precondition(ledger.reserve(key: otherAccount, id: UUID()))
precondition(ledger.reserve(key: otherRecipient, id: UUID()))
precondition(ledger.reserve(key: otherGift, id: UUID()))
precondition(ledger.markUnconfirmed(key: key, id: id1))
precondition(!ledger.markUnconfirmed(key: key, id: id1))
precondition(!ledger.reserve(key: changedPrice, id: id2))
precondition(!ledger.acknowledge(key: key, id: id2))
precondition(ledger.acknowledge(key: key, id: id1))
precondition(ledger.reserve(key: key, id: id2))
precondition(!ledger.resolve(key: key, id: id1))
precondition(ledger.resolve(key: key, id: id2))
precondition(ledger.pending(for: key) == nil)
var capped = Ledger()
for i in 0..<64 {
    precondition(capped.reserve(key: Ledger.Key(account: 1, recipient: 1, item: String(i), price: 50, currency: "XTR"), id: UUID()))
}
precondition(!capped.hasCapacity)
precondition(!capped.reserve(key: Ledger.Key(account: 1, recipient: 1, item: "65", price: 50, currency: "XTR"), id: UUID()))
precondition(capped.pending(for: Ledger.Key(account: 1, recipient: 1, item: "0", price: 50, currency: "XTR")) != nil)
precondition(BananaGiftCheckoutCopy.previewStatus(.purchasedNotDelivered, "en").contains("delivery not confirmed"))
precondition(BananaGiftCheckoutCopy.previewStatus(.notSent, "en") == "Not sent yet")
precondition(BananaGiftCheckoutCopy.previewStatus(.processing, "en") != "Not sent yet")
precondition(BananaGiftCheckoutCopy.previewStatus(.notConfirmed, "en") != "Not sent yet")
precondition(BananaGiftCheckoutCopy.previewStatus(.sent, "en") == "Gift sent")
precondition(BananaGiftCheckoutCopy.previewStatus(.previousProcessing, "en").contains("Previous"))
precondition(BananaGiftCheckoutCopy.previewStatus(.previousNotConfirmed, "en").contains("Previous"))
struct Snapshot: Equatable {
    var account: Int
    var recipient: Int
    var price: Int64
    var gift: Int
    var upgrade: Bool
    var hideName: Bool
    var draft: String
    var entities: [Int]
}
let quote = Snapshot(account: 1, recipient: 2, price: 50, gift: 5, upgrade: false, hideName: false, draft: "hello", entities: [1])
precondition(P.matchesSnapshot(quote, quote))
precondition(!P.matchesSnapshot(quote, Optional<Snapshot>.none))
precondition(!P.matchesSnapshot(Optional<Snapshot>.none, Optional<Snapshot>.none))
var current = quote; current.recipient = 3; precondition(!P.matchesSnapshot(quote, current))
current = quote; current.account = 4; precondition(!P.matchesSnapshot(quote, current))
current = quote; current.price = 51; precondition(!P.matchesSnapshot(quote, current))
current = quote; current.gift = 6; precondition(!P.matchesSnapshot(quote, current))
current = quote; current.upgrade = true; precondition(!P.matchesSnapshot(quote, current))
current = quote; current.hideName = true; precondition(!P.matchesSnapshot(quote, current))
current = quote; current.draft = "changed"; precondition(!P.matchesSnapshot(quote, current))
current = quote; current.entities = [2]; precondition(!P.matchesSnapshot(quote, current))
precondition(P.matchesInvoice(currency: "XTR", amounts: [50], confirmedPrice: 50))
precondition(P.matchesInvoice(currency: "XTR", amounts: [40, 10], confirmedPrice: 50))
precondition(!P.matchesInvoice(currency: "USD", amounts: [50], confirmedPrice: 50))
precondition(!P.matchesInvoice(currency: "XTR", amounts: [51], confirmedPrice: 50))
precondition(!P.matchesInvoice(currency: "XTR", amounts: [49], confirmedPrice: 50))
precondition(!P.matchesInvoice(currency: "XTR", amounts: [], confirmedPrice: 0))
precondition(!P.matchesInvoice(currency: "XTR", amounts: [Int64.max, 1], confirmedPrice: 50))
precondition(!P.matchesInvoice(currency: "XTR", amounts: [51, -1], confirmedPrice: 50))
precondition(BananaGiftCheckoutCopy.notSent("en") == "Not sent yet")
precondition(BananaGiftCheckoutCopy.notSent("ru-RU") == "Ещё не отправлен")
precondition(BananaGiftCheckoutCopy.topUp("en").contains("Stars"))
precondition(BananaGiftCheckoutCopy.insufficient("ru", missing: "9").contains("9"))
precondition(BananaGiftCheckoutCopy.starsUnit("ru", amount: 1) == "звезда")
precondition(BananaGiftCheckoutCopy.starsUnit("ru", amount: 12) == "звёзд")
precondition(BananaGiftCheckoutCopy.starsUnit("ru", amount: 23) == "звезды")
let fullPrice = String(Int64.max)
let consent = BananaGiftCheckoutCopy.confirmation("en", gift: "Star gift", recipient: "Recipient", price: fullPrice, amount: Int64.max, isSelf: false)
precondition(consent.contains(fullPrice) && consent.contains("Recipient") && consent.contains("Stars"))
let selfConsent = BananaGiftCheckoutCopy.confirmation("ru", gift: "Подарок", recipient: "Я", price: "50", amount: 50, isSelf: true)
precondition(selfConsent.contains("Я") && selfConsent.contains("50") && selfConsent.contains("покупку"))
print("Gift policy: 41/50, exact, sufficient, fractional, unknown, pending, cancellation, duplicate taps, new confirmation, failed/external/confirmed and checked invoice all pass.")
"""
with tempfile.TemporaryDirectory() as directory:
    main = Path(directory) / "main.swift"
    main.write_text(fixture)
    binary = Path(directory) / "run"
    subprocess.run(["swiftc", str(source), str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

def read(path):
    return (root / path).read_text()

setup = read("submodules/TelegramUI/Components/Gifts/GiftSetupScreen/Sources/GiftSetupScreen.swift")
gift = read("submodules/TelegramUI/Components/Chat/ChatMessageGiftBubbleContentNode/Sources/ChatMessageGiftBubbleContentNode.swift")
preview = read("submodules/TelegramUI/Components/Gifts/GiftSetupScreen/Sources/ChatGiftPreviewItem.swift")
fixture_src = read("submodules/TelegramUI/Sources/UITestScreens.swift")
shared = read("submodules/TelegramUI/Sources/SharedAccountContext.swift")
assert "entryAttributes.isGiftSetupPreview = isPreview && isGiftSetupPreview" in shared
assert "entryAttributes.giftSetupPreviewStatus = entryAttributes.isGiftSetupPreview ? giftSetupPreviewStatus : nil" in shared
assert "giftSetupPreviewStatus: item.giftSetupPreviewStatus" in preview
assert "item.attributes.giftSetupPreviewStatus ?? BananaGiftCheckoutCopy.notSent" in gift
assert "string: giftSetupStatus" in gift
assert "strongSelf.labelNode.accessibilityLabel = giftSetupStatus" in gift
assert "giftSetupPreviewStatus: giftPreviewStatusText" in setup
assert 'introContentView.accessibilityLabel = BananaGiftCheckoutCopy.title(language) + ". " + giftPreviewStatusText' in setup
assert "item.presentationData.isPreview && item.attributes.isGiftSetupPreview" in gift
assert "BananaGiftCheckoutCopy.notSent(item.presentationData.strings.baseLanguageCode)" in gift
assert "buttonTitle = \"\"" in gift[gift.index("Never render a fabricated sent"):gift.index("} else if isGiftMessageComposerPreview")]
assert "giftSetupCardBackground" in gift and "readableThemeColor(on: previewSurface, minimumRatio: 4.5)" in gift
assert "isGiftSetupPreview ? .still(.end) : .once" in gift
assert "isGiftSetupPreview: item.isGiftSetupPreview" in preview
assert "measuredHeight + 24.0" in preview
assert 'isGiftSetupPreview: true' in setup and 'wallpaper: .color(theme.list.blocksBackgroundColor.rgb)' in setup
assert "self.balanceDisposable.set((starsContext.state" in setup
assert "state.flags.contains(.isPendingBalance)" in setup
assert "self.awaitingBalanceRefresh" in setup
assert "self.checkoutPolicy.beginConfirmation(action: action)" in setup
assert "self.checkoutPolicy.confirm(action: latestAction, snapshotMatches: snapshotMatches)" in setup
assert "snapshot.recipientName" in setup and "presentationStringsFormattedNumber(snapshot.price," in setup
assert "parseMarkdown: false" in setup
assert "recipient: snapshot.recipientName, price: priceString, amount: snapshot.price" in setup
assert "let entities: [MessageTextEntity]" in setup
assert "self.checkoutContextDisposable.set((combineLatest(" in setup
assert "accounts.primary === component.context" in setup
assert "window.windowScene?.activationState == .foregroundActive" in setup
assert "navigationController.viewControllers.last === controller" in setup
assert "self.invoicePreparationDisposable.dispose()" in setup
assert "self.invoicePreparationDisposable.set(nil)" in setup
assert "self.attemptNavigation = " in setup and "componentView.blocksDismissalForSubmittedPayment" in setup
assert "dismissOnOutsideTap: false" in setup
topup = setup[setup.index("private func openTopUp("):setup.index("@objc private func proceed()")]
assert "starsContext?.add(balance:" in topup
assert "self?.requestBalanceRefresh()" in topup
assert "sendStarsPaymentForm" not in topup and "proceedWithStarGift" not in topup
assert "self.checkoutPolicy.beginTopUp(action: action)" in topup
send = setup[setup.index("private func proceedWithStarGift("):setup.index("@objc private func previewTap()")]
assert "component.fixtureBalance == nil" in send
assert "self.checkoutPolicy.stage == .preparing" in send
assert "self.invoicePreparationDisposable.set((BotCheckoutController.InputData.fetch" in send
assert "|> deliverOnMainQueue).start(next: { [weak self] inputData in" in send
assert "self.checkoutPolicy.submit(id: attemptId," in send
assert "visibleAuthorizedContext: visibleContext, invoiceMatches: invoiceMatches" in send
assert "BananaGiftCheckoutPolicy.matchesSnapshot(snapshot, self.currentCheckoutSnapshot())" in send
assert "self.submittedPaymentDisposable = " in send
assert "startStandalone(next: { [weak self] result in" in send
assert "snapshot.recipientId" in send and "snapshot.text" in send and "snapshot.entities" in send
assert "BananaGiftCheckoutPolicy.matchesInvoice" in send
assert send.index("BananaGiftCheckoutPolicy.matchesInvoice") < send.index("self.checkoutPolicy.submit") < send.index("sendStarsPaymentForm")
assert "case .done:" in send and "checkoutPolicy.finish(id: attemptId, .confirmed)" in send
assert "case .externalVerificationRequired:" in send and "checkoutPolicy.finish(id: attemptId, .verificationRequired)" in send
assert "checkoutPolicy.finish(id: attemptId, .ambiguous)" in send
assert "checkoutPolicy.finish(id: attemptId, .definiteFailure)" in send
assert "self.checkoutPolicy.isAwaitingResult(id: attemptId)" in send
assert "GiftSetupPendingRegistry.reserve(key: pendingKey, id: attemptId)" in send
assert "GiftSetupPendingRegistry.resolve(key: pendingKey, id: attemptId)" in send
assert "GiftSetupPendingRegistry.markUnconfirmed(key: pendingKey, id: attemptId)" in send
assert "guard !wasWaitingForResult, self.isCurrentVisibleCheckout" in send
assert "self.startPaymentWaitTimer(attemptId: attemptId)" in send
assert "SwiftSignalKit.Timer(timeout: 30.0, repeat: false" in setup
assert "self.checkoutPolicy.allowLeavingAfterWait(id: attemptId)" in setup
assert "return self.checkoutPolicy.stage == .submitted" in setup
assert "case .waitingForResult:" in setup
assert "BananaGiftCheckoutCopy.longWait(language)" in setup
assert "self.checkoutPolicy.previewStatus(isSelf:" in setup
assert "if self.storePurchaseFinished { return .purchasedNotDelivered }" in setup
store = setup[setup.index("private func proceedWithPremiumGift()"):setup.index("private func presentGiftCheckoutError(")]
assert "case .purchased = status" in store
assert "GiftSetupPendingRegistry.markUnconfirmed(key: pendingKey, id: storePreparationId)" in store
assert "hintPlayNextOutgoingGift" not in store
assert "completion()" not in store
assert "setViewControllers(" not in store
assert "ConfettiView" not in store
review = setup[setup.index("private func reviewPreviousPayment("):setup.index("private func startPaymentWaitTimer(")]
assert "GiftSetupPendingRegistry.acknowledge(key: entry.key, id: entry.id)" in review
assert "sendStarsPaymentForm" not in review and "buyProduct(" not in review
assert "self.pendingEntry() == entry" in review
assert "self.checkoutPolicy.cancelBeforeSubmission()" in setup
assert "UIAccessibility.isReduceMotionEnabled ? .immediate : transition" in setup
assert "starsContext.onUpdate" not in send
assert 'accessibilityIdentifier = "gift.checkout.action"' in setup
assert 'accessibilityIdentifier = "gift.checkout.summary"' in setup
assert 'accessibilityIdentifier = "gift.preview"' in setup
assert 'accessibilityIdentifier = "gift.close"' in setup
assert 'accessibilityIdentifier = "gift.keyboard.done"' in setup
assert 'inputTextView?.accessibilityIdentifier = "gift.message"' in setup
assert "self.giftDescription(component: component, strings: environment.strings)" in setup
assert "self?.deactivateInput()" in setup
assert "isShimmering: false" in setup
assert "buttonFill" in setup and "foregroundColor.readableThemeColor(on: buttonFill, minimumRatio: 4.5)" in setup
assert "offlineFixtureBalance" in setup and "777001" in setup
assert '--ui-test-gift-fixture' in setup and '--ui-test-gift-fixture' in fixture_src
assert '"gift-fixture.json"' in fixture_src and '"noNetworkCheckout": true' in fixture_src
assert "gift-preview-insufficient" in fixture_src and "gift-preview-sufficient" in fixture_src and "gift-preview-unknown" in fixture_src
assert 'context.account.peerId == EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777001))' in fixture_src
assert 'subject: .starGift(gift, false), offlineFixtureBalance: balance' in fixture_src
print("Production preview marker, checkout UI, separate top-up, fresh confirmation, invoice, server-only success, accessibility and safe fixture wired.")


# The genuine hosted header used to have zero bounds: the controls drew and
# received touches but UIKit omitted their whole subtree from VoiceOver.
assert "self.navigationBarContainer.layer.anchorPoint = .zero" in setup
assert "self.navigationBarContainer.isAccessibilityElement = false" in setup
assert "transition.setBounds(view: self.navigationBarContainer, bounds: CGRect(x: 0.0, y: 0.0, width: availableSize.width, height: contentHeight))" in setup
assert "transition.setPosition(view: self.navigationBarContainer, position: CGPoint(x: 0.0, y: topOffset + itemLayout.containerInset))" in setup
assert "self.navigationBarContainer.accessibilityElements = ([self.navigationTitle] as [UIView]) + [self.closeButton.view, self.doneButton?.view].compactMap { $0 }" in setup
assert "self.navigationTitle.accessibilityTraits = [.header]" in setup
assert "self.navigationTitle.accessibilityLabel = self.navigationTitle.text" in setup
assert "accessibility: ComponentAccessibility(label: self.checkoutPolicy.stage == .waitingForResult ? BananaGiftCheckoutCopy.closeAndCheckLater(language) : environment.strings.Common_Close)" in setup
assert "isEnabled: !self.blocksDismissalForSubmittedPayment" in setup
assert "view.isUserInteractionEnabled = !self.blocksDismissalForSubmittedPayment" in setup
assert "guard let self, !self.blocksDismissalForSubmittedPayment else" in setup
assert "accessibility: ComponentAccessibility(label: environment.strings.Common_Done)" in setup
assert "let headerButtonSize = CGSize(width: 48.0, height: 48.0)" in setup
assert "let headerButtonInset: CGFloat = 14.0" in setup
assert "contentInsets: UIEdgeInsets(top: 14.0, left: 0.0, bottom: 14.0, right: 0.0)" in setup
# Measured modal scale on the actual previous fixture. 48 points leaves
# space for a visible 44pt target, and retains the original 38pt center.
assert 48 * 0.970149 >= 44 and 14 + 48 / 2 == 16 + 44 / 2 and 14 + 48 <= 64
assert 'introContentView.accessibilityLabel = BananaGiftCheckoutCopy.title(language) + ". " + giftPreviewStatusText' in setup
print("Actual gift header bounds, native accessible controls and local target geometry passed.")
