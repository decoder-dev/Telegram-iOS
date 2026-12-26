import Foundation
import UIKit
import TelegramPresentationData
import TelegramUIPreferences
import GlassBackgroundComponent

public func chatAccessoryHeight(lineHeight: CGFloat) -> CGFloat {
    // Two single-line labels, one point between them and eight points on either side.
    return max(52.0, 17.0 + 2.0 * ceil(lineHeight))
}

public final class ChatInputAccessoryPanelEnvironment: Equatable {
    public let fontSize: CGFloat
    public let boldText: Bool
    public let theme: PresentationTheme
    public let strings: PresentationStrings
    public let nameDisplayOrder: PresentationPersonNameOrder
    public let dateTimeFormat: PresentationDateTimeFormat
    
    public init(
        theme: PresentationTheme,
        strings: PresentationStrings,
        nameDisplayOrder: PresentationPersonNameOrder,
        dateTimeFormat: PresentationDateTimeFormat,
        fontSize: CGFloat = 14.0,
        boldText: Bool = UIAccessibility.isBoldTextEnabled
    ) {
        self.fontSize = fontSize
        self.boldText = boldText
        self.theme = theme
        self.strings = strings
        self.nameDisplayOrder = nameDisplayOrder
        self.dateTimeFormat = dateTimeFormat
    }

    public static func ==(lhs: ChatInputAccessoryPanelEnvironment, rhs: ChatInputAccessoryPanelEnvironment) -> Bool {
        if lhs.boldText != rhs.boldText || lhs.fontSize != rhs.fontSize || lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.nameDisplayOrder != rhs.nameDisplayOrder {
            return false
        }
        if lhs.dateTimeFormat != rhs.dateTimeFormat {
            return false
        }
        return true
    }
}

public final class ChatInputAccessoryPanelTransitionData {
    public let titleView: UIView
    public let textView: UIView
    public let lineView: UIView
    public let imageView: UIView?
    
    public init(titleView: UIView, textView: UIView, lineView: UIView, imageView: UIView?) {
        self.titleView = titleView
        self.textView = textView
        self.lineView = lineView
        self.imageView = imageView
    }
}

public protocol ChatInputAccessoryPanelView: UIView {
    var contentTintView: UIView { get }
    var storedFrameBeforeDismissed: CGRect? { get set }
    var transitionData: ChatInputAccessoryPanelTransitionData? { get }
}
