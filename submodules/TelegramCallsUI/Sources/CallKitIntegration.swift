import Foundation
import UIKit
import CallKit
import Intents
import AVFoundation
import TelegramCore
import SwiftSignalKit
import AppBundle
import AccountContext
import TelegramAudio
import TelegramVoip
import TelegramUIPreferences

/// UI-originated starts carry their exact foreground/owner/route lease through
/// the system transaction. A valid background system action without this token
/// keeps the existing non-UI admission path. Main queue only; never log its UUID.
final class CallKitOutgoingAuthorization {
    private let check: (UUID?) -> Bool
    private let invalidateImpl: () -> Void
    private var invalidated = false
    private var systemCallId: UUID?
    let isUIIntent: Bool
    let historyAdmission: (() -> Bool)?
    let claimHistoryEffect: (() -> Bool)?
    let registerHistoryRevocation: ((@escaping () -> Void) -> Void)?
    var boundSystemCallId: UUID? { return self.systemCallId }

    init(isUIIntent: Bool = true, historyAdmission: (() -> Bool)? = nil, claimHistoryEffect: (() -> Bool)? = nil, registerHistoryRevocation: ((@escaping () -> Void) -> Void)? = nil, check: @escaping (UUID?) -> Bool, invalidate: @escaping () -> Void) {
        self.isUIIntent = isUIIntent
        self.historyAdmission = historyAdmission
        self.claimHistoryEffect = claimHistoryEffect
        self.registerHistoryRevocation = registerHistoryRevocation
        self.check = check
        self.invalidateImpl = invalidate
    }

    func bindSystemCallId(_ uuid: UUID) -> Bool {
        guard !self.invalidated, self.systemCallId == nil || self.systemCallId == uuid else { return false }
        self.systemCallId = uuid
        return self.permits(systemCallId: uuid)
    }

    func permits(systemCallId: UUID? = nil) -> Bool {
        guard !self.invalidated, systemCallId == nil || systemCallId == self.systemCallId else { return false }
        return self.check(self.systemCallId)
    }

    func ownsSystemCall(_ uuid: UUID) -> Bool { return self.systemCallId == uuid }

    func invalidate() {
        guard !self.invalidated else { return }
        self.invalidated = true
        self.invalidateImpl()
    }
}

/// Provider-owned lifetime for every forwarded system action, including a
/// standard system-originated start with no UI authorization.
struct CallKitOutgoingStartTickets {
    private var tickets: [UUID: UUID] = [:]

    mutating func forward(_ call: UUID) -> UUID {
        let ticket = UUID()
        self.tickets[call] = ticket
        return ticket
    }

    func contains(_ call: UUID) -> Bool { return self.tickets[call] != nil }

    func matches(_ call: UUID, ticket: UUID) -> Bool { return self.tickets[call] == ticket }

    mutating func consume(_ call: UUID, ticket: UUID) -> Bool {
        guard self.tickets[call] == ticket else { return false }
        self.tickets.removeValue(forKey: call)
        return true
    }

    @discardableResult
    mutating func cancel(_ call: UUID) -> Bool { return self.tickets.removeValue(forKey: call) != nil }

    mutating func reset() { self.tickets.removeAll() }
}

private let sharedProviderDelegate: CallKitProviderDelegate? = {
    return CallKitProviderDelegate()
}()

