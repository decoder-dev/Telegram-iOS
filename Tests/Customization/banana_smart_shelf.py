"""Real pure smart-shelf projection, layout, and account bookmark facade.

No Apple UI mocking. The source checks only prove route and lifecycle wiring;
the actual touch targets and destination behavior belong to native simulator QA.
"""
from pathlib import Path
import subprocess
import tempfile
import os

ROOT=Path(__file__).resolve().parents[2]
prefs=ROOT/"submodules/TelegramUIPreferences/Sources"
focus=(prefs/"BananaFocusFilter.swift").read_text()
shelf=(prefs/"BananaSmartShelf.swift").read_text()
raw=(prefs/"ForkLocalChatData.swift").read_text()
bookmarks=raw[raw.index("public struct ForkMessageBookmark:"):raw.index("/// Preferred slot after Gallery")]
peer_policy=(prefs/"BananaFocusPeerPolicy.swift").read_text()
extension=peer_policy[peer_policy.index("public extension ForkMessageBookmarks"):peer_policy.index("/// Actual Telegram cached-user policy")]
store=(ROOT/"submodules/TelegramCore/Sources/Arena/BananaAccountListStore.swift").read_text().replace("import Postbox","").replace("UserDefaults.standard","isolated")
harness=r"""
import Foundation
public struct PeerId: Hashable {
    public let id: Int64
    public init(_ id:Int64) { self.id=id }
    public func toInt64()->Int64 { id }
    public var namespace:Int { id < 0 ? 1 : 0 }
}
public enum EnginePeer { public typealias Id=PeerId }
public enum Namespaces { public enum Peer { public static let SecretChat=1 } }
let domain="BananaShelfTest-"+UUID().uuidString
let isolated=UserDefaults(suiteName:domain)!
enum BananaBookmarkReminders {
    static func cancelBookmark(accountPeerId:Int64,identity:String) {}
}
"""
cases=r"""
func chat(_ id:Int64, unread:Bool=false, mentions:Bool=false, draft:Bool=false, muted:Bool=false, protected:Bool=false)->BananaSmartShelfChat {
    BananaSmartShelfChat(peerId:id,metadata:BananaFocusMetadata(unread:unread,mentions:mentions,draft:draft,muted:muted,protected:protected))
}
let empty=BananaSmartShelfInput(accountId:1,chats:[],laterPeerIds:[])
precondition(empty.destinations(accountId:1,protectedPeerIds:[],eligibleLaterPeerIds:[],showsImportant:true) == [])
let items=[chat(10,unread:true,muted:true),chat(11,draft:true),chat(12,mentions:true),
           chat(13,draft:true,protected:true),chat(14,unread:true)]
let snapshot=BananaSmartShelfInput(accountId:1,chats:items,laterPeerIds:[20,21,22])
precondition(snapshot.destinations(accountId:1,protectedPeerIds:nil,eligibleLaterPeerIds:[20],showsImportant:true) == [], "Unknown protection must fail closed")
precondition(snapshot.destinations(accountId:2,protectedPeerIds:[],eligibleLaterPeerIds:[20],showsImportant:true) == [], "Never cross account records")
precondition(snapshot.destinations(accountId:1,protectedPeerIds:[],eligibleLaterPeerIds:[20]) == [.replyLater,.drafts], "Missing preference hides only Important")
precondition(snapshot.destinations(accountId:1,protectedPeerIds:[],eligibleLaterPeerIds:[20],showsImportant:true) == [.replyLater,.drafts,.important])
precondition(snapshot.destinations(accountId:1,protectedPeerIds:[11,20,12,14],eligibleLaterPeerIds:[20],showsImportant:true) == [],
             "Protected, deleted/unverified bookmark and muted unread cannot reveal a destination")
precondition(snapshot.destinations(accountId:1,protectedPeerIds:[11,20],eligibleLaterPeerIds:[20],showsImportant:true) == [.important])
precondition(BananaSmartShelfInput(accountId:1,chats:[chat(7,draft:true,muted:true)],laterPeerIds:[]).destinations(accountId:1,protectedPeerIds:[],eligibleLaterPeerIds:[],showsImportant:true) == [.drafts,.important])
let onlyImportant=BananaSmartShelfInput(accountId:1,chats:[chat(50,mentions:true)],laterPeerIds:[])
precondition(onlyImportant.destinations(accountId:1,protectedPeerIds:[],eligibleLaterPeerIds:[]) == [])
let preferenceDomain="BananaShelfImportant-"+UUID().uuidString
let preferenceDefaults=UserDefaults(suiteName:preferenceDomain)!
defer { preferenceDefaults.removePersistentDomain(forName:preferenceDomain) }
precondition(!BananaSmartShelfImportant.isEnabled(accountId:1,defaults:preferenceDefaults))
precondition(!BananaSmartShelfImportant.isEnabled(accountId:2,defaults:preferenceDefaults))
BananaSmartShelfImportant.setEnabled(true,accountId:1,defaults:preferenceDefaults)
precondition(BananaSmartShelfImportant.isEnabled(accountId:1,defaults:preferenceDefaults))
precondition(!BananaSmartShelfImportant.isEnabled(accountId:2,defaults:preferenceDefaults))
precondition(onlyImportant.destinations(accountId:1,protectedPeerIds:[],eligibleLaterPeerIds:[],showsImportant:BananaSmartShelfImportant.isEnabled(accountId:1,defaults:preferenceDefaults)) == [.important])
BananaSmartShelfImportant.setEnabled(true,accountId:2,defaults:preferenceDefaults)
BananaSmartShelfImportant.setEnabled(false,accountId:1,defaults:preferenceDefaults)
precondition(!BananaSmartShelfImportant.isEnabled(accountId:1,defaults:preferenceDefaults))
precondition(BananaSmartShelfImportant.isEnabled(accountId:2,defaults:preferenceDefaults))
precondition(onlyImportant.destinations(accountId:1,protectedPeerIds:[],eligibleLaterPeerIds:[],showsImportant:BananaSmartShelfImportant.isEnabled(accountId:1,defaults:preferenceDefaults)) == [])
precondition(snapshot.destinations(accountId:1,protectedPeerIds:[],eligibleLaterPeerIds:[20],showsImportant:BananaSmartShelfImportant.isEnabled(accountId:1,defaults:preferenceDefaults)) == [.replyLater,.drafts])
let over=BananaSmartShelfInput(accountId:1,chats:Array(repeating:chat(1),count:100)+[chat(2,draft:true)],laterPeerIds:Array(repeating:3,count:100)+[4])
precondition(over.chats.count==100 && over.laterPeerIds.count==100)
precondition(over.destinations(accountId:1,protectedPeerIds:[],eligibleLaterPeerIds:[4],showsImportant:true) == [])
precondition(BananaSmartShelfLayout.fitsInline(width:370,titleWidths:[90,50,60]))
precondition(!BananaSmartShelfLayout.fitsInline(width:280,titleWidths:[90,50,60]))
precondition(!BananaSmartShelfLayout.fitsInline(width:370,titleWidths:[220,160,160]),"XL must reflow without shrinking text")
precondition(!BananaSmartShelfLayout.fitsInline(width:120,titleWidths:[1,1,1]))
precondition(!BananaSmartShelfLayout.fitsInline(width:.nan,titleWidths:[80]))
precondition(BananaSmartShelfLayout.fontPointSize(appResolvedSize:17,preferredSubheadlineSize:15)==15)
precondition(BananaSmartShelfLayout.fontPointSize(appResolvedSize:53,preferredSubheadlineSize:47)==51, "Largest app-resolved text must not be scaled twice")
precondition(BananaSmartShelfLayout.fontPointSize(appResolvedSize:17,preferredSubheadlineSize:47)==47, "System accessibility remains available with fixed app font")
for known in [false,true] {
    for copy in [false,true] {
        for own in [false,true] {
            precondition(BananaSmartShelfPrivacy.privateUserIsRestricted(isKnown:known,copyProtected:copy,ownCopyProtected:own) == (!known || copy || own))
        }
    }
}
let singlePrivate=BananaSmartShelfInput(accountId:1,chats:[chat(11,draft:true)],laterPeerIds:[11])
func currentAvailability(_ known:Bool,_ copy:Bool,_ own:Bool)->[BananaSmartShelfDestination] {
    let restricted=BananaSmartShelfPrivacy.privateUserIsRestricted(isKnown:known,copyProtected:copy,ownCopyProtected:own)
    return singlePrivate.destinations(accountId:1,protectedPeerIds:restricted ? [11] : [],eligibleLaterPeerIds:restricted ? [] : [11],showsImportant:true)
}
precondition(currentAvailability(false,false,false).isEmpty)
precondition(currentAvailability(true,false,false)==[.replyLater,.drafts,.important])
precondition(currentAvailability(true,true,false).isEmpty)
precondition(currentAvailability(true,false,true).isEmpty)
precondition(currentAvailability(true,false,false)==[.replyLater,.drafts,.important])

final class Events: @unchecked Sendable {
    private let lock=NSLock()
    private var ids:[Int64]=[]
    func add(_ id:Int64) { lock.lock();ids.append(id);lock.unlock() }
    func read()->[Int64] { lock.lock();defer{lock.unlock()};return ids }
}
func testBookmarkStore() {
    defer { isolated.removePersistentDomain(forName:domain) }
    let a=PeerId(100),b=PeerId(200)
    let events=Events()
    let observer=NotificationCenter.default.addObserver(forName:ForkMessageBookmarks.didChangeNotification,object:nil,queue:nil) {
        if let account=$0.object as? NSNumber { events.add(account.int64Value) }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    func bookmark(_ peer:Int64,_ id:Int32)->ForkMessageBookmark {
        ForkMessageBookmark(peerId:peer,threadId:nil,messageNamespace:0,messageId:id,chatTitle:"Private",snippet:"Never exposed",tags:[],messageDate:0,createdAt:0)
    }
    let first=bookmark(10,1), second=bookmark(10,2), secret=bookmark(-20,3), other=bookmark(30,4)
    ForkMessageBookmarks.markForLater(accountPeerId:a,first)
    ForkMessageBookmarks.markForLater(accountPeerId:a,second)
    ForkMessageBookmarks.markForLater(accountPeerId:a,secret)
    ForkMessageBookmarks.markForLater(accountPeerId:b,other)
    precondition(ForkMessageBookmarks.recentLaterPeerIds(accountPeerId:a)==[PeerId(10)])
    precondition(ForkMessageBookmarks.recentLaterPeerIds(accountPeerId:b)==[PeerId(30)])
    ForkMessageBookmarks.setReadingState(accountPeerId:a,identity:first.identity,state:.done)
    precondition(ForkMessageBookmarks.recentLaterPeerIds(accountPeerId:a)==[PeerId(10)])
    ForkMessageBookmarks.remove(accountPeerId:a,identity:second.identity)
    precondition(ForkMessageBookmarks.recentLaterPeerIds(accountPeerId:a).isEmpty)
    precondition(ForkMessageBookmarks.recentLaterPeerIds(accountPeerId:b)==[PeerId(30)])
    precondition(events.read()==[100,100,100,200,100,100])
    for i in 1...105 { ForkMessageBookmarks.markForLater(accountPeerId:a,bookmark(Int64(i)+1000,Int32(i))) }
    precondition(ForkMessageBookmarks.recentLaterPeerIds(accountPeerId:a).count==100)
    precondition(ForkMessageBookmarks.recentLaterPeerIds(accountPeerId:b)==[PeerId(30)])
}
testBookmarkStore()
print("Production shelf zero/protected/secret/unknown/account isolation, exact Focus predicates, bounded layout and real bookmark change notifications passed.")
"""
with tempfile.TemporaryDirectory() as tmp:
    main=Path(tmp)/"main.swift"
    main.write_text(harness+"\n"+focus+"\n"+shelf+"\n"+store+"\n"+bookmarks+"\n"+extension+"\n"+cases)
    out=Path(tmp)/"shelf"
    subprocess.run(["swiftc","-warnings-as-errors",str(main),"-o",str(out)],check=True)
    subprocess.run([str(out)],check=True,env=dict(os.environ,HOME=tmp,XDG_CONFIG_HOME=tmp))

