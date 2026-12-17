import Foundation
import TelegramCore
import TelegramVoip
import SwiftSignalKit

protocol ScreencastContext: AnyObject {
    func addExternalAudioData(data: Data)
    func stop(account: Account, reportCallId: CallId?)
    func setRTCJoinResponse(clientParams: String)
}

protocol ScreencastIPCContext: AnyObject {
    var isActive: Signal<Bool, NoError> { get }

    /// Starts the share's connection, on the engine `engineSelection` gives an in-app share (nil: the custom engine).
    func requestScreencast(engineSelection: GroupCallEngineSelection?) -> Signal<(String, UInt32), NoError>?
    func setJoinResponse(clientParams: String)
    func disableScreencast(account: Account)
    /// The call is over: ends a share still running at its source, also one that never reached a
    /// screencast instance, and stops taking its frames.
    func invalidate()
}

final class ScreencastInProcessIPCContext: ScreencastIPCContext {
    private let isConference: Bool
    private let e2eContext: ConferenceCallE2EContext?
    private let proxyServer: ProxyServerSettings?
    
    private let source: ScreencastFrameSource
    private let capturesInApp: Bool
    private var screencastCallContext: ScreencastContext?
    private let screencastCapturer: OngoingCallVideoCapturer

    var isActive: Signal<Bool, NoError> {
        return self.source.isActive
    }
    
    convenience init(basePath: String, isConference: Bool, e2eContext: ConferenceCallE2EContext?, proxyServer: ProxyServerSettings?) {
        self.init(source: IpcScreencastFrameSource(basePath: basePath + "/broadcast-coordination"), capturesInApp: false, isConference: isConference, e2eContext: e2eContext, proxyServer: proxyServer)
    }

    init(source: ScreencastFrameSource, capturesInApp: Bool, isConference: Bool, e2eContext: ConferenceCallE2EContext?, proxyServer: ProxyServerSettings?) {
        self.source = source
        self.capturesInApp = capturesInApp
        self.isConference = isConference
        self.e2eContext = e2eContext
        self.proxyServer = proxyServer
        
        let screencastCapturer = OngoingCallVideoCapturer(isCustom: true)
        self.screencastCapturer = screencastCapturer
        source.attach(sink: screencastCapturer, audioData: { [weak self] data in
            Queue.mainQueue().async {
                guard let self else {
                    return
                }
                self.screencastCallContext?.addExternalAudioData(data: data)
            }
        })
    }

    deinit {
        self.source.detach(sink: self.screencastCapturer)
    }
    
    /// The capturer the in-app capture feeds, for a call that sends the screen as its camera video
    /// (`GroupCallEngineSelection.sendsScreenAsCamera`); nil without the in-app capture.
    var inAppCaptureVideoCapturer: OngoingCallVideoCapturer? {
        return self.capturesInApp ? self.screencastCapturer : nil
    }

    /// Ends the share at its source when it went out as the camera video: there is no share connection for
    /// `disableScreencast` to stop.
    func stopSourceForScreenAsCamera() {
        self.source.stop(sink: self.screencastCapturer)
    }

