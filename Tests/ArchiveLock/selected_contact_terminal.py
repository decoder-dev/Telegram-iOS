"""Real source terminal RPC, StoreKit preparation/once/context retirement and cache CAS.
Synthetic Postbox/store/payment inventory, not Apple SDK, real payments or contacts."""
import os, subprocess, tempfile
from pathlib import Path
root = Path(__file__).resolve().parents[2]
read = lambda p: (root / p).read_text()
kit = Path(os.environ.get("SWIFT_SIGNAL_KIT_ROOT", root/"submodules/SSignalKit/SwiftSignalKit/Source"))
core="submodules/TelegramCore/Sources/"
ui="submodules/TelegramUI/"
store=read("submodules/InAppPurchaseManager/Sources/InAppPurchaseManager.swift")
cache=read(core+"TelegramEngine/ItemCache/TelegramEngineItemCache.swift")
effect=read(core+"State/CallSessionManager.swift")
def part(s,a,b):
    i=s.index(a);return s[i:s.index(b,i+len(a))]
def order(s,*needles):
    i=0
    for p in needles:i=s.index(p,i)+len(p)
# Exact product leaf wiring, not synthetic substitute claims.
for path, func, rpc in [
    ("Peers/CreateSecretChat.swift","func _internal_createSecretChat(","messages.requestEncryption"),
    ("Payments/Stars.swift","func _internal_sendStarsPaymentForm(","payments.sendStarsForm"),
    ("Contacts/ImportContact.swift","func _internal_importContact(","contacts.importContacts"),
    ("Contacts/ImportContact.swift","func _internal_addContactInteractively(","contacts.addContact"),
    ("Payments/StarGifts.swift","func _internal_transferStarGift(","payments.transferStarGift"),
]:
    source=read(core+"TelegramEngine/"+path)
    source=source[source.index(func):]
    order(source,"callHistoryAuthorizedEffect(admission: admission", "account.network.request(Api.functions."+rpc)