base=ROOT/"submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources"
source=(base/"ChatListV2SmartShelf.swift").read_text()
assert "context.engine.messages.chatList(" not in source
assert "source.items.prefix(BananaFocusFilter.maxSourceChats)" in source
assert "applicationIsActive" in source and "appLockContext.isPasscodeLocked" in source
assert "self.protectionDisposable.set(nil)" in source and "self.bookmarksSettingDisposable.set(nil)" in source
assert "account.int64Value == self.context.account.peerId.toInt64()" in source
assert "self.generation == generation" in source and "bananaFocusRestrictedPeerIds(engine:" in source
assert "protectedChatPeerIds(engine:" in peer_policy and "Peer.CachedData.init" in peer_policy
assert "user?.flags.contains(.copyProtectionEnabled)" in peer_policy and "user?.flags.contains(.myCopyProtectionEnabled)" in peer_policy
assert "isKnown: user != nil" in peer_policy and "engine.account.peerId" in peer_policy
assert "engine.data.subscribe" in peer_policy and "engine.data.get(" not in peer_policy
assert "fontPointSize" in source and "UIFontMetrics(" not in source
assert "UIButton(type: .system)" in source and "max(44.0," in source
assert 'button.accessibilityIdentifier = "banana.shelf." + destination.rawValue' in source
assert "BananaSmartShelfLayout.fitsInline" in source
assert "Timer(" not in source and "asyncAfter" not in source
# Initial preference is read before the page projection, and a visible notification only
# changes the account's cached destination projection. No loaded chat or protection fetch is repeated.
assert source.index("self.showsImportant = BananaSmartShelfImportant.isEnabled(") < source.index("self.page?.onSmartShelfSourceUpdated =")
observer=source.split("forName: BananaSmartShelfImportant.didChangeNotification",1)[1].split("self.page?.onSmartShelfSourceUpdated =",1)[0]
assert "account.int64Value == self.context.account.id.int64" in observer
assert "self.updateDestinations()" in observer and "self.refreshProtection()" not in observer
assert "showsImportant: self.showsImportant" in source
empty=source.split("guard count > 0 else {",1)[1].split("let equalWidth",1)[0]
assert "removeFromSuperview()" in empty and "self.accessibilityElements = []" in empty and "height: 0.0" in empty
header=(base/"ChatListV2ScreenFolders.swift").read_text()
assert "let hasSmartShelf = shelfEligible && !self.smartShelf.destinations.isEmpty" in header
assert "if hasSmartShelf {" in header and "if panels.isEmpty {\n                return nil" in header
settings=(ROOT/"submodules/SettingsUI/Sources/ForkExtrasController.swift").read_text()
for check in ("[1601, 52, 1499, 1546, 1547, 1548, 1549, 2703]", "case .importantShelf: return 2703",
              "Показывать «Важное»", "Show Important", "BananaSmartShelfImportant.setEnabled(enabled, accountId: context.account.id.int64)"):
    assert check in settings

