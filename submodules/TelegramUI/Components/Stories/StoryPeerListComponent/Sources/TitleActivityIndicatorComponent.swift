import Foundation
import UIKit
import Display
import ComponentFlow
import ActivityIndicator

public final class TitleActivityIndicatorComponent: Component {
    let color: UIColor
    let waitingForNetwork: Bool
    
    public init(
        color: UIColor,
        waitingForNetwork: Bool = false
    ) {
        self.color = color
        self.waitingForNetwork = waitingForNetwork
    }
    
    public static func ==(lhs: TitleActivityIndicatorComponent, rhs: TitleActivityIndicatorComponent) -> Bool {
        if lhs.color != rhs.color || lhs.waitingForNetwork != rhs.waitingForNetwork {
            return false
        }
        return true
    }
    
    public final class View: UIView {
        private let offlineIcon = UIImageView(image: UIImage(systemName: "wifi.slash"))
        private let indicator = ActivityIndicator(type: .chatListStatus(.clear), speed: .regular)

        public override init(frame: CGRect) {
            super.init(frame: frame)
            self.isUserInteractionEnabled = false
            self.offlineIcon.isAccessibilityElement = false
            self.offlineIcon.contentMode = .scaleAspectFit
            self.addSubview(self.offlineIcon)
            self.addSubview(self.indicator.view)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: TitleActivityIndicatorComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let type = ActivityIndicatorType.chatListStatus(component.color)
            if self.indicator.type != type {
                self.indicator.type = type
            }
            let size = self.indicator.measure(availableSize)
            self.indicator.frame = CGRect(origin: .zero, size: size)
            if self.indicator.isHidden != component.waitingForNetwork, self.window != nil, !UIAccessibility.isReduceMotionEnabled {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.15
                self.layer.add(fade, forKey: "networkGlyph")
            }
            self.indicator.isHidden = component.waitingForNetwork
            self.offlineIcon.isHidden = !component.waitingForNetwork
            self.offlineIcon.tintColor = component.color
            self.offlineIcon.frame = self.indicator.frame
            return size
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
