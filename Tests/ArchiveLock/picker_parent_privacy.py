"""Compile and exercise the real selection gate inputs, projections and receipt boundaries without UIKit."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

root = Path(__file__).resolve().parents[2]
def src(p): return (root / p).read_text()
def region(s, start, end): return s[s.index(start):s.index(end,s.index(start))]
def method(s, start):
    a=s.index(start); line=s.index('\n',a); b=s.rindex(' {',a,line)+1
    n=0
    for i in range(b,len(s)):
        n += (s[i]=='{') - (s[i]=='}')
        if not n: return s[a:i+1].replace('private ','').replace('fileprivate ','')
    raise AssertionError(start)

prefix='submodules/TelegramUI/Components/PeerSelectionController/Sources/'
n=src(prefix+'PeerSelectionControllerNode.swift')
c=src(prefix+'PeerSelectionController.swift')
a=src('submodules/TelegramUI/Sources/ContactSelectionController.swift')
b=src('submodules/TelegramUI/Sources/ContactSelectionControllerNode.swift')
attach=src('submodules/AttachmentUI/Sources/AttachmentController.swift')
panel=src('submodules/AttachmentUI/Sources/AttachmentPanel.swift')
peer_options=src('submodules/AccountContext/Sources/PeerSelectionController.swift')
community=src('submodules/TelegramUI/Components/Communities/CommunityViewScreen/Sources/CommunityViewScreen.swift')
for lower in [attach,panel]:
    assert 'let requiresValidation = privacy != nil' in lower and 'return !requiresValidation &&' in lower
assert 'updateSelectionCount(source.currentVisibleSelectionCount, animated: false)' in attach
assert 'retireInvalidSurfaces(force: true)' in a and 'guard !selectedPeers.isEmpty, valid()' in a
assert b.count('weak var issuingSearch')==2 and b.count('origin.archiveActionValidation(for: peer)?() == true')==2
assert 'selectionStateUpdated =' not in n and 'requestOpenValidatedPeer?(peer, nil, true, valid)' in n
assert 'guard valid() else { return }\n                    self?.openPeerForSelection' in c
assert 'makePresentationLease(valid).ownPresented(contextController)' in n and 'makePresentationLease(valid).ownPresented(actionSheetController)' in n
assert 'guard valid(), let strongSelf = self, let textInputPanelNode' in n
assert 'self.bindSelectedChatSource()' in n and 'bindSelectedChatSource()' in c
assert 'list.currentState.selectedPeerMap' in n and 'let result = input.deliverable(' in n
assert 'self.countPanelNode?.retireBadge()' in n and 'self.navigationItem.titleView = fresh' in c

fixture=r'''
import Foundation
struct Secret:Equatable { let id:Int,regularPeerId:Int }
struct Channel:Equatable { let id:Int,isMonoForum:Bool,linkedMonoforumId:Int? }
enum EnginePeer: Equatable { typealias Id=Int;case user(Int),secretChat(Secret),channel(Channel);var id:Int {switch self {case let .user(id):return id;case let .secretChat(c):return c.id;case let .channel(c):return c.id}} }
PEERIDS
enum ContactListPeer { case peer(EnginePeer,Bool,Int?);case card }
struct ChatState {var selectedPeerIds=Set<Int>(),selectedPeerMap=[Int:EnginePeer]()}
class Chats { var currentState=ChatState() }
class List { var selectedPeers=[ContactListPeer](),receipt:Int?=nil
    func archiveSelectionValidation()->(()->Bool)? {guard let r=receipt else{return nil};return{[weak self] in self?.receipt==r}}
}
class Gate {var nonce:Int?;func renderedActionValidation()->(()->Bool)?{guard let n=nonce else{return nil};return{[weak self] in self?.nonce==n}}}
typealias ChatListNode=Chats
class Parent {
    PROJECTION
    var contactListActive=false,tabRevision=UUID(),inputRevision=UUID(),paintedRevision:UUID?
    var selectedChatGate:Gate?, watchedChatList:Chats?,activeChats:Chats?,chatProjection:ChatSelectionProjection?,contactListNode:List?
    INPUTS
    VALIDATION
    SELECTED
}
class FakeController {let contactsNode=ContactNode()}
class ContactNode {let contactListNode=CountList()}
class CountList {
    var state=State(),nonce:Int?=nil,changesOnRead=false
    struct State {var selectedPeerIndices:[Int:Int]=[:]}
    var selectionState: State? {if changesOnRead {nonce=nil};return state}
    func archiveSelectionValidation()->(()->Bool)? {guard let n=nonce else{return nil};return{[weak self] in self?.nonce==n}}
}
class Context {var contextRevision=UUID(),controller:FakeController?=FakeController()
    COUNT
    CAPTURE
}
let ordinary=EnginePeer.user(1), other=EnginePeer.user(9), alias=EnginePeer.user(22), secret=EnginePeer.secretChat(Secret(id:8,regularPeerId:22))
let stale=EnginePeer.user(77)
let map=[1:ordinary,9:other,22:alias,8:secret,77:stale,31:other]
let p=Parent(), l=Chats(), g=Gate()
p.activeChats=l;p.watchedChatList=l;p.selectedChatGate=g
l.currentState.selectedPeerIds=[1,8,31];l.currentState.selectedPeerMap=map
let input=p.inputs(l)
precondition(input.candidates==[1,8,22,31]);precondition(input.rejected([22,77])==[8])
let linked=EnginePeer.channel(Channel(id:50,isMonoForum:true,linkedMonoforumId:22))
let ordinaryChannel=EnginePeer.channel(Channel(id:51,isMonoForum:false,linkedMonoforumId:22))
precondition(peerSelectionPrivacyCandidateIds(linked)==[50,22] && peerSelectionPrivacyCandidateIds(ordinaryChannel)==[51])
let linkedSelection=Parent.ChatSelectionProjection(ids:[50],map:[50:linked,22:alias])
precondition(linkedSelection.candidates==[50,22] && linkedSelection.rejected([22])==[50])

precondition(Set(input.deliverable(map).1.keys)==[1,8,22],"deselected/forged map keys never returned")
p.chatProjection=input
precondition(p.selectedPeers.0.isEmpty,"decision not paint")
p.paintedRevision=p.inputRevision;g.nonce=13
precondition(Set(p.selectedPeers.1.keys)==[1,8,22],"ordinary selection and required secret alias retained")
let original=p.selectionValidation()!
l.currentState.selectedPeerIds=[9,8,31]
precondition(!original() && p.selectedPeers.0.isEmpty,"same count but different selection")
l.currentState.selectedPeerIds=[1,8,31]; l.currentState.selectedPeerMap[8] = .secretChat(Secret(id:8,regularPeerId:77))
precondition(!original(),"same selected IDs but secret alias changed")
l.currentState.selectedPeerMap=map;g.nonce=nil
precondition(!original(),"warm revocation before repaint callback")
g.nonce=14
precondition(!original() && p.selectionValidation()!(),"new grant cannot revive old sheet")
let tabProof=p.selectionValidation()!
p.tabRevision=UUID();p.contactListActive=true
let contacts=List();p.contactListNode=contacts;contacts.selectedPeers=[.peer(ordinary,false,nil),.card]
precondition(p.selectedPeers.0.isEmpty)
contacts.receipt=3;let cproof=p.selectionValidation()!
precondition(p.selectedPeers.0==[ordinary] && !tabProof())
contacts.receipt=nil;precondition(!cproof() && p.selectedPeers.0.isEmpty)
contacts.receipt=4;p.contactListActive=false;p.tabRevision=UUID()
precondition(!cproof() && !tabProof(),"tab replacement invalidates original action permanently")
let ctx=Context(), list=ctx.controller!.contactsNode.contactListNode
list.state.selectedPeerIndices=[4:0,7:1];precondition(ctx.currentVisibleSelectionCount==0)
list.nonce=2;let delayed=ctx.captureSelectionValidation()!
precondition(ctx.currentVisibleSelectionCount==2)
ctx.contextRevision=UUID();precondition(!delayed(),"attachment switched while scheduling")
list.changesOnRead=true;precondition(ctx.currentVisibleSelectionCount==0,"permission revoked during count read")
print("PASS: source-extracted selected IDs/map, aliases/mismatches, both picker tabs, warm/stale revisions, attachment count/scheduling")
'''
for marker,definition in [
    ('PEERIDS',method(peer_options,'public func peerSelectionPrivacyCandidateIds(').replace('public func','func')),
    ('PROJECTION',region(n,'    private struct ChatSelectionProjection:', '    private var activeChats:').replace('private struct','struct')),
    ('INPUTS',method(n,'    private func inputs(')),
    ('VALIDATION',method(n,'    private func selectionValidation()')),
    ('SELECTED',method(n,'    private var selectedPeers:')),
    ('COUNT',method(a,'    var currentVisibleSelectionCount:')),
    ('CAPTURE',method(a,'    func captureSelectionValidation()'))]:
    fixture=fixture.replace(marker,definition)
with TemporaryDirectory() as d:
    f=Path(d)/'main.swift';f.write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(f),'-o',str(Path(d)/'check')],check=True)
    subprocess.run([str(Path(d)/'check')],check=True)

# Run the actual committed-row matchers and selection source lifetime (not a
# standalone policy model). Node data is injected in lieu of ListView/UIKit.
chat=src('submodules/ChatListUI/Sources/Node/ChatListNode.swift')
search=src('submodules/ChatListUI/Sources/ChatListSearchListPaneNode.swift')
container=src('submodules/ChatListUI/Sources/ChatListSearchContainerNode.swift')
recentitem=src('submodules/ChatListUI/Sources/ChatListRecentPeersListItem.swift')
recentnode=src('submodules/ChatListSearchRecentPeersNode/Sources/ChatListSearchRecentPeersNode.swift')
assert 'entries.append(.topPeers([], presentationData.theme, presentationData.strings))' in search
assert 'case .topPeers: return false' in search
assert 'protectPickerRecents: true' in n and 'protectPickerRecents: protectPickerRecents' in container
assert 'pickerContext: item.protectPickerRecents ? item.context : nil' in recentitem
assert 'pickerGate.setCovered = { [weak self] covered in self?.setPickerCovered(covered) }' in recentnode
assert 'pickerGate.decisions(for: projection.candidates, contentStamp: stamp)' in recentnode
assert 'raw.prefix(50)' in recentnode
assert 'peer.id == peerView.peerId' in recentnode and 'seen.insert($0.id).inserted' in recentnode
assert 'PickerRecentSource.accepts($0, picker: pickerSource != nil)' in recentnode
assert 'combineLatest(queue: pickerSource == nil ? .mainQueue() : nil' in recentnode
raw_stage=region(recentnode,'let selectedRecent =','let previous:')
assert raw_stage.index('pickerSource.recordRoster(peers)') < raw_stage.index('combineLatest(queue:')
assert raw_stage.index('pickerSource.recordMembers(represented, roster: roster)') < raw_stage.index('stateManager.postbox.combinedView(keys:')
assert 'guard let self, let stamp, stamp.isCurrent else { return .complete() }' in recentnode
assert 'self.pickerInputStamp = stamp' in recentnode and '!stamp.isCurrent else { return }' in recentnode
assert 'self.pickerGate?.beginReplacement()' in recentnode
assert 'self.finishPickerTransition(receipt)' in recentnode
assert 'pickerGate?.permits(id)' in recentnode
assert recentnode.count('hasPickerPaintedPeer(peer.id, expectedIds: peerSelectionPrivacyCandidateIds(peer))') == 2
assert 'requestOpenPeerFromSearch' not in n and 'requestOpenPeer:' not in n
confirm=method(n,'    private func confirmPaintedRecipients')
assert 'gate.confirmedAction(receipt, peers: ids)' in confirm and 'self.peerIntent == intent' in confirm and 'self.tabRevision == tab' in confirm
assert search.index('self?.recordPickerInput') < search.index('|> debounceOnMainThread',search.index('let foundItems:'))
assert 'transition.pickerProducedRevision = foundItems?.3' in search and 'strongSelf.pickerProducedRevision = transition.pickerProducedRevision' in search
row_fixture=r"""
import Foundation
enum EnginePeer {typealias Id=Int;case user(Int),secretChat(Secret),channel(Channel);var id:Int {switch self{case let .user(i):return i;case let .secretChat(s):return s.id;case let .channel(c):return c.id}}}
struct Secret {let id:Int,regularPeerId:Int}
struct Channel {let id:Int,isMonoForum:Bool,linkedMonoforumId:Int?}
ROWPEERIDS
struct RowPeer{var peerId:Int, chatOrMonoforumMainPeer:EnginePeer?, peers:[Int:EnginePeer]}
enum Index {case forum(Int,Int,Int64,Int,Int), other}
struct Thread {var threadPeer:EnginePeer?}
struct Row {var peer:RowPeer, index:Index, threadInfo:Thread?}
struct Contact {var peer:EnginePeer}
enum Top {case channelDirectMessages(EnginePeer,EnginePeer);case plain(EnginePeer)
var selectedPeer:EnginePeer{switch self {case let .channelDirectMessages(_,p),let .plain(p):return p}}}
enum Entry{case PeerEntry(Row),ContactEntry(Contact),TopPeer(Int,Top), other}
struct View{var filteredEntries:[Entry]}
class Cell{var index:Int?;var isHidden:Bool;init(index:Int?,isHidden:Bool=false){self.index=index;self.isHidden=isHidden}}
class Cells{
    var showing:[Cell]=[],isHidden=false,accessibilityElementsHidden=false,isUserInteractionEnabled=true
    var retired=0;func retireArchiveCandidateArtifacts(){precondition(isHidden);retired+=1}
    func visibleItemNodes()->[Cell]{showing}
}
enum BoolSignal {case single(Bool)}
class Ready {var count=0;func set(_ _:BoolSignal){count+=1}}
class ArchiveCandidateListGate {
    struct Receipt:Equatable {let id:Int}
    var allowed=Set<Int>(),accepted:Int?,setCovered:((Bool)->Void)?
    func permits(_ id:Int)->Bool{accepted != nil && allowed.contains(id)}
    func didPaint(_ receipt:Receipt,beforeUncover:()->Void)->Bool{
        guard accepted==receipt.id else{return false}
        beforeUncover();setCovered?(false);return true
    }
}
struct PeerItem {let peer:EnginePeer}
class HorizontalPeerItemNode:Cell {var item:PeerItem?}
class ChatListSearchRecentPeersNode {
var isHidden=false;var listView=Cells()
var pickerGate:ArchiveCandidateListGate?,didSetReady=false
let ready=Ready()
RECENTNODE
RECENTCOVER
RECENTFINISH
}
class ChatListRecentPeersListItemNode:Cell {var peersNode:ChatListSearchRecentPeersNode?
RECENTITEM
}
class ChatListNode:Cells {var chatListView:View?,privacyMaskPrior:Int?,requiredProtectionRevision:Int?
ROW
}
enum TelegramSearchPeersScope {case everywhere,groups}
struct ChatListSearchOptions {var peer:(Int,Bool,String)?,date:(Int32?,Int32,String)?,folder:(Int32,String)?,topicIconFileId:Int64?}
SEARCHINPUT
enum ChatListSearchEntryStableId:Hashable {struct M:Hashable{let peerId:Int};case localPeerId(Int),globalPeerId(Int),threadId(Int64),messageId(M,Int),other}
enum Location {case forum(Int),root}
class ChatListSearchListPaneNode {
var recentListNode=Cells(),listNode:Cells?=Cells(),pickerRecentRow:((Int,Int)->Bool)?,pickerResultQuery:String?,pickerInput:PickerSearchInput?,pickerInputRevision:UInt64=0,pickerProducedRevision:UInt64?,displayedEntryIds:[AnyHashable]=[],location=Location.root
RECORD
HASROW
}
class Panel{var currentPane:Pane?}
class Pane{var node:AnyObject?;init(_ p:AnyObject){node=p}}
class Container{var pickerInputRevision:UInt64=0,searchQueryValue:String?,paneContainerNode=Panel()
PICK
}
let p=ChatListNode()
let secret=EnginePeer.secretChat(Secret(id:91,regularPeerId:1))
let forum=Row(peer:RowPeer(peerId:91,chatOrMonoforumMainPeer:.user(2),peers:[91:secret]),index:.forum(0,0,39,0,0),threadInfo:Thread(threadPeer:.user(7)))
p.chatListView=View(filteredEntries:[.PeerEntry(forum),.ContactEntry(Contact(peer:.user(11))),.TopPeer(0,.channelDirectMessages(.user(25),.user(30)))])
p.showing=[Cell(index:0,isHidden:false)]
precondition(p.pickerPaintedRow(11,threadId:nil)==nil,"offscreen is not paint");let top=p.pickerPaintedRow(30,threadId:nil)!
precondition(top.0==[30,25] && top.1());p.showing=[Cell(index:2,isHidden:false)]
precondition(!top.1() && p.pickerPaintedRow(91,threadId:nil)==nil);let forumProof=p.pickerPaintedRow(91,threadId:39)!
precondition(forumProof.0==[1,2,7,91]);p.privacyMaskPrior=1;precondition(!forumProof.1())
p.privacyMaskPrior=nil;p.requiredProtectionRevision=4;precondition(!forumProof.1())
let s=ChatListSearchListPaneNode(), outer=Container();s.recentListNode.isHidden=true;s.listNode!.showing=[Cell(index:0,isHidden:false)];outer.paneContainerNode.currentPane=Pane(s)
let option=ChatListSearchOptions(peer:(14,false,"A"));let a=PickerSearchInput("A",nil,.everywhere), b=PickerSearchInput("A",option,.everywhere)
s.pickerProducedRevision=s.recordPickerInput(a);s.pickerResultQuery="A";outer.searchQueryValue="A";s.displayedEntryIds=[AnyHashable(ChatListSearchEntryStableId.globalPeerId(11))]
let first=outer.pickerPaintedRow(11,threadId:nil)!;precondition(first())
outer.pickerInputRevision+=1;_=s.recordPickerInput(b)
precondition(!first() && outer.pickerPaintedRow(11,threadId:nil)==nil,"old result may not serve fresh same-query options")
_=s.recordPickerInput(a);outer.pickerInputRevision+=1
precondition(outer.pickerPaintedRow(11,threadId:nil)==nil,"A->B->A requires a fresh actual paint")
s.pickerProducedRevision=s.pickerInputRevision;let latest=outer.pickerPaintedRow(11,threadId:nil)!;precondition(latest() && !first())
outer.paneContainerNode.currentPane=Pane(ChatListSearchListPaneNode());precondition(!latest())
outer.paneContainerNode.currentPane=Pane(s);outer.searchQueryValue=nil
s.recentListNode.isHidden=false
let carousel=ChatListRecentPeersListItemNode(index:0), inner=ChatListSearchRecentPeersNode()
carousel.peersNode=inner
let peerCell=HorizontalPeerItemNode(index:0);peerCell.item=PeerItem(peer:.user(42))
let otherCell=HorizontalPeerItemNode(index:1);otherCell.item=PeerItem(peer:.user(43))
inner.listView.showing=[peerCell];s.recentListNode.showing=[carousel]
s.pickerRecentRow={_,_ in false} // Actual .topPeers([]) placeholder.
let carouselProof=outer.pickerPaintedRow(42,threadId:nil)!
precondition(carouselProof() && outer.pickerPaintedRow(43,threadId:nil)==nil)
inner.listView.showing=[otherCell];precondition(!carouselProof() && outer.pickerPaintedRow(43,threadId:nil) != nil)
otherCell.index=nil;precondition(outer.pickerPaintedRow(43,threadId:nil)==nil,"retiring cell")
otherCell.index=1;otherCell.isHidden=true;precondition(outer.pickerPaintedRow(43,threadId:nil)==nil,"hidden inner")
otherCell.isHidden=false;inner.listView.isHidden=true;precondition(outer.pickerPaintedRow(43,threadId:nil)==nil,"hidden carousel list")
inner.listView.isHidden=false;carousel.isHidden=true;precondition(outer.pickerPaintedRow(43,threadId:nil)==nil,"hidden outer")
carousel.isHidden=false;outer.searchQueryValue="not empty";precondition(outer.pickerPaintedRow(43,threadId:nil)==nil,"query has no top recents")
outer.searchQueryValue=nil;inner.listView.isHidden=false;otherCell.isHidden=false
let liveGate=ArchiveCandidateListGate();liveGate.accepted=1;liveGate.allowed=[43];inner.pickerGate=liveGate
liveGate.setCovered={covered in inner.setPickerCovered(covered)}
precondition(inner.hasPickerPaintedPeer(43),"actual cell permitted until invalidation")
let saved=ArchiveCandidateListGate.Receipt(id:1)
liveGate.accepted=nil;liveGate.setCovered?(true)
precondition(inner.listView.isHidden && inner.listView.accessibilityElementsHidden && !inner.listView.isUserInteractionEnabled && inner.didSetReady)
precondition(!carousel.hasPickerPaintedPeer(43) && outer.pickerPaintedRow(43,threadId:nil)==nil)
inner.finishPickerTransition(saved);precondition(inner.listView.isHidden && inner.listView.retired==0,"stale completion cannot uncover")
liveGate.accepted=2;liveGate.allowed=[]
inner.finishPickerTransition(.init(id:2))
precondition(!inner.listView.isHidden && !inner.listView.accessibilityElementsHidden && inner.listView.isUserInteractionEnabled && inner.listView.retired==1)
precondition(!inner.hasPickerPaintedPeer(43),"freshly painted receipt denies removed alias even if synthetic old cell remains")
let oldAlias=EnginePeer.channel(.init(id:43,isMonoForum:true,linkedMonoforumId:44))
let newAlias=EnginePeer.channel(.init(id:43,isMonoForum:true,linkedMonoforumId:45))
liveGate.allowed=[43,45];otherCell.item=PeerItem(peer:newAlias)
precondition(inner.hasPickerPaintedPeer(43) && inner.hasPickerPaintedPeer(43,expectedIds:peerSelectionPrivacyCandidateIds(newAlias)))
precondition(!inner.hasPickerPaintedPeer(43,expectedIds:peerSelectionPrivacyCandidateIds(oldAlias)),"old same-ID callback may not route a recently replaced alias")

