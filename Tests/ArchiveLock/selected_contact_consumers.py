"""Compile real side-effect gates with synthetic Contacts/StoreKit boundaries.
No UIKit, address book, purchase, messages or account data is ever accessed."""
import os
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[2]
swiftc = os.environ.get("SWIFTC", "swiftc")
read = lambda path: (root / path).read_text()
writer = read("submodules/TelegramUI/Sources/DeviceContactDataManager.swift")
begin = writer.index("private struct DeviceContactAppendAdmission {")
end = writer.index("\n}", begin) + 2
writer_source = writer[begin:end].replace("private struct DeviceContactAppendAdmission", "struct DeviceContactAppendAdmission", 1)
settings = read("submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift")
begin = settings.index("public struct ArchiveCandidateCardIdentity:")
end = settings.index("public struct ArchiveCandidateCard:", begin)
identity_source = settings[begin:end]
native_fixture = r'''
import Foundation
enum EnginePeer { typealias Id = Int }
typealias DeviceContactStableId = String
struct CNContact {
    let identifier: String
    let givenName: String
    let familyName: String
    struct Phone { let stringValue: String }
    struct Labeled<Value> { let value: Value; let label: String? }
    let phoneNumbers: [Labeled<Phone>]
    let urlAddresses: [Labeled<String>]
    let extra: String
}
struct DeviceContactExtendedData: Equatable {
    let fields: [String]
    init(contact: CNContact) {
        self.fields = [contact.identifier,contact.givenName,contact.familyName,contact.extra] + contact.phoneNumbers.flatMap { [$0.value.stringValue,$0.label ?? ""] } + contact.urlAddresses.flatMap { [$0.value,$0.label ?? ""] }
    }
}
func parseAppSpecificContactReference(_ value: String) -> Int? {
    guard value.hasPrefix("fixture://peer/") else { return nil }
    return Int(value.dropFirst("fixture://peer/".count))
}
'''
native_tests = r'''
var allowed = true
let expected = ArchiveCandidateCardIdentity(givenName:"Fixture",familyName:"User",numbers:["*123"],labels:["home"])
let proof = DeviceContactAppendAdmission(expectedIdentity:expected,permittedAliases:[42],protectedPolicy:true,stillAllowed:{ allowed })
func card(id:String="fixture-card",first:String="Fixture",number:String="*123",label:String="home",urls:[String]=["fixture://peer/42"],extra:String="same")->CNContact {
    CNContact(identifier:id,givenName:first,familyName:"User",phoneNumbers:[.init(value:.init(stringValue:number),label:label)],urlAddresses:urls.map{.init(value:$0,label:"Telegram")},extra:extra)
}
var writes=0
precondition(proof.permitsCurrentCard(card(),stableId:"fixture-card"))
precondition(proof.commit { writes += 1 } && writes == 1)
precondition(!proof.permitsCurrentCard(card(id:"replacement"),stableId:"fixture-card"))
precondition(!proof.permitsCurrentCard(card(first:"Old"),stableId:"fixture-card"))
precondition(!proof.permitsCurrentCard(card(number:"*789"),stableId:"fixture-card"))
precondition(!proof.permitsCurrentCard(card(label:"work"),stableId:"fixture-card"))
precondition(!proof.permitsCurrentCard(card(urls:["fixture://peer/42","fixture://peer/51"]),stableId:"fixture-card"))
precondition(!proof.permitsCurrentCard(card(urls:["tg://resolve?domain=fixture"]),stableId:"fixture-card"))
allowed=false
precondition(!proof.permitsCurrentCard(card(),stableId:"fixture-card"))
precondition(!proof.commit { writes += 1 } && writes == 1)
allowed=true
enum MockError: Error { case write }
precondition(!proof.commit { throw MockError.write })
let ordinary = DeviceContactAppendAdmission(expectedIdentity:expected,permittedAliases:[42],protectedPolicy:false,stillAllowed:{ true })
precondition(ordinary.permitsCurrentCard(card(urls:["tg://resolve?domain=fixture"]),stableId:"fixture-card"))
var freshWrites=0
precondition(proof.commitFreshCard(original:card(),stableId:"fixture-card",read:{card()},perform:{freshWrites+=1}))
precondition(!proof.commitFreshCard(original:card(),stableId:"fixture-card",read:{card(extra:"changed")},perform:{freshWrites+=1}))
precondition(!proof.commitFreshCard(original:card(),stableId:"fixture-card",read:{card(id:"replacement")},perform:{freshWrites+=1}))
precondition(!proof.commitFreshCard(original:card(),stableId:"fixture-card",read:{nil},perform:{freshWrites+=1}))
precondition(!proof.commitFreshCard(original:card(),stableId:"fixture-card",read:{allowed=false;return card()},perform:{freshWrites+=1}))
precondition(freshWrites==1)
precondition(!commitScopedContactCreate(stillAllowed:{allowed},perform:{freshWrites+=1}))
allowed=true
precondition(commitScopedContactCreate(stillAllowed:{allowed},perform:{freshWrites+=1}) && freshWrites==2)
precondition(!commitScopedContactCreate(stillAllowed:{allowed},perform:{throw MockError.write}))
print("PASS 20 actual CN write/retained-card/create admission checks (synthetic; no Contacts store)")
'''
purchase = read("submodules/TelegramUI/Components/Stars/StarsPurchaseScreen/Sources/StarsPurchaseScreen.swift")
begin = purchase.index("        func buy(product: StarsProduct) {")
end = purchase.index("        func updateIsFocused", begin)
buy_source = purchase[begin:end]
purchase_fixture = r'''
import Foundation
final class Disposable {}
final class MetaDisposable { func set(_ d: Disposable) {} }
final class Signal<T,E> {
    var next: ((T)->Void)?
    init() {}
    func start(next: ((T)->Void)?=nil, error: ((E)->Void)?=nil) -> Disposable { self.next=next;return Disposable() }
    func emit(_ value:T){ self.next?(value) }
}
infix operator |> : AdditionPrecedence
func |> <T,U>(v:T,f:(T)->U)->U { f(v) }
func deliverOnMainQueue<T,E>(_ s:Signal<T,E>)->Signal<T,E> { s }
func take<T,E>(_ n:Int)->(Signal<T,E>)->Signal<T,E> {{s in s}}
enum PurchaseError: Error { case generic, network, notAllowed, cantMakePayments, assignFailed, tryLater, cancelled }
enum Status { case purchased }
enum AppStoreTransactionPurpose { case starsGift(peerId:Int,count:Int64,currency:String,amount:Int64); case stars(count:Int64,currency:String,amount:Int64,peerId:Int?) }
enum StarsPurchasePurpose { case gift(peerId:Int), generic
    var commercialPeerId:Int? { nil }
}
struct StoreProduct { var priceCurrencyAndAmount:(String,Int64) {("USD",1)} }
struct StarsProduct { let storeProduct=StoreProduct();let count:Int64=1 }
final class InAppPurchaseManager {
    var requests=0
    let result=Signal<Status,PurchaseError>()
    var terminalAdmission:(()->Bool)?
    func buyProduct(_ product:StoreProduct,purpose:AppStoreTransactionPurpose,terminalAdmission:(()->Bool)?=nil)->Signal<Status,PurchaseError>{requests+=1;self.terminalAdmission=terminalAdmission;return result}
}
final class Payments {
    let availability=Signal<Bool,Never>();var checks=0
    func canPurchasePremium(purpose:AppStoreTransactionPurpose)->Signal<Bool,Never>{checks+=1;return availability}
}
final class Engine { let payments=Payments() }
struct Strings {
    let Premium_Purchase_ErrorUnknown="error",Premium_Purchase_ErrorNetwork="error",Premium_Purchase_ErrorNotAllowed="error",Premium_Purchase_ErrorCantMakePayments="error",Premium_Purchase_ErrorTryLater="error",Common_OK="ok"
}
struct DataValue { let strings=Strings() }
final class PresentData { func with<T>(_ f:(DataValue)->T)->T{f(DataValue())} }
final class Shared { let currentPresentationData=PresentData() }
final class Ctx { let engine=Engine();let sharedContext=Shared();let inAppPurchaseManager:InAppPurchaseManager?=InAppPurchaseManager() }
enum Transition { case easeInOut(duration:Double) }
struct TextAlertAction { enum Style {case defaultAction}; init(type:Style,title:String,action:()->Void){} }
func textAlertController(context:Ctx,title:String?,text:String,actions:[TextAlertAction])->Int{0}
final class State {
    let context=Ctx()
    var canProceed:()->Bool
    var purchaseAdmission:()->(()->Bool)? { { self.canProceed } }
    let purpose=StarsPurchasePurpose.gift(peerId:42)
    let paymentDisposable=MetaDisposable()
    var progressProduct:StarsProduct?
    var completions=0
    init(_ valid:@escaping()->Bool){self.canProceed=valid}
    func updateInProgress(_ b:Bool){}
    func updated(transition:Transition){}
    func completion(_ n:Int64){completions+=1}
    func present(_ n:Int){}
    // REAL_BUY
}
'''
purchase_tests = r'''
var valid=true
let old=State{valid}
old.buy(product:StarsProduct())
precondition(old.context.engine.payments.checks == 1 && old.context.inAppPurchaseManager!.requests == 0)
valid=false
old.context.engine.payments.availability.emit(true)
precondition(old.context.inAppPurchaseManager!.requests==0 && old.progressProduct==nil)
let blocked=State{valid}
blocked.buy(product:StarsProduct())
precondition(blocked.context.engine.payments.checks==0)
valid=true
let fresh=State{valid}
fresh.buy(product:StarsProduct())
fresh.context.engine.payments.availability.emit(true)
precondition(fresh.context.inAppPurchaseManager!.requests==1)
precondition(fresh.context.inAppPurchaseManager!.terminalAdmission?()==true)
valid=false
precondition(fresh.context.inAppPurchaseManager!.terminalAdmission?()==false)
valid=true
fresh.context.inAppPurchaseManager!.result.emit(.purchased)
precondition(fresh.completions==1)
print("PASS 7 actual Stars purchase initiation checks (synthetic; no StoreKit)")
'''
with tempfile.TemporaryDirectory(prefix="selected-contact-consumers-") as temp:
    p = Path(temp)
    for label, data in (("native",native_fixture+identity_source+writer_source+"\n"+writer[writer.index("private func commitScopedContactCreate"):writer.index("private final class DeviceContactDataModernContext")].replace("private func","func",1)+native_tests),("purchase",purchase_fixture.replace("// REAL_BUY",buy_source)+purchase_tests)):
        src=p/(label+".swift");out=p/label;src.write_text(data)
        subprocess.run([swiftc,"-swift-version","5",str(src),"-o",str(out)],check=True)
        subprocess.run([str(out)],check=True)

