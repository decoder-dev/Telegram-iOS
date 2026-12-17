import Foundation
import UIKit
import Display
import ComponentFlow
import ComponentDisplayAdapters
import UIKitRuntimeUtils
import AppBundle

private final class ContentContainer: UIView {
    private let maskContentView: UIView
    
    init(maskContentView: UIView) {
        self.maskContentView = maskContentView
        
        super.init(frame: CGRect())
    }
    
    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let result = super.hitTest(point, with: event) else {
            return nil
        }
        if result === self {
            if let gestureRecognizers = self.gestureRecognizers, !gestureRecognizers.isEmpty {
                return result
            }
            return nil
        }
        return result
    }
    
    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        
        if let subview = subview as? GlassBackgroundView.ContentView {
            self.maskContentView.addSubview(subview.tintMask)
        }
    }
    
    override func willRemoveSubview(_ subview: UIView) {
        super.willRemoveSubview(subview)
        
        if let subview = subview as? GlassBackgroundView.ContentView {
            subview.tintMask.removeFromSuperview()
        }
    }
}

/// VoiceOver: what a glass view that opts in (`listsShownContentForAccessibility`, the chat input panel's) lists itself.
/// UIKit walks a visual effect view's content view as it is, so what the glass holds but does not show is in its order:
/// the input panel's send button scaled out to 0.001 (a 0.04 pt "Send"), its faded-out accessory buttons, the hidden bot
/// "Start" button. This keeps what the ASDK collector keeps (`_ASDisplayViewAccessiblity.mm`) except its culling to the visible
/// rect (a glass chip scrolled out of view must stay reachable): shown views (not hidden, alpha at least 0.01, not
/// `accessibilityElementsHidden`), elements and clipping containers only with a visible size, in reading order (by rows
/// rather than its strict top-then-left).
private func glassAccessibilityElements(_ views: [UIView]) -> [Any] {
    var shown: [(view: UIView, frame: CGRect)] = []
    for view in views {
        if view.isHidden || view.alpha < 0.01 || view.accessibilityElementsHidden {
            continue
        }
        // In the glass view's coordinates: the content view fills it from its origin, and converting through the
        // effect view's internals does not give a usable rect while they have no size yet.
        let frame = view.frame
        if view.isAccessibilityElement || view.clipsToBounds {
            if frame.width < 1.0 || frame.height < 1.0 {
                continue
            }
        }
        shown.append((view, frame))
    }
    // Reading order: rows from the top, each from the left (lines starting at one x from the top). A view joins a row
    // when they overlap vertically by at least half the shorter height, so a field grown to several lines reads between
    // the buttons aligned to its last line.
    let byTop = shown.enumerated().sorted(by: { lhs, rhs in
        if lhs.element.frame.minY != rhs.element.frame.minY {
            return lhs.element.frame.minY < rhs.element.frame.minY
        }
        return lhs.offset < rhs.offset
    })
    var rows: [(minY: CGFloat, maxY: CGFloat, items: [(offset: Int, element: (view: UIView, frame: CGRect))])] = []
    for item in byTop {
        let frame = item.element.frame
        if let last = rows.last {
            let overlap = min(last.maxY, frame.maxY) - max(last.minY, frame.minY)
            if overlap >= 0.0 && overlap >= 0.5 * min(frame.height, last.maxY - last.minY) {
                rows[rows.count - 1] = (min(last.minY, frame.minY), max(last.maxY, frame.maxY), last.items + [item])
                continue
            }
        }
        rows.append((frame.minY, frame.maxY, [item]))
    }
    var result: [Any] = []
    for row in rows {
        result.append(contentsOf: row.items.sorted(by: { lhs, rhs in
            if lhs.element.frame.minX != rhs.element.frame.minX {
                return lhs.element.frame.minX < rhs.element.frame.minX
            }
            if lhs.element.frame.minY != rhs.element.frame.minY {
                return lhs.element.frame.minY < rhs.element.frame.minY
            }
            return lhs.offset < rhs.offset
        }).map { $0.element.view })
    }
    return result
}

public class GlassBackgroundView: UIView {
    public protocol ContentView: UIView {
        var tintMask: UIView { get }
    }
    
    open class ContentLayer: SimpleLayer {
        public var targetLayer: CALayer?
        
        override init() {
            super.init()
        }
        
        override init(layer: Any) {
            super.init(layer: layer)
        }
        
        required public init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        override public var position: CGPoint {
            get {
                return super.position
            } set(value) {
                if let targetLayer = self.targetLayer {
                    targetLayer.position = value
                }
                super.position = value
            }
        }
        
        override public var bounds: CGRect {
            get {
                return super.bounds
            } set(value) {
                if let targetLayer = self.targetLayer {
                    targetLayer.bounds = value
                }
                super.bounds = value
            }
        }
        
        override public var anchorPoint: CGPoint {
            get {
                return super.anchorPoint
            } set(value) {
                if let targetLayer = self.targetLayer {
                    targetLayer.anchorPoint = value
                }
                super.anchorPoint = value
            }
        }
        
        override public var anchorPointZ: CGFloat {
            get {
                return super.anchorPointZ
            } set(value) {
                if let targetLayer = self.targetLayer {
                    targetLayer.anchorPointZ = value
                }
                super.anchorPointZ = value
            }
        }
        
        override public var opacity: Float {
            get {
                return super.opacity
            } set(value) {
                if let targetLayer = self.targetLayer {
                    targetLayer.opacity = value
                }
                super.opacity = value
            }
        }
        
        override public var sublayerTransform: CATransform3D {
            get {
                return super.sublayerTransform
            } set(value) {
                if let targetLayer = self.targetLayer {
                    targetLayer.sublayerTransform = value
                }
                super.sublayerTransform = value
            }
        }
        