page=(base/"ChatListV2PageData.swift").read_text()
assert "smartShelfSource = update.list" in page and "!update.list.hasLater" in page and "!request.unreadOnly" in page
screen=(base/"ChatListV2Screen.swift").read_text()
for guard in ("self.shared.selectedFolder == .all","self.v2SearchDisplayController == nil","!self.isUnreadOnly","!self.isSideList","!self.isReorderingFolders","currentState.editing"):
    assert guard in screen
routes=(ROOT/"submodules/TelegramUI/Sources/SharedAccountContext.swift").read_text()
for actual in ("forkMessageBookmarksController(context: context, initialReading: .later, recentOnly: true)",
               "bananaFocusQueueController(context: context, initialFilter: .drafts)",
               "bananaFocusQueueController(context: context, initialFilter: .important)"):
    assert actual in routes
print("Actual source integration uses loaded root data, visible account-scoped protection, real native destinations; iOS runtime requires Simulator QA.")

focus_ui=(ROOT/"submodules/SettingsUI/Sources/BananaFocusQueueController.swift").read_text()
bookmarks_ui=(ROOT/"submodules/SettingsUI/Sources/ForkMessageBookmarksController.swift").read_text()
assert "bananaFocusRestrictedPeerIds(engine:" in focus_ui and "recentOnly: true" in focus_ui
assert "Array(all.prefix(BananaFocusFilter.maxSourceChats))" in bookmarks_ui
assert "recentOnly ? bananaFocusRestrictedPeerIds(engine:" in bookmarks_ui
assert "checkedIdentities.contains(bookmark.identity)" in bookmarks_ui
print("Shared local cached restriction flags (known/unknown/both), simulated transition of actual production projection, canonical Dynamic Type font and bounded native destination routes passed. Native Postbox updates are not executed by this host test.")

