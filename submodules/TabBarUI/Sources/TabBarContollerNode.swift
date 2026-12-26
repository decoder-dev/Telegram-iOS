import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import ComponentFlow
import ComponentDisplayAdapters
import TabBarComponent
import TabBarLayout
import GlassControls

final class TabBarControllerNode: ASDisplayNode {
    private struct Params: Equatable {
        let tabBarLayout: BananaTabBarLayout
        let showsSearch: Bool
        let layout: ContainerViewLayout
        let toolbar: Toolbar?
        let isTabBarHidden: Bool
        let currentControllerSearchState: ViewController.TabBarSearchState?
        /// The side placement depends on it, and with it the bottom inset the tab gets.
        let itemCount: Int
        
        init(
            layout: ContainerViewLayout,
            toolbar: Toolbar?,
            isTabBarHidden: Bool,
            currentControllerSearchState: ViewController.TabBarSearchState?,
            itemCount: Int
        ) {
            let tabBarLayout = BananaTabBarLayout.current
            self.tabBarLayout = tabBarLayout
            self.showsSearch = tabBarLayout.showsSearch(hideChatListSearch: BananaChatListHeader.current.hidesSearch)
            self.layout = layout
            self.toolbar = toolbar
            self.isTabBarHidden = isTabBarHidden
            self.currentControllerSearchState = currentControllerSearchState
            self.itemCount = itemCount
        }
    }
    
    private struct LayoutResult {
        let params: Params
        let bottomInset: CGFloat?
        
        init(params: Params, bottomInset: CGFloat?) {
            self.params = params
            self.bottomInset = bottomInset
        }
    }
    
    private final class View: UIView {
        var onLayout: (() -> Void)?
        
        override func layoutSubviews() {
            super.layoutSubviews()
            
            self.onLayout?()
        }
    }
    
    private var theme: PresentationTheme
    private var strings: PresentationStrings
    private var contentFontSize: CGFloat
    private let itemSelected: (Int, Bool, [ASDisplayNode]) -> Void
    private let itemHasDoubleTapAction: (Int) -> Bool
    private let itemDoubleTapped: (Int) -> Void
    private let contextAction: (Int, ContextExtractedContentContainingView, ContextGesture) -> Void
    
    private let tabBarView = ComponentView<Empty>()
    
    private let disabledOverlayNode: ASDisplayNode
    private var toolbar: ComponentView<Empty>?
    private let toolbarActionSelected: (ToolbarActionOption) -> Void
    private let disabledPressed: () -> Void
    private let activateSearch: () -> Void
    private let deactivateSearch: () -> Void
    
    private(set) var tabBarItems: [TabBarNodeItem] = []
    private(set) var selectedIndex: Int = 0

    private weak var currentController: ViewController?
    
    private var layoutResult: LayoutResult?
    private var tabSettingsObservers: [NSObjectProtocol] = []
    /// What the last layout pass applied to the bar; its placement is nil while the bar is horizontal.
    private var appliedPlacement: TabBarAppliedPlacement?
    private var isUpdateRequested: Bool = false
    private var isChangingSelectedIndex: Bool = false
    
    deinit {
        for tabSettingsObserver in self.tabSettingsObservers {
            NotificationCenter.default.removeObserver(tabSettingsObserver)
        }
    }

    func setCurrentController(_ controller: ViewController?, isInPlace: Bool = false) -> () -> Void {
        guard controller !== self.currentController else {
            return {}
        }
        
        let previousNode = self.currentController?.displayNode
        self.setCompactForScrolling(false)
        self.currentController = controller
        if let currentControllerNode = self.currentController?.displayNode {
            if !(isInPlace && currentControllerNode.supernode === self) {
                if let previousNode {
                    self.insertSubnode(currentControllerNode, aboveSubnode: previousNode)
                } else {
                    self.insertSubnode(currentControllerNode, at: 0)
                }
            }
            if let tabBarView = self.tabBarView.view {
                self.view.bringSubviewToFront(tabBarView)
            }
        }
        
        return { [weak self, weak previousNode] in
            if previousNode !== self?.currentController?.displayNode {
                previousNode?.removeFromSupernode()
            }
        }
    }
    
