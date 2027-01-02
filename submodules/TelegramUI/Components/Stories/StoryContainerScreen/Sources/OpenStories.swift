import Foundation
import UIKit
import Display
import AccountContext
import SwiftSignalKit
import TelegramCore
import AvatarNode
import TelegramUIPreferences
import PresentationDataUtils

public extension StoryContainerScreen {
    // Ghost mode hides story views, but a live story is a group call: watching it joins
    // the call as the account, so its host can see the viewer. The viewer asks first
    // (StoryItemContentComponent). Only the first tap counts.
    internal static func makeBananaLiveStreamGhostAlert(context: AccountContext, completion: @escaping (Bool) -> Void) -> AlertController {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let russian = presentationData.strings.primaryComponent.languageCode.lowercased().hasPrefix("ru")
        var didAnswer = false
        return standardTextAlertController(theme: AlertControllerTheme(presentationData: presentationData), title: (russian ? "Режим призрака" : "Ghost mode"), text: (russian ? "Это прямой эфир. Автор может увидеть вас среди зрителей." : "This is a live stream. Its host may see you among the viewers."), actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
                if didAnswer {
                    return
                }
                didAnswer = true
                completion(false)
            }),
            TextAlertAction(type: .defaultAction, title: (russian ? "Смотреть" : "Watch"), action: {
                if didAnswer {
                    return
                }
                didAnswer = true
                completion(true)
            })
        ], dismissOnOutsideTap: false)
    }

    // Whether watching a live story has to be confirmed: ghost mode with story view
    // receipts off (the check `_internal_markStoryAsSeen` makes).
    internal static func bananaLiveStreamNeedsGhostConfirmation() -> Bool {
        return ForkGhostModeSettings.suppressStoryViews
    }


    /// AyuGram Ghost Mode: Alert Before Opening Story.
    /// Outside tap dismisses without opening (`dismissOnOutsideTap`).
    static func confirmGhostStoryOpenIfNeeded(context: AccountContext, controller: ViewController?, proceed: @escaping () -> Void) {
        guard context.sharedContext.immediateForkExtrasSettings.ghostAlertBeforeOpeningStory else {
            suggestGhostStoryViewsIfNeeded(context: context, controller: controller, proceed: proceed)
            return
        }
        guard let controller else {
            proceed()
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let languageCode = String(presentationData.strings.primaryComponent.languageCode.prefix(2)).lowercased()
        let title: String
        let text: String
        let openTitle: String
        if ["ru", "uk", "be"].contains(languageCode) {
            title = "Режим призрака"
            text = "Открыть историю? Просмотр может быть замечен, если не включено «Не читать истории»."
            openTitle = "Открыть"
        } else {
            title = "Ghost Mode"
            text = "Open this story? Viewing may be noticed unless Don't Read Stories is on."
            openTitle = "Open"
        }
        controller.present(standardTextAlertController(
            theme: AlertControllerTheme(presentationData: presentationData),
            title: title,
            text: text,
            actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                TextAlertAction(type: .defaultAction, title: openTitle, action: {
                    proceed()
                })
            ],
            dismissOnOutsideTap: true
        ), in: .window(.root))
    }

    /// Donutgram "ghostSuggestForStories": before a story opens while its views are still sent, offer to turn on
    /// Don't Read Stories. "Yes" hides the view before the viewer opens (the engine flag is set at once, the stored
    /// setting follows); "No" opens as usual. Only the first tap counts, so a fading alert cannot open two viewers.
    private static func suggestGhostStoryViewsIfNeeded(context: AccountContext, controller: ViewController?, proceed: @escaping () -> Void) {
        guard context.sharedContext.immediateForkExtrasSettings.ghostSuggestForStories, !ForkGhostModeSettings.suppressStoryViews, let controller else {
            proceed()
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let languageCode = String(presentationData.strings.primaryComponent.languageCode.prefix(2)).lowercased()
        let russian = ["ru", "uk", "be"].contains(languageCode)
        var didAnswer = false
        controller.present(standardTextAlertController(
            theme: AlertControllerTheme(presentationData: presentationData),
            title: russian ? "Режим призрака" : "Ghost Mode",
            text: russian ? "Включить «Не читать истории» перед просмотром?" : "Turn on Don't Read Stories before viewing?",
            actions: [
                TextAlertAction(type: .genericAction, title: russian ? "Нет" : "No", action: {
                    if didAnswer {
                        return
                    }
                    didAnswer = true
                    proceed()
                }),
                TextAlertAction(type: .defaultAction, title: russian ? "Да" : "Yes", action: {
                    if didAnswer {
                        return
                    }
                    didAnswer = true
                    ForkGhostModeSettings.suppressStoryViews = true
                    let _ = updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
                        var updated = current
                        updated.ghostDontReadStories = true
                        return updated
                    }).startStandalone()
                    proceed()
                })
            ],
            dismissOnOutsideTap: false
        ), in: .window(.root))
    }

    static func openArchivedStories(context: AccountContext, parentController: ViewController, avatarNode: AvatarNode, sharedProgressDisposable: MetaDisposable?) {
        confirmGhostStoryOpenIfNeeded(context: context, controller: parentController) {
            openArchivedStoriesImmediate(context: context, parentController: parentController, avatarNode: avatarNode, sharedProgressDisposable: sharedProgressDisposable)
        }
    }

    private static func openArchivedStoriesImmediate(context: AccountContext, parentController: ViewController, avatarNode: AvatarNode, sharedProgressDisposable: MetaDisposable?) {
        let storyContent = StoryContentContextImpl(context: context, isHidden: true, focusedPeerId: nil, singlePeer: false)
        let signal = storyContent.state
        |> take(1)
        |> mapToSignal { state -> Signal<Void, NoError> in
            if let slice = state.slice {
                return waitUntilStoryMediaPreloaded(context: context, peerId: slice.effectivePeer.id, storyItem: slice.item.storyItem)
                |> timeout(4.0, queue: .mainQueue(), alternate: .complete())
                |> map { _ -> Void in
                }
                |> then(.single(Void()))
            } else {
                return .single(Void())
            }
        }
        |> deliverOnMainQueue
        |> map { [weak parentController, weak avatarNode] _ -> Void in
            var transitionIn: StoryContainerScreen.TransitionIn?
            if let avatarNode {
                transitionIn = StoryContainerScreen.TransitionIn(
                    sourceView: avatarNode.view,
                    sourceRect: avatarNode.view.bounds,
                    sourceCornerRadius: avatarNode.view.bounds.width * 0.5,
                    sourceIsAvatar: false
                )
                avatarNode.isHidden = true
            }
            
            let storyContainerScreen = StoryContainerScreen(
                context: context,
                content: storyContent,
                transitionIn: transitionIn,
                transitionOut: { peerId, _ in
                    if let avatarNode {
                        let destinationView = avatarNode.view
                        return StoryContainerScreen.TransitionOut(
                            destinationView: destinationView,
                            transitionView: StoryContainerScreen.TransitionView(
                                makeView: { [weak destinationView] in
                                    let parentView = UIView()
                                    if let copyView = destinationView?.snapshotContentTree(unhide: true) {
                                        parentView.addSubview(copyView)
                                    }
                                    return parentView
                                },
                                updateView: { copyView, state, transition in
                                    guard let view = copyView.subviews.first else {
                                        return
                                    }
                                    let size = state.sourceSize.interpolate(to: state.destinationSize, amount: state.progress)
                                    transition.setPosition(view: view, position: CGPoint(x: size.width * 0.5, y: size.height * 0.5))
                                    transition.setScale(view: view, scale: size.width / state.destinationSize.width)
                                },
                                insertCloneTransitionView: nil
                            ),
                            destinationRect: destinationView.bounds,
                            destinationCornerRadius: destinationView.bounds.width * 0.5,
                            destinationIsAvatar: false,
                            completed: { [weak avatarNode] in
                                guard let avatarNode else {
                                    return
                                }
                                avatarNode.isHidden = false
                            }
                        )
                    } else {
                        return nil
                    }
                }
            )
            parentController?.push(storyContainerScreen)
        }
        |> ignoreValues
        
        let disposable = avatarNode.pushLoadingStatus(signal: signal)
        if let sharedProgressDisposable {
            sharedProgressDisposable.set(disposable)
        }
    }
    
    static func openPeerStories(context: AccountContext, peerId: EnginePeer.Id, parentController: ViewController, avatarNode: AvatarNode?, sharedProgressDisposable: MetaDisposable? = nil) {
        return openPeerStoriesCustom(
            context: context,
            peerId: peerId,
            isHidden: false,
            singlePeer: true,
            parentController: parentController,
            transitionIn: { [weak avatarNode] in
                if let avatarNode {
                    let transitionIn = StoryContainerScreen.TransitionIn(
                        sourceView: avatarNode.view,
                        sourceRect: avatarNode.view.bounds,
                        sourceCornerRadius: avatarNode.view.bounds.width * 0.5,
                        sourceIsAvatar: false
                    )
                    avatarNode.isHidden = true
                    return transitionIn
                } else {
                    return nil
                }
            },
            transitionOut: { [weak avatarNode] _ in
                if let avatarNode {
                    let destinationView = avatarNode.view
                    return StoryContainerScreen.TransitionOut(
                        destinationView: destinationView,
                        transitionView: StoryContainerScreen.TransitionView(
                            makeView: { [weak destinationView] in
                                let parentView = UIView()
                                if let copyView = destinationView?.snapshotContentTree(unhide: true) {
                                    parentView.addSubview(copyView)
                                }
                                return parentView
                            },
                            updateView: { copyView, state, transition in
                                guard let view = copyView.subviews.first else {
                                    return
                                }
                                let size = state.sourceSize.interpolate(to: state.destinationSize, amount: state.progress)
                                transition.setPosition(view: view, position: CGPoint(x: size.width * 0.5, y: size.height * 0.5))
                                transition.setScale(view: view, scale: size.width / state.destinationSize.width)
                            },
                            insertCloneTransitionView: nil
                        ),
                        destinationRect: destinationView.bounds,
                        destinationCornerRadius: destinationView.bounds.width * 0.5,
                        destinationIsAvatar: false,
                        completed: { [weak avatarNode] in
                            guard let avatarNode else {
                                return
                            }
                            avatarNode.isHidden = false
                        }
                    )
                } else {
                    return nil
                }
            },
            setFocusedItem: { _ in
            },
            setProgress: { [weak avatarNode] signal in
                guard let avatarNode else {
                    return
                }
                let disposable = avatarNode.pushLoadingStatus(signal: signal)
                if let sharedProgressDisposable {
                    sharedProgressDisposable.set(disposable)
                }
            }
        )
    }
    
    static func openPeerStoriesCustom(
        context: AccountContext,
        peerId: EnginePeer.Id,
        focusOnId: Int32? = nil,
        isHidden: Bool,
        initialOrder: [EnginePeer.Id] = [],
        singlePeer: Bool,
        skipGhostConfirm: Bool = false,
        parentController: ViewController,
        authorizePresentation: (() -> Signal<Bool, NoError>)? = nil,
        transitionIn: @escaping () -> StoryContainerScreen.TransitionIn?,
        transitionOut: @escaping (EnginePeer.Id) -> StoryContainerScreen.TransitionOut?,
        setFocusedItem: @escaping (Signal<EngineStoryId?, NoError>) -> Void,
        setProgress: @escaping (Signal<Never, NoError>) -> Void,
        completion: @escaping (StoryContainerScreen) -> Void = { _ in }
    ) {
        let start = {
            openPeerStoriesCustomImmediate(
                context: context,
                peerId: peerId,
                focusOnId: focusOnId,
                isHidden: isHidden,
                initialOrder: initialOrder,
                singlePeer: singlePeer,
                parentController: parentController,
                authorizePresentation: authorizePresentation,
                transitionIn: transitionIn,
                transitionOut: transitionOut,
                setFocusedItem: setFocusedItem,
                setProgress: setProgress,
                completion: completion
            )
        }
        let proceed = {
            if let authorizePresentation {
                let _ = (authorizePresentation() |> take(1) |> deliverOnMainQueue).startStandalone(next: { allowed in
                    if allowed { start() }
                })
            } else {
                start()
            }
        }
        if skipGhostConfirm {
            proceed()
        } else {
            confirmGhostStoryOpenIfNeeded(context: context, controller: parentController, proceed: proceed)
        }
    }

    private static func openPeerStoriesCustomImmediate(
        context: AccountContext,
        peerId: EnginePeer.Id,
        focusOnId: Int32?,
        isHidden: Bool,
        initialOrder: [EnginePeer.Id],
        singlePeer: Bool,
        parentController: ViewController,
        authorizePresentation: (() -> Signal<Bool, NoError>)?,
        transitionIn: @escaping () -> StoryContainerScreen.TransitionIn?,
        transitionOut: @escaping (EnginePeer.Id) -> StoryContainerScreen.TransitionOut?,
        setFocusedItem: @escaping (Signal<EngineStoryId?, NoError>) -> Void,
        setProgress: @escaping (Signal<Never, NoError>) -> Void,
        completion: @escaping (StoryContainerScreen) -> Void
    ) {
        let storyContent = StoryContentContextImpl(context: context, isHidden: isHidden, focusedPeerId: peerId, focusedStoryId: focusOnId, singlePeer: singlePeer, fixedOrder: initialOrder)
        let signal = storyContent.state
        |> take(1)
        |> mapToSignal { state -> Signal<StoryContentContextState, NoError> in
            if let slice = state.slice {
                // A guarded notification is single-peer, never authorize a
                // mismatched delivered story from a different peer.
                if authorizePresentation != nil && slice.effectivePeer.id != peerId { return .complete() }
                #if DEBUG && false
                if "".isEmpty {
                    return .single(state)
                    |> delay(4.0, queue: .mainQueue())
                }
                #endif
                
                return waitUntilStoryMediaPreloaded(context: context, peerId: slice.effectivePeer.id, storyItem: slice.item.storyItem)
                |> timeout(4.0, queue: .mainQueue(), alternate: .complete())
                |> map { _ -> StoryContentContextState in
                }
                |> then(.single(state))
            } else {
                return .single(state)
            }
        }
        |> deliverOnMainQueue
        |> mapToSignal { state -> Signal<StoryContentContextState, NoError> in
            guard let authorizePresentation else { return .single(state) }
            return authorizePresentation()
            |> filter { $0 }
            |> take(1)
            |> map { _ in state }
        }
        |> map { [weak parentController] state -> Void in
            if state.slice == nil {
                return
            }
            
            let transitionIn: StoryContainerScreen.TransitionIn? = transitionIn()
            
            let storyContainerScreen = StoryContainerScreen(
                context: context,
                content: storyContent,
                transitionIn: transitionIn,
                transitionOut: { peerId, _ in
                    return transitionOut(peerId)
                }
            )
            setFocusedItem(storyContainerScreen.focusedItem)
            parentController?.push(storyContainerScreen)
            completion(storyContainerScreen)
        }
        |> ignoreValues
        
        setProgress(signal)
    }
}