public final class CallKitIntegration {
    public static var isAvailable: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        if #available(iOSApplicationExtension 10.0, iOS 10.0, *) {
            return Locale.current.regionCode?.lowercased() != "cn"
        } else {
            return false
        }
        #endif
    }
    
    private let audioSessionActivePromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    var audioSessionActive: Signal<Bool, NoError> {
        return self.audioSessionActivePromise.get()
    }
    
    private let hasActiveCallsValue = ValuePromise<Bool>(false, ignoreRepeated: true)
    public var hasActiveCalls: Signal<Bool, NoError> {
        return self.hasActiveCallsValue.get()
    }

    private static let sharedInstance: CallKitIntegration? = CallKitIntegration()
    public static var shared: CallKitIntegration? {
        return self.sharedInstance
    }

    func setup(
        startCall: @escaping (AccountContext, UUID, EnginePeer.Id?, String, Bool, CallKitOutgoingAuthorization?) -> Signal<Bool, NoError>,
        answerCall: @escaping (UUID, @escaping () -> Bool) -> Bool,
        endCall: @escaping (UUID) -> Signal<Bool, NoError>,
        setCallMuted: @escaping (UUID, Bool) -> Bool,
        audioSessionActivationChanged: @escaping (Bool) -> Void
    ) {
        sharedProviderDelegate?.setup(audioSessionActivePromise: self.audioSessionActivePromise, startCall: startCall, answerCall: answerCall, endCall: endCall, setCallMuted: setCallMuted, audioSessionActivationChanged: audioSessionActivationChanged, hasActiveCallsValue: hasActiveCallsValue)
    }
    
    private init?() {
        if !CallKitIntegration.isAvailable {
            return nil
        }
    }
    
    /// `failed` runs on the main queue when the system refuses the start-call transaction; the
    /// call has then not been started at all and the caller has to place it without CallKit.
    func startCall(context: AccountContext, peerId: EnginePeer.Id, phoneNumber: String?, localContactId: String?, isVideo: Bool, displayTitle: String, authorization: CallKitOutgoingAuthorization? = nil, failed: ((CallKitOutgoingAuthorization) -> Signal<Bool, NoError>)? = nil) {
        guard authorization?.permits() ?? true,
              sharedProviderDelegate?.startCall(context: context, peerId: peerId, phoneNumber: phoneNumber, isVideo: isVideo, displayTitle: displayTitle, authorization: authorization, failed: failed) == true else { return }
        // A hidden account's calls must not turn up in Siri suggestions.
        if authorization?.historyAdmission?() != false, HiddenAccountsSession.shared.state.owners[context.account.id.int64] == nil {
            self.donateIntent(accountId: context.account.id.int64, peerId: peerId, displayTitle: displayTitle, localContactId: localContactId)
        }
    }

    /// While any account is hidden, no call goes into the Phone app's Recents: an entry there names the other party and
    /// stays after the account is hidden, and CallKit only has this switch for the whole provider, not per call.
    public func setKeepsCallsOutOfRecents(_ value: Bool) {
        sharedProviderDelegate?.setKeepsCallsOutOfRecents(value)
    }
    
    func answerCall(uuid: UUID) {
        #if DEBUG
        print("CallKitIntegration: Answer call")
        #endif
        sharedProviderDelegate?.answerCall(uuid: uuid)
    }
    
    public func dropCall(uuid: UUID) {
        #if DEBUG
        print("CallKitIntegration: Drop call")
        #endif
        sharedProviderDelegate?.dropCall(uuid: uuid)
    }
    
    public func reportIncomingCall(uuid: UUID, stableId: Int64, handle: String, phoneNumber: String?, isVideo: Bool, displayTitle: String, completion: ((NSError?) -> Void)?) {
        #if DEBUG
        print("CallKitIntegration: Report incoming call")
        #endif
        sharedProviderDelegate?.reportIncomingCall(uuid: uuid, stableId: stableId, handle: handle, phoneNumber: phoneNumber, isVideo: isVideo, displayTitle: displayTitle, completion: completion)
    }
    
    func reportOutgoingCallConnected(uuid: UUID, at date: Date) {
        sharedProviderDelegate?.reportOutgoingCallConnected(uuid: uuid, at: date)
    }
    
    private func donateIntent(accountId: Int64, peerId: EnginePeer.Id, displayTitle: String, localContactId: String?) {
        let handle = INPersonHandle(value: "tg\(peerId.id._internalGetInt64Value())", type: .unknown)
        let contact = INPerson(personHandle: handle, nameComponents: nil, displayName: displayTitle, image: nil, contactIdentifier: localContactId, customIdentifier: "tg\(peerId.id._internalGetInt64Value())")
    
        let intent = INStartCallIntent(callRecordFilter: nil, callRecordToCallBack: nil, audioRoute: .unknown, destinationType: .normal, contacts: [contact], callCapability: .audioCall)
        
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .outgoing
        interaction.groupIdentifier = startCallIntentGroupIdentifier(accountId: accountId)
        interaction.donate { _ in
        }
    }
    
    public func applyVoiceChatOutputMode(outputMode: AudioSessionOutputMode) {
        sharedProviderDelegate?.applyVoiceChatOutputMode(outputMode: outputMode)
    }
    
    public func updateCallIsConference(uuid: UUID, title: String) {
        sharedProviderDelegate?.updateCallIsConference(uuid: uuid, title: title)
    }
}

@available(iOSApplicationExtension 10.0, iOS 10.0, *)
class CallKitProviderDelegate: NSObject, CXProviderDelegate {
    private let provider: CXProvider
    private let callController = CXCallController()
    
    private var currentStartCallAccount: (UUID, AccountContext)?
    private var currentStartCallPeerId: EnginePeer.Id?
    private var currentStartCallTimestamp: Double = 0.0
    private var currentStartCallAuthorization: CallKitOutgoingAuthorization?
    private var activeOutgoingAuthorizations: [UUID: CallKitOutgoingAuthorization] = [:]
    private var forwardedStartTickets = CallKitOutgoingStartTickets()
    // The original system UUID retains cancellation authority throughout an app-only fallback.
    private var fallbackOutgoingAuthorizations: [UUID: CallKitOutgoingAuthorization] = [:]
    // A reported incoming call may already appear in CXCallObserver before its completion.
    private var pendingIncomingReports = CallKitOutgoingStartTickets()
    // One provider-owned grant per concrete incoming call, invalidated on exact End/Drop/Reset.
    private var pendingAnswerGrants: [UUID: UUID] = [:]

