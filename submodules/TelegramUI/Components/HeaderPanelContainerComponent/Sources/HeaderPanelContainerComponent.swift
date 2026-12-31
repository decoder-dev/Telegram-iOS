import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import GlassBackgroundComponent

public protocol HeaderPanelContainerChildView: UIView {
    func setOverlayContainerView(overlayContainerView: UIView)
}

public final class HeaderPanelContainerComponent: Component {
    public final class Panel: Equatable {
        public let key: AnyHashable
        public let orderIndex: Int
        public let component: AnyComponent<Empty>
        
        public init(key: AnyHashable, orderIndex: Int, component: AnyComponent<Empty>) {
            self.key = key
            self.orderIndex = orderIndex
            self.component = component
        }
        
        public static func ==(lhs: Panel, rhs: Panel) -> Bool {
            if lhs.key != rhs.key {
                return false
            }
            if lhs.orderIndex != rhs.orderIndex {
                return false
            }
            if lhs.component != rhs.component {
                return false
            }
            return true
        }
    }
    
    public enum Style: Equatable {
        case floating
        case chat
        case list
    }

    public let theme: PresentationTheme
    public let preferClearGlass: Bool
    public let style: Style
    public let quietConversationAccessory: Bool
    private let hasPlayer: Bool
    public let tabs: AnyComponent<Empty>?
    public let panels: [Panel]
    
    public init(
        theme: PresentationTheme,
        preferClearGlass: Bool = false,
        style: Style = .floating,
        quietConversationAccessory: Bool = false,
        tabs: AnyComponent<Empty>?,
        panels: [Panel]
    ) {
        self.theme = theme
        self.preferClearGlass = preferClearGlass
        self.quietConversationAccessory = quietConversationAccessory
        // The player uses the same glass with or without folder tabs. Keep
        // the chat inset when sharing a surface with a pinned message.
        let hasPlayer = panels.contains { $0.key == AnyHashable("media") }
        self.hasPlayer = hasPlayer
        self.style = hasPlayer && (style == .list || panels.count == 1) ? .floating : style
        self.tabs = tabs
        self.panels = panels
    }
    
    public static func ==(lhs: HeaderPanelContainerComponent, rhs: HeaderPanelContainerComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.preferClearGlass != rhs.preferClearGlass {
            return false
        }
        if lhs.style != rhs.style || lhs.quietConversationAccessory != rhs.quietConversationAccessory {
            return false
        }
        if lhs.tabs != rhs.tabs {
            return false
        }
        if lhs.panels != rhs.panels {
            return false
        }
        return true
    }
    
    private final class PanelItemView: UIView {
        let view = ComponentView<Empty>()
        let separator = SimpleLayer()
        
