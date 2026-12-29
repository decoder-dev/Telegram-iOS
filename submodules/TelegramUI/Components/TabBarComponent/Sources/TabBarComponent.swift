import Foundation
import UIKit
import Display
import TelegramPresentationData
import ComponentFlow
import ComponentDisplayAdapters
import GlassBackgroundComponent
import MultilineTextComponent
import LottieComponent
import UIKitRuntimeUtils
import BundleIconComponent
import LiquidLens
import AppBundle
import SearchBarNode
import TabSelectionRecognizer
import TabBarLayout

/// Shared by the live bar and the settings preview.
public let tabBarLayoutAnimationDuration: Double = 0.3

/// The items VoiceOver may reach: while search is active every item but the selected one is faded out.
func tabBarAccessibleItemIds<Id: Hashable>(ids: [Id], selectedId: Id?, isSearchActive: Bool) -> [Id] {
    if !isSearchActive {
        return ids
    }
    return ids.filter { $0 == selectedId }
}

/// A tapped item shows as selected at once, before its tab becomes current (the tab controller waits for the tab to be
/// ready). That override gives way when the owner's selection changes, to the tapped item or to another (a selected
/// tab was hidden), and when the item leaves the bar: kept, it holds the lens on a tab that is not current, or where
/// no item is.
func tabBarRetainedOverrideSelectedId<Id: Hashable>(override: Id?, previousSelectedId: Id?, selectedId: Id?, ids: [Id]) -> Id? {
    guard let override else {
        return nil
    }
    if previousSelectedId != selectedId || !ids.contains(override) {
        return nil
    }
    return override
}

private final class CloseAccessibilityElement: UIAccessibilityElement {
    var activate: (() -> Void)?
    
    override func accessibilityActivate() -> Bool {
        self.activate?()
        return self.activate != nil
    }
}

public final class NavigationSearchView: UIView {
    private struct Params: Equatable {
        let size: CGSize
        let theme: PresentationTheme
        let strings: PresentationStrings
        let contentFontSize: CGFloat
        let isActive: Bool
        let integrated: Bool
        let isHighlighted: Bool
        let showsIdleBackground: Bool

        init(size: CGSize, theme: PresentationTheme, strings: PresentationStrings, contentFontSize: CGFloat, isActive: Bool, integrated: Bool, isHighlighted: Bool, showsIdleBackground: Bool) {
            self.size = size
            self.theme = theme
            self.strings = strings
            self.contentFontSize = contentFontSize
            self.isActive = isActive
            self.integrated = integrated
            self.isHighlighted = isHighlighted
            self.showsIdleBackground = showsIdleBackground
        }

        static func ==(lhs: Params, rhs: Params) -> Bool {
            if lhs.size != rhs.size {
                return false
            }
            if lhs.theme !== rhs.theme {
                return false
            }
            if lhs.strings !== rhs.strings {
                return false
            }
            if lhs.contentFontSize != rhs.contentFontSize {
                return false
            }
            if lhs.integrated != rhs.integrated { return false }
            if lhs.isHighlighted != rhs.isHighlighted { return false }
            if lhs.showsIdleBackground != rhs.showsIdleBackground { return false }
            if lhs.isActive != rhs.isActive {
                return false
            }
            return true
        }
    }

    private let action: () -> Void
    private let closeAction: () -> Void

    private let backgroundView: GlassBackgroundView
    private let iconView: UIImageView
    private(set) var searchBarNode: SearchBarNode?
    
    private var close: (background: GlassBackgroundView, icon: UIImageView)?

    private var params: Params?
    