    private var alreadyReportedIncomingCalls = Set<UUID>()
    private var uuidToPeerIdMapping: [UUID: EnginePeer.Id] = [:]
    
    private var startCall: ((AccountContext, UUID, EnginePeer.Id?, String, Bool, CallKitOutgoingAuthorization?) -> Signal<Bool, NoError>)?
    private var answerCall: ((UUID, @escaping () -> Bool) -> Bool)?
    private var endCall: ((UUID) -> Signal<Bool, NoError>)?
    private var setCallMuted: ((UUID, Bool) -> Bool)?
    private var audioSessionActivationChanged: ((Bool) -> Void)?
    private var hasActiveCallsValue: ValuePromise<Bool>?
    
    private var isAudioSessionActive: Bool = false
    private var pendingVoiceChatOutputMode: AudioSessionOutputMode?
    
    private let disposableSet = DisposableSet()
    
    fileprivate var audioSessionActivePromise: ValuePromise<Bool>?
    
    private var activeCalls = Set<UUID>() {
        didSet {
            self.hasActiveCallsValue?.set(!self.activeCalls.isEmpty)
        }
    }
    
    override init() {
        self.provider = CXProvider(configuration: CallKitProviderDelegate.providerConfiguration())
        
        super.init()
        
        self.provider.setDelegate(self, queue: nil)
    }
    
    func setup(audioSessionActivePromise: ValuePromise<Bool>, startCall: @escaping (AccountContext, UUID, EnginePeer.Id?, String, Bool, CallKitOutgoingAuthorization?) -> Signal<Bool, NoError>, answerCall: @escaping (UUID, @escaping () -> Bool) -> Bool, endCall: @escaping (UUID) -> Signal<Bool, NoError>, setCallMuted: @escaping (UUID, Bool) -> Bool, audioSessionActivationChanged: @escaping (Bool) -> Void, hasActiveCallsValue: ValuePromise<Bool>) {
        self.audioSessionActivePromise = audioSessionActivePromise
        self.startCall = startCall
        self.answerCall = answerCall
        self.endCall = endCall
        self.setCallMuted = setCallMuted
        self.audioSessionActivationChanged = audioSessionActivationChanged
        self.hasActiveCallsValue = hasActiveCallsValue
    }
    
    private var keepsCallsOutOfRecents = false

    func setKeepsCallsOutOfRecents(_ value: Bool) {
        if self.keepsCallsOutOfRecents == value {
            return
        }
        self.keepsCallsOutOfRecents = value
        Logger.shared.log("CallKitIntegration", "calls in Recents: \(!value)")
        self.provider.configuration = CallKitProviderDelegate.providerConfiguration(includesCallsInRecents: !value)
    }

    private static func providerConfiguration(includesCallsInRecents: Bool = true) -> CXProviderConfiguration {
        let providerConfiguration = CXProviderConfiguration()

        providerConfiguration.includesCallsInRecents = includesCallsInRecents
        providerConfiguration.supportsVideo = true
        providerConfiguration.maximumCallsPerCallGroup = 1
        providerConfiguration.maximumCallGroups = 1
        providerConfiguration.supportedHandleTypes = [.phoneNumber, .generic]
        if let image = UIImage(named: "Call/CallKitLogo", in: getAppBundle(), compatibleWith: nil) {
            providerConfiguration.iconTemplateImageData = image.pngData()
        }
        
        return providerConfiguration
    }
    
    private func requestTransaction(_ transaction: CXTransaction, completion: ((Bool) -> Void)? = nil) {
        self.requestTransactionWithError(transaction, completion: { error in
            completion?(error == nil)
        })
    }
    
    private func requestTransactionWithError(_ transaction: CXTransaction, completion: ((Error?) -> Void)? = nil) {
        Logger.shared.log("CallKitIntegration", "request transaction")
        self.callController.request(transaction) { error in
            if let error = error {
                let nsError = error as NSError
                Logger.shared.log("CallKitIntegration", "request transaction error: \(nsError.domain) \(nsError.code)")
            }
            completion?(error)
        }
    }
    
    /// A successful system transaction can be observed and marked active before its
    /// start action performs. Superseding that exact pending action must retire this
    /// provisional entry; otherwise a later delegate action looks like a live duplicate.
    private func retireSupersededPendingStart() {
        guard let uuid = self.currentStartCallAccount?.0 else { return }
        _ = self.cancelOutgoingAuthorization(uuid: uuid)
        self.uuidToPeerIdMapping.removeValue(forKey: uuid)
        self.activeCalls.remove(uuid)
        self.provider.reportCall(with: uuid, endedAt: nil, reason: .failed)
    }

