import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import TelegramPresentationData
import ContextUI
import ChatPresentationInterfaceState
import ComponentFlow
import AccountContext
import AnimatedCountLabelNode

enum AttachmentButtonAction {
    case send
    case apply
    case schedule

    init(editing: Bool, scheduled: Bool) {
        self = editing ? .apply : (scheduled ? .schedule : .send)
    }

    func price(perMessage: Int64?, count: Int) -> Int64? {
        guard self != .apply, let perMessage, perMessage > 0 else { return nil }
        let total = perMessage.multipliedReportingOverflow(by: Int64(max(1, count)))
        return total.overflow ? Int64.max : total.partialValue
    }
}

final class AttachmentTextInputActionButtonsNode: ASDisplayNode, ChatSendMessageActionSheetControllerSourceSendButtonNode {
    private var strings: PresentationStrings
    private var paidAmount: Int64?
    private(set) var action: AttachmentButtonAction = .send
    private let glass: Bool
    
    let sendContainerNode: ASDisplayNode
    let backgroundNode: ASDisplayNode
    let sendButton: HighlightTrackingButtonNode
    let textNode: ImmediateAnimatedCountLabelNode
    let iconNode: ASImageNode
    
    private var theme: PresentationTheme

    var sendButtonLongPressed: ((ASDisplayNode, ContextGesture) -> Void)?
    
    private var gestureRecognizer: ContextGesture?
    private var sendButtonLongPressEnabled = false {
        didSet {
            self.gestureRecognizer?.isEnabled = self.sendButtonLongPressEnabled
        }
    }
    
    private var sendButtonPointerInteraction: PointerInteraction?
        
    private var validLayout: CGSize?
    
    init(presentationInterfaceState: ChatPresentationInterfaceState, glass: Bool, presentController: @escaping (ViewController) -> Void) {
        self.theme = presentationInterfaceState.theme
        self.strings = presentationInterfaceState.strings
        self.glass = glass
                 
        self.sendContainerNode = ASDisplayNode()
        self.sendContainerNode.layer.allowsGroupOpacity = true
        
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.backgroundColor = self.theme.chat.inputPanel.actionControlFillColor
        self.backgroundNode.clipsToBounds = true
        
        self.sendButton = HighlightTrackingButtonNode(pointerStyle: nil)
                
        self.textNode = ImmediateAnimatedCountLabelNode()
        self.textNode.isUserInteractionEnabled = false
        
        self.iconNode = ASImageNode()
        self.iconNode.displaysAsynchronously = false
        
        super.init()
        
        self.isAccessibilityElement = true
        self.accessibilityTraits = [.button, .notEnabled]
        
        self.sendButton.highligthedChanged = { [weak self] highlighted in
            if let strongSelf = self {
                if !strongSelf.sendButtonLongPressEnabled || UIAccessibility.isReduceMotionEnabled {
                    if highlighted {
                        strongSelf.sendContainerNode.layer.removeAnimation(forKey: "opacity")
                        strongSelf.sendContainerNode.alpha = 0.4
                    } else {
                        strongSelf.sendContainerNode.alpha = 1.0
                        strongSelf.sendContainerNode.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                    }
                } else {
                    if highlighted {
                        let transition: ComponentTransition = .easeInOut(duration: 0.4)
                        transition.setScale(layer: strongSelf.sendContainerNode.layer, scale: 0.75)
                    } else {
                        let transition: ComponentTransition = .easeInOut(duration: 0.25)
                        transition.setScale(layer: strongSelf.sendContainerNode.layer, scale: 1.0)
                    }
                }
            }
        }
        
        self.addSubnode(self.sendContainerNode)
        self.sendContainerNode.addSubnode(self.backgroundNode)
        self.sendContainerNode.addSubnode(self.sendButton)
        self.sendContainerNode.addSubnode(self.textNode)
        self.backgroundNode.addSubnode(self.iconNode)
    }
    
    override func didLoad() {
        super.didLoad()
        
        let gestureRecognizer = ContextGesture(target: nil, action: nil)
        gestureRecognizer.isEnabled = self.sendButtonLongPressEnabled
        self.gestureRecognizer = gestureRecognizer
        self.sendButton.view.addGestureRecognizer(gestureRecognizer)
        gestureRecognizer.activated = { [weak self] recognizer, _ in
            guard let strongSelf = self else {
                return
            }
            if strongSelf.action == .send && strongSelf.isUserInteractionEnabled {
                strongSelf.sendButtonLongPressed?(strongSelf, recognizer)
            }
        }
        
        self.sendButtonPointerInteraction = PointerInteraction(view: self.sendButton.view, customInteractionView: self.backgroundNode.view, style: .lift)
    }
    
    func updateAction(_ action: AttachmentButtonAction, theme: PresentationTheme) {
        self.action = action
        self.sendButtonLongPressEnabled = action == .send
        let image: UIImage?
        switch action {
        case .apply:
            image = PresentationResourcesChat.chatInputPanelApplyIconImage(theme)
        case .schedule:
            image = PresentationResourcesChat.chatInputPanelScheduleIconImage(theme)
        case .send:
            image = PresentationResourcesChat.chatInputPanelSendIconImage(theme)
        }
        // The attachment button has a solid fill even when the chat uses gradient bubbles.
        self.iconNode.image = generateTintedImage(image: image, color: theme.chat.inputPanel.actionControlForegroundColor)
    }
    
    func updateTheme(theme: PresentationTheme, wallpaper: TelegramWallpaper) {
        self.theme = theme
        self.backgroundNode.backgroundColor = theme.chat.inputPanel.actionControlFillColor
    }
    