compose=read(ui+"Sources/ComposeController.swift")
assert "createSecretChat(peerId: peer.id, admission: { lease.isCurrent })" in compose
gift=read(ui+"Components/Gifts/GiftSetupScreen/Sources/GiftSetupScreen.swift")
assert "buyProduct(storeProduct, quantity: quantity, purpose: purpose, terminalAdmission:" in gift
order(gift,"var admissionDenied = false","admissionDenied = true","sendStarsPaymentForm(formId: inputData.form.id, source: source, admission: admission)","case _ where admissionDenied:")
transfer=read(core+"TelegramEngine/Payments/StarGifts.swift")
transfer=part(transfer,"func _internal_transferStarGift(","func _internal_upgradeStarGift(")
assert "_internal_sendStarsPaymentForm(account: account, formId: paymentForm.id, source: source, admission: admission)" in transfer
assert "_internal_transferStarGift(account: account, prepaid: true, reference: reference, peerId: peerId, admission: admission)" in transfer
options=read(ui+"Components/Gifts/GiftOptionsScreen/Sources/GiftOptionsScreen.swift")
assert options.count("transferStarGift(prepaid: gift.transferStars == 0, reference: reference, peerId: peer.id, admission: lease.map") == 2
order(gift,"let complete: () -> Void = {","guard selectionLease?.isCurrent != false","for controller in controllers.reversed() where selectionLease == nil","selectionLease?.ownPushed(chatController","navigationController.setViewControllers(controllers, animated: selectionLease == nil)","let expectedDestination","selectionLease?.isCurrent != false","selectionLease?.ownPresented(tooltipController)")
selfgift=read(ui+"Components/Gifts/GiftSetupScreen/Sources/GiftSelfPurchase.swift")
assert "sendStarsPaymentForm(formId: inputData.form.id, source: source, admission: selectionLease.map" in selfgift
auction=read(ui+"Components/Gifts/GiftViewScreen/Sources/GiftAuctionBidScreen.swift")
order(auction[auction.index("private func commitBid"):],"selectionLease = DeviceContactPresentationLease.owning(controller)","selectionLease?.isCurrent != false","sendStarsPaymentForm(formId: inputData.form.id, source: source, admission: admission)")
new=read(ui+"Components/Contacts/NewContactScreen/Sources/NewContactScreen.swift")
order(new,"let sourceValid = selectionLease?.captureSourceValidation()","let admission: (() -> Bool)?","addContactInteractively(","admission: admission","importContact(","admission: admission","createContactWithData(composedContactData, stillAllowed: $0)")
order(store,"if let scoped = context.scopedSubmission, let terminalAdmission","insertScopedPendingPurchase(","Queue.mainQueue().async","let payment = SKMutablePayment","withExtendedLifetime((self, context))","scoped.submitIfCurrent","SKPaymentQueue.default().transactions.contains","terminalAdmission()","SKPaymentQueue.default().add(payment)")
assert "current.productId == productId && current.preparationId == id" in store
assert "if self.paymentContexts[product.id]?.scopedSubmission != nil" in store
assert "removeScopedPendingPurchase(engine: preparationEngine, productId: productIdentifier, id: scoped.id)" in store
assert "self.preparationId = try container.decodeIfPresent(UUID.self" in store
assert "try container.encodeIfPresent(self.preparationId" in store
# Exact source extraction includes the actual scope registration, callback, cache and queue-retirement body, not copies.
source=Path(__file__).with_name("selected_contact_terminal.swift.txt").read_text()
source=source.replace("// @@EFFECT",part(effect,"func callHistoryAuthorizedEffect<","private func requestCallSession("))
source=source.replace("// @@SCOPE",part(store,"    private final class ScopedPurchaseSubmission {","    private final class PaymentTransactionContext {").replace("private final class","final class",1))
source=source.replace("// @@CACHE\n",part(cache,"        public func putIfAbsent<","        public func remove(collectionId:").replace("public func ","func "))
source=source.replace("// @@CACHE_BRIDGE\n",part(store,"private func insertScopedPendingPurchase(","private func updatePendingInAppPurchaseState(").replace("private func ","func "))
source=source.replace("// @@CONTEXTS",part(store,"    private var paymentContexts:","    private var finishedSuccessfulTransactions").replace("private var","var",1))
source=source.replace("// @@DISPATCH",part(store,"                    if let scoped = context.scopedSubmission, let terminalAdmission {","                    context.preparationDisposable.set((updatePendingInAppPurchaseState("))
source=source.replace("// @@RETIRE",part(store,"            // A StoreKit transaction observed before the scoped attempt's","            let paymentContexts = self.paymentContexts"))
swiftfiles=['Atomic','Bag','Disposable','Lock','Queue','Subscriber','Promise','Signal','Signal_Combine','Signal_Meta','Signal_Mapping','Signal_Single','Signal_SideEffects','Signal_Take','Signal_Timing','Timer','ForkInstrumentation']
with tempfile.TemporaryDirectory(prefix="banana-selection-terminal-") as tmp:
    d=Path(tmp); (d/"main.swift").write_text(source)
    (d/"Dispatch.swift").write_text((kit/"Signal_Dispatch.swift").read_text().split("public func deliverOn<T, E>(_ threadPool:",1)[0])
    # Linux Foundation does not re-export CoreFoundation; add only the
    # import in disposable test copies of SSignalKit (implementation unchanged).
    files=[]
    for f in swiftfiles:
        out=d/(f+".swift")
        out.write_text("import CoreFoundation\n"+(kit/(f+".swift")).read_text())
        files.append(str(out))
    subprocess.run([os.environ.get("SWIFTC","swiftc"),"-swift-version","5","-suppress-warnings","-module-cache-path",str(d/"cache"),"-o",str(d/"test"),*files,str(d/"Dispatch.swift"),str(d/"main.swift")],check=True)
    subprocess.run([str(d/"test")],check=True)
print("PASS exact production terminal call-site wiring; Apple/native and live service interaction not executed")
