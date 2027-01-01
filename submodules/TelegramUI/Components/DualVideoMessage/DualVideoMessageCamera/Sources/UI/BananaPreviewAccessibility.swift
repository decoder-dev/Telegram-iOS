import UIKit

/// On-demand accessibility of a recorded clip. No polling, no synthetic taps, no focus-triggered actions.
@available(iOS 17.0, *)
final class BananaRecorderAXElement: UIAccessibilityElement {
    private weak var anchor: UIView?
    private let rect: () -> CGRect?
    private let title: () -> String
    private let spokenValue: (() -> String?)?
    private let enabled: () -> Bool
    private let activate: (() -> Bool)?
    private let adjust: ((Int) -> Void)?

    init(container: UIView, rect: @escaping () -> CGRect?, title: @escaping () -> String,
         value: (() -> String?)? = nil, enabled: @escaping () -> Bool,
         activate: (() -> Bool)? = nil, adjust: ((Int) -> Void)? = nil) {
        self.anchor = container
        self.rect = rect
        self.title = title
        self.spokenValue = value
        self.enabled = enabled
        self.activate = activate
        self.adjust = adjust
        super.init(accessibilityContainer: container)
        self.accessibilityTraits = adjust == nil ? .button : .adjustable
    }

    private var active: Bool {
        guard let anchor = self.anchor, let window = anchor.window, window.windowScene?.activationState == .foregroundActive,
              self.enabled() else { return false }
        var candidate: UIView? = anchor
        while let view = candidate {
            if view.isHidden || view.alpha <= 0.01 || view.accessibilityElementsHidden { return false }
            candidate = view.superview
        }
        guard let rect = self.rect() else { return false }
        let safe = window.convert(window.safeAreaLayoutGuide.layoutFrame, to: anchor)
        return !BananaPreviewControlGeometry.safeTarget(rect, inside: safe).isEmpty
    }

    override var isAccessibilityElement: Bool { get { self.active } set {} }
    override var accessibilityLabel: String? { get { self.title() } set {} }
    override var accessibilityValue: String? { get { self.spokenValue?() } set {} }

    override var accessibilityFrame: CGRect {
        get {
            guard let anchor = self.anchor, let window = anchor.window, let rect = self.rect(), self.active else { return .zero }
            let target = BananaPreviewControlGeometry.safeTarget(rect, inside: window.convert(window.safeAreaLayoutGuide.layoutFrame, to: anchor))
            return target.isEmpty ? .zero : UIAccessibility.convertToScreenCoordinates(target, in: anchor)
        }
        set {}
    }
    override func accessibilityActivate() -> Bool {
        guard self.active else { return false }
        return self.activate?() ?? false
    }
    override func accessibilityIncrement() {
        if self.active { self.adjust?(1) }
    }
    override func accessibilityDecrement() {
        if self.active { self.adjust?(-1) }
    }
}