    private func hasProtectedProviderLifetime(uuid: UUID) -> Bool {
        return self.currentStartCallAccount?.0 == uuid || self.forwardedStartTickets.contains(uuid)
            || self.activeOutgoingAuthorizations[uuid] != nil || self.fallbackOutgoingAuthorizations[uuid] != nil
            || self.pendingIncomingReports.contains(uuid) || self.activeCalls.contains(uuid)
    }

    /// The delegate itself proves ownership of a stale start action, unlike the
    /// system-wide CXCallObserver. Recheck before reporting it ended: a duplicate
    /// must never tear down an admitted or in-flight call using that same UUID.
    private func rejectUnexpectedStartAction(_ action: CXStartCallAction) {
        let uuid = action.callUUID
        action.fail()
        guard !self.hasProtectedProviderLifetime(uuid: uuid) else { return }
        self.uuidToPeerIdMapping.removeValue(forKey: uuid)
        Queue.mainQueue().after(0.5, { [weak self] in
            guard let self, !self.hasProtectedProviderLifetime(uuid: uuid) else { return }
            self.provider.reportCall(with: uuid, endedAt: nil, reason: .failed)
        })
    }

    /// Atomically transfer the exact pending system UUID to an app-only caller.
    /// No unowned gap between the watchdog and the deferred microphone/peer work.
    private func transferFallbackAuthorization(uuid: UUID) -> CallKitOutgoingAuthorization? {
        guard self.currentStartCallAccount?.0 == uuid, self.fallbackOutgoingAuthorizations[uuid] == nil else { return nil }
        let authorization = self.currentStartCallAuthorization ?? CallKitOutgoingAuthorization(isUIIntent: false, check: { _ in true }, invalidate: {})
        guard authorization.bindSystemCallId(uuid) else { return nil }
        self.fallbackOutgoingAuthorizations[uuid] = authorization
        self.currentStartCallAuthorization = nil
        self.currentStartCallAccount = nil
        self.currentStartCallPeerId = nil
        self.currentStartCallTimestamp = 0
        self.uuidToPeerIdMapping.removeValue(forKey: uuid)
        self.activeCalls.remove(uuid)
        return authorization
    }

    private func finishFallbackAuthorization(uuid: UUID, authorization: CallKitOutgoingAuthorization) {
        guard self.fallbackOutgoingAuthorizations[uuid] === authorization else { return }
        self.fallbackOutgoingAuthorizations.removeValue(forKey: uuid)
        authorization.invalidate()
    }

    private func completeIncomingReport(uuid: UUID, ticket: UUID, error: Error?, completion: ((NSError?) -> Void)?) {
        // All report callers already finish PushKit independently. A stale callback
        // must not restore provider state, or trigger a caller to drop a newer
        // lifetime with the same deterministic incoming UUID.
        guard self.pendingIncomingReports.consume(uuid, ticket: ticket) else { return }
        if error == nil { self.activeCalls.insert(uuid) }
        completion?(error as NSError?)
    }

    /// Ends known retired calls the system still lists for this provider.
    /// They are left behind when iOS relaunches the app in the middle of placing a call: the new
    /// process fails the start action, yet CallKit kept the call, and with `maximumCallGroups = 1`
    /// every later call was refused (CXErrorCodeRequestTransactionError 6) until the next reboot
    /// of the call service. Returns true if anything was cleared.
    @discardableResult
    private func endOrphanedCalls() -> Bool {
        var cleared = false
        for call in self.callController.callObserver.calls where !call.hasEnded && !call.hasConnected && !self.hasProtectedProviderLifetime(uuid: call.uuid) {
            // CXCallObserver is system-wide. Absence from our current active set
            // is not proof of ownership: never report a Phone/other-app UUID ended.
            guard self.uuidToPeerIdMapping[call.uuid] != nil || self.alreadyReportedIncomingCalls.contains(call.uuid) else { continue }
            Logger.shared.log("CallKitIntegration", "ending known retired provider call")
            self.provider.reportCall(with: call.uuid, endedAt: nil, reason: .failed)
            cleared = true
        }
        return cleared
    }
    
    /// Invalidate only the exact pending or forwarded outgoing system action.
    @discardableResult
    private func cancelOutgoingAuthorization(uuid: UUID) -> Bool {
        var cancelled = false
        if self.currentStartCallAccount?.0 == uuid {
            self.currentStartCallAuthorization?.invalidate()
            self.currentStartCallAuthorization = nil
            self.currentStartCallAccount = nil
            self.currentStartCallPeerId = nil
            self.currentStartCallTimestamp = 0
            cancelled = true
        }
        cancelled = self.forwardedStartTickets.cancel(uuid) || cancelled
        if let authorization = self.activeOutgoingAuthorizations.removeValue(forKey: uuid) {
            authorization.invalidate()
            cancelled = true
        }
        if let authorization = self.fallbackOutgoingAuthorizations.removeValue(forKey: uuid) {
            authorization.invalidate()
            cancelled = true
        }
        return cancelled
    }