        override public var transform: CATransform3D {
            get {
                return super.transform
            } set(value) {
                if let targetLayer = self.targetLayer {
                    targetLayer.transform = value
                }
                super.transform = value
            }
        }
        
        override public func add(_ animation: CAAnimation, forKey key: String?) {
            if let targetLayer = self.targetLayer {
                targetLayer.add(animation, forKey: key)
            }
            
            super.add(animation, forKey: key)
        }
        
        override public func removeAllAnimations() {
            if let targetLayer = self.targetLayer {
                targetLayer.removeAllAnimations()
            }
            
            super.removeAllAnimations()
        }
        
        override public func removeAnimation(forKey: String) {
            if let targetLayer = self.targetLayer {
                targetLayer.removeAnimation(forKey: forKey)
            }
            
            super.removeAnimation(forKey: forKey)
        }
    }
    
    public final class ContentColorView: UIView, ContentView {
        override public static var layerClass: AnyClass {
            return ContentLayer.self
        }
        
        public let tintMask: UIView
        
        override public init(frame: CGRect) {
            self.tintMask = UIView()
            
            super.init(frame: CGRect())
            
            self.tintMask.tintColor = .black
        }
        
        required public init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
    
    public final class ContentImageView: UIImageView, ContentView {
        override public static var layerClass: AnyClass {
            return ContentLayer.self
        }
        
        private let tintImageView: UIImageView
        public var tintMask: UIView {
            return self.tintImageView
        }
        
        override public var image: UIImage? {
            didSet {
                self.tintImageView.image = self.image
            }
        }
        
        override public var tintColor: UIColor? {
            didSet {
                if self.tintColor != oldValue {
                    self.setMonochromaticEffect(tintColor: self.tintColor)
                }
            }
        }
        
        override public init(frame: CGRect) {
            self.tintImageView = UIImageView()
            
            super.init(frame: CGRect())
            
            self.tintImageView.tintColor = .black
        }
        
        override public init(image: UIImage?) {
            self.tintImageView = UIImageView()
            
            super.init(image: image)
            
            self.tintImageView.image = image
            self.tintImageView.tintColor = .black
        }
        
        override public init(image: UIImage?, highlightedImage: UIImage?) {
            self.tintImageView = UIImageView()
            
            super.init(image: image, highlightedImage: highlightedImage)
            
            self.tintImageView.image = image
            self.tintImageView.tintColor = .black
        }
        
        required public init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
    
    public struct TintColor: Equatable {
        public enum CustomStyle {
            case `default`
            case clear
        }
        
        public enum Kind: Equatable {
            case panel
            /// UIKit's own regular glass with no tint (`UIGlassEffect(style: .regular)`), as the iOS 27 tab bar
            /// uses. The custom implementation draws it as `panel`.
            case untinted
            case clear
            case custom(style: CustomStyle, color: UIColor)
        }
        
        public let kind: Kind
        public let innerColor: UIColor?
        public let innerInset: CGFloat
        
        public init(kind: Kind, innerColor: UIColor? = nil, innerInset: CGFloat = 3.0) {
            self.kind = kind
            self.innerColor = innerColor
            self.innerInset = innerInset
        }

        public func surfaceColor(isDark: Bool) -> UIColor {
            switch self.kind {
            case .panel, .untinted, .clear:
                return UIColor(white: isDark ? 0.11 : 1.0, alpha: 1.0)
            case let .custom(_, color):
                return color
            }
        }

        /// The surface tint and its style for color transitions.
        func transitionTint(isDark: Bool) -> (isClear: Bool, color: UIColor?) {
            switch self.kind {
            case .panel, .untinted:
                return (false, self.surfaceColor(isDark: isDark))
            case let .custom(style, color):
                return (style == .clear, color)
            case .clear:
                return (true, self.surfaceColor(isDark: isDark))
            }
        }

        /// The tint `fraction` of the way from `from` to `to`, as one effect: their tint colors mixed when
        /// their styles match, else `to` from halfway.
        public static func blended(from: TintColor, to: TintColor, fraction: CGFloat, isDark: Bool) -> TintColor {
            if fraction <= 0.0 {
                return from
            }
            if fraction >= 1.0 {
                return to
            }
            let start = from.transitionTint(isDark: isDark)
            let end = to.transitionTint(isDark: isDark)
            guard start.isClear == end.isClear, let startColor = start.color ?? end.color?.withAlphaComponent(0.0), let endColor = end.color ?? start.color?.withAlphaComponent(0.0) else {
                return fraction < 0.5 ? from : to
            }
            var r0: CGFloat = 0.0, g0: CGFloat = 0.0, b0: CGFloat = 0.0, a0: CGFloat = 0.0
            var r1: CGFloat = 0.0, g1: CGFloat = 0.0, b1: CGFloat = 0.0, a1: CGFloat = 0.0
            startColor.getRed(&r0, green: &g0, blue: &b0, alpha: &a0)
            endColor.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
            let color = UIColor(red: r0 + (r1 - r0) * fraction, green: g0 + (g1 - g0) * fraction, blue: b0 + (b1 - b0) * fraction, alpha: a0 + (a1 - a0) * fraction)
            return TintColor(kind: .custom(style: start.isClear ? .clear : .default, color: color), innerColor: to.innerColor, innerInset: to.innerInset)
        }
    }
    
    public struct CornerRadii: Equatable {
        public let topLeft: CGFloat
        public let topRight: CGFloat
        public let bottomLeft: CGFloat
        public let bottomRight: CGFloat

        public init(topLeft: CGFloat, topRight: CGFloat, bottomLeft: CGFloat, bottomRight: CGFloat) {
            self.topLeft = topLeft
            self.topRight = topRight
            self.bottomLeft = bottomLeft
            self.bottomRight = bottomRight
        }

