import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import ActivityIndicator
import ComponentFlow
import EmojiStatusComponent
import AnimationCache
import MultiAnimationRenderer
import TelegramCore
import ComponentDisplayAdapters
import AccountContext

private let baseTitleFont = Font.with(size: 17.0, design: .regular, weight: .semibold, traits: [.monospacedNumbers])

public struct NetworkStatusTitle: Equatable {
    public enum Status: Equatable {
        case premium
        case emoji(PeerEmojiStatus)
    }
    
    public var text: String
    public var activity: Bool
    public var waitingForNetwork: Bool
    public var hasProxy: Bool
    public var connectsViaProxy: Bool
    public var isPasscodeSet: Bool
    public var isManuallyLocked: Bool
    public var peerStatus: Status?
    
    public init(
        text: String,
        activity: Bool,
        waitingForNetwork: Bool = false,
        hasProxy: Bool,
        connectsViaProxy: Bool,
        isPasscodeSet: Bool,
        isManuallyLocked: Bool,
        peerStatus: Status?
    ) {
        self.text = text
        self.activity = activity
        self.waitingForNetwork = waitingForNetwork
        self.hasProxy = hasProxy
        self.connectsViaProxy = connectsViaProxy
        self.isPasscodeSet = isPasscodeSet
        self.isManuallyLocked = isManuallyLocked
        self.peerStatus = peerStatus
    }
}

public final class ChatListTitleView: UIView, NavigationBarTitleView, NavigationBarTitleTransitionNode {
    private let context: AccountContext
    private var titleFont = baseTitleFont

    private func refreshTitleText() {
        // Scale when the text or traits change, outside the per-frame scroll layout.
        self.titleFont = UIFontMetrics(forTextStyle: .headline).scaledFont(for: baseTitleFont, maximumPointSize: 22.0, compatibleWith: self.traitCollection)
        self.titleNode.attributedText = NSAttributedString(string: self.title.text, font: self.titleFont, textColor: self.theme.rootController.navigationBar.primaryTextColor)
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != self.traitCollection.preferredContentSizeCategory || previousTraitCollection?.layoutDirection != self.traitCollection.layoutDirection {
            self.refreshTitleText()
            self.setNeedsLayout()
            self.requestUpdate?(.immediate)
        }
    }

    public let titleNode: ImmediateTextNode
    public var titleTextAlpha: CGFloat = 1.0 {
        didSet {
            self.titleNode.alpha = self.titleTextAlpha * (self.buttonView.isHighlighted ? 0.4 : 1.0)
            // The status sticker belongs to the title: it fades out with it while the large title is shown.
            self.titleCredibilityIconView?.alpha = (self.title.activity ? 0.0 : 1.0) * self.titleTextAlpha
        }
    }
    private let lockView: ChatListTitleLockView
    private weak var lockSnapshotView: UIView?
    private let activityIndicator: ActivityIndicator
    private let offlineIcon = UIImageView(image: UIImage(systemName: "wifi.slash"))
    private let connectionButton = UIButton(type: .custom)
    private var connectionDelay: DispatchWorkItem?
    private let buttonView: HighlightTrackingButton
    private let proxyNode: ChatTitleProxyNode
    private let proxyButton: HighlightTrackingButton
    private var titleCredibilityIconView: ComponentHostView<Empty>?
    private let animationCache: AnimationCache
    private let animationRenderer: MultiAnimationRenderer
    
    public var requestUpdate: ((ContainedViewLayoutTransition) -> Void)?
    public var openStatusSetup: ((UIView) -> Void)?
    
    private var validLayout: CGSize?
    
    public var manualLayout: Bool = false
    
    private var _title: NetworkStatusTitle = NetworkStatusTitle(text: "", activity: false, hasProxy: false, connectsViaProxy: false, isPasscodeSet: false, isManuallyLocked: false, peerStatus: nil)
    public var title: NetworkStatusTitle {
        get {
            return self._title
        }
        set {
            self.setTitle(newValue, animated: false)
        }
    }
    