    func endCall(uuid: UUID) {
        self.pendingIncomingReports.cancel(uuid)
        self.pendingAnswerGrants.removeValue(forKey: uuid)
        self.cancelOutgoingAuthorization(uuid: uuid)
        Logger.shared.log("CallKitIntegration", "end call")

        let endCallAction = CXEndCallAction(call: uuid)
        let transaction = CXTransaction(action: endCallAction)
        self.requestTransaction(transaction)

        self.activeCalls.remove(uuid)
        self.uuidToPeerIdMapping.removeValue(forKey: uuid)
        self.alreadyReportedIncomingCalls.remove(uuid)
    }

    func dropCall(uuid: UUID) {
        self.pendingIncomingReports.cancel(uuid)
        self.pendingAnswerGrants.removeValue(forKey: uuid)
        self.cancelOutgoingAuthorization(uuid: uuid)
        self.alreadyReportedIncomingCalls.insert(uuid)

        Logger.shared.log("CallKitIntegration", "report call ended")

        self.provider.reportCall(with: uuid, endedAt: nil, reason: CXCallEndedReason.remoteEnded)

        self.activeCalls.remove(uuid)
        self.uuidToPeerIdMapping.removeValue(forKey: uuid)
    }
    
    func answerCall(uuid: UUID) {
        Logger.shared.log("CallKitIntegration", "answer call")
        
        let answerCallAction = CXAnswerCallAction(call: uuid)
        let transaction = CXTransaction(action: answerCallAction)
        self.requestTransaction(transaction)
    }
    
