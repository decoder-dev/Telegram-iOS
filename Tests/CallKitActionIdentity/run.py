#!/usr/bin/env python3
"""Execute the exact provider/manager dispatch and deferred answer code with synthetic Swift peers.
No CallKit service, permission prompts, network, accounts or real calls. This is not a native test."""
import os, sys
from pathlib import Path
import subprocess, tempfile
here=Path(__file__).resolve().parent
src=(Path(sys.argv[1]) if len(sys.argv)>1 else here.parents[1])/'submodules/TelegramCallsUI/Sources'
def between(file,before,after):
    text=(src/file).read_text(); a=text.index(before);return text[a:text.index(after,a+len(before))]
swift=(here/'fixture.swift.txt').read_text()
for tag,code in {
    'ACTIONS':between('PresentationCallManager.swift','        answerCallImpl = {','        audioSessionActivationChangedImpl = {'),
    'ANSWER':between('PresentationCall.swift','    func answer(fromCallKitAction:','    public func hangUp()'),
    'CANANSWER':between('PresentationCall.swift','    var mayAcknowledgeSystemAnswer:', '    private '),
    'PROVIDER':between('CallKitIntegration.swift','    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction)','    func provider(_ provider: CXProvider, didActivate'),
    'RESET':between('CallKitIntegration.swift','    func providerDidReset(_ provider: CXProvider)','    func provider(_ provider: CXProvider, perform action: CXStartCallAction)'),
}.items(): swift=swift.replace('// @@'+tag,code)
provider=(src/'CallKitIntegration.swift').read_text()
manager=(src/'PresentationCallManager.swift').read_text()
assert 'let fallback = self.transferFallbackAuthorization(uuid: uuid)' in provider
assert '(failed(fallback) |> take(1) |> deliverOnMainQueue).startStandalone' in provider
assert 'self.rejectUnexpectedStartAction(action)' in provider
assert 'self.pendingIncomingReports.cancel(uuid)' in between('CallKitIntegration.swift','    func dropCall(uuid: UUID) {','    func answerCall(uuid: UUID) {')
assert 'let ticket = self.pendingIncomingReports.forward(uuid)' in provider
assert 'completeIncomingReport(uuid: uuid, ticket: ticket, error: error, completion: completion)' in provider
assert 'bypassCallKit: true, authorization: fallback)' in manager
if 'final class CallKitOutgoingAuthorization {' in provider:
    authorization=between('CallKitIntegration.swift','final class CallKitOutgoingAuthorization {','private let sharedProviderDelegate:')
    cancel=between('CallKitIntegration.swift','    private func cancelOutgoingAuthorization(uuid:','    func endCall(uuid:')
    swift=swift.replace('final class Coordinator {',authorization+"""
final class Coordinator {
    var currentStartCallAuthorization:CallKitOutgoingAuthorization?
    var activeOutgoingAuthorizations:[UUID:CallKitOutgoingAuthorization]=[:]
    var forwardedStartTickets=CallKitOutgoingStartTickets()
    var fallbackOutgoingAuthorizations:[UUID:CallKitOutgoingAuthorization]=[:]
    var pendingIncomingReports=CallKitOutgoingStartTickets()
    let callController=StubCallController()
    let provider=CXProvider()
"""+cancel+between('CallKitIntegration.swift','    private func hasProtectedProviderLifetime(uuid:','    /// Ends known retired calls')+
    between('CallKitIntegration.swift','    private func endOrphanedCalls() -> Bool {','    /// Invalidate only the exact')+
    (between('CallKitIntegration.swift','    private func retireSupersededPendingStart()','    private func hasProtectedProviderLifetime(') if '    private func retireSupersededPendingStart()' in provider else '')+
    """
    func installPending(_ uuid: UUID, context: Int, peerId: Int, authorization: CallKitOutgoingAuthorization?) {
"""+between('CallKitIntegration.swift','        let originalObservedCalls = ','        self.currentStartCallTimestamp = CACurrentMediaTime()').split('\n',1)[1]+"""
    }
"""+"""
    func checkOrphanCleanup() -> Bool { return endOrphanedCalls() }
    func transfer(_ id:UUID)->CallKitOutgoingAuthorization? {return transferFallbackAuthorization(uuid:id)}
    func finish(_ id:UUID,_ auth:CallKitOutgoingAuthorization){finishFallbackAuthorization(uuid:id,authorization:auth)}
    func unexpectedStart(_ id:UUID)->CXStartCallAction{let action=CXStartCallAction(id);rejectUnexpectedStartAction(action);return action}
    func completeIncoming(_ id:UUID,_ ticket:UUID,_ error:Error?=nil,_ completion:((NSError?)->Void)?=nil){completeIncomingReport(uuid:id,ticket:ticket,error:error,completion:completion)}
    func revoke(_ id:UUID)->Bool{return cancelOutgoingAuthorization(uuid:id)}
""")
    swift+=r'''
var invalidations=0, owner=true
let token=CallKitOutgoingAuthorization(check:{_ in owner},invalidate:{invalidations+=1})
let first=UUID(),other=UUID()
check(token.permits() && token.bindSystemCallId(first),"bound to original system uuid")
check(!token.bindSystemCallId(other) && !token.permits(systemCallId:other),"cannot rebind")
bridge.activeOutgoingAuthorizations[first]=token
check(end(other).failed && token.permits(systemCallId:first),"unrelated end cannot cancel original")
check(end(first).accepted && !token.permits() && invalidations==1 && bridge.activeOutgoingAuthorizations.isEmpty,"End cancels in-flight authorization exactly once")
token.invalidate();check(invalidations==1,"idempotent revoke")
let p=CallKitOutgoingAuthorization(check:{_ in true},invalidate:{invalidations+=1})
let q=CallKitOutgoingAuthorization(check:{_ in true},invalidate:{invalidations+=1})
bridge.currentStartCallAccount=(first,0);bridge.currentStartCallAuthorization=p;bridge.activeOutgoingAuthorizations[other]=q
bridge.providerDidReset(os);check(!p.permits() && !q.permits() && invalidations==3,"reset clears pending and forwarded")
// System-originated (nil UI token) start lifetime still owns an exact forwarded ticket.
let system=UUID(),another=UUID()
let oldTicket=bridge.forwardedStartTickets.forward(system)
let otherTicket=bridge.forwardedStartTickets.forward(another)
let systemToken=CallKitOutgoingAuthorization(isUIIntent:false,check:{_ in bridge.forwardedStartTickets.matches(system,ticket:oldTicket)},invalidate:{})
check(systemToken.bindSystemCallId(system) && systemToken.permits(),"system lifetime is valid without UI foreground")
bridge.activeOutgoingAuthorizations[system]=systemToken
check(end(system).accepted && !systemToken.permits(),"exact End revokes transferred system lifetime")
check(!bridge.forwardedStartTickets.consume(system,ticket:oldTicket),"late nil-auth completion cannot reinsert")
check(bridge.forwardedStartTickets.matches(another,ticket:otherTicket),"unrelated ticket remains")
let resetTicket=bridge.forwardedStartTickets.forward(system)
bridge.providerDidReset(os)
check(!bridge.forwardedStartTickets.consume(system,ticket:resetTicket),"provider reset invalidates even nil-auth forwarding")
let newer=bridge.forwardedStartTickets.forward(system)
check(!bridge.forwardedStartTickets.consume(system,ticket:resetTicket) && bridge.forwardedStartTickets.consume(system,ticket:newer),"old ticket cannot consume newer exact UUID lifetime")

let known=UUID(), unknown=UUID()
bridge.callController.callObserver.calls=[StubObservedCall(uuid:known),StubObservedCall(uuid:unknown)]
bridge.uuidToPeerIdMapping[known]=1
check(bridge.checkOrphanCleanup() && bridge.provider.ended == [known],"only provider-known orphan can be reported ended")
bridge.callController.callObserver.calls=[StubObservedCall(uuid:unknown)]
check(!bridge.checkOrphanCleanup() && bridge.provider.ended == [known],"unknown system UUID never receives report ended")

// Watchdog transfers the original system UUID *before* detaching its pending transaction.
let fallbackID=UUID(), unrelatedID=UUID()
var fallbackRevokes=0
let originalAuth=CallKitOutgoingAuthorization(check:{_ in true},invalidate:{fallbackRevokes+=1})
bridge.currentStartCallAccount=(fallbackID,1);bridge.currentStartCallAuthorization=originalAuth
bridge.activeCalls.insert(fallbackID);bridge.uuidToPeerIdMapping[fallbackID]=99
let fallback=bridge.transfer(fallbackID)!
check(fallback === originalAuth && fallback.ownsSystemCall(fallbackID) && fallback.permits(),"same token atomically transferred")
check(bridge.currentStartCallAccount==nil && bridge.currentStartCallAuthorization==nil && bridge.fallbackOutgoingAuthorizations[fallbackID] === fallback,"exact fallback owner retained")
check(bridge.transfer(fallbackID)==nil && !bridge.revoke(unrelatedID) && fallback.permits(),"no repeat transfer or unrelated cancellation")
check(bridge.unexpectedStart(fallbackID).failed && fallback.permits(),"duplicate start cannot revoke live fallback")
Queue.mainQueue().flush()
check(!bridge.provider.ended.contains(fallbackID),"duplicate start does not report live fallback ended")
check(end(fallbackID).accepted && !fallback.permits() && fallbackRevokes==1 && bridge.fallbackOutgoingAuthorizations[fallbackID]==nil,"exact system End revokes fallback's pending permissions")
bridge.finish(fallbackID,fallback);check(fallbackRevokes==1,"late terminal callback idempotent")

// Nil authorization still transfers a provider-owned non-UI, exact lifetime.
let nilID=UUID()
bridge.currentStartCallAccount=(nilID,2);bridge.currentStartCallAuthorization=nil
let nilFallback=bridge.transfer(nilID)!
check(!nilFallback.isUIIntent && nilFallback.permits(systemCallId:nilID),"nil-auth background fallback gets exact token")
check(!nilFallback.permits(systemCallId:unrelatedID),"different system UUID cannot use nil-auth fallback")
bridge.providerDidReset(os)
check(!nilFallback.permits() && bridge.fallbackOutgoingAuthorizations.isEmpty,"reset revokes pending nil-auth fallback")
let timeoutID=UUID()
bridge.currentStartCallAccount=(timeoutID,1);let timed=bridge.transfer(timeoutID)!
bridge.finish(timeoutID,timed)
check(!timed.permits() && bridge.fallbackOutgoingAuthorizations[timeoutID]==nil,"completion/expiry retires exact fallback")
bridge.currentStartCallAccount=(timeoutID,1);let newerFallback=bridge.transfer(timeoutID)!
bridge.finish(timeoutID,timed)
check(newerFallback.permits() && bridge.fallbackOutgoingAuthorizations[timeoutID] === newerFallback,"late completion cannot revoke newer lifetime")
check(bridge.revoke(timeoutID) && !newerFallback.permits(),"drop/end cancellation helper revokes exact fallback")

// An already-forwarded or active CX start may be duplicated. Fail that action only.
let inFlight=UUID(), running=UUID()
let pendingTicket=bridge.forwardedStartTickets.forward(inFlight)
bridge.uuidToPeerIdMapping[inFlight]=17
bridge.activeCalls.insert(running);bridge.uuidToPeerIdMapping[running]=19
check(bridge.unexpectedStart(inFlight).failed && bridge.forwardedStartTickets.matches(inFlight,ticket:pendingTicket) && bridge.uuidToPeerIdMapping[inFlight]==17,"duplicate forwarded preserves ticket/mapping")
check(bridge.unexpectedStart(running).failed && bridge.activeCalls.contains(running) && bridge.uuidToPeerIdMapping[running]==19,"duplicate active preserves call/mapping")
Queue.mainQueue().flush()
check(!bridge.provider.ended.contains(inFlight) && !bridge.provider.ended.contains(running),"no delayed duplicate teardown")
let stale=UUID()
check(bridge.unexpectedStart(stale).failed,"unknown delegate start fails")
bridge.activeCalls.insert(stale)
Queue.mainQueue().flush()
check(!bridge.provider.ended.contains(stale),"delayed orphan cleanup rechecks exact promoted UUID")
let stale2=UUID()
check(bridge.unexpectedStart(stale2).failed,"retired delegate action fails")
Queue.mainQueue().flush()
check(bridge.provider.ended.contains(stale2),"delegate-known retired UUID can be cleaned up")

// The system can accept a transaction and insert it into activeCalls *before* perform.
let provisional = UUID(), superseding = UUID(), independentActive = UUID()
let provisionalAuth = CallKitOutgoingAuthorization(check:{ _ in true },invalidate:{})
let supersedingAuth = CallKitOutgoingAuthorization(check:{ _ in true },invalidate:{})
bridge.installPending(provisional, context:3, peerId:1, authorization:provisionalAuth)
bridge.activeCalls.insert(provisional);bridge.uuidToPeerIdMapping[provisional]=1
bridge.activeCalls.insert(independentActive);bridge.uuidToPeerIdMapping[independentActive]=8
bridge.installPending(superseding, context:3, peerId:2, authorization:supersedingAuth)
check(!bridge.activeCalls.contains(provisional) && bridge.uuidToPeerIdMapping[provisional]==nil && !provisionalAuth.permits(),"supersession retires accepted-but-not-forwarded UUID")
check(bridge.provider.ended.contains(provisional) && !bridge.provider.ended.contains(superseding),"retire exact previous provider transaction even if no late action arrives")
check(bridge.currentStartCallAccount?.0==superseding && bridge.currentStartCallAuthorization === supersedingAuth && supersedingAuth.permits(),"superseding UUID/authorization survives cleanup")
check(bridge.unexpectedStart(provisional).failed && bridge.activeCalls.contains(independentActive) && bridge.uuidToPeerIdMapping[independentActive]==8,"late obsolete perform does not disturb live call")
Queue.mainQueue().flush()
check(!bridge.provider.ended.contains(independentActive) && !bridge.provider.ended.contains(superseding),"delayed cleanup remains UUID-scoped")

// Incoming report already visible to CXCallObserver is not an orphan; verify the actual
// completion helper ignores exact End/reset and cannot consume a newer ticket.
let incoming=UUID(), oldIncoming=UUID(), revokedIncoming=UUID()
var completions=0
let incomingTicket=bridge.pendingIncomingReports.forward(incoming)
bridge.alreadyReportedIncomingCalls.insert(incoming)
bridge.callController.callObserver.calls=[StubObservedCall(uuid:incoming)]
check(!bridge.checkOrphanCleanup(),"incoming before completion is a protected provider lifetime")
check(end(incoming).accepted && !bridge.pendingIncomingReports.contains(incoming),"exact End retires pending inbound report")
bridge.completeIncoming(incoming,incomingTicket,nil,{_ in completions+=1})
check(!bridge.activeCalls.contains(incoming) && completions==0,"post-End completion cannot resurrect incoming")
let oldIncomingTicket=bridge.pendingIncomingReports.forward(oldIncoming)
bridge.providerDidReset(os)
bridge.completeIncoming(oldIncoming,oldIncomingTicket,nil,{_ in completions+=1})
check(!bridge.activeCalls.contains(oldIncoming) && completions==0,"post-reset completion cannot resurrect incoming")
let nextIncomingTicket=bridge.pendingIncomingReports.forward(oldIncoming)
bridge.completeIncoming(oldIncoming,oldIncomingTicket,nil,{_ in completions+=1})
check(bridge.pendingIncomingReports.matches(oldIncoming,ticket:nextIncomingTicket),"old callback cannot consume new incoming lifetime")
bridge.completeIncoming(oldIncoming,nextIncomingTicket,nil,{_ in completions+=1})
check(bridge.activeCalls.contains(oldIncoming) && completions==1,"actual current incoming completes from background-independent ticket")
bridge.completeIncoming(oldIncoming,nextIncomingTicket,nil,{_ in completions+=1})
check(completions==1,"duplicate incoming completion no-op")
let revokedTicket=bridge.pendingIncomingReports.forward(revokedIncoming)
bridge.pendingIncomingReports.cancel(revokedIncoming)
bridge.completeIncoming(revokedIncoming,revokedTicket,nil,{_ in completions+=1})
check(!bridge.activeCalls.contains(revokedIncoming) && completions==1,"exact Drop cancellation suppresses stale receipt")
let failedIncoming=UUID(), failedTicket=bridge.pendingIncomingReports.forward(failedIncoming)
bridge.completeIncoming(failedIncoming,failedTicket,NSError(domain:"Fixture",code:1),{error in if error != nil {completions+=1}})
check(!bridge.activeCalls.contains(failedIncoming) && completions==2,"current provider error still delivered without active promotion")
print("PASS: \(checks) combined V11 source-extracted checks (including supersession and incoming/fallback tickets)")

'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp);(p/'main.swift').write_text(swift)
 subprocess.run([os.environ.get('SWIFTC','swiftc'),'-swift-version','5',str(p/'main.swift'),'-o',str(p/'run')],check=True)
 subprocess.run([str(p/'run')],check=True)