    public func setTitle(_ title: NetworkStatusTitle, animated: Bool) {
        let animated = animated && !UIAccessibility.isReduceMotionEnabled
        let oldValue = self._title
        self._title = title
        
        if self._title != oldValue {
            self.refreshTitleText()
            self.buttonView.accessibilityLabel = self.title.text
            self.activityIndicator.isHidden = !title.activity || title.waitingForNetwork
            self.offlineIcon.isHidden = !title.activity || !title.waitingForNetwork
            if oldValue.activity != title.activity {
                self.updateConnectionDelay()
            }
           
            self.proxyButton.isHidden = !self.title.hasProxy
            if self.title.connectsViaProxy {
                self.proxyNode.status = self.title.activity ? .connecting : .connected
            } else {
                self.proxyNode.status = .available
            }
            
            let proxyIsHidden = !self.title.hasProxy
            let previousProxyIsHidden = self.proxyNode.isHidden
            if proxyIsHidden != previousProxyIsHidden && !UIAccessibility.isReduceMotionEnabled {
                if proxyIsHidden {
                    if let snapshotView = self.proxyNode.view.snapshotContentTree() {
                        snapshotView.frame = self.proxyNode.frame
                        self.proxyNode.view.superview?.insertSubview(snapshotView, aboveSubview: self.proxyNode.view)
                        snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                            snapshotView?.removeFromSuperview()
                        })
                    }
                } else {
                    self.proxyNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.15)
                }
            }
            self.proxyNode.isHidden = !self.title.hasProxy
            
            self.buttonView.isHidden = !self.title.isPasscodeSet
            self.updateConnectionAccessibility()
            self.titleNode.accessibilityLabel = self.title.text
            self.titleNode.accessibilityTraits = .header
            if self.title.isPasscodeSet && !self.title.activity {
                if self.lockView.isHidden && animated {
                    self.lockView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.15)
                }
                self.lockView.isHidden = false
            } else {
                if !self.lockView.isHidden && animated {
                    if let snapshotView = self.lockView.snapshotContentTree() {
                        self.lockSnapshotView = snapshotView
                        snapshotView.frame = self.lockView.frame
                        self.lockView.superview?.insertSubview(snapshotView, aboveSubview: self.lockView)
                        snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                            snapshotView?.removeFromSuperview()
                        })
                    }
                }
                self.lockView.isHidden = true
            }
            self.lockView.updateTheme(self.theme)
            
            let animateStatusTransition = !UIAccessibility.isReduceMotionEnabled && !oldValue.text.isEmpty && oldValue.peerStatus != title.peerStatus
            
            if let peerStatus = title.peerStatus {
                let statusContent: EmojiStatusComponent.Content
                var statusParticleColor: UIColor?
                switch peerStatus {
                case .premium:
                    statusContent = .premium(color: self.theme.list.itemAccentColor)
                case let .emoji(emojiStatus):
                    statusContent = .animation(content: .customEmoji(fileId: emojiStatus.fileId), size: CGSize(width: 22.0, height: 22.0), placeholderColor: self.theme.list.mediaPlaceholderColor, themeColor: self.theme.list.itemAccentColor, loopMode: .count(2))
                    if let color = emojiStatus.color {
                        statusParticleColor = UIColor(rgb: UInt32(bitPattern: color))
                    }
                }
                
                var titleCredibilityIconTransition: ComponentTransition
                if animateStatusTransition {
                    titleCredibilityIconTransition = ComponentTransition(animation: .curve(duration: 0.2, curve: .easeInOut))
                } else {
                    titleCredibilityIconTransition = .immediate
                }
                let titleCredibilityIconView: ComponentHostView<Empty>
                if let current = self.titleCredibilityIconView {
                    titleCredibilityIconView = current
                } else {
                    titleCredibilityIconTransition = .immediate
                    titleCredibilityIconView = ComponentHostView<Empty>()
                    self.titleCredibilityIconView = titleCredibilityIconView
                    self.addSubview(titleCredibilityIconView)
                }
                
                let _ = titleCredibilityIconView.update(
                    transition: titleCredibilityIconTransition,
                    component: AnyComponent(EmojiStatusComponent(
                        context: self.context,
                        animationCache: self.animationCache,
                        animationRenderer: self.animationRenderer,
                        content: statusContent,
                        particleColor: statusParticleColor,
                        isVisibleForAnimations: !UIAccessibility.isReduceMotionEnabled,
                        action: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.openEmojiStatusSetup()
                        }
                    )),
                    environment: {},
                    containerSize: CGSize(width: 22.0, height: 22.0)
                )
            } else {
                if let titleCredibilityIconView = self.titleCredibilityIconView {
                    self.titleCredibilityIconView = nil
                    
                    if animateStatusTransition {
                        titleCredibilityIconView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak titleCredibilityIconView] _ in
                            titleCredibilityIconView?.removeFromSuperview()
                        })
                        titleCredibilityIconView.layer.animateScale(from: 1.0, to: 0.01, duration: 0.2, removeOnCompletion: false)
                    } else {
                        titleCredibilityIconView.removeFromSuperview()
                    }
                }
            }
            
            if !self.manualLayout {
                self.setNeedsLayout()
            }
        }
    }
    
    public var toggleIsLocked: (() -> Void)?
    public var openProxySettings: (() -> Void)?
    
    private var isPasscodeSet = false
    private var isManuallyLocked = false
    
    public var theme: PresentationTheme {
        didSet {
            if self.theme !== oldValue {
                self.refreshTitleText()
                
                self.lockView.updateTheme(self.theme)
                
                self.offlineIcon.tintColor = self.theme.rootController.navigationBar.buttonColor
                self.activityIndicator.type = Self.networkActivityIndicatorType(theme: self.theme)
                self.proxyNode.theme = self.theme
            }
        }
    }
    
    public var strings: PresentationStrings {
        didSet {
            if self.strings !== oldValue {
                self.proxyButton.accessibilityLabel = self.strings.VoiceOver_Navigation_ProxySettings
                self.buttonView.accessibilityHint = self.strings.DialogList_PasscodeLockHelp
                self.updateConnectionAccessibility()
            }
        }
    }
    
    /// Keep the chat-list network status on the themed ring across iOS versions and theme changes.
    private static func networkActivityIndicatorType(theme: PresentationTheme) -> ActivityIndicatorType {
        return .chatListStatus(theme.rootController.navigationBar.buttonColor)
    }

    public init(context: AccountContext, theme: PresentationTheme, strings: PresentationStrings, animationCache: AnimationCache, animationRenderer: MultiAnimationRenderer) {
        self.context = context
        self.theme = theme
        self.strings = strings
        
        self.animationCache = animationCache
        self.animationRenderer = animationRenderer
        
        self.titleNode = ImmediateTextNode()
        self.titleNode.displaysAsynchronously = false
        self.titleNode.maximumNumberOfLines = 1
        self.titleNode.textAlignment = .center
        self.titleNode.truncationType = .end
        self.titleNode.isOpaque = false
        self.titleNode.isUserInteractionEnabled = false
        
        self.activityIndicator = ActivityIndicator(type: Self.networkActivityIndicatorType(theme: theme), speed: .regular)
        let activityIndicatorSize = self.activityIndicator.measure(CGSize(width: 100.0, height: 100.0))
        self.activityIndicator.frame = CGRect(origin: CGPoint(), size: activityIndicatorSize)
        
        self.lockView = ChatListTitleLockView(frame: CGRect(origin: CGPoint(), size: CGSize(width: 2.0, height: 2.0)))
        self.lockView.isHidden = true
        self.lockView.isUserInteractionEnabled = false
        self.lockView.accessibilityElementsHidden = true
        
        self.proxyNode = ChatTitleProxyNode(theme: self.theme)
        self.proxyNode.isHidden = true
        
        self.buttonView = HighlightTrackingButton()
        self.buttonView.isAccessibilityElement = true
        // Shown only with a passcode set: the title with the lock glyph; a tap locks the app.
        self.buttonView.accessibilityTraits = [.header, .button]
        self.buttonView.accessibilityHint = self.strings.DialogList_PasscodeLockHelp
        
        self.proxyButton = HighlightTrackingButton()
        self.proxyButton.isHidden = true
        self.proxyButton.isAccessibilityElement = true
        self.proxyButton.accessibilityLabel = self.strings.VoiceOver_Navigation_ProxySettings
        self.proxyButton.accessibilityTraits = .button
        
        super.init(frame: CGRect())
        NotificationCenter.default.addObserver(self, selector: #selector(self.motionPreferenceChanged(_:)), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        
        self.isAccessibilityElement = false
        
        self.offlineIcon.tintColor = theme.rootController.navigationBar.buttonColor
        self.offlineIcon.contentMode = .scaleAspectFit
        self.offlineIcon.isHidden = true
        self.offlineIcon.isAccessibilityElement = false
        self.addSubview(self.offlineIcon)
        self.addSubnode(self.activityIndicator)
        self.addSubnode(self.titleNode)
        self.addSubnode(self.proxyNode)
        self.addSubview(self.lockView)
        self.addSubview(self.buttonView)
        self.connectionButton.isHidden = true
        self.connectionButton.addTarget(self, action: #selector(self.openConnectionSettings), for: .touchUpInside)
        self.addSubview(self.connectionButton)
        self.addSubview(self.proxyButton)
        
        self.buttonView.highligthedChanged = { [weak self] highlighted in
            if let strongSelf = self {
                if highlighted && !strongSelf.lockView.isHidden && strongSelf.activityIndicator.isHidden {
                    strongSelf.titleNode.layer.removeAnimation(forKey: "opacity")
                    strongSelf.lockView.layer.removeAnimation(forKey: "opacity")
                    strongSelf.titleNode.alpha = 0.4 * strongSelf.titleTextAlpha
                    strongSelf.lockView.alpha = 0.4
                } else {
                    if !strongSelf.titleNode.alpha.isEqual(to: strongSelf.titleTextAlpha) {
                        strongSelf.titleNode.alpha = strongSelf.titleTextAlpha
                        strongSelf.titleNode.layer.animateAlpha(from: 0.4 * strongSelf.titleTextAlpha, to: strongSelf.titleTextAlpha, duration: 0.2)
                    }
                    if !strongSelf.lockView.alpha.isEqual(to: 1.0) {
                        strongSelf.lockView.alpha = 1.0
                        strongSelf.lockView.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                    }
                }
            }
        }
        
        self.buttonView.addTarget(self, action: #selector(self.buttonPressed), for: .touchUpInside)
        
        self.proxyButton.highligthedChanged = { [weak self] highlighted in
            if let strongSelf = self {
                if highlighted {
                    strongSelf.proxyNode.layer.removeAnimation(forKey: "opacity")
                    strongSelf.proxyNode.alpha = 0.4
                } else {
                    if !strongSelf.proxyNode.alpha.isEqual(to: 1.0) {
                        strongSelf.proxyNode.alpha = 1.0
                        strongSelf.proxyNode.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                    }
                }
            }
        }
        
        self.proxyButton.addTarget(self, action: #selector(self.proxyButtonPressed), for: .touchUpInside)
    }
    
    @objc private func motionPreferenceChanged(_ notification: Notification) {
        self.layer.removeAnimation(forKey: "networkStatus")
        self.setNeedsLayout()
        self.requestUpdate?(.immediate)
    }

    required public init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override public func layoutSubviews() {
        super.layoutSubviews()
        
        if !self.manualLayout, let size = self.validLayout {
            let _ = self.updateLayout(availableSize: size, transition: .immediate)
        }
    }
    
    public func openEmojiStatusSetup() {
        guard let titleCredibilityIconView = self.titleCredibilityIconView else {
            return
        }
        self.openStatusSetup?(titleCredibilityIconView)
    }
    
    public func updateLayout(availableSize: CGSize, transition: ContainedViewLayoutTransition) -> CGSize {
        let _ = self.updateLayoutInternal(size: availableSize, transition: transition)
        return availableSize
    }
    
    public func updateLayoutInternal(size: CGSize, maxContentWidth: CGFloat = .greatestFiniteMagnitude, transition: ContainedViewLayoutTransition, centerTitle: Bool = false) -> CGRect {
        self.validLayout = size
        let transition: ContainedViewLayoutTransition = UIAccessibility.isReduceMotionEnabled ? .immediate : transition
        
        let lockLeadingWidth: CGFloat = 6.0 + 12.0
        let activityIndicatorSpacing: CGFloat = 6.0
        let statusSpacing: CGFloat = 2.0
        let statusSize = CGSize(width: 22.0, height: 22.0)
        // The status is hidden while the title shows activity.
        let hasVisibleStatus = self.title.peerStatus != nil && !self.title.activity
        
        var indicatorPadding: CGFloat = 0.0
        let indicatorSize = self.activityIndicator.bounds.size
        
        if self.title.activity {
            indicatorPadding = indicatorSize.width + 6.0
        }
        let statusPadding: CGFloat = centerTitle && self.title.peerStatus != nil && !self.title.activity ? 24.0 : 0.0
        // The passcode lock is drawn 18 pt left of the title, so a centered title is centered together with it, as in the stories header.
        let lockPadding: CGFloat = centerTitle && !self.lockView.isHidden ? 18.0 : 0.0
        var maxTitleWidth = size.width - indicatorPadding - lockPadding - statusPadding
        var proxyPadding: CGFloat = 0.0
        if !self.proxyNode.isHidden {
            // The 30 pt icon is inset 9 pt. Reserve the entire 44 pt hit area plus spacing.
            proxyPadding = 9.0 + self.proxyNode.bounds.width * 0.5 + 22.0 + 4.0
            maxTitleWidth -= proxyPadding
        }
        if !self.lockView.isHidden && !centerTitle {
            maxTitleWidth -= 10.0
        }
        
        // What the content takes beside the title's text (see `resultFrame`): the lock or spinner before it, the status
        // after it.
        var contentLeadingWidth: CGFloat = 0.0
        if !self.lockView.isHidden {
            contentLeadingWidth = lockLeadingWidth
        }
        if self.title.activity {
            contentLeadingWidth = max(contentLeadingWidth, indicatorSize.width + activityIndicatorSpacing)
        }
        let contentTrailingWidth: CGFloat = hasVisibleStatus ? (statusSpacing + statusSize.width) : 0.0
        maxTitleWidth = min(maxTitleWidth, maxContentWidth - contentLeadingWidth - contentTrailingWidth)
        
        // Long network states may wrap when both lines fit. Keep the full
        // accessibility label even when the available band forces truncation.
        let spinnerOnRight = self.title.activity && self.effectiveUserInterfaceLayoutDirection == .rightToLeft
        self.titleNode.maximumNumberOfLines = self.title.activity && ceil(self.titleFont.lineHeight) * 2.0 <= size.height ? 2 : 1
        let titleSize = self.titleNode.updateLayout(CGSize(width: max(1.0, maxTitleWidth), height: size.height))
        
        let combinedHeight = titleSize.height
        
        let combinedWidth = lockPadding + titleSize.width + statusPadding
        
        var titleContentRect = CGRect(origin: CGPoint(x: (spinnerOnRight ? 0.0 : indicatorPadding) + lockPadding + floor((size.width - combinedWidth - indicatorPadding) / 2.0), y: floor((size.height - combinedHeight) / 2.0)), size: titleSize)
        
        titleContentRect.origin.x = min(titleContentRect.origin.x, size.width - proxyPadding - titleContentRect.width)
        
        let titleFrame = titleContentRect
        var titleTransition = transition
        if self.titleNode.frame.size != titleFrame.size {
            titleTransition = .immediate
        }
        titleTransition.updateFrame(node: self.titleNode, frame: titleFrame)
        
        let proxyFrame = CGRect(origin: CGPoint(x: size.width - 9.0 - self.proxyNode.bounds.width, y: floor((size.height - self.proxyNode.bounds.height) / 2.0)), size: self.proxyNode.bounds.size)
        self.proxyNode.frame = proxyFrame
        
        self.proxyButton.frame = CGRect(x: proxyFrame.midX - 22.0, y: proxyFrame.midY - 22.0, width: 44.0, height: 44.0)
        
        let buttonX = max(0.0, titleFrame.minX - lockLeadingWidth)
        let buttonLimit = self.proxyButton.isHidden ? size.width : self.proxyButton.frame.minX
        self.buttonView.frame = CGRect(x: buttonX, y: 0.0, width: max(0.0, min(titleFrame.maxX + 28.0, buttonLimit) - buttonX), height: size.height)
        
        let lockFrame = CGRect(x: titleFrame.minX - lockLeadingWidth, y: floorToScreenPixels(titleFrame.midY - 7.0), width: 2.0, height: 2.0)
        transition.updateFrame(view: self.lockView, frame: lockFrame)
        if let lockSnapshotView = self.lockSnapshotView {
            transition.updateFrame(view: lockSnapshotView, frame: lockFrame)
        }
        
        let activityIndicatorFrame = CGRect(origin: CGPoint(x: spinnerOnRight ? titleFrame.maxX + activityIndicatorSpacing : titleFrame.minX - indicatorSize.width - activityIndicatorSpacing, y: floorToScreenPixels(titleFrame.midY - indicatorSize.height * 0.5)), size: indicatorSize)
        transition.updateFrame(node: self.activityIndicator, frame: activityIndicatorFrame)
        transition.updateFrame(view: self.offlineIcon, frame: activityIndicatorFrame)
        // Keep the text available for the passcode shortcut. Only the indicator
        // opens diagnostics in that case.
        let iconTarget = CGRect(x: activityIndicatorFrame.midX - 22.0, y: activityIndicatorFrame.midY - 22.0, width: 44.0, height: 44.0)
        self.connectionButton.frame = self.title.isPasscodeSet ? iconTarget : iconTarget.union(titleFrame)
        
        if let peerStatus = self.title.peerStatus {
            let statusContent: EmojiStatusComponent.Content
            switch peerStatus {
            case .premium:
                statusContent = .premium(color: self.theme.list.itemAccentColor)
            case let .emoji(emoji):
                statusContent = .animation(content: .customEmoji(fileId: emoji.fileId), size: CGSize(width: 22.0, height: 22.0), placeholderColor: self.theme.list.mediaPlaceholderColor, themeColor: self.theme.list.itemAccentColor, loopMode: .count(2))
            }
            
            var titleCredibilityIconTransition = ComponentTransition(transition)
            let titleCredibilityIconView: ComponentHostView<Empty>
            if let current = self.titleCredibilityIconView {
                titleCredibilityIconView = current
            } else {
                titleCredibilityIconTransition = .immediate
                titleCredibilityIconView = ComponentHostView<Empty>()
                self.titleCredibilityIconView = titleCredibilityIconView
                self.addSubview(titleCredibilityIconView)
            }
            
            let titleIconSize = titleCredibilityIconView.update(
                transition: titleCredibilityIconTransition,
                component: AnyComponent(EmojiStatusComponent(
                    context: self.context,
                    animationCache: self.animationCache,
                    animationRenderer: self.animationRenderer,
                    content: statusContent,
                    isVisibleForAnimations: !UIAccessibility.isReduceMotionEnabled,
                    action: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.openEmojiStatusSetup()
                    }
                )),
                environment: {},
                containerSize: statusSize
            )
            titleCredibilityIconTransition.setFrame(view: titleCredibilityIconView, frame: CGRect(origin: CGPoint(x: titleFrame.maxX + 2.0, y: floorToScreenPixels(titleFrame.midY - titleIconSize.height / 2.0)), size: titleIconSize))
            titleCredibilityIconView.alpha = (self.title.activity ? 0.0 : 1.0) * self.titleTextAlpha
        } else {
            if let titleCredibilityIconView = self.titleCredibilityIconView {
                self.titleCredibilityIconView = nil
                
                if transition.isAnimated {
                    titleCredibilityIconView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak titleCredibilityIconView] _ in
                        titleCredibilityIconView?.removeFromSuperview()
                    })
                    titleCredibilityIconView.layer.animateScale(from: 1.0, to: 0.01, duration: 0.2, removeOnCompletion: false)
                } else {
                    titleCredibilityIconView.removeFromSuperview()
                }
            }
        }
        
        var resultFrame = titleFrame
        if !self.lockView.isHidden {
            resultFrame = resultFrame.union(lockFrame)
        }
        if self.title.activity {
            resultFrame = resultFrame.union(activityIndicatorFrame)
        }
        if hasVisibleStatus, let titleCredibilityIconView = self.titleCredibilityIconView {
            resultFrame = resultFrame.union(titleCredibilityIconView.frame)
        }
        
        return resultFrame
    }
    
    public override func didMoveToWindow() {
        super.didMoveToWindow()
        self.updateConnectionDelay()
    }

    private func updateConnectionDelay() {
        self.connectionDelay?.cancel()
        self.connectionDelay = nil
        self.connectionButton.isHidden = true
        self.updateConnectionAccessibility()
        guard self.window != nil, self.title.activity else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.title.activity, self.window != nil else { return }
            self.connectionButton.isHidden = false
            self.updateConnectionAccessibility()
        }
        self.connectionDelay = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: work)
    }

    private func updateConnectionAccessibility() {
        self.titleNode.isAccessibilityElement = self.connectionButton.isHidden && !self.title.isPasscodeSet && !self.title.text.isEmpty
        let label = self.strings.baseLanguageCode.hasPrefix("ru") ? "Проверка подключения" : "Connection Check"
        self.connectionButton.accessibilityLabel = self.title.isPasscodeSet ? label : self.title.text
        self.connectionButton.accessibilityHint = self.title.isPasscodeSet ? nil : label
        self.connectionButton.accessibilityTraits = self.title.isPasscodeSet ? .button : [.button, .header]
    }

    @objc private func openConnectionSettings() {
        guard self.title.activity, !self.connectionButton.isHidden else { return }
        let shared = self.context.sharedContext
        shared.openExternalUrl(context: self.context, urlContext: .generic, url: "tg://settings/bananagram/network/139", forceExternal: false, presentationData: shared.currentPresentationData.with { $0 }, navigationController: shared.mainWindow?.viewController as? NavigationController, dismissInput: {})
    }

    @objc private func buttonPressed() {
        self.toggleIsLocked?()
    }
    
    @objc private func proxyButtonPressed() {
        self.openProxySettings?()
    }
    
    public func makeTransitionMirrorNode() -> ASDisplayNode {
        let snapshotView = self.snapshotView(afterScreenUpdates: false)
        
        return ASDisplayNode(viewBlock: {
            return snapshotView ?? UIView()
        }, didLoad: nil)
    }
    
    public func animateLayoutTransition() {
    }
    
    public var proxyButtonFrame: CGRect? {
        if !self.proxyNode.isHidden {
            return proxyNode.frame
        }
        return nil
    }
    
    public var lockViewFrame: CGRect? {
        if !self.lockView.isHidden && !self.lockView.frame.isEmpty {
            return self.lockView.frame
        } else {
            return nil
        }
    }
    
    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let titleCredibilityIconView = self.titleCredibilityIconView, !titleCredibilityIconView.isHidden, titleCredibilityIconView.alpha != 0.0 {
            if titleCredibilityIconView.bounds.insetBy(dx: -11.0, dy: -11.0).contains(self.convert(point, to: titleCredibilityIconView)) {
                if let result = titleCredibilityIconView.hitTest(titleCredibilityIconView.bounds.center, with: event) {
                    return result
                }
            }
        }
        
        if !self.proxyButton.isHidden {
            if let result = self.proxyButton.hitTest(point.offsetBy(dx: -self.proxyButton.frame.minX, dy: -self.proxyButton.frame.minY), with: event) {
                return result;
            }
        }
        return super.hitTest(point, with: event)
    }
}