        override init(frame: CGRect) {
            super.init(frame: frame)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
    
    public final class View: UIView {
        private let backgroundContainer: GlassBackgroundContainerView
        private let backgroundView: GlassBackgroundView
        private let contentContainer: UIView
        
        private var tabsView: ComponentView<Empty>?
        private var panelViews: [AnyHashable: PanelItemView] = [:]
        
        private var component: HeaderPanelContainerComponent?
        private weak var state: EmptyComponentState?
        
        public var tabs: UIView? {
            return self.tabsView?.view
        }
        
        public func panel(forKey key: AnyHashable) -> UIView? {
            return self.panelViews[key]?.view.view
        }
        
        override init(frame: CGRect) {
            self.backgroundContainer = GlassBackgroundContainerView()
            self.backgroundView = GlassBackgroundView()
            self.contentContainer = UIView()
            self.contentContainer.clipsToBounds = true
            
            super.init(frame: frame)
            
            self.backgroundContainer.contentView.addSubview(self.backgroundView)
            self.addSubview(self.backgroundContainer)
            
            self.backgroundView.contentView.addSubview(self.contentContainer)
            NotificationCenter.default.addObserver(self, selector: #selector(self.refreshMaterial(_:)), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(self.refreshMaterial(_:)), name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification, object: nil)
        }
        
        required public init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        @objc private func refreshMaterial(_ notification: Notification) {
            self.state?.updated(transition: .immediate, isLocal: true)
        }

        func update(component: HeaderPanelContainerComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let transition: ComponentTransition = UIAccessibility.isReduceMotionEnabled ? .immediate : transition
            var isAnimatingReplacement = false
            if let previousComponent = self.component {
                isAnimatingReplacement = !component.panels.contains(where: { panel in previousComponent.panels.contains(where: { $0.key == panel.key }) })
            }
            
            if self.component?.quietConversationAccessory != component.quietConversationAccessory {
                // The material is decorative. Let VoiceOver traverse the actual
                // pinned content (jump + independently labelled trailing action)
                // rather than the intervening glass/effect view hierarchy.
                self.accessibilityElements = component.quietConversationAccessory ? [self.contentContainer] : nil
            }
            self.component = component
            self.state = state
            
            let sideInset: CGFloat
            switch component.style {
            case .floating: sideInset = 16.0
            case .chat: sideInset = 12.0
            case .list: sideInset = 0.0
            }
            
            var size = CGSize(width: availableSize.width, height: 0.0)
            
            var isFirstPanel = true
            
            if let tabs = component.tabs {
                let tabsView: ComponentView<Empty>
                var tabsTransition = transition
                if let current = self.tabsView {
                    tabsView = current
                } else {
                    tabsTransition = tabsTransition.withAnimation(.none)
                    tabsView = ComponentView()
                    self.tabsView = tabsView
                }
                let tabsSize = tabsView.update(
                    transition: tabsTransition,
                    component: tabs,
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 40.0)
                )
                let tabsFrame = CGRect(origin: CGPoint(x: 0.0, y: size.height), size: tabsSize)
                if let tabsComponentView = tabsView.view {
                    if tabsComponentView.superview == nil {
                        self.contentContainer.addSubview(tabsComponentView)
                        if let tabsComponentView = tabsComponentView as? HeaderPanelContainerChildView {
                            tabsComponentView.setOverlayContainerView(overlayContainerView: self.backgroundContainer.contentView)
                        }
                        transition.animateAlpha(view: tabsComponentView, from: 0.0, to: 1.0)
                    }
                    tabsTransition.setFrame(view: tabsComponentView, frame: tabsFrame)
                }
                size.height += tabsSize.height
                isFirstPanel = false
            } else if let tabsView = self.tabsView {
                self.tabsView = nil
                if let tabsComponentView = tabsView.view {
                    transition.setAlpha(view: tabsComponentView, alpha: 0.0, completion: { [weak tabsComponentView] _ in
                        tabsComponentView?.removeFromSuperview()
                    })
                }
            }
            
            var validPanelKeys: [AnyHashable] = []
            for panel in component.panels {
                validPanelKeys.append(panel.key)
                
                var panelTransition = transition
                let panelView: PanelItemView
                if let current = self.panelViews[panel.key] {
                    panelView = current
                } else {
                    panelTransition = panelTransition.withAnimation(.none)
                    panelView = PanelItemView()
                    self.panelViews[panel.key] = panelView
                    self.contentContainer.layer.insertSublayer(panelView.separator, at: 0)
                    self.contentContainer.addSubview(panelView)
                }
                
                let panelSize = panelView.view.update(
                    transition: panelTransition,
                    component: panel.component,
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 10000.0)
                )
                let panelFrame = CGRect(origin: CGPoint(x: 0.0, y: size.height), size: panelSize)
                if let panelComponentView = panelView.view.view {
                    if panelComponentView.superview == nil {
                        panelView.addSubview(panelComponentView)
                        transition.animateAlpha(view: panelView, from: 0.0, to: 1.0)
                        panelView.separator.opacity = 0.0
                        panelView.clipsToBounds = true
                        if isAnimatingReplacement {
                            panelView.frame = panelFrame
                        } else {
                            panelView.frame = CGRect(origin: panelFrame.origin, size: CGSize(width: panelFrame.width, height: 0.0))
                        }
                    }
                    
                    panelView.separator.backgroundColor = component.theme.list.itemPlainSeparatorColor.cgColor
                    
                    let isFrameUpdated = panelComponentView.frame != panelFrame
                    transition.setFrame(view: panelView, frame: panelFrame, completion: { [weak panelView] completed in
                        if let panelView, completed, isFrameUpdated {
                            panelView.clipsToBounds = false
                        }
                    })
                    panelTransition.setFrame(view: panelComponentView, frame: CGRect(origin: CGPoint(), size: panelFrame.size))
                    panelTransition.setFrame(layer: panelView.separator, frame: CGRect(origin: panelFrame.origin, size: CGSize(width: panelFrame.width, height: UIScreenPixel)))
                    
                    transition.setAlpha(layer: panelView.separator, alpha: isFirstPanel ? 0.0 : 1.0)
                }
                size.height += panelSize.height
                isFirstPanel = false
            }
            
            var removedPanelKeys: [AnyHashable] = []
            for (key, panelView) in self.panelViews {
                if !validPanelKeys.contains(key) {
                    removedPanelKeys.append(key)
                    transition.setAlpha(view: panelView, alpha: 0.0, completion: { [weak panelView] _ in
                        panelView?.removeFromSuperview()
                    })
                    let separator = panelView.separator
                    transition.setAlpha(layer: separator, alpha: 0.0, completion: { [weak separator] _ in
                        separator?.removeFromSuperlayer()
                    })
                    if !isAnimatingReplacement {
                        panelView.clipsToBounds = true
                        transition.setFrame(view: panelView, frame: CGRect(origin: panelView.frame.origin, size: CGSize(width: panelView.bounds.width, height: 0.0)))
                    }
                }
            }
            for key in removedPanelKeys {
                self.panelViews.removeValue(forKey: key)
            }
            
            let backgroundSize = CGSize(width: size.width, height: max(40.0, size.height))
            
            transition.setFrame(view: self.backgroundContainer, frame: CGRect(origin: CGPoint(), size: backgroundSize).insetBy(dx: -32.0, dy: -32.0))
            self.backgroundContainer.update(size: CGSize(width: backgroundSize.width + 32.0 * 2.0, height: backgroundSize.height + 32.0 * 2.0), isDark: component.theme.overallDarkAppearance, transition: transition)
            
            let backgroundFrame = CGRect(origin: CGPoint(x: 32.0 + sideInset, y: 32.0), size: CGSize(width: size.width - sideInset * 2.0, height: backgroundSize.height))
            
            var panelCount = 0
            if component.tabs != nil {
                panelCount += 1
            }
            panelCount += component.panels.count
            var cornerRadius: CGFloat = 0.0
            if component.style == .list {
                cornerRadius = 0.0
            } else if component.style == .chat {
                cornerRadius = min(component.quietConversationAccessory ? 16.0 : (panelCount == 1 ? 22.0 : 18.0), backgroundFrame.height * 0.5)
            } else if panelCount == 1 && (component.hasPlayer || backgroundFrame.height <= 50.0) {
                cornerRadius = min(backgroundFrame.width, backgroundFrame.height) * 0.5
            } else {
                cornerRadius = 20.0
            }
            
            transition.setFrame(view: self.backgroundView, frame: backgroundFrame)
            let tint: GlassBackgroundView.TintColor.Kind
            let hasPlayer = component.hasPlayer
            let needsSolidBackground = UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled || (component.quietConversationAccessory && ProcessInfo.processInfo.isLowPowerModeEnabled)
            if needsSolidBackground || (component.style == .list && !hasPlayer) {
                tint = .custom(style: .default, color: component.theme.rootController.navigationBar.opaqueBackgroundColor)
            } else if component.quietConversationAccessory {
                // Content accessory, not another animated navigation control.
                tint = .custom(style: .default, color: component.theme.rootController.navigationBar.opaqueBackgroundColor.withAlphaComponent(0.92))
            } else {
                tint = component.preferClearGlass ? .clear : .panel
            }
            self.backgroundView.update(size: backgroundFrame.size, cornerRadius: cornerRadius, isDark: component.theme.overallDarkAppearance, tintColor: .init(kind: tint), isInteractive: component.style == .floating && !needsSolidBackground, transition: transition)
            
            transition.setAlpha(view: self.backgroundContainer, alpha: (component.tabs != nil || !component.panels.isEmpty) ? 1.0 : 0.0)
            
            transition.setFrame(view: self.contentContainer, frame: CGRect(origin: CGPoint(), size: backgroundFrame.size))
            
            transition.setCornerRadius(layer: self.contentContainer.layer, cornerRadius: min(cornerRadius, backgroundFrame.height * 0.5))
            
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
