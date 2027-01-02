"""Exercise real contact receipt transfer + both real enqueue writers, on held local queues. No Apple/device/StoreKit/network."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess, os
root=Path(__file__).resolve().parents[2]
def read(path):return (root/path).read_text()
def section(s,a,b):return s[s.index(a):s.index(b,s.index(a))]
kit=Path(os.environ.get('SWIFT_SIGNAL_KIT_ROOT',root/'submodules/SSignalKit/SwiftSignalKit/Source'))
account='submodules/AccountContext/Sources/'
core='submodules/TelegramCore/Sources/'
ui='submodules/TelegramUI/Sources/'
send=read(core+'PendingMessages/EnqueueMessage.swift')
policy=read('submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift')
controller=read(ui+'ContactSelectionController.swift')
contact=read('submodules/ContactListUI/Sources/ArchiveTransferredContactSelection.swift')
for path, n in [(ui+'ChatControllerOpenAttachmentMenu.swift',2),('submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift',1)]:
 s=read(path)
 assert s.count('contactsController.validatedResult')==n and s.count('contactSelection: selection)')==3*n
 assert s.count('ownPushed(contactController, navigation: nav)')==n and s.count('deviceContactPresentationLease: selection.lease')==n
 assert s.count('extendedData.basicData == expected, selection.proof.permitsExtendedData(stableId: id, data: extendedData)')==n
 assert 'contactsController.result' not in s
chat=read(ui+'ChatController.swift')
assert 'skipLoginCodeGuard: true, contactSelection: contactSelection' in chat and 'commit: true, contactSelection: contactSelection' in chat
assert 'contactAdmission: contactAdmission' in chat and 'enqueueConfirmedContact(messages: messages, admission: contactAdmission)' in chat
assert 'ArchiveTransferredContactSelection.capture' in read('submodules/ContactListUI/Sources/ContactsSearchContainerNode.swift')
def compile_run(fixture):
 with TemporaryDirectory() as d:
  d=Path(d)
  dispatch=(kit/'Signal_Dispatch.swift').read_text();(d/'Dispatch.swift').write_text(dispatch[:dispatch.index('public func deliverOn<T, E>(_ threadPool:')])
  files=['Timer','Atomic','Bag','Disposable','Lock','Queue','Subscriber','Promise','Signal','Signal_Combine','Signal_Meta','Signal_Mapping','Signal_Single','Signal_Take','ForkInstrumentation']
  (d/'main.swift').write_text(fixture)
  subprocess.run([os.environ.get('SWIFTC','swiftc'),'-swift-version','5','-suppress-warnings','-o',str(d/'probe'),*(str(kit/(s+'.swift')) for s in files),str(d/'Dispatch.swift'),str(d/'main.swift')],check=True)
  subprocess.run([str(d/'probe')],check=True)
common=r'''import Foundation
typealias os_unfair_lock=NSLock
func os_unfair_lock_lock(_ lock:inout os_unfair_lock){lock.lock()}
func os_unfair_lock_unlock(_ lock:inout os_unfair_lock){lock.unlock()}
func pthread_main_np()->Int32 {Thread.isMainThread ? 1:0}
func CFAbsoluteTimeGetCurrent()->Double{Date.timeIntervalSinceReferenceDate}
var checks=0
func check(_ value:Bool,_ s:String){precondition(value,s);checks+=1}
public typealias MessageId=Int
public struct StarsAmount:Equatable {let value:Int64}
public struct StoryId:Equatable{let peerId:Int,id:Int}
public protocol Attr{}
public struct PaidStarsMessageAttribute:Attr{let stars:StarsAmount}
public struct OutgoingScheduleInfoMessageAttribute:Attr{let scheduleTime:Int32}
let scheduleWhenOnlineTimestamp:Int32=Int32.max
public enum EnqueueMessage {case message(String,[Attr],Int,Int,Int64?,Int?,StoryId?,Int?,Int?,[Int]),forward;var attributes:[Attr]{if case let .message(_,a,_,_,_,_,_,_,_,_)=self {return a};return []}}
public typealias PeerId=Int
public typealias DeviceContactStableId=String
public struct Secret:Equatable{var id:Int,regularPeerId:Int}
public enum EnginePeer:Equatable{public typealias Id=Int;case user(Int),secretChat(Secret)
var id:Int{switch self{case let .user(id):return id;case let .secretChat(s):return s.id}}}
public struct Phone:Equatable{let label:String,value:String}
public struct Basic:Equatable{let firstName:String,lastName:String,phoneNumbers:[Phone]}
public enum CId:Hashable{case peer(Int),card(String)}
public enum ContactListPeer:Equatable{case peer(EnginePeer,Bool,Int?),deviceContact(String,Basic);var id:CId{switch self{case let .peer(p,_,_):return .peer(p.id);case let .deviceContact(s,_):return .card(s)}}}
public enum ContactListAction{case generic}
public enum ChatSendMessageActionSheetController{public typealias SendParameters=Int}
public struct NativeProfile{let label:String,service:String,username:String,url:String}
public struct DeviceContactExtendedData{let basicData:Basic;let urls:[Phone];let socialProfiles:[NativeProfile];let instantMessagingProfiles:[NativeProfile]}
CARD_SOURCE
extension ArchiveCandidateCard {
init(peerIds:Set<Int>,unresolvedPhone:Bool=false,identity:ArchiveCandidateCardIdentity?){
self.init(peerIds:peerIds);self.unresolvedPhone=unresolvedPhone;self.identity=identity;self.nativeURLs=[]
}}
final class Stamp:Equatable{var isCurrent=true;static func ==(a:Stamp,b:Stamp)->Bool{a===b}}
struct ArchiveCandidateCardEvidence:Equatable{let cards:[String:ArchiveCandidateCard]?,stamp:Stamp?;static let noCandidates=Self(cards:[:],stamp:nil)}
public struct AuthorizedAccountState{var peerId:Int}
final class ArchiveLockSession{static let shared=ArchiveLockSession();var unlocked=false,owner=true
func authorizationGeneration(accountId:Int64, accountPeerId:Int)->UInt64?{owner && accountPeerId==10 && accountId==1 ? 9:nil}
func isUnlocked(accountId:Int64, accountPeerId:Int)->Bool{unlocked}}
struct ArchivePasswordKeychain{static var absent=true;static func definitelyAbsentForVisibleExport(peerId:Int)->Bool{absent}}
enum ApplicationSpecificPreferencesKeys{static let chatArchiveSettings=1}
enum Namespaces{enum PeerGroup{static let archive=1}}
struct ChatArchiveSettings{static var `default`:Self{Self()};var pendingCredentialRevision:String?,isPasswordConfigured=false,individuallyLockedPeers=Set<Int>(),useBiometrics=false,biometricsDomainState:Data?,locksSavedMessages=true,locksArchive=true,legacyLockPasswordHash:String?,passwordVerifier:String?}
struct Pref{var data:ChatArchiveSettings?;func get(_ t:ChatArchiveSettings.Type)->ChatArchiveSettings?{data}}
enum Match{case peer(Int),unknown,unmatched}
public final class Transaction{var state:AuthorizedAccountState?=AuthorizedAccountState(peerId:10),pref:Pref?,stalePref:Pref?,holdCache=false,archived=Set<Int>(),matches=[String:Match](),writes=[String](),readNumbers=Set<String>()
struct P{var isDeleted=false};struct G{var groupId:Int?};func getFreshPeer(_ id:Int)->P?{P()};func getFreshState()->Any?{state};func getPeerChatListInclusion(_ id:Int,fresh:Bool)->G{G(groupId:archived.contains(id) ? 1:nil)}
func getFreshPreferencesEntry(key:Int)->Pref?{pref};func getState()->Any?{state};func getPreferencesEntry(key:Int)->Pref?{holdCache ? stalePref : pref}
func getPeerChatListIndex(_ id:Int)->(Int,Int)?{archived.contains(id) ? (1,0):nil}}
enum TelegramEngine{enum EngineData{enum Item{enum Contacts{struct DevicePhoneMatches{let numbers:Set<String>;init(_ n:Set<String>){numbers=n};func read(transaction:Transaction)->[String:Match]{transaction.readNumbers.formUnion(numbers);return transaction.matches.filter{numbers.contains($0.key)}}}}}}}
final class DB{let tx=Transaction();var pending=[()->Void]()
func transaction<T>(_ body:@escaping(Transaction)->T)->Signal<T,NoError>{Signal{s in self.pending.append{let r=body(self.tx);s.putNext(r);s.putCompletion()};return EmptyDisposable}}
func release(){let work=pending;pending=[];work.forEach{$0()}}}
public final class Account{struct Record{var int64:Int64};var id=Record(int64:1),peerId=10;let postbox=DB();var network=1,transformOutgoingMessageMedia:Int?}
class Engine{}
final class AccountContext{let account=Account(),engine=Engine()}
'''
common=common.replace('CARD_SOURCE',section(policy,'public struct ArchiveCandidateCardIdentity:','/// The Contacts notification'))
admission=section(send,'public struct ContactMessageDestination','public func enqueueMessages(account:')
pol=section(policy,'public func archiveContactEnqueueAdmission(','/// Widget timelines')
lease=section(read(account+'DeviceContactPresentationLease.swift'),'public final class DeviceContactPresentationLease {','    @discardableResult public func ownPushed')+'}'
api=section(read(account+'ContactSelectionController.swift'),'public typealias ContactSelectionValue','public protocol ContactSelectionCustomEnqueuing:')
emitter=section(controller,'    private let _result =','    private let confirmation:').replace('private func beginResult','func beginResult')
real=contact[contact.index('final class ArchiveTransferredContactSelection'):]
transfer=r'''
final class ArchiveDeviceCandidateLookup{static var evidence=ValuePromise<ArchiveCandidateCardEvidence>();static var active=0;init(){Self.active+=1};deinit{Self.active-=1}
func observe(context:AccountContext,ids:Set<String>)->Signal<ArchiveCandidateCardEvidence,NoError>{ids.isEmpty ? .single(.noCandidates):Self.evidence.get()}}
final class ArchiveCandidateListGate{struct Receipt{let revision:Int,ids:Set<Int>,cards:ArchiveCandidateCardEvidence,hidden:Set<Int>}
static var hidden=Set<Int>();static weak var latest:ArchiveCandidateListGate?;var revision=0,setCovered:((Bool)->Void)?
init(engine:Engine){Self.latest=self}
func start(){setCovered?(true)}
func beginReplacement(){revision+=1;setCovered?(true)}
func decisions(for ids:Set<Int>,cardEvidence:ArchiveCandidateCardEvidence)->Signal<Receipt,NoError>{beginReplacement();return .single(Receipt(revision:revision,ids:ids,cards:cardEvidence,hidden:ids.intersection(Self.hidden)))}
func sourceValidation(_ r:Receipt)->(()->Bool)?{let valid={self.revision==r.revision && r.cards.stamp?.isCurrent != false};return valid() ? valid:nil}
func confirmedAction(_ r:Receipt,peers:Set<Int>)->(()->Bool)?{guard peers==r.ids,peers.isDisjoint(with:Self.hidden) else{return nil};return sourceValidation(r)}
func confirmedDeviceAction(_ r:Receipt,cardId:String)->(()->Bool)?{guard let c=r.cards.cards?[cardId],c.permits(hidden:Self.hidden,protectedPolicy:true) else{return nil};return sourceValidation(r)}}
class PickerNode{let context=AccountContext();var cards=[String:ArchiveCandidateCard]()
func transfer(_ peers:[ContactListPeer],fromSearch:Bool,origin:@escaping()->Bool)->Signal<TransferredContactProof,NoError>{
 ArchiveTransferredContactSelection.capture(context:context,selected:peers,renderedCard:{self.cards[$0]},origin:origin)}}
class Picker{let contactsNode=PickerNode();var autoDismiss=true,closes=0
func dismiss(){closes+=1}
EMITTER
}
func pump(){RunLoop.main.run(until:Date(timeIntervalSinceNow:0.015))}
let basic=Basic(firstName:"A",lastName:"B",phoneNumbers:[Phone(label:"mobile",value:"555")])
let identity=ArchiveCandidateCardIdentity(givenName:"A",familyName:"B",numbers:["555"],labels:["mobile"])
let cloud=ContactListPeer.peer(.user(7),false,nil),card=ContactListPeer.deviceContact("canary",basic)
let rendered=ArchiveCandidateCard(peerIds:[7,41],identity:identity)
func evidence(_ aliases:Set<Int>,_ token:Stamp=Stamp())->ArchiveCandidateCardEvidence {ArchiveCandidateCardEvidence(cards:["canary":ArchiveCandidateCard(peerIds:aliases,identity:identity)],stamp:token)}
var p:Picker?=Picker();p!.contactsNode.cards=["canary":rendered]
let v:ContactSelectionValue=([cloud,card],.generic,false,nil,nil,nil)
var captured:ValidatedContactSelection?;var realDismissal=true
var d=p!.validatedResult.start(next:{captured=$0})
p!.beginResult(v,fromSearch:false,valid:{realDismissal})
pump();check(captured==nil && p!.closes==0,"no handoff until fresh native card receipt")
realDismissal=false;ArchiveDeviceCandidateLookup.evidence.set(evidence([7]));pump()
check(captured==nil,"origin changed while fresh native/DB receipt pending")
realDismissal=true;ArchiveCandidateListGate.hidden=[41];p!.beginResult(v,fromSearch:false,valid:{realDismissal});pump()
check(captured==nil,"rendered remote alias absent from import index cannot be dropped")
ArchiveCandidateListGate.hidden=[];let token=Stamp();ArchiveDeviceCandidateLookup.evidence.set(evidence([7],token));p!.beginResult(v,fromSearch:false,valid:{realDismissal});pump()
guard let accepted=captured else{fatalError("ordinary signed contact not delivered")}
let destination=ContactSendDestination(target:ContactMessageDestination(accountId:1,peerId:22,threadId:nil,storyId:nil,paidStars:nil),current:{true})
let bound=accepted.sending(to:destination)!
check(accepted.sending(to:destination)==nil,"replayed selection cannot create two independent sending grants")
check(bound.lease.isCurrent && bound.admission.quoting(count:2) != nil,"correct bound amount/count")
let beforeSwitch=bound.lease.captureSourceValidation()!
destination.lease.revoke()
check(!bound.lease.isCurrent && !beforeSwitch() && !bound.admission.isCurrent() && accepted.lease.isCurrent,"old screen revokes transfer to that exact target, not ordinary origin")
check(accepted.value.0==[cloud,card] && p!.closes==1,"same ordinary selected data and single auto dismissal")
let write=accepted.lease.captureSourceValidation()!;realDismissal=false
check(write() && accepted.lease.isCurrent,"no dependence on an unmounted UI")
token.isCurrent=false
check(!write() && !accepted.lease.isCurrent,"real producer invalidation before main queue")
var replayed:ContactSelectionValue?=v
let delayed=p!.result.start(next:{replayed=$0});pump();check(replayed==nil,"replayed legacy tuple cannot escape after revocation")
let view=NSObject();var redacted=false
let q=Picker(),other:ContactSelectionValue=([cloud],.generic,false,nil,nil,nil);var second:ValidatedContactSelection?
let observer=q.validatedResult.start(next:{second=$0});q.beginResult(other,fromSearch:false,valid:{true});pump()
guard let owner=second?.lease else{fatalError("cloud-only ordinary grant")};check(owner.track(view,hide:{_ in redacted=true},close:{_ in}),"actual effect member acquired")
ArchiveCandidateListGate.latest!.beginReplacement();pump();check(redacted && second==nil,"parent + retained result synchronously retire and no regrant")
p=nil;d.dispose();delayed.dispose();observer.dispose()
print("PASS: \(checks) source-extracted handoff/replay/child cases")
'''.replace('EMITTER',emitter)
compile_run('\n'.join([common,admission,pol,lease,api,real,transfer]))

writer=section(send,'public func enqueueMessages(account:','/// Group of simple call-invitation')+section(send,'public func enqueueWelcomeMessages(account:','public func resendMessages(')
media=r'''
struct Logger{static let shared=Self();func log(_ tag:String,_ text:String){}}
func forkApplyOutgoingTextRules(account:Account,peerId:Int,messages:[EnqueueMessage])->Signal<[EnqueueMessage],NoError>{.single(messages)}
func forkPrepareBannedGifVideos(account:Account,peerId:Int,messages:[EnqueueMessage])->Signal<[EnqueueMessage],NoError>{.single(messages)}
func opportunisticallyTransformOutgoingMedia(network:Int,postbox:DB,transformOutgoingMessageMedia:Int,messages:[EnqueueMessage],userInteractive:Bool)->Signal<[(Bool,EnqueueMessage)],NoError>{.single(messages.map{(false,$0)})}
func ephemeralBotPeerIdForEnqueuedMessage(transaction:Transaction,accountPeerId:Int,message:EnqueueMessage)->Int?{nil}
func unroutableEphemeralReplyTarget(_ message:EnqueueMessage)->Int?{nil}
func enqueueEphemeralOutgoingMessage(transaction:Transaction,account:Account,peerId:Int,transformedMedia:Bool,message:EnqueueMessage,botPeerId:Int,isWelcomeTemplate:Bool=false)->Int?{transaction.writes.append("welcome");return transaction.writes.count}
func _internal_sendEphemeralOutgoingMessage(account:Account,messageId:Int)->Signal<Never,NoError>{.complete()}
func enqueueMessages(transaction:Transaction,account:Account,peerId:Int,messages:[(Bool,EnqueueMessage)])->[Int?]{messages.map{_ in transaction.writes.append("normal");return transaction.writes.count}}
'''
cases=r'''
let acct=Account(),db=acct.postbox,tx=db.tx
let story=StoryId(peerId:22,id:111),otherStory=StoryId(peerId:22,id:222),price=StarsAmount(value:3)
func msg(_ story:StoryId?,_ price:StarsAmount?,_ thread:Int64?=nil)->EnqueueMessage{.message("demo",price.map{[PaidStarsMessageAttribute(stars:$0)]} ?? [],0,0,thread,nil,story,nil,nil,[])}
var rootOK=true
let native=ArchiveCandidateCard(peerIds:[15],identity:ArchiveCandidateCardIdentity(givenName:"D",familyName:"C",numbers:["n1"],labels:["cell"]))
func base()->ContactEnqueueAdmission{archiveContactEnqueueAdmission(accountId:1,accountPeerId:10,peerIds:[15],cards:[native],source:{rootOK})}
func bound(_ count:Int=2,_ expectedStory:StoryId?=story)->ContactEnqueueAdmission{base().bound(to:ContactMessageDestination(accountId:1,peerId:22,threadId:nil,storyId:expectedStory,paidStars:price),source:{true})!.quoting(count:count)!}
var last:[Int?]?
func post(_ grant:ContactEnqueueAdmission?,_ messages:[EnqueueMessage],peer:Int=22,welcome:Bool=false)->Disposable{
 last=nil
 let action=welcome ? enqueueWelcomeMessages(account:acct,peerId:peer,messages:messages,contactAdmission:grant):enqueueMessages(account:acct,peerId:peer,messages:messages,contactAdmission:grant)
 return action.start(next:{last=$0})
}
let messages=[msg(story,price),msg(story,price)], receipt=bound()
var d=post(receipt,messages);rootOK=false;db.release()
check(tx.writes.isEmpty && last==[],"source changed while writing queue held")
rootOK=true;tx.matches=["n1":.peer(15)]
d=post(receipt,messages,peer:77);db.release();check(tx.writes.isEmpty,"other visible destination cannot reuse consent")
d=post(receipt,[msg(otherStory,price),msg(otherStory,price)]);db.release();check(tx.writes.isEmpty,"same peer other story denied")
d=post(receipt,[msg(story,StarsAmount(value:9)),msg(story,price)]);db.release();check(tx.writes.isEmpty,"changed charge denied")
d=post(receipt,[msg(story,price,42),msg(story,price)]);db.release();check(tx.writes.isEmpty,"other thread denied")
d=post(receipt,[msg(story,price)]);db.release();check(tx.writes.isEmpty,"underquoted count denied")
tx.matches=["n1":.peer(99)];d=post(receipt,messages);db.release();check(tx.writes.isEmpty,"same stable card new cloud owner in fresh writer denied")
tx.matches=["n1":.peer(15)];var cfg=ChatArchiveSettings();cfg.isPasswordConfigured=true;tx.pref=Pref(data:cfg);tx.archived=[15]
d=post(receipt,messages);db.release();check(tx.writes.isEmpty,"archive group changed before database execution")
tx.archived=[]
let bad=ArchiveCandidateCard(peerIds:[],unresolvedPhone:true,identity:native.identity)
let incomplete=archiveContactEnqueueAdmission(accountId:1,accountPeerId:10,peerIds:[],cards:[bad],source:{true}).bound(to:ContactMessageDestination(accountId:1,peerId:22,threadId:nil,storyId:story,paidStars:price),source:{true})!.quoting(count:2)!
tx.matches=[:];d=post(incomplete,messages);db.release();check(tx.writes.isEmpty,"unknown native number under real protected policy denied")
tx.holdCache=true;tx.stalePref=Pref(data:.default);d=post(incomplete,messages);db.release();check(tx.writes.isEmpty,"unknown native number under real fresh protected policy denied despite stale ordinary cache");tx.holdCache=false
tx.matches=["n1":.peer(15)];d=post(receipt,messages);db.release();check(last?.compactMap{$0}.count==2 && tx.writes==["normal","normal"],"unchanged exact signed batch commits")
d=post(receipt,messages);db.release();check(tx.writes.count==2 && last==[],"replayed top-up callback cannot enqueue or debit again")
let welcome=bound(1,nil);d=post(welcome,[msg(nil,price)],welcome:true);db.release();check(tx.writes.last=="welcome","real welcome writer with exact proof")
d=post(welcome,[msg(nil,price)],welcome:true);db.release();check(tx.writes.count==3,"one shot applies to custom templates too")
d=post(nil,[msg(otherStory,nil)],peer:555);db.release();check(tx.writes.count==4,"unchanged ordinary enqueue (nil admission)")
check(tx.readNumbers==["n1"],"no contact table sweep")
print("PASS: \(checks) actual normal/welcome Postbox writer, lock, owner, story/thread/destination, quote/count, replay")
'''
compile_run('\n'.join([common,admission,pol,media,writer,cases]))