    public init(action: @escaping () -> Void, closeAction: @escaping () -> Void) {
        self.action = action
        self.closeAction = closeAction

        self.backgroundView = GlassBackgroundView()
        self.backgroundView.contentView.clipsToBounds = true
        self.iconView = UIImageView()

        super.init(frame: CGRect())

        self.addSubview(self.backgroundView)
        self.backgroundView.contentView.addSubview(self.iconView)

        self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.onTapGesture(_:))))
    }

    @objc private func onTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.action()
        }
    }
    
    @objc private func onCloseTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.closeAction()
        }
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(size: CGSize, theme: PresentationTheme, strings: PresentationStrings, contentFontSize: CGFloat, isActive: Bool, integrated: Bool = false, isHighlighted: Bool = false, showsIdleBackground: Bool = true, transition: ComponentTransition) {
        let params = Params(size: size, theme: theme, strings: strings, contentFontSize: contentFontSize, isActive: isActive, integrated: integrated, isHighlighted: isHighlighted, showsIdleBackground: showsIdleBackground)
        if self.params == params {
            return
        }
        self.params = params
        self.update(params: params, transition: transition)
    }

    override public func accessibilityActivate() -> Bool {
        if self.isAccessibilityElement {
            self.action()
            return true
        }
        return false
    }
    
    private let closeAccessibilityElement = CloseAccessibilityElement(accessibilityContainer: NSObject())
    
    override public var accessibilityElements: [Any]? {
        get {
            guard let params = self.params, params.isActive else {
                return []
            }
            var elements: [Any] = []
            if let searchBarNode = self.searchBarNode {
                elements.append(searchBarNode.view)
            }
            if let close = self.close {
                let element = self.closeAccessibilityElement
                element.accessibilityContainer = self
                element.accessibilityLabel = params.strings.Common_Close
                element.accessibilityTraits = .button
                element.accessibilityFrameInContainerSpace = self.convert(close.background.bounds, from: close.background)
                element.activate = { [weak self] in
                    self?.closeAction()
                }
                elements.append(element)
            }
            return elements
        }
        set {
        }
    }
    
    private func update(params: Params, transition: ComponentTransition) {
        // The idle button is one element; once active the search bar inside is what VoiceOver reaches.
        self.isAccessibilityElement = !params.isActive
        self.accessibilityLabel = params.strings.Common_Search
        self.accessibilityTraits = .button
        
        let backgroundSize: CGSize
        if params.isActive {
            backgroundSize = CGSize(width: params.size.width - 48.0 - 8.0, height: params.size.height)
        } else {
            backgroundSize = CGSize(width: params.size.width, height: params.size.height)
        }
        
        self.isAccessibilityElement = !params.isActive
        self.accessibilityLabel = params.strings.Common_Search
        self.accessibilityTraits = .button
        let previousBackgroundFrame = self.backgroundView.frame
        
        transition.setFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(), size: backgroundSize))
        let alphaTransition: ComponentTransition = transition.animation.isImmediate ? .immediate : .easeInOut(duration: 0.25)

        // Inside the tab bar the button uses the bar's glass. The own glass is turned off with isVisible, like other glass
        // in the app, not with alpha: iOS 26 animates glass in and out by its effect, and the icon stays in its content.
        self.backgroundView.update(size: backgroundSize, cornerRadius: backgroundSize.height * 0.5, isDark: params.theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: true, isVisible: params.isActive || (params.showsIdleBackground && !params.integrated), transition: transition)

        if self.iconView.image == nil {
            self.iconView.image = UIImage(bundleImageName: "Navigation/Search")?.withRenderingMode(.alwaysTemplate)
        }
        // Highlighted while the dragged tab selection is over the search inside the bar, like a tab under the selection.
        let iconColor: UIColor
        if params.isActive {
            iconColor = params.theme.rootController.navigationSearchBar.inputIconColor
        } else if params.isHighlighted {
            iconColor = params.theme.rootController.tabBar.selectedTextColor
        } else {
            iconColor = params.theme.chat.inputPanel.panelControlColor
        }
        transition.setTintColor(view: self.iconView, color: iconColor)
        
        if let image = self.iconView.image {
            let imageSize: CGSize
            let iconFrame: CGRect
            if params.isActive {
                let iconFraction: CGFloat = 0.8
                imageSize = CGSize(width: image.size.width * iconFraction, height: image.size.height * iconFraction)
                iconFrame = CGRect(origin: CGPoint(x: 12.0, y: floor((params.size.height - imageSize.height) * 0.5)), size: imageSize)
            } else {
                iconFrame = CGRect(origin: CGPoint(x: floor((backgroundSize.width - image.size.width) * 0.5), y: floor((params.size.height - image.size.height) * 0.5)), size: image.size)
            }
            transition.setPosition(view: self.iconView, position: iconFrame.center)
            transition.setBounds(view: self.iconView, bounds: CGRect(origin: CGPoint(), size: iconFrame.size))
        }

        if params.isActive {
            let searchBarNode: SearchBarNode
            var searchBarNodeTransition = transition
            if let current = self.searchBarNode {
                searchBarNode = current
                searchBarNode.updateThemeAndStrings(
                    theme: SearchBarNodeTheme(
                        background: .clear,
                        separator: .clear,
                        inputFill: .clear,
                        primaryText: params.theme.chat.inputPanel.panelControlColor,
                        placeholder: params.theme.chat.inputPanel.inputPlaceholderColor,
                        inputIcon: params.theme.chat.inputPanel.inputControlColor,
                        inputClear: params.theme.chat.inputPanel.panelControlColor,
                        accent: params.theme.chat.inputPanel.panelControlAccentColor,
                        keyboard: params.theme.rootController.keyboardColor
                    ),
                    presentationTheme: params.theme,
                    strings: params.strings,
                    contentFontSize: params.contentFontSize
                )
                searchBarNode.placeholderString = NSAttributedString(string: params.strings.Common_Search, font: Font.regular(params.contentFontSize), textColor: params.theme.chat.inputPanel.inputPlaceholderColor)
            } else {
                searchBarNodeTransition = searchBarNodeTransition.withAnimation(.none)
                searchBarNode = SearchBarNode(
                    theme: SearchBarNodeTheme(
                        background: .clear,
                        separator: .clear,
                        inputFill: .clear,
                        primaryText: params.theme.chat.inputPanel.panelControlColor,
                        placeholder: params.theme.chat.inputPanel.inputPlaceholderColor,
                        inputIcon: params.theme.chat.inputPanel.inputControlColor,
                        inputClear: params.theme.chat.inputPanel.panelControlColor,
                        accent: params.theme.chat.inputPanel.panelControlAccentColor,
                        keyboard: params.theme.rootController.keyboardColor
                    ),
                    presentationTheme: params.theme,
                    strings: params.strings,
                    fieldStyle: .inlineNavigation,
                    icon: .loupe,
                    forceSeparator: false,
                    displayBackground: false,
                    cancelText: nil,
                    contentFontSize: params.contentFontSize
                )
                searchBarNode.placeholderString = NSAttributedString(string: params.strings.Common_Search, font: Font.regular(params.contentFontSize), textColor: params.theme.chat.inputPanel.inputPlaceholderColor)
                self.searchBarNode = searchBarNode
                self.backgroundView.contentView.addSubview(searchBarNode.view)
                searchBarNode.view.alpha = 0.0
            }
            let searchBarFrame = CGRect(origin: CGPoint(x: 36.0, y: 0.0), size: CGSize(width: backgroundSize.width - 36.0 - 4.0, height: params.size.height))
            transition.setFrame(view: searchBarNode.view, frame: searchBarFrame)
            searchBarNode.updateLayout(boundingSize: searchBarFrame.size, leftInset: 0.0, rightInset: 0.0, transition: transition.containedViewLayoutTransition)
            alphaTransition.setAlpha(view: searchBarNode.view, alpha: 1.0)
        } else {
            if let searchBarNode = self.searchBarNode {
                self.searchBarNode = nil
                let searchBarNodeView = searchBarNode.view
                alphaTransition.setAlpha(view: searchBarNode.view, alpha: 0.0, completion: { [weak searchBarNodeView] _ in
                    searchBarNodeView?.removeFromSuperview()
                })
            }
        }
        
        if params.isActive {
            let closeFrame = CGRect(origin: CGPoint(x: params.size.width - 48.0, y: 0.0), size: CGSize(width: 48.0, height: 48.0))
            
            let close: (background: GlassBackgroundView, icon: UIImageView)
            var closeTransition = transition
            if let current = self.close {
                close = current
            } else {
                closeTransition = closeTransition.withAnimation(.none)
                close = (GlassBackgroundView(), UIImageView())
                self.close = close
                
                close.icon.image = generateImage(CGSize(width: 40.0, height: 40.0), contextGenerator: { size, context in
                    context.clear(CGRect(origin: CGPoint(), size: size))
                    
                    context.setLineWidth(2.0)
                    context.setLineCap(.round)
                    context.setStrokeColor(UIColor.white.cgColor)
                    
                    context.beginPath()
                    context.move(to: CGPoint(x: 12.0, y: 12.0))
                    context.addLine(to: CGPoint(x: size.width - 12.0, y: size.height - 12.0))
                    context.move(to: CGPoint(x: size.width - 12.0, y: 12.0))
                    context.addLine(to: CGPoint(x: 12.0, y: size.height - 12.0))
                    context.strokePath()
                })?.withRenderingMode(.alwaysTemplate)
                
                close.background.contentView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.onCloseTapGesture(_:))))
                
                close.background.contentView.addSubview(close.icon)
                self.insertSubview(close.background, at: 0)
                
                if let image = close.icon.image {
                    close.icon.frame = image.size.centered(in: CGRect(origin: CGPoint(), size: closeFrame.size))
                }
                
                close.background.frame = closeFrame.size.centered(in: previousBackgroundFrame)
                close.background.update(size: close.background.bounds.size, cornerRadius: close.background.bounds.height * 0.5, isDark: params.theme.overallDarkAppearance, tintColor: .init(kind: .untinted), isInteractive: true, transition: .immediate)
                ComponentTransition.immediate.setScale(view: close.background, scale: 0.001)
            }
            
            close.icon.tintColor = params.theme.chat.inputPanel.panelControlColor
            
            transition.setPosition(view: close.background, position: closeFrame.center)
            transition.setBounds(view: close.background, bounds: CGRect(origin: CGPoint(), size: closeFrame.size))
            transition.setScale(view: close.background, scale: 1.0)
            
            if let image = close.icon.image {
                transition.setFrame(view: close.icon, frame: image.size.centered(in: CGRect(origin: CGPoint(), size: closeFrame.size)))
            }
            
            close.background.update(size: closeFrame.size, cornerRadius: closeFrame.height * 0.5, isDark: params.theme.overallDarkAppearance, tintColor: .init(kind: .untinted), isInteractive: true, transition: closeTransition)
        } else {
            if let close = self.close {
                self.close = nil
                let closeBackground = close.background
                let closeFrame = CGSize(width: 48.0, height: 48.0).centered(in: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: params.size))
                transition.setPosition(view: closeBackground, position: closeFrame.center)
                transition.setBounds(view: closeBackground, bounds: CGRect(origin: CGPoint(), size: closeFrame.size))
                closeBackground.update(size: closeFrame.size, cornerRadius: closeFrame.height * 0.5, isDark: params.theme.overallDarkAppearance, tintColor: .init(kind: .untinted), isInteractive: true, transition: transition)
                transition.setScale(view: closeBackground, scale: 0.001, completion: { [weak closeBackground] _ in
                    closeBackground?.removeFromSuperview()
                })
            }
        }
    }
}

/// An unselected item's icon and title: UIKit's `labelColor` (iOS 27's `-[UITabBar _effectiveUnselectedLabelTintColor]`
/// with the glass's monochromatic treatment), black in light mode and white in dark.
private func tabBarUnselectedItemColor(theme: PresentationTheme) -> UIColor {
    return theme.overallDarkAppearance ? .white : .black
}

/// An item's badge as iOS 27's `_UIBarBadgeView` draws it: a 12pt medium white label in a system red capsule that
/// reaches 2pt above and below it and 4pt to its sides, at least as wide as it is tall.
private final class TabBarBadgeView: UIView {
    private let label: UILabel

    override init(frame: CGRect) {
        self.label = UILabel()
        self.label.font = Font.medium(12.0)
        self.label.textColor = .white

        super.init(frame: frame)

        self.isUserInteractionEnabled = false
        self.layer.cornerCurve = .continuous
        self.addSubview(self.label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The badge's size for `text`.
    func update(text: String, backgroundColor: UIColor, foregroundColor: UIColor, font: UIFont, maxWidth: CGFloat) -> CGSize {
        self.label.text = text
        self.label.accessibilityLabel = text
        self.label.font = font
        self.label.textAlignment = .center
        self.label.adjustsFontSizeToFitWidth = true
        self.label.minimumScaleFactor = 0.8
        if text.count > 3 && text.allSatisfy({ $0.isNumber }) && self.label.sizeThatFits(CGSize(width: 1000, height: 1000)).width + 8 > maxWidth {
            self.label.text = "999+"
        }
        // UIKit's systemRed, resolved for light and dark.
        self.backgroundColor = backgroundColor
        self.label.textColor = foregroundColor

        let labelSize = self.label.sizeThatFits(CGSize(width: 1000.0, height: 1000.0))
        let labelWidth = min(max(0.0, maxWidth - 8.0), ceilToScreenPixels(labelSize.width))
        let labelHeight = ceilToScreenPixels(labelSize.height)
        let size = CGSize(width: min(maxWidth, max(labelHeight + 4.0, labelWidth + 8.0)), height: labelHeight + 4.0)
        self.label.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - labelWidth) * 0.5), y: 2.0), size: CGSize(width: labelWidth, height: labelHeight))
        self.layer.cornerRadius = size.height * 0.5
        return size
    }
}