    func startCall(context: AccountContext, peerId: EnginePeer.Id, phoneNumber: String?, isVideo: Bool, displayTitle: String, authorization: CallKitOutgoingAuthorization?, failed: ((CallKitOutgoingAuthorization) -> Signal<Bool, NoError>)?) -> Bool {
        // A start is in flight for this very peer and its watchdog has not fired yet. The 19:19 device log
        // shows CallKit answering a start 10 s late: the user tapped Call again after 1.4 s, the second
        // tap replaced the first start's bookkeeping, the first start's watchdog then found nobody to
        // hand the call to, and the call waited for the second tap's own timeout. One start at a time:
        // the pending one either performs or falls back on its own.
        if let current = self.currentStartCallAccount, current.1 === context,
           self.currentStartCallPeerId == peerId, CACurrentMediaTime() - self.currentStartCallTimestamp < 6.0,
           self.currentStartCallAuthorization?.permits() ?? true {
            Logger.shared.log("CallKitIntegration", "ignoring a repeated start call, one is already pending")
            return false
        }
        guard authorization?.permits() ?? true else { return false }
        let uuid = UUID()
        guard authorization?.bindSystemCallId(uuid) ?? true else { return false }
        let originalObservedCalls = Set(self.callController.callObserver.calls.filter { !$0.hasEnded }.map { $0.uuid })
        self.retireSupersededPendingStart()
        self.currentStartCallAuthorization = authorization
        self.currentStartCallAccount = (uuid, context)
        self.currentStartCallPeerId = peerId
        self.currentStartCallTimestamp = CACurrentMediaTime()
        let handle: CXHandle
        if let phoneNumber = phoneNumber {
            handle = CXHandle(type: .phoneNumber, value: phoneNumber)
        } else {
            handle = CXHandle(type: .generic, value: "\(peerId.id._internalGetInt64Value())")
        }
        
        self.uuidToPeerIdMapping[uuid] = peerId
        
        let startCallAction = CXStartCallAction(call: uuid, handle: handle)
        startCallAction.contactIdentifier = displayTitle

        startCallAction.isVideo = isVideo
        let transaction = CXTransaction(action: startCallAction)
        
        Logger.shared.log("CallKitIntegration", "initiate call")
        
        // Hands the call to the non-CallKit path at most once, whichever of the transaction error
        // or the watchdog below comes first. After that `perform CXStartCallAction` for this uuid
        // finds no pending start and fails the action, so CallKit drops its half of the call.
        var didFallBack = false
        let rejectRevokedStart: () -> Void = { [weak self] in
            guard let self, self.currentStartCallAccount?.0 == uuid else { return }
            didFallBack = true
            self.currentStartCallAuthorization?.invalidate()
            self.currentStartCallAuthorization = nil
            self.currentStartCallAccount = nil
            self.currentStartCallPeerId = nil
            self.uuidToPeerIdMapping.removeValue(forKey: uuid)
            self.activeCalls.remove(uuid)
            self.provider.reportCall(with: uuid, endedAt: nil, reason: .failed)
        }
        let fallBack: (String) -> Void = { [weak self] reason in
            guard let self, !didFallBack else {
                return
            }
            guard let current = self.currentStartCallAccount, current.0 == uuid else {
                return
            }
            guard authorization?.permits(systemCallId: uuid) ?? true,
                  let fallback = self.transferFallbackAuthorization(uuid: uuid) else { rejectRevokedStart(); return }
            didFallBack = true
            Logger.shared.log("CallKitIntegration", "start call falls back without CallKit: \(reason)")
            // Keep the original system cancellation identity until the app-only
            // admission completes (or expires). Do not dispose a requested
            // Telegram session prematurely: its stale-receipt path drops its exact ID.
            Queue.mainQueue().after(60.0, { [weak self, weak fallback] in
                guard let self, let fallback else { return }
                self.finishFallbackAuthorization(uuid: uuid, authorization: fallback)
            })
            guard let failed else {
                self.finishFallbackAuthorization(uuid: uuid, authorization: fallback)
                return
            }
            let finish: () -> Void = { [weak self, weak fallback] in
                guard let self, let fallback else { return }
                self.finishFallbackAuthorization(uuid: uuid, authorization: fallback)
            }
            let _ = (failed(fallback) |> take(1) |> deliverOnMainQueue).startStandalone(next: { _ in finish() }, completed: finish)
        }
        
        // `perform CXStartCallAction` normally arrives within tens of milliseconds. Logs show it
        // sometimes not arriving at all while the app is in the foreground: the call screen never
        // appears, the user closes the app, and CallKit relaunches it only to deliver the action
        // to a process that knows nothing about the call. Don't leave the tap hanging that long.
        Queue.mainQueue().after(1.0, {
            fallBack("perform action did not arrive in time")
        })
        
        var didRetry = false
        func handleResult(_ error: Error?) {
            Queue.mainQueue().async { [weak self] in
                guard let self else {
                    return
                }
                if let error = error as NSError? {
                    guard self.currentStartCallAccount?.0 == uuid else { return }
                    guard authorization?.permits(systemCallId: uuid) ?? true else { rejectRevokedStart(); return }
                    // A call left over from an earlier process occupies the only call group; the system
                    // then answers 5 (callUUIDAlreadyExists), 6 (invalidAction) or 7
                    // (maximumCallGroupsReached). Clear such calls and try once more before giving up
                    // on CallKit for this call.
                    if !didRetry, !didFallBack, error.domain == CXErrorCodeRequestTransactionError.errorDomain, [5, 6, 7].contains(error.code),
                       (authorization == nil || originalObservedCalls.isEmpty), self.endOrphanedCalls() {
                        didRetry = true
                        Logger.shared.log("CallKitIntegration", "retrying start after clearing known retired calls")
                        let retryAction = CXStartCallAction(call: uuid, handle: handle)
                        retryAction.contactIdentifier = displayTitle
                        retryAction.isVideo = isVideo
                        // CallKit applies the ended reports asynchronously; an immediate retry was refused again.
                        Queue.mainQueue().after(0.3, { [weak self] in
                            guard let self, !didFallBack, self.currentStartCallAccount?.0 == uuid else { return }
                            guard authorization?.permits(systemCallId: uuid) ?? true else { rejectRevokedStart(); return }
                            self.requestTransactionWithError(CXTransaction(action: retryAction), completion: { error in
                                handleResult(error)
                            })
                        })
                        return
                    }
                    // The system rejected the transaction (CXErrorCodeRequestTransactionError, e.g.
                    // `.invalidAction`), so `perform CXStartCallAction` will never arrive.
                    fallBack("transaction rejected")
                    return
                }
                if didFallBack { return }
                if self.currentStartCallAccount?.0 == uuid {
                    guard authorization?.permits(systemCallId: uuid) ?? true else { rejectRevokedStart(); return }
                } else if !self.forwardedStartTickets.contains(uuid) && !self.activeCalls.contains(uuid) {
                    // A reset/end or a superseding request may have removed bookkeeping.
                    return
                }
                let update = CXCallUpdate()
                update.remoteHandle = handle
                update.localizedCallerName = displayTitle
                update.supportsHolding = false
                update.supportsGrouping = false
                update.supportsUngrouping = false
                update.supportsDTMF = false
                update.hasVideo = isVideo
                
                self.provider.reportCall(with: uuid, updated: update)
                
                self.activeCalls.insert(uuid)
            }
        }
        guard authorization?.permits(systemCallId: uuid) ?? true else { rejectRevokedStart(); return false }
        self.requestTransactionWithError(transaction, completion: { error in
            handleResult(error)
        })
        return true
    }
    