print("PASS: actual chat/search painted selectors, reverse visible indexes, represented aliases, forum, source/pane/query/scope/paint replacement")
"""
for marker,body in [
    ('ROWPEERIDS',method(peer_options,'public func peerSelectionPrivacyCandidateIds(').replace('public func','func')),
    ('ROW',method(chat,'    public func pickerPaintedRow(').replace('public func','func')),
    ('PICK',method(container,'    public func pickerPaintedRow(').replace('public func','func')),
    ('HASROW',method(search,'    func hasPickerRow(')),('RECORD',method(search,'    private func recordPickerInput(')),
    ('RECENTNODE',method(recentnode,'    public func hasPickerPaintedPeer(').replace('public func','func')),
    ('RECENTCOVER',method(recentnode,'    private func setPickerCovered(')),
    ('RECENTFINISH',method(recentnode,'    private func finishPickerTransition(')),
    ('RECENTITEM',method(recentitem,'    func hasPickerPaintedPeer(')),
    ('SEARCHINPUT',region(search,'private struct PickerSearchInput:','public struct ChatListSearchOptions').replace('private struct','struct'))]:
    row_fixture=row_fixture.replace('\n'+marker+'\n','\n'+body+'\n')
with TemporaryDirectory() as d:
    f=Path(d)/'main.swift';f.write_text(row_fixture)
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(f),'-o',str(Path(d)/'check')],check=True)
    subprocess.run([str(Path(d)/'check')],check=True)

# Actual community picker projection, cover, exact painted-receipt transfer, and
# source-side revocation. UIKit and Postbox signals are injected; no device claim.
assert 'component.selectionOptions == nil, !component.mode.isPreview' in community
assert 'selectionOptions.selectPeer(peer, lease)' in community
assert 'selectionOptions.selectDisabledPeer(peer, selectionState.disabledReason, valid)' in community
assert 'selectionOptions.selectDisabledPeer(peer, selectionState.disabledReason)' not in community
assert 'gate.setCovered = { [weak lease] covered in' in community
# The source stamped before both main hops, and not detached during picker transfer.
assert 'source.transferredLease = lease' in community
assert 'guard !self.didTransferPickerRecipient' in community
assert community.index('self.didTransferPickerRecipient = true') < community.index('source.transferredLease = lease')
assert 'source.permits(stamp) && gate.acceptsRenderedActions' in community
member=community[community.index('if let source {',community.index('private func updateLinkedPeerSignals(')):community.index('self.linkedPeerDataDisposable.set((component.context.engine.data.subscribe(',community.index('private func updateLinkedPeerSignals('))]
assert member.index('source?.recordMembers(') < member.index('|> deliverOnMainQueue')
parent=community[community.index('if let source = self.pickerRosterSource {',community.index('private func ensureDataSignal(')):community.index('if !self.didRequestInitialData',community.index('private func ensureDataSignal('))]
assert parent.index('source?.recordLinks(ids)') < parent.index('|> deliverOnMainQueue')
assert 'source.parentLifetime.set(disposable)' in parent
assert 'if self.pickerRosterSource == nil {\n                self.dataDisposable?.dispose()' in community
assert 'originValid: valid' in c and 'upstreamLease.ownDerived(recipientLease)' in c
assert 'gate.confirmedAction(receipt, peers: ids)' in c and 'mainChannel.id ==' in c
assert 'self.scopedSelectionIntent = intent' in c and 'self.forumPrivacyLookup.set(nil)' in c
assert 'peers: allowed.map' in community and 'previews: allowed.map' in community
assert community.index('let pickerPaint = self.pickerPendingReceipt') < community.index('let contentSize = self.fullscreenContent.update(') < community.index('self.finishPickerRosterPaint(component: component, receipt: pickerPaint)')
community_fixture=r"""
import Foundation
struct Secret:Equatable { let id:Int,regularPeerId:Int }
struct Channel:Equatable { let id:Int,isMonoForum:Bool,linkedMonoforumId:Int? }
enum EnginePeer:Equatable {typealias Id=Int;case user(Int),secretChat(Secret),channel(Channel);var id:Int{switch self{case let .user(id):return id;case let .secretChat(s):return s.id;case let .channel(c):return c.id}}}
PEERIDS
RECENTPROJECTION
COMMUNITYPROJECTION
final class Atomic<T> {
    private let lock=NSLock();private var value:T
    init(value:T){self.value=value}
    @discardableResult func modify(_ f:(T)->T)->T{lock.lock();defer{lock.unlock()};value=f(value);return value}
}
final class ArchiveCandidateSourceEpoch {
    struct Stamp:Equatable {
        let owner:ArchiveCandidateSourceEpoch,epoch:Int
        var isCurrent:Bool{owner.epoch==epoch && owner.parents.allSatisfy{ $0.isCurrent }}
        static func ==(a:Stamp,b:Stamp)->Bool{a.owner===b.owner && a.epoch==b.epoch}
    }
    let parents:[Stamp]
    init(boundTo a:Stamp?=nil,also b:Stamp?=nil){parents=[a,b].compactMap{$0}}
    var epoch=0
    func advance()->Stamp{epoch+=1;return Stamp(owner:self,epoch:epoch)}
}
class MetaDisposable{
    var disposed=false
    func set(_ _:Int?){}
    func dispose(){disposed=true}
}
final class Queue{
    static let q=Queue()
    static func mainQueue()->Queue{q}
    var pending=[()->Void]()
    func async(_ action:@escaping()->Void){pending.append(action)}
    func drain(){while !pending.isEmpty{pending.removeFirst()()}}
}
final class DeviceContactPresentationLease{
    let valid:()->Bool
    var revoked=false
    init(valid:@escaping()->Bool){self.valid=valid}
    var isCurrent:Bool{!revoked && valid()}
    func revokeIfNeeded(){if !isCurrent{revoked=true}}
}
ROSTERSOURCE
class Signal {
    let capture:(@escaping (ArchiveCandidateListGate.Receipt)->Void)->Void
    init(_ capture:@escaping (@escaping (ArchiveCandidateListGate.Receipt)->Void)->Void){self.capture=capture}
    func startStrict(next:@escaping (ArchiveCandidateListGate.Receipt)->Void)->Int{self.capture(next);return 0}
}
final class ArchiveCandidateListGate {
    struct Receipt:Equatable {let hidden:Set<Int>,nonce:Int}
    var setCovered:((Bool)->Void)?,latest:Receipt?,painted:Receipt?
    var subscribers:[(Receipt)->Void]=[]
    var ids=Set<Int>()
    init(engine:Int){}
    func start(){self.setCovered?(true)}
    func decisions(for ids:Set<Int>,contentStamp:ArchiveCandidateSourceEpoch.Stamp)->Signal{
        self.ids=ids;self.latest=nil;self.painted=nil;self.setCovered?(true)
        return Signal{ [weak self] in self?.subscribers.append($0) }
    }
    func emit(_ receipt:Receipt){self.latest=receipt;self.subscribers.last?(receipt)}
    func didPaint(_ receipt:Receipt)->Bool{
        guard latest==receipt else{return false};painted=receipt;setCovered?(false);return true
    }
    func permits(_ id:Int)->Bool{guard let painted,painted==latest else{return false};return ids.contains(id) && !painted.hidden.contains(id)}
    var acceptsRenderedActions:Bool{painted != nil && painted==latest}
    func renderedActionValidation()->(()->Bool)?{
        guard let painted,painted==latest else{return nil}
        return {[weak self] in self?.latest==painted && self?.painted==painted}
    }
    func invalidate(){latest=nil;painted=nil;setCovered?(true)}
}
class CommunityPeerSelectionOptions {var allowed=true;func originValid()->Bool{allowed}}
class Context {let engine=0}
class CommunityViewScreenComponent{
    var selectionOptions:CommunityPeerSelectionOptions?=CommunityPeerSelectionOptions()
    let context=Context()
}
class Viewport{
    var isHidden=false,accessibilityElementsHidden=false,isUserInteractionEnabled=true
    weak var superview:Viewport?
}
class Fullscreen {var view:Viewport?=Viewport()}
enum Transition{case immediate}
class State {var updates=0;func updated(transition:Transition){updates+=1}}
class Picker {
    var pickerGate:ArchiveCandidateListGate?
    let pickerDecisionDisposable=MetaDisposable()
    var pickerRosterSource:CommunityPickerRosterSource?
    var pickerLinkStamp:ArchiveCandidateSourceEpoch.Stamp?,pickerMemberStamp:ArchiveCandidateSourceEpoch.Stamp?,pickerProjectedStamp:ArchiveCandidateSourceEpoch.Stamp?
    var pickerProjection:CommunityPickerProjection?,pickerVisibleIds=Set<Int>()
    func sourceLinks(_ ids:[Int])->ArchiveCandidateSourceEpoch.Stamp{
        return pickerRosterSource!.recordLinks(ids.map{ .init(peerId:$0,visible:true,canViewHistory:true) })!
    }
    func hydrate(){
        let links=sourceLinks(currentLinkedPeerIds);pickerLinkStamp=links
        pickerMemberStamp=pickerRosterSource!.recordMembers(.init(linkedIds:currentLinkedPeerIds,peers:peers),links:links)
    }
    var pickerPendingReceipt:ArchiveCandidateListGate.Receipt?,pickerPaintedReceipt:ArchiveCandidateListGate.Receipt?
    var didTransferPickerRecipient=false
    let scrollView=Viewport(),fullscreenContent=Fullscreen()
    let state:State?=State()
    var currentLinkedPeerIds=[Int](),peers=[Int:EnginePeer]()
COVER
REFRESH
FINISH
VALID
}
let recentPayload=[EnginePeer.user(9),.secretChat(Secret(id:2,regularPeerId:20)),.channel(Channel(id:3,isMonoForum:true,linkedMonoforumId:30))]
let recentProjection=PickerRecentProjection(recentPayload)
precondition(recentProjection.candidates==[9,2,20,3,30])
precondition(recentProjection.visible(recentPayload,hidden:[20,30])==[.user(9)])
var swapped=recentPayload;swapped[2] = .channel(Channel(id:3,isMonoForum:true,linkedMonoforumId:31))
precondition(recentProjection.visible(swapped,hidden:[]).map(\.id)==[9,2])
precondition(recentProjection.visible([.user(9)],hidden:[])==[],"incomplete projection denies")
let component=CommunityViewScreenComponent(), options=component.selectionOptions!
let p=Picker();p.currentLinkedPeerIds=[1,2,3,4,5]
p.peers=[1:.user(1),2:.secretChat(Secret(id:2,regularPeerId:20)),3:.channel(Channel(id:3,isMonoForum:true,linkedMonoforumId:30)),4:.user(5),9:.user(9)]
p.refreshPickerRoster(component:component)
p.hydrate()
p.refreshPickerRoster(component:component)
Queue.mainQueue().drain()
let gate=p.pickerGate!
precondition(p.scrollView.isHidden && p.scrollView.accessibilityElementsHidden && !p.scrollView.isUserInteractionEnabled)
precondition(gate.ids==[1,2,3,20,30],"forged/missing/unlinked IDs cannot appear")
let a=ArchiveCandidateListGate.Receipt(hidden:[20,30],nonce:1)
gate.emit(a)
precondition(p.pickerVisibleIds==[1] && p.validPickerRecipient(.user(1),options:options)==nil,"decision is not paint")
p.finishPickerRosterPaint(component:component,receipt:a)
precondition(p.scrollView.isHidden,"unmounted content cannot uncover")
p.fullscreenContent.view!.superview=p.scrollView
p.finishPickerRosterPaint(component:component,receipt:.init(hidden:[],nonce:99))
precondition(p.scrollView.isHidden,"unrelated receipt cannot uncover")
p.finishPickerRosterPaint(component:component,receipt:a)
precondition(!p.scrollView.isHidden && !p.scrollView.accessibilityElementsHidden && p.scrollView.isUserInteractionEnabled)
let first=p.validPickerRecipient(.user(1),options:options)!
precondition(first() && p.validPickerRecipient(.secretChat(Secret(id:2,regularPeerId:20)),options:options)==nil)
precondition(p.validPickerRecipient(.channel(Channel(id:3,isMonoForum:true,linkedMonoforumId:30)),options:options)==nil)
gate.invalidate();precondition(!first() && p.scrollView.isHidden && p.pickerVisibleIds.isEmpty)
let b=ArchiveCandidateListGate.Receipt(hidden:[],nonce:2);gate.emit(b)
options.allowed=false;p.finishPickerRosterPaint(component:component,receipt:b)
precondition(p.scrollView.isHidden,"revoked issuing community never uncovers child")
options.allowed=true
p.finishPickerRosterPaint(component:component,receipt:b)
let second=p.validPickerRecipient(.channel(Channel(id:3,isMonoForum:true,linkedMonoforumId:30)),options:options)!
precondition(second() && !first())
// Actual production recordLinks/recordMembers run before the UI delivery.
let oldInput=p.pickerMemberStamp!
let unchanged=p.sourceLinks(p.currentLinkedPeerIds)
let same=p.pickerRosterSource!.recordMembers(.init(linkedIds:p.currentLinkedPeerIds,peers:p.peers),links:unchanged)!
precondition(same==oldInput && second(), "identical payload must not revoke")
let transferred=DeviceContactPresentationLease(valid:second)
p.pickerRosterSource!.transferredLease=transferred
var aliasReplacement=p.peers
aliasReplacement[3] = .channel(Channel(id:3,isMonoForum:true,linkedMonoforumId:31))
let rawAlias=p.pickerRosterSource!.recordMembers(.init(linkedIds:p.currentLinkedPeerIds,peers:aliasReplacement),links:unchanged)!
precondition(!second() && !transferred.isCurrent && !transferred.revoked && !oldInput.isCurrent && rawAlias.isCurrent,
             "held main queue: source identity changes invalidate before any visual delivery")
