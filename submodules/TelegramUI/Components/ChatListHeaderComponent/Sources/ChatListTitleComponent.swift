import Foundation
import UIKit
import Display
import ComponentFlow
import ComponentDisplayAdapters
import TelegramPresentationData
import AccountContext
import ChatListTitleView
import NavigationBarComponent
import StoryPeerListComponent

/// The chat list's title (`ChatListTitleView`: network status, lock, emoji status) as a row-filling
/// `NavigationBarComponent` title. While the stories are collapsed into the title (`sideContentFraction` 1), it
/// stands between the bar's buttons as the story list's title does (`StoryPeerListTitleLayout`): centred while it is
/// clear of both sides, else moved toward the middle of the band between them; its text is shortened only when the
/// band is too narrow for it.
final class ChatListTitleComponent: Component {
    typealias EnvironmentType = NavigationBarTitleEnvironment

    let context: AccountContext
    let theme: PresentationTheme
    let strings: PresentationStrings
    let title: NetworkStatusTitle
    let sideContentFraction: CGFloat
    /// The fork's "centered title" option: the title takes the free space between the buttons and sits at the
    /// bar's center as far as that space allows.
    let centered: Bool
    let openStatusSetup: (UIView) -> Void
    let toggleIsLocked: () -> Void

    init(context: AccountContext, theme: PresentationTheme, strings: PresentationStrings, title: NetworkStatusTitle, sideContentFraction: CGFloat, centered: Bool = false, openStatusSetup: @escaping (UIView) -> Void, toggleIsLocked: @escaping () -> Void) {
        self.context = context
        self.theme = theme
        self.strings = strings
        self.title = title
        self.sideContentFraction = sideContentFraction
        self.centered = centered
        self.openStatusSetup = openStatusSetup
        self.toggleIsLocked = toggleIsLocked
    }

    static func ==(lhs: ChatListTitleComponent, rhs: ChatListTitleComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.title != rhs.title {
            return false
        }
        if lhs.sideContentFraction != rhs.sideContentFraction {
            return false
        }
        if lhs.centered != rhs.centered {
            return false
        }
        return true
    }

    final class View: UIView {
        private(set) var titleView: ChatListTitleView?
        private var component: ChatListTitleComponent?

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard let titleView = self.titleView else {
                return nil
            }
            return titleView.hitTest(self.convert(point, to: titleView), with: event)
        }

        func update(component: ChatListTitleComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<NavigationBarTitleEnvironment>, transition: ComponentTransition) -> CGSize {
            self.component = component
            let titleEnvironment = environment[NavigationBarTitleEnvironment.self].value
            let leftButtonsExtent = titleEnvironment.leftButtonsExtent
            let rightButtonsExtent = titleEnvironment.rightButtonsExtent

            var titleTransition: ComponentTransition = UIAccessibility.isReduceMotionEnabled ? .immediate : transition
            let titleView: ChatListTitleView
            if let current = self.titleView {
                titleView = current
            } else {
                titleTransition = .immediate
                titleView = ChatListTitleView(context: component.context, theme: component.theme, strings: component.strings, animationCache: component.context.animationCache, animationRenderer: component.context.animationRenderer)
                titleView.manualLayout = true
                self.titleView = titleView
                self.addSubview(titleView)
            }

            titleView.requestUpdate = { [weak state] _ in
                state?.updated(transition: .immediate, isLocal: true)
            }
            titleView.theme = component.theme
            titleView.strings = component.strings
            let previous = titleView.title
            if (previous.activity || component.title.activity), previous.text != component.title.text || previous.activity != component.title.activity {
                // Lay out the new text and spinner together before fading between the two layouts.
                titleTransition = .immediate
                titleView.layer.removeAnimation(forKey: "networkStatus")
                if titleView.window != nil && !previous.text.isEmpty && !UIAccessibility.isReduceMotionEnabled {
                    let fade = CATransition()
                    fade.type = .fade
                    fade.duration = 0.15
                    titleView.layer.add(fade, forKey: "networkStatus")
                }
            }
            titleView.setTitle(component.title, animated: false)
            // Centered: the title gets the free space between the buttons rather than a box mirrored from the wider side.
            let titleAreaMinX = leftButtonsExtent + 8.0
            let titleContentSize = component.centered ? CGSize(width: max(1.0, availableSize.width - rightButtonsExtent - 8.0 - titleAreaMinX), height: availableSize.height) : availableSize
            let rightEdge = availableSize.width - rightButtonsExtent
            let bandWidth = StoryPeerListTitleLayout.availableContentWidth(minX: leftButtonsExtent, maxX: rightEdge)
            let titleContentRect = titleView.updateLayoutInternal(size: titleContentSize, maxContentWidth: max(1.0, bandWidth), transition: titleTransition.containedViewLayoutTransition, centerTitle: component.centered)

            titleView.openStatusSetup = { [weak self] sourceView in
                guard let self else {
                    return
                }
                self.component?.openStatusSetup(sourceView)
            }
            titleView.toggleIsLocked = { [weak self] in
                guard let self else {
                    return
                }
                self.component?.toggleIsLocked()
            }

            let titleOffset: CGFloat
            if component.centered {
                // Keep the title and its decorations inside the free space.
                let titleRightSpace = max(0.0, titleContentSize.width - titleContentRect.maxX)
                let titleLeftSpace = max(0.0, min(titleContentRect.minX, titleRightSpace))
                let titleAreaOffset = titleAreaMinX - floor((availableSize.width - titleContentSize.width) / 2.0)
                titleOffset = max(titleAreaOffset - titleLeftSpace, min(titleAreaOffset + titleRightSpace, 0.0))
            } else {
                // The measured rect includes the spinner. Balance the whole group when
                // Proxy, Add Story and Compose leave too little room at the centre.
                let origin = StoryPeerListTitleLayout.contentOrigin(
                    naturalOrigin: titleContentRect.minX, contentWidth: titleContentRect.width,
                    minX: leftButtonsExtent, maxX: rightEdge
                )
                titleOffset = (origin - titleContentRect.minX) * (component.title.activity ? 1.0 : component.sideContentFraction)
            }
            titleTransition.setFrame(view: titleView, frame: CGRect(origin: CGPoint(x: titleOffset + floor((availableSize.width - titleContentSize.width) / 2.0), y: floor((availableSize.height - titleContentSize.height) / 2.0)), size: titleContentSize))

            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<NavigationBarTitleEnvironment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