# This used to be the missing production call: without a first authorized
# account's latch the factory returned the legacy screen, leaving the shelf
# unreachable even with correct metadata and privacy policy.
application = (ROOT / "submodules/TelegramUI/Sources/ApplicationContext.swift").read_text()
root_controller = (ROOT / "submodules/TelegramUI/Sources/TelegramRootController.swift").read_text()
shared = (ROOT / "submodules/TelegramUI/Sources/SharedAccountContext.swift").read_text()
latch_call = "context.sharedContextImpl.latchChatListV2(appConfiguration: context.currentAppConfiguration.with { $0 }, accountId: context.account.id)"
assert application.count(latch_call) == 1
assert application.index(latch_call) < application.index("self.rootController = TelegramRootController(context: context)")
assert "self.context.sharedContext.makeChatListController(context: self.context, location: .chatList(groupId: .root)" in root_controller
assert "if self.chatListV2Enabled == true" in shared and "return ChatListV2Screen(context: context" in shared
assert "return ChatListControllerImpl(context: context" in shared
assert "self.immediateExperimentalUISettings.chatListLegacy" in shared
assert "ChatListV2Switch.serverKillswitch(hasServerConfiguration: appConfiguration.data != nil" in shared
assert "ChatListV2SwitchMemory().remembered(accountId: accountId.int64)" in shared
policy = ROOT / "submodules/TelegramUI/Components/ChatList/ChatListV2Model/Sources/ChatListV2Switch.swift"
cases = r"""
import Foundation
let suite = "SignatureChatListRoute." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let memory = ChatListV2SwitchMemory(defaults: defaults)
let account: Int64 = 77
let rawDefault = ChatListV2Switch.serverKillswitch(hasServerConfiguration: false, appConfigurationValue: { _ in nil })
precondition(rawDefault == nil)
precondition(ChatListV2Switch.opensV2(debugOptOut: false, serverKillswitch: rawDefault, rememberedKillswitch: memory.remembered(accountId: account)))
precondition(!ChatListV2Switch.opensV2(debugOptOut: true, serverKillswitch: rawDefault, rememberedKillswitch: nil))
let serverDisabled = ChatListV2Switch.serverKillswitch(hasServerConfiguration: true, appConfigurationValue: { _ in false })
precondition(serverDisabled == true)
precondition(!ChatListV2Switch.opensV2(debugOptOut: false, serverKillswitch: serverDisabled, rememberedKillswitch: false))
memory.remember(true, accountId: account)
memory.remember(false, accountId: 78)
precondition(!ChatListV2Switch.opensV2(debugOptOut: false, serverKillswitch: rawDefault, rememberedKillswitch: memory.remembered(accountId: account)))
precondition(ChatListV2Switch.opensV2(debugOptOut: false, serverKillswitch: false, rememberedKillswitch: true))
let latch = ChatListV2Latch()
precondition(latch.decision == nil)
precondition(latch.decide { true })
var recomputed = false
precondition(latch.decide { recomputed = true; return false })
precondition(!recomputed)
print("Chat list default, opt-out, server/remembered override and process latch passed.")
"""
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(cases)
    out = Path(tmp) / "route"
    subprocess.run(["swiftc", str(policy), str(main), "-o", str(out)], check=True)
    subprocess.run([str(out)], check=True)