    func reportIncomingCall(uuid: UUID, stableId: Int64, handle: String, phoneNumber: String?, isVideo: Bool, displayTitle: String, completion: ((NSError?) -> Void)?) {
        if self.alreadyReportedIncomingCalls.contains(uuid) {
            completion?(nil)
            return
        }
        self.alreadyReportedIncomingCalls.insert(uuid)
        let ticket = self.pendingIncomingReports.forward(uuid)

        let update = CXCallUpdate()
        let nativeHandle: CXHandle
        if let phoneNumber = phoneNumber {
            nativeHandle = CXHandle(type: .phoneNumber, value: phoneNumber)
        } else {
            nativeHandle = CXHandle(type: .generic, value: handle)
        }
        update.remoteHandle = nativeHandle
        update.localizedCallerName = displayTitle
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        update.hasVideo = isVideo
        
        Logger.shared.log("CallKitIntegration", "report incoming call")
        
        OngoingCallContext.setupAudioSession()
        
        self.provider.reportNewIncomingCall(with: uuid, update: update, completion: { [weak self] error in
            Queue.mainQueue().async {
                self?.completeIncomingReport(uuid: uuid, ticket: ticket, error: error, completion: completion)
            }
        })
    }
    
    func reportOutgoingCallConnecting(uuid: UUID, at date: Date) {
        Logger.shared.log("CallKitIntegration", "report outgoing call connecting")
        
        self.provider.reportOutgoingCall(with: uuid, startedConnectingAt: date)
    }
    
    func reportOutgoingCallConnected(uuid: UUID, at date: Date) {
        Logger.shared.log("CallKitIntegration", "report call connected")
        
        self.provider.reportOutgoingCall(with: uuid, connectedAt: date)
    }
    
    func updateCallIsConference(uuid: UUID, title: String) {
        let update = CXCallUpdate()
        let handle = CXHandle(type: .generic, value: "\(uuid)")
        update.remoteHandle = handle
        update.localizedCallerName = title
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        
        self.provider.reportCall(with: uuid, updated: update)
    }
    
    func providerDidReset(_ provider: CXProvider) {
        Logger.shared.log("CallKitIntegration", "providerDidReset")

        self.currentStartCallAuthorization?.invalidate()
        self.currentStartCallAuthorization = nil
        self.currentStartCallAccount = nil
        self.currentStartCallPeerId = nil
        self.currentStartCallTimestamp = 0
        for authorization in self.activeOutgoingAuthorizations.values {
            authorization.invalidate()
        }
        self.activeOutgoingAuthorizations.removeAll()
        self.forwardedStartTickets.reset()
        for authorization in self.fallbackOutgoingAuthorizations.values { authorization.invalidate() }
        self.fallbackOutgoingAuthorizations.removeAll()
        self.pendingIncomingReports.reset()
        self.pendingAnswerGrants.removeAll()
        self.activeCalls.removeAll()
        self.uuidToPeerIdMapping.removeAll()
        self.alreadyReportedIncomingCalls.removeAll()
    }
    
    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        Logger.shared.log("CallKitIntegration", "provider perform start call action")
        
        guard let startCall = self.startCall, let (uuid, context) = self.currentStartCallAccount, uuid == action.callUUID else {
            // Stale (a previous process, a superseded tap, or a start already placed without
            // CallKit): fail it so the system doesn't keep a phantom call in its call list.
            Logger.shared.log("CallKitIntegration", "no pending start, failing action")
            self.rejectUnexpectedStartAction(action)
            return
        }
        let authorization = self.currentStartCallAuthorization
        self.currentStartCallAuthorization = nil
        self.currentStartCallAccount = nil
        self.currentStartCallPeerId = nil
        guard authorization?.permits(systemCallId: uuid) ?? true else {
            authorization?.invalidate()
            self.activeCalls.remove(uuid)
            self.uuidToPeerIdMapping.removeValue(forKey: uuid)
            action.fail()
            self.provider.reportCall(with: uuid, endedAt: nil, reason: .failed)
            return
        }
        let ticket = self.forwardedStartTickets.forward(uuid)
        // A genuine system-originated start does not need the UI foreground
        // lease, but it still needs an exact provider lifetime after forwarding.
        let forwardedAuthorization: CallKitOutgoingAuthorization
        if let authorization {
            forwardedAuthorization = authorization
        } else {
            forwardedAuthorization = CallKitOutgoingAuthorization(isUIIntent: false, check: { [weak self] _ in
                return self?.forwardedStartTickets.matches(uuid, ticket: ticket) == true
            }, invalidate: {})
            guard forwardedAuthorization.bindSystemCallId(uuid) else {
                self.forwardedStartTickets.cancel(uuid)
                action.fail()
                return
            }
        }
        self.activeOutgoingAuthorizations[uuid] = forwardedAuthorization
        let disposable = MetaDisposable()
        self.disposableSet.add(disposable)
        
