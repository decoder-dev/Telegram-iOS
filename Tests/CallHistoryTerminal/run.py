"""Compile/execute production history leases, manager protocol/intent and RPC admission with actual SwiftSignalKit.
Only owner/session and delayed network effects are synthetic. No iOS SDK or real calls."""
import os, sys, subprocess, tempfile
from pathlib import Path
root = Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parents[2]
kit = Path(os.environ.get("SWIFT_SIGNAL_KIT_ROOT", root/"submodules/SSignalKit/SwiftSignalKit/Source"))
src=root/"submodules/TelegramCallsUI/Sources"
manager=(src/"PresentationCallManager.swift").read_text()
core=(root/"submodules/TelegramCore/Sources/State/CallSessionManager.swift").read_text()
group=(root/"submodules/TelegramCore/Sources/TelegramEngine/Calls/GroupCalls.swift").read_text()
gui=(src/"PresentationGroupCall.swift").read_text()
protocol=(root/"submodules/AccountContext/Sources/PresentationCallManager.swift").read_text()
system=(src/"CallKitIntegration.swift").read_text()
def part(s,a,b):
    i=s.index(a); return s[i:s.index(b,i+len(a))]
def order(s,*parts):
    i=0
    for p in parts: i=s.index(p,i)+len(p)
# The executable terminal helper must actually guard the real request subscriptions.
order(part(core,"private func requestCallSession(", "private func confirmCallSession("),
      "callHistoryAuthorizedEffect(admission: historyAdmission", "network.request(Api.functions.phone.requestCall")
order(part(group,"func _internal_joinGroupCall(", "public enum InviteConferenceCallParticipantError"),
      "callHistoryAuthorizedEffect(admission: historyAdmission", "account.network.request(Api.functions.phone.joinGroupCall")
order(part(group,"func _internal_inviteConferenceCallParticipant(", "public enum RemoveGroupCallBlockchainParticipantsMode"),
      "callHistoryAuthorizedEffect(admission: historyAdmission", "account.network.request(Api.functions.phone.inviteConferenceCallParticipant")
private=part(manager,"    public func requestCall(", "    private func startCall(")
order(private,"let historyLease = CallHistoryAdmissionLease(historyAdmission, revocation: historyRevocation)", "guard historyLease.permits()", "self.callRevision.claim", "CallKitOutgoingAuthorization(historyAdmission: historyLease.terminalPredicate")
assert 'guard authorization.historyAdmission?() != false' in private
assert 'guard authorization.permits() else { return .unavailable }' in private
late=part(manager,"    private func startCall(", "    private func updateCurrentCall(")
order(late,"let terminalHistoryAdmission", "current.mayBeginHistoryDial", "callSessionManager.request", "historyAdmission: terminalHistoryAdmission")
assert 'history()' in late and 'exact = permits()' in late
order(part(manager,"    private func admitGroupTransition(", "    private var proxyServerDisposable"),"guard intent.isCurrent(), self.foregroundGroupCallIntent === intent", "let ended: Signal")
joined=manager.split("    public func joinConferenceCall(",1)[1]
order(joined,"let historyLease = CallHistoryAdmissionLease(historyAdmission, revocation: historyRevocation)", "guard historyLease.permits()", "historyAdmission: historyLease", "historyAdmission: intent.terminalHistoryAdmission", "call.invitePeer(peerId, isVideo: beginWithVideo, historyAdmission: intent.terminalHistoryAdmission)")
order(gui, "let terminalHistoryAdmission: (() -> Bool)? = self.initialHistoryAdmission.map", "engine.calls.joinGroupCall(", "historyAdmission: terminalHistoryAdmission", "self.initialHistoryAdmission = nil")
order(gui,"let invitationContext = PendingConferenceInvitationContext(", "historyAdmission: terminalHistoryAdmission")
assert "inviteConferenceCallParticipant(reference: reference, peerId: peerId, isVideo: isVideo, historyAdmission: historyAdmission)" in gui
assert "if historyAdmission?() != false { onError(mappedError) }" in gui
assert 'authorization.boundSystemCallId' in private
assert 'current.internalId == internalId' in late and 'self.currentCall === current' in late
assert 'authorization?.claimHistoryEffect?() != false' in late
assert 'registerHistoryRevocation' in late
order(gui,"self.initialHistoryEffectAdmission?() != false", "self.didDispatchHistoryJoin = true")
retire=part(gui,"func retireUndispatchedHistoryJoin()", "private func markAsCanBeRemoved()")
assert "self.didDispatchHistoryJoin" in retire and "self.requestDisposable.set(nil)" in retire
assert "leaveGroupCall" not in retire and "stopGroupCall" not in retire
assert "self.currentGroupCallValue == .group(call)" in manager
fixture=Path(__file__).with_name("fixture.swift.txt").read_text()
fixture=fixture.replace("// @@INTENT",part(manager,"struct ForegroundCallIntentState {","private func callKitIntegrationIfEnabled("))
fixture=fixture.replace("// @@PROTOCOL",protocol[protocol.index("public extension PresentationCallManager {"):])
fixture=fixture.replace("// @@AUTH",part(system,"final class CallKitOutgoingAuthorization {","/// Provider-owned lifetime"))
fixture=fixture.replace("// @@EFFECT",part(core,"func callHistoryAuthorizedEffect<","private func requestCallSession("))
swiftfiles=['Atomic','Bag','Disposable','Lock','Queue','Subscriber','Promise','Signal','Signal_Combine','Signal_Meta','Signal_Mapping','Signal_Single','Signal_SideEffects','Signal_Take','Signal_Timing','Timer','ForkInstrumentation']
with tempfile.TemporaryDirectory(prefix="banana-callhistory-host-") as tmp:
    d=Path(tmp); (d/"main.swift").write_text(fixture)
    (d/"Dispatch.swift").write_text((kit/"Signal_Dispatch.swift").read_text().split("public func deliverOn<T, E>(_ threadPool:",1)[0])
    subprocess.run([os.environ.get("SWIFTC","swiftc"),"-swift-version","5","-suppress-warnings","-module-cache-path",str(d/"cache"),"-o",str(d/"test"),*[str(kit/(f+".swift")) for f in swiftfiles],str(d/"Dispatch.swift"),str(d/"main.swift")],check=True)
    subprocess.run([str(d/"test")],check=True)
