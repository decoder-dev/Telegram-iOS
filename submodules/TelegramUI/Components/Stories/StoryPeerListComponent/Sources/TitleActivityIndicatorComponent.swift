import Foundation
import UIKit
import Display
import ComponentFlow
import ActivityIndicator

public final class TitleActivityIndicatorComponent: Component {
    let color: UIColor
    
    public init(
        color: UIColor
    ) {
        self.color = color
    }
    
    public static func ==(lhs: TitleActivityIndicatorComponent, rhs: TitleActivityIndicatorComponent) -> Bool {
        if lhs.color != rhs.color {
            return false
        }
        return true
    }
    
    public final class View: UIView {
        private let indicator = ActivityIndicator(type: .chatListStatus(.clear), speed: .regular)

        public override init(frame: CGRect) {
            super.init(frame: frame)
            self.isUserInteractionEnabled = false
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
