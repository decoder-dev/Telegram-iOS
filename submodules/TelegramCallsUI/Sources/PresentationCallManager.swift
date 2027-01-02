import Foundation
import AsyncDisplayKit
import TelegramCore
import SwiftSignalKit
import Display
import DeviceAccess
import TelegramPresentationData
import PresentationDataUtils
import TelegramAudio
import TelegramVoip
import TelegramUIPreferences
import AccountContext
import CallKit
import PhoneNumberFormat
import OverlayStatusController

/// A rejection contains no peer or endpoint information and is presented only in
/// the current foreground account. In particular, do not expose incoming calls on lock screens.
func presentUnavailableCallProxy(_ context: AccountContext) {
    let eligibility = combineLatest(queue: Queue.mainQueue(), context.sharedContext.activeAccountContexts,
        context.sharedContext.applicationBindings.applicationInForeground)
    |> take(1)
    |> timeout(0.5, queue: Queue.mainQueue(), alternate: .complete())
    let _ = eligibility.startStandalone(next: { [weak context] accounts, foreground in
        guard let context, foreground, accounts.primary === context else { return }
        let data = context.sharedContext.currentPresentationData.with { $0 }
        let text = ForkPresentationLanguage.prefersRussianStrings
            ? "Звонок не начат: для выбранных настроек нет поддерживаемого маршрута. Приложение не будет звонить в обход прокси."
            : "Call unavailable: these settings have no supported call route. The app will not bypass your proxy."
        context.sharedContext.presentGlobalController(textAlertController(context: context, title: nil, text: text, actions: [
            TextAlertAction(type: .defaultAction, title: data.strings.Common_OK, action: {})
        ]), nil)
    })
}

/// Main-queue only. Never conflate "first snapshot hasn't arrived" with an actual
/// unreadable snapshot (nil), or with an authoritatively absent entry (defaults).
final class CallProxyPolicyState {
    private(set) var loaded = false
    private(set) var settings: ProxySettings?
    private let ready = ValuePromise<Bool>(false, ignoreRepeated: true)
    var whenLoaded: Signal<Bool, NoError> {
        return self.ready.get() |> filter { $0 } |> take(1)
    }
    func receive(_ settings: ProxySettings?) {
        self.settings = settings
        self.loaded = true
        self.ready.set(true)
    }
}

/// A user-initiated call may wait for a previous call to leave, microphone consent,
/// or a peer lookup. A single transient loss of foreground/ownership revokes the
/// old intent even if the app subsequently returns to the account. Incoming and
/// existing CallKit/media sessions deliberately do not use this UI-only lease.
struct ForegroundCallIntentState {
    let deadline: TimeInterval
    private(set) var observed = false
    private(set) var revoked = false

    init(deadline: TimeInterval) {
        self.deadline = deadline
    }

    mutating func observe(sameOwner: Bool, foreground: Bool) {
        self.observed = true
        if !sameOwner || !foreground { self.revoked = true }
    }

    mutating func cancel() { self.revoked = true }

    func permits(now: TimeInterval, sameManager: Bool) -> Bool {
        return self.observed && !self.revoked && sameManager && now < self.deadline
    }
}

/// A change to *either* the live call identity or an accepted pending request
/// invalidates confirmations previously shown for this manager, including ABA.
struct CallReplacementRevision {
    private(set) var value: UInt64 = 0

    mutating func changed() { self.value &+= 1 }

    mutating func claim(expected: UInt64, sameOwner: Bool, sameRoute: Bool,
                        mayEndCurrent: Bool, hasCurrent: Bool) -> Bool {
        guard sameOwner, sameRoute, self.value == expected, mayEndCurrent || !hasCurrent else { return false }
        self.changed()
        return true
    }
}

/// System call identity is not represented by the managed-call revision. An
/// explicit confirmation for one external CallKit call cannot authorize a newer
/// external call. The app's own newly allocated CallKit UUID is the sole exclusion.
struct ExternalCallConsentIdentity {
    let original: Set<UUID>?

    init(hasManagedCall: Bool, activeSystemCalls: Set<UUID>) {
        self.original = hasManagedCall ? nil : activeSystemCalls
    }

    func matches(activeSystemCalls: Set<UUID>, ownSystemCall: UUID? = nil) -> Bool {
        guard let original else { return true }
        var unrelated = activeSystemCalls
        if let ownSystemCall { unrelated.remove(ownSystemCall) }
        return unrelated == original
    }
}

/// A scoped history predicate is main-confined and once denied cannot authorize
/// this same intent again. Ordinary requests have no such scope or queue cost.
final class CallHistoryAdmissionLease {
    private let predicate: (() -> Bool)?
    private var revoked = false
    private var firstEffectDispatched = false
    private var pendingRevocations: [() -> Void] = []
    private let observation = MetaDisposable()

    init(_ predicate: (() -> Bool)?, revocation: Signal<Void, NoError>? = nil) {
        self.predicate = predicate
        if predicate != nil, let revocation {
            self.observation.set((revocation |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
                self?.revoke()
            }))
        }
    }

    deinit { self.observation.dispose() }
    var isScoped: Bool { self.predicate != nil }

    private func revoke() {
        guard Thread.isMainThread, !self.revoked else { return }
        self.revoked = true
        let actions = self.pendingRevocations
        self.pendingRevocations.removeAll()
        self.observation.dispose()
        if !self.firstEffectDispatched { actions.forEach { $0() } }
    }

    func permits() -> Bool {
        guard let predicate = self.predicate else { return true }
        // The receipt includes main-confined UI/account render state.
        guard Thread.isMainThread, !self.revoked else { return false }
        if !predicate() { self.revoke(); return false }
        return true
    }

    func beforeFirstEffect(_ action: @escaping () -> Void) {
        guard self.isScoped, Thread.isMainThread, !self.firstEffectDispatched else { return }
        guard self.permits() else { action(); return }
        self.pendingRevocations.append(action)
    }

    func claimFirstEffect() -> Bool {
        guard self.permits() else { return false }
        if self.isScoped && !self.firstEffectDispatched {
            self.firstEffectDispatched = true
            self.pendingRevocations.removeAll()
            self.observation.dispose()
        }
        return true
    }

    var terminalPredicate: (() -> Bool)? {
        guard self.isScoped else { return nil }
        return { self.permits() }
    }

    var terminalClaim: (() -> Bool)? {
        guard self.isScoped else { return nil }
        return { self.claimFirstEffect() }
    }

    var registerRevocation: ((@escaping () -> Void) -> Void)? {
        guard self.isScoped else { return nil }
        return { self.beforeFirstEffect($0) }
    }
}

private final class ForegroundGroupCallIntent {
    private weak var context: AccountContext?
    private weak var manager: PresentationCallManager?
    private var state: ForegroundCallIntentState
    private let historyAdmission: CallHistoryAdmissionLease
    private let observation = MetaDisposable()
    let endingPrevious = MetaDisposable()

    init(context: AccountContext, manager: PresentationCallManager, maximumAge: Double = 60.0, historyAdmission: CallHistoryAdmissionLease = CallHistoryAdmissionLease(nil)) {
        self.historyAdmission = historyAdmission
        self.context = context
        self.manager = manager
        self.state = ForegroundCallIntentState(deadline: ProcessInfo.processInfo.systemUptime + maximumAge)
        self.observation.set(combineLatest(queue: .mainQueue(), context.sharedContext.activeAccountContexts,
            context.sharedContext.applicationBindings.applicationInForeground).start(next: { [weak self, weak context] accounts, foreground in
            guard let self, let context else { return }
            self.state.observe(sameOwner: accounts.primary === context, foreground: foreground)
        }))
        Queue.mainQueue().after(maximumAge, { [weak self] in self?.cancel() })
    }

    deinit { self.observation.dispose(); self.endingPrevious.dispose() }

    func cancel() {
        self.state.cancel()
        self.observation.dispose()
        self.endingPrevious.dispose()
    }

    var terminalHistoryAdmission: (() -> Bool)? {
        guard self.historyAdmission.isScoped else { return nil }
        return { [weak self] in self?.isCurrent() == true }
    }

    var terminalHistoryClaim: (() -> Bool)? {
        guard self.historyAdmission.isScoped else { return nil }
        return { [weak self] in
            guard let self, self.isCurrent() else { return false }
            return self.historyAdmission.claimFirstEffect()
        }
    }

    func onPendingHistoryRevocation(_ action: @escaping () -> Void) {
        self.historyAdmission.beforeFirstEffect(action)
    }

    func isCurrent() -> Bool {
        guard self.historyAdmission.permits(), let context = self.context, let manager = self.manager, let current = context.sharedContext.callManager else { return false }
        return self.state.permits(now: ProcessInfo.processInfo.systemUptime, sameManager: current === manager)
    }

    /// Fresh authoritative owners, not merely a previously cached foreground bit.
    func confirmed() -> Signal<Bool, NoError> {
        guard self.historyAdmission.permits(), let context = self.context else { return .single(false) }
        return combineLatest(queue: .mainQueue(), context.sharedContext.activeAccountContexts,
            context.sharedContext.applicationBindings.applicationInForeground)
        |> take(1)
        |> map { [weak self, weak context] accounts, foreground -> Bool in
            guard let self, let context else { return false }
            self.state.observe(sameOwner: accounts.primary === context, foreground: foreground)
            return self.isCurrent()
        }
        |> timeout(0.5, queue: .mainQueue(), alternate: .single(false))
    }
}

private func callKitIntegrationIfEnabled(_ integration: CallKitIntegration?, settings: VoiceCallSettings?) -> CallKitIntegration?  {
    let enabled = settings?.enableSystemIntegration ?? true
    return enabled ? integration : nil
}

private func shouldEnableStunMarking(appConfiguration: AppConfiguration) -> Bool {
    guard let data = appConfiguration.data else {
        return true
    }
    guard let enableStunMarking = data["voip_enable_stun_marking"] as? Bool else {
        return true
    }
    return enableStunMarking
}