    private var absoluteRect: (CGRect, CGSize)?
    func updateAbsoluteRect(_ rect: CGRect, within containerSize: CGSize, transition: ContainedViewLayoutTransition) {
        self.absoluteRect = (rect, containerSize)
    }
    
    public func animateIn(transition: ContainedViewLayoutTransition) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        transition.animatePositionAdditive(layer: self.iconNode.layer, offset: CGPoint(x: -22.0, y: 18.0))
    }
    
    private var actionFontSize: CGFloat = 17.0

    private var actionLabel: String {
        switch self.action {
        case .apply: return self.strings.Common_Done
        case .schedule: return self.strings.Conversation_SendMessage_ScheduleMessage
        case .send: return self.strings.MediaPicker_Send
        }
    }

    private var buttonText: String {
        return self.paidAmount.map { "⭐️\($0)" } ?? self.actionLabel
    }
    
    func updateLayout(size: CGSize, transition: ContainedViewLayoutTransition, minimized: Bool, paidAmount: Int64?, interfaceState: ChatPresentationInterfaceState) -> CGSize {
        self.validLayout = size
        self.strings = interfaceState.strings
        self.paidAmount = paidAmount
        self.updateAccessibility()
        let text = self.buttonText
        
        let height: CGFloat = self.glass ? 34.0 : 33.0
        
        let width: CGFloat
        
        let actionFontSize = max(5.0, interfaceState.fontSize.baseDisplaySize)
        self.actionFontSize = actionFontSize
        
        var titleOffset: CGFloat = 0.0
        var segments: [AnimatedCountLabelNode.Segment] = []
        var buttonInset: CGFloat = 18.0
        if paidAmount != nil {
            let font = Font.with(size: actionFontSize, design: .round, weight: .semibold, traits: .monospacedNumbers)
            let badgeString = NSMutableAttributedString(string: "⭐️ ", font: font, textColor: interfaceState.theme.chat.inputPanel.actionControlForegroundColor)
            if let range = badgeString.string.range(of: "⭐️"), let star = PresentationResourcesChat.chatPlaceholderStarIcon(interfaceState.theme) {
                badgeString.addAttribute(.attachment, value: star, range: NSRange(range, in: badgeString.string))
                badgeString.addAttribute(.baselineOffset, value: 1.0, range: NSRange(range, in: badgeString.string))
            }
            segments.append(.text(0, badgeString))
            for char in text {
                if let intValue = Int(String(char)) {
                    segments.append(.number(intValue, NSAttributedString(string: String(char), font: font, textColor: interfaceState.theme.chat.inputPanel.actionControlForegroundColor)))
                }
            }
            titleOffset -= 2.0
            buttonInset = 14.0
            self.iconNode.isHidden = true
        } else {
            segments.append(.text(0, NSAttributedString(string: text, font: Font.semibold(actionFontSize), textColor: interfaceState.theme.chat.inputPanel.actionControlForegroundColor)))
            self.iconNode.isHidden = !minimized
        }
        self.textNode.segments = segments
        
        let textSize = self.textNode.updateLayout(size: CGSize(width: 100.0, height: 100.0), animated: transition.isAnimated && !UIAccessibility.isReduceMotionEnabled)
        if minimized {
            width = self.glass ? 51.0 : 53.0
        } else {
            width = textSize.width + buttonInset * 2.0
        }
        
        let buttonSize = CGSize(width: width, height: size.height)
        
        transition.updateFrame(node: self.textNode, frame: CGRect(origin: CGPoint(x: floorToScreenPixels((width - textSize.width) / 2.0) + titleOffset, y: floorToScreenPixels((buttonSize.height - textSize.height) / 2.0)), size: textSize))
        transition.updateAlpha(node: self.textNode, alpha: minimized ? 0.0 : 1.0)
        
        transition.updateFrame(layer: self.sendButton.layer, frame: CGRect(origin: CGPoint(), size: buttonSize))
        transition.updateFrame(node: self.sendContainerNode, frame: CGRect(origin: CGPoint(), size: buttonSize))
        
        let backgroundSize = CGSize(width: width - 11.0, height: height)
        transition.updateFrame(node: self.backgroundNode, frame: CGRect(origin: CGPoint(x: floorToScreenPixels((width - backgroundSize.width) / 2.0), y: floorToScreenPixels((size.height - backgroundSize.height) / 2.0)), size: backgroundSize))
        self.backgroundNode.cornerRadius = min(12.0, backgroundSize.height / 2.0)
        
        if let iconSize = self.iconNode.image?.size {
            transition.updateFrame(node: self.iconNode, frame: CGRect(origin: CGPoint(x: floorToScreenPixels((backgroundSize.width - iconSize.width) / 2.0), y: floorToScreenPixels((backgroundSize.height - iconSize.height) / 2.0)), size: iconSize))
        }
        
        return buttonSize
    }
    
    func updateAccessibility() {
        self.accessibilityTraits = self.isUserInteractionEnabled ? .button : [.button, .notEnabled]
        self.accessibilityLabel = self.actionLabel
        self.accessibilityValue = self.paidAmount.map { amount in
            if let count = Int32(exactly: amount) {
                return self.strings.Stars_Purchase_Stars(count)
            }
            return self.buttonText
        }
        self.accessibilityHint = nil
    }
    
    func makeCustomContents() -> UIView? {
        if !self.textNode.alpha.isZero {
            let textView = ImmediateTextView()
            textView.attributedText = NSAttributedString(string: self.buttonText, font: Font.semibold(self.actionFontSize), textColor: self.theme.chat.inputPanel.actionControlForegroundColor)
            let textSize = textView.updateLayout(CGSize(width: 100.0, height: 100.0))
            let _ = textSize
            textView.frame = self.textNode.frame
            return textView
        }
        return nil
    }
}