public final class TabBarComponent: Component {
    public final class Item: Equatable {
        public enum Content: Equatable {
            public struct CustomItem: Equatable {
                public enum Icon: Equatable {
                    case bundleIcon(name: String)
                    case animation(name: String, offset: CGPoint)
                }

                public var id: AnyHashable
                public var title: String
                public var icon: Icon
                public var badge: String?

                public init(id: AnyHashable, title: String, icon: Icon, badge: String? = nil) {
                    self.id = id
                    self.title = title
                    self.icon = icon
                    self.badge = badge
                }
            }

            case tabBarItem(UITabBarItem)
            case customItem(CustomItem)

            public static func ==(lhs: Content, rhs: Content) -> Bool {
                switch lhs {
                case let .tabBarItem(lhsTabBarItem):
                    if case let .tabBarItem(rhsTabBarItem) = rhs {
                        return lhsTabBarItem === rhsTabBarItem
                    } else {
                        return false
                    }
                case let .customItem(lhsCustomItem):
                    if case let .customItem(rhsCustomItem) = rhs {
                        return lhsCustomItem == rhsCustomItem
                    } else {
                        return false
                    }
                }
            }
        }

        public let content: Content
        public let action: (Bool) -> Void
        public let doubleTapAction: (() -> Void)?
        public let contextAction: ((ContextGesture, ContextExtractedContentContainingView) -> Void)?

        fileprivate var id: AnyHashable {
            switch self.content {
            case let .tabBarItem(tabBarItem):
                return AnyHashable(ObjectIdentifier(tabBarItem))
            case let .customItem(customItem):
                return customItem.id
            }
        }

        /// What VoiceOver says: the title shown under the icon.
        fileprivate var accessibilityLabel: String? {
            switch self.content {
            case let .tabBarItem(tabBarItem):
                return tabBarItem.accessibilityLabel ?? tabBarItem.title
            case let .customItem(customItem):
                return customItem.title
            }
        }
        
        /// The badge's text, unless the item describes it better (`UITabBarItem.accessibilityValue`: "3 unread messages").
        fileprivate var accessibilityValue: String? {
            let value: String?
            switch self.content {
            case let .tabBarItem(tabBarItem):
                value = tabBarItem.accessibilityValue ?? tabBarItem.badgeValue
            case let .customItem(customItem):
                value = customItem.badge
            }
            if let value, !value.isEmpty {
                return value
            }
            return nil
        }
        
        public init(content: Content, action: @escaping (Bool) -> Void, doubleTapAction: (() -> Void)?, contextAction: ((ContextGesture, ContextExtractedContentContainingView) -> Void)?) {
            self.content = content
            self.action = action
            self.doubleTapAction = doubleTapAction
            self.contextAction = contextAction
        }

        public static func ==(lhs: Item, rhs: Item) -> Bool {
            if lhs === rhs {
                return true
            }
            if lhs.content != rhs.content {
                return false
            }
            if (lhs.doubleTapAction == nil) != (rhs.doubleTapAction == nil) {
                return false
            }
            if (lhs.contextAction == nil) != (rhs.contextAction == nil) {
                return false
            }
            return true
        }
    }

    public final class Search: Equatable {
        public let isActive: Bool
        public let activate: () -> Void
        public let deactivate: () -> Void

        public init(isActive: Bool, activate: @escaping () -> Void, deactivate: @escaping () -> Void) {
            self.isActive = isActive
            self.activate = activate
            self.deactivate = deactivate
        }

        public static func ==(lhs: Search, rhs: Search) -> Bool {
            if lhs.isActive != rhs.isActive {
                return false
            }
            return true
        }
    }
    
    public let theme: PresentationTheme
    public let tintSelectedItem: Bool
    public let isLiftedStateEnabled: Bool
    public let strings: PresentationStrings
    public let contentFontSize: CGFloat
    public let items: [Item]
    public let search: Search?
    public let selectedId: AnyHashable?
    public let outerInsets: UIEdgeInsets
    public typealias Axis = TabBarAxis
    public let axis: Axis
    /// Icons without labels, on either axis.
    public let isCompact: Bool
    public let layout: BananaTabBarLayout
    public let usesClassicAppearance: Bool
    public let usesSystemLayout: Bool
    
    public init(
        theme: PresentationTheme,
        tintSelectedItem: Bool = true,
        isLiftedStateEnabled: Bool = true,
        strings: PresentationStrings,
        contentFontSize: CGFloat,
        items: [Item],
        search: Search?,
        selectedId: AnyHashable?,
        outerInsets: UIEdgeInsets,
        axis: Axis,
        isCompact: Bool,
        layout: BananaTabBarLayout = BananaTabBarLayout.current,
        usesClassicAppearance: Bool = false,
        usesSystemLayout: Bool = true
    ) {
        self.theme = theme
        self.tintSelectedItem = tintSelectedItem
        self.isLiftedStateEnabled = isLiftedStateEnabled
        self.strings = strings
        self.contentFontSize = contentFontSize
        self.items = items
        self.search = search
        self.selectedId = selectedId
        self.outerInsets = outerInsets
        self.axis = axis
        self.isCompact = isCompact
        self.layout = layout
        self.usesClassicAppearance = usesClassicAppearance
        self.usesSystemLayout = usesSystemLayout
    }
    