private enum CurrentCall {
    case none
    case incomingRinging(CallSessionRingingState)
    case ongoing(CallSession, OngoingCallContext)
    
    var internalId: CallSessionInternalId? {
        switch self {
            case .none:
                return nil
            case let .incomingRinging(ringingState):
                return ringingState.id
            case let .ongoing(session, _):
                return session.id
        }
    }
}

public final class PresentationCallManagerImpl: PresentationCallManager {
    private let getDeviceAccessData: () -> (presentationData: PresentationData, present: (ViewController, Any?) -> Void, openSettings: () -> Void)
    private let isMediaPlaying: () -> Bool
    private let resumeMediaPlayback: () -> Void

    private let accountManager: AccountManager<TelegramAccountManagerTypes>
    private let audioSession: ManagedAudioSession
    private let callKitIntegration: CallKitIntegration?
    
    private var currentCallValue: PresentationCallImpl?
    private var currentCall: PresentationCallImpl? {
        return self.currentCallValue
    }
    private var currentCallDisposable = MetaDisposable()
    private let removeCurrentCallDisposable = MetaDisposable()
    private let removeCurrentGroupCallDisposable = MetaDisposable()
    private var callToConferenceDisposable: Disposable?
    private var isConferenceReadyDisposable: Disposable?
    private var currentUpgradedToConferenceCallId: CallSessionInternalId?
    
    private var currentGroupCallValue: VideoChatCall?
    private var currentGroupCall: VideoChatCall? {
        return self.currentGroupCallValue
    }
    
    private var ringingStatesDisposable: Disposable?
    
    private let hasActivePersonalCallsPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let hasActiveGroupCallsPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    public var hasActiveCalls: Signal<Bool, NoError> {
        return combineLatest(queue: .mainQueue(),
            self.hasActivePersonalCallsPromise.get(),
            self.hasActiveGroupCallsPromise.get()
        )
        |> map { value1, value2 -> Bool in
            return value1 || value2
        }
        |> distinctUntilChanged
    }
    
    public var hasActiveCall: Bool {
        return self.currentCall != nil || self.currentGroupCall != nil
    }
    
    public var hasActiveGroupCall: Bool {
        return self.currentGroupCall != nil
    }
    
    private let currentCallPromise = Promise<PresentationCall?>(nil)
    public var currentCallSignal: Signal<PresentationCall?, NoError> {
        return self.currentCallPromise.get()
    }
    
    private let currentGroupCallPromise = Promise<VideoChatCall?>(nil)
    public var currentGroupCallSignal: Signal<VideoChatCall?, NoError> {
        return self.currentGroupCallPromise.get()
    }
    
    private let startCallDisposable = MetaDisposable()
    // A joined group call's kind, asked for when the cached call lacks it (`GroupCallMediaPath.resolvedStreamKind`).
    // Kept apart from `startCallDisposable`: a known kind answers synchronously, inside the join that it then holds.
    private let groupCallKindLookup = GroupCallKindLookup()
    
    private let callProxyPolicy = CallProxyPolicyState()
    private let pendingProxyAdmission = MetaDisposable()
    private var foregroundGroupCallIntent: ForegroundGroupCallIntent?

    private var callRevision = CallReplacementRevision()
    private var pendingPrivateRequest: (context: AccountContext, peerId: EnginePeer.Id, isVideo: Bool, historyScoped: Bool, authorization: CallKitOutgoingAuthorization, startedAt: TimeInterval)?

    private func activeSystemCallIds() -> Set<UUID> {
        return Set(CXCallObserver().calls.filter { !$0.hasEnded }.map { $0.uuid })
    }

    public func replacementConsent(context: AccountContext, historyAdmission: (() -> Bool)?) -> () -> Bool {
        let revision = self.callRevision.value
        let externalIdentity = ExternalCallConsentIdentity(hasManagedCall: self.currentManagedCallKind != nil, activeSystemCalls: self.activeSystemCallIds())
        // An unobserved cold policy is distinct from a loaded, rejected route.
        let capturedRoute = self.callProxyPolicyHasLoaded ? self.resolvedCallProxyRoute() : nil
        let lease = ForegroundGroupCallIntent(context: context, manager: self, historyAdmission: CallHistoryAdmissionLease(historyAdmission))
        return { [weak self] in
            guard let self, lease.isCurrent(), self.callRevision.value == revision,
                  externalIdentity.matches(activeSystemCalls: self.activeSystemCallIds()) else { return false }
            let currentRoute = self.resolvedCallProxyRoute()
            guard case .allowed = currentRoute else { return false }
            return capturedRoute.map { $0 == currentRoute } ?? self.callProxyPolicyHasLoaded
        }
    }

    public func claimConferenceCreation(context: AccountContext, stillConsented: () -> Bool, historyAdmission: (() -> Bool)?) -> (() -> Bool)? {
        let historyLease = CallHistoryAdmissionLease(historyAdmission)
        guard historyLease.permits(), stillConsented() else { return nil }
        let route = self.resolvedCallProxyRoute()
        guard case .allowed = route else { return nil }
        let owner = ForegroundGroupCallIntent(context: context, manager: self, historyAdmission: historyLease)
        let externalIdentity = ExternalCallConsentIdentity(hasManagedCall: self.currentManagedCallKind != nil, activeSystemCalls: self.activeSystemCallIds())
        guard owner.isCurrent() else { return nil }
        // This accepted pending request supersedes old confirmations, not any
        // active call. Actual replacement still requires subsequent join admission.
        self.callRevision.changed()
        self.foregroundGroupCallIntent?.cancel()
        self.pendingPrivateRequest = nil
        let revision = self.callRevision.value
        return { [weak self] in
            guard let self, owner.isCurrent(), self.callRevision.value == revision,
                  self.resolvedCallProxyRoute() == route,
                  externalIdentity.matches(activeSystemCalls: self.activeSystemCallIds()) else { return false }
            return true
        }
    }

    private var currentManagedCallKind: CallAlreadyInProgressType? {
        if let group = self.currentGroupCallValue {
            switch group {
            case let .conferenceSource(call): return .peer(call.peerId)
            case let .group(call): return .peer(call.peerId)
            }
        }
        if let call = self.currentCall { return .peer(call.peerId) }
        return nil
    }

    /// Refused/obsolete callers do not cancel another account's pending intent.
    /// The revision covers both active identities and accepted pending replacements.
    private func admitGroupTransition(_ intent: ForegroundGroupCallIntent, route: CallMediaProxyRoute,
                                     canEndCurrent: Bool, begin: @escaping () -> Void) {
        let revision = self.callRevision.value
        let externalIdentity = ExternalCallConsentIdentity(hasManagedCall: self.currentManagedCallKind != nil, activeSystemCalls: self.activeSystemCallIds())
        let _ = intent.confirmed().startStandalone(next: { [weak self] confirmed in
            guard confirmed, let self, case .allowed = route else { return }
            let owner = intent.isCurrent() && externalIdentity.matches(activeSystemCalls: self.activeSystemCallIds())
            let sameRoute = self.resolvedCallProxyRoute() == route
            let occupied = self.currentManagedCallKind != nil
            guard self.callRevision.claim(expected: revision, sameOwner: owner, sameRoute: sameRoute,
                                          mayEndCurrent: canEndCurrent, hasCurrent: occupied) else { return }
            self.foregroundGroupCallIntent?.cancel()
            self.pendingPrivateRequest = nil
            self.foregroundGroupCallIntent = intent
            let previousGroup = self.currentGroupCallValue
            let previousCall = self.currentCall
            let resume: () -> Void = { [weak self] in
                guard let self, intent.isCurrent(), self.foregroundGroupCallIntent === intent,
                      self.resolvedCallProxyRoute() == route,
                      externalIdentity.matches(activeSystemCalls: self.activeSystemCallIds()),
                      self.currentCall == nil || self.currentCall === previousCall,
                      self.currentGroupCallValue == nil || self.currentGroupCallValue == previousGroup else { return }
                begin()
            }
            // A cancellation callback can synchronously invalidate a history row.
            // Check again at the exact destructive boundary, not just at admission.
            guard intent.isCurrent(), self.foregroundGroupCallIntent === intent else { return }
            let ended: Signal<Bool, NoError>
            if let group = previousGroup {
                switch group {
                case let .conferenceSource(call): ended = call.hangUp()
                case let .group(call): ended = call.leave(terminateIfPossible: false)
                }
            } else if let call = previousCall {
                self.callKitIntegration?.dropCall(uuid: call.internalId)
                ended = call.hangUp()
            } else {
                resume()
                return
            }
            intent.endingPrevious.set((ended |> filter { $0 } |> take(1)
                |> timeout(60.0, queue: .mainQueue(), alternate: .complete())
                |> deliverOnMainQueue).start(next: { _ in resume() }))
        })
    }
    private var proxyServerDisposable: Disposable?
    
    private var callSettings: VoiceCallSettings?
    private var callSettingsDisposable: Disposable?
    
    private var resumeMedia: Bool = false
    
    public static var voipMaxLayer: Int32 {
        return OngoingCallContext.maxLayer
    }
    
    public static func voipVersions(includeExperimental: Bool, includeReference: Bool) -> [(version: String, supportsVideo: Bool)] {
        return OngoingCallContext.versions(includeExperimental: includeExperimental, includeReference: includeReference)
    }
    