    /// Puts the content of a tab next to the current one into the hierarchy for a swipe between tabs: right above the
    /// current tab's content (the two are side by side), so under the bar.
    func insertNeighbourController(_ controller: ViewController) {
        let neighbourNode = controller.displayNode
        if let currentNode = self.currentController?.displayNode, currentNode !== neighbourNode, currentNode.supernode === self {
            self.insertSubnode(neighbourNode, aboveSubnode: currentNode)
        } else {
            self.insertSubnode(neighbourNode, at: 0)
        }
    }
    
    /// The bottom inset the last layout pass gave the current tab; nil before one, and when the tab keeps its own.
    var currentBottomInset: CGFloat? {
        return self.layoutResult?.bottomInset
    }

    var currentSearchNode: ASDisplayNode? {
        if let tabBarComponentView = self.tabBarView.view as? TabBarComponent.View {
            return tabBarComponentView.currentSearchNode
        }
        return nil
    }
    
    init(theme: PresentationTheme, strings: PresentationStrings, contentFontSize: CGFloat = 17.0, itemSelected: @escaping (Int, Bool, [ASDisplayNode]) -> Void, itemHasDoubleTapAction: @escaping (Int) -> Bool, itemDoubleTapped: @escaping (Int) -> Void, contextAction: @escaping (Int, ContextExtractedContentContainingView, ContextGesture) -> Void, swipeAction: @escaping (Int, TabBarItemSwipeDirection) -> Void, toolbarActionSelected: @escaping (ToolbarActionOption) -> Void, disabledPressed: @escaping () -> Void, activateSearch: @escaping () -> Void, deactivateSearch: @escaping () -> Void) {
        self.theme = theme
        self.strings = strings
        self.contentFontSize = contentFontSize
        self.itemSelected = itemSelected
        self.itemHasDoubleTapAction = itemHasDoubleTapAction
        self.itemDoubleTapped = itemDoubleTapped
        self.contextAction = contextAction
        self.disabledOverlayNode = ASDisplayNode()
        self.disabledOverlayNode.backgroundColor = theme.rootController.tabBar.backgroundColor.withAlphaComponent(0.5)
        self.disabledOverlayNode.alpha = 0.0
        self.toolbarActionSelected = toolbarActionSelected
        self.disabledPressed = disabledPressed
        self.activateSearch = activateSearch
        self.deactivateSearch = deactivateSearch

        super.init()
        for name in [BananaTabBarLayout.didChangeNotification, BananaChatListHeader.didChangeNotification] {
            self.tabSettingsObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, let result = self.layoutResult else { return }
                let _ = self.containerLayoutUpdated(result.params.layout, toolbar: result.params.toolbar, transition: UIAccessibility.isReduceMotionEnabled ? .immediate : .animated(duration: tabBarLayoutAnimationDuration, curve: .spring))
            })
        }
        
        for name in [UIAccessibility.voiceOverStatusDidChangeNotification, UIAccessibility.reduceMotionStatusDidChangeNotification, UIContentSizeCategory.didChangeNotification] {
            self.tabSettingsObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.compactForScrolling else { return }
                // These changes do not invalidate the cached container parameters.
                self.setCompactForScrolling(false)
            })
        }

        self.setViewBlock({
            return View(frame: CGRect())
        })
        
        (self.view as? View)?.onLayout = { [weak self] in
            guard let self else {
                return
            }
            if self.isUpdateRequested {
                self.isUpdateRequested = false
                if let layoutResult = self.layoutResult {
                    let _ = self.updateImpl(params: layoutResult.params, transition: .immediate)
                }
            }
        }
        
        self.backgroundColor = theme.list.plainBackgroundColor
        
        //self.addSubnode(self.tabBarNode)
        //self.addSubnode(self.disabledOverlayNode)
    }
    
    override func didLoad() {
        super.didLoad()
        
        self.disabledOverlayNode.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.disabledTapGesture(_:))))
    }
    
    @objc private func disabledTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.disabledPressed()
        }
    }
    
    func updateTheme(_ theme: PresentationTheme) {
        self.theme = theme
        self.backgroundColor = theme.list.plainBackgroundColor
        
        self.disabledOverlayNode.backgroundColor = theme.rootController.tabBar.backgroundColor.withAlphaComponent(0.5)
        if self.isNodeLoaded {
            self.requestUpdate()
        }
    }
    
    func updateContentFontSize(_ contentFontSize: CGFloat) {
        if self.contentFontSize != contentFontSize {
            self.contentFontSize = contentFontSize
            if self.isNodeLoaded {
                self.requestUpdate()
            }
        }
    }
    
    func updateIsTabBarEnabled(_ value: Bool, transition: ContainedViewLayoutTransition) {
        transition.updateAlpha(node: self.disabledOverlayNode, alpha: value ? 0.0 : 1.0)
    }
    
    private var compactForScrolling = false

    func setCompactForScrolling(_ compact: Bool) {
        guard compact != self.compactForScrolling, let result = self.layoutResult, self.tabBarView.view != nil else { return }
        let params = result.params
        let next = compact && !self.tabBarHidden && params.toolbar == nil
            && params.layout.metrics.widthClass == .compact && params.layout.size.height > params.layout.size.width
            && params.currentControllerSearchState?.isActive != true
            && !UIAccessibility.isVoiceOverRunning && !UIAccessibility.isReduceMotionEnabled
            && !self.view.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        guard self.compactForScrolling != next else { return }
        self.compactForScrolling = next
        // Preserve the list's content inset while the labels disappear. A moving
        // bottom inset would also move the last row under the user's finger.
        // Drive the compact/expanded layout through `updateImpl` so the glass bar,
        // items, badges and height share one transition instead of a mid-drag
        // snapshot of the live glass.
        let transition: ContainedViewLayoutTransition = UIAccessibility.isReduceMotionEnabled ? .immediate : .animated(duration: tabBarLayoutAnimationDuration, curve: .spring)
        let _ = self.updateImpl(params: params, transition: transition)
    }

    var tabBarHidden = false {
        didSet {
            if self.tabBarHidden != oldValue {
                self.requestUpdate()
            }
        }
    }
    
    /// Where the bar goes in `layout` when it is vertical, nil for the horizontal bar. Every path that lays
    /// out a tab asks this, so they agree on whether the bar's inset applies.
    func sidePlacement(for layout: ContainerViewLayout) -> TabBarSidePlacement? {
        return tabBarSidePlacement(layout: layout, itemCount: self.tabBarItems.count)
    }
    
    /// The bottom inset the current tab gets, or nil to leave the tab's own.
    func containerLayoutUpdated(_ layout: ContainerViewLayout, toolbar: Toolbar?, transition: ContainedViewLayoutTransition) -> CGFloat? {
        let params = Params(layout: layout, toolbar: toolbar, isTabBarHidden: self.tabBarHidden, currentControllerSearchState: self.currentController?.tabBarSearchState, itemCount: self.tabBarItems.count)
        if let layoutResult = self.layoutResult, layoutResult.params == params {
            return layoutResult.bottomInset
        } else {
            if case .tablet = params.layout.deviceMetrics.type, self.layoutResult?.params.layout.inputHeight != params.layout.inputHeight {
                keyboardFrameLog("TabBar inputHeight=\(String(describing: params.layout.inputHeight)) width=\(params.layout.size.width)")
            }
            let bottomInset = self.updateImpl(params: params, transition: transition)
            self.layoutResult = LayoutResult(params: params, bottomInset: bottomInset)
            return bottomInset
        }
    }
    
    private func requestUpdate() {
        self.isUpdateRequested = true
        self.view.setNeedsLayout()
    }
    
    private func updateImpl(params: Params, transition: ContainedViewLayoutTransition) -> CGFloat? {
        var panelsBottomInset: CGFloat = params.layout.insets(options: []).bottom
        if params.layout.metrics.widthClass == .regular, let inputHeight = params.layout.inputHeight, inputHeight != 0.0 {
            panelsBottomInset = inputHeight + 8.0
        }
        panelsBottomInset = tabBarFloatingBottomInset(bottomInset: panelsBottomInset)

        let sidePlacement = self.sidePlacement(for: params.layout)
        if sidePlacement != nil || params.toolbar != nil || params.currentControllerSearchState?.isActive == true || self.tabBarHidden || params.layout.size.width >= params.layout.size.height {
            self.compactForScrolling = false
        }
        let isCompact = self.compactForScrolling || tabBarIsCompact(layout: params.layout, sidePlacement: sidePlacement)
        // Where iOS 27 would switch its tab bar to the wide variant (a vertically compact phone, the bar at least
        // 568pt wide), the bar keeps its own horizontal layout; elsewhere a horizontal bar takes iOS 27's portrait one.
        let isWide = params.layout.size.width > params.layout.size.height && params.layout.size.width >= 568.0
        let isSystemLayout = sidePlacement == nil && !isCompact && !isWide

        var keyboardBottomInset: CGFloat = 0.0
        if let currentController = self.currentController {
            if params.showsSearch, let tabBarSearchState = currentController.tabBarSearchState, tabBarSearchState.isActive, let inputHeight = params.layout.inputHeight, inputHeight != 0.0 {
                keyboardBottomInset = inputHeight + 8.0
            }
        }

        var sideInset: CGFloat = 12.0
        if max(panelsBottomInset, keyboardBottomInset) <= 28.0 {
            sideInset = 20.0
        }

        let tabBarBottomInset: CGFloat
        let tabBarSideInset: CGFloat
        if isSystemLayout || self.compactForScrolling {
            // iOS 27 floats the bar at least 21pt above the bottom edge and from the sides (`minimumPlatterInsets`),
            // and higher by as much as the safe area reaches past the home affordance's 21pt allowance in a 34pt
            // portrait inset.
            tabBarBottomInset = max(max(21.0, params.layout.insets(options: []).bottom - 13.0), keyboardBottomInset)
            tabBarSideInset = 21.0
        } else {
            tabBarBottomInset = max(panelsBottomInset, keyboardBottomInset)
            tabBarSideInset = sideInset
        }

        // A floating bar stays centred even with asymmetric cutouts. The background
        // can extend to the screen edge, but the controls stay in the safe area.
        let safeSide = max(params.layout.safeInsets.left, params.layout.safeInsets.right)
        let horizontalInset = sidePlacement == nil ? max(tabBarSideInset, safeSide) : tabBarSideInset

        let previousAppliedPlacement = self.tabBarView.view == nil ? nil : self.appliedPlacement
        let appliedPlacement = TabBarAppliedPlacement(placement: sidePlacement, containerSize: params.layout.size, isHidden: self.tabBarHidden)
        self.appliedPlacement = appliedPlacement
        // Folding or unfolding switches the axis without animation. A rotation that moves the vertical bar
        // fades it from its old place to its new one instead of moving it across the screen.
        var transition: ContainedViewLayoutTransition = UIAccessibility.isReduceMotionEnabled ? .immediate : transition
        var tabBarFrameTransition = transition
        var crossfadeDuration: Double?
        switch tabBarPlacementChange(from: previousAppliedPlacement, to: appliedPlacement) {
        case .animate:
            break
        case .immediate:
            transition = .immediate
            tabBarFrameTransition = .immediate
        case .crossfade:
            tabBarFrameTransition = .immediate
            if case let .animated(duration, _) = transition {
                crossfadeDuration = duration
            }
        }
        
        var selectedId: AnyHashable?
        if self.selectedIndex < self.tabBarItems.count {
            selectedId = ObjectIdentifier(self.tabBarItems[self.selectedIndex].item)
        }
        var tabBarTransition = ComponentTransition(transition)
        if self.isChangingSelectedIndex {
            self.isChangingSelectedIndex = false
            tabBarTransition = UIAccessibility.isReduceMotionEnabled ? .immediate : .spring(duration: tabBarLayoutAnimationDuration)
        }
        if self.tabBarView.view == nil {
            tabBarTransition = .immediate
        }
        let tabBarSize = self.tabBarView.update(
            transition: tabBarTransition,
            component: AnyComponent(TabBarComponent(
                theme: self.theme,
                strings: self.strings,
                contentFontSize: self.contentFontSize,
                items: self.tabBarItems.map { item in
                    let itemId = AnyHashable(ObjectIdentifier(item.item))
                    
                    let index = self.tabBarItems.firstIndex(where: { AnyHashable(ObjectIdentifier($0.item)) == itemId }) ?? 0
                    
                    return TabBarComponent.Item(
                        content: .tabBarItem(item.item),
                        action: { [weak self] isLongTap in
                            guard let self else {
                                return
                            }
                            if let index = self.tabBarItems.firstIndex(where: { AnyHashable(ObjectIdentifier($0.item)) == itemId }) {
                                self.itemSelected(index, isLongTap, [])
                            }
                        },
                        doubleTapAction: self.itemHasDoubleTapAction(index) ? { [weak self] in
                            guard let self else {
                                return
                            }
                            if let index = self.tabBarItems.firstIndex(where: { AnyHashable(ObjectIdentifier($0.item)) == itemId }) {
                                self.itemDoubleTapped(index)
                            }
                        } : nil,
                        contextAction: { [weak self] gesture, sourceView in
                            guard let self else {
                                return
                            }
                            if let index = self.tabBarItems.firstIndex(where: { AnyHashable(ObjectIdentifier($0.item)) == itemId }) {
                                self.contextAction(index, sourceView, gesture)
                            }
                        }
                    )
                },
                search: sidePlacement != nil || !params.showsSearch ? nil : self.currentController?.tabBarSearchState.flatMap { tabBarSearchState in
                    return TabBarComponent.Search(
                        isActive: tabBarSearchState.isActive,
                        activate: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.activateSearch()
                        },
                        deactivate: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.deactivateSearch()
                        }
                    )
                },
                selectedId: selectedId,
                outerInsets: UIEdgeInsets(top: 0.0, left: horizontalInset, bottom: tabBarBottomInset, right: horizontalInset),
                axis: sidePlacement == nil ? .horizontal : .vertical,
                isCompact: isCompact,
                layout: params.tabBarLayout,
                usesClassicAppearance: false
            )),
            environment: {},
            containerSize: sidePlacement?.frame.size ?? CGSize(width: max(1.0, params.layout.size.width - horizontalInset * 2.0), height: 100.0)
        )
        let tabBarFrame: CGRect
        if let sidePlacement {
            tabBarFrame = self.tabBarHidden ? sidePlacement.hiddenFrame(containerWidth: params.layout.size.width) : sidePlacement.frame
        } else {
            let centeredX: CGFloat
            if isSystemLayout {
                // UIKit rounds the centered bar to pixels half away from zero.
                centeredX = floor((params.layout.size.width - tabBarSize.width) * 0.5 * UIScreenScale + 0.5) / UIScreenScale
            } else {
                centeredX = floor((params.layout.size.width - tabBarSize.width) * 0.5)
            }
            tabBarFrame = CGRect(origin: CGPoint(x: centeredX, y: params.layout.size.height - (self.tabBarHidden ? 0.0 : (tabBarSize.height + tabBarBottomInset))), size: tabBarSize)
        }
        
        if let tabBarComponentView = self.tabBarView.view {
            if tabBarComponentView.superview == nil {
                self.view.addSubview(tabBarComponentView)
            }
            let tabBarAlpha: CGFloat = params.toolbar == nil ? 1.0 : 0.0
            if let crossfadeDuration, let previousAppliedPlacement, let previousPlacement = previousAppliedPlacement.placement {
                if !previousAppliedPlacement.isHidden && tabBarComponentView.alpha > 0.0, let snapshotView = tabBarComponentView.snapshotView(afterScreenUpdates: false) {
                    snapshotView.frame = previousPlacement.movedFrame(from: previousAppliedPlacement.containerSize, to: params.layout.size)
                    self.view.insertSubview(snapshotView, aboveSubview: tabBarComponentView)
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: crossfadeDuration * 0.5, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                        snapshotView?.removeFromSuperview()
                    })
                }
                if !self.tabBarHidden && tabBarAlpha > 0.0 {
                    tabBarComponentView.layer.animateAlpha(from: 0.0, to: tabBarAlpha, duration: crossfadeDuration * 0.5, delay: crossfadeDuration * 0.5)
                }
            }
            tabBarFrameTransition.updateFrame(view: tabBarComponentView, frame: tabBarFrame)
            transition.updateAlpha(layer: tabBarComponentView.layer, alpha: tabBarAlpha)
            // A hidden bar is moved below the screen, not removed: VoiceOver must not reach it there.
            tabBarComponentView.accessibilityElementsHidden = self.tabBarHidden
        }
        
        tabBarFrameTransition.updateFrame(node: self.disabledOverlayNode, frame: tabBarFrame)
        
        let toolbarHeight = 44.0
        let toolbarFrame: CGRect
        if sidePlacement != nil {
            toolbarFrame = tabBarSideToolbarFrame(layout: params.layout, sideMargin: sideInset, bottomInset: panelsBottomInset, height: toolbarHeight)
        } else {
            let toolbarInset = max(sideInset, safeSide)
            toolbarFrame = CGRect(origin: CGPoint(x: toolbarInset, y: params.layout.size.height - panelsBottomInset - toolbarHeight), size: CGSize(width: max(1.0, params.layout.size.width - toolbarInset * 2.0), height: toolbarHeight))
        }

        if let toolbarData = params.toolbar {
            let toolbar: ComponentView<Empty>
            var toolbarTransition = ComponentTransition(transition)
            if let current = self.toolbar {
                toolbar = current
            } else {
                toolbar = ComponentView()
                self.toolbar = toolbar
                toolbarTransition = .immediate
            }

            let _ = toolbar.update(
                transition: toolbarTransition,
                component: AnyComponent(GlassControlPanelComponent(
                    theme: self.theme,
                    leftItem: toolbarData.leftAction.flatMap { value in
                        return GlassControlPanelComponent.Item(
                            items: [GlassControlGroupComponent.Item(
                                id: "left_" + value.title,
                                content: .text(value.title),
                                foregroundColor: value.customTitleColor,
                                action: value.isEnabled ? { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.toolbarActionSelected(.left)
                                } : nil
                            )],
                            background: .panel
                        )
                    },
                    centralItem: toolbarData.middleAction.flatMap { value in
                        return GlassControlPanelComponent.Item(
                            items: [GlassControlGroupComponent.Item(
                                id: "right_" + value.title,
                                content: .text(value.title),
                                foregroundColor: value.customTitleColor,
                                action: value.isEnabled ? { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.toolbarActionSelected(.middle)
                                } : nil
                            )],
                            background: .panel
                        )
                    },
                    rightItem: toolbarData.rightAction.flatMap { value in
                        return GlassControlPanelComponent.Item(
                            items: [GlassControlGroupComponent.Item(
                                id: "right_" + value.title,
                                content: .text(value.title),
                                foregroundColor: value.customTitleColor,
                                action: value.isEnabled ? { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.toolbarActionSelected(.right)
                                } : nil
                            )],
                            background: .panel
                        )
                    },
                    centerAlignmentIfPossible: true,
                    fontSize: self.contentFontSize
                )),
                environment: {},
                containerSize: toolbarFrame.size
            )

            if let toolbarView = toolbar.view {
                if toolbarView.superview == nil {
                    self.view.addSubview(toolbarView)
                    toolbarView.alpha = 0.0
                }
                toolbarTransition.setFrame(view: toolbarView, frame: toolbarFrame)
                ComponentTransition(transition).setAlpha(view: toolbarView, alpha: 1.0)
            }
        } else if let toolbar = self.toolbar {
            self.toolbar = nil
            if let toolbarView = toolbar.view {
                ComponentTransition(transition).setAlpha(view: toolbarView, alpha: 0.0, completion: { [weak toolbarView] _ in
                    toolbarView?.removeFromSuperview()
                })
            }
        }

        if sidePlacement != nil {
            // The content already keeps clear of the strip through the side safe inset; only the edit
            // toolbar at the bottom needs an inset.
            return params.toolbar != nil ? panelsBottomInset + toolbarHeight : nil
        }
        return params.layout.size.height - tabBarFrame.minY
    }
    
    func frameForControllerTab(at index: Int) -> CGRect? {
        guard let tabBarView = self.tabBarView.view as? TabBarComponent.View else {
            return nil
        }
        guard let itemFrame = tabBarView.frameForItem(at: index) else {
            return nil
        }
        return self.view.convert(itemFrame, from: tabBarView)
    }
    
    func isPointInsideContentArea(point: CGPoint) -> Bool {
        guard let tabBarView = self.tabBarView.view else {
            return false
        }
        if let sidePlacement = self.appliedPlacement?.placement {
            switch sidePlacement.edge {
            case .left:
                return point.x > tabBarView.frame.maxX
            case .right:
                return point.x < tabBarView.frame.minX
            }
        }
        if point.y < tabBarView.frame.minY {
            return true
        }
        return false
    }
    
    func updateTabBarItems(items: [TabBarNodeItem]) {
        self.tabBarItems = items
        self.requestUpdate()
    }
    
    func updateSelectedIndex(index: Int) {
        self.selectedIndex = index
        self.isChangingSelectedIndex = true
        self.requestUpdate()
    }
}