    public static func ==(lhs: TabBarComponent, rhs: TabBarComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.tintSelectedItem != rhs.tintSelectedItem {
            return false
        }
        if lhs.isLiftedStateEnabled != rhs.isLiftedStateEnabled {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.contentFontSize != rhs.contentFontSize {
            return false
        }
        if lhs.items != rhs.items {
            return false
        }
        if lhs.search != rhs.search {
            return false
        }
        if lhs.selectedId != rhs.selectedId {
            return false
        }
        if lhs.layout != rhs.layout { return false }
        if lhs.usesClassicAppearance != rhs.usesClassicAppearance { return false }
        if lhs.outerInsets != rhs.outerInsets {
            return false
        }
        if lhs.axis != rhs.axis {
            return false
        }
        if lhs.isCompact != rhs.isCompact {
            return false
        }
        if lhs.usesSystemLayout != rhs.usesSystemLayout {
            return false
        }
        return true
    }

    /// One tab as VoiceOver sees it. Activating it selects the tab.
    private final class ItemAccessibilityElement: UIAccessibilityElement {
        var activate: (() -> Void)?
        
        override func accessibilityActivate() -> Bool {
            self.activate?()
            return self.activate != nil
        }
    }
    
    public final class View: UIView, UIGestureRecognizerDelegate {
        private let backgroundContainer: GlassBackgroundContainerView
        private var liquidLensView: LiquidLensView?
        private let lensBacking = UIView()
        private var classicBackground: (node: NavigationBackgroundNode, separator: UIView)?
        private let contextGestureContainerView: ContextControllerSourceView
        
        private var measureItemViews: [AnyHashable: ComponentView<Empty>] = [:]
        private var itemViews: [AnyHashable: ComponentView<Empty>] = [:]
        private var selectedItemViews: [AnyHashable: ComponentView<Empty>] = [:]

        private var searchView: NavigationSearchView?
        private var accessibilityItemElements: [AnyHashable: ItemAccessibilityElement] = [:]
        
        private var tabSelectionRecognizer: TabSelectionRecognizer?
        private var itemWithActiveContextGesture: AnyHashable?
        
        private var component: TabBarComponent?
        private weak var state: EmptyComponentState?

        /// Along the bar's axis: where the drag started, where the lens is now, and the item's length. `isOverSearch`: the
        /// finger is over the search inside the bar.
        private var selectionGestureState: (start: CGFloat, current: CGFloat, itemLength: CGFloat, itemId: AnyHashable, isOverSearch: Bool)?
        private var isSearchIntegrated: Bool = false
        private var overrideSelectedItemId: AnyHashable?
        private let selectionFeedback = HapticFeedback()
        private var pendingDoubleTapItem: (id: AnyHashable, timer: Foundation.Timer)?

        public var currentSearchNode: ASDisplayNode? {
            return self.searchView?.searchBarNode
        }
        
        public override init(frame: CGRect) {
            self.backgroundContainer = GlassBackgroundContainerView()
            
            self.contextGestureContainerView = ContextControllerSourceView()
            self.contextGestureContainerView.isGestureEnabled = true
            
            super.init(frame: frame)
            NotificationCenter.default.addObserver(self, selector: #selector(self.refreshAccessibilityAppearance(_:)), name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(self.refreshAccessibilityAppearance(_:)), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(self.refreshAccessibilityAppearance(_:)), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
            
            if #available(iOS 17.0, *) {
                self.traitOverrides.verticalSizeClass = .compact
                self.traitOverrides.horizontalSizeClass = .compact
            }
            
            // Every item is drawn twice (regular and under the lens), so the views are no elements: the bar lists one
            // element per item itself.
            self.isAccessibilityElement = false
            self.accessibilityTraits = .tabBar
            
            self.lensBacking.isUserInteractionEnabled = false
            self.addSubview(self.lensBacking)
            self.addSubview(self.backgroundContainer)
            self.backgroundContainer.contentView.addSubview(self.contextGestureContainerView)
            
            let tabSelectionRecognizer = TabSelectionRecognizer(target: self, action: #selector(self.onTabSelectionGesture(_:)))
            self.tabSelectionRecognizer = tabSelectionRecognizer
            self.contextGestureContainerView.addGestureRecognizer(tabSelectionRecognizer)
            
            self.contextGestureContainerView.shouldBegin = { [weak self] point in
                guard let self, let component = self.component else {
                    return false
                }
                
                let tabPoint = self.convert(point, from: self.contextGestureContainerView)
                if let itemId = self.item(at: tabPoint) {
                    guard let item = component.items.first(where: { $0.id == itemId }) else {
                            return false
                        }
                        if item.contextAction == nil {
                            return false
                        }
                        
                        self.itemWithActiveContextGesture = itemId
                        
                        let startPoint = point
                        self.contextGestureContainerView.contextGesture?.externalUpdated = { [weak self] _, point in
                            guard let self else {
                                return
                            }
                            
                            let dist = sqrt(pow(startPoint.x - point.x, 2.0) + pow(startPoint.y - point.y, 2.0))
                            if dist > 10.0 {
                                self.contextGestureContainerView.contextGesture?.cancel()
                            }
                        }
                        
                        return true
                }

                return false
            }
            self.contextGestureContainerView.customActivationProgress = { _, _ in
            }
            self.contextGestureContainerView.activated = { [weak self] gesture, _ in
                guard let self, let component = self.component else {
                    return
                }
                guard let itemWithActiveContextGesture = self.itemWithActiveContextGesture else {
                    return
                }
                
                var itemView: ItemComponent.View?
                itemView = self.itemViews[itemWithActiveContextGesture]?.view as? ItemComponent.View
                
                guard let itemView else {
                    return
                }

                if let tabSelectionRecognizer = self.tabSelectionRecognizer {
                    tabSelectionRecognizer.state = .cancelled
                }
                
                guard let item = component.items.first(where: { $0.id == itemWithActiveContextGesture }) else {
                    return
                }
                item.contextAction?(gesture, itemView.contextContainerView)
            }
        }
        
        required public init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            self.pendingDoubleTapItem?.timer.invalidate()
        }
        
        public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            return true
        }

        @objc private func onTabSelectionGesture(_ recognizer: TabSelectionRecognizer) {
            guard let component = self.component else {
                return
            }
            switch recognizer.state {
            case .began:
                if let search = component.search, search.isActive {
                } else if let location = recognizer.trackedLocation(in: self), let itemId = self.item(at: location), let itemView = self.itemViews[itemId]?.view {
                    if let pendingDoubleTapItemValue = self.pendingDoubleTapItem, pendingDoubleTapItemValue.id != itemId {
                        self.pendingDoubleTapItem = nil
                        pendingDoubleTapItemValue.timer.invalidate()
                    }
                    
                    let start: CGFloat
                    let itemLength: CGFloat
                    switch component.axis {
                    case .horizontal:
                        start = itemView.frame.minX - 4.0
                        itemLength = itemView.bounds.width
                    case .vertical:
                        start = itemView.frame.minY - 4.0
                        itemLength = itemView.bounds.height
                    }
                    self.selectionGestureState = (start, start, itemLength, itemId, false)
                    self.state?.updated(transition: .spring(duration: 0.4), isLocal: true)
                }
            case .changed:
                if let search = component.search, search.isActive {
                } else if var selectionGestureState = self.selectionGestureState {
                    let translation = recognizer.translation(in: self)
                    selectionGestureState.current = selectionGestureState.start + (component.axis == .horizontal ? translation.x : translation.y)
                    let location = recognizer.location(in: self)
                    selectionGestureState.isOverSearch = self.isOverIntegratedSearch(location)
                    if !selectionGestureState.isOverSearch, let itemId = self.item(at: location) {
                        selectionGestureState.itemId = itemId
                    }
                    self.selectionGestureState = selectionGestureState
                    self.state?.updated(transition: .immediate, isLocal: true)
                }
            case .ended, .cancelled:
                if let search = component.search, search.isActive {
                    search.deactivate()
                } else if let selectionGestureState = self.selectionGestureState {
                    self.selectionGestureState = nil
                    if case .ended = recognizer.state, selectionGestureState.isOverSearch {
                        // Releasing the selection over the search inside the bar opens the search, like a tap on it.
                        self.state?.updated(transition: .spring(duration: 0.4), isLocal: true)
                        component.search?.activate()
                        return
                    }
                    if case .ended = recognizer.state, let component = self.component {
                        guard let item = component.items.first(where: { $0.id == selectionGestureState.itemId }) else {
                            return
                        }
                        
                        var handledDoubleTap = false
                        if let pendingDoubleTapItemValue = self.pendingDoubleTapItem {
                            self.pendingDoubleTapItem = nil
                            pendingDoubleTapItemValue.timer.invalidate()
                            
                            if pendingDoubleTapItemValue.id == selectionGestureState.itemId {
                                handledDoubleTap = true
                                item.doubleTapAction?()
                            }
                        }
                        
                        if !handledDoubleTap {
                            if item.doubleTapAction != nil {
                                // The first tap selects immediately. Expiry only closes the
                                // double-tap window, otherwise selection is dispatched twice.
                                let timer = Foundation.Timer.scheduledTimer(withTimeInterval: 0.18, repeats: false) { [weak self] timer in
                                    if self?.pendingDoubleTapItem?.timer === timer {
                                        self?.pendingDoubleTapItem = nil
                                    }
                                }
                                self.pendingDoubleTapItem = (item.id, timer)
                            }
                            if (self.overrideSelectedItemId ?? component.selectedId) != item.id {
                                self.selectionFeedback.tap()
                            }
                            self.overrideSelectedItemId = item.id
                            item.action(false)
                        }
                    }
                    self.state?.updated(transition: .spring(duration: 0.4), isLocal: true)
                }
            default:
                break
            }
        }
        
        override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            return super.hitTest(point, with: event)
        }
        
        /// The tap without the gesture: what activating an item from VoiceOver does.
        private func select(item: Item) {
            self.overrideSelectedItemId = item.id
            item.action(false)
            self.state?.updated(transition: .spring(duration: 0.4), isLocal: true)
        }
        
        override public var accessibilityElements: [Any]? {
            get {
                guard let component = self.component else {
                    return []
                }
                let selectedId = self.overrideSelectedItemId ?? component.selectedId
                var elements: [Any] = []
                var validIds: [AnyHashable] = []
                let accessibleIds = tabBarAccessibleItemIds(ids: component.items.map { $0.id }, selectedId: selectedId, isSearchActive: component.search?.isActive == true)
                for item in component.items {
                    guard accessibleIds.contains(item.id), let itemView = self.itemViews[item.id]?.view, itemView.superview != nil else {
                        continue
                    }
                    validIds.append(item.id)
                    let element: ItemAccessibilityElement
                    if let current = self.accessibilityItemElements[item.id] {
                        element = current
                    } else {
                        element = ItemAccessibilityElement(accessibilityContainer: self)
                        self.accessibilityItemElements[item.id] = element
                    }
                    element.accessibilityLabel = item.accessibilityLabel
                    element.accessibilityValue = item.accessibilityValue
                    element.accessibilityTraits = item.id == selectedId ? [.button, .selected] : [.button]
                    element.accessibilityFrameInContainerSpace = self.convert(itemView.bounds, from: itemView)
                    element.activate = { [weak self] in
                        self?.select(item: item)
                    }
                    elements.append(element)
                }
                for id in Array(self.accessibilityItemElements.keys) where !validIds.contains(id) {
                    self.accessibilityItemElements.removeValue(forKey: id)
                }
                if let searchView = self.searchView {
                    elements.append(searchView)
                }
                return elements
            }
            set {
            }
        }
        
        public func frameForItem(at index: Int) -> CGRect? {
            guard let component = self.component else {
                return nil
            }
            if index < 0 || index >= component.items.count {
                return nil
            }
            guard let itemView = self.itemViews[component.items[index].id]?.view else {
                return nil
            }
            return self.convert(itemView.bounds, from: itemView)
        }

