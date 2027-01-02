"""Run the actual selection projection, submission and pill retirement against narrow host doubles."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

root = Path(__file__).resolve().parents[2]

def method(source, signature):
    begin = source.index(signature)
    line_end = source.index("\n",begin)
    if "func " in signature:
        opening = source.rindex(" {",begin,line_end) + 1
    else:
        opening = source.index("{",begin,line_end)
    depth = 0
    for i in range(opening, len(source)):
        depth += (source[i] == "{") - (source[i] == "}")
        if not depth:
            end = i + 1
            break
    return source[begin:end]

def src(rel): return (root / rel).read_text()
ui = src("submodules/TelegramUI/Sources/ContactMultiselectionController.swift")
node = src("submodules/TelegramUI/Sources/ContactMultiselectionControllerNode.swift")
tokens = src("submodules/TelegramUI/Components/Chat/EditableTokenListNode/Sources/EditableTokenListNode.swift")
controller = src("submodules/ContactListUI/Sources/ContactsController.swift")
assert "self.tokenListNode.retireSelectionTokens()" in node and "self.footerPanelNode?.retireSelectionButton()" in node
assert "self.contactsNode.visibleEditableTokens.isEmpty" in ui
assert "guard let self, validateSelection(), validatePeers()" in controller
assert "guard validatePeers() else { restorePending(); return true }" in controller
assert "selectionStateSignal" not in controller
layout = node[node.index("    func containerLayoutUpdated("):node.index("    func animateIn()")]
assert layout.index("self.tokenListNode.updateLayout(") < layout.index("self.chatArchiveGate?.didPaint(pending)") < layout.index("self.tokenListNode.isHidden = covered")
assert "self.chatArchiveGate?.renderedActionValidation()" in node
lease = src("submodules/AccountContext/Sources/DeviceContactPresentationLease.swift")
vcard = src("submodules/PeerInfoUI/Sources/DeviceContactInfoController.swift")
new_contact = src("submodules/TelegramUI/Components/Contacts/NewContactScreen/Sources/NewContactScreen.swift")
assert "archiveTransfer(for: [peer], origin: stillAllowed)" in controller and "value.basicData == expected" in controller and "proof.permitsExtendedData(stableId: id, data: value)" in controller and "stillAllowed()" in controller
assert "guard lease.ownPushed(card, navigation: navigation)" in controller
assert "guard current() else { return }\n                    UIPasteboard.general.string = value" in vcard
for binding in ["ownPresented(contextMenuController)", "ownPushed(value, navigation:", "ownPresented(value)", "deviceContactPresentationLease: lease", "ownPushed(contactsController,", "ownPresented(screen)", "ownPresented(composer)"]:
    assert binding in vcard, binding
for binding in ["ownPushed(countryController", "ownPushed(infoController", "ownPushed(scanController", "ownPresented(composer)"]:
    assert binding in new_contact, binding
# The deferred write uses the captured lease, not an unchecked replacement
# property. Pin immediate admission, the independent phone-write grant, and
# the checks that suppress completion after revocation.
completion = new_contact.split("fileprivate func complete(result:", 1)[1]
assert completion.index("let selectionLease = self.deviceContactPresentationLease") < completion.index("guard selectionLease?.isCurrent != false else { return }") < completion.index("let sourceValid = selectionLease?.captureSourceValidation()") < completion.index("let admission: (() -> Bool)? = selectionLease.map { lease in { lease.isCurrent } }") < completion.index("self.context.engine.contacts.addContactInteractively(")
assert "guard !result.syncContactToPhone || selectionLease == nil || sourceValid != nil else { return }" in completion
assert completion.count("admission: admission") >= 2
assert "if self?.deviceContactPresentationLease?.isCurrent != false, !result.syncContactToPhone" in completion
assert "if let self, self.deviceContactPresentationLease?.isCurrent != false, let contactIdAndData" in completion
assert "createContactWithData(composedContactData, stillAllowed: $0)" in completion
scoped_url = vcard[vcard.index('    openUrlImpl = '):vcard.index('    displayCopyContextMenuImpl = ')]
assert scoped_url.index('ownPresented(prompt)') < scoped_url.index('return\n        }\n        context.sharedContext.openExternalUrl') and 'lease.ownPresented(safari)' in scoped_url
nav = src("submodules/TelegramUI/Sources/NavigateToChatController.swift")
params = src("submodules/AccountContext/Sources/AccountContext.swift")
assert "deviceContactPresentationLease: self.deviceContactPresentationLease" in params
for required in ["origin.replacePendingNavigation", "origin.finishPendingNavigation(ticket)", "gate.confirmedAction(receipt, peers: candidates)",
                 "origin.derived(alsoValid: destination)", "gate.setCovered = { [weak child]", "candidates.insert(secret.regularPeerId)",
                 "guard scopedLease?.isCurrent != false", "if requiresAgeVerification, let scopedLease", "if matches && scopedLease == nil",
                 "scopedLease?.ownPushed(controller", "scopedLease.ownPushed(controller", "lease.ownPresented(notice)"]:
    assert required in nav, required
fixture = r"""
import Foundation
struct EnginePeer { typealias Id = Int64; let id: Id }
struct EditableTokenListToken { enum Subject {case peer(EnginePeer),category}; let id: AnyHashable, subject:Subject }
enum ContactListPeerId: Hashable { case peer(Int64); case deviceContact(String) }
struct State { var selectedPeerIndices: [ContactListPeerId:Int] }
final class List {
    var epoch = 0, open = false, revokeOnRead = false
    var raw: State? = State(selectedPeerIndices: [:])
    var selectionState: State? { if revokeOnRead { epoch += 1 }; return raw }
    func archiveSelectionValidation() -> (() -> Bool)? {
        guard open else { return nil }
        let e = epoch
        return { [weak self] in self?.open == true && self?.epoch == e }
    }
}
class MetaDisposable { func set(_ d:MetaDisposable?){} }
class Decisions {
    let receipt:ArchiveCandidateListGate.Receipt
    init(_ r:ArchiveCandidateListGate.Receipt){receipt=r}
    func start(next:(ArchiveCandidateListGate.Receipt)->Void)->MetaDisposable { next(receipt); return MetaDisposable() }
}
class ArchiveCandidateListGate {
    struct Receipt { let hidden: Set<Int64> }
    var hidden=Set<Int64>(), epoch=0, open=false
    func decisions(for ids:Set<Int64>)->Decisions { epoch += 1; open=false; return Decisions(Receipt(hidden:hidden.intersection(ids))) }
    func renderedActionValidation()->(()->Bool)? { guard open else{return nil};let e=epoch;return {[weak self] in self?.open==true && self?.epoch==e} }
}
class ChatListNode { var currentState = ChatState(), changed:(()->Void)?; func updateState(_ f:(ChatState)->ChatState){currentState=f(currentState);changed?()} }
struct ChatState { var selectedPeerIds = Set<Int64>(); var selectedAdditionalCategoryIds = Set<Int>();var selectedPeerMap=[Int64:EnginePeer]() }
enum Content { case contacts(List), chats(ChatListNode) }
class ParentNode {
    var contentNode: Content
    init(_ c: Content) { contentNode = c }
    var editableTokens = [EditableTokenListToken]()
    var chatArchiveGate:ArchiveCandidateListGate?;var chatInputs:(ids:Set<Int64>,categories:Set<Int>,revision:UUID)?
    var chatPaintedRevision:UUID?, chatReceiptToPaint:ArchiveCandidateListGate.Receipt?, requestSelectionChromeLayout:(()->Void)?
    let chatDecisions=MetaDisposable()
    func selectionCoverChanged(_ c:Bool){}
    VALIDATION
    CHATTOKENS
    INPUTS
    PROJECT
    COVERED
}
enum Result { case result(peerIds: [ContactListPeerId], additionalOptionIds: [Int]) }
enum Signal { case single(Result) }
class Sink { var latest: ([ContactListPeerId], [Int])?; func set(_ s: Signal) { if case let .single(.result(ids, opts))=s { latest=(ids,opts) } } }
class Parent { let contactsNode: ParentNode; init(_ n: ParentNode) { contactsNode=n }; let _result=Sink()
    SUBMIT
}
class View { var accessibilityCustomActions: [Int]? = [42] }
class Node { var isHidden=false, accessibilityElementsHidden=false, removed=false; let view=View(); func removeFromSupernode() { removed=true } }
class TokenNode:Node {}
class Scroll:Node { var subnodes:[Node]? }
class TokenBox {
    var selectedTokenId:Int?=7, tokenNodes=[TokenNode](); let scrollNode=Scroll()
    RETIRE
}
final class Weak<T:AnyObject> { weak var value:T?; init(_ t:T){value=t} }
class TransientView { var isHidden=false, accessibilityElementsHidden=false }
class ViewController { let view=TransientView(); var didDismiss=false; func dismiss(){ precondition(view.isHidden && view.accessibilityElementsHidden); didDismiss=true } }
LEASECLASS
class Transients {
    var archiveCardLeases:[DeviceContactPresentationLease]=[]
    private var archiveTransientViews:[(Weak<ViewController>, () -> Bool, () -> Void)]=[]
    TRACK
    REVOKE
}
func check(_ value:Bool, _ label:String){precondition(value,label)}
LINKDEST
for raw in ["https://example.com/path", "example.com/index", "mailto:one@example.com", "tg://resolve?domain=clear_name"] { check(DeviceContactLinkDestination.parse(raw) != nil,"ordinary web/email") }
for raw in ["tg://resolve?domain=name&start=secret", "vless://value", "javascript:alert(1)", "file:///tmp/x", "https://safe.example@other.example", "https://", "https://a.example\\@b.example", "mailto:one@example.com?bcc=more@example.com", "mailto:a%0Ab@example.org"] { check(DeviceContactLinkDestination.parse(raw) == nil, "unowned/misleading destination: " + raw) }
let list=List(), chats=ChatListNode()
let node=ParentNode(.contacts(list)), p=Parent(node)
let outgoing:Int64=99, normal:Int64=7, ordinary2:Int64=42
node.editableTokens=[outgoing,normal,ordinary2].map{EditableTokenListToken(id: $0,subject:.peer(EnginePeer(id:$0)))}
list.raw=State(selectedPeerIndices:[.peer(outgoing):3,.peer(normal):1,.peer(ordinary2):2])
check(node.isSelectionCovered && node.visibleEditableTokens.isEmpty,"startup closed")
p.rightNavigationButtonPressed(); check(p._result.latest == nil,"unpainted send")
list.open=true
list.raw=State(selectedPeerIndices:[.peer(normal):10,.peer(ordinary2):2])
check(node.visibleEditableTokens.map{$0.id} == [normal,ordinary2],"model-only protected token dropped, ordinary retained")
p.rightNavigationButtonPressed()
check(p._result.latest?.0 == [.peer(ordinary2),.peer(normal)], "submit current exact ordered filtered set")
p._result.latest=nil; list.revokeOnRead=true
p.rightNavigationButtonPressed(); check(p._result.latest == nil,"revocation between read and dispatch")
list.revokeOnRead=false; list.open=false
check(node.visibleEditableTokens.isEmpty && node.isSelectionCovered,"warm relock")
node.contentNode = .chats(chats)
let gate=ArchiveCandidateListGate();node.chatArchiveGate=gate
chats.currentState.selectedPeerIds=[normal,outgoing]; chats.currentState.selectedAdditionalCategoryIds=[9,2]
node.editableTokens.append(EditableTokenListToken(id:9,subject:.category))
chats.changed={ node.updateChatSelection(chats) }
gate.hidden=[outgoing]; node.updateChatSelection(chats)
check(chats.currentState.selectedPeerIds == [normal],"offscreen protected ID removed from preset")
p._result.latest=nil;p.rightNavigationButtonPressed();check(p._result.latest==nil && node.visibleEditableTokens.isEmpty,"decisions are not paint")
gate.open=true; node.chatPaintedRevision=node.chatInputs!.revision
check(node.visibleEditableTokens.map{$0.id} == [AnyHashable(normal),AnyHashable(9)],"late raw token rejected but ordinary peers and category retained")
p.rightNavigationButtonPressed(); check(p._result.latest?.0 == [.peer(normal)] && p._result.latest?.1 == [2,9],"guarded chat completion")
let prior=node.selectionValidation()!
chats.currentState.selectedAdditionalCategoryIds=[4];node.updateChatSelection(chats)
check(!prior() && node.isSelectionCovered,"category changes revoke original action even with same peers")
gate.open=true;node.chatPaintedRevision=node.chatInputs!.revision;gate.epoch+=1;gate.open=false
check(node.isSelectionCovered && node.visibleEditableTokens.isEmpty,"warm relock suppresses chat branch too")
let box=TokenBox(), live=TokenNode(), animatingOut=TokenNode(), search=Node()
box.tokenNodes=[live]; box.scrollNode.subnodes=[search,live,animatingOut]
box.retireSelectionTokens()
check(box.tokenNodes.isEmpty && box.selectedTokenId == nil,"no stale interaction target")
for n in [live,animatingOut] {check(n.removed && n.isHidden && n.accessibilityElementsHidden && n.view.accessibilityCustomActions==nil,"animation orphan and actual AX removed")}
check(!search.removed && !search.isHidden,"search field retained")
let transients=Transients(), locked=ViewController(), ordinary=ViewController()
var rollback=0, valid=true
transients.trackArchiveTransient(locked,valid:{valid},revoked:{ rollback += 1 })
transients.trackArchiveTransient(ordinary,valid:{true})
transients.retireInvalidArchiveTransients();check(!locked.didDismiss,"ordinary undo survives selection mutation")
valid=false;transients.retireInvalidArchiveTransients();transients.retireInvalidArchiveTransients()
check(locked.didDismiss && rollback==1 && !ordinary.didDismiss,"only invalid overlay/undo retired")
var granted=true, trace=[String]()
let lease=DeviceContactPresentationLease(valid:{granted}), unrelated=DeviceContactPresentationLease(valid:{true})
transients.archiveCardLeases=[lease,unrelated]
var card:ViewController?=ViewController()
let child=ViewController(), overlay=ViewController(), stillThere=ViewController()
func track(_ v:ViewController,_ id:String,_ l:DeviceContactPresentationLease){
    check(l.track(v,hide:{x in x.view.isHidden=true;x.view.accessibilityElementsHidden=true;trace.append("hide " + id)},close:{x in x.dismiss();trace.append("close " + id)}), "lease should track")
}
track(card!,"card",lease);track(child,"child",lease);track(overlay,"menu",lease);track(stillThere,"ordinary",unrelated);card=nil
var copied:String?
func copy(_ value:String) { let current={lease.isCurrent}; PASTE }
copy("before"); check(copied=="before","ordinary copy permitted")
granted=false; transients.retireInvalidArchiveTransients();copy("stale")
check(copied=="before" && !lease.isCurrent && !stillThere.didDismiss,"revoke prevents stale clipboard and leaves unrelated route intact")
check(trace==["hide child","hide menu","close menu","close child"],"weak root gone; all visible trees hidden before closing deepest first")
granted=true; transients.retireInvalidArchiveTransients();copy("after reuse")
check(copied=="before" && !lease.track(overlay,hide:{_ in},close:{_ in}) && trace.count==4,"stale lease never revives or dismisses twice")
let rootLease=DeviceContactPresentationLease(valid:{true});var permission=true
let derived=rootLease.derived(alsoValid:{permission})!
let viewA=ViewController(), viewB=ViewController(), viewC=ViewController()
track(viewA,"root",rootLease);track(viewB,"derived",derived);track(viewC,"sibling",rootLease)
var cancelled=0
let firstTicket=rootLease.replacePendingNavigation(cancel:{cancelled+=1})!
let secondTicket=rootLease.replacePendingNavigation(cancel:{cancelled+=1})!
check(!rootLease.finishPendingNavigation(firstTicket) && rootLease.finishPendingNavigation(secondTicket) && cancelled==1,"latest pending only")
let ticket3=rootLease.replacePendingNavigation(cancel:{cancelled+=1})!
trace.removeAll();rootLease.revoke()
check(!rootLease.finishPendingNavigation(ticket3) && cancelled==2 && !derived.isCurrent,"pending work and derived lease cancelled")
check(trace.prefix(3).allSatisfy{$0.hasPrefix("hide")} && trace.suffix(3).allSatisfy{$0.hasPrefix("close")},"entire two-level subtree hidden before any close")
let stillValid=DeviceContactPresentationLease(valid:{true});permission=true
let target=stillValid.derived(alsoValid:{permission})!, targetView=ViewController()
track(targetView,"destination",target);permission=false;target.revokeIfNeeded()
check(stillValid.isCurrent && !target.isCurrent && targetView.didDismiss,"changing target protection only retires that child")
var original:DeviceContactPresentationLease?=DeviceContactPresentationLease(valid:{true})
let otherSource=DeviceContactPresentationLease(valid:{true})
let transferred=original!.derived(alsoValid:{otherSource.isCurrent})!
check(otherSource.ownDerived(transferred),"both sources adopted")
weak var heldOrigin=original
original=nil
check(heldOrigin != nil && transferred.isCurrent,"ordinary parent dismissal does not revoke transferred intent")
let mergedChild=ViewController();track(mergedChild,"joint",transferred)
otherSource.revoke()
check(!transferred.isCurrent && mergedChild.didDismiss,"a second origin revokes the actual descendant too")
var nativeOK = true
let native=DeviceContactPresentationLease(valid:{true}, sourceValid:{nativeOK})
let write=native.captureSourceValidation()!
check(write() && stillValid.captureSourceValidation()==nil,"UI-only cannot authorize background side effects")
let childScope=native.derived(alsoValid:{true},sourceValid:{true})!
let childWrite=childScope.captureSourceValidation()!
nativeOK=false
check(!childWrite() && !write(),"stamps stop work before main retirement")
nativeOK=true; native.revoke()
check(!childWrite() && !write(),"local revoke is permanent for both background grants")
print("PASS: current filtered selection, delayed actions, live/exiting pills, nested vCard weak ownership and two-phase AX retirement, stale Copy blocked")