Queue.mainQueue().drain()
precondition(transferred.revoked && p.scrollView.isHidden)
let nextLinks=p.sourceLinks([3])
precondition(!rawAlias.isCurrent)
p.currentLinkedPeerIds=[3];p.peers=aliasReplacement
p.pickerLinkStamp=nextLinks
p.pickerMemberStamp=p.pickerRosterSource!.recordMembers(.init(linkedIds:[3],peers:aliasReplacement),links:nextLinks)
p.refreshPickerRoster(component:component)
precondition(!second() && p.scrollView.isHidden && gate.ids==[3,31])
gate.subscribers.first?(a)
precondition(p.pickerPendingReceipt==nil && p.pickerVisibleIds.isEmpty,"superseded producer cannot repaint")
// Receipt retained after the source view is destroyed. Its producer still
// observes the actual linked-ID roster and retires the derived child once changed.
var disappearing:Picker?=Picker()
disappearing!.currentLinkedPeerIds=[7];disappearing!.peers=[7:.user(7)]
disappearing!.refreshPickerRoster(component:component);disappearing!.hydrate();disappearing!.refreshPickerRoster(component:component)
disappearing!.fullscreenContent.view!.superview=disappearing!.scrollView
let source=disappearing!.pickerRosterSource!
let finalGate=disappearing!.pickerGate!, a7=ArchiveCandidateListGate.Receipt(hidden:[],nonce:70)
finalGate.emit(a7);disappearing!.finishPickerRosterPaint(component:component,receipt:a7)
let derived=DeviceContactPresentationLease(valid:disappearing!.validPickerRecipient(.user(7),options:options)!)
source.transferredLease=derived
weak var weakPicker=disappearing
disappearing=nil;precondition(weakPicker==nil && derived.isCurrent && !source.parentLifetime.disposed && !source.memberLifetime.disposed)
_=source.recordLinks([])
precondition(!derived.isCurrent,"withdrawn linked member after UI transfer denies before dispatch")
Queue.mainQueue().drain()
precondition(derived.revoked)
let normal=CommunityViewScreenComponent();normal.selectionOptions=nil
let q=Picker();q.refreshPickerRoster(component:normal);precondition(q.pickerGate==nil && !q.scrollView.isHidden)
print("PASS: actual community projection/producer stamps, held main queue alias & effective linked revocation after view transfer, marked paint/cover, ordinary screen unchanged")
"""
for marker,body in [
    ('PEERIDS',method(peer_options,'public func peerSelectionPrivacyCandidateIds(').replace('public func','func')),
    ('RECENTPROJECTION',region(recentnode,'private struct PickerRecentProjection:', '/// Raw top-peer and hydrated peer-view producers').replace('private struct','struct')),
    ('COMMUNITYPROJECTION',region(community,'private struct CommunityPickerProjection:', '/// Owns precisely the subscriptions').replace('private struct','struct')),
    ('ROSTERSOURCE',region(community,'private final class CommunityPickerRosterSource {','private final class CommunityViewScreenComponent:').replace('private final class','final class')),
    ('COVER',method(community,'        private func coverPickerRoster(')),
    ('REFRESH',method(community,'        private func refreshPickerRoster(')),
    ('FINISH',method(community,'        private func finishPickerRosterPaint(')),
    ('VALID',method(community,'        private func validPickerRecipient('))]:
    community_fixture=community_fixture.replace('\n'+marker+'\n','\n'+body+'\n')
with TemporaryDirectory() as d:
    f=Path(d)/'main.swift';f.write_text(community_fixture)
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(f),'-o',str(Path(d)/'check')],check=True)
    subprocess.run([str(Path(d)/'check')],check=True)


# Separate executable links the real SwiftSignalKit Atomic/Queue/MetaDisposable and
# production ArchiveCandidateSourceEpoch. Hold the actual main queue while a producer
# changes the topology, then resume it. Only peer models and UIKit lease are synthetic.
import os
prefs=src('submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift')
kit=Path(os.environ.get("SWIFT_SIGNAL_KIT_ROOT",root/"submodules/SSignalKit/SwiftSignalKit/Source"))
producer_fixture=r"""
import Foundation
struct Secret:Equatable {let id:Int,regularPeerId:Int}
struct Channel:Equatable {let id:Int,isMonoForum:Bool,linkedMonoforumId:Int?}
enum EnginePeer:Equatable {typealias Id=Int;case user(Int),secretChat(Secret),channel(Channel);var id:Int{switch self{case let .user(id):return id;case let .secretChat(s):return s.id;case let .channel(c):return c.id}}}
final class DeviceContactPresentationLease {
    let valid:()->Bool
    var revoked=false
    init(valid:@escaping()->Bool){self.valid=valid}
    var isCurrent:Bool{!revoked && valid()}
    func revokeIfNeeded(){precondition(Thread.isMainThread);if !isCurrent{revoked=true}}
}
ALIASBODY
SOURCEEPOCH
RECENTPROJECTIONBODY
enum RecentPeers {case peers([EnginePeer]), disabled}
RECENTSOURCEBODY
PROJECTIONBODY
ROSTERSOURCEBODY
func link(_ id:Int,_ visible:Bool=true)->CommunityPickerRosterSource.LinkIdentity{
    return .init(peerId:id,visible:visible,canViewHistory:true)
}
func payload(_ alias:Int)->CommunityPickerProjection{
    return .init(linkedIds:[3],peers:[3:.channel(.init(id:3,isMonoForum:true,linkedMonoforumId:alias))])
}
var assertions=0
func check(_ condition:@autoclosure()->Bool,_ reason:String){precondition(condition(),reason);assertions+=1}
func mainUntil(_ condition:()->Bool){
    let end=Date().addingTimeInterval(2)
    while !condition(),Date()<end{_ = RunLoop.current.run(mode:.default,before:Date().addingTimeInterval(0.02))}
    precondition(condition(),"main invalidation did not arrive")
}
let source=CommunityPickerRosterSource()
let linkA=source.recordLinks([link(3)])!
let memberA=source.recordMembers(payload(30),links:linkA)!
let same=source.recordMembers(payload(30),links:source.recordLinks([link(3)])!)!
check(same==memberA && memberA.isCurrent,"identical input")
var changes=0
source.invalidated={precondition(Thread.isMainThread);changes+=1}
let lease=DeviceContactPresentationLease(valid:{source.permits(memberA)})
source.transferredLease=lease
let held=DispatchSemaphore(value:0), output=Atomic<ArchiveCandidateSourceEpoch.Stamp?>(value:nil)
DispatchQueue.global().async{
    _=output.swap(source.recordMembers(payload(31),links:linkA))
    held.signal()
}
precondition(held.wait(timeout:.now()+2) == .success)
check(!memberA.isCurrent && output.with{$0?.isCurrent}==true && changes==0 && !lease.revoked,"source revoked while actual main is held")
check(!lease.isCurrent,"old callback fails synchronously before paint")
mainUntil{lease.revoked}
check(changes==1 && lease.revoked,"derived child main revocation")
let current=output.with{$0!}
let heldMeta=DispatchSemaphore(value:0)
DispatchQueue.global().async{
    _=source.recordLinks([link(3,false)])
    heldMeta.signal()
}
precondition(heldMeta.wait(timeout:.now()+2) == .success)
check(!current.isCurrent,"same linked ID but visibility rights changed")
check(source.recordMembers(payload(31),links:linkA)==nil,"late old-parent producer cannot revive")
mainUntil{changes==2}
let afterVisibility=source.recordLinks([link(3,false)])!
let verified=source.recordMembers(payload(31),links:afterVisibility)!
check(verified.isCurrent,"fresh exact parent may authorize again")
_=source.recordLinks(nil)
check(!verified.isCurrent && source.recordMembers(payload(31),links:afterVisibility)==nil,"unavailable parent fails closed")
let revived=source.recordLinks([link(3,false)])!
check(revived != afterVisibility && !afterVisibility.isCurrent,"ABA parent invalidation")
var transferred:CommunityPickerRosterSource?=CommunityPickerRosterSource()
let priorOwner=transferred!
let id=priorOwner.recordLinks([link(5)])!
let proof=priorOwner.recordMembers(.init(linkedIds:[5],peers:[5:.user(5)]),links:id)!
let disposed=Atomic<Int>(value:0)
priorOwner.parentLifetime.set(ActionDisposable{_=disposed.modify{$0+1}})
priorOwner.memberLifetime.set(ActionDisposable{_=disposed.modify{$0+1}})
var kept:DeviceContactPresentationLease?=DeviceContactPresentationLease(valid:{priorOwner.permits(proof)})
priorOwner.transferredLease=kept
weak var weakProducer=transferred
transferred=nil
check(weakProducer != nil && disposed.with{$0}==0 && kept?.isCurrent==true,"retained producer remains live after view")
_=weakProducer?.recordLinks([])
check(kept?.isCurrent==false && kept?.revoked==true,"removed linked member revokes transferred receipt on main")
kept=nil
func lifetimeProbe()->(DeviceContactPresentationLease,Atomic<Int>){
    let local=CommunityPickerRosterSource()
    let id=local.recordLinks([])!
    let stamp=local.recordMembers(.init(linkedIds:[],peers:[:]),links:id)!
    let disposed=Atomic<Int>(value:0)
    local.parentLifetime.set(ActionDisposable{_=disposed.modify{$0+1}})
    local.memberLifetime.set(ActionDisposable{_=disposed.modify{$0+1}})
    return (DeviceContactPresentationLease(valid:{local.permits(stamp)}),disposed)
}
var lifetime:DeviceContactPresentationLease?
let finalDisposal:Atomic<Int>
(lifetime,finalDisposal)=lifetimeProbe()
check(lifetime?.isCurrent==true && finalDisposal.with{$0}==0,"transferred closure retains both subscriptions")
lifetime=nil
check(finalDisposal.with{$0}==2,"both subscriptions released exactly once")
// The carousel has two independent raw producer stages. A raw roster
// replacement must immediately revoke its existing hydrated receipt, even
// before a new unread view or main delivery can complete.
let carousel=PickerRecentSource()
let original:[EnginePeer]=[.channel(.init(id:11,isMonoForum:true,linkedMonoforumId:12))]
let replacement:[EnginePeer]=[.channel(.init(id:11,isMonoForum:true,linkedMonoforumId:13))]
let initialRoster=carousel.recordRoster(original)
let initialPaint=carousel.recordMembers(original,roster:initialRoster)!
check(PickerRecentSource.accepts(.disabled,picker:true) && !PickerRecentSource.accepts(.disabled,picker:false),"disabled only reaches picker projection")
check(PickerRecentSource.accepts(.peers(original),picker:true) && PickerRecentSource.accepts(.peers(original),picker:false),"ordinary enabled source preserved")
check(carousel.recordRoster(original)==initialRoster && carousel.recordMembers(original,roster:initialRoster)==initialPaint,"equal identity retains both source epochs")
var recentChanges=0
carousel.invalidated={precondition(Thread.isMainThread);recentChanges+=1}
let memberHeld=DispatchSemaphore(value:0), hydrated=Atomic<ArchiveCandidateSourceEpoch.Stamp?>(value:nil)
DispatchQueue.global().async{
    _=hydrated.swap(carousel.recordMembers(replacement,roster:initialRoster))
    memberHeld.signal()
}
precondition(memberHeld.wait(timeout:.now()+2) == .success)
let newPaint=hydrated.with{$0!}
check(!initialPaint.isCurrent && newPaint.isCurrent && recentChanges==0,"hydrated alias change revokes old paint before actual main queue")
mainUntil{recentChanges==1}
let rawHeld=DispatchSemaphore(value:0), revisedRoster=Atomic<ArchiveCandidateSourceEpoch.Stamp?>(value:nil)
DispatchQueue.global().async{
    _=revisedRoster.swap(carousel.recordRoster(replacement))
    rawHeld.signal()
}
precondition(rawHeld.wait(timeout:.now()+2) == .success)
let newRoster=revisedRoster.with{$0!}
check(!newPaint.isCurrent && !initialRoster.isCurrent && newRoster.isCurrent && recentChanges==1,"raw alias changes revoke old hydrated result before main")
check(carousel.recordMembers(original,roster:initialRoster)==nil,"late canceled producer cannot mint fresh projection")
mainUntil{recentChanges==2}
let committed=carousel.recordMembers(replacement,roster:newRoster)!
check(committed.isCurrent && carousel.recordRoster(replacement)==newRoster,"fresh actual roster and hydration recover")
let disabledHeld=DispatchSemaphore(value:0)
DispatchQueue.global().async{
    if PickerRecentSource.accepts(.disabled,picker:true){ _=carousel.recordMembers([],roster:carousel.recordRoster([])) }
    disabledHeld.signal()
}
precondition(disabledHeld.wait(timeout:.now()+2) == .success)
check(!committed.isCurrent && !newRoster.isCurrent,"disabled top-peer source revokes mounted roster before main")
let revivedRoster=carousel.recordRoster(replacement)
let revivedPaint=carousel.recordMembers(replacement,roster:revivedRoster)!
check(revivedRoster != newRoster && revivedPaint.isCurrent && !committed.isCurrent,"empty-to-enabled ABA never restores old receipt")
print("PASS \(assertions) actual concurrent producer/stamp/owned-subscription checks using real SwiftSignalKit; synthetic peer/UI models")
"""
for marker,body in [
    ('ALIASBODY',method(peer_options,'public func peerSelectionPrivacyCandidateIds(').replace('public func','func')),
    ('SOURCEEPOCH',region(prefs,'public final class ArchiveCandidateSourceEpoch {', 'public struct ArchiveCandidateCardEvidence:')),
    ('RECENTPROJECTIONBODY',region(recentnode,'private struct PickerRecentProjection:', '/// Raw top-peer and hydrated peer-view producers').replace('private struct','struct')),
    ('RECENTSOURCEBODY',region(recentnode,'private final class PickerRecentSource {','private struct ChatListSearchRecentNodeTransition {').replace('private final class','final class')),
    ('PROJECTIONBODY',region(community,'private struct CommunityPickerProjection:', '/// Owns precisely the subscriptions').replace('private struct','struct')),
    ('ROSTERSOURCEBODY',region(community,'private final class CommunityPickerRosterSource {','private final class CommunityViewScreenComponent:').replace('private final class','final class'))
]:
    producer_fixture=producer_fixture.replace(marker,body)
with TemporaryDirectory() as d:
    f=Path(d)/'main.swift';f.write_text(producer_fixture)
    subprocess.run(['swiftc','-swift-version','5','-suppress-warnings','-module-cache-path',str(Path(d)/'cache'),str(kit/'Atomic.swift'),str(kit/'Disposable.swift'),str(kit/'Queue.swift'),str(f),'-o',str(Path(d)/'check')],check=True)
    subprocess.run([str(Path(d)/'check')],check=True)