    public init(
        accountManager: AccountManager<TelegramAccountManagerTypes>,
        getDeviceAccessData: @escaping () -> (presentationData: PresentationData, present: (ViewController, Any?) -> Void, openSettings: () -> Void),
        isMediaPlaying: @escaping () -> Bool,
        resumeMediaPlayback: @escaping () -> Void,
        audioSession: ManagedAudioSession,
        activeAccounts: Signal<[AccountContext], NoError>
    ) {
        self.getDeviceAccessData = getDeviceAccessData
        self.accountManager = accountManager
        self.audioSession = audioSession
        
        self.isMediaPlaying = isMediaPlaying
        self.resumeMediaPlayback = resumeMediaPlayback
        
        var startCallImpl: ((AccountContext, UUID, EnginePeer.Id?, String, Bool, CallKitOutgoingAuthorization?) -> Signal<Bool, NoError>)?
        var answerCallImpl: ((UUID, @escaping () -> Bool) -> Bool)?
        var endCallImpl: ((UUID) -> Signal<Bool, NoError>)?
        var setCallMutedImpl: ((UUID, Bool) -> Bool)?
        var audioSessionActivationChangedImpl: ((Bool) -> Void)?
        
        self.callKitIntegration = CallKitIntegration.shared
        self.callKitIntegration?.setup(startCall: { context, uuid, maybePeerId, handle, isVideo, authorization in
            if let startCallImpl = startCallImpl {
                return startCallImpl(context, uuid, maybePeerId, handle, isVideo, authorization)
            } else {
                return .single(false)
            }
        }, answerCall: { uuid, stillRequested in
            return answerCallImpl?(uuid, stillRequested) ?? false
        }, endCall: { uuid in
            if let endCallImpl = endCallImpl {
                return endCallImpl(uuid)
            } else {
                return .single(false)
            }
        }, setCallMuted: { uuid, isMuted in
            return setCallMutedImpl?(uuid, isMuted) ?? false
        }, audioSessionActivationChanged: { value in
            audioSessionActivationChangedImpl?(value)
        })
        
        let enableCallKit = accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.voiceCallSettings])
        |> map { sharedData -> Bool in
            let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.voiceCallSettings]?.get(VoiceCallSettings.self) ?? .defaultSettings
            return settings.enableSystemIntegration
        }
        |> distinctUntilChanged
        
        let enabledMicrophoneAccess = Signal<Bool, NoError> { subscriber in
            subscriber.putNext(DeviceAccess.isMicrophoneAccessAuthorized() == true)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        |> runOn(Queue.mainQueue())
        
        let ringingStatesByAccount: Signal<[(AccountContext, CallSessionRingingState, NetworkType)], NoError> = activeAccounts
        |> mapToSignal { accounts -> Signal<[(AccountContext, CallSessionRingingState, NetworkType)], NoError> in
            return combineLatest(accounts.map { context -> Signal<(AccountContext, [CallSessionRingingState], NetworkType), NoError> in
                return combineLatest(context.account.callSessionManager.ringingStates(), context.account.networkType)
                |> map { ringingStates, networkType -> (AccountContext, [CallSessionRingingState], NetworkType) in
                    return (context, ringingStates, networkType)
                }
            })
            |> map { ringingStatesByAccount -> [(AccountContext, CallSessionRingingState, NetworkType)] in
                var result: [(AccountContext, CallSessionRingingState, NetworkType)] = []
                for (context, states, networkType) in ringingStatesByAccount {
                    for state in states {
                        result.append((context, state, networkType))
                    }
                }
                return result
            }
        }
        
        self.ringingStatesDisposable = (combineLatest(ringingStatesByAccount, enableCallKit, enabledMicrophoneAccess, self.callProxyPolicy.whenLoaded)
        |> mapToSignal { ringingStatesByAccount, enableCallKit, enabledMicrophoneAccess, _ -> Signal<([(AccountContext, EnginePeer, CallSessionRingingState, Bool, NetworkType, Bool)], Bool), NoError> in
            if ringingStatesByAccount.isEmpty {
                return .single(([], enableCallKit && enabledMicrophoneAccess))
            } else {
                return combineLatest(ringingStatesByAccount.map { context, state, networkType -> Signal<(AccountContext, EnginePeer, CallSessionRingingState, Bool, NetworkType, Bool)?, NoError> in
                    return combineLatest(
                        context.engine.data.get(
                            TelegramEngine.EngineData.Item.Peer.Peer(id: state.peerId),
                            TelegramEngine.EngineData.Item.Peer.IsContact(id: state.peerId)
                        ),
                        // A hidden account that has not been opened with its owner's password rings without a name too.
                        combineLatest(
                            hiddenAccountIsLocked(accountManager: context.sharedContext.accountManager, accountId: context.account.id.int64),
                            context.account.postbox.transaction { transaction -> Bool in
                                return archiveNotificationShouldRedact(transaction: transaction, peerId: state.peerId)
                            }
                        )
                        |> map { hiddenAccountLocked, archiveRedacts -> Bool in
                            return hiddenAccountLocked || archiveRedacts
                        }
                    )
                    |> map { peerAndContact, shouldRedact -> (AccountContext, EnginePeer, CallSessionRingingState, Bool, NetworkType, Bool)? in
                        if let peer = peerAndContact.0 {
                            return (context, peer, state, peerAndContact.1, networkType, shouldRedact)
                        } else {
                            return nil
                        }
                    }
                })
                |> map { ringingStatesByAccount -> ([(AccountContext, EnginePeer, CallSessionRingingState, Bool, NetworkType, Bool)], Bool) in
                    return (ringingStatesByAccount.compactMap({ $0 }), enableCallKit && enabledMicrophoneAccess)
                }
            }
        }
        |> deliverOnMainQueue).start(next: { [weak self] ringingStates, enableCallKit in
            self?.ringingStatesUpdated(ringingStates, enableCallKit: enableCallKit)
        })
        
        startCallImpl = { [weak self] context, uuid, maybePeerId, handle, isVideo, authorization in
            guard let strongSelf = self else {
                return .single(false)
            }
            
            var peerId: EnginePeer.Id?
            if let maybePeerId = maybePeerId {
                peerId = maybePeerId
            } else if let userId = Int64(handle) {
                peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(userId))
            }
            guard let peerId = peerId else {
                return .single(false)
            }
            
            guard authorization?.permits(systemCallId: uuid) ?? true else { return .single(false) }
            return strongSelf.startCall(context: context, peerId: peerId, isVideo: isVideo, internalId: uuid, authorization: authorization)
            |> take(1)
            |> map { result -> Bool in
                return result
            }
        }
        
        answerCallImpl = { [weak self] uuid, stillRequested in
            guard stillRequested(), let self, let call = self.currentCall, call.internalId == uuid,
                  call.mayAcknowledgeSystemAnswer else { return false }
            // Incoming calls may legitimately be answered from a locked/background device.
            // Protect the object identity and provider request, not the foreground account.
            call.answer(fromCallKitAction: true, stillCurrent: { [weak self, weak call] in
                guard let self, let call else { return false }
                return self.currentCall === call && stillRequested()
            })
            return true
        }

        endCallImpl = { [weak self] uuid in
            guard let self else { return .single(false) }
            if let group = self.currentGroupCall {
                switch group {
                case let .conferenceSource(call) where call.isIntegratedWithCallKit && call.internalId == uuid:
                    return call.hangUp()
                case let .group(call) where call.isConference && call.conferenceSource == uuid &&
                        (call as? PresentationGroupCallImpl)?.isIntegratedWithCallKit == true:
                    return call.leave(terminateIfPossible: false)
                default: break
                }
            }
            guard let call = self.currentCall, call.isIntegratedWithCallKit, call.internalId == uuid else { return .single(false) }
            return call.hangUp()
        }

        setCallMutedImpl = { [weak self] uuid, isMuted in
            guard let self else { return false }
            if let group = self.currentGroupCall {
                switch group {
                case let .conferenceSource(call) where call.isIntegratedWithCallKit && call.internalId == uuid:
                    call.setIsMuted(isMuted)
                    return true
                case let .group(call) where call.isConference && call.conferenceSource == uuid &&
                        (call as? PresentationGroupCallImpl)?.isIntegratedWithCallKit == true:
                    call.setIsMuted(action: isMuted ? .muted(isPushToTalkActive: false) : .unmuted)
                    return true
                default: break
                }
            }
            guard let call = self.currentCall, call.isIntegratedWithCallKit, call.internalId == uuid else { return false }
            call.setIsMuted(isMuted)
            return true
        }

        audioSessionActivationChangedImpl = { [weak self] value in
            if value {
                self?.audioSession.callKitActivatedAudioSession()
            } else {
                self?.audioSession.callKitDeactivatedAudioSession()
            }
        }
        
        self.proxyServerDisposable = (accountManager.sharedData(keys: [SharedDataKeys.proxySettings])
        |> deliverOnMainQueue).start(next: { [weak self] sharedData in
            if let entry = sharedData.entries[SharedDataKeys.proxySettings] {
                self?.callProxyPolicy.receive(entry.get(ProxySettings.self))
            } else {
                self?.callProxyPolicy.receive(.defaultSettings)
            }
        })
        
        self.callSettingsDisposable = (accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.voiceCallSettings])
        |> deliverOnMainQueue).start(next: { [weak self] sharedData in
            if let strongSelf = self {
                strongSelf.callSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.voiceCallSettings]?.get(VoiceCallSettings.self) ?? .defaultSettings
            }
        })
    }
    
    /// A foreground UI request made during startup is retried, not rejected as a bad
    /// proxy. Keep only the newest intent and never replay it for a switched account.
    public func deferCallUntilProxyPolicyLoads(context: AccountContext, historyAdmission: (() -> Bool)?, _ action: @escaping () -> Void) -> Bool {
        let historyLease = CallHistoryAdmissionLease(historyAdmission)
        // A stale deferred action is consumed, not retried by its caller.
        guard historyLease.permits() else { return true }
        guard !self.callProxyPolicy.loaded else { return false }
        let eligible = combineLatest(queue: Queue.mainQueue(), self.callProxyPolicy.whenLoaded, context.sharedContext.activeAccountContexts, context.sharedContext.applicationBindings.applicationInForeground)
        |> take(1)
        |> timeout(5.0, queue: .mainQueue(), alternate: .complete())
        self.pendingProxyAdmission.set(eligible.start(next: { [weak context] _, accounts, foreground in
            guard let context, foreground, accounts.primary === context, historyLease.permits() else { return }
            action()
        }))
        return true
    }

    public var callProxyPolicyHasLoaded: Bool { return self.callProxyPolicy.loaded }
    public var callProxyPolicyReady: Signal<Bool, NoError> { return self.callProxyPolicy.whenLoaded }

    public func resolvedCallProxyRoute() -> CallMediaProxyRoute {
        return .resolve(settings: self.callProxyPolicy.settings)
    }

    deinit {
        self.currentCallDisposable.dispose()
        self.ringingStatesDisposable?.dispose()
        self.removeCurrentCallDisposable.dispose()
        self.removeCurrentGroupCallDisposable.dispose()
        self.startCallDisposable.dispose()
        self.pendingProxyAdmission.dispose()
        self.foregroundGroupCallIntent?.cancel()
        self.proxyServerDisposable?.dispose()
        self.callSettingsDisposable?.dispose()
        self.callToConferenceDisposable?.dispose()
        self.isConferenceReadyDisposable?.dispose()
    }
    
    private func ringingStatesUpdated(_ ringingStates: [(AccountContext, EnginePeer, CallSessionRingingState, Bool, NetworkType, Bool)], enableCallKit: Bool) {
        for (context, _, state, _, _, shouldRedact) in ringingStates {
            if shouldRedact {
                // Same drop as the PushKit path: never create in-app call UI (name/avatar)
                // for a peer sitting in a password-protected Archive.
                self.callKitIntegration?.dropCall(uuid: state.id)
                context.account.callSessionManager.drop(internalId: state.id, reason: .hangUp, debugLog: .single(nil))
            }
        }
        let ringingStates = ringingStates.filter { !$0.5 }
        if let firstState = ringingStates.first {
            if self.currentCall == nil && self.currentGroupCall == nil {
                self.currentCallDisposable.set((combineLatest(
                    firstState.0.engine.data.subscribe(
                        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.voipConfiguration),
                        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.appConfiguration)
                    ) |> take(1),
                    accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.experimentalUISettings]) |> take(1)
                )
                |> deliverOnMainQueue).start(next: { [weak self] preferences, sharedData in
                    guard let strongSelf = self else {
                        return
                    }
                    if strongSelf.currentUpgradedToConferenceCallId == firstState.2.id {
                        return
                    }
                    guard case let .allowed(callProxy) = strongSelf.resolvedCallProxyRoute() else {
                        strongSelf.callKitIntegration?.dropCall(uuid: firstState.2.id)
                        firstState.0.account.callSessionManager.drop(internalId: firstState.2.id, reason: .hangUp, debugLog: .single(nil))
                        return
                    }


                    let configuration = preferences.0?.get(VoipConfiguration.self) ?? .defaultValue
                    let experimentalSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.experimentalUISettings]?.get(ExperimentalUISettings.self) ?? .defaultSettings
                    let appConfiguration = preferences.1?.get(AppConfiguration.self) ?? AppConfiguration.defaultValue

                    let call = PresentationCallImpl(
                        context: firstState.0,
                        audioSession: strongSelf.audioSession,
                        callSessionManager: firstState.0.account.callSessionManager,
                        callKitIntegration: enableCallKit ? callKitIntegrationIfEnabled(strongSelf.callKitIntegration, settings: strongSelf.callSettings) : nil,
                        serializedData: configuration.serializedData,
                        getDeviceAccessData: strongSelf.getDeviceAccessData,
                        initialState: nil,
                        internalId: firstState.2.id,
                        peerId: firstState.2.peerId,
                        isOutgoing: false,
                        incomingConferenceSource: firstState.2.conferenceSource,
                        peer: firstState.1,
                        proxyServer: callProxy,
                        auxiliaryServers: [],
                        currentNetworkType: firstState.4,
                        updatedNetworkType: firstState.0.account.networkType,
                        startWithVideo: firstState.2.isVideo,
                        isVideoPossible: firstState.2.isVideoPossible,
                        enableStunMarking: shouldEnableStunMarking(appConfiguration: appConfiguration),
                        enableTCP: experimentalSettings.enableVoipTcp,
                        preferredVideoCodec: nil
                    )
                    strongSelf.updateCurrentCall(call)
                }))
            } else if !"".isEmpty, let currentCall = self.currentCall, currentCall.peerId == firstState.1.id, currentCall.peerId.id._internalGetInt64Value() < firstState.0.account.peerId.id._internalGetInt64Value() {
                let _ = currentCall.hangUp().startStandalone()
                
                self.currentCallDisposable.set((combineLatest(
                    firstState.0.engine.data.subscribe(
                        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.voipConfiguration),
                        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.appConfiguration)
                    ) |> take(1),
                    accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.experimentalUISettings]) |> take(1)
                )
                |> deliverOnMainQueue).start(next: { [weak self] preferences, sharedData in
                    guard let strongSelf = self else {
                        return
                    }
                    if strongSelf.currentUpgradedToConferenceCallId == firstState.2.id {
                        return
                    }
                    guard case let .allowed(callProxy) = strongSelf.resolvedCallProxyRoute() else {
                        strongSelf.callKitIntegration?.dropCall(uuid: firstState.2.id)
                        firstState.0.account.callSessionManager.drop(internalId: firstState.2.id, reason: .hangUp, debugLog: .single(nil))
                        return
                    }


                    let configuration = preferences.0?.get(VoipConfiguration.self) ?? .defaultValue
                    let experimentalSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.experimentalUISettings]?.get(ExperimentalUISettings.self) ?? .defaultSettings
                    let appConfiguration = preferences.1?.get(AppConfiguration.self) ?? AppConfiguration.defaultValue
                    
                    let call = PresentationCallImpl(
                        context: firstState.0,
                        audioSession: strongSelf.audioSession,
                        callSessionManager: firstState.0.account.callSessionManager,
                        callKitIntegration: enableCallKit ? callKitIntegrationIfEnabled(strongSelf.callKitIntegration, settings: strongSelf.callSettings) : nil,
                        serializedData: configuration.serializedData,
                        getDeviceAccessData: strongSelf.getDeviceAccessData,
                        initialState: nil,
                        internalId: firstState.2.id,
                        peerId: firstState.2.peerId,
                        isOutgoing: false,
                        incomingConferenceSource: firstState.2.conferenceSource,
                        peer: firstState.1,
                        proxyServer: callProxy,
                        auxiliaryServers: [],
                        currentNetworkType: firstState.4,
                        updatedNetworkType: firstState.0.account.networkType,
                        startWithVideo: firstState.2.isVideo,
                        isVideoPossible: firstState.2.isVideoPossible,
                        enableStunMarking: shouldEnableStunMarking(appConfiguration: appConfiguration),
                        enableTCP: experimentalSettings.enableVoipTcp,
                        preferredVideoCodec: nil
                    )
                    strongSelf.updateCurrentCall(call)
                    
                    call.answer()
                }))
            } else {
                for (context, _, state, _, _, _) in ringingStates {
                    if state.id != self.currentCall?.internalId {
                        self.callKitIntegration?.dropCall(uuid: state.id)
                        context.account.callSessionManager.drop(internalId: state.id, reason: .busy, debugLog: .single(nil))
                    }
                }
            }
        }
    }
    
    public func requestCall(context: AccountContext, peerId: EnginePeer.Id, isVideo: Bool, endCurrentIfAny: Bool, historyAdmission: (() -> Bool)?, historyRevocation: Signal<Void, NoError>?) -> RequestCallResult {
        let historyLease = CallHistoryAdmissionLease(historyAdmission, revocation: historyRevocation)
        guard historyLease.permits() else { return .unavailable }
        let route = self.resolvedCallProxyRoute()
        guard case .allowed = route else {
            presentUnavailableCallProxy(context)
            return .unavailable
        }
        if let pending = self.pendingPrivateRequest, pending.context === context,
           pending.peerId == peerId, pending.isVideo == isVideo, pending.historyScoped == historyLease.isScoped,
           ProcessInfo.processInfo.systemUptime - pending.startedAt < 6.0,
           pending.authorization.permits() {
            // Keep the provider's one in-flight start for a repeated tap by the same owner.
            return .requested
        }
        let previousCall = self.currentCall
        let previousGroup = self.currentGroupCallValue
        let activeSystemCalls = self.activeSystemCallIds()
        let externalIdentity = ExternalCallConsentIdentity(hasManagedCall: previousCall != nil || previousGroup != nil, activeSystemCalls: activeSystemCalls)
        var alreadyInCallType: CallAlreadyInProgressType?
        
        if let call = self.currentCall {
            alreadyInCallType = .peer(call.peerId)
        } else if let currentGroupCall = self.currentGroupCallValue {
            switch currentGroupCall {
            case let .conferenceSource(conferenceSource):
                alreadyInCallType = .peer(conferenceSource.peerId)
            case let .group(groupCall):
                alreadyInCallType = .peer(groupCall.peerId)
            }
        } else {
            if !activeSystemCalls.isEmpty {
                alreadyInCallType = .external
            }
        }
        
        if let alreadyInCallType, !endCurrentIfAny {
            Logger.shared.log("CallTap", "manager: refused, a call is already in progress")
            return .alreadyInProgress(alreadyInCallType)
        }
        if endCurrentIfAny {
            guard self.replacementConsent(context: context, historyAdmission: historyLease.terminalPredicate)() else { return .unavailable }
        }
        let intent = ForegroundGroupCallIntent(context: context, manager: self, historyAdmission: historyLease)
        let revision = self.callRevision.value
        guard self.callRevision.claim(expected: revision,
                                      sameOwner: intent.isCurrent() && externalIdentity.matches(activeSystemCalls: self.activeSystemCallIds()),
                                      sameRoute: self.resolvedCallProxyRoute() == route,
                                      mayEndCurrent: endCurrentIfAny, hasCurrent: alreadyInCallType != nil) else { return .unavailable }
        self.foregroundGroupCallIntent?.cancel()
        self.foregroundGroupCallIntent = intent
        let authorization = CallKitOutgoingAuthorization(historyAdmission: historyLease.terminalPredicate, claimHistoryEffect: historyLease.terminalClaim, registerHistoryRevocation: historyLease.registerRevocation, check: { [weak self] ownUUID in
            guard let self, intent.isCurrent(), self.foregroundGroupCallIntent === intent,
                  self.resolvedCallProxyRoute() == route,
                  self.currentCall == nil || self.currentCall === previousCall,
                  self.currentGroupCallValue == nil || self.currentGroupCallValue == previousGroup,
                  externalIdentity.matches(activeSystemCalls: self.activeSystemCallIds(), ownSystemCall: ownUUID) else { return false }
            return true
        }, invalidate: { intent.cancel() })
        self.pendingPrivateRequest = (context, peerId, isVideo, historyLease.isScoped, authorization, ProcessInfo.processInfo.systemUptime)
        historyLease.beforeFirstEffect { [weak self, weak authorization] in
            guard let self, let authorization else { return }
            authorization.invalidate()
            if self.pendingPrivateRequest?.authorization === authorization {
                self.pendingPrivateRequest = nil
                self.startCallDisposable.set(nil)
            }
            if let uuid = authorization.boundSystemCallId {
                self.callKitIntegration?.dropCall(uuid: uuid)
            }
        }
        guard authorization.permits() else { return .unavailable }
        Queue.mainQueue().after(60.0, { [weak self, weak authorization] in
            guard let self, let authorization, self.pendingPrivateRequest?.authorization === authorization else { return }
            self.pendingPrivateRequest = nil
        })
        Logger.shared.log("CallTap", "manager: starting, callKit=\(callKitIntegrationIfEnabled(self.callKitIntegration, settings: self.callSettings) != nil) current=\(self.currentCall != nil)")
        if let _ = callKitIntegrationIfEnabled(self.callKitIntegration, settings: self.callSettings) {
            let begin: () -> Void = { [weak self] in
                guard let strongSelf = self, authorization.permits() else { return }
                strongSelf.cancelPendingGroupCallJoin()
                let (presentationData, present, openSettings) = strongSelf.getDeviceAccessData()
                
                let accessEnabledSignal: Signal<Bool, NoError> = Signal { subscriber in
                    guard authorization.historyAdmission?() != false else { subscriber.putNext(false); subscriber.putCompletion(); return EmptyDisposable }
                    DeviceAccess.authorizeAccess(to: .microphone(.voiceCall), presentationData: presentationData, present: { c, a in
                        present(c, a)
                    }, openSettings: {
                        openSettings()
                    }, { value in
                        guard authorization.historyAdmission?() != false else { subscriber.putNext(false); subscriber.putCompletion(); return }
                        if isVideo && value {
                            DeviceAccess.authorizeAccess(to: .camera(.videoCall), presentationData: presentationData, present: { c, a in
                                present(c, a)
                            }, openSettings: {
                                openSettings()
                            }, { value in
                                subscriber.putNext(value)
                                subscriber.putCompletion()
                            })
                        } else {
                            subscriber.putNext(value)
                            subscriber.putCompletion()
                        }
                    })
                    return EmptyDisposable
                }
                |> runOn(Queue.mainQueue())
                let postbox = context.account.postbox
                strongSelf.startCallDisposable.set((accessEnabledSignal
                |> deliverOnMainQueue
                |> mapToSignal { accessEnabled -> Signal<(EnginePeer?, String?), NoError> in
                    guard accessEnabled, authorization.permits() else { return .single((nil, nil)) }
                    return postbox.transaction { transaction -> (EnginePeer?, String?) in
                        var foundLocalId: String?
                        transaction.enumerateDeviceContactImportInfoItems({ _, value in
                            if let value = value as? TelegramDeviceContactImportedData {
                                switch value {
                                case let .imported(data, _, importedPeerId):
                                    if importedPeerId == peerId {
                                        foundLocalId = data.localIdentifiers.first
                                        return false
                                    }
                                default:
                                    break
                                }
                            }
                            return true
                        })
                        
                        return (transaction.getPeer(peerId).flatMap(EnginePeer.init), foundLocalId)
                    }
                }
                |> deliverOnMainQueue).start(next: { peer, localContactId in
                    guard let strongSelf = self, let peer = peer, authorization.permits() else { return }
                    var phoneNumber: String?
                    if case let .user(peer) = peer, let phone = peer.phone {
                        phoneNumber = formatPhoneNumber(context: context, number: phone)
                    }
                    strongSelf.callKitIntegration?.startCall(context: context, peerId: peerId, phoneNumber: phoneNumber, localContactId: localContactId, isVideo: isVideo, displayTitle: peer.debugDisplayTitle, authorization: authorization, failed: { [weak self] fallback in
                        guard let strongSelf = self, fallback.permits() else { return .single(false) }
                        Logger.shared.log("PresentationCallManager", "CallKit refused the outgoing call, placing it without system integration")
                        return strongSelf.startCall(context: context, peerId: peerId, isVideo: isVideo, bypassCallKit: true, authorization: fallback)
                    })
                }))
            }
            guard authorization.permits() else { return .unavailable }
            if let currentCall = previousCall {
                self.callKitIntegration?.dropCall(uuid: currentCall.internalId)
                intent.endingPrevious.set((currentCall.hangUp()
                |> filter { $0 }
                |> take(1)
                |> timeout(60.0, queue: .mainQueue(), alternate: .complete())
                |> deliverOnMainQueue).start(next: { _ in
                    begin()
                }))
            } else if let currentGroupCall = previousGroup {
                switch currentGroupCall {
                case let .conferenceSource(conferenceSource):
                    intent.endingPrevious.set((conferenceSource.hangUp()
                    |> filter { $0 }
                    |> take(1)
                    |> timeout(60.0, queue: .mainQueue(), alternate: .complete())
                    |> deliverOnMainQueue).start(next: { _ in
                        begin()
                    }))
                case let .group(groupCall):
                    intent.endingPrevious.set((groupCall.leave(terminateIfPossible: false)
                    |> filter { $0 }
                    |> take(1)
                    |> timeout(60.0, queue: .mainQueue(), alternate: .complete())
                    |> deliverOnMainQueue).start(next: { _ in
                        begin()
                    }))
                }
            } else {
                begin()
            }
        } else {
            let begin: () -> Void = { [weak self] in
                guard let strongSelf = self, authorization.permits() else { return }
                strongSelf.cancelPendingGroupCallJoin()
                let _ = strongSelf.startCall(context: context, peerId: peerId, isVideo: isVideo, authorization: authorization).start()
            }
            guard authorization.permits() else { return .unavailable }
            if let currentCall = previousCall {
                intent.endingPrevious.set((currentCall.hangUp()
                |> filter { $0 }
                |> take(1)
                |> timeout(60.0, queue: .mainQueue(), alternate: .complete())
                |> deliverOnMainQueue).start(next: { _ in
                    begin()
                }))
            } else if let currentGroupCall = previousGroup {
                switch currentGroupCall {
                case let .conferenceSource(conferenceSource):
                    intent.endingPrevious.set((conferenceSource.hangUp()
                    |> filter { $0 }
                    |> take(1)
                    |> timeout(60.0, queue: .mainQueue(), alternate: .complete())
                    |> deliverOnMainQueue).start(next: { _ in
                        begin()
                    }))
                case let .group(groupCall):
                    intent.endingPrevious.set((groupCall.leave(terminateIfPossible: false)
                    |> filter { $0 }
                    |> take(1)
                    |> timeout(60.0, queue: .mainQueue(), alternate: .complete())
                    |> deliverOnMainQueue).start(next: { _ in
                        begin()
                    }))
                }
            } else {
                begin()
            }
        }
        return .requested
    }
    
    private func startCall(
        context: AccountContext,
        peerId: EnginePeer.Id,
        isVideo: Bool,
        internalId: CallSessionInternalId = CallSessionInternalId(),
        bypassCallKit: Bool = false,
        authorization: CallKitOutgoingAuthorization? = nil
    ) -> Signal<Bool, NoError> {
        // The nil path is for a genuine system-originated action, not an app
        // UI replacement. It does not require foreground but may not take over
        // an unrelated existing managed call.
        let permits: () -> Bool = { [weak self] in
            guard let self else { return false }
            if let authorization {
                guard authorization.permits() else { return false }
                if authorization.isUIIntent { return true }
            }
            return self.currentCall == nil && self.currentGroupCallValue == nil
        }
        guard permits() else { return .single(false) }
        if !self.callProxyPolicy.loaded {
            // CallKit's own entry point can precede both the app UI and the settings
            // observer. Keep the same UUID/context and honor normal Signal cancellation.
            return self.callProxyPolicy.whenLoaded
            |> deliverOnMainQueue
            |> mapToSignal { [weak self] _ -> Signal<Bool, NoError> in
                guard let self else { return .single(false) }
                return self.startCall(context: context, peerId: peerId, isVideo: isVideo, internalId: internalId, bypassCallKit: bypassCallKit, authorization: authorization)
            }
        }
        let admittedRoute = self.resolvedCallProxyRoute()
        guard case .allowed = admittedRoute else {
            presentUnavailableCallProxy(context)
            return .single(false)
        }
        // The session manager can still be obtaining DH and the recipient after
        // we promote the outgoing PresentationCall (which retires its UI lease).
        // Keep only its exact authorized call alive across that transition.
        let terminalHistoryAdmission: (() -> Bool)? = authorization?.historyAdmission.map { history in
            return { [weak self, weak context] in
                guard let self, let context, history(), self.resolvedCallProxyRoute() == admittedRoute else { return false }
                let exact: Bool
                if let current = self.currentCall, current.internalId == internalId {
                    exact = current.context === context && current.peerId == peerId && current.mayBeginHistoryDial
                } else {
                    exact = permits()
                }
                return exact && authorization?.claimHistoryEffect?() != false
            }
        }
        // A privacy event can occur while the core is still waiting on DH.
        // Retire this exact undialed presentation immediately; established
        // calls clear these handlers at the first actual RPC admission.
        authorization?.registerHistoryRevocation? { [weak self, weak context] in
            guard let self, let context else { return }
            if let current = self.currentCall, current.internalId == internalId,
               current.context === context, current.peerId == peerId {
                let _ = current.hangUp().startStandalone()
                if self.currentCall === current { self.updateCurrentCall(nil) }
            } else {
                context.account.callSessionManager.drop(internalId: internalId, reason: .hangUp, debugLog: .single(nil))
            }
        }
        guard permits() else { return .single(false) }
        let (presentationData, present, openSettings) = self.getDeviceAccessData()
        
        let accessEnabledSignal: Signal<Bool, NoError> = Signal { subscriber in
            guard authorization?.historyAdmission?() != false else { subscriber.putNext(false); subscriber.putCompletion(); return EmptyDisposable }
            DeviceAccess.authorizeAccess(to: .microphone(.voiceCall), presentationData: presentationData, present: { c, a in
                present(c, a)
            }, openSettings: {
                openSettings()
            }, { value in
                guard authorization?.historyAdmission?() != false else { subscriber.putNext(false); subscriber.putCompletion(); return }
                if isVideo && value {
                    DeviceAccess.authorizeAccess(to: .camera(.videoCall), presentationData: presentationData, present: { c, a in
                        present(c, a)
                    }, openSettings: {
                        openSettings()
                    }, { value in
                        subscriber.putNext(value)
                        subscriber.putCompletion()
                    })
                } else {
                    subscriber.putNext(value)
                    subscriber.putCompletion()
                }
            })
            return EmptyDisposable
        }
        |> runOn(Queue.mainQueue())
        
        let networkType = context.account.networkType
        let accountManager = self.accountManager
        return accessEnabledSignal
        |> deliverOnMainQueue
        |> mapToSignal { [weak self] accessEnabled -> Signal<Bool, NoError> in
            guard accessEnabled, permits() else { return .single(false) }
            
            let areVideoCallsAvailable = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.AreVideoCallsAvailable(id: peerId))
            
            let request = areVideoCallsAvailable
            |> deliverOnMainQueue
            |> mapToSignal { areVideoCallsAvailable -> Signal<CallSessionInternalId?, NoError> in
                guard permits() else { return .single(nil) }
                let isVideoPossible: Bool = areVideoCallsAvailable
                return context.account.callSessionManager.request(peerId: peerId, isVideo: isVideo, enableVideo: isVideoPossible, internalId: internalId, historyAdmission: terminalHistoryAdmission)
                |> map(Optional.init)
            }
            
            return (combineLatest(queue: .mainQueue(),
                request,
                networkType |> take(1),
                context.account.postbox.peerView(id: peerId)
                |> map { peerView -> Bool in
                    return peerView.peerIsContact
                }
                |> take(1),
                context.engine.data.subscribe(
                    TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.voipConfiguration),
                    TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.appConfiguration)
                ) |> take(1),
                accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.experimentalUISettings]) |> take(1),
                areVideoCallsAvailable
            )
            |> deliverOnMainQueue
            |> map { internalId, currentNetworkType, isContact, preferences, sharedData, areVideoCallsAvailable -> Bool in
                if let strongSelf = self, accessEnabled, let internalId {
                    guard permits() else {
                        // Only our own just-issued request may be cancelled here.
                        if authorization?.ownsSystemCall(internalId) == true {
                            strongSelf.callKitIntegration?.dropCall(uuid: internalId)
                        }
                        context.account.callSessionManager.drop(internalId: internalId, reason: .hangUp, debugLog: .single(nil))
                        return false
                    }
                    guard case let .allowed(callProxy) = strongSelf.resolvedCallProxyRoute() else {
                        strongSelf.callKitIntegration?.dropCall(uuid: internalId)
                        context.account.callSessionManager.drop(internalId: internalId, reason: .hangUp, debugLog: .single(nil))
                        presentUnavailableCallProxy(context)
                        return false
                    }
                    // Authorization already bound any preceding managed call;
                    // never reject a newly current unrelated call at promotion.
                    let configuration = preferences.0?.get(VoipConfiguration.self) ?? .defaultValue
                    let appConfiguration = preferences.1?.get(AppConfiguration.self) ?? AppConfiguration.defaultValue
                    
                    let isVideoPossible: Bool = areVideoCallsAvailable
                    
                    let experimentalSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.experimentalUISettings]?.get(ExperimentalUISettings.self) ?? .defaultSettings
                    
                    let call = PresentationCallImpl(
                        context: context,
                        audioSession: strongSelf.audioSession,
                        callSessionManager: context.account.callSessionManager,
                        callKitIntegration: bypassCallKit ? nil : callKitIntegrationIfEnabled(
                            strongSelf.callKitIntegration,
                            settings: strongSelf.callSettings
                        ),
                        serializedData: configuration.serializedData,
                        getDeviceAccessData: strongSelf.getDeviceAccessData,
                        initialState: nil,
                        internalId: internalId,
                        peerId: peerId,
                        isOutgoing: true,
                        incomingConferenceSource: nil,
                        peer: nil,
                        proxyServer: callProxy,
                        auxiliaryServers: [],
                        currentNetworkType: currentNetworkType,
                        updatedNetworkType: context.account.networkType,
                        startWithVideo: isVideo,
                        isVideoPossible: isVideoPossible,
                        enableStunMarking: shouldEnableStunMarking(appConfiguration: appConfiguration),
                        enableTCP: experimentalSettings.enableVoipTcp,
                        preferredVideoCodec: nil
                    )
                    guard authorization?.historyAdmission?() != false else {
                        let _ = call.hangUp().startStandalone()
                        return false
                    }
                    strongSelf.updateCurrentCall(call)
                    return true
                }
                return false
            })
        }
    }
    
    private func updateCurrentCall(_ value: PresentationCallImpl?) {
        if value != nil {
            self.pendingPrivateRequest = nil
            self.foregroundGroupCallIntent?.cancel()
            self.cancelPendingGroupCallJoin()
        }
        let wasEmpty = self.currentCallValue == nil
        let isEmpty = value == nil
        if wasEmpty && !isEmpty {
            self.resumeMedia = self.isMediaPlaying()
        }
        
        if self.currentCallValue !== value {
            self.callRevision.changed()
            self.currentCallValue = value
            
            self.callToConferenceDisposable?.dispose()
            self.callToConferenceDisposable = nil
            self.currentUpgradedToConferenceCallId = nil
            
            if let currentCallValue = self.currentCallValue {
                self.callToConferenceDisposable = (currentCallValue.conferenceState
                |> filter { conferenceState in
                    return conferenceState != nil
                }
                |> take(1)
                |> deliverOnMainQueue).startStrict(next: { [weak self, weak currentCallValue] _ in
                    guard let self, let currentCallValue, self.currentCallValue === currentCallValue else {
                        return
                    }
                    
                    self.currentUpgradedToConferenceCallId = currentCallValue.internalId
                    self.removeCurrentCallDisposable.set(nil)
                    
                    self.updateCurrentGroupCall(.conferenceSource(currentCallValue))
                    self.updateCurrentCall(nil)
                })
                
                self.currentCallPromise.set(.single(currentCallValue))
                self.hasActivePersonalCallsPromise.set(true)
                self.removeCurrentCallDisposable.set((currentCallValue.canBeRemoved
                |> deliverOnMainQueue).start(next: { [weak self, weak currentCallValue] value in
                    if value, let self, let currentCallValue {
                        if self.currentCall === currentCallValue {
                            self.updateCurrentCall(nil)
                            self.currentCallPromise.set(.single(nil))
                            self.hasActivePersonalCallsPromise.set(false)
                        }
                    }
                }))
            } else {
                self.currentCallPromise.set(.single(nil))
                self.hasActivePersonalCallsPromise.set(false)
            }
        }
        
        if !wasEmpty && isEmpty && self.resumeMedia {
            self.resumeMedia = false
            self.resumeMediaPlayback()
        }
    }
    
    private func updateCurrentGroupCall(_ value: VideoChatCall?, admittedIntent: ForegroundGroupCallIntent? = nil) {
        if value != nil {
            self.cancelPendingGroupCallJoin()
        }
        let wasEmpty = self.currentGroupCallValue == nil
        let isEmpty = value == nil
        if wasEmpty && !isEmpty {
            self.resumeMedia = self.isMediaPlaying()
        }
        
        if self.currentGroupCallValue != value {
            self.callRevision.changed()
            if value != nil && self.foregroundGroupCallIntent !== admittedIntent {
                self.pendingPrivateRequest = nil
                self.foregroundGroupCallIntent?.cancel()
            }
            if case let .group(groupCall) = self.currentGroupCallValue, let conferenceSourceId = groupCall.conferenceSource {
                groupCall.accountContext.account.callSessionManager.drop(internalId: conferenceSourceId, reason: .hangUp, debugLog: .single(nil))
                (groupCall as! PresentationGroupCallImpl).callKitIntegration?.dropCall(uuid: conferenceSourceId)
            }
            
            self.currentGroupCallValue = value
            
            self.isConferenceReadyDisposable?.dispose()
            self.isConferenceReadyDisposable = nil
            
            if let value {
                switch value {
                case let .conferenceSource(conferenceSource):
                    self.isConferenceReadyDisposable?.dispose()
                    self.isConferenceReadyDisposable = (conferenceSource.conferenceState
                    |> filter { value in
                        if let value, case .ready = value {
                            return true
                        } else {
                            return false
                        }
                    }
                    |> take(1)
                    |> deliverOnMainQueue).startStrict(next: { [weak self, weak conferenceSource] _ in
                        guard let self, let conferenceSource, self.currentGroupCallValue == .conferenceSource(conferenceSource) else {
                            return
                        }
                        guard let groupCall = conferenceSource.conferenceCall else {
                            return
                        }
                        (groupCall as! PresentationGroupCallImpl).moveConferenceCall(source: conferenceSource)
                        self.updateCurrentGroupCall(.group(groupCall))
                    })
                    
                    self.currentGroupCallPromise.set(.single(.conferenceSource(conferenceSource)))
                    self.hasActiveGroupCallsPromise.set(true)
                    self.removeCurrentGroupCallDisposable.set((conferenceSource.canBeRemoved
                    |> filter { $0 }
                    |> take(1)
                    |> deliverOnMainQueue).start(next: { [weak self, weak conferenceSource] value in
                        guard let self, let conferenceSource else {
                            return
                        }
                        if value {
                            if self.currentGroupCall == .conferenceSource(conferenceSource) {
                                self.updateCurrentGroupCall(nil)
                            }
                        }
                    }))
                case let .group(groupCall):
                    self.currentGroupCallPromise.set(.single(.group(groupCall)))
                    self.hasActiveGroupCallsPromise.set(true)
                    self.removeCurrentGroupCallDisposable.set((groupCall.canBeRemoved
                    |> filter { $0 }
                    |> take(1)
                    |> deliverOnMainQueue).start(next: { [weak self, weak groupCall] value in
                        guard let self, let groupCall else {
                            return
                        }
                        if value {
                            if self.currentGroupCall == .group(groupCall) {
                                self.updateCurrentGroupCall(nil)
                            }
                        }
                    }))
                }
            } else {
                self.currentGroupCallPromise.set(.single(nil))
                self.hasActiveGroupCallsPromise.set(false)
            }
        }
        
        if !wasEmpty && isEmpty && self.resumeMedia {
            self.resumeMedia = false
            self.resumeMediaPlayback()
        }
    }
    
    private func requestScheduleGroupCall(accountContext: AccountContext, peerId: EnginePeer.Id, internalId: CallSessionInternalId = CallSessionInternalId(), parentController: ViewController, intent: ForegroundGroupCallIntent, admittedRoute: CallMediaProxyRoute) -> Signal<Bool, NoError> {
        let (presentationData, present, openSettings) = self.getDeviceAccessData()
        
        let isVideo = false
        
        let accessEnabledSignal: Signal<Bool, NoError> = Signal { subscriber in
            DeviceAccess.authorizeAccess(to: .microphone(.voiceCall), presentationData: presentationData, present: { c, a in
                present(c, a)
            }, openSettings: {
                openSettings()
            }, { value in
                if isVideo && value {
                    DeviceAccess.authorizeAccess(to: .camera(.videoCall), presentationData: presentationData, present: { c, a in
                        present(c, a)
                    }, openSettings: {
                        openSettings()
                    }, { value in
                        subscriber.putNext(value)
                        subscriber.putCompletion()
                    })
                } else {
                    subscriber.putNext(value)
                    subscriber.putCompletion()
                }
            })
            return EmptyDisposable
        }
        |> runOn(Queue.mainQueue())
        
        return combineLatest(queue: .mainQueue(),
            accessEnabledSignal,
            accountContext.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        )
        |> deliverOnMainQueue
        |> mapToSignal { [weak self, weak parentController] accessEnabled, peer -> Signal<Bool, NoError> in
            guard let self, intent.isCurrent(), self.foregroundGroupCallIntent === intent else {
                return .single(false)
            }
            
            if !accessEnabled {
                return .single(false)
            }

            var isChannel = false
            if let peer = peer, case let .channel(channel) = peer, case .broadcast = channel.info {
                isChannel = true
            }
            
            if let parentController {
                let sheetRevision = self.callRevision.value
                let sheetOwner = ForegroundGroupCallIntent(context: accountContext, manager: self, maximumAge: 600.0)
                parentController.push(ScheduleVideoChatSheetScreen(
                    context: accountContext,
                    scheduleAction: { [weak self] timestamp in
                        guard let self else {
                            return
                        }
                        
                        // A fresh tap on an old sheet is not permission to replace a live/newer call.
                        guard sheetOwner.isCurrent(), self.callRevision.value == sheetRevision, self.foregroundGroupCallIntent === intent,
                              self.currentManagedCallKind == nil, self.resolvedCallProxyRoute() == admittedRoute else { return }
                        let scheduledIntent = ForegroundGroupCallIntent(context: accountContext, manager: self)
                        self.admitGroupTransition(scheduledIntent, route: admittedRoute, canEndCurrent: false, begin: { [weak self] in
                            guard let self, scheduledIntent.isCurrent(), self.foregroundGroupCallIntent === scheduledIntent,
                                  self.currentManagedCallKind == nil, self.resolvedCallProxyRoute() == admittedRoute else { return }
                            guard let call = PresentationGroupCallImpl(
                                accountContext: accountContext,
                                audioSession: self.audioSession,
                                callKitIntegration: nil,
                                getDeviceAccessData: self.getDeviceAccessData,
                                initialCall: nil,
                                internalId: internalId,
                                peerId: peerId,
                                isChannel: isChannel,
                                invite: nil,
                                joinAsPeerId: nil,
                                isStream: false,
                                streamPeerId: nil,
                                keyPair: nil,
                                conferenceSourceId: nil,
                                isConference: false,
                                beginWithVideo: false,
                                sharedAudioContext: nil,
                                admittedRoute: admittedRoute
                            ) else { return }
                            guard scheduledIntent.isCurrent(), self.foregroundGroupCallIntent === scheduledIntent else {
                                let _ = call.leave(terminateIfPossible: false)
                                return
                            }
                            call.schedule(timestamp: timestamp)
                        
                            self.updateCurrentGroupCall(.group(call), admittedIntent: scheduledIntent)
                        })
                    }
                ))
            }
        
            return .single(true)
        }
    }
    
    public func scheduleGroupCall(context: AccountContext, peerId: EnginePeer.Id, endCurrentIfAny: Bool, parentController: ViewController) -> RequestScheduleGroupCallResult {
        let admittedRoute = self.resolvedCallProxyRoute()
        guard case .allowed = admittedRoute else {
            presentUnavailableCallProxy(context)
            return .unavailable
        }
        if !endCurrentIfAny, let kind = self.currentManagedCallKind { return .alreadyInProgress(kind) }
        let intent = ForegroundGroupCallIntent(context: context, manager: self)
        let begin: () -> Void = { [weak self, weak parentController] in
            guard let self, let parentController, self.foregroundGroupCallIntent === intent else { return }
            self.cancelPendingGroupCallJoin()
            let _ = intent.confirmed().startStandalone(next: { [weak self, weak parentController] confirmed in
                guard confirmed, let self, let parentController, intent.isCurrent(), self.foregroundGroupCallIntent === intent else { return }
                let _ = self.requestScheduleGroupCall(accountContext: context, peerId: peerId, parentController: parentController, intent: intent, admittedRoute: admittedRoute).start()
            })
        }

        self.admitGroupTransition(intent, route: admittedRoute, canEndCurrent: endCurrentIfAny, begin: begin)
        return .success
    }
    
    // Another call starting, or becoming current, ends a group call join that is still asking for the call's kind.
    private func cancelPendingGroupCallJoin() {
        self.groupCallKindLookup.cancel()
    }
    
    public func joinGroupCall(context: AccountContext, peerId: EnginePeer.Id, invite: String?, requestJoinAsPeerId: ((@escaping (EnginePeer.Id?) -> Void) -> Void)?, initialCall: EngineGroupCallDescription, endCurrentIfAny: Bool, historyAdmission: (() -> Bool)?, historyRevocation: Signal<Void, NoError>?) -> JoinGroupCallManagerResult {
        let historyLease = CallHistoryAdmissionLease(historyAdmission, revocation: historyRevocation)
        guard historyLease.permits() else { return .unavailable }
        let admittedRoute = self.resolvedCallProxyRoute()
        guard case let .allowed(proxy) = admittedRoute, !(initialCall.isStream == true && proxy != nil) else {
            presentUnavailableCallProxy(context)
            return .unavailable
        }
        if !endCurrentIfAny, let kind = self.currentManagedCallKind { return .alreadyInProgress(kind) }
        let intent = ForegroundGroupCallIntent(context: context, manager: self, historyAdmission: historyLease)
        intent.onPendingHistoryRevocation { [weak self, weak intent] in
            guard let self, let intent, self.foregroundGroupCallIntent === intent else { return }
            intent.cancel()
            self.cancelPendingGroupCallJoin()
            self.startCallDisposable.set(nil)
        }
        let begin: () -> Void = { [weak self] in
            guard let self, intent.isCurrent(), self.foregroundGroupCallIntent === intent else {
                return
            }
            // The call's media path is chosen at creation from its kind, so an unknown kind is asked for first.
            self.groupCallKindLookup.start(GroupCallMediaPath.resolvedStreamKind(cached: initialCall.isStream, lookup: {
                // With the peer, the answer also refreshes the cached call, so the next join knows the kind.
                return context.engine.calls.getCurrentGroupCall(reference: .id(id: initialCall.id, accessHash: initialCall.accessHash), peerId: peerId)
                |> map { summary -> Bool? in
                    return summary?.info.isStream
                }
                |> `catch` { _ -> Signal<Bool?, NoError> in
                    return .single(nil)
                }
            }), progressDelay: 0.35, showProgress: { [weak self] cancel in
                guard let self else {
                    return EmptyDisposable
                }
                let (presentationData, present, _) = self.getDeviceAccessData()
                let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: cancel))
                present(controller, nil)
                return ActionDisposable { [weak controller] in
                    Queue.mainQueue().async {
                        controller?.dismiss()
                    }
                }
            }, completion: { [weak self] isStream in
                guard let self, intent.isCurrent(), self.foregroundGroupCallIntent === intent else {
                    return
                }
                guard self.resolvedCallProxyRoute() == admittedRoute, !(isStream && proxy != nil) else {
                    presentUnavailableCallProxy(context)
                    return
                }
                let resolvedCall = EngineGroupCallDescription(
                    id: initialCall.id,
                    accessHash: initialCall.accessHash,
                    title: initialCall.title,
                    scheduleTimestamp: initialCall.scheduleTimestamp,
                    subscribedToScheduled: initialCall.subscribedToScheduled,
                    isStream: isStream
                )
                if let requestJoinAsPeerId = requestJoinAsPeerId, !isStream {
                    requestJoinAsPeerId({ [weak self] joinAsPeerId in
                        guard let self, intent.isCurrent(), self.foregroundGroupCallIntent === intent else {
                            return
                        }
                        self.startCallDisposable.set(self.startGroupCall(accountContext: context, peerId: peerId, invite: invite, joinAsPeerId: joinAsPeerId, initialCall: resolvedCall, admittedRoute: admittedRoute, intent: intent).startStrict())
                    })
                } else {
                    self.startCallDisposable.set(self.startGroupCall(accountContext: context, peerId: peerId, invite: invite, joinAsPeerId: nil, initialCall: resolvedCall, admittedRoute: admittedRoute, intent: intent).startStrict())
                }
            })
        }
        
        self.admitGroupTransition(intent, route: admittedRoute, canEndCurrent: endCurrentIfAny, begin: begin)
        return .joined
    }
    
    private func startGroupCall(
        accountContext: AccountContext,
        peerId: EnginePeer.Id,
        invite: String?,
        joinAsPeerId: EnginePeer.Id?,
        initialCall: EngineGroupCallDescription,
        admittedRoute: CallMediaProxyRoute,
        intent: ForegroundGroupCallIntent,
        internalId: CallSessionInternalId = CallSessionInternalId()
    ) -> Signal<Bool, NoError> {
        // Joining must not require the microphone: a video chat is joined muted and a live stream never records.
        // Asking for it belongs to unmuting, so a denied or undetermined microphone does not stop the join here.
        return accountContext.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue
        |> mapToSignal { [weak self] peer -> Signal<Bool, NoError> in
            guard let strongSelf = self else {
                return .single(false)
            }

            return intent.confirmed()
            |> map { [weak strongSelf] confirmed -> Bool in
                guard confirmed, let strongSelf, intent.isCurrent(),
                      strongSelf.foregroundGroupCallIntent === intent else { return false }
                return strongSelf.createGroupCall(
                    accountContext: accountContext,
                    peerId: peerId,
                    peer: peer,
                    initialCall: initialCall,
                    internalId: internalId,
                    invite: invite,
                    joinAsPeerId: joinAsPeerId,
                    admittedRoute: admittedRoute,
                    intent: intent
                )
            }
        }
    }
    
    private func createGroupCall(
        accountContext: AccountContext,
        peerId: EnginePeer.Id,
        peer: EnginePeer?,
        initialCall: EngineGroupCallDescription,
        internalId: CallSessionInternalId,
        invite: String?,
        joinAsPeerId: EnginePeer.Id?,
        admittedRoute: CallMediaProxyRoute,
        intent: ForegroundGroupCallIntent
    ) -> Bool {
        guard intent.isCurrent(), self.foregroundGroupCallIntent === intent else { return false }
        var isChannel = false
        if let peer = peer, case let .channel(channel) = peer, case .broadcast = channel.info {
            isChannel = true
        }
                
        guard let call = PresentationGroupCallImpl(
            accountContext: accountContext,
            audioSession: self.audioSession,
            callKitIntegration: nil,
            getDeviceAccessData: self.getDeviceAccessData,
            initialCall: (initialCall, .id(id: initialCall.id, accessHash: initialCall.accessHash)),
            internalId: internalId,
            peerId: peerId,
            isChannel: isChannel,
            invite: invite,
            joinAsPeerId: joinAsPeerId,
            isStream: initialCall.isStream ?? false,
            streamPeerId: nil,
            keyPair: nil,
            conferenceSourceId: nil,
            isConference: false,
            beginWithVideo: false,
            sharedAudioContext: nil,
            isRtmpStream: initialCall.isStream ?? false,
            admittedRoute: admittedRoute, historyAdmission: intent.terminalHistoryAdmission, historyEffectAdmission: intent.terminalHistoryClaim
        ) else { return false }
        intent.onPendingHistoryRevocation { [weak self, weak call] in
            guard let call else { return }
            guard call.retireUndispatchedHistoryJoin() else { return }
            if let self, self.currentGroupCallValue == .group(call) { self.updateCurrentGroupCall(nil) }
        }
        guard intent.isCurrent(), self.foregroundGroupCallIntent === intent else {
            if !call.retireUndispatchedHistoryJoin() { let _ = call.leave(terminateIfPossible: false) }
            return false
        }
        self.updateCurrentGroupCall(.group(call), admittedIntent: intent)
        return true
    }
    
    public func joinConferenceCall(
        accountContext: AccountContext,
        initialCall: EngineGroupCallDescription,
        reference: InternalGroupCallReference,
        beginWithVideo: Bool,
        invitePeerIds: [EnginePeer.Id],
        endCurrentIfAny: Bool,
        unmuteByDefault: Bool,
        historyAdmission: (() -> Bool)?,
        historyRevocation: Signal<Void, NoError>?,
        onAdmitted: (() -> Void)?
    ) -> JoinGroupCallManagerResult {
        let historyLease = CallHistoryAdmissionLease(historyAdmission, revocation: historyRevocation)
        guard historyLease.permits() else { return .unavailable }
        let admittedRoute = self.resolvedCallProxyRoute()
        guard case .allowed = admittedRoute else {
            presentUnavailableCallProxy(accountContext)
            return .unavailable
        }
        if !endCurrentIfAny, let kind = self.currentManagedCallKind { return .alreadyInProgress(kind) }
        let intent = ForegroundGroupCallIntent(context: accountContext, manager: self, historyAdmission: historyLease)
        intent.onPendingHistoryRevocation { [weak self, weak intent] in
            guard let self, let intent, self.foregroundGroupCallIntent === intent else { return }
            intent.cancel()
            self.cancelPendingGroupCallJoin()
            self.startCallDisposable.set(nil)
        }
        let createCall: (Bool) -> Void = { [weak self] unmuteByDefault in
            guard let self else {
                return
            }
            
            let _ = intent.confirmed().startStandalone(next: { [weak self] confirmed in
                guard confirmed, let self, intent.isCurrent(), self.foregroundGroupCallIntent === intent else { return }
                guard self.resolvedCallProxyRoute() == admittedRoute else {
                    presentUnavailableCallProxy(accountContext)
                    return
                }
                guard intent.isCurrent(), self.foregroundGroupCallIntent === intent else { return }
                let keyPair: TelegramKeyPair
                guard let keyPairValue = TelegramE2EEncryptionProviderImpl.shared.generateKeyPair() else {
                    return
                }
                keyPair = keyPairValue

                guard let call = PresentationGroupCallImpl(
                    accountContext: accountContext,
                    audioSession: self.audioSession,
                    callKitIntegration: nil,
                    getDeviceAccessData: self.getDeviceAccessData,
                    initialCall: (initialCall, reference),
                    internalId: CallSessionInternalId(),
                    peerId: nil,
                    isChannel: false,
                    invite: nil,
                    joinAsPeerId: nil,
                    isStream: false,
                    streamPeerId: nil,
                    keyPair: keyPair,
                    conferenceSourceId: nil,
                    isConference: true,
                    beginWithVideo: beginWithVideo,
                    sharedAudioContext: nil,
                    unmuteByDefault: unmuteByDefault, admittedRoute: admittedRoute, historyAdmission: intent.terminalHistoryAdmission, historyEffectAdmission: intent.terminalHistoryClaim
                ) else { return }
                intent.onPendingHistoryRevocation { [weak self, weak call] in
                    guard let call else { return }
                    guard call.retireUndispatchedHistoryJoin() else { return }
                    if let self, self.currentGroupCallValue == .group(call) { self.updateCurrentGroupCall(nil) }
                }
                for peerId in invitePeerIds {
                    guard intent.isCurrent(), self.foregroundGroupCallIntent === intent else {
                        if !call.retireUndispatchedHistoryJoin() { let _ = call.leave(terminateIfPossible: false) }
                        return
                    }
                    let _ = call.invitePeer(peerId, isVideo: beginWithVideo, historyAdmission: intent.terminalHistoryAdmission)
                }
                guard intent.isCurrent(), self.foregroundGroupCallIntent === intent else {
                    if !call.retireUndispatchedHistoryJoin() { let _ = call.leave(terminateIfPossible: false) }
                    return
                }
                self.updateCurrentGroupCall(.group(call), admittedIntent: intent)
                if intent.isCurrent(), self.foregroundGroupCallIntent === intent { onAdmitted?() }
            })
        }
        let begin: () -> Void = { [weak self] in
            guard let self, self.foregroundGroupCallIntent === intent else {
                return
            }
            let _ = intent.confirmed().startStandalone(next: { [weak self] confirmed in
                guard confirmed, let self, intent.isCurrent(), self.foregroundGroupCallIntent === intent else { return }
                self.cancelPendingGroupCallJoin()
                // Joining with the microphone on asks for access before the call's audio starts; without it the call still
                // joins, muted. A grant here keeps the microphone on, as the call was started with it on; only a grant asked
                // for mid-call leaves the call muted (GroupCallMicrophoneAccessGate). A newer start (startCallDisposable)
                // supersedes a pending request.
                if unmuteByDefault && DeviceAccess.isMicrophoneAccessAuthorized() != true {
                    let (presentationData, present, openSettings) = self.getDeviceAccessData()
                    let accessEnabledSignal: Signal<Bool, NoError> = Signal { subscriber in
                        guard historyLease.permits() else { subscriber.putNext(false); subscriber.putCompletion(); return EmptyDisposable }
                        DeviceAccess.authorizeAccess(to: .microphone(.voiceCall), presentationData: presentationData, present: { c, a in
                            present(c, a)
                        }, openSettings: {
                            openSettings()
                        }, { value in
                            subscriber.putNext(value)
                            subscriber.putCompletion()
                        })
                        return EmptyDisposable
                    }
                    |> runOn(Queue.mainQueue())
                    self.startCallDisposable.set((accessEnabledSignal
                    |> deliverOnMainQueue).startStrict(next: { value in
                        createCall(value)
                    }))
                } else {
                    createCall(unmuteByDefault)
                }
            })
        }

        self.admitGroupTransition(intent, route: admittedRoute, canEndCurrent: endCurrentIfAny, begin: begin)
        return .joined
    }
}