        let peerId = self.uuidToPeerIdMapping[action.callUUID]
        
        disposable.set((startCall(context, action.callUUID, peerId, action.handle.value, action.isVideo, forwardedAuthorization)
        |> deliverOnMainQueue
        |> afterDisposed { [weak self, weak disposable] in
            if let strongSelf = self, let disposable = disposable {
                strongSelf.disposableSet.remove(disposable)
                if strongSelf.forwardedStartTickets.consume(uuid, ticket: ticket),
                   strongSelf.activeOutgoingAuthorizations[uuid] === forwardedAuthorization {
                    strongSelf.activeOutgoingAuthorizations.removeValue(forKey: uuid)
                    forwardedAuthorization.invalidate()
                }
            }
        }).start(next: { [weak self] result in
            guard let self else { return }
            guard self.forwardedStartTickets.consume(uuid, ticket: ticket) else { action.fail(); return }
            guard self.activeOutgoingAuthorizations[uuid] === forwardedAuthorization else { action.fail(); return }
            self.activeOutgoingAuthorizations.removeValue(forKey: uuid)
            if result {
                self.activeCalls.insert(uuid)
                action.fulfill()
            } else {
                forwardedAuthorization.invalidate()
                // Clear only the exact requested system call.
                self.activeCalls.remove(uuid)
                self.uuidToPeerIdMapping.removeValue(forKey: uuid)
                action.fail()
            }
        }))
    }
    
    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        Logger.shared.log("CallKitIntegration", "provider perform answer call action")
        
        guard let answerCall = self.answerCall else {
            action.fail()
            return
        }
        let target = action.callUUID
        let grant = UUID()
        self.pendingAnswerGrants[target] = grant
        let current: () -> Bool = { [weak self] in self?.pendingAnswerGrants[target] == grant }
        guard answerCall(target, current) else {
            if current() { self.pendingAnswerGrants.removeValue(forKey: target) }
            action.fail()
            return
        }
        action.fulfill()
    }
    
    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        Logger.shared.log("CallKitIntegration", "provider perform end call action")

        let target = action.callUUID
        self.pendingAnswerGrants.removeValue(forKey: target)
        let cancelledIncoming = self.pendingIncomingReports.cancel(target)
        let wasPending = self.currentStartCallAccount?.0 == target
        let cancelledOutgoing = self.cancelOutgoingAuthorization(uuid: target)
        if wasPending {
            self.uuidToPeerIdMapping.removeValue(forKey: target)
            self.activeCalls.remove(target)
            action.fulfill(withDateEnded: Date())
            return
        }
        guard let endCall = self.endCall else {
            if cancelledIncoming || cancelledOutgoing {
                self.uuidToPeerIdMapping.removeValue(forKey: target)
                self.activeCalls.remove(target)
                action.fulfill(withDateEnded: Date())
            } else {
                action.fail()
            }
            return
        }
        let disposable = MetaDisposable()
        self.disposableSet.add(disposable)
        disposable.set((endCall(action.callUUID)
        |> deliverOnMainQueue
        |> afterDisposed { [weak self, weak disposable] in
            if let strongSelf = self, let disposable = disposable {
                strongSelf.disposableSet.remove(disposable)
            }
        }).start(next: { [weak self] result in
            if result || cancelledOutgoing || cancelledIncoming {
                self?.uuidToPeerIdMapping.removeValue(forKey: target)
                self?.activeCalls.remove(target)
                action.fulfill(withDateEnded: Date())
            } else {
                action.fail()
            }
        }))
    }
    
    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        Logger.shared.log("CallKitIntegration", "provider perform mute call action")

        guard let setCallMuted = self.setCallMuted, setCallMuted(action.callUUID, action.isMuted) else {
            action.fail()
            return
        }
        action.fulfill()
    }
    
    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        Logger.shared.log("CallKitIntegration", "provider didActivate audio session")
        self.isAudioSessionActive = true
        self.audioSessionActivationChanged?(true)
        self.audioSessionActivePromise?.set(true)
        
        if let outputMode = self.pendingVoiceChatOutputMode {
            self.pendingVoiceChatOutputMode = nil
            sharedManagedAudioSession?.applyVoiceChatOutputModeInCurrentAudioSession(outputMode: outputMode)
        }
    }
    
    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        Logger.shared.log("CallKitIntegration", "provider didDeactivate audio session")
        self.isAudioSessionActive = false
        self.audioSessionActivationChanged?(false)
        self.audioSessionActivePromise?.set(false)
    }
    
    func applyVoiceChatOutputMode(outputMode: AudioSessionOutputMode) {
        if self.isAudioSessionActive {
            sharedManagedAudioSession?.applyVoiceChatOutputModeInCurrentAudioSession(outputMode: outputMode)
        } else {
            self.pendingVoiceChatOutputMode = outputMode
        }
    }
}