        public init(radius: CGFloat) {
            self.init(topLeft: radius, topRight: radius, bottomLeft: radius, bottomRight: radius)
        }

        fileprivate func insetBy(_ value: CGFloat) -> CornerRadii {
            return CornerRadii(
                topLeft: max(0.0, self.topLeft - value),
                topRight: max(0.0, self.topRight - value),
                bottomLeft: max(0.0, self.bottomLeft - value),
                bottomRight: max(0.0, self.bottomRight - value)
            )
        }

        fileprivate var maximum: CGFloat {
            return max(max(self.topLeft, self.topRight), max(self.bottomLeft, self.bottomRight))
        }
    }

    public enum Shape: Equatable {
        case roundedRect(cornerRadius: CGFloat)
        case customRoundedRect(cornerRadii: CornerRadii)

        fileprivate func cornerRadii(for size: CGSize) -> CornerRadii {
            switch self {
            case let .roundedRect(cornerRadius):
                return GlassBackgroundView.clampedCornerRadii(size: size, cornerRadii: CornerRadii(radius: cornerRadius))
            case let .customRoundedRect(cornerRadii):
                return GlassBackgroundView.clampedCornerRadii(size: size, cornerRadii: cornerRadii)
            }
        }

        func maximumCornerRadius(for size: CGSize) -> CGFloat {
            return self.cornerRadii(for: size).maximum
        }
    }

    static func clampedCornerRadii(size: CGSize, cornerRadii: CornerRadii) -> CornerRadii {
        let size = CGSize(width: max(0.0, size.width), height: max(0.0, size.height))
        var cornerRadii = CornerRadii(
            topLeft: max(0.0, cornerRadii.topLeft),
            topRight: max(0.0, cornerRadii.topRight),
            bottomLeft: max(0.0, cornerRadii.bottomLeft),
            bottomRight: max(0.0, cornerRadii.bottomRight)
        )

        func scaleFor(edgeLength: CGFloat, _ lhs: CGFloat, _ rhs: CGFloat) -> CGFloat {
            let sum = lhs + rhs
            if sum <= edgeLength || sum.isZero {
                return 1.0
            }
            return edgeLength / sum
        }

        let scale = min(
            1.0,
            scaleFor(edgeLength: size.width, cornerRadii.topLeft, cornerRadii.topRight),
            scaleFor(edgeLength: size.width, cornerRadii.bottomLeft, cornerRadii.bottomRight),
            scaleFor(edgeLength: size.height, cornerRadii.topLeft, cornerRadii.bottomLeft),
            scaleFor(edgeLength: size.height, cornerRadii.topRight, cornerRadii.bottomRight)
        )

        if scale < 1.0 {
            cornerRadii = CornerRadii(
                topLeft: cornerRadii.topLeft * scale,
                topRight: cornerRadii.topRight * scale,
                bottomLeft: cornerRadii.bottomLeft * scale,
                bottomRight: cornerRadii.bottomRight * scale
            )
        }

        return cornerRadii
    }

    static func generateRoundedRectPath(rect: CGRect, cornerRadii: CornerRadii) -> CGPath {
        let cornerRadii = self.clampedCornerRadii(size: rect.size, cornerRadii: cornerRadii)
        let path = CGMutablePath()

        func addCorner(tangent1End: CGPoint, tangent2End: CGPoint, radius: CGFloat) {
            if radius > CGFloat.ulpOfOne {
                path.addArc(tangent1End: tangent1End, tangent2End: tangent2End, radius: radius)
            } else {
                path.addLine(to: tangent1End)
                path.addLine(to: tangent2End)
            }
        }

        path.move(to: CGPoint(x: rect.minX, y: rect.minY + cornerRadii.topLeft))
        addCorner(
            tangent1End: CGPoint(x: rect.minX, y: rect.minY),
            tangent2End: CGPoint(x: rect.minX + cornerRadii.topLeft, y: rect.minY),
            radius: cornerRadii.topLeft
        )
        path.addLine(to: CGPoint(x: rect.maxX - cornerRadii.topRight, y: rect.minY))
        addCorner(
            tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
            tangent2End: CGPoint(x: rect.maxX, y: rect.minY + cornerRadii.topRight),
            radius: cornerRadii.topRight
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cornerRadii.bottomRight))
        addCorner(
            tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
            tangent2End: CGPoint(x: rect.maxX - cornerRadii.bottomRight, y: rect.maxY),
            radius: cornerRadii.bottomRight
        )
        path.addLine(to: CGPoint(x: rect.minX + cornerRadii.bottomLeft, y: rect.maxY))
        addCorner(
            tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
            tangent2End: CGPoint(x: rect.minX, y: rect.maxY - cornerRadii.bottomLeft),
            radius: cornerRadii.bottomLeft
        )
        path.closeSubpath()

        return path
    }

    static func generateRoundedRectPath(size: CGSize, cornerRadii: CornerRadii) -> CGPath {
        return self.generateRoundedRectPath(rect: CGRect(origin: CGPoint(), size: size), cornerRadii: cornerRadii)
    }
    
    public struct Params: Equatable {
        public let shape: Shape
        public let isDark: Bool
        public let tintColor: TintColor
        public let isInteractive: Bool
        public let isVisible: Bool
        
        init(shape: Shape, isDark: Bool, tintColor: TintColor, isInteractive: Bool, isVisible: Bool) {
            self.shape = shape
            self.isDark = isDark
            self.tintColor = tintColor
            self.isInteractive = isInteractive
            self.isVisible = isVisible
        }
    }
    
    private let backgroundView = ClassicSurfaceView(frame: .zero)
    public let maskContentView = UIView()
    private let contentContainer: ContentContainer
    private var innerBackgroundView: UIView?

    public var transitionView: UIView {
        return self
    }

