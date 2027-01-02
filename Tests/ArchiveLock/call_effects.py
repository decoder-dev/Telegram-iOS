"""Exercise exact scoped invite writer and its transaction authorization, using a held in-memory queue. No device, wallet, network, or real messages."""
from pathlib import Path
import os,subprocess,tempfile
root=Path(__file__).resolve().parents[2]
def section(f,a,b):
 s=(root/f).read_text();return s[s.index(a):s.index(b,s.index(a))]
core='submodules/TelegramCore/Sources/'
policy=section('submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift','public func archiveCandidateAllowsCallEffect(','/// Widget timelines')
writer=section(core+'PendingMessages/EnqueueMessage.swift','public func enqueueConfirmedCallInviteLinks(','public func enqueueWelcomeMessages(')
capture=section('submodules/AccountContext/Sources/AccountContext.swift','public extension CallHistoryRouteAdmission {\n    /// A scoped invite','public enum SendInviteLinkScreenSubject')
kit=Path(os.environ.get('SWIFT_SIGNAL_KIT_ROOT',root/'submodules/SSignalKit/SwiftSignalKit/Source'))
fixture=r'''import Foundation
typealias os_unfair_lock=NSLock
func os_unfair_lock_lock(_ lock:inout os_unfair_lock){lock.lock()}
func os_unfair_lock_unlock(_ lock:inout os_unfair_lock){lock.unlock()}
func pthread_main_np()->Int32 {Thread.isMainThread ? 1:0}
func CFAbsoluteTimeGetCurrent()->Double{Date.timeIntervalSinceReferenceDate}
public typealias PeerId=Int
extension Int {func toInt64()->Int64{Int64(self)}}
public struct EnginePeer {public typealias Id=Int}
public typealias MessageAttribute=Int
public struct EngineMessage {public typealias Attribute=Int}
public struct AuthorizedAccountState {let peerId:Int}
public final class ArchiveLockSession {static let shared=ArchiveLockSession();var owner=true;var unlocked=false
func authorizationGeneration(accountId:Int64,accountPeerId:Int)->UInt64?{owner && accountId==1 && accountPeerId==10 ? 7:nil}
func isUnlocked(accountId:Int64,accountPeerId:Int)->Bool{unlocked}}
struct ArchivePasswordKeychain {static var absent=true;static func definitelyAbsentForVisibleExport(peerId:Int)->Bool{absent}}
enum ApplicationSpecificPreferencesKeys {static let chatArchiveSettings=3}
enum Namespaces {enum PeerGroup {static let archive=1}}
struct ChatArchiveSettings {
static var `default`:Self{Self()}
var pendingCredentialRevision:String?;var isPasswordConfigured=false;var individuallyLockedPeers=Set<Int>();var useBiometrics=false;var biometricsDomainState:Data?
var legacyLockPasswordHash:String?;var passwordVerifier:String?;var locksSavedMessages=true;var locksArchive=true
}
struct Pref {let data:ChatArchiveSettings?;func get(_ type:ChatArchiveSettings.Type)->ChatArchiveSettings?{data}}
public final class Transaction {
 struct RawPeer{var isDeleted:Bool};var deleted=Set<Int>()
 struct Inclusion{let groupId:Int?}
 var state:AuthorizedAccountState? = .init(peerId:10);var pref:Pref?;var archived=Set<Int>()
 var written:[(Int,String,[Int])]=[];var observed=[Int]()
 func getFreshState()->Any?{state};func getState()->Any?{AuthorizedAccountState(peerId:10)}
 func getFreshPreferencesEntry(key:Int)->Pref?{pref};func getPreferencesEntry(key:Int)->Pref?{nil}
 func getFreshPeer(_ id:Int)->RawPeer?{RawPeer(isDeleted:deleted.contains(id))}
 func getPeerChatListIndex(_ id:Int)->(Int,Int)?{nil}
 func getPeerChatListInclusion(_ id:Int,fresh:Bool)->Inclusion{precondition(fresh);observed.append(id);return Inclusion(groupId:archived.contains(id) ? 1:nil)}
}
final class DB {let tx=Transaction(); var pending:[()->Void]=[]
 func transaction<T>(_ f:@escaping(Transaction)->T)->Signal<T,NoError>{Signal{s in self.pending.append{ let r=f(self.tx);s.putNext(r);s.putCompletion() };return EmptyDisposable}}
 func release(){let actions=pending;pending=[];for f in actions{f()}}
}
public final class Account {struct Record{let int64:Int64=1};let id=Record();let peerId=10;let postbox=DB()}
public final class AccountContext{let account=Account()}
public enum EnqueueMessage {case message(text:String,attributes:[Int],inlineStickers:[Int:Int],mediaReference:Int?,threadId:Int?,replyToMessageId:Int?,replyToStoryId:Int?,localGroupingKey:Int?,correlationId:Int?,bubbleUpEmojiOrStickersets:[Int])}
func forkApplyOutgoingTextRules(account:Account,peerId:Int,messages:[EnqueueMessage])->Signal<[EnqueueMessage],NoError>{.single(messages)}
func enqueueMessages(transaction:Transaction,account:Account,peerId:Int,messages:[(Bool,EnqueueMessage)])->[Int?]{return messages.map{value in switch value.1 {case let .message(text,attrs,_,_,_,_,_,_,_,_):transaction.written.append((peerId,text,attrs));return transaction.written.count}}}
public final class CallHistoryRouteAdmission {var live=true;var source=true;func isCurrent()->Bool{live};func sourceIsCurrent()->Bool{source}}
''' +policy+writer+capture+r'''
let app=AccountContext(), admission=CallHistoryRouteAdmission(), tx=app.account.postbox.tx
let ids:Set<Int>=[42,100], amounts=[42:[8],100:[]]
var yes=true,last:Bool?,n=0
func check(_ v:@autoclosure()->Bool,_ why:String){n+=1;precondition(v(),why)}
func submit()->Disposable{last=nil;return admission.enqueueInviteLinks(context:app,link:"test.invalid/invite",recipients:amounts,selectionIsCurrent:{yes}).start(next:{last=$0})}
var d=submit();check(last==nil && tx.written.isEmpty,"real writer awaits actual DB")
admission.source=false;app.account.postbox.release();check(last==false && tx.written.isEmpty,"held DB post-relock does not queue or debit")
admission.source=true;d=submit();yes=false;app.account.postbox.release();check(last==false && tx.written.isEmpty,"held DB selection changes cannot reuse paid consent")
yes=true;d=submit();tx.pref=Pref(data:nil);app.account.postbox.release();check(last==false && tx.written.isEmpty,"fresh corrupt storage defeats previous grant")
var contradictory=ChatArchiveSettings();contradictory.passwordVerifier="synthetic";tx.pref=Pref(data:contradictory);d=submit();app.account.postbox.release();check(last==false && tx.written.isEmpty,"unexpected persisted backup cannot make a missing live credential ordinary")
tx.pref=nil;tx.deleted=[42];d=submit();app.account.postbox.release();check(last==false && tx.written.isEmpty,"deleted actual recipient denies entire group")
tx.deleted=[];var cfg=ChatArchiveSettings();cfg.isPasswordConfigured=true
tx.pref=Pref(data:cfg);d=submit();tx.archived=[100];app.account.postbox.release();check(last==false && tx.written.isEmpty,"second hidden recipient means no first send")
tx.archived=[];d=submit();tx.state=AuthorizedAccountState(peerId:999);app.account.postbox.release();check(last==false && tx.written.isEmpty,"wrong account in writer denies")
tx.state=AuthorizedAccountState(peerId:10);cfg.pendingCredentialRevision="opaque";tx.pref=Pref(data:cfg);ArchiveLockSession.shared.unlocked=true;d=submit();app.account.postbox.release();check(last==false && tx.written.isEmpty,"pending revision blocks even old unlock")
cfg.pendingCredentialRevision=nil;tx.pref=Pref(data:cfg);ArchiveLockSession.shared.unlocked=false
d=submit();app.account.postbox.release();check(last==true && tx.written.count==2,"legitimately confirmed group admitted")
check(tx.written.map{$0.0}==[42,100] && tx.written.map{$0.2}==[[8],[]] && Set(tx.observed).isSubset(of:ids),"only true IDs/amounts and bounded membership queries")
check(!archiveCandidateAllowsCallEffect(transaction:tx,accountId:1,accountPeerId:10,recipients:nil),"protected global clear denied")
ArchiveLockSession.shared.unlocked=true
check(archiveCandidateAllowsCallEffect(transaction:tx,accountId:1,accountPeerId:10,recipients:nil),"unrestricted global clear allowed")
ArchiveLockSession.shared.owner=false
check(!archiveCandidateAllowsCallEffect(transaction:tx,accountId:1,accountPeerId:10,recipients:ids),"account record generation absent denies")
print("PASS \(n) actual scoped enqueue/transaction checks; held database, unchanged/changed recipients, amount, policy, generation and global clear; no live effects")
'''
with tempfile.TemporaryDirectory() as d:
 d=Path(d);(d/'main.swift').write_text(fixture)
 dispatch=(kit/'Signal_Dispatch.swift').read_text();(d/'Dispatch.swift').write_text(dispatch[:dispatch.index('public func deliverOn<T, E>(_ threadPool:')])
 files=['Timer','Atomic','Bag','Disposable','Lock','Queue','Subscriber','Promise','Signal','Signal_Combine','Signal_Meta','Signal_Mapping','Signal_Single','Signal_Take','ForkInstrumentation']
 subprocess.run([os.environ.get('SWIFTC','swiftc'),'-swift-version','5','-suppress-warnings','-o',str(d/'bridge'),*(str(kit/(s+'.swift')) for s in files),str(d/'Dispatch.swift'),str(d/'main.swift')],check=True)
 subprocess.run([str(d/'bridge')],check=True)
