"""Compile the real candidate-key Postbox view/Engine adapter against an in-memory fixture table."""
import os,subprocess,tempfile
from pathlib import Path
root=Path(__file__).resolve().parents[2]
view=(root/'submodules/Postbox/Sources/DeviceContactImportInfoTable.swift').read_text().split('final class MutableDeviceContactImportInfoView:',1)[1]
core=(root/'submodules/TelegramCore/Sources/TelegramEngine/Data/ContactsData.swift').read_text()
adapter=core[core.index('        public enum DevicePhoneMatch:'):core.index('        public struct List:')]
fixture='''import Foundation
public struct ValueBoxKey:Hashable {let raw:String}
public protocol PostboxCoding {}
public protocol PostboxView:AnyObject {}
protocol MutablePostboxView:AnyObject {func replay(postbox:PostboxImpl,transaction:PostboxTransaction)->Bool;func refreshDueToExternalTransaction(postbox:PostboxImpl)->Bool;func immutableView()->PostboxView}
public struct DeviceContactNormalizedPhoneNumber:Hashable {let rawValue:String}
enum TelegramDeviceContactImportIdentifier {case phoneNumber(DeviceContactNormalizedPhoneNumber);var key:ValueBoxKey { switch self {case let .phoneNumber(n):return .init(raw:n.rawValue)} }}
public enum EnginePeer {public typealias Id=Int}
enum Namespaces {enum Peer {static let CloudUser=0}}
extension Int {var namespace:Int {self < 0 ? 7 : 0};var id:Int{self};func _internalGetInt64Value()->Int64{Int64(self)}}
enum TelegramDeviceContactImportedData:PostboxCoding {case imported(Int,Int,Int?),retryLater}
struct Corrupt:PostboxCoding {}
struct PostboxTransaction {let changedDeviceContactImportIdentifiers:Set<ValueBoxKey>}
final class FixtureTable {
  var keys:[ValueBoxKey:PostboxCoding]=[:];var read:[ValueBoxKey]=[]
  func get(_ k:ValueBoxKey)->PostboxCoding? {read.append(k);return keys[k]}
}
final class PostboxImpl {let deviceContactImportInfoTable=FixtureTable()}
public struct Transaction {let db:PostboxImpl;func getDeviceContactImportInfo(_ key:ValueBoxKey)->PostboxCoding?{db.deviceContactImportInfoTable.get(key)}}
enum PostboxViewKey {case deviceContactImportIdentifiers(Set<ValueBoxKey>)}
public protocol TelegramEngineDataItem {associatedtype Result}
protocol PostboxViewDataItem {associatedtype Result;var key:PostboxViewKey{get};func extract(view:PostboxView)->Result}
final class MutableDeviceContactImportInfoView:'''+view+'''
public enum Contacts {
'''+adapter+'''
}
let db=PostboxImpl()
let phone="(020) 0041", second="+44 02", foreign="do-not-read"
func key(_ s:String)->ValueBoxKey{.init(raw:s)}
let adapter=Contacts.DevicePhoneMatches([phone,second])
guard case let .deviceContactImportIdentifiers(keys)=adapter.key else{fatalError()}
db.deviceContactImportInfoTable.keys=[key(phone):TelegramDeviceContactImportedData.imported(0,0,42),key(second):TelegramDeviceContactImportedData.retryLater,key(foreign):Corrupt()]
let view=MutableDeviceContactImportInfoView(postbox:db,identifiers:keys)
func mix()->[String:Contacts.DevicePhoneMatch]{adapter.extract(view:view.immutableView())}
precondition(Set(db.deviceContactImportInfoTable.read)==[key(phone),key(second)])
precondition(mix()==[phone:.peer(42),second:.unknown])
db.deviceContactImportInfoTable.read=[]
precondition(!view.replay(postbox:db,transaction:.init(changedDeviceContactImportIdentifiers:[key(foreign)])))
precondition(db.deviceContactImportInfoTable.read.isEmpty)
db.deviceContactImportInfoTable.keys[key(phone)]=TelegramDeviceContactImportedData.imported(0,0,50)
precondition(mix()[phone] == .peer(42) && adapter.read(transaction:.init(db:db))[phone] == .peer(50),"actual writer reads new owner even before view replay")
db.deviceContactImportInfoTable.read=[]
precondition(view.replay(postbox:db,transaction:.init(changedDeviceContactImportIdentifiers:[key(phone),key(foreign)])))
precondition(db.deviceContactImportInfoTable.read==[key(phone)] && mix()[phone] == .peer(50))
db.deviceContactImportInfoTable.keys[key(phone)]=nil
db.deviceContactImportInfoTable.keys[key(second)]=TelegramDeviceContactImportedData.imported(0,0,nil)
precondition(view.replay(postbox:db,transaction:.init(changedDeviceContactImportIdentifiers:keys)))
precondition(mix()==[phone:.unknown,second:.unmatched])
db.deviceContactImportInfoTable.keys[key(second)]=Corrupt()
db.deviceContactImportInfoTable.read=[]
precondition(view.refreshDueToExternalTransaction(postbox:db))
precondition(mix()[second] == .unknown && Set(db.deviceContactImportInfoTable.read)==keys)
db.deviceContactImportInfoTable.keys[key(second)]=TelegramDeviceContactImportedData.imported(0,0,-42)
precondition(view.refreshDueToExternalTransaction(postbox:db) && mix()[second] == .unknown)
precondition(validImportedCloudUserId(42) && !validImportedCloudUserId(0) && !validImportedCloudUserId(.min))
precondition(!validImportedCloudUserId(Int64(7)<<32 | 1) && !validImportedCloudUserId(Int64(1)<<61 | 4))
print("PASS 13 assertions: actual Postbox view and TelegramEngine phone association adapter; candidate-only reads, raw format, reassign/delete/corrupt/external change")
'''
decoder=(root/'submodules/TelegramCore/Sources/SyncCore/SyncCore_TelegramDeviceContactImportedData.swift').read_text()
fixture=decoder[decoder.index('private func validImportedCloudUserId('):decoder.index('public enum TelegramDeviceContactImportedData:')]+fixture
with tempfile.TemporaryDirectory(prefix='archive-import-fixture-') as tmp:
    tmp=Path(tmp); (tmp/'main.swift').write_text(fixture)
    subprocess.run([os.environ.get('SWIFTC','swiftc'),'-swift-version','5','-suppress-warnings','-module-cache-path',str(tmp/'module-cache'),'-o',str(tmp/'test'),str(tmp/'main.swift')],check=True)
    subprocess.run([str(tmp/'test')],check=True)