    /// The glass's outline in its bounds, in the shape it was last laid out with. The rounding is drawn by the native
    /// view (`layer.cornerRadius` there, not here), so a context menu that morphs out of this glass takes its outline
    /// from this.
    public var outlinePath: UIBezierPath? {
        guard let shape = self.params?.shape else {
            return nil
        }
        let bounds = self.bounds
        switch shape {
        case let .roundedRect(cornerRadius):
            return UIBezierPath(roundedRect: bounds, cornerRadius: min(cornerRadius, min(bounds.width, bounds.height) * 0.5))
        case .customRoundedRect:
            return UIBezierPath(cgPath: GlassBackgroundView.generateRoundedRectPath(rect: bounds, cornerRadii: shape.cornerRadii(for: bounds.size)))
        }
    }

    public var contentView: UIView {
        return self.contentContainer
    }

    public var nativeBlurRadius: CGFloat?
    public func renewNativeView() {
    }

    public private(set) var params: Params?

    public static let useCustomGlassImpl = true

    public override init(frame: CGRect) {
        self.contentContainer = ContentContainer(maskContentView: self.maskContentView)

        super.init(frame: frame)

        self.addSubview(self.backgroundView)
        self.addSubview(self.contentContainer)
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard self.isUserInteractionEnabled, !self.isHidden, self.alpha > 0.0 else {
            return nil
        }
        return self.contentContainer.hitTest(self.convert(point, to: self.contentContainer), with: event)
    }

    public func update(size: CGSize, cornerRadius: CGFloat, isDark: Bool, tintColor: TintColor, isInteractive: Bool = false, isVisible: Bool = true, transition: ComponentTransition) {
        let shape: Shape = .roundedRect(cornerRadius: cornerRadius)
        self.update(size: size, shape: shape, isDark: isDark, tintColor: tintColor, isInteractive: isInteractive, isVisible: isVisible, transition: transition)
    }

    public func update(size: CGSize, cornerRadii: CornerRadii, isDark: Bool, tintColor: TintColor, isInteractive: Bool = false, isVisible: Bool = true, transition: ComponentTransition) {
        let shape: Shape = .customRoundedRect(cornerRadii: cornerRadii)
        self.update(size: size, shape: shape, isDark: isDark, tintColor: tintColor, isInteractive: isInteractive, isVisible: isVisible, transition: transition)
    }

    func update(size: CGSize, shape: Shape, isDark: Bool, tintColor: TintColor, isInteractive: Bool = false, isVisible: Bool = true, transition: ComponentTransition) {
        let frame = CGRect(origin: CGPoint(), size: size)
        self.backgroundView.update(size: size, shape: shape, transition: transition)
        transition.setFrame(view: self.backgroundView, frame: frame)
        transition.setBackgroundColor(view: self.backgroundView, color: tintColor.surfaceColor(isDark: isDark))
        transition.setAlpha(view: self.backgroundView, alpha: isVisible ? 1.0 : 0.0)

        if let innerColor = tintColor.innerColor {
            let innerBackgroundFrame = CGRect(origin: CGPoint(), size: size).insetBy(dx: tintColor.innerInset, dy: tintColor.innerInset)
            let innerBackgroundRadius = min(innerBackgroundFrame.width, innerBackgroundFrame.height) * 0.5
            
            let innerBackgroundView: UIView
            var innerBackgroundTransition = transition
            var animateIn = false
            if let current = self.innerBackgroundView {
                innerBackgroundView = current
            } else {
                innerBackgroundView = UIView()
                innerBackgroundTransition = innerBackgroundTransition.withAnimation(.none)
                self.innerBackgroundView = innerBackgroundView
                self.contentView.insertSubview(innerBackgroundView, at: 0)
                
                innerBackgroundView.frame = innerBackgroundFrame
                innerBackgroundView.layer.cornerRadius = innerBackgroundRadius
                animateIn = true
            }
            
            innerBackgroundView.backgroundColor = innerColor
            innerBackgroundTransition.setFrame(view: innerBackgroundView, frame: innerBackgroundFrame)
            innerBackgroundTransition.setCornerRadius(layer: innerBackgroundView.layer, cornerRadius: innerBackgroundRadius)
            
            if animateIn {
                transition.animateAlpha(view: innerBackgroundView, from: 0.0, to: 1.0)
                transition.animateScale(view: innerBackgroundView, from: 0.001, to: 1.0)
            }
        } else if let innerBackgroundView = self.innerBackgroundView {
            self.innerBackgroundView = nil
            
            transition.setAlpha(view: innerBackgroundView, alpha: 0.0, completion: { [weak innerBackgroundView] _ in
                innerBackgroundView?.removeFromSuperview()
            })
            transition.setScale(view: innerBackgroundView, scale: 0.001)
            
            innerBackgroundView.removeFromSuperview()
        }
        
        self.params = Params(shape: shape, isDark: isDark, tintColor: tintColor, isInteractive: isInteractive, isVisible: isVisible)
        transition.setFrame(view: self.maskContentView, frame: frame)
        transition.setFrame(view: self.contentContainer, frame: frame)
    }

    public static var morphBlurRadius: CGFloat? {
        get {
            let value = EffectSettingsContainerView.morphGlassBlurRadius
            return value > 0.0 ? CGFloat(value) : nil
        }
        set {
            EffectSettingsContainerView.morphGlassBlurRadius = Double(newValue ?? 0.0)
        }
    }
}

public final class GlassBackgroundContainerView: UIView {
    public let contentView = UIView()
    public let spacing: CGFloat
    public static let mergesShapes = false

    public init(spacing: CGFloat = 7.0) {
        self.spacing = spacing

        super.init(frame: CGRect())

        self.addSubview(self.contentView)
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)