        private func item(at point: CGPoint) -> AnyHashable? {
            guard let component = self.component else {
                return nil
            }
            var ids: [AnyHashable] = []
            var frames: [CGRect] = []
            for item in component.items {
                guard let itemView = self.itemViews[item.id]?.view else {
                    continue
                }
                ids.append(item.id)
                frames.append(self.convert(itemView.bounds, from: itemView))
            }
            return tabBarItemIndex(at: point, axis: component.axis, itemFrames: frames).map { ids[$0] }
        }

        // The finger is past the tabs on the side of the search inside the bar.
        private func isOverIntegratedSearch(_ point: CGPoint) -> Bool {
            guard self.isSearchIntegrated, let component = self.component, let searchView = self.searchView else {
                return false
            }
            let searchFrame = self.convert(searchView.bounds, from: searchView)
            if component.layout.searchOnLeft {
                return point.x < searchFrame.maxX
            } else {
                return point.x > searchFrame.minX
            }
        }

        @objc private func refreshAccessibilityAppearance(_ notification: Notification) {
            self.state?.updated(transition: .immediate, isLocal: true)
        }

        public override func didMoveToWindow() {
            super.didMoveToWindow()
            
            self.state?.updated()
        }
        
        func update(component: TabBarComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
            let usesClassicAppearance = component.usesClassicAppearance || reduceTransparency
            self.lensBacking.isHidden = usesClassicAppearance || component.axis != .horizontal || component.search?.isActive == true
            if usesClassicAppearance {
                if let lens = self.liquidLensView {
                    self.liquidLensView = nil
                    lens.removeFromSuperview()
                    self.selectedItemViews.removeAll()
                }
                if self.classicBackground == nil {
                    let node = NavigationBackgroundNode(color: component.theme.rootController.tabBar.backgroundColor)
                    node.isUserInteractionEnabled = false
                    let separator = UIView()
                    node.view.addSubview(separator)
                    self.insertSubview(node.view, belowSubview: self.backgroundContainer)
                    self.classicBackground = (node, separator)
                }
            } else {
                self.classicBackground?.node.view.removeFromSuperview()
                self.classicBackground = nil
                if self.liquidLensView == nil {
                    let lens = LiquidLensView(kind: .externalContainer)
                    self.contextGestureContainerView.addSubview(lens)
                    self.liquidLensView = lens
                }
            }

            let innerInset: CGFloat = 4.0
            let classicBackgroundWidth = availableSize.width + component.outerInsets.left + component.outerInsets.right
            let isSystemLayout = component.axis == .horizontal && !component.isCompact && component.usesSystemLayout && !component.usesClassicAppearance
            let availableSize = CGSize(width: component.layout.wide ? availableSize.width : min(500.0, availableSize.width), height: availableSize.height)
            
            let previousComponent = self.component
            // An axis or system-layout change is applied without animation, so the capsule does not
            // morph through intermediate shapes. Compact mode (chat-list scroll) keeps the caller's
            // transition so the bar, items, titles and glass share one layout animation.
            var transition: ComponentTransition = UIAccessibility.isReduceMotionEnabled ? .immediate : transition
            if let previousComponent, previousComponent.axis != component.axis || previousComponent.usesSystemLayout != component.usesSystemLayout {
                transition = .immediate
            }
            // Search is laid out on the horizontal axis only.
            let search = component.axis == .horizontal ? component.search : nil
            let alphaTransition: ComponentTransition = transition.animation.isImmediate ? .immediate : .easeInOut(duration: 0.25)
            let _ = alphaTransition

            self.overrideSelectedItemId = tabBarRetainedOverrideSelectedId(override: self.overrideSelectedItemId, previousSelectedId: previousComponent?.selectedId, selectedId: component.selectedId, ids: component.items.map { $0.id })
            self.component = component
            self.state = state
            
            self.overrideUserInterfaceStyle = component.theme.overallDarkAppearance ? .dark : .light

            // The search button is as tall as the bar.
            let barHeight: CGFloat
            if isSystemLayout {
                barHeight = tabBarSystemBarThickness
            } else if component.isCompact {
                barHeight = tabBarCompactBarThickness
            } else {
                barHeight = 56.0 + innerInset * 2.0
            }

            let integratedSearch = search != nil && component.layout.integratedSearch && search?.isActive != true
            let searchOnLeft = search != nil && component.layout.searchOnLeft && search?.isActive != true
            let searchGap: CGFloat = integratedSearch ? 0.0 : 8.0
            self.isSearchIntegrated = integratedSearch
            var unboundItemWidths: [CGFloat] = []
            var validIds: [AnyHashable] = []
            for index in 0 ..< component.items.count {
                let item = component.items[index]
                validIds.append(item.id)
                
                let measureItemView: ComponentView<Empty>
                if let current = self.measureItemViews[item.id] {
                    measureItemView = current
                } else {
                    measureItemView = ComponentView()
                    self.measureItemViews[item.id] = measureItemView
                }
                
                let itemSize = measureItemView.update(
                    transition: .immediate,
                    component: AnyComponent(ItemComponent(
                        item: item,
                        theme: component.theme,
                        contentFontSize: component.contentFontSize,
                        isSearchActive: false,
                        showsTitle: true,
                        isSelected: false,
                        tintSelectedItem: true,
                        isSystemLayout: isSystemLayout,
                        isUnconstrained: true
                    )),
                    environment: {},
                    containerSize: CGSize(width: 200.0, height: 56.0)
                )
                unboundItemWidths.append(itemSize.width)
            }

            var availableLength: CGFloat = availableSize.width
            if search != nil {
                availableLength -= barHeight + searchGap
            }
            let itemsLayout = tabBarItemsLayout(axis: component.axis, isCompact: component.isCompact, unboundItemWidths: unboundItemWidths, availableLength: availableLength)
            var tabsSize = itemsLayout.size
            if integratedSearch {
                tabsSize.width += barHeight
            }
            tabsSize.width = min(availableSize.width, tabsSize.width)

            let canLift = component.isLiftedStateEnabled && allowsDecorativeMotion
            var selectedItemFrame: CGRect?
            for index in 0 ..< component.items.count {
                let item = component.items[index]
                
                var itemFrame = itemsLayout.itemFrames[index]
                if component.isCompact && component.axis == .vertical && itemFrame.width < 44.0 {
                    itemFrame = itemFrame.insetBy(dx: (itemFrame.width - 44.0) / 2.0, dy: 0.0)
                } else if component.isCompact && component.axis == .horizontal && itemFrame.height < 44.0 {
                    // The compact bar has a 4 pt inset. Use half of it on either
                    // side without moving the icon or changing the bar height.
                    itemFrame = itemFrame.insetBy(dx: 0.0, dy: (itemFrame.height - 44.0) / 2.0)
                }
                if integratedSearch && searchOnLeft {
                    itemFrame.origin.x += barHeight
                }
                let itemSize = itemFrame.size
                
                let itemView: ComponentView<Empty>
                var itemTransition = transition
                
                if let current = self.itemViews[item.id] {
                    itemView = current
                } else {
                    itemTransition = itemTransition.withAnimation(.none)
                    itemView = ComponentView()
                    self.itemViews[item.id] = itemView
                }
                
                let isItemSelected: Bool
                if let overrideSelectedItemId = self.overrideSelectedItemId {
                    isItemSelected = overrideSelectedItemId == item.id
                } else {
                    isItemSelected = component.selectedId == item.id
                }
                
                let searchIsActive = search?.isActive == true
                let _ = itemView.update(
                    transition: itemTransition,
                    component: AnyComponent(ItemComponent(
                        item: item,
                        theme: component.theme,
                        contentFontSize: component.contentFontSize,
                        isSearchActive: searchIsActive,
                        showsTitle: !component.isCompact,
                        isSelected: usesClassicAppearance && isItemSelected,
                        tintSelectedItem: component.tintSelectedItem,
                        isSystemLayout: isSystemLayout,
                        isUnconstrained: false
                    )),
                    environment: {},
                    containerSize: itemSize
                )

                if isItemSelected {
                    selectedItemFrame = itemFrame
                    if searchIsActive {
                        itemFrame.origin.x = floor((48.0 - itemSize.width) * 0.5)
                    }
                }

                let itemAlpha: CGFloat = !searchIsActive || isItemSelected ? 1.0 : 0.0
                let itemBlur: CGFloat = itemAlpha.isZero ? 10.0 : 0.0
                let itemAlphaTransition: ComponentTransition = transition.animation.isImmediate ? .immediate : .easeInOut(duration: 0.25)
                let shouldPlaySelectionAnimation = previousComponent.map { $0.selectedId != item.id && isItemSelected } ?? false
                if let itemComponentView = itemView.view as? ItemComponent.View {
                    let host = self.liquidLensView?.contentView ?? self.contextGestureContainerView
                    if itemComponentView.superview !== host {
                        itemComponentView.isUserInteractionEnabled = false
                        host.addSubview(itemComponentView)
                    }
                    itemComponentView.isAccessibilityElement = !itemAlpha.isZero
                    itemComponentView.accessibilityTraits = isItemSelected ? [.button, .selected] : [.button]
                    itemTransition.setAlpha(view: itemComponentView, alpha: itemAlpha)
                    itemAlphaTransition.setBlur(layer: itemComponentView.layer, radius: itemBlur)
                    itemTransition.setFrame(view: itemComponentView, frame: itemFrame)
                    if shouldPlaySelectionAnimation {
                        itemComponentView.playSelectionAnimation()
                    }
                }

                if let lens = self.liquidLensView {
                    let selectedItemView: ComponentView<Empty>
                    if let current = self.selectedItemViews[item.id] {
                        selectedItemView = current
                    } else {
                        selectedItemView = ComponentView()
                        self.selectedItemViews[item.id] = selectedItemView
                    }
                    let _ = selectedItemView.update(
                        transition: itemTransition,
                        component: AnyComponent(ItemComponent(
                            item: item,
                            theme: component.theme,
                            contentFontSize: component.contentFontSize,
                            isSearchActive: searchIsActive,
                            showsTitle: !component.isCompact,
                            isSelected: true,
                            tintSelectedItem: component.tintSelectedItem,
                            isSystemLayout: isSystemLayout,
                            isUnconstrained: false
                        )),
                        environment: {},
                        containerSize: itemSize
                    )
                    if let selectedItemComponentView = selectedItemView.view as? ItemComponent.View {
                        if selectedItemComponentView.superview == nil {
                            selectedItemComponentView.isUserInteractionEnabled = false
                            lens.selectedContentView.addSubview(selectedItemComponentView)
                        }
                        itemTransition.setAlpha(view: selectedItemComponentView, alpha: itemAlpha)
                        itemAlphaTransition.setBlur(layer: selectedItemComponentView.layer, radius: itemBlur)
                        itemTransition.setPosition(view: selectedItemComponentView, position: itemFrame.center)
                        itemTransition.setBounds(view: selectedItemComponentView, bounds: CGRect(origin: CGPoint(), size: itemFrame.size))
                        itemTransition.setScale(view: selectedItemComponentView, scale: (self.selectionGestureState != nil && canLift) ? 1.15 : 1.0)
                        if shouldPlaySelectionAnimation {
                            selectedItemComponentView.playSelectionAnimation()
                        }
                    }
                }
            }

            var removeIds: [AnyHashable] = []
            for (id, itemView) in self.itemViews {
                if !validIds.contains(id) {
                    removeIds.append(id)
                    itemView.view?.removeFromSuperview()
                    self.selectedItemViews[id]?.view?.removeFromSuperview()
                }
            }
            for id in removeIds {
                self.itemViews.removeValue(forKey: id)
                self.selectedItemViews.removeValue(forKey: id)
                self.measureItemViews.removeValue(forKey: id)
            }
            
            var tabsFrame = CGRect(origin: CGPoint(x: searchOnLeft && !integratedSearch ? barHeight + searchGap : 0.0, y: 0.0), size: tabsSize)
            if let search, search.isActive {
                tabsFrame.size = CGSize(width: 48.0, height: 48.0)
                tabsFrame.origin.y = tabsSize.height - 48.0
                tabsFrame.origin.x = -component.outerInsets.left - tabsFrame.width
            }

            // Soften the rows behind the glass without adding another backdrop filter.
            // Track the actual tab capsule, excluding the detached search button and safe area.
            if !self.lensBacking.isHidden {
                let opacity: CGFloat = UIAccessibility.isDarkerSystemColorsEnabled ? 0.65 : 0.24
                self.lensBacking.backgroundColor = component.theme.rootController.tabBar.backgroundColor.withAlphaComponent(opacity)
                transition.setFrame(view: self.lensBacking, frame: tabsFrame)
                transition.setCornerRadius(layer: self.lensBacking.layer, cornerRadius: tabsFrame.height * 0.5)
            }
            transition.setFrame(view: self.contextGestureContainerView, frame: tabsFrame)
            if let liquidLensView = self.liquidLensView {
                transition.setFrame(view: liquidLensView, frame: CGRect(origin: CGPoint(), size: tabsSize))

                var lensSize: CGSize = tabsSize
                var lensSelectionFrame = tabBarLensSelectionFrame(
                    axis: component.axis,
                    barSize: tabsSize,
                    selectedItemFrame: selectedItemFrame,
                    drag: self.selectionGestureState.map { (origin: $0.current, itemLength: $0.itemLength) }
                )
                var isLensCollapsed = false
                if let search, search.isActive {
                    isLensCollapsed = true
                    lensSize = CGSize(width: 48.0, height: 48.0)
                    lensSelectionFrame = CGRect(x: 0.0, y: 0.0, width: 48.0, height: 48.0)
                }

                // With the search inside the bar the dragged selection reaches the search button too: releasing it there opens the search.
                liquidLensView.update(size: lensSize, cornerRadius: component.axis == .vertical ? lensSize.width * 0.5 : nil, selectionOrigin: lensSelectionFrame.origin, selectionSize: lensSelectionFrame.size, inset: 4.0, isDark: component.theme.overallDarkAppearance, isLifted: self.selectionGestureState != nil && canLift, isCollapsed: isLensCollapsed, transition: transition)
            }

            var size = tabsSize

            if let search {
                let searchSize: CGSize
                let searchFrame: CGRect
                if search.isActive {
                    size.width = availableSize.width
                    searchSize = CGSize(width: availableSize.width, height: 48.0)
                    searchFrame = CGRect(origin: CGPoint(x: 0.0, y: size.height - searchSize.height), size: searchSize)
                } else {
                    searchSize = CGSize(width: barHeight, height: barHeight)
                    if !integratedSearch {
                        size.width += barHeight + searchGap
                    }
                    searchFrame = CGRect(origin: CGPoint(x: searchOnLeft ? 0.0 : size.width - searchSize.width, y: 0.0), size: searchSize)
                }

                let searchView: NavigationSearchView
                var searchViewTransition = transition
                if let current = self.searchView {
                    searchView = current
                } else {
                    searchViewTransition = searchViewTransition.withAnimation(.none)
                    searchView = NavigationSearchView(
                        action: { [weak self] in
                            guard let self, let component = self.component else {
                                return
                            }
                            component.search?.activate()
                        },
                        closeAction: { [weak self] in
                            guard let self, let component = self.component else {
                                return
                            }
                            component.search?.deactivate()
                        }
                    )
                    self.searchView = searchView
                    self.backgroundContainer.contentView.addSubview(searchView)
                    searchView.frame = CGRect(origin: CGPoint(x: availableSize.width + 50.0, y: 0.0), size: searchSize)
                }
                searchView.update(size: searchSize, theme: component.theme, strings: component.strings, contentFontSize: component.contentFontSize, isActive: search.isActive, integrated: integratedSearch, isHighlighted: integratedSearch && component.tintSelectedItem && self.selectionGestureState?.isOverSearch == true, showsIdleBackground: !usesClassicAppearance, transition: searchViewTransition)
                transition.setFrame(view: searchView, frame: searchFrame)
            } else {
                if let searchView = self.searchView {
                    self.searchView = nil
                    transition.setFrame(view: searchView, frame: CGRect(origin: CGPoint(x: availableSize.width + 50.0, y: 0.0), size: searchView.bounds.size), completion: { [weak searchView] completed in
                        guard let searchView, completed else {
                            return
                        }
                        searchView.removeFromSuperview()
                    })
                }
            }

            if let classicBackground = self.classicBackground {
                let tabBarTheme = component.theme.rootController.tabBar
                let frame: CGRect
                if component.axis == .horizontal {
                    frame = CGRect(x: (size.width - classicBackgroundWidth) * 0.5, y: 0.0, width: classicBackgroundWidth, height: size.height + component.outerInsets.bottom)
                } else {
                    frame = CGRect(origin: .zero, size: size)
                }
                let classicTransition = transition.containedViewLayoutTransition
                classicBackground.node.updateColor(color: reduceTransparency ? tabBarTheme.backgroundColor.withAlphaComponent(1.0) : tabBarTheme.backgroundColor, transition: classicTransition)
                classicTransition.updateFrame(node: classicBackground.node, frame: frame)
                classicBackground.node.update(size: frame.size, transition: classicTransition)
                classicBackground.separator.backgroundColor = tabBarTheme.separatorColor
                classicBackground.separator.isHidden = component.axis != .horizontal
                transition.setFrame(view: classicBackground.separator, frame: CGRect(x: 0.0, y: 0.0, width: frame.width, height: UIScreenPixel))
            }

            transition.setFrame(view: self.backgroundContainer, frame: CGRect(origin: CGPoint(), size: size))
            self.backgroundContainer.update(size: size, isDark: component.theme.overallDarkAppearance, transition: transition)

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

private final class ItemComponent: Component {
    let item: TabBarComponent.Item
    let theme: PresentationTheme
    let contentFontSize: CGFloat
    let isSearchActive: Bool
    let showsTitle: Bool
    let isSelected: Bool
    let tintSelectedItem: Bool
    /// iOS 27's portrait item (`_UITabButton`, stacked): 54pt tall, the icon centered 20pt below its top and the
    /// title 35pt below it. Else the bar's own 56pt item.
    let isSystemLayout: Bool
    /// Measures the title alone: its width at the unselected font is the item's size.
    let isUnconstrained: Bool
    
    init(item: TabBarComponent.Item, theme: PresentationTheme, contentFontSize: CGFloat, isSearchActive: Bool, showsTitle: Bool, isSelected: Bool, tintSelectedItem: Bool, isSystemLayout: Bool, isUnconstrained: Bool) {
        self.item = item
        self.theme = theme
        self.contentFontSize = contentFontSize
        self.isSearchActive = isSearchActive
        self.showsTitle = showsTitle
        self.isSelected = isSelected
        self.tintSelectedItem = tintSelectedItem
        self.isSystemLayout = isSystemLayout
        self.isUnconstrained = isUnconstrained
    }
    
    static func ==(lhs: ItemComponent, rhs: ItemComponent) -> Bool {
        if lhs.item != rhs.item {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.contentFontSize != rhs.contentFontSize {
            return false
        }
        if lhs.isSearchActive != rhs.isSearchActive {
            return false
        }
        if lhs.showsTitle != rhs.showsTitle {
            return false
        }
        if lhs.isSelected != rhs.isSelected {
            return false
        }
        if lhs.tintSelectedItem != rhs.tintSelectedItem {
            return false
        }
        if lhs.isSystemLayout != rhs.isSystemLayout {
            return false
        }
        if lhs.isUnconstrained != rhs.isUnconstrained {
            return false
        }
        return true
    }
    
    final class View: UIView {
        let contextContainerView: ContextExtractedContentContainingView
        
        private var imageIcon: ComponentView<Empty>?
        private var animationIcon: ComponentView<Empty>?
        private let title = ComponentView<Empty>()
        private var badge: TabBarBadgeView?
        
        private var component: ItemComponent?
        private weak var state: EmptyComponentState?

        private var setImageListener: Int?
        private var setSelectedImageListener: Int?
        private var setBadgeListener: Int?

        override init(frame: CGRect) {
            self.contextContainerView = ContextExtractedContentContainingView()

            super.init(frame: frame)

            self.addSubview(self.contextContainerView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            if let component = self.component, case let .tabBarItem(tabBarItem) = component.item.content {
                if let setImageListener = self.setImageListener {
                    tabBarItem.removeSetImageListener(setImageListener)
                }
                if let setSelectedImageListener = self.setSelectedImageListener {
                    tabBarItem.removeSetSelectedImageListener(setSelectedImageListener)
                }
                if let setBadgeListener = self.setBadgeListener {
                    tabBarItem.removeSetBadgeListener(setBadgeListener)
                }
            }
        }

        override func accessibilityActivate() -> Bool {
            guard self.isAccessibilityElement, let component = self.component else {
                return false
            }
            component.item.action(false)
            return true
        }

        func playSelectionAnimation() {
            guard self.window != nil, allowsDecorativeMotion else { return }
            if let animationIconView = self.animationIcon?.view as? LottieComponent.View {
                animationIconView.playOnce()
            }
        }
        
        func update(component: ItemComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let alphaTransition: ComponentTransition = transition.animation.isImmediate ? .immediate : .easeInOut(duration: 0.25)

            let previousComponent = self.component

            let previousTabBarItem: UITabBarItem?
            if let previousComponent, case let .tabBarItem(tabBarItem) = previousComponent.item.content {
                previousTabBarItem = tabBarItem
            } else {
                previousTabBarItem = nil
            }

            let currentTabBarItem: UITabBarItem?
            if case let .tabBarItem(tabBarItem) = component.item.content {
                currentTabBarItem = tabBarItem
            } else {
                currentTabBarItem = nil
            }

            if previousTabBarItem !== currentTabBarItem {
                if let previousTabBarItem {
                    if let setImageListener = self.setImageListener {
                        previousTabBarItem.removeSetImageListener(setImageListener)
                    }
                    if let setSelectedImageListener = self.setSelectedImageListener {
                        previousTabBarItem.removeSetSelectedImageListener(setSelectedImageListener)
                    }
                    if let setBadgeListener = self.setBadgeListener {
                        previousTabBarItem.removeSetBadgeListener(setBadgeListener)
                    }
                    self.setImageListener = nil
                    self.setSelectedImageListener = nil
                    self.setBadgeListener = nil
                }
                if let currentTabBarItem {
                    self.setImageListener = currentTabBarItem.addSetImageListener { [weak self] _ in
                        guard let self else {
                            return
                        }
                        self.state?.updated(transition: .immediate, isLocal: true)
                    }
                    self.setSelectedImageListener = currentTabBarItem.addSetSelectedImageListener { [weak self] _ in
                        guard let self else {
                            return
                        }
                        self.state?.updated(transition: .immediate, isLocal: true)
                    }
                    self.setBadgeListener = UITabBarItem_addSetBadgeListener(currentTabBarItem) { [weak self] _ in
                        guard let self else {
                            return
                        }
                        self.state?.updated(transition: .immediate, isLocal: true)
                    }
                }
            }

            self.component = component
            self.state = state

            let unselectedColor = tabBarUnselectedItemColor(theme: component.theme)
            let iconTintColor = (component.isSelected && component.tintSelectedItem && !component.isSearchActive) ? component.theme.rootController.tabBar.selectedTextColor : unselectedColor

            let title: String
            let badgeValue: String?

            // Compact items have no title, so the icon is centered; the badge moves with it.
            var badgeOffsetY: CGFloat = 0.0
            func iconY(regular: CGFloat, height: CGFloat) -> CGFloat {
                if component.showsTitle {
                    return regular
                }
                let y = floor((availableSize.height - height) * 0.5)
                badgeOffsetY = y - regular
                return y
            }
            // A system item's image icon is centered 20pt below the item's top, as `_UITabButton` centers its
            // image's alignment rect.
            func imageIconY(regular: CGFloat, height: CGFloat) -> CGFloat {
                return iconY(regular: component.isSystemLayout ? floorToScreenPixels(20.0 - height * 0.5) : regular, height: height)
            }
            // The right edge of the icon's alignment rect, which the badge hangs from. The animated tab icons draw
            // 27pt wide around their canvas's center, and an SF Symbol's alignment rect reaches 3pt past its drawing
            // (a 38.33pt image around the 32.33pt chats glyph), so UIKit's badge overlaps the drawing by 2pt.
            let animationIconHalfWidth: CGFloat = 27.0 * 0.5 + 3.0
            var iconMaxX: CGFloat = floor(availableSize.width * 0.5) + animationIconHalfWidth

            switch component.item.content {
            case let .tabBarItem(tabBarItem):
                title = tabBarItem.title ?? " "
                badgeValue = tabBarItem.badgeValue

                if let animationName = tabBarItem.animationName {
                    if let imageIcon = self.imageIcon {
                        self.imageIcon = nil
                        imageIcon.view?.removeFromSuperview()
                    }

                    let animationIcon: ComponentView<Empty>
                    var iconTransition = transition
                    if let current = self.animationIcon {
                        animationIcon = current
                    } else {
                        iconTransition = iconTransition.withAnimation(.none)
                        animationIcon = ComponentView()
                        self.animationIcon = animationIcon
                    }
                    
                    let animationScale: CGFloat = tabBarItem.animationScale == 0.0 ? 1.0 : tabBarItem.animationScale;

                    let iconSize = animationIcon.update(
                        transition: iconTransition,
                        component: AnyComponent(LottieComponent(
                            content: LottieComponent.AppBundleContent(
                                name: animationName
                            ),
                            color: iconTintColor,
                            placeholderColor: nil,
                            startingPosition: .end,
                            size: CGSize(width: floor(48.0 * animationScale), height: floor(48.0 * animationScale)),
                            loop: false
                        )),
                        environment: {},
                        containerSize: CGSize(width: floor(48.0 * animationScale), height: floor(48.0 * animationScale))
                    )
                    let iconFrame = CGRect(origin: CGPoint(x: floor((availableSize.width - iconSize.width) * 0.5), y: iconY(regular: -4.0, height: iconSize.height)), size: iconSize).offsetBy(dx: tabBarItem.animationOffset.x, dy: tabBarItem.animationOffset.y)
                    iconMaxX = iconFrame.midX + animationIconHalfWidth
                    if let animationIconView = animationIcon.view {
                        if animationIconView.superview == nil {
                            if let badgeView = self.badge {
                                self.contextContainerView.contentView.insertSubview(animationIconView, belowSubview: badgeView)
                            } else {
                                self.contextContainerView.contentView.addSubview(animationIconView)
                            }
                        }
                        iconTransition.setFrame(view: animationIconView, frame: iconFrame)
                    }
                } else {
                    if let animationIcon = self.animationIcon {
                        self.animationIcon = nil
                        animationIcon.view?.removeFromSuperview()
                    }

                    let imageIcon: ComponentView<Empty>
                    var iconTransition = transition
                    if let current = self.imageIcon {
                        imageIcon = current
                    } else {
                        iconTransition = iconTransition.withAnimation(.none)
                        imageIcon = ComponentView()
                        self.imageIcon = imageIcon
                    }

                    let iconImage = component.isSelected ? tabBarItem.selectedImage : tabBarItem.image
                    let iconSize = imageIcon.update(
                        transition: iconTransition,
                        component: AnyComponent(Image(
                            image: iconImage,
                            tintColor: iconImage?.renderingMode == .alwaysTemplate ? iconTintColor : nil,
                            contentMode: .center
                        )),
                        environment: {},
                        containerSize: CGSize(width: 100.0, height: 100.0)
                    )
                    let iconFrame = CGRect(origin: CGPoint(x: floor((availableSize.width - iconSize.width) * 0.5), y: imageIconY(regular: 3.0, height: iconSize.height)), size: iconSize)
                    iconMaxX = iconFrame.maxX
                    if let imageIconView = imageIcon.view {
                        if imageIconView.superview == nil {
                            if let badgeView = self.badge {
                                self.contextContainerView.contentView.insertSubview(imageIconView, belowSubview: badgeView)
                            } else {
                                self.contextContainerView.contentView.addSubview(imageIconView)
                            }
                        }
                        iconTransition.setFrame(view: imageIconView, frame: iconFrame)
                    }
                }
            case let .customItem(customItem):
                title = customItem.title
                badgeValue = customItem.badge

                switch customItem.icon {
                case let .animation(name, offset):
                    if let imageIcon = self.imageIcon {
                        self.imageIcon = nil
                        imageIcon.view?.removeFromSuperview()
                    }

                    let animationIcon: ComponentView<Empty>
                    var iconTransition = transition
                    if let current = self.animationIcon {
                        animationIcon = current
                    } else {
                        iconTransition = iconTransition.withAnimation(.none)
                        animationIcon = ComponentView()
                        self.animationIcon = animationIcon
                    }

                    let iconSize = animationIcon.update(
                        transition: iconTransition,
                        component: AnyComponent(LottieComponent(
                            content: LottieComponent.AppBundleContent(
                                name: name
                            ),
                            color: iconTintColor,
                            placeholderColor: nil,
                            startingPosition: .end,
                            size: CGSize(width: 48.0, height: 48.0),
                            loop: false
                        )),
                        environment: {},
                        containerSize: CGSize(width: 48.0, height: 48.0)
                    )
                    let iconFrame = CGRect(origin: CGPoint(x: floor((availableSize.width - iconSize.width) * 0.5), y: iconY(regular: -4.0, height: iconSize.height)), size: iconSize).offsetBy(dx: offset.x, dy: offset.y)
                    iconMaxX = iconFrame.midX + animationIconHalfWidth
                    if let animationIconView = animationIcon.view {
                        if animationIconView.superview == nil {
                            if let badgeView = self.badge {
                                self.contextContainerView.contentView.insertSubview(animationIconView, belowSubview: badgeView)
                            } else {
                                self.contextContainerView.contentView.addSubview(animationIconView)
                            }
                        }
                        iconTransition.setFrame(view: animationIconView, frame: iconFrame)
                    }
                case let .bundleIcon(name):
                    if let animationIcon = self.animationIcon {
                        self.animationIcon = nil
                        animationIcon.view?.removeFromSuperview()
                    }

                    let imageIcon: ComponentView<Empty>
                    var iconTransition = transition
                    if let current = self.imageIcon {
                        imageIcon = current
                    } else {
                        iconTransition = iconTransition.withAnimation(.none)
                        imageIcon = ComponentView()
                        self.imageIcon = imageIcon
                    }

                    let iconSize = imageIcon.update(
                        transition: iconTransition,
                        component: AnyComponent(BundleIconComponent(
                            name: name,
                            tintColor: iconTintColor
                        )),
                        environment: {},
                        containerSize: CGSize(width: 100.0, height: 100.0)
                    )
                    let iconFrame = CGRect(origin: CGPoint(x: floor((availableSize.width - iconSize.width) * 0.5), y: imageIconY(regular: 8.0, height: iconSize.height)), size: iconSize)
                    iconMaxX = iconFrame.maxX
                    if let imageIconView = imageIcon.view {
                        if imageIconView.superview == nil {
                            if let badgeView = self.badge {
                                self.contextContainerView.contentView.insertSubview(imageIconView, belowSubview: badgeView)
                            } else {
                                self.contextContainerView.contentView.addSubview(imageIconView)
                            }
                        }
                        iconTransition.setFrame(view: imageIconView, frame: iconFrame)
                    }
                }
            }

            self.accessibilityLabel = currentTabBarItem?.accessibilityLabel ?? title
            self.accessibilityValue = badgeValue

            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: title, font: Font.semibold(floor(component.contentFontSize * 10.0 / 17.0)), textColor: iconTintColor))
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width, height: 100.0)
            )
            // A system item's title starts 35pt below its top: 7pt above the bottom of a 54pt item, for a 12pt line.
            let titleBottomInset: CGFloat = component.isSystemLayout ? 7.0 : 8.0
            let titleFrame = CGRect(origin: CGPoint(x: floor((availableSize.width - titleSize.width) * 0.5), y: availableSize.height - titleBottomInset - titleSize.height), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.contextContainerView.contentView.addSubview(titleView)
                }
                // Size is applied at once: animating a text view's bounds would stretch the glyphs
                // while compact mode is hiding or restoring the label. Alpha still follows the
                // compact transition.
                titleView.frame = titleFrame
                alphaTransition.setAlpha(view: titleView, alpha: (component.isSearchActive || !component.showsTitle) ? 0.0 : 1.0)
            }

            if let badgeText = badgeValue, !badgeText.isEmpty {
                let badge: TabBarBadgeView
                var badgeTransition = transition
                if let current = self.badge {
                    badge = current
                } else {
                    badgeTransition = badgeTransition.withAnimation(.none)
                    badge = TabBarBadgeView()
                    self.badge = badge
                    self.contextContainerView.contentView.addSubview(badge)
                }
                let badgeSize = badge.update(
                    text: badgeText,
                    backgroundColor: component.theme.rootController.tabBar.badgeBackgroundColor,
                    foregroundColor: component.theme.rootController.tabBar.badgeTextColor,
                    font: Font.regular(min(16.0, floor(component.contentFontSize * 13.0 / 17.0))),
                    maxWidth: max(0.0, availableSize.width - 2.0)
                )
                let badgeX = max(0.0, min(iconMaxX - 5.0, availableSize.width - badgeSize.width - 1.0))
                let badgeFrame = CGRect(origin: CGPoint(x: badgeX, y: max(1.0, 2.0 + badgeOffsetY)), size: badgeSize)
                do {
                    let badgeView = badge
                    if badgeView.superview == nil {
                        self.contextContainerView.contentView.addSubview(badgeView)
                    }
                    badgeTransition.setFrame(view: badgeView, frame: badgeFrame)
                    alphaTransition.setAlpha(view: badgeView, alpha: component.isSearchActive ? 0.0 : 1.0)
                }
            } else if let badge = self.badge {
                self.badge = nil
                badge.removeFromSuperview()
            }

            transition.setFrame(view: self.contextContainerView, frame: CGRect(origin: CGPoint(), size: availableSize))
            transition.setFrame(view: self.contextContainerView.contentView, frame: CGRect(origin: CGPoint(), size: availableSize))
            self.contextContainerView.contentRect = CGRect(origin: CGPoint(), size: availableSize)

            if component.isUnconstrained {
                return CGSize(width: titleSize.width, height: availableSize.height)
            } else {
                return availableSize
            }
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
