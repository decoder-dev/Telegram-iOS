"""Execute the exact selected native-card proof and bounded hydration helpers.
The fixture supplies fake Contacts fields, receipt epoch and UI lease only; it never
reads a real address book or sends a message.
"""
from pathlib import Path
import os, subprocess, tempfile
root=Path(__file__).resolve().parents[2]
def extract(f,a,b):
    s=(root/f).read_text()
    return s[s.index(a):s.index(b,s.index(a))]
card=extract('submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift','public struct ArchiveCandidateCardIdentity:','/// The Contacts notification')
proof=extract('submodules/AccountContext/Sources/ContactSelectionController.swift','public struct TransferredContactProof {','public final class ContactSendDestination')
adapter=extract('submodules/TelegramUI/Sources/DeviceContactDataManager.swift','private func archiveCandidateContactBatch(','private protocol DeviceContactDataContext')
parser=extract('submodules/AccountContext/Sources/DeviceContactData.swift','public func parseAppSpecificContactReference(','public final class DeviceContactBasicData')
inputs=extract('submodules/ContactListUI/Sources/ArchiveTransferredContactSelection.swift','    private struct Inputs {','    private let gate:').replace('private struct Inputs','struct Inputs',1)
fixture=r'''
import Foundation
public struct PeerId: Hashable {
    public struct Id: Hashable {
        let raw: Int64
        static func _internalFromInt64Value(_ id:Int64)->Self { Self(raw:id) }
    }
    let namespace:Int; let id:Id
}
enum Namespaces { enum Peer { static let CloudUser=0 } }
public enum EnginePeer {public typealias Id=PeerId;case user(PeerId),secretChat(Secret)
    public struct Secret{let id:PeerId;let regularPeerId:PeerId}
    var id:PeerId {switch self{case let .user(id):return id;case let .secretChat(secret):return secret.id}}
}
let phonebookLegacyAppProfilePrefix = "https://t.me/@id"
public typealias DeviceContactStableId=String
public struct Value {let label:String;let value:String}
public struct Basic {let firstName:String;let lastName:String;let phoneNumbers:[Value]}
public struct Social {let label:String;let service:String;let username:String;let url:String}
public struct Instant {let label:String;let service:String;let username:String}
public struct DeviceContactExtendedData {let basicData:Basic;var urls:[Value]=[];var socialProfiles:[Social]=[];var instantMessagingProfiles:[Instant]=[]}
enum ContactListPeerId:Hashable { case peer(PeerId),deviceContact(String) }
enum ContactListPeer {case peer(EnginePeer,Bool,Int?),deviceContact(String,Basic)
    var id:ContactListPeerId {switch self{case let .peer(peer,_,_):return .peer(peer.id);case let .deviceContact(id,_):return .deviceContact(id)}}
}
public final class DeviceContactPresentationLease {var isCurrent=true}
public final class ContactEnqueueAdmission {}
struct Stamp {var isCurrent:Bool=true}
struct ArchiveCandidateCardEvidence {
    let cards:[String:ArchiveCandidateCard]?;let stamp:Stamp?
    static let noCandidates=Self(cards:[:],stamp:nil)
}
''' + card + proof + adapter + parser + inputs + r'''
var n=0
func check(_ value:@autoclosure()->Bool,_ name:String){n+=1;precondition(value(),name)}
func peer(_ v:Int64)->PeerId { PeerId(namespace:0,id:.init(raw:v)) }
let basic=Basic(firstName:"Fixture",lastName:"Only",phoneNumbers:[Value(label:"mobile",value:"555-0101")])
let identity=ArchiveCandidateCardIdentity(givenName:"Fixture",familyName:"Only",numbers:["555-0101"],labels:["mobile"])
func native(_ links:Set<ArchiveCandidateCardURL>) -> ArchiveCandidateCard {
    var c=ArchiveCandidateCard();c.identity=identity;archiveCandidateApplyReferences(links,to:&c);return c
}
let homepage=ArchiveCandidateCardURL(label:"Home",value:"https://example.invalid")
let privateAlias=ArchiveCandidateCardURL(label:"Telegram",value:"https://t.me/@id50")
let username=ArchiveCandidateCardURL(label:"Homepage",value:"HTTP://WWW.TELEGRAM.DOG./name")
let malformed=ArchiveCandidateCardURL(label:"Web",value:"https://t.me/@id9223372036854775807")
let social=ArchiveCandidateCardURL(label:"Work",value:"",kind:.socialProfile,service:"Telegram",username:"hidden")
let socialLink=ArchiveCandidateCardURL(label:"Work",value:"https://t.me/@id50",kind:.socialProfile,service:"Other",username:"")
let instant=ArchiveCandidateCardURL(label:"Other",value:"",kind:.instantMessage,service:"Telegram",username:"someUser")
var card=native([homepage])
check(card.nativeURLs == [homepage] && card.permits(hidden:[peer(50)],protectedPolicy:true),"actual ordinary URL remains available")
let lease=DeviceContactPresentationLease()
let issued=TransferredContactProof(lease:lease,admission:ContactEnqueueAdmission(),selectedCards:["native":card])
var full=DeviceContactExtendedData(basicData:basic,urls:[Value(label:"Home",value:"https://example.invalid")])
check(issued.permitsExtendedData(stableId:"native",data:full),"selected exact full native read works")
full.urls.append(Value(label:"Telegram",value:"https://t.me/@id50"))
check(!issued.permitsExtendedData(stableId:"native",data:full),"same basic but new hidden alias before OS notification denied")
full.urls=[Value(label:"Homepage",value:"https://example.invalid")]
check(!issued.permitsExtendedData(stableId:"native",data:full),"changed exact URL label not same card evidence")
full.urls=[Value(label:"Home",value:"https://example.invalid")]
full.socialProfiles=[Social(label:"Work",service:"Telegram",username:"hidden",url:"")]
check(!issued.permitsExtendedData(stableId:"native",data:full),"new hidden social alias before notification denied")
full.socialProfiles=[]
full.instantMessagingProfiles=[Instant(label:"Other",service:"Telegram",username:"someUser")]
check(!issued.permitsExtendedData(stableId:"native",data:full),"new hidden instant messenger alias before notification denied")
full.instantMessagingProfiles=[]
check(!issued.permitsExtendedData(stableId:"different",data:full),"other native ID denied")
lease.isCurrent=false
check(!issued.permitsExtendedData(stableId:"native",data:full),"relocked transfer cannot expose retained extended read")
lease.isCurrent=true
var offMainAllowed=true
let done=DispatchSemaphore(value:0)
DispatchQueue.global().async{offMainAllowed=issued.permitsExtendedData(stableId:"native",data:full);done.signal()}
done.wait();check(!offMainAllowed,"proof never reads UI's main lease from Contacts producer")
check(native([privateAlias]).peerIds == [peer(50)] && !native([privateAlias]).permits(hidden:[peer(50)],protectedPolicy:true),"known hidden alias remains scoped")
check(native([malformed,username]).unresolvedTelegramURL && !native([malformed,username]).permits(hidden:[],protectedPolicy:true),"malformed or unresolved link fails closed")
check(native([social,instant]).unresolvedTelegramURL && !native([social,instant]).permits(hidden:[],protectedPolicy:true),"named Telegram social and IM unresolved are not ordinary")
check(native([socialLink]).peerIds == [peer(50)] && !native([socialLink]).permits(hidden:[peer(50)],protectedPolicy:true),"known legacy alias in a social URL included")
var legacyUnknown=ArchiveCandidateCard();legacyUnknown.identity=identity
check(!legacyUnknown.matchesNativeContent(identity:identity,urls:[]),"missing observation is not verified empty")
check(native([]).matchesNativeContent(identity:identity,urls:[]),"verified empty remains usable")
let orig=Inputs([.deviceContact("native",basic)],renderedCard:{_ in card})!
check(orig.projected(.init(cards:["native":card],stamp:Stamp())) != nil,"bounded second receipt same exact references transfers")
check(orig.projected(.init(cards:["native":native([homepage,privateAlias])],stamp:Stamp())) == nil,"new URI before handoff cannot be regranted by an unchanged basic row")
check(Inputs([.deviceContact("native",basic)],renderedCard:{_ in legacyUnknown}) == nil,"no transfer from legacy missing native references")
let duplicates=archiveCandidateContactBatch(["native"],current:{true},read:{_ in [("native",card),("native",native([homepage,privateAlias]))]})
check(duplicates?["native"]?.ambiguousIdentity == true,"duplicate stable ID with differing raw reference sets quarantined")
let identical=archiveCandidateContactBatch(["native"],current:{true},read:{_ in [("native",card),("native",card)]})
check(identical?["native"]?.ambiguousIdentity == false,"identical unified rows remain usable")
print("PASS \(n) assertions: exact native reference hydration, transfer, stable IDs, post-relock and duplicate card checks")
'''
# Tie the pure proof to all actual UI readers, not just a helper fixture.
consumer_files=['submodules/ContactListUI/Sources/ContactsController.swift','submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift','submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift']
counts=[1,2,1]
for f,count in zip(consumer_files,counts):
    s=(root/f).read_text()
    assert s.count('permitsExtendedData(stableId: id, data:')>=count, f
source=(root/'submodules/TelegramUI/Sources/DeviceContactDataManager.swift').read_text()
assert 'CNContact.predicateForContacts(withIdentifiers: chunk)' in source
assert 'archiveCandidateApplyReferences(references, to: &result)' in source
with tempfile.TemporaryDirectory(prefix='archive-hydrated-native-fixture-') as d:
    d=Path(d);(d/'main.swift').write_text(fixture)
    subprocess.run([os.environ.get('SWIFTC','swiftc'),'-swift-version','5','-suppress-warnings','-o',str(d/'test'),str(d/'main.swift')],check=True)
    subprocess.run([str(d/'test')],check=True)