        if subview !== self.contentView {
            assertionFailure()
        }
    }

    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.alpha.isZero {
            return nil
        }
        if self.isHidden {
            return nil
        }
        if !self.isUserInteractionEnabled {
            return nil
        }
        for view in self.contentView.subviews.reversed() {
            if let result = view.hitTest(self.convert(point, to: view), with: event), result.isUserInteractionEnabled {
                
                #if DEBUG
                func findMatrix(layer: CALayer) -> AnyObject? {
                    for filter in layer.filters ?? [] {
                        if "\(filter)".contains("vibrantColorMatrix") {
                            return filter as AnyObject
                        }
                    }
                    
                    for sublayer in layer.sublayers ?? [] {
                        if let result = findMatrix(layer: sublayer) {
                            return result
                        }
                    }
                    return nil
                }
                
                /*if let filter = findMatrix(layer: self.layer) as? NSObject {
                    var matrix: [Float32] = .init(repeating: 0, count: 20)
                    let matrixValues = filter.value(forKey: "inputColorMatrix") as! NSValue
                    matrixValues.getValue(&matrix, size: 4 * 20)
                    assert(true)
                }*/
                #endif
                
                return result
            }
        }
        
        guard let result = self.contentView.hitTest(point, with: event) else {
            return nil
        }
        
        if result === self.contentView {
            return nil
        }
        
        return result
    }
    
    public var nativeBlurRadius: CGFloat?

    public func update(size: CGSize, isDark: Bool, transition: ComponentTransition) {
        transition.setFrame(view: self.contentView, frame: CGRect(origin: CGPoint(), size: size))
    }

    public func readaptToBackdrop() {
    }

}

private extension CGContext {
    func addBadgePath(in rect: CGRect) {
        saveGState()
        translateBy(x: rect.minX, y: rect.minY)
        scaleBy(x: rect.width / 78.0, y: rect.height / 78.0)
        
        // M 0 39
        move(to: CGPoint(x: 0, y: 39))
        
        // C 0 17.4609 17.4609 0 39 0
        addCurve(to: CGPoint(x: 39, y: 0),
                 control1: CGPoint(x: 0,       y: 17.4609),
                 control2: CGPoint(x: 17.4609, y: 0))
        
        // H 42
        addLine(to: CGPoint(x: 42, y: 0))
        
        // C 61.8823 0 78 16.1177 78 36
        addCurve(to: CGPoint(x: 78, y: 36),
                 control1: CGPoint(x: 61.8823, y: 0),
                 control2: CGPoint(x: 78,      y: 16.1177))
        
        // V 39
        addLine(to: CGPoint(x: 78, y: 39))
        
        // C 78 60.5391 60.5391 78 39 78
        addCurve(to: CGPoint(x: 39, y: 78),
                 control1: CGPoint(x: 78,      y: 60.5391),
                 control2: CGPoint(x: 60.5391, y: 78))
        
        // H 36
        addLine(to: CGPoint(x: 36, y: 78))
        
        // C 16.1177 78 0 61.8823 0 42
        addCurve(to: CGPoint(x: 0, y: 42),
                 control1: CGPoint(x: 16.1177, y: 78),
                 control2: CGPoint(x: 0,       y: 61.8823))
        
        // V 39 / Z
        addLine(to: CGPoint(x: 0, y: 39))
        closePath()
        
        restoreGState()
    }
}

public final class GlassBackgroundComponent: Component {
    private let size: CGSize
    private let shape: GlassBackgroundView.Shape
    private let isDark: Bool
    private let tintColor: GlassBackgroundView.TintColor
    private let isInteractive: Bool
    private let isVisible: Bool
    
    public init(
        size: CGSize,
        cornerRadius: CGFloat,
        isDark: Bool,
        tintColor: GlassBackgroundView.TintColor,
        isInteractive: Bool = false,
        isVisible: Bool = true
    ) {
        self.size = size
        self.shape = .roundedRect(cornerRadius: cornerRadius)
        self.isDark = isDark
        self.tintColor = tintColor
        self.isInteractive = isInteractive
        self.isVisible = isVisible
    }

    public init(
        size: CGSize,
        cornerRadii: GlassBackgroundView.CornerRadii,
        isDark: Bool,
        tintColor: GlassBackgroundView.TintColor,
        isInteractive: Bool = false,
        isVisible: Bool = true
    ) {
        self.size = size
        self.shape = .customRoundedRect(cornerRadii: cornerRadii)
        self.isDark = isDark
        self.tintColor = tintColor
        self.isInteractive = isInteractive
        self.isVisible = isVisible
    }
    
    public static func == (lhs: GlassBackgroundComponent, rhs: GlassBackgroundComponent) -> Bool {
        if lhs.size != rhs.size {
            return false
        }
        if lhs.shape != rhs.shape {
            return false
        }
        if lhs.isDark != rhs.isDark {
            return false
        }
        if lhs.tintColor != rhs.tintColor {
            return false
        }
        if lhs.isInteractive != rhs.isInteractive {
            return false
        }
        if lhs.isVisible != rhs.isVisible {
            return false
        }
        return true
    }
    
    public final class View: GlassBackgroundView {
        func update(component: GlassBackgroundComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.update(size: component.size, shape: component.shape, isDark: component.isDark, tintColor: component.tintColor, isInteractive: component.isInteractive, isVisible: component.isVisible, transition: transition)
            
            return component.size
        }
    }
    
