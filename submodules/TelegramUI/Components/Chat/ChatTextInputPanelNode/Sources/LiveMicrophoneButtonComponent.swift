import Foundation
import UIKit
import Display
import TelegramPresentationData
import ComponentFlow
import GlassBackgroundComponent
import SwiftSignalKit
import VideoChatMicButtonComponent
import AccountContext

final class LiveMicrophoneButtonComponent: Component {
    let theme: PresentationTheme
    let strings: PresentationStrings
    let fontSize: CGFloat
    let call: AnyObject?
    
    init(
        theme: PresentationTheme,
        strings: PresentationStrings,
        fontSize: CGFloat,
        call: AnyObject?
    ) {
        self.theme = theme
        self.strings = strings
        self.fontSize = fontSize
        self.call = call
    }
    
    static func ==(lhs: LiveMicrophoneButtonComponent, rhs: LiveMicrophoneButtonComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.fontSize != rhs.fontSize {
            return false
        }
        if lhs.call !== rhs.call {
            return false
        }
        return true
    }
    
    final class View: UIView {
        private var button = ComponentView<Empty>()
        
        private var component: LiveMicrophoneButtonComponent?
        private weak var state: EmptyComponentState?
        private var isUpdating: Bool = false
        
        private var callStateDisposable: Disposable?
        private var callGeneration = 0
        private var callState: PresentationGroupCallState?
        private var isPushToTalkActive: Bool = false
        
        override init(frame: CGRect) {
            super.init(frame: frame)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            self.callStateDisposable?.dispose()
        }
        
        func update(component: LiveMicrophoneButtonComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer { self.isUpdating = false }
            let previousCall = self.component?.call
            let changedCall = previousCall !== component.call
            self.component = component
            self.state = state
            if changedCall {
                self.callGeneration += 1
                self.callStateDisposable?.dispose()
                self.callStateDisposable = nil
                if self.isPushToTalkActive, let call = previousCall as? PresentationGroupCall {
                    call.setIsMuted(action: .muted(isPushToTalkActive: false))
                }
                self.callState = nil
                self.isPushToTalkActive = false
                // Never carry a held microphone gesture into another call.
                self.button.view?.removeFromSuperview()
                self.button = ComponentView<Empty>()
            }
            let generation = self.callGeneration
            if self.callStateDisposable == nil, let call = component.call as? PresentationGroupCall {
                self.callStateDisposable = (call.state
                |> deliverOnMainQueue).startStrict(next: { [weak self] callState in
                    guard let self, self.callGeneration == generation, self.callState != callState else {
                        return
                    }
                    self.callState = callState
                    if callState.muteState?.canUnmute == false {
                        self.isPushToTalkActive = false
                    }
                    if !self.isUpdating {
                        self.state?.updated(transition: UIAccessibility.isReduceMotionEnabled ? .immediate : .spring(duration: 0.4))
                    }
                })
            }

            let size = CGSize(width: 40.0, height: 40.0)
            
            let micButtonContent: VideoChatMicButtonComponent.Content
            if let callState = self.callState {
                switch callState.networkState {
                case .connecting:
                    micButtonContent = .connecting
                case .connected:
                    if let mute = callState.muteState {
                        if mute.canUnmute && self.isPushToTalkActive {
                            micButtonContent = .unmuted(pushToTalk: true)
                        } else {
                            micButtonContent = .muted(forced: !mute.canUnmute)
                        }
                    } else {
                        micButtonContent = .unmuted(pushToTalk: false)
                    }
                }
            } else {
                micButtonContent = .connecting
            }
            
            let _ = self.button.update(
                transition: changedCall || UIAccessibility.isReduceMotionEnabled ? .immediate : transition,
                component: AnyComponent(VideoChatMicButtonComponent(
                    call: component.call.flatMap { call -> VideoChatCall? in
                        if let call = call as? PresentationGroupCall {
                            return .group(call)
                        } else {
                            return nil
                        }
                    },
                    strings: component.strings,
                    content: micButtonContent,
                    isCollapsed: true,
                    isCompact: true,
                    fontSize: component.fontSize,
                    customIconScale: 0.45,
                    updateUnmutedStateIsPushToTalk: { [weak self] unmutedStateIsPushToTalk in
                        guard let self, self.callGeneration == generation, let component = self.component, let call = component.call as? PresentationGroupCall else {
                            return
                        }
                        if let unmutedStateIsPushToTalk {
                            guard self.callState?.muteState?.canUnmute != false else { return }
                            if unmutedStateIsPushToTalk {
                                // Without microphone access the call stays muted; the release asks for access.
                                self.isPushToTalkActive = call.isMicrophoneAccessGranted
                                call.setIsMuted(action: .muted(isPushToTalkActive: true))
                            } else {
                                call.setIsMuted(action: .unmuted)
                                self.isPushToTalkActive = false
                            }
                        } else {
                            call.setIsMuted(action: .muted(isPushToTalkActive: false))
                            self.isPushToTalkActive = false
                        }
                        self.state?.updated(transition: UIAccessibility.isReduceMotionEnabled ? .immediate : .spring(duration: 0.4))
                    },
                    raiseHand: {},
                    scheduleAction: {}
                )),
                environment: {},
                containerSize: size
            )
            if let buttonView = self.button.view {
                if buttonView.superview == nil {
                    self.addSubview(buttonView)
                }
                buttonView.frame = CGRect(origin: CGPoint(), size: size)
            }

            return size
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