# Structural proof for actual deferred call sites; full UIKit/StoreKit/Contacts
# interaction remains native QA. These are NOT counted as native executions.
shared = read("submodules/TelegramUI/Sources/SharedAccountContext.swift")
compose = read("submodules/TelegramUI/Sources/ComposeController.swift")
contact = read("submodules/PeerInfoUI/Sources/DeviceContactInfoController.swift")
gift = read("submodules/TelegramUI/Components/Gifts/GiftSetupScreen/Sources/GiftSetupScreen.swift")
stars = shared[shared.index("    public func makeStarsGiftController("):shared.index("    public func makePremiumGiftController(")]
assert "controller.validatedResult" in stars and "completion([peer.id], result.lease)" in stars
premium = shared[shared.index("    public func makePremiumGiftController("):shared.index("    public func makeGiftOptionsController(")]
assert "controller.validatedResult" in premium and "guard lease.isCurrent, let controller else" in premium
assert "if let completion, lease.isCurrent" in premium and "lease.ownPushed(purchaseController" in premium
secret = compose[compose.index("self.contactsNode.openCreateNewSecretChat ="):compose.index("self.contactsNode.openCreateContact =")]
assert "controller.validatedResult" in secret and "dismissSearch()" not in secret and "lease.ownPushed(chat" in secret
add = contact[contact.index("private func addContactToExisting("):contact.index("public func pushContactContextOptionsController(")]
assert "contactsController.validatedResult" in add and "stillAllowed: grant.sourceValid" in add
assert add.index("confirmExistingContactCard(") < add.index("contactDataManager.appendContactData(")
assert "confirmExistingContactCard(context: context, stableId: stableId, expectedIdentity: contactCardIdentity(updated.basicData)" in add
assert "admission.commitFreshCard(original: current" in writer and "try? self.store.unifiedContact(withIdentifier: stableId, keysToFetch: keysToFetch)" in writer
assert "guard commitScopedContactCreate(stillAllowed: stillAllowed, perform: { try self.store.execute(saveRequest) })" in writer
assert "DeviceContactPresentationLease.owning(controller)?.isCurrent != false" in gift
print("PASS: exact deferred consumer wiring; native interaction not exercised")