    public func makeView() -> View {
        return View()
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

public final class GlassContextExtractableContainer: UIView, ContextExtractableContainer {
    /// Target the native effect itself so UIKit includes the source backdrop in a morph.
    public var transitionView: UIView {
        return self.glassView.transitionView
    }

    private struct NormalParams {
        let size: CGSize
        let cornerRadius: CGFloat
        /// The bottom corners' own radius (a capsule whose bottom button is a rounded square), nil: `cornerRadius`.
        var bottomCornerRadius: CGFloat?
        let isDark: Bool
        let tintColor: GlassBackgroundView.TintColor
        let isInteractive: Bool
        let isVisible: Bool
        
        init(size: CGSize, cornerRadius: CGFloat, isDark: Bool, tintColor: GlassBackgroundView.TintColor, isInteractive: Bool, isVisible: Bool) {
            self.size = size
            self.cornerRadius = cornerRadius
            self.isDark = isDark
            self.tintColor = tintColor
            self.isInteractive = isInteractive
            self.isVisible = isVisible
        }
    }
    
    public let extractableContentView: UIView
    public let normalContentView: UIView
    
    public var contentView: UIView {
        return self.normalContentView
    }
    
    public var normalState: NormalState {
        guard let normalParams = self.normalParams else {
            return NormalState(
                size: CGSize(),
                cornerRadius: 0.0
            )
        }
        return NormalState(
            size: normalParams.size,
            cornerRadius: normalParams.cornerRadius
        )
    }
    
    private let glassView: GlassBackgroundView

    public var nativeBlurRadius: CGFloat? {
        get {
            return self.glassView.nativeBlurRadius
        }
        set {
            self.glassView.nativeBlurRadius = newValue
        }
    }
    /// The tint the glass was last given.
    public var glassTintColor: GlassBackgroundView.TintColor? {
        return self.normalParams?.tintColor
    }
    /// Whether the glass view is lent out (`lendGlass`).
    public private(set) var isGlassLent = false
    private var glassFrameBeforeLending = CGRect()
    
    private var state: State = .normal
    private var normalParams: NormalParams?
    
    override public init(frame: CGRect) {
        self.extractableContentView = UIView()
        self.glassView = GlassBackgroundView()
        self.normalContentView = SparseContainerView()
        
        super.init(frame: frame)
        
        self.glassView.contentView.addSubview(self.normalContentView)
        self.extractableContentView.addSubview(self.glassView)
        self.addSubview(self.extractableContentView)
    }
    
    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if !self.isUserInteractionEnabled {
            return nil
        }
        if self.isHidden {
            return nil
        }
        if self.alpha == 0.0 {
            return nil
        }
        switch self.state {
        case .normal:
            if let result = self.normalContentView.hitTest(self.convert(point, to: self.normalContentView), with: event) {
                return result
            }
        case .extracted:
            break
        }
        
        return nil
    }
    
    /// The glass view, its content (the items) included, lent to another container while it merges with a neighbour's
    /// (the navigation bar's in-place merge): it leaves this view's hierarchy until `reclaimGlass()`. Updates still
    /// reach it; the borrower places it. Hit testing still finds the content (`normalContentView`).
    public func lendGlass() -> UIView {
        if !self.isGlassLent {
            self.isGlassLent = true
            self.glassFrameBeforeLending = self.glassView.frame
        }
        return self.glassView
    }

    /// Ends UIKit's press on the glass by putting a new effect view in place of the one it is drawn on
    /// (`GlassBackgroundView.renewNativeView`). Not while a context menu has the container extracted: the menu morphs the
    /// effect view it took.
    public func renewGlass() {
        guard case .normal = self.state else {
            return
        }
        self.glassView.renewNativeView()
    }

    /// Takes the lent glass view back, where it was.
    public func reclaimGlass() {
        guard self.isGlassLent else {
            return
        }
        self.isGlassLent = false
        self.glassView.transform = .identity
        self.extractableContentView.addSubview(self.glassView)
        self.glassView.frame = self.glassFrameBeforeLending
    }

    public func update(size: CGSize, cornerRadius: CGFloat, bottomCornerRadius: CGFloat? = nil, isDark: Bool, tintColor: GlassBackgroundView.TintColor, isInteractive: Bool = false, isVisible: Bool = true, transition: ComponentTransition) {
        var normalParams = NormalParams(size: size, cornerRadius: cornerRadius, isDark: isDark, tintColor: tintColor, isInteractive: isInteractive, isVisible: isVisible)
        normalParams.bottomCornerRadius = bottomCornerRadius
        self.normalParams = normalParams
        
        if case .normal = self.state {
            self.applyState(previousState: self.state, transition: .transition(transition.containedViewLayoutTransition), completion: nil)
        }
    }
    
    public func updateState(state: State, transition: Transition, completion: ((Bool) -> Void)?) {
        // A context menu extracts the glass where this view has it.
        self.reclaimGlass()
        let previousState = self.state
        self.state = state
        self.applyState(previousState: previousState, transition: transition, completion: completion)
    }
    
    private func updateNormalGlass(_ normalParams: NormalParams, transition: ComponentTransition) {
        if let bottomCornerRadius = normalParams.bottomCornerRadius {
            self.glassView.update(
                size: normalParams.size,
                cornerRadii: GlassBackgroundView.CornerRadii(topLeft: normalParams.cornerRadius, topRight: normalParams.cornerRadius, bottomLeft: bottomCornerRadius, bottomRight: bottomCornerRadius),
                isDark: normalParams.isDark,
                tintColor: normalParams.tintColor,
                isInteractive: normalParams.isInteractive,
                isVisible: normalParams.isVisible,
                transition: transition
            )
        } else {
            self.glassView.update(
                size: normalParams.size,
                cornerRadius: normalParams.cornerRadius,
                isDark: normalParams.isDark,
                tintColor: normalParams.tintColor,
                isInteractive: normalParams.isInteractive,
                isVisible: normalParams.isVisible,
                transition: transition
            )
        }
    }

    private func applyState(previousState: State?, transition: Transition, completion: ((Bool) -> Void)?) {
        guard let normalParams = self.normalParams else {
            completion?(true)
            return
        }
        
        let mappedTransition: ComponentTransition
        switch transition {
        case let .transition(transition):
            mappedTransition = ComponentTransition(transition)
        case let .spring(duration, stiffness, damping):
            mappedTransition = ComponentTransition(animation: .curve(duration: duration, curve: .bounce(stiffness: stiffness, damping: damping)))
        }
        
        let glassSize: CGSize
        switch self.state {
        case .normal:
            glassSize = normalParams.size
        case let .extracted(size, _, extractionState):
            switch extractionState {
            case .animatedOut:
                glassSize = normalParams.size
            case .animatedIn:
                glassSize = size
            }
        }
        let glassFrame = CGRect(origin: CGPoint(), size: glassSize)
        if self.isGlassLent {
            self.glassFrameBeforeLending = glassFrame
        } else {
            mappedTransition.setFrame(view: self.glassView, frame: glassFrame)
        }
        
        switch self.state {
        case .normal:
            mappedTransition.setAlpha(view: self.normalContentView, alpha: 1.0)
            mappedTransition.setFrame(view: self.extractableContentView, frame: CGRect(origin: CGPoint(), size: normalParams.size))
            mappedTransition.setFrame(view: self.normalContentView, frame: CGRect(origin: CGPoint(), size: normalParams.size), completion: { completed in
                completion?(completed)
            })
            
            self.updateNormalGlass(normalParams, transition: mappedTransition)
        case let .extracted(size, cornerRadius, extractionState):
            switch extractionState {
            case .animatedOut:
                mappedTransition.setAlpha(view: self.normalContentView, alpha: 1.0, completion: { completed in
                    completion?(completed)
                })
                
                self.updateNormalGlass(normalParams, transition: mappedTransition)
            case .animatedIn:
                mappedTransition.setAlpha(view: self.normalContentView, alpha: 0.0, completion: { completed in
                    completion?(completed)
                })
                
                if case let .curve(duration, curve) = mappedTransition.animation, case .spring = curve, let previousState, case let .extracted(_, previousCornerRadius, previousExtractedState) = previousState, case .animatedOut = previousExtractedState {
                    self.glassView.update(
                        size: size,
                        cornerRadius: previousCornerRadius,
                        isDark: normalParams.isDark,
                        tintColor: normalParams.tintColor,
                        isInteractive: normalParams.isInteractive,
                        isVisible: normalParams.isVisible,
                        transition: mappedTransition
                    )
                    let firstPartDuration: Double = 0.35
                    self.glassView.update(
                        size: size,
                        cornerRadius: min(size.width, size.height) * 0.5,
                        isDark: normalParams.isDark,
                        tintColor: normalParams.tintColor,
                        isInteractive: normalParams.isInteractive,
                        isVisible: normalParams.isVisible,
                        transition: .easeInOut(duration: duration * firstPartDuration)
                    )
                    DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + UIView.animationDurationFactor() * duration * firstPartDuration, execute: { [weak self] in
                        guard let self, let normalParams = self.normalParams else {
                            return
                        }
                        guard case let .extracted(newSize, newCornerRadius, newExtractionState) = self.state, newSize == size, newCornerRadius == cornerRadius, newExtractionState == extractionState else {
                            return
                        }
                        self.glassView.update(
                            size: size,
                            cornerRadius: cornerRadius,
                            isDark: normalParams.isDark,
                            tintColor: normalParams.tintColor,
                            isInteractive: normalParams.isInteractive,
                            isVisible: normalParams.isVisible,
                            transition: .spring(duration: duration * (1.0 - firstPartDuration))
                        )
                    })
                } else {
                    self.glassView.update(
                        size: size,
                        cornerRadius: cornerRadius,
                        isDark: normalParams.isDark,
                        tintColor: normalParams.tintColor,
                        isInteractive: normalParams.isInteractive,
                        isVisible: normalParams.isVisible,
                        transition: mappedTransition
                    )
                }
            }
        }
    }
}