"""
for marker, definition in {
    'LINKDEST': vcard[vcard.index('private enum DeviceContactLinkDestination'):vcard.index('private enum DeviceContactInfoAction')],
    'LEASECLASS': lease[lease.index('public final class'):lease.index('    @discardableResult public func ownPushed')]+'}',
    'PASTE':vcard[vcard.rindex('guard current()',0,vcard.index('UIPasteboard.general.string = value')):vcard.index('UIPasteboard.general.string = value')+len('UIPasteboard.general.string = value')].replace('UIPasteboard.general.string','copied'),
    'VALIDATION': method(node, '    func selectionValidation()'),
    'CHATTOKENS': method(node, '    private func tokensForChats('),
    'INPUTS': method(node, '    private func updateChatSelection(').replace('private func','func'),
    'PROJECT': method(node, '    var visibleEditableTokens:'),
    'COVERED': method(node, '    var isSelectionCovered:'),
    'SUBMIT': method(ui, '    @objc func rightNavigationButtonPressed()').replace('@objc ', ''),
    'RETIRE': method(tokens, '    public func retireSelectionTokens()'),
    'TRACK': method(controller, '    func trackArchiveTransient('),
    'REVOKE': method(controller, '    func retireInvalidArchiveTransients()')
}.items():
    fixture = fixture.replace(marker, definition)
with TemporaryDirectory() as d:
    main = Path(d) / 'main.swift'
    main.write_text(fixture)
    subprocess.run(['swiftc', '-swift-version', '5', str(main), '-o', str(Path(d)/'check')], check=True)
    subprocess.run([str(Path(d)/'check')], check=True)