    func requestScreencast(engineSelection: GroupCallEngineSelection?) -> Signal<(String, UInt32), NoError>? {
        if self.screencastCallContext == nil {
            var encryptionContext: OngoingGroupCallEncryptionContext?
            if let e2eContext = self.e2eContext {
                encryptionContext = OngoingGroupCallEncryptionContextImpl(e2eCall: e2eContext.state, channelId: 1)
            } else if self.isConference {
                // Prevent non-encrypted conference calls
                encryptionContext = OngoingGroupCallEncryptionContextImpl(e2eCall: Atomic(value: ConferenceCallE2EContext.ContextStateHolder()), channelId: 1)
            }

            let screencastCallContext = InProcessScreencastContext(
                context: OngoingGroupCallContext(
                    audioSessionActive: .single(true),
                    video: self.screencastCapturer,
                    requestMediaChannelDescriptions: { _, _ in EmptyDisposable },
                    rejoinNeeded: { },
                    outgoingAudioBitrateKbit: nil,
                    videoContentType: self.capturesInApp ? .screencastInApp : .screencast,
                    enableNoiseSuppression: false,
                    disableAudioInput: true,
                    enableSystemMute: false,
                    useReferenceImpl: engineSelection?.shareUsesReferenceEngine(capturesInApp: self.capturesInApp) ?? false,
                    prioritizeVP8: false,
                    logPath: "",
                    onMutedSpeechActivityDetected: { _ in },
                    isConference: self.isConference,
                    audioIsActiveByDefault: true,
                    isStream: false,
                    sharedAudioDevice: nil,
                    encryptionContext: encryptionContext,
                    proxyServer: self.proxyServer
                )
            )
            self.screencastCallContext = screencastCallContext
            return screencastCallContext.joinPayload
        } else {
            return nil
        }
    }
    
    func setJoinResponse(clientParams: String) {
        if let screencastCallContext = self.screencastCallContext {
            screencastCallContext.setRTCJoinResponse(clientParams: clientParams)
        }
    }
    
    func disableScreencast(account: Account) {
        if let screencastCallContext = self.screencastCallContext {
            self.screencastCallContext = nil
            screencastCallContext.stop(account: account, reportCallId: nil)

            self.source.stop(sink: self.screencastCapturer)
        }
    }

    func invalidate() {
        // Safe with nothing shared: the arbiter and the ScreenCaptureKit source stop only a running
        // share, and the extension honours the IPC source's cutoff only for this context's own
        // (random) id, which no later context has.
        self.source.stop(sink: self.screencastCapturer)
        self.source.detach(sink: self.screencastCapturer)
    }
}

final class ScreencastEmbeddedIPCContext: ScreencastIPCContext {
    private let serverContext: IpcGroupCallEmbeddedAppContext
    
    var isActive: Signal<Bool, NoError> {
        return self.serverContext.isActive
    }
    
    init(basePath: String) {
        self.serverContext = IpcGroupCallEmbeddedAppContext(basePath: basePath + "/embedded-broadcast-coordination")
    }
    
    func requestScreencast(engineSelection: GroupCallEngineSelection?) -> Signal<(String, UInt32), NoError>? {
        // The extension runs its own instance, always the custom engine.
        if let id = self.serverContext.startScreencast() {
            return self.serverContext.joinPayload
            |> filter { joinPayload -> Bool in
                return joinPayload.id == id
            }
            |> map { joinPayload -> (String, UInt32) in
                return (joinPayload.data, joinPayload.ssrc)
            }
        } else {
            return nil
        }
    }
    
    func setJoinResponse(clientParams: String) {
        self.serverContext.joinResponse = IpcGroupCallEmbeddedAppContext.JoinResponse(data: clientParams)
    }
    
    func disableScreencast(account: Account) {
        self.serverContext.stopScreencast()
    }

    func invalidate() {
        // The extension runs the instance itself; disableScreencast, called at leave, already
        // told it to stop.
    }
}

private final class InProcessScreencastContext: ScreencastContext {
    private let context: OngoingGroupCallContext
    
    var joinPayload: Signal<(String, UInt32), NoError> {
        return self.context.joinPayload
    }
    
    init(context: OngoingGroupCallContext) {
        self.context = context
    }
    
    func addExternalAudioData(data: Data) {
        self.context.addExternalAudioData(data: data)
    }
    
    func stop(account: Account, reportCallId: CallId?) {
        self.context.stop(account: account, reportCallId: reportCallId, debugLog: Promise())
    }
    
    func setRTCJoinResponse(clientParams: String) {
        self.context.setConnectionMode(.rtc, keepBroadcastConnectedIfWasEnabled: false)
        self.context.setJoinResponse(payload: clientParams)
    }
}