/// Keyframes for a view whose frame is `frame(size)` at each of `sizes`, keeping its bounds origin and anchor point.
private func glassShapeKeyframes(_ view: UIView?, sizes: [CGSize], timing: NavigationKeyframeTiming, frame: (CGSize) -> CGRect) {
    guard let view else {
        return
    }
    let origin = view.bounds.origin
    let anchor = view.layer.anchorPoint
    let frames = sizes.map(frame)
    addNavigationKeyframes(to: view.layer, key: "navigationGlass.bounds", keyPath: "bounds", values: frames.map { NSValue(cgRect: CGRect(origin: origin, size: $0.size)) }, timing: timing)
    addNavigationKeyframes(to: view.layer, key: "navigationGlass.position", keyPath: "position", values: frames.map { NSValue(cgPoint: CGPoint(x: $0.minX + $0.width * anchor.x, y: $0.minY + $0.height * anchor.y)) }, timing: timing)
}

private func glassCornerRadiusKeyframes(_ view: UIView?, sizes: [CGSize], timing: NavigationKeyframeTiming, radius: (CGSize) -> CGFloat) {
    guard let view else {
        return
    }
    addNavigationKeyframes(to: view.layer, key: "navigationGlass.cornerRadius", keyPath: "cornerRadius", values: sizes.map { NSNumber(value: Float(radius($0))) }, timing: timing)
}

private func glassCornerRadiusKeyframes(_ view: UIView?, radii: [CGFloat], timing: NavigationKeyframeTiming) {
    guard let view else {
        return
    }
    addNavigationKeyframes(to: view.layer, key: "navigationGlass.cornerRadius", keyPath: "cornerRadius", values: radii.map { NSNumber(value: Float(max(0.0, $0))) }, timing: timing)
}

