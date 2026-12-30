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
precondition(!p.confirm(action: .send))
p.finish(.confirmed)
precondition(p.stage == .topUp)
p.returnFromTopUp()
precondition(p.stage == .idle)
p.returnFromTopUp()
precondition(p.stage == .idle)
precondition(!p.confirm(action: decision(available)))
precondition(!p.beginConfirmation(action: decision(.pending)))
precondition(p.beginConfirmation(action: decision(available)))
precondition(!p.beginConfirmation(action: decision(available)))
p.cancelConfirmation()
precondition(p.stage == .idle)
precondition(p.beginConfirmation(action: decision(available)))
precondition(!p.confirm(action: decision(low)) && p.stage == .idle)
precondition(p.beginConfirmation(action: decision(exact)))
precondition(!p.confirm(action: decision(.unknown)) && p.stage == .idle)
precondition(p.beginConfirmation(action: .send))
precondition(p.confirm(action: .send) && p.stage == .paying)
precondition(!p.confirm(action: .send))
p.finish(.failed)
precondition(p.stage == .idle)
precondition(p.beginConfirmation(action: .send) && p.confirm(action: .send))
p.finish(.verificationRequired)
precondition(p.stage == .verificationRequired)
p.finish(.confirmed)
precondition(p.stage == .verificationRequired)
precondition(!p.beginConfirmation(action: .send))
var confirmed = P()
precondition(confirmed.beginConfirmation(action: .send))
precondition(confirmed.confirm(action: .send))
confirmed.finish(.confirmed)
precondition(confirmed.stage == .sent)
precondition(!confirmed.beginConfirmation(action: .send))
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
assert "self.requiredStars() == price, self.checkoutPolicy.confirm(action: latestAction)" in setup
assert "dismissOnOutsideTap: false" in setup
topup = setup[setup.index("private func openTopUp("):setup.index("@objc private func proceed()")]
assert "starsContext?.add(balance:" in topup
assert "self?.requestBalanceRefresh()" in topup
assert "sendStarsPaymentForm" not in topup and "proceedWithStarGift" not in topup
assert "self.checkoutPolicy.beginTopUp(action: action)" in topup
send = setup[setup.index("private func proceedWithStarGift()"):setup.index("@objc private func previewTap()")]
assert "component.fixtureBalance == nil" in send
assert "self.checkoutPolicy.stage == .paying" in send
assert "BananaGiftCheckoutPolicy.matchesInvoice" in send
assert send.index("BananaGiftCheckoutPolicy.matchesInvoice") < send.index("sendStarsPaymentForm")
assert "case .done:" in send and "checkoutPolicy.finish(.confirmed)" in send
assert "case .externalVerificationRequired:" in send and "checkoutPolicy.finish(.verificationRequired)" in send
assert "starsContext.onUpdate" not in send
assert 'accessibilityIdentifier = "gift.checkout.action"' in setup
assert 'accessibilityIdentifier = "gift.checkout.summary"' in setup
assert 'accessibilityIdentifier = "gift.preview"' in setup
assert 'accessibilityIdentifier = "gift.close"' in setup
assert 'accessibilityIdentifier = "gift.keyboard.done"' in setup
assert "self?.deactivateInput()" in setup
assert "isShimmering: false" in setup
assert "buttonFill" in setup and "foregroundColor.readableThemeColor(on: buttonFill, minimumRatio: 4.5)" in setup
assert "offlineFixtureBalance" in setup and "777001" in setup
assert "gift-preview-insufficient" in fixture_src and "gift-preview-sufficient" in fixture_src and "gift-preview-unknown" in fixture_src
assert 'context.account.peerId == EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777001))' in fixture_src
assert 'subject: .starGift(gift, false), offlineFixtureBalance: balance' in fixture_src
print("Production preview marker, checkout UI, separate top-up, fresh confirmation, invoice, server-only success, accessibility and safe fixture wired.")