private func glassCornerRadiiKeyframes(_ view: UIView?, radii: [GlassBackgroundView.CornerRadii], timing: NavigationKeyframeTiming) {
    guard let view, CALayer.cornerRadiiSupported else {
        return
    }
    addNavigationKeyframes(to: view.layer, key: "navigationGlass.cornerRadii", keyPath: view.layer.cornerRadiiKeyPath, values: radii.map { Display.CornerRadii(topLeft: max(0.0, $0.topLeft), topRight: max(0.0, $0.topRight), bottomLeft: max(0.0, $0.bottomLeft), bottomRight: max(0.0, $0.bottomRight)).boxedValue }, timing: timing)
}

extension GlassBackgroundView {
    /// Changes the glass's size along `width`/`height` (animation time from `timing`'s origin; corner radius half the
    /// shorter side) on the render server. The model takes the final size, and every view the glass lays out by its size
    /// gets keyframes: Core Animation keyframes on the effect view resize native glass correctly (measured on iOS 27,
    /// docs/superpowers/specs/2026-10-14-navbar-keyframed-transitions-design.md §6 results).
    public func animateShape(width: NavigationSpringCurve, height: NavigationSpringCurve, timing: NavigationKeyframeTiming, isDark: Bool, tintColor: TintColor) {
        self.animateShape(sizes: timing.sampleTimes.map { CGSize(width: max(0.0, width.value(at: $0)), height: max(0.0, height.value(at: $0))) }, timing: timing, isDark: isDark, tintColor: tintColor)
    }

    /// The same, from a size per sample of `timing`.
    public func animateShape(sizes: [CGSize], timing: NavigationKeyframeTiming, isDark: Bool, tintColor: TintColor) {
        self.animateShape(sizes: sizes, cornerRadii: sizes.map { min($0.width, $0.height) * 0.5 }, timing: timing, isDark: isDark, tintColor: tintColor)
    }

    /// The same with a corner radius per sample (an expansion's card: a capsule while short, the screen's corners once
    /// tall).
    public func animateShape(sizes: [CGSize], cornerRadii: [CGFloat], timing: NavigationKeyframeTiming, isDark: Bool, tintColor: TintColor) {
        guard let last = sizes.last, let lastRadius = cornerRadii.last, sizes.count == cornerRadii.count else {
            return
        }
        self.update(size: last, cornerRadius: lastRadius, isDark: isDark, tintColor: tintColor, transition: .immediate)
        self.addShapeKeyframes(sizes: sizes, timing: timing, tintColor: tintColor)
        if tintColor.innerColor != nil, let innerBackgroundView = self.innerBackgroundView {
            let inset = tintColor.innerInset
            glassCornerRadiusKeyframes(innerBackgroundView, radii: cornerRadii.map { $0 - inset }, timing: timing)
        }
        glassCornerRadiusKeyframes(self.backgroundView, radii: cornerRadii, timing: timing)
    }

    /// The same with four corner radii per sample for devices with asymmetric corners.
    public func animateShape(sizes: [CGSize], cornerRadii: [CornerRadii], timing: NavigationKeyframeTiming, isDark: Bool, tintColor: TintColor) {
        guard let last = sizes.last, let lastRadii = cornerRadii.last, sizes.count == cornerRadii.count else {
            return
        }
        self.update(size: last, cornerRadii: lastRadii, isDark: isDark, tintColor: tintColor, transition: .immediate)
        self.addShapeKeyframes(sizes: sizes, timing: timing, tintColor: tintColor)
        if tintColor.innerColor != nil, let innerBackgroundView = self.innerBackgroundView {
            let inset = tintColor.innerInset
            glassCornerRadiiKeyframes(innerBackgroundView, radii: cornerRadii.map { $0.insetBy(inset) }, timing: timing)
        }
        if let surfaceMask = self.backgroundView.layer.mask as? CAShapeLayer {
            addNavigationKeyframes(to: surfaceMask, key: "navigationGlass.path", keyPath: "path", values: zip(sizes, cornerRadii).map { GlassBackgroundView.generateRoundedRectPath(size: $0.0, cornerRadii: $0.1) }, timing: timing)
        }
    }

    /// Keyframes for every view the glass lays out by its size.
    private func addShapeKeyframes(sizes: [CGSize], timing: NavigationKeyframeTiming, tintColor: TintColor) {
        let filling: (CGSize) -> CGRect = { CGRect(origin: CGPoint(), size: $0) }
        glassShapeKeyframes(self.maskContentView, sizes: sizes, timing: timing, frame: filling)
        glassShapeKeyframes(self.contentContainer, sizes: sizes, timing: timing, frame: filling)
        if tintColor.innerColor != nil, let innerBackgroundView = self.innerBackgroundView {
            let inset = tintColor.innerInset
            glassShapeKeyframes(innerBackgroundView, sizes: sizes, timing: timing, frame: { CGRect(origin: CGPoint(), size: $0).insetBy(dx: inset, dy: inset) })
        }
        glassShapeKeyframes(self.backgroundView, sizes: sizes, timing: timing, frame: filling)
    }
}

extension GlassBackgroundContainerView {
    /// Changes the container's size along `width`/`height` on the render server, as `GlassBackgroundView.animateShape`.
    public func animateSize(width: NavigationSpringCurve, height: NavigationSpringCurve, timing: NavigationKeyframeTiming, isDark: Bool) {
        let sizes = timing.sampleTimes.map { CGSize(width: max(0.0, width.value(at: $0)), height: max(0.0, height.value(at: $0))) }
        guard let last = sizes.last else {
            return
        }
        self.update(size: last, isDark: isDark, transition: .immediate)
        let filling: (CGSize) -> CGRect = { CGRect(origin: CGPoint(), size: $0) }
        glassShapeKeyframes(self.contentView, sizes: sizes, timing: timing, frame: filling)
    }
}
