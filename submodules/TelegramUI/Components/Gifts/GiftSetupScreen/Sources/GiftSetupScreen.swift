import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramNotices
import TelegramPresentationData
import TelegramUIPreferences
import TelegramStringFormatting
import PresentationDataUtils
import AccountContext
import ComponentFlow
import ViewControllerComponent
import MultilineTextComponent
import MultilineTextWithEntitiesComponent
import BalancedTextComponent
import ListSectionComponent
import ListActionItemComponent
import ListItemComponentAdaptor
import BundleIconComponent
import LottieComponent
import TextFieldComponent
import ButtonComponent
import BotPaymentsUI
import ChatEntityKeyboardInputNode
import EmojiSuggestionsComponent
import ChatPresentationInterfaceState
import AudioToolbox
import TextFormat
import InAppPurchaseManager
import BlurredBackgroundComponent
import ProgressNavigationButtonNode
import Markdown
import UndoUI
import ConfettiEffect
import EdgeEffect
import AnimatedTextComponent
import GlassBarButtonComponent
import MessageInputPanelComponent
import GiftRemainingCountComponent
import GlassBackgroundComponent

/// Process-local only; changes publish on the main queue and are observed only
/// while a gift sheet is alive. No message text or names enter the registry.
private enum GiftSetupPendingRegistry {
    static var ledger = BananaGiftPendingLedger()
    static let updates = ValuePromise<UInt64>(0)
    private static var revision: UInt64 = 0

    static func reserve(key: BananaGiftPendingLedger.Key, id: UUID) -> Bool {
        // Publish only after submission, so no other UI can interleave before payment.
        return ledger.reserve(key: key, id: id)
    }
    static func publish() {
        revision &+= 1
        updates.set(revision)
    }
    static func resolve(key: BananaGiftPendingLedger.Key, id: UUID) {
        if ledger.resolve(key: key, id: id) { publish() }
    }
    static func markUnconfirmed(key: BananaGiftPendingLedger.Key, id: UUID) {
        if ledger.markUnconfirmed(key: key, id: id) { publish() }
    }
    static func acknowledge(key: BananaGiftPendingLedger.Key, id: UUID) -> Bool {
        guard ledger.acknowledge(key: key, id: id) else { return false }
        publish()
        return true
    }
}

private final class GiftSetupScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let peerId: EnginePeer.Id
    let subject: GiftSetupScreen.Subject
    let auctionAcquiredGifts: Signal<[GiftAuctionAcquiredGift], NoError>?
    let completion: (() -> Void)?
    let fixtureBalance: BananaGiftCheckoutPolicy.Balance?
    
    init(
        context: AccountContext,
        peerId: EnginePeer.Id,
        subject: GiftSetupScreen.Subject,
        auctionAcquiredGifts: Signal<[GiftAuctionAcquiredGift], NoError>?,
        completion: (() -> Void)? = nil,
        fixtureBalance: BananaGiftCheckoutPolicy.Balance? = nil
    ) {
        self.context = context
        self.peerId = peerId
        self.subject = subject
        self.auctionAcquiredGifts = auctionAcquiredGifts
        self.completion = completion
        self.fixtureBalance = fixtureBalance
    }
    
    static func ==(lhs: GiftSetupScreenComponent, rhs: GiftSetupScreenComponent) -> Bool {
        return true
    }
    
    private struct ItemLayout: Equatable {
        var containerSize: CGSize
        var containerInset: CGFloat
        var containerCornerRadius: CGFloat
        var bottomInset: CGFloat
        var topInset: CGFloat
        
        init(containerSize: CGSize, containerInset: CGFloat, containerCornerRadius: CGFloat, bottomInset: CGFloat, topInset: CGFloat) {
            self.containerSize = containerSize
            self.containerInset = containerInset
            self.containerCornerRadius = containerCornerRadius
            self.bottomInset = bottomInset
            self.topInset = topInset
        }
    }
    
    private final class ScrollView: UIScrollView {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            return super.hitTest(point, with: event)
        }
    }
    
    final class View: UIView, UIScrollViewDelegate {
        private let dimView: UIView
        private let containerView: UIView
        private let backgroundLayer: SimpleLayer
        private let navigationBarContainer: SparseContainerView
        private let scrollView: ScrollView
        private let scrollContentClippingView: SparseContainerView
        private let scrollContentView: UIView
        
        private let bottomEdgeEffectView: EdgeEffectView
                
        private let backgroundHandleView: UIImageView
        
        private let closeButton = ComponentView<Empty>()
        private var doneButton: ComponentView<Empty>?
        
        private let remainingCount = ComponentView<Empty>()
        private let auctionFooter = ComponentView<Empty>()
        private let resaleSection = ComponentView<Empty>()
        private let introContent = ComponentView<Empty>()
        private let introSection = ComponentView<Empty>()
        private let starsSection = ComponentView<Empty>()
        private let upgradeSection = ComponentView<Empty>()
        private let hideSection = ComponentView<Empty>()
        
        private let glassContainerView = GlassBackgroundContainerView()
        private let inputPanel = ComponentView<Empty>()
        private let inputPanelExternalState = MessageInputPanelComponent.ExternalState()
        
        private let actionButton = ComponentView<Empty>()
        private let checkoutSummary = UILabel()
        private let navigationTitle = UILabel()
        private struct CheckoutSnapshot: Equatable {
            let accountId: EnginePeer.Id
            let recipientId: EnginePeer.Id
            let recipientName: String
            let subject: GiftSetupScreen.Subject
            let price: Int64
            let includeUpgrade: Bool
            let hideName: Bool
            let text: String
            let entities: [MessageTextEntity]
        }
        private var checkoutPolicy = BananaGiftCheckoutPolicy()
        private var checkoutContextActive = false
        private var checkoutScreenVisible = false
        private let checkoutContextDisposable = MetaDisposable()
        private let invoicePreparationDisposable = MetaDisposable()
        // Unlike preparation, a submitted authorized payment is not cancelled on
        // teardown. Retain the standalone subscription while the sheet exists.
        private var submittedPaymentDisposable: Disposable?
        private var paymentWaitTimer: SwiftSignalKit.Timer?
        private let pendingRegistryDisposable = MetaDisposable()
        private let storePreparationDisposable = MetaDisposable()
        private var preparingStorePurchase = false
        private var storePreparationId: UUID?
        private var storePurchaseSubmitted = false
        private var storePurchaseFinished = false
        private var storePurchaseUnknown = false

        var blocksDismissalForSubmittedPayment: Bool {
            return self.checkoutPolicy.stage == .submitted
        }

        private var checkoutFormLocked: Bool {
            switch self.checkoutPolicy.stage {
            case .submitted, .waitingForResult, .sent, .verificationRequired, .unconfirmed: return true
            default: return self.storePurchaseSubmitted || self.storePurchaseFinished || self.storePurchaseUnknown || self.pendingEntry() != nil
            }
        }
        private var balanceSnapshot: BananaGiftCheckoutPolicy.Balance = .unknown
        private var awaitingBalanceRefresh = false
        private let balanceDisposable = MetaDisposable()
        private let topUpRequestDisposable = MetaDisposable()
        private var topUpScreenPresented = false
        
        private var ignoreScrolling: Bool = false
        
        private var component: GiftSetupScreenComponent?
        private weak var state: EmptyComponentState?
        private var isUpdating: Bool = false
        private var environment: ViewControllerComponentContainer.Environment?
        private var itemLayout: ItemLayout?
        /// The container's bottom corners where the screen's differ (iPhone Duo's cover screen); nil elsewhere.
        private var containerBottomCornerRadii: CornerRadii?
        /// iPhone Duo unfolded portrait: the Done button's frame clear of the side strip, and how it clears the status island.
        private var doneButtonIslandLayout: (frame: CGRect, inset: CGFloat, islandHeight: CGFloat)?
        
        private var currentInputMode: MessageInputPanelComponent.InputMode = .text
        
        private var inputMediaNodeData: ChatEntityKeyboardInputNode.InputData?
        private var inputMediaNodeDataDisposable: Disposable?
        private var inputMediaNodeStateContext = ChatEntityKeyboardInputNode.StateContext()
        private var inputMediaInteraction: ChatEntityKeyboardInputNode.Interaction?
        private var inputMediaNode: ChatEntityKeyboardInputNode?
        private var inputMediaNodeBackground = SimpleLayer()
        private var inputMediaNodeTargetTag: AnyObject?
        private let inputMediaNodeDataPromise = Promise<ChatEntityKeyboardInputNode.InputData>()
        private var previousInputHeight: CGFloat?
        
        private var currentEmojiSuggestionView: ComponentHostView<Empty>?
        
        private var hideName = false
        private var includeUpgrade = false
        private var payWithStars = false
        
        private var inProgress = false
                        
        private var peerMap: [EnginePeer.Id: EnginePeer] = [:]
        private var sendPaidMessageStars: StarsAmount?
                
        private var giftAuction: GiftAuctionContext?
        private var giftAuctionState: GiftAuctionContext.State?
        private var giftAuctionDisposable: Disposable?
        private var giftAuctionTimer: SwiftSignalKit.Timer?

        private var cachedStarImage: (UIImage, PresentationTheme)?
        
        private var updateDisposable: Disposable?
        
        private var optionsDisposable: Disposable?
        private(set) var options: [StarsTopUpOption] = [] {
            didSet {
                self.optionsPromise.set(self.options)
            }
        }
        private let optionsPromise = ValuePromise<[StarsTopUpOption]?>(nil)
        private let previewPromise = Promise<StarGiftUpgradePreview?>(nil)
        
        private var cachedChevronImage: (UIImage, PresentationTheme)?
        
        override init(frame: CGRect) {
            self.dimView = UIView()
            self.containerView = UIView()
            
            self.containerView.clipsToBounds = true
            self.containerView.layer.cornerRadius = 38.0
            self.containerView.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            
            self.backgroundLayer = SimpleLayer()
            self.backgroundLayer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            self.backgroundLayer.cornerRadius = 38.0
            
            self.backgroundHandleView = UIImageView()
            
            self.navigationBarContainer = SparseContainerView()
            // The header's scroll coordinates are its top-left, not its
            // center. Give it real bounds so UIKit exposes the actual title
            // and controls to accessibility (a zero-sized parent omits them).
            self.navigationBarContainer.layer.anchorPoint = .zero
            self.navigationBarContainer.isAccessibilityElement = false
            
            self.scrollView = ScrollView()
            
            self.scrollContentClippingView = SparseContainerView()
            self.scrollContentClippingView.clipsToBounds = true
            
            self.scrollContentView = UIView()
            
            self.bottomEdgeEffectView = EdgeEffectView()
                        
            super.init(frame: frame)
            
            self.addSubview(self.dimView)
            self.addSubview(self.containerView)
            self.containerView.layer.addSublayer(self.backgroundLayer)
                        
            self.scrollView.delaysContentTouches = true
            self.scrollView.canCancelContentTouches = true
            self.scrollView.clipsToBounds = false
            if #available(iOSApplicationExtension 11.0, iOS 11.0, *) {
                self.scrollView.contentInsetAdjustmentBehavior = .never
            }
            if #available(iOS 13.0, *) {
                self.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
            }
            self.scrollView.showsVerticalScrollIndicator = false
            self.scrollView.showsHorizontalScrollIndicator = false
            self.scrollView.alwaysBounceHorizontal = false
            self.scrollView.alwaysBounceVertical = true
            self.scrollView.scrollsToTop = false
            self.scrollView.delegate = self
            self.scrollView.clipsToBounds = true
            
            self.containerView.addSubview(self.scrollContentClippingView)
            self.scrollContentClippingView.addSubview(self.scrollView)
            
            self.scrollView.addSubview(self.scrollContentView)
            
            self.containerView.addSubview(self.navigationBarContainer)
            
            self.dimView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.dimTapGesture(_:))))
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            self.inputMediaNodeDataDisposable?.dispose()
            self.updateDisposable?.dispose()
            self.optionsDisposable?.dispose()
            self.balanceDisposable.dispose()
            self.topUpRequestDisposable.dispose()
            self.invoicePreparationDisposable.dispose()
            self.storePreparationDisposable.dispose()
            self.checkoutContextDisposable.dispose()
            self.pendingRegistryDisposable.dispose()
            self.paymentWaitTimer?.invalidate()
            self.giftAuctionDisposable?.dispose()
            self.giftAuctionTimer?.invalidate()
        }
        
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if !self.ignoreScrolling {
                self.updateScrolling(transition: .immediate)
            }
        }
                
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if !self.bounds.contains(point) {
                return nil
            }
            
            if !self.backgroundLayer.frame.contains(point) {
                return self.dimView
            }
            
            if let result = self.navigationBarContainer.hitTest(self.convert(point, to: self.navigationBarContainer), with: event) {
                return result
            }
            
            let result = super.hitTest(point, with: event)
            return result
        }
        
        @objc private func dimTapGesture(_ recognizer: UITapGestureRecognizer) {
            if case .ended = recognizer.state {
                guard let environment = self.environment, let controller = environment.controller() else {
                    return
                }
                controller.dismiss()
            }
        }
        
        private func updateScrolling(transition: ComponentTransition) {
            guard let itemLayout = self.itemLayout else {
                return
            }
            var topOffset = -self.scrollView.bounds.minY + itemLayout.topInset
            topOffset = max(0.0, topOffset)
            transition.setTransform(layer: self.backgroundLayer, transform: CATransform3DMakeTranslation(0.0, topOffset + itemLayout.containerInset, 0.0))
            
            transition.setPosition(view: self.navigationBarContainer, position: CGPoint(x: 0.0, y: topOffset + itemLayout.containerInset))
            if let doneButtonView = self.doneButton?.view, let islandLayout = self.doneButtonIslandLayout {
                // Slides clear of the status island as the sheet's top rises beside it.
                let shift = statusIslandTrailingShift(rowMinY: topOffset + itemLayout.containerInset + islandLayout.frame.minY, rowHeight: islandLayout.frame.height, islandHeight: islandLayout.islandHeight, inset: islandLayout.inset)
                transition.setPosition(view: doneButtonView, position: CGPoint(x: islandLayout.frame.midX - shift, y: islandLayout.frame.midY))
            }
            
            var topOffsetFraction = self.scrollView.bounds.minY / 100.0
            topOffsetFraction = max(0.0, min(1.0, topOffsetFraction))
            
            let minScale: CGFloat = (itemLayout.containerSize.width - 6.0 * 2.0) / itemLayout.containerSize.width
            let minScaledTranslation: CGFloat = (itemLayout.containerSize.height - itemLayout.containerSize.height * minScale) * 0.5 - 6.0
            let minScaledCornerRadius: CGFloat = itemLayout.containerCornerRadius
            
            let scale = minScale * (1.0 - topOffsetFraction) + 1.0 * topOffsetFraction
            let scaledTranslation = minScaledTranslation * (1.0 - topOffsetFraction)
            let scaledCornerRadius = minScaledCornerRadius * (1.0 - topOffsetFraction) + itemLayout.containerCornerRadius * topOffsetFraction
            
            var containerTransform = CATransform3DIdentity
            containerTransform = CATransform3DTranslate(containerTransform, 0.0, scaledTranslation, 0.0)
            containerTransform = CATransform3DScale(containerTransform, scale, scale, scale)
            transition.setTransform(view: self.containerView, transform: containerTransform)
            if !self.containerView.layer.applyCornerRadiiIfNeeded(self.containerBottomCornerRadii) {
                transition.setCornerRadius(layer: self.containerView.layer, cornerRadius: scaledCornerRadius)
            }
        }
        
        func animateIn() {
            self.dimView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            let animateOffset: CGFloat = self.bounds.height - self.backgroundLayer.frame.minY
            self.scrollContentClippingView.layer.animatePosition(from: CGPoint(x: 0.0, y: animateOffset), to: CGPoint(), duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring, additive: true)
            self.backgroundLayer.animatePosition(from: CGPoint(x: 0.0, y: animateOffset), to: CGPoint(), duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring, additive: true)
            self.navigationBarContainer.layer.animatePosition(from: CGPoint(x: 0.0, y: animateOffset), to: CGPoint(), duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring, additive: true)
            if let actionButtonView = self.actionButton.view {
                actionButtonView.layer.animatePosition(from: CGPoint(x: 0.0, y: animateOffset), to: CGPoint(), duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring, additive: true)
            }
            self.bottomEdgeEffectView.layer.animatePosition(from: CGPoint(x: 0.0, y: animateOffset), to: CGPoint(), duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring, additive: true)
        }
        
        func animateOut(completion: @escaping () -> Void) {
            let animateOffset: CGFloat = self.bounds.height - self.backgroundLayer.frame.minY
            
            self.dimView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
            self.scrollContentClippingView.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: animateOffset), duration: 0.3, timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, removeOnCompletion: false, additive: true, completion: { _ in
                completion()
            })
            self.backgroundLayer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: animateOffset), duration: 0.3, timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, removeOnCompletion: false, additive: true)
            self.navigationBarContainer.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: animateOffset), duration: 0.3, timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, removeOnCompletion: false, additive: true)
            if let actionButtonView = self.actionButton.view {
                actionButtonView.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: animateOffset), duration: 0.3, timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, removeOnCompletion: false, additive: true)
            }
            self.bottomEdgeEffectView.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: animateOffset), duration: 0.3, timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, removeOnCompletion: false, additive: true)
        }
        
        private static func balance(from state: StarsContext.State?) -> BananaGiftCheckoutPolicy.Balance {
            guard let state else { return .unknown }
            if state.isLoading || state.flags.contains(.isPendingBalance) { return .pending }
            return .known(value: state.balance.value, nanos: state.balance.nanos)
        }

        private func requiredStars() -> Int64? {
            guard let component = self.component else { return nil }
            switch component.subject {
            case let .premium(product):
                return self.payWithStars ? product.starsGiftOption?.amount : nil
            case let .starGift(gift, _):
                if gift.flags.contains(.isAuction) { return nil }
                let (price, overflow) = gift.price.addingReportingOverflow(self.includeUpgrade ? (gift.upgradeStars ?? 0) : 0)
                return overflow || price < 0 ? nil : price
            }
        }

        private func isStarsCheckout() -> Bool {
            guard let component = self.component else { return false }
            switch component.subject {
            case .premium: return self.payWithStars
            case let .starGift(gift, _): return !gift.flags.contains(.isAuction)
            }
        }

        private func giftIsAvailable() -> Bool {
            guard let component = self.component, self.peerMap[component.peerId] != nil, self.peerMap[component.context.account.peerId] != nil else { return false }
            if case let .starGift(gift, _) = component.subject, let availability = gift.availability, availability.remains == 0 { return false }
            return true
        }

        private func pendingKey() -> BananaGiftPendingLedger.Key? {
            guard let component = self.component, component.fixtureBalance == nil else { return nil }
            let item: String
            let price: Int64
            let currency: String
            switch component.subject {
            case let .premium(product):
                item = "premium:\(product.months)"
                if self.payWithStars, let stars = self.requiredStars() {
                    price = stars
                    currency = "XTR"
                } else if let store = product.storeProduct {
                    (currency, price) = store.priceCurrencyAndAmount
                } else { return nil }
            case let .starGift(gift, _):
                guard let stars = self.requiredStars() else { return nil }
                item = "gift:\(gift.id)"
                price = stars
                currency = "XTR"
            }
            return BananaGiftPendingLedger.Key(account: component.context.account.peerId.toInt64(), recipient: component.peerId.toInt64(), item: item, price: price, currency: currency)
        }

        private func pendingEntry() -> BananaGiftPendingLedger.Entry? {
            guard let key = self.pendingKey() else { return nil }
            return GiftSetupPendingRegistry.ledger.pending(for: key)
        }

        private func previewStatus() -> BananaGiftCheckoutPolicy.PreviewStatus {
            guard let component = self.component, component.fixtureBalance == nil else { return .notSent }
            if self.storePurchaseFinished { return .purchasedNotDelivered }
            if self.storePurchaseSubmitted { return .processing }
            if self.storePurchaseUnknown { return .notConfirmed }
            let localStatus = self.checkoutPolicy.previewStatus(isSelf: component.peerId == component.context.account.peerId)
            if localStatus != .notSent { return localStatus }
            if let pending = self.pendingEntry() { return pending.status == .inFlight ? .previousProcessing : .previousNotConfirmed }
            return .notSent
        }

        private func reviewPreviousPayment(_ entry: BananaGiftPendingLedger.Entry) {
            guard entry.status == .unconfirmed, let component = self.component, self.isCurrentVisibleCheckout(component: component),
                  let environment = self.environment, let controller = environment.controller() else { return }
            let language = environment.strings.baseLanguageCode
            controller.present(textAlertController(context: component.context, title: BananaGiftCheckoutCopy.reviewStatus(language),
                text: BananaGiftCheckoutCopy.reviewWarning(language), actions: [
                    TextAlertAction(type: .genericAction, title: environment.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .defaultAction, title: BananaGiftCheckoutCopy.acknowledgement(language), action: { [weak self] in
                        guard let self, self.checkoutContextActive, self.checkoutScreenVisible,
                              self.pendingEntry() == entry, GiftSetupPendingRegistry.acknowledge(key: entry.key, id: entry.id) else { return }
                        // Acknowledging review never confirms another purchase.
                        if self.isStarsCheckout() { self.requestBalanceRefresh() }
                        self.state?.updated()
                    })
                ], dismissOnOutsideTap: false), in: .window(.root))
        }

        private func startPaymentWaitTimer(attemptId: UUID) {
            guard self.checkoutPolicy.stage == .submitted, self.checkoutPolicy.attemptId == attemptId else { return }
            self.paymentWaitTimer?.invalidate()
            self.paymentWaitTimer = SwiftSignalKit.Timer(timeout: 30.0, repeat: false, completion: { [weak self] in
                guard let self, self.checkoutPolicy.allowLeavingAfterWait(id: attemptId) else { return }
                self.paymentWaitTimer = nil
                self.inProgress = false
                // The submitted standalone request and pending registry remain live.
                self.state?.updated(transition: .immediate)
            }, queue: Queue.mainQueue())
            self.paymentWaitTimer?.start()
        }

        private func invalidatePaymentWaitTimer() {
            self.paymentWaitTimer?.invalidate()
            self.paymentWaitTimer = nil
        }

        private func checkoutAction(useLiveBalance: Bool = false) -> BananaGiftCheckoutPolicy.Action {
            guard let component = self.component else { return .unavailable }
            let balance: BananaGiftCheckoutPolicy.Balance
            if self.awaitingBalanceRefresh {
                balance = .pending
            } else if let fixture = component.fixtureBalance {
                balance = fixture
            } else if useLiveBalance {
                balance = Self.balance(from: component.context.starsContext?.currentState)
            } else {
                balance = self.balanceSnapshot
            }
            return BananaGiftCheckoutPolicy.action(price: self.requiredStars(), balance: balance, available: self.giftIsAvailable() && self.pendingEntry() == nil)
        }

        private func giftDescription(component: GiftSetupScreenComponent, strings: PresentationStrings) -> String {
            let language = strings.baseLanguageCode
            switch component.subject {
            case let .premium(product):
                return "Telegram Premium · " + strings.Notification_PremiumGift_MonthsTitle(product.months)
            case let .starGift(gift, _):
                let name = gift.title.flatMap { $0.isEmpty ? nil : $0 } ?? BananaGiftCheckoutCopy.starGift(language)
                if self.includeUpgrade {
                    return name + " · " + BananaGiftCheckoutCopy.includedUpgrade(language)
                }
                return name
            }
        }

        private func currentCheckoutSnapshot(applyAutocorrection: Bool = false) -> CheckoutSnapshot? {
            guard let component = self.component, let price = self.requiredStars(), self.giftIsAvailable(),
                  let recipient = self.peerMap[component.peerId], recipient.id == component.peerId,
                  !recipient.compactDisplayTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            var text = NSAttributedString()
            if self.sendPaidMessageStars == nil {
                guard let input = self.inputPanel.view as? MessageInputPanelComponent.View,
                      case let .text(value) = input.getSendMessageInput(applyAutocorrection: applyAutocorrection) else { return nil }
                text = value
            }
            return CheckoutSnapshot(accountId: component.context.account.peerId, recipientId: recipient.id, recipientName: recipient.compactDisplayTitle,
                subject: component.subject, price: price, includeUpgrade: self.includeUpgrade, hideName: self.hideName,
                text: text.string, entities: generateChatInputTextEntities(text))
        }

        private func isCurrentVisibleCheckout(component: GiftSetupScreenComponent) -> Bool {
            guard self.component === component, self.checkoutContextActive, self.checkoutScreenVisible,
                  let controller = self.environment?.controller(), DeviceContactPresentationLease.owning(controller)?.isCurrent != false, controller.isViewLoaded,
                  let window = controller.view.window, window.windowScene?.activationState == .foregroundActive,
                  let navigationController = controller.navigationController, navigationController.viewControllers.last === controller else { return false }
            return controller.traceVisibility()
        }

        func giftSetupDidAppear() {
            self.checkoutScreenVisible = true
            self.didReturnToGiftSetup()
        }

        func giftSetupWillDisappear() {
            self.checkoutScreenVisible = false
            // A confirmation alert may be an overlay, and top-up intentionally pushes a screen.
            // Only cancel a pending invoice/store authorization, never a submitted payment.
            self.cancelInvoicePreparation()
        }

        private func cancelInvoicePreparation() {
            if self.checkoutPolicy.stage == .preparing {
                self.checkoutPolicy.cancelBeforeSubmission()
                self.invoicePreparationDisposable.set(nil)
                self.inProgress = false
                if !self.isUpdating { self.state?.updated() }
            }
            if self.preparingStorePurchase {
                self.preparingStorePurchase = false
                self.storePreparationId = nil
                self.storePreparationDisposable.set(nil)
                self.inProgress = false
                if !self.isUpdating { self.state?.updated() }
            }
        }

        private func requestBalanceRefresh() {
            guard !self.awaitingBalanceRefresh, let component = self.component, component.fixtureBalance == nil, let starsContext = component.context.starsContext else { return }
            self.awaitingBalanceRefresh = true
            self.state?.updated()
            starsContext.load(force: true)
        }

        func didReturnToGiftSetup() {
            if self.checkoutPolicy.stage == .topUp || self.topUpScreenPresented {
                self.topUpScreenPresented = false
                self.checkoutPolicy.returnFromTopUp()
                self.topUpRequestDisposable.set(nil)
                self.requestBalanceRefresh()
                self.state?.updated()
            }
        }

        func cancelPreparatoryCheckout() {
            self.cancelInvoicePreparation()
            self.checkoutPolicy.cancelBeforeSubmission()
            self.topUpRequestDisposable.set(nil)
        }

        private func openTopUp(price: Int64, action: BananaGiftCheckoutPolicy.Action) {
            guard let component = self.component, let environment = self.environment, let controller = environment.controller(),
                  self.checkoutPolicy.beginTopUp(action: action) else { return }
            if component.fixtureBalance != nil {
                self.checkoutPolicy.returnFromTopUp()
                let alert = textAlertController(context: component.context, title: BananaGiftCheckoutCopy.topUp(environment.strings.baseLanguageCode), text: BananaGiftCheckoutCopy.notSent(environment.strings.baseLanguageCode), actions: [TextAlertAction(type: .defaultAction, title: environment.strings.Common_OK, action: {})])
                controller.present(alert, in: .window(.root))
                return
            }
            guard let starsContext = component.context.starsContext else {
                self.checkoutPolicy.returnFromTopUp()
                return
            }
            self.state?.updated()
            self.topUpRequestDisposable.set((self.optionsPromise.get()
            |> filter { $0 != nil }
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self, weak controller] options in
                guard let self, let controller, self.checkoutPolicy.stage == .topUp else { return }
                guard self.isCurrentVisibleCheckout(component: component), self.requiredStars() == price, case .topUp = self.checkoutAction(useLiveBalance: true) else {
                    self.checkoutPolicy.returnFromTopUp()
                    self.state?.updated()
                    return
                }
                let purchaseController = component.context.sharedContext.makeStarsPurchaseScreen(
                    context: component.context,
                    starsContext: starsContext,
                    options: options ?? [],
                    purpose: .starGift(peerId: component.peerId, requiredStars: price),
                    targetPeerId: nil,
                    customTheme: nil,
                    completion: { [weak self, weak starsContext] stars in
                        // Top-up buys Stars only. No form, captured draft or automatic gift payment.
                        starsContext?.add(balance: StarsAmount(value: stars, nanos: 0))
                        self?.requestBalanceRefresh()
                    }
                )
                if let lease = DeviceContactPresentationLease.owning(controller) {
                    guard let navigation = controller.navigationController as? NavigationController, lease.ownPushed(purchaseController, navigation: navigation) else { return }
                    self.topUpScreenPresented = true
                    navigation.pushViewController(purchaseController, animated: false, completion: {})
                } else {
                    self.topUpScreenPresented = true
                    controller.push(purchaseController)
                }
            }))
        }

        @objc private func proceed() {
            guard !self.inProgress, !self.storePurchaseFinished, !self.storePurchaseUnknown, self.checkoutPolicy.stage == .idle, self.checkoutContextActive, self.checkoutScreenVisible, let component = self.component, let environment = self.environment, environment.controller().flatMap({ DeviceContactPresentationLease.owning($0) })?.isCurrent != false else { return }
            if let pending = self.pendingEntry() {
                self.reviewPreviousPayment(pending)
                return
            }
            if let inputPanelView = self.inputPanel.view as? MessageInputPanelComponent.View, !inputPanelView.canDeactivateInput() {
                inputPanelView.animateError()
                return
            }
            if case let .starGift(gift, _) = component.subject, gift.flags.contains(.isAuction) {
                self.proceedWithStarGift()
                return
            }
            if !self.isStarsCheckout() {
                self.proceedWithPremiumGift()
                return
            }
            let action = self.checkoutAction(useLiveBalance: true)
            switch action {
            case .unavailable: return
            case .checkBalance: self.requestBalanceRefresh(); return
            case .topUp:
                if let price = self.requiredStars() { self.openTopUp(price: price, action: action) }
                return
            case .send: break
            }
            guard (component.fixtureBalance != nil || self.isCurrentVisibleCheckout(component: component)), let snapshot = self.currentCheckoutSnapshot(applyAutocorrection: true), let controller = environment.controller(),
                  self.checkoutPolicy.beginConfirmation(action: action) else { return }
            let language = environment.strings.baseLanguageCode
            let priceString = presentationStringsFormattedNumber(snapshot.price, environment.dateTimeFormat.groupingSeparator)
            let isSelf = snapshot.recipientId == snapshot.accountId
            let confirmationText = BananaGiftCheckoutCopy.confirmation(language, gift: self.giftDescription(component: component, strings: environment.strings),
                recipient: snapshot.recipientName, price: priceString, amount: snapshot.price, isSelf: isSelf)
            let confirmation = textAlertController(
                context: component.context,
                title: environment.strings.Gift_Send_Premium_Confirmation_Title,
                text: confirmationText,
                actions: [
                    TextAlertAction(type: .genericAction, title: environment.strings.Common_Cancel, action: { [weak self] in
                        self?.checkoutPolicy.cancelConfirmation()
                        self?.state?.updated()
                    }),
                    TextAlertAction(type: .defaultAction, title: BananaGiftCheckoutCopy.confirmButton(language, isSelf: isSelf), action: { [weak self] in
                        guard let self else { return }
                        guard component.fixtureBalance != nil || (self.checkoutContextActive && self.checkoutScreenVisible && self.component === component) else {
                            self.checkoutPolicy.cancelConfirmation()
                            self.state?.updated()
                            return
                        }
                        let latestAction = self.checkoutAction(useLiveBalance: true)
                        let snapshotMatches = BananaGiftCheckoutPolicy.matchesSnapshot(snapshot, self.currentCheckoutSnapshot())
                        guard let attemptId = self.checkoutPolicy.confirm(action: latestAction, snapshotMatches: snapshotMatches) else {
                            self.checkoutPolicy.cancelConfirmation()
                            self.state?.updated()
                            return
                        }
                        if component.fixtureBalance != nil {
                            // Fixture confirms the local quote only, never a payment or fabricated success.
                            self.checkoutPolicy.failPreparation(id: attemptId)
                            self.state?.updated()
                            return
                        }
                        self.proceedWithStarGift(snapshot: snapshot, attemptId: attemptId)
                    })
                ],
                parseMarkdown: false,
                dismissOnOutsideTap: false
            )
            self.state?.updated()
            guard DeviceContactPresentationLease.owning(controller)?.ownPresented(confirmation) != false else { return }
            controller.present(confirmation, in: .window(.root))
        }
        
        private func proceedWithPremiumGift() {
            guard !self.inProgress, let component = self.component, component.fixtureBalance == nil, self.giftIsAvailable(), self.isCurrentVisibleCheckout(component: component), case let .premium(product) = component.subject, let storeProduct = product.storeProduct, let inAppPurchaseManager = component.context.inAppPurchaseManager else {
                return
            }
            
            self.inProgress = true
            self.preparingStorePurchase = true
            let storePreparationId = UUID()
            self.storePreparationId = storePreparationId
            self.state?.updated()

            let (currency, amount) = storeProduct.priceCurrencyAndAmount
                     
            component.context.engine.accountData.addAppLogEvent(type: "premium_gift.promo_screen_accept")

            var textInputText = NSAttributedString()
            if let inputPanelView = self.inputPanel.view as? MessageInputPanelComponent.View, case let .text(text) = inputPanelView.getSendMessageInput() {
                textInputText = text
            }
            let entities = generateChatInputTextEntities(textInputText)
            let purpose: AppStoreTransactionPurpose = .giftCode(peerIds: [component.peerId], boostPeer: nil, currency: currency, amount: amount, text: textInputText.string, entities: entities)
            let quantity: Int32 = 1
                        
            self.storePreparationDisposable.set((component.context.engine.payments.canPurchasePremium(purpose: purpose)
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self] available in
                guard let self, self.preparingStorePurchase, self.storePreparationId == storePreparationId else { return }
                var currentInput = NSAttributedString()
                if let inputPanelView = self.inputPanel.view as? MessageInputPanelComponent.View, case let .text(text) = inputPanelView.getSendMessageInput(applyAutocorrection: false) { currentInput = text }
                guard self.isCurrentVisibleCheckout(component: component), self.giftIsAvailable(), !self.payWithStars, currentInput.string == textInputText.string, generateChatInputTextEntities(currentInput) == entities else {
                    self.preparingStorePurchase = false
                    self.storePreparationId = nil
                    self.inProgress = false
                    self.state?.updated(transition: .immediate)
                    return
                }
                self.preparingStorePurchase = false
                self.storePreparationId = nil
                let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                if available {
                    guard let pendingKey = self.pendingKey(), pendingKey.currency == currency, pendingKey.price == amount,
                          GiftSetupPendingRegistry.reserve(key: pendingKey, id: storePreparationId) else {
                        self.inProgress = false
                        self.state?.updated(transition: .immediate)
                        return
                    }
                    self.storePurchaseSubmitted = true
                    let selectionLease = self.environment?.controller().flatMap { DeviceContactPresentationLease.owning($0) }
                    let _ = (inAppPurchaseManager.buyProduct(storeProduct, quantity: quantity, purpose: purpose, terminalAdmission: selectionLease.map { lease in { lease.isCurrent } })
                    |> deliverOnMainQueue).startStandalone(next: { [weak self] status in
                        guard case .purchased = status else { return }
                        // StoreKit purchase notification is before server receipt assignment.
                        // It is NOT a gift delivery receipt: no completion, confetti or chat navigation.
                        GiftSetupPendingRegistry.markUnconfirmed(key: pendingKey, id: storePreparationId)
                        self?.storePurchaseSubmitted = false
                        self?.storePurchaseFinished = true
                        self?.storePurchaseUnknown = false
                        self?.inProgress = false
                        self?.state?.updated(transition: .immediate)
                    }, error: { [weak self] error in
                        let unknown: Bool
                        switch error {
                        case .generic, .network, .assignFailed, .tryLater:
                            unknown = true
                            GiftSetupPendingRegistry.markUnconfirmed(key: pendingKey, id: storePreparationId)
                        case .cancelled, .notAllowed, .cantMakePayments:
                            unknown = false
                            GiftSetupPendingRegistry.resolve(key: pendingKey, id: storePreparationId)
                        }
                        guard let self else { return }
                        self.storePurchaseSubmitted = false
                        self.inProgress = false
                        self.storePurchaseUnknown = unknown
                        self.state?.updated(transition: .immediate)

                        var errorText: String?
                        switch error {
                            case .generic:
                                errorText = presentationData.strings.Premium_Purchase_ErrorUnknown
                            case .network:
                                errorText = presentationData.strings.Premium_Purchase_ErrorNetwork
                            case .notAllowed:
                                errorText = presentationData.strings.Premium_Purchase_ErrorNotAllowed
                            case .cantMakePayments:
                                errorText = presentationData.strings.Premium_Purchase_ErrorCantMakePayments
                            case .assignFailed:
                                errorText = presentationData.strings.Premium_Purchase_ErrorUnknown
                            case .tryLater:
                                errorText = presentationData.strings.Premium_Purchase_ErrorUnknown
                            case .cancelled:
                                break
                        }
                        
                        if let errorText, selectionLease?.isCurrent != false, self.checkoutContextActive, self.checkoutScreenVisible, let controller = self.environment?.controller() {
                            component.context.engine.accountData.addAppLogEvent(type: "premium_gift.promo_screen_fail")
                            
                            let alertController = textAlertController(context: component.context, title: nil, text: errorText, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})])
                            guard selectionLease?.ownPresented(alertController) != false else { return }
                            controller.present(alertController, in: .window(.root))
                        }
                    }, completed: { [weak self] in
                        // If the purchase stream completed without purchase or a definitive
                        // rejection, delivery remains unresolved across screen reopen.
                        GiftSetupPendingRegistry.markUnconfirmed(key: pendingKey, id: storePreparationId)
                        guard let self, self.storePurchaseSubmitted else { return }
                        self.storePurchaseSubmitted = false
                        self.storePurchaseUnknown = true
                        self.inProgress = false
                        self.state?.updated(transition: .immediate)
                    })
                    GiftSetupPendingRegistry.publish()
                    self.state?.updated(transition: .immediate)
                } else {
                    self.inProgress = false
                    self.state?.updated(transition: .immediate)
                }
            }, completed: { [weak self] in
                guard let self, self.preparingStorePurchase, self.storePreparationId == storePreparationId else { return }
                self.preparingStorePurchase = false
                self.storePreparationId = nil
                self.inProgress = false
                self.state?.updated(transition: .immediate)
            }))
        }
        
        private func presentGiftCheckoutError(_ error: SendBotPaymentFormError, component: GiftSetupScreenComponent, presentationData: PresentationData) {
            guard let controller = self.environment?.controller(), self.checkoutContextActive, self.checkoutScreenVisible else { return }
            let selectionLease = DeviceContactPresentationLease.owning(controller)
            guard selectionLease?.isCurrent != false else { return }
            let context = component.context
            let errorText: String
            switch error {
            case .starGiftUserLimit:
                if case let .starGift(gift, _) = component.subject, let limit = gift.perUserLimit?.total {
                    let undoController = UndoOverlayController(
                        presentationData: presentationData,
                        content: .sticker(context: context, file: gift.file, loop: true, title: nil, text: presentationData.strings.Gift_Options_Gift_BuyLimitReached(limit), undoText: nil, customAction: nil),
                        elevatedLayout: true,
                        action: { _ in return false }
                    )
                    guard selectionLease?.ownPresented(undoController) != false else { return }
                    controller.present(undoController, in: .current)
                    return
                }
                errorText = presentationData.strings.Gift_Send_ErrorUnknown
            case .starGiftOutOfStock:
                errorText = presentationData.strings.Gift_Send_ErrorOutOfStock
            case .disallowedStarGift:
                errorText = presentationData.strings.Gift_Send_ErrorDisallowed(self.peerMap[component.peerId]?.compactDisplayTitle ?? "").string
            case let .serverProvided(message) where message == BananaGiftCheckoutCopy.priceChanged(presentationData.strings.baseLanguageCode):
                errorText = message
            default:
                errorText = presentationData.strings.Gift_Send_ErrorUnknown
            }
            let alert = textAlertController(context: context, title: nil, text: errorText, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})], parseMarkdown: true)
            guard selectionLease?.ownPresented(alert) != false else { return }
            controller.present(alert, in: .window(.root))
        }

        private func showUnconfirmedPayment(component: GiftSetupScreenComponent, presentationData: PresentationData) {
            guard self.checkoutContextActive, self.checkoutScreenVisible, let controller = self.environment?.controller() else { return }
            let language = presentationData.strings.baseLanguageCode
            let alert = textAlertController(context: component.context, title: BananaGiftCheckoutCopy.unconfirmedTitle(language), text: BananaGiftCheckoutCopy.unconfirmed(language), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})])
            guard DeviceContactPresentationLease.owning(controller)?.ownPresented(alert) != false else { return }
            controller.present(alert, in: .window(.root))
        }

        private func proceedWithStarGift(snapshot: CheckoutSnapshot? = nil, attemptId: UUID? = nil) {
            guard !self.inProgress, let component = self.component, let environment = self.environment, component.fixtureBalance == nil, environment.controller().flatMap({ DeviceContactPresentationLease.owning($0) })?.isCurrent != false else { return }
            let context = component.context
            let peerId = component.peerId

            if case let .starGift(gift, _) = component.subject, gift.flags.contains(.isAuction), let navigationController = environment.controller()?.navigationController as? NavigationController, let auctionContext = self.giftAuction {
                var textInputText = NSAttributedString()
                if let inputPanelView = self.inputPanel.view as? MessageInputPanelComponent.View, case let .text(text) = inputPanelView.getSendMessageInput() { textInputText = text }
                let controller = context.sharedContext.makeGiftAuctionBidScreen(
                    context: context, toPeerId: peerId, text: textInputText.string,
                    entities: generateChatInputTextEntities(textInputText), hideName: self.hideName,
                    auctionContext: auctionContext, acquiredGifts: component.auctionAcquiredGifts
                )
                let lease = environment.controller().flatMap(DeviceContactPresentationLease.owning)
                guard lease?.ownPushed(controller, navigation: navigationController) != false else { return }
                environment.controller()?.dismiss()
                navigationController.pushViewController(controller, animated: lease == nil, completion: {})
                return
            }

            guard let snapshot, let attemptId else { return }
            guard self.checkoutPolicy.stage == .preparing, self.checkoutPolicy.attemptId == attemptId,
                  let starsContext = context.starsContext,
                  self.checkoutAction(useLiveBalance: true) == .send,
                  BananaGiftCheckoutPolicy.matchesSnapshot(snapshot, self.currentCheckoutSnapshot()) else {
                self.checkoutPolicy.failPreparation(id: attemptId)
                self.state?.updated()
                return
            }
            let source: BotPaymentInvoiceSource
            switch snapshot.subject {
            case let .premium(product):
                guard let option = product.starsGiftOption else {
                    self.checkoutPolicy.failPreparation(id: attemptId)
                    self.state?.updated()
                    return
                }
                source = .premiumGift(peerId: snapshot.recipientId, option: option, text: snapshot.text, entities: snapshot.entities)
            case let .starGift(gift, _):
                source = .starGift(hideName: snapshot.hideName, includeUpgrade: snapshot.includeUpgrade, peerId: snapshot.recipientId, giftId: gift.id, text: snapshot.text, entities: snapshot.entities)
            }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            self.inProgress = true
            self.state?.updated()

            // Invoice preparation is a cancelable, retained request. No payment network call
            // can happen until this exact generation, quote and visible authorized context match.
            self.invoicePreparationDisposable.set((BotCheckoutController.InputData.fetch(context: context, source: source)
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self] inputData in
                guard let self, self.checkoutPolicy.stage == .preparing, self.checkoutPolicy.attemptId == attemptId else { return }
                let invoiceMatches = BananaGiftCheckoutPolicy.matchesInvoice(currency: inputData.form.invoice.currency, amounts: inputData.form.invoice.prices.map { $0.amount }, confirmedPrice: snapshot.price)
                let snapshotMatches = BananaGiftCheckoutPolicy.matchesSnapshot(snapshot, self.currentCheckoutSnapshot())
                let currentAction = self.checkoutAction(useLiveBalance: true)
                let visibleContext = self.isCurrentVisibleCheckout(component: component)
                guard currentAction == .send, snapshotMatches, visibleContext, invoiceMatches,
                      let pendingKey = self.pendingKey(), GiftSetupPendingRegistry.reserve(key: pendingKey, id: attemptId) else {
                    self.checkoutPolicy.failPreparation(id: attemptId)
                    self.inProgress = false
                    self.state?.updated()
                    if !invoiceMatches && visibleContext {
                        self.presentGiftCheckoutError(.serverProvided(BananaGiftCheckoutCopy.priceChanged(presentationData.strings.baseLanguageCode)), component: component, presentationData: presentationData)
                    }
                    return
                }
                guard self.checkoutPolicy.submit(id: attemptId, action: currentAction, snapshotMatches: snapshotMatches, visibleAuthorizedContext: visibleContext, invoiceMatches: invoiceMatches) else {
                    GiftSetupPendingRegistry.resolve(key: pendingKey, id: attemptId)
                    self.inProgress = false
                    self.state?.updated()
                    return
                }

                // Reserve, transition and send on the main queue without a UI update
                // or asynchronous boundary. The same gift cannot be charged twice
                // by reopening this sheet. A bounded wait never cancels the request.
                let completion = component.completion
                let selectionLease = self.environment?.controller().flatMap { DeviceContactPresentationLease.owning($0) }
                // Only the actual pre-RPC denial is a definite no-charge. Revocation
                // after dispatch must still settle the authorized payment receipt.
                var admissionDenied = false
                let admission: (() -> Bool)? = selectionLease.map { lease in {
                    guard lease.isCurrent else { admissionDenied = true; return false }
                    return true
                } }
                self.submittedPaymentDisposable = (context.engine.payments.sendStarsPaymentForm(formId: inputData.form.id, source: source, admission: admission)
                |> take(1)
                |> deliverOnMainQueue).startStandalone(next: { [weak self] result in
                    // The registry and balance belong to the authorized account,
                    // not the sheet. They resolve even after that sheet disappeared.
                    switch result {
                    case .done: GiftSetupPendingRegistry.resolve(key: pendingKey, id: attemptId)
                    case .externalVerificationRequired: GiftSetupPendingRegistry.markUnconfirmed(key: pendingKey, id: attemptId)
                    }
                    guard let self, self.checkoutPolicy.isAwaitingResult(id: attemptId) else {
                        starsContext.load(force: true)
                        return
                    }
                    let wasWaitingForResult = self.checkoutPolicy.stage == .waitingForResult
                    self.invalidatePaymentWaitTimer()
                    self.inProgress = false
                    switch result {
                    case .done:
                        self.checkoutPolicy.finish(id: attemptId, .confirmed)
                    case .externalVerificationRequired:
                        self.checkoutPolicy.finish(id: attemptId, .verificationRequired)
                        self.state?.updated()
                        if !wasWaitingForResult, selectionLease?.isCurrent != false, self.checkoutContextActive, self.checkoutScreenVisible, let controller = self.environment?.controller() {
                            let language = presentationData.strings.baseLanguageCode
                            let alert = textAlertController(context: context, title: BananaGiftCheckoutCopy.verificationTitle(language), text: BananaGiftCheckoutCopy.verification(language), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})])
                            if selectionLease?.ownPresented(alert) != false { controller.present(alert, in: .window(.root)) }
                        }
                        starsContext.load(force: true)
                        return
                    }
                    self.state?.updated()
                    guard !wasWaitingForResult, self.isCurrentVisibleCheckout(component: component),
                          let controller = self.environment?.controller(), let navigationController = controller.navigationController as? NavigationController else {
                        starsContext.load(force: true)
                        return
                    }
                    let complete: () -> Void = {
                        Queue.mainQueue().after(2.5) { starsContext.load(force: true) }
                        guard selectionLease?.isCurrent != false else { return }
                        if let completion {
                            completion()
                            
                            if let controller = self.environment?.controller() {
                                controller.dismiss()
                            }
                        }
                        
                    }

                    if peerId.namespace == Namespaces.Peer.CloudChannel, case let .starGift(starGift, _) = component.subject {
                        var controllers = navigationController.viewControllers
                        controllers = controllers.filter { !($0 is GiftSetupScreen) && !($0 is GiftOptionsScreenProtocol) }
                        navigationController.setViewControllers(controllers, animated: selectionLease == nil)
                        
                        let tooltipController = UndoOverlayController(
                            presentationData: presentationData,
                            content: .sticker(
                                context: context,
                                file: starGift.file,
                                loop: true,
                                title: nil,
                                text: presentationData.strings.Gift_Send_Success(snapshot.recipientName, snapshot.price <= Int64(Int32.max) ? presentationData.strings.Gift_Send_Success_Stars(Int32(snapshot.price)) : "★ " + presentationStringsFormattedNumber(snapshot.price, presentationData.dateTimeFormat.groupingSeparator)).string,
                                undoText: nil,
                                customAction: nil
                            ),
                            action: { _ in return true }
                        )
                        if selectionLease?.ownPresented(tooltipController) != false {
                            (navigationController.viewControllers.last as? ViewController)?.present(tooltipController, in: .current)
                        }
                        // Pure decoration is tracked with the same scoped child.
                        let confetti = ConfettiView(frame: navigationController.view.bounds)
                        if selectionLease?.track(confetti, hide: { $0.isHidden = true }, close: { $0.removeFromSuperview() }) != false {
                            navigationController.view.addSubview(confetti)
                        }
                    } else if peerId.namespace == Namespaces.Peer.CloudUser {
                        let navigateToChat = { [weak self] in
                            guard let self, selectionLease?.isCurrent != false, self.isCurrentVisibleCheckout(component: component) else { starsContext.load(force: true); return }
                            var controllers = navigationController.viewControllers
                            controllers = controllers.filter { !($0 is GiftSetupScreen) && !($0 is GiftOptionsScreenProtocol) && !($0 is PeerInfoScreen) && !($0 is ContactSelectionController) }
                            var foundController = false
                            // The selected-contact grant must own any fresh destination.
                            // Do not adopt or mutate a preexisting unrelated route.
                            for controller in controllers.reversed() where selectionLease == nil {
                                if let chatController = controller as? ChatController, case .peer(id: component.peerId) = chatController.chatLocation {
                                    chatController.hintPlayNextOutgoingGift()
                                    foundController = true
                                    break
                                }
                            }
                            if !foundController {
                                let chatController = component.context.sharedContext.makeChatController(context: component.context, chatLocation: .peer(id: component.peerId), subject: nil, botStart: nil, mode: .standard(.default), params: nil)
                                guard selectionLease?.ownPushed(chatController, navigation: navigationController) != false else { starsContext.load(force: true); return }
                                chatController.hintPlayNextOutgoingGift()
                                controllers.append(chatController)
                            }
                            guard selectionLease?.isCurrent != false else { starsContext.load(force: true); return }
                            navigationController.setViewControllers(controllers, animated: selectionLease == nil)
                            let expectedDestination = controllers.last
                            
                            if case let .starGift(starGift, _) = component.subject, let perUserLimit = starGift.perUserLimit {
                                Queue.mainQueue().after(0.5) {
                                    guard selectionLease?.isCurrent != false else { return }
                                    if selectionLease != nil, navigationController.viewControllers.last !== expectedDestination { return }
                                    let remains = max(0, perUserLimit.remains - 1)
                                    let text: String
                                    if remains == 0 {
                                        text = presentationData.strings.Gift_Send_Limited_Success_Text_None
                                    } else {
                                        text = presentationData.strings.Gift_Send_Limited_Success_Text(remains)
                                    }
                                    let tooltipController = UndoOverlayController(
                                        presentationData: presentationData,
                                        content: .sticker(
                                            context: context,
                                            file: starGift.file,
                                            loop: true,
                                            title: presentationData.strings.Gift_Send_Limited_Success_Title,
                                            text: text,
                                            undoText: nil,
                                            customAction: nil
                                        ),
                                        position: .top,
                                        action: { _ in return true }
                                    )
                                    guard selectionLease?.ownPresented(tooltipController) != false else { return }
                                    (navigationController.viewControllers.last as? ViewController)?.present(tooltipController, in: .current)
                                }
                            }
                            
                            complete()
                        }
                        let _ = (ApplicationSpecificNotice.incrementDismissedBirthdayPremiumGiftTip(accountManager: component.context.sharedContext.accountManager, peerId: component.peerId, timestamp: Int32(Date().timeIntervalSince1970))
                        |> deliverOnMainQueue).startStandalone(completed: navigateToChat)
                        return
                    }
                    
                    complete()
                }, error: { [weak self] error in
                    let definiteFailure: Bool
                    switch error {
                    case _ where admissionDenied:
                        definiteFailure = true
                        GiftSetupPendingRegistry.resolve(key: pendingKey, id: attemptId)
                    case .precheckoutFailed, .starGiftUserLimit, .starGiftOutOfStock, .disallowedStarGift:
                        definiteFailure = true
                        GiftSetupPendingRegistry.resolve(key: pendingKey, id: attemptId)
                    default:
                        definiteFailure = false
                        GiftSetupPendingRegistry.markUnconfirmed(key: pendingKey, id: attemptId)
                    }
                    guard let self, self.checkoutPolicy.isAwaitingResult(id: attemptId) else {
                        starsContext.load(force: true)
                        return
                    }
                    let wasWaitingForResult = self.checkoutPolicy.stage == .waitingForResult
                    self.invalidatePaymentWaitTimer()
                    self.inProgress = false
                    if definiteFailure {
                        self.checkoutPolicy.finish(id: attemptId, .definiteFailure)
                        self.state?.updated()
                        if !wasWaitingForResult && !admissionDenied && selectionLease?.isCurrent != false { self.presentGiftCheckoutError(error, component: component, presentationData: presentationData) }
                    } else {
                        // Unknown charge/delivery stays blocked across reopened sheets.
                        self.checkoutPolicy.finish(id: attemptId, .ambiguous)
                        self.state?.updated()
                        if !wasWaitingForResult { self.showUnconfirmedPayment(component: component, presentationData: presentationData) }
                    }
                    starsContext.load(force: true)
                }, completed: { [weak self] in
                    // Completion without a result must not silently unlock a second payment.
                    // A terminal callback that already resolved the entry is a no-op.
                    guard GiftSetupPendingRegistry.ledger.pending(for: pendingKey)?.id == attemptId,
                          GiftSetupPendingRegistry.ledger.pending(for: pendingKey)?.status == .inFlight else { return }
                    GiftSetupPendingRegistry.markUnconfirmed(key: pendingKey, id: attemptId)
                    guard let self, self.checkoutPolicy.isAwaitingResult(id: attemptId) else {
                        starsContext.load(force: true)
                        return
                    }
                    let wasWaitingForResult = self.checkoutPolicy.stage == .waitingForResult
                    self.invalidatePaymentWaitTimer()
                    self.checkoutPolicy.finish(id: attemptId, .ambiguous)
                    self.inProgress = false
                    self.state?.updated()
                    if !wasWaitingForResult { self.showUnconfirmedPayment(component: component, presentationData: presentationData) }
                    starsContext.load(force: true)
                })
                GiftSetupPendingRegistry.publish()
                self.startPaymentWaitTimer(attemptId: attemptId)
                self.state?.updated()
            }, error: { [weak self] error in
                guard let self, self.checkoutPolicy.stage == .preparing, self.checkoutPolicy.attemptId == attemptId else { return }
                self.checkoutPolicy.failPreparation(id: attemptId)
                self.inProgress = false
                self.state?.updated()
                let mapped: SendBotPaymentFormError
                switch error {
                case .disallowedStarGifts: mapped = .disallowedStarGift
                case .starGiftsUserLimit: mapped = .starGiftUserLimit
                default: mapped = .generic
                }
                self.presentGiftCheckoutError(mapped, component: component, presentationData: presentationData)
            }, completed: { [weak self] in
                guard let self, self.checkoutPolicy.stage == .preparing, self.checkoutPolicy.attemptId == attemptId else { return }
                self.checkoutPolicy.failPreparation(id: attemptId)
                self.inProgress = false
                self.state?.updated()
            }))
        }
        
        @objc private func previewTap() {
            self.deactivateInput()
        }
        
        private func updateInputMediaNode(
            component: GiftSetupScreenComponent,
            availableSize: CGSize,
            bottomInset: CGFloat,
            inputHeight: CGFloat,
            effectiveInputHeight: CGFloat,
            metrics: LayoutMetrics,
            deviceMetrics: DeviceMetrics,
            transition: ComponentTransition
        ) -> CGFloat {
            let bottomInset: CGFloat = bottomInset + 8.0
            let bottomContainerInset: CGFloat = 0.0
            let needsInputActivation: Bool = !"".isEmpty
            
            var height: CGFloat = 0.0
            if case .emoji = self.currentInputMode, let inputData = self.inputMediaNodeData {
                let inputMediaNode: ChatEntityKeyboardInputNode
                var inputMediaNodeTransition = transition
                var animateIn = false
                if let current = self.inputMediaNode {
                    inputMediaNode = current
                } else {
                    animateIn = true
                    inputMediaNodeTransition = inputMediaNodeTransition.withAnimation(.none)
                    inputMediaNode = ChatEntityKeyboardInputNode(
                        context: component.context,
                        currentInputData: inputData,
                        updatedInputData: self.inputMediaNodeDataPromise.get(),
                        defaultToEmojiTab: true,
                        opaqueTopPanelBackground: false,
                        useOpaqueTheme: true,
                        interaction: self.inputMediaInteraction,
                        chatPeerId: nil,
                        stateContext: self.inputMediaNodeStateContext,
                        forceHasPremium: true
                    )
                    inputMediaNode.clipsToBounds = true
                    
                    inputMediaNode.externalTopPanelContainerImpl = nil
                    inputMediaNode.useExternalSearchContainer = true
                    if inputMediaNode.view.superview == nil {
                        self.inputMediaNodeBackground.removeAllAnimations()
                        self.layer.addSublayer(self.inputMediaNodeBackground)
                        self.addSubview(inputMediaNode.view)
                    }
                    self.inputMediaNode = inputMediaNode
                }
                
                let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                let presentationInterfaceState = ChatPresentationInterfaceState(
                    chatWallpaper: .builtin(WallpaperSettings()),
                    theme: presentationData.theme,
                    preferredGlassType: .default,
                    strings: presentationData.strings,
                    dateTimeFormat: presentationData.dateTimeFormat,
                    nameDisplayOrder: presentationData.nameDisplayOrder,
                    limitsConfiguration: component.context.currentLimitsConfiguration.with { $0 },
                    fontSize: presentationData.chatFontSize,
                    bubbleCorners: presentationData.chatBubbleCorners,
                    accountPeerId: component.context.account.peerId,
                    mode: .standard(.default),
                    chatLocation: .peer(id: component.context.account.peerId),
                    subject: nil,
                    greetingData: nil,
                    pendingUnpinnedAllMessages: false,
                    activeGroupCallInfo: nil,
                    hasActiveGroupCall: false,
                    threadData: nil,
                    isGeneralThreadClosed: nil,
                    replyMessage: nil,
                    accountPeerColor: nil,
                    businessIntro: nil
                )
                
                let heightAndOverflow = inputMediaNode.updateLayout(width: availableSize.width, leftInset: 0.0, rightInset: 0.0, bottomInset: bottomInset, standardInputHeight: deviceMetrics.standardInputHeight(inLandscape: false), inputHeight: inputHeight < 100.0 ? inputHeight - bottomContainerInset : inputHeight, maximumHeight: availableSize.height, inputPanelHeight: 0.0, transition: .immediate, interfaceState: presentationInterfaceState, layoutMetrics: metrics, deviceMetrics: deviceMetrics, isVisible: true, isExpanded: false)
                let inputNodeHeight = heightAndOverflow.0
                let inputNodeFrame = CGRect(origin: CGPoint(x: 0.0, y: availableSize.height - inputNodeHeight), size: CGSize(width: availableSize.width, height: inputNodeHeight))
                
                let inputNodeBackgroundFrame = CGRect(origin: CGPoint(x: inputNodeFrame.minX, y: inputNodeFrame.minY - 6.0), size: CGSize(width: inputNodeFrame.width, height: inputNodeFrame.height + 6.0))
                
                if needsInputActivation {
                    let inputNodeFrame = inputNodeFrame.offsetBy(dx: 0.0, dy: inputNodeHeight)
                    ComponentTransition.immediate.setFrame(layer: inputMediaNode.layer, frame: inputNodeFrame)
                    ComponentTransition.immediate.setFrame(layer: self.inputMediaNodeBackground, frame: inputNodeBackgroundFrame)
                }
                
                if animateIn {
                    var targetFrame = inputNodeFrame
                    targetFrame.origin.y = availableSize.height
                    inputMediaNodeTransition.setFrame(layer: inputMediaNode.layer, frame: targetFrame)
                    
                    let inputNodeBackgroundTargetFrame = CGRect(origin: CGPoint(x: targetFrame.minX, y: targetFrame.minY - 6.0), size: CGSize(width: targetFrame.width, height: targetFrame.height + 6.0))
                    
                    inputMediaNodeTransition.setFrame(layer: self.inputMediaNodeBackground, frame: inputNodeBackgroundTargetFrame)
                    
                    transition.setFrame(layer: inputMediaNode.layer, frame: inputNodeFrame)
                    transition.setFrame(layer: self.inputMediaNodeBackground, frame: inputNodeBackgroundFrame)
                } else {
                    inputMediaNodeTransition.setFrame(layer: inputMediaNode.layer, frame: inputNodeFrame)
                    inputMediaNodeTransition.setFrame(layer: self.inputMediaNodeBackground, frame: inputNodeBackgroundFrame)
                }
                
                height = heightAndOverflow.0
            } else {
                self.inputMediaNodeTargetTag = nil
                
                if let inputMediaNode = self.inputMediaNode {
                    self.inputMediaNode = nil
                    var targetFrame = inputMediaNode.frame
                    targetFrame.origin.y = availableSize.height
                    transition.setFrame(view: inputMediaNode.view, frame: targetFrame, completion: { [weak inputMediaNode] _ in
                        if let inputMediaNode {
                            Queue.mainQueue().after(0.3) { [inputMediaNode] in
                                inputMediaNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.35, removeOnCompletion: false, completion: { [weak inputMediaNode] _ in
                                    inputMediaNode?.view.removeFromSuperview()
                                })
                            }
                        }
                    })
                    transition.setFrame(layer: self.inputMediaNodeBackground, frame: targetFrame, completion: { [weak self] _ in
                        Queue.mainQueue().after(0.3) {
                            guard let self else {
                                return
                            }
                            if self.currentInputMode == .text {
                                self.inputMediaNodeBackground.animateAlpha(from: 1.0, to: 0.0, duration: 0.35, removeOnCompletion: false, completion: { [weak self] finished in
                                    guard let self else {
                                        return
                                    }
                                    
                                    if finished {
                                        self.inputMediaNodeBackground.removeFromSuperlayer()
                                    }
                                    self.inputMediaNodeBackground.removeAllAnimations()
                                })
                            }
                        }
                    })
                }
            }
            
            return height
        }
        
        private func activateInput() {
            self.currentInputMode = .text
            if !hasFirstResponder(self) {
                if let view = self.inputPanel.view as? MessageInputPanelComponent.View {
                    view.activateInput()
                }
            } else {
                self.state?.updated(transition: .immediate)
            }
        }
        
        private var nextTransitionUserData: Any?
        @objc private func deactivateInput() {
            guard let _ = self.inputPanel.view as? MessageInputPanelComponent.View else {
                return
            }
            self.currentInputMode = .text
            if hasFirstResponder(self) {
                if let view = self.inputPanel.view as? MessageInputPanelComponent.View {
                    self.nextTransitionUserData = TextFieldComponent.AnimationHint(view: nil, kind: .textFocusChanged(isFocused: false))
                    if view.isActive {
                        view.deactivateInput(force: true)
                    } else {
                        self.endEditing(true)
                    }
                }
            } else {
                self.state?.updated(transition: .spring(duration: 0.4).withUserData(TextFieldComponent.AnimationHint(view: nil, kind: .textFocusChanged(isFocused: false))))
            }
        }
        
        func update(component: GiftSetupScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }
            
            let environment = environment[ViewControllerComponentContainer.Environment.self].value
            let themeUpdated = self.environment?.theme !== environment.theme
            
            let theme = environment.theme.withModalBlocksBackground()
            
            let resetScrolling = self.scrollView.bounds.width != availableSize.width
            
            // Narrowed by the side safe insets only where there is one on each side. Beside iPhone Duo's side strip
            // (one side only) the screen-centered sheet keeps its width: in landscape it already sits clear of the
            // strip, and in folded portrait it spans the strip as a bottom panel. Subtracting the left inset twice
            // made it 168pt narrower in landscape-right than in landscape-left.
            let fillingSideInset: CGFloat = environment.safeInsets.left == environment.safeInsets.right ? environment.safeInsets.left : 0.0
            let fillingSize: CGFloat
            if case .regular = environment.metrics.widthClass {
                fillingSize = min(availableSize.width, 414.0) - fillingSideInset * 2.0
            } else {
                fillingSize = min(availableSize.width, availableSize.height) - fillingSideInset * 2.0
            }
            let rawSideInset: CGFloat = floor((availableSize.width - fillingSize) * 0.5)
            let sideInset: CGFloat = rawSideInset + 24.0
            
            let peerName = self.peerMap[component.peerId]?.compactDisplayTitle ?? ""
            let isSelfGift = component.peerId == component.context.account.peerId
            let isChannelGift = component.peerId.namespace == Namespaces.Peer.CloudChannel
            
            if self.component == nil {
                if isSelfGift {
                    self.hideName = true
                }
                
                if case let .starGift(gift, _) = component.subject, gift.flags.contains(.isAuction), let giftAuctionsManager = component.context.giftAuctionsManager {
                    let _ = (giftAuctionsManager.auctionContext(for: .giftId(gift.id))
                    |> deliverOnMainQueue).start(next: { [weak self] auctionContext in
                        guard let self, let auctionContext else {
                            return
                        }
                        self.giftAuction = auctionContext
                        self.giftAuctionDisposable = (auctionContext.state
                        |> deliverOnMainQueue).start(next: { [weak self] state in
                            guard let self else {
                                return
                            }
                            self.giftAuctionState = state
                            self.state?.updated()
                        })
                        
                        self.giftAuctionTimer = SwiftSignalKit.Timer(timeout: 0.5, repeat: true, completion: { [weak self] in
                            self?.state?.updated()
                        }, queue: Queue.mainQueue())
                        self.giftAuctionTimer?.start()
                    })
                }
                                
                var releasedBy: EnginePeer.Id?
                if case let .starGift(gift, true) = component.subject, gift.upgradeStars != nil {
                    self.includeUpgrade = true
                }
                if case let .starGift(gift, _) = component.subject {
                    releasedBy = gift.releasedBy
                }
                
                var peerIds: [EnginePeer.Id] = [
                    component.context.account.peerId,
                    component.peerId
                ]
                if let releasedBy {
                    peerIds.append(releasedBy)
                }
                
                let _ = combineLatest(queue: Queue.mainQueue(),
                    component.context.engine.data.get(EngineDataMap(
                        peerIds.map { peerId -> TelegramEngine.EngineData.Item.Peer.Peer in
                            return TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                        }
                    )),
                    component.context.engine.data.get(
                        TelegramEngine.EngineData.Item.Peer.SendPaidMessageStars(id: component.peerId)
                    )
                ).start(next: { [weak self] peers, sendPaidMessageStars in
                    guard let self else {
                        return
                    }
                    var peersMap: [EnginePeer.Id: EnginePeer] = [:]
                    for (peerId, maybePeer) in peers {
                        if let peer = maybePeer {
                            peersMap[peerId] = peer
                        }
                    }
                    self.peerMap = peersMap
                    self.sendPaidMessageStars = sendPaidMessageStars
                    
                    self.state?.updated()
                })
                
                self.inputMediaNodeDataPromise.set(
                    ChatEntityKeyboardInputNode.inputData(
                        context: component.context,
                        chatPeerId: nil,
                        areCustomEmojiEnabled: true,
                        hasTrending: false,
                        hasSearch: true,
                        hasStickers: false,
                        hasGifs: false,
                        hideBackground: true,
                        maskEdge: .clip,
                        forceHasPremium: true,
                        sendGif: nil
                    )
                )
                self.inputMediaNodeDataDisposable = (self.inputMediaNodeDataPromise.get()
                |> deliverOnMainQueue).start(next: { [weak self] value in
                    guard let self else {
                        return
                    }
                    self.inputMediaNodeData = value
                })
                
                self.inputMediaInteraction = ChatEntityKeyboardInputNode.Interaction(
                    sendSticker: { _, _, _, _, _, _, _, _, _ in
                        return false
                    },
                    sendEmoji: { _, _, _ in
                    },
                    sendGif: { _, _, _, _, _ in
                        return false
                    },
                    sendBotContextResultAsGif: { _, _ , _, _, _, _ in
                        return false
                    },
                    editGif: { _, _ in
                    },
                    updateChoosingSticker: { _ in
                    },
                    switchToTextInput: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.currentInputMode = .text
                        self.state?.updated(transition: .spring(duration: 0.4))
                    },
                    dismissTextInput: {
                    },
                    insertText: { [weak self] text in
                        guard let self else {
                            return
                        }
                        self.inputPanelExternalState.insertText(text)
                    },
                    backwardsDeleteText: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.inputPanelExternalState.deleteBackward()
                    },
                    openStickerEditor: {
                    },
                    presentController: { [weak self] c, a in
                        guard let self else {
                            return
                        }
                        self.environment?.controller()?.present(c, in: .window(.root), with: a)
                    },
                    presentGlobalOverlayController: { [weak self] c, a in
                        guard let self else {
                            return
                        }
                        self.environment?.controller()?.presentInGlobalOverlay(c, with: a)
                    },
                    getNavigationController: { [weak self] () -> NavigationController? in
                        guard let self else {
                            return nil
                        }
                        guard let controller = self.environment?.controller() as? GiftSetupScreen else {
                            return nil
                        }
                        
                        if let navigationController = controller.navigationController as? NavigationController {
                            return navigationController
                        }
                        return nil
                    },
                    requestLayout: { [weak self] transition in
                        guard let self else {
                            return
                        }
                        if !self.isUpdating {
                            self.state?.updated(transition: ComponentTransition(transition))
                        }
                    }
                )
                
                if let fixtureBalance = component.fixtureBalance {
                    self.balanceSnapshot = fixtureBalance
                    self.checkoutContextActive = true
                } else {
                    self.pendingRegistryDisposable.set((GiftSetupPendingRegistry.updates.get()
                    |> deliverOnMainQueue).start(next: { [weak self] _ in
                        guard let self, !self.isUpdating else { return }
                        self.state?.updated()
                    }))
                    self.checkoutContextDisposable.set((combineLatest(
                        component.context.sharedContext.activeAccountContexts,
                        component.context.sharedContext.applicationBindings.applicationIsActive
                    )
                    |> deliverOnMainQueue).start(next: { [weak self] accounts, active in
                        guard let self else { return }
                        let isCurrent = active && accounts.primary === component.context
                        if self.checkoutContextActive != isCurrent {
                            self.checkoutContextActive = isCurrent
                            if !isCurrent {
                                self.cancelInvoicePreparation()
                                if !self.topUpScreenPresented { self.checkoutPolicy.returnFromTopUp() }
                                self.topUpRequestDisposable.set(nil)
                                self.checkoutPolicy.cancelConfirmation()
                            }
                            if !self.isUpdating { self.state?.updated() }
                        }
                    }))
                    if let starsContext = component.context.starsContext {
                        self.balanceSnapshot = Self.balance(from: starsContext.currentState)
                        self.balanceDisposable.set((starsContext.state
                        |> deliverOnMainQueue).start(next: { [weak self] value in
                            guard let self else { return }
                            let balance = Self.balance(from: value)
                            let refreshCompleted: Bool
                            if case .known = balance {
                                refreshCompleted = self.awaitingBalanceRefresh
                                self.awaitingBalanceRefresh = false
                            } else {
                                refreshCompleted = false
                            }
                            if self.balanceSnapshot != balance || refreshCompleted {
                                self.balanceSnapshot = balance
                                if !self.isUpdating { self.state?.updated() }
                            }
                        }))
                    }
                    self.optionsDisposable = (component.context.engine.payments.starsTopUpOptions()
                    |> deliverOnMainQueue).start(next: { [weak self] options in
                        self?.options = options
                    })
                }
                
                if component.fixtureBalance == nil, case let .starGift(gift, _) = component.subject {
                    if let _ = gift.upgradeStars {
                        self.previewPromise.set(
                            component.context.engine.payments.starGiftUpgradePreview(giftId: gift.id)
                        )
                    }
                    
                    self.updateDisposable = component.context.engine.payments.keepStarGiftsUpdated().start()
                }
            }
            
            self.component = component
            self.state = state
            self.environment = environment
            
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            
            if themeUpdated {
                self.dimView.backgroundColor = UIColor(white: 0.0, alpha: 0.5)
                self.backgroundLayer.backgroundColor = theme.list.blocksBackgroundColor.cgColor
            }
                        
            transition.setFrame(view: self.dimView, frame: CGRect(origin: CGPoint(), size: availableSize))
            
            let sectionSpacing: CGFloat = 18.0
            let language = environment.strings.baseLanguageCode
            let giftPreviewStatusText = BananaGiftCheckoutCopy.previewStatus(self.previewStatus(), language)
            let pageColor = theme.list.blocksBackgroundColor.withAlphaComponent(1.0)
            let pageInk = theme.list.itemPrimaryTextColor.readableThemeColor(on: pageColor, minimumRatio: 4.5)
            let secondaryInk = theme.list.itemSecondaryTextColor.readableThemeColor(on: pageColor, minimumRatio: 4.5)
            
            var contentHeight: CGFloat = 64.0
            transition.setBounds(view: self.navigationBarContainer, bounds: CGRect(x: 0.0, y: 0.0, width: availableSize.width, height: contentHeight))
            // The sheet may be scaled slightly when it is presented. A
            // genuine 48 pt control retains a 44 pt touch target then too.
            let headerButtonSize = CGSize(width: 48.0, height: 48.0)
            let headerButtonInset: CGFloat = 14.0
   
            if self.backgroundHandleView.image == nil {
                self.backgroundHandleView.image = generateStretchableFilledCircleImage(diameter: 5.0, color: .white)?.withRenderingMode(.alwaysTemplate)
            }
            self.backgroundHandleView.tintColor = environment.theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.2)
            let backgroundHandleFrame = CGRect(origin: CGPoint(x: floor((availableSize.width - 36.0) * 0.5), y: 5.0), size: CGSize(width: 36.0, height: 5.0))
            if self.backgroundHandleView.superview == nil {
                self.navigationBarContainer.addSubview(self.backgroundHandleView)
            }
            transition.setFrame(view: self.backgroundHandleView, frame: backgroundHandleFrame)
            
            let closeButtonSize = self.closeButton.update(
                transition: .immediate,
                component: AnyComponent(GlassBarButtonComponent(
                    size: headerButtonSize,
                    backgroundColor: nil,
                    isDark: environment.theme.overallDarkAppearance,
                    state: .glass,
                    isEnabled: !self.blocksDismissalForSubmittedPayment,
                    component: AnyComponentWithIdentity(id: "close", component: AnyComponent(
                        BundleIconComponent(
                            name: "Navigation/Close",
                            tintColor: environment.theme.chat.inputPanel.panelControlColor
                        )
                    )),
                    action: { [weak self] _ in
                        guard let self, !self.blocksDismissalForSubmittedPayment else {
                            return
                        }
                        self.environment?.controller()?.dismiss()
                    },
                    accessibility: ComponentAccessibility(label: self.checkoutPolicy.stage == .waitingForResult ? BananaGiftCheckoutCopy.closeAndCheckLater(language) : environment.strings.Common_Close)
                )),
                environment: {},
                containerSize: headerButtonSize
            )
            #if targetEnvironment(macCatalyst)
            let trailingEdge = availableSize.width - max(rawSideInset, environment.safeInsets.right) - headerButtonInset
            var closeButtonFrame = CGRect(origin: CGPoint(x: trailingEdge - closeButtonSize.width, y: headerButtonInset), size: closeButtonSize)
            #else
            let closeButtonFrame = CGRect(origin: CGPoint(x: rawSideInset + headerButtonInset, y: headerButtonInset), size: closeButtonSize)
            #endif
            if let view = self.closeButton.view {
                if view.superview == nil { self.navigationBarContainer.addSubview(view) }
                view.accessibilityIdentifier = "gift.close"
                view.isUserInteractionEnabled = !self.blocksDismissalForSubmittedPayment
            }

            self.navigationTitle.text = BananaGiftCheckoutCopy.title(language)
            self.navigationTitle.font = Font.semibold(min(20.0, max(16.0, presentationData.listsFontSize.baseDisplaySize)))
            self.navigationTitle.textColor = pageInk
            self.navigationTitle.textAlignment = .center
            self.navigationTitle.numberOfLines = 2
            self.navigationTitle.adjustsFontSizeToFitWidth = true
            self.navigationTitle.minimumScaleFactor = 0.8
            self.navigationTitle.isAccessibilityElement = true
            self.navigationTitle.accessibilityTraits = [.header]
            self.navigationTitle.accessibilityLabel = self.navigationTitle.text
            self.navigationTitle.accessibilityIdentifier = "gift.title"
            self.navigationTitle.isUserInteractionEnabled = false
            if self.navigationTitle.superview == nil { self.navigationBarContainer.addSubview(self.navigationTitle) }
            let titleInset = max(rawSideInset, max(environment.safeInsets.left, environment.safeInsets.right)) + 68.0
            transition.setFrame(view: self.navigationTitle, frame: CGRect(x: titleInset, y: 14.0, width: max(0.0, availableSize.width - titleInset * 2.0), height: 48.0))
            
            if environment.inputHeight > 0.0  {
                var doneButtonTransition = transition
                let doneButton: ComponentView<Empty>
                if let current = self.doneButton {
                    doneButton = current
                } else {
                    doneButton = ComponentView()
                    self.doneButton = doneButton
                    doneButtonTransition = .immediate
                }
                
                let doneButtonSize = doneButton.update(
                    transition: .immediate,
                    component: AnyComponent(GlassBarButtonComponent(
                        size: headerButtonSize,
                        backgroundColor: environment.theme.list.itemCheckColors.fillColor,
                        isDark: environment.theme.overallDarkAppearance,
                        state: .tintedGlass,
                        component: AnyComponentWithIdentity(id: "done", component: AnyComponent(
                            BundleIconComponent(
                                name: "Navigation/Done",
                                tintColor: environment.theme.list.itemCheckColors.foregroundColor
                            )
                        )),
                        action: { [weak self] _ in
                            // Keyboard Done ends editing; only the priced CTA authorizes checkout.
                            self?.deactivateInput()
                        },
                        accessibility: ComponentAccessibility(label: environment.strings.Common_Done)
                    )),
                    environment: {},
                    containerSize: headerButtonSize
                )
                // Clear of the side strip's status corner when the sheet spans it (iPhone Duo, folded portrait); on the
                // unfolded screen in portrait `updateScrolling` moves it clear of the status island while the sheet's
                // top is beside it.
                let doneButtonFrame = CGRect(origin: CGPoint(x: availableSize.width - rawSideInset - headerButtonInset - max(0.0, environment.safeInsets.right - rawSideInset) - doneButtonSize.width, y: headerButtonInset), size: doneButtonSize)
                #if targetEnvironment(macCatalyst)
                closeButtonFrame.origin.x = doneButtonFrame.minX - 12.0 - closeButtonSize.width
                #endif
                if environment.navigationBarTrailingButtonsInset > 0.0, let island = environment.reservedCorners.topRight {
                    let islandInset = max(0.0, environment.safeInsets.right + environment.navigationBarTrailingButtonsInset - rawSideInset) - max(0.0, environment.safeInsets.right - rawSideInset)
                    self.doneButtonIslandLayout = (doneButtonFrame, islandInset, island.height)
                } else {
                    self.doneButtonIslandLayout = nil
                }
                if let doneButtonView = doneButton.view {
                    doneButtonView.accessibilityIdentifier = "gift.keyboard.done"
                    if doneButtonView.superview == nil {
                        doneButtonView.layer.rasterizationScale = UIScreenScale
                        self.navigationBarContainer.addSubview(doneButtonView)
                        
                        if !transition.animation.isImmediate {
                            doneButtonView.layer.shouldRasterize = true
                            transition.animateScale(view: doneButtonView, from: 0.01, to: 1.0, completion: { _ in
                                doneButtonView.layer.shouldRasterize = false
                            })
                            transition.animateAlpha(view: doneButtonView, from: 0.0, to: 1.0)
                        }
                    }
                    doneButtonTransition.setPosition(view: doneButtonView, position: doneButtonFrame.center)
                    doneButtonTransition.setBounds(view: doneButtonView, bounds: CGRect(origin: .zero, size: doneButtonFrame.size))
                }
            } else if let doneButton = self.doneButton {
                self.doneButton = nil
                self.doneButtonIslandLayout = nil
                if let doneButtonView = doneButton.view {
                    doneButtonView.layer.shouldRasterize = true
                    doneButtonView.layer.animateScale(from: 1.0, to: 0.01, duration: 0.25, removeOnCompletion: false)
                    doneButtonView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { _ in
                        doneButtonView.removeFromSuperview()
                    })
                }
            }
            
            if let view = self.closeButton.view {
                transition.setFrame(view: view, frame: closeButtonFrame)
            }
            // These are the actual hosted views, not synthetic AX proxies.
            // Omit a disappearing keyboard Done immediately.
            self.navigationBarContainer.accessibilityElements = ([self.navigationTitle] as [UIView]) + [self.closeButton.view, self.doneButton?.view].compactMap { $0 }

            let containerInset: CGFloat = environment.statusBarHeight + 10.0
            
            var initialContentHeight = contentHeight
            let clippingY: CGFloat
                        
            let giftConfiguration = GiftConfiguration.with(appConfiguration: component.context.currentAppConfiguration.with { $0 })
                    
            let footerFontSize = floor(presentationData.listsFontSize.baseDisplaySize * 13.0 / 17.0)
            let footerAttributes = MarkdownAttributes(
                body: MarkdownAttributeSet(font: Font.regular(footerFontSize), textColor: environment.theme.list.freeTextColor),
                bold: MarkdownAttributeSet(font: Font.semibold(footerFontSize), textColor: environment.theme.list.freeTextColor),
                link: MarkdownAttributeSet(font: Font.regular(footerFontSize), textColor: environment.theme.list.itemAccentColor),
                linkAttribute: { contents in
                    return (TelegramTextAttributes.URL, contents)
                }
            )
                        
            var inputHeight: CGFloat = 0.0
            inputHeight += self.updateInputMediaNode(
                component: component,
                availableSize: availableSize,
                bottomInset: environment.safeInsets.bottom,
                inputHeight: 0.0,
                effectiveInputHeight: environment.deviceMetrics.standardInputHeight(inLandscape: false),
                metrics: environment.metrics,
                deviceMetrics: environment.deviceMetrics,
                transition: transition
            )
            if self.inputMediaNode == nil {
                if environment.inputHeight.isZero && self.inputPanelExternalState.isEditing, let previousInputHeight = self.previousInputHeight {
                    inputHeight = previousInputHeight
                } else {
                    inputHeight = environment.inputHeight
                }
            }
            self.previousInputHeight = inputHeight
                         
            let listItemParams = ListViewItemLayoutParams(width: fillingSize, leftInset: 0.0, rightInset: 0.0, availableHeight: 10000.0, isStandalone: true)
            var introContentSize = CGSize()
            var giftMessageEditorHeight: CGFloat = 0.0
            if let accountPeer = self.peerMap[component.context.account.peerId] {
                var inputPanelSize = CGSize()
                let inputPanelInset: CGFloat = 16.0
                if self.sendPaidMessageStars == nil {
                    let nextInputMode: MessageInputPanelComponent.InputMode
                    switch self.currentInputMode {
                    case .text:
                        nextInputMode = .emoji
                    case .emoji:
                        nextInputMode = .text
                    default:
                        nextInputMode = .emoji
                    }
                    
                    self.inputPanel.parentState = state
                    inputPanelSize = self.inputPanel.update(
                        transition: transition,
                        component: AnyComponent(MessageInputPanelComponent(
                            externalState: self.inputPanelExternalState,
                            context: component.context,
                            theme: environment.theme,
                            strings: environment.strings,
                            style: .gift,
                            placeholder: .plain(environment.strings.Gift_Send_Customize_MessagePlaceholder),
                            sendPaidMessageStars: nil,
                            maxLength: Int(giftConfiguration.maxCaptionLength),
                            queryTypes: [],
                            alwaysDarkWhenHasText: false,
                            useGrayBackground: false,
                            resetInputContents: nil,
                            nextInputMode: { _ in return nextInputMode },
                            areVoiceMessagesAvailable: false,
                            presentController: { c in
                            },
                            presentInGlobalOverlay: { c in
                            },
                            sendMessageAction: { [weak self] _ in
                                guard let self else {
                                    return
                                }
                                self.deactivateInput()
                            },
                            sendMessageOptionsAction: nil,
                            sendStickerAction: { _ in },
                            setMediaRecordingActive: nil,
                            lockMediaRecording: {
                            },
                            stopAndPreviewMediaRecording: {
                            },
                            discardMediaRecordingPreview: nil,
                            attachmentAction: nil,
                            myReaction: nil,
                            likeAction: nil,
                            likeOptionsAction: nil,
                            inputModeAction: { [weak self] in
                                if let self {
                                    switch self.currentInputMode {
                                    case .text:
                                        self.currentInputMode = .emoji
                                    case .emoji:
                                        self.currentInputMode = .text
                                    default:
                                        self.currentInputMode = .emoji
                                    }
                                    if self.currentInputMode == .text {
                                        self.activateInput()
                                    } else {
                                        self.state?.updated(transition: .immediate)
                                    }
                                }
                            },
                            timeoutAction: nil,
                            forwardAction: nil,
                            paidMessageAction: nil,
                            moreAction: nil,
                            presentCaptionPositionTooltip: nil,
                            presentVoiceMessagesUnavailableTooltip: nil,
                            presentTextLengthLimitTooltip: {
                            },
                            presentTextFormattingTooltip: {
                            },
                            paste: { _ in
                            },
                            audioRecorder: nil,
                            videoRecordingStatus: nil,
                            isRecordingLocked: false,
                            hasRecordedVideo: false,
                            recordedAudioPreview: nil,
                            hasRecordedVideoPreview: false,
                            wasRecordingDismissed: false,
                            timeoutValue: nil,
                            timeoutSelected: false,
                            displayGradient: false,
                            bottomInset: 0.0,
                            isFormattingLocked: false,
                            hideKeyboard: self.currentInputMode == .emoji,
                            customInputView: nil,
                            forceIsEditing: self.currentInputMode == .emoji,
                            disabledPlaceholder: nil,
                            header: nil,
                            isChannel: false,
                            storyItem: nil,
                            chatLocation: nil
                        )),
                        environment: {},
                        containerSize: CGSize(width: fillingSize - inputPanelInset * 2.0, height: 160.0)
                    )
                }
                
                var upgradeStars: Int64?
                let subject: ChatGiftPreviewItem.Subject
                var releasedBy: EnginePeer.Id?
                switch component.subject {
                case let .premium(product):
                    if self.payWithStars, let starsPrice = product.starsPrice {
                        subject = .premium(months: product.months, amount: starsPrice, currency: "XTR")
                    } else {
                        let (currency, amount) = product.storeProduct?.priceCurrencyAndAmount ?? ("USD", 1)
                        subject = .premium(months: product.months, amount: amount, currency: currency)
                    }
                case let .starGift(gift, _):
                    subject = .starGift(gift: gift)
                    upgradeStars = gift.upgradeStars
                    releasedBy = gift.releasedBy
                }
                
                var peers: [EnginePeer] = [accountPeer]
                if let peer = self.peerMap[component.peerId] {
                    peers.append(peer)
                }
                if let releasedBy, let peer = self.peerMap[releasedBy] {
                    peers.append(peer)
                }
                
                var textInputText = NSAttributedString()
                if let inputPanelView = self.inputPanel.view as? MessageInputPanelComponent.View, case let .text(text) = inputPanelView.getSendMessageInput(applyAutocorrection: false) {
                    textInputText = text
                }
                // The message editor is a separate form control below the preview, not an
                // overlapping glass surface obscuring the card or status.
                giftMessageEditorHeight = inputPanelSize.height > 0.0 ? inputPanelSize.height + 16.0 : 0.0
                introContentSize = self.introContent.update(
                    transition: transition,
                    component: AnyComponent(
                        ListItemComponentAdaptor(
                            itemGenerator: ChatGiftPreviewItem(
                                context: component.context,
                                theme: environment.theme,
                                componentTheme: environment.theme,
                                strings: environment.strings,
                                sectionId: 0,
                                fontSize: presentationData.chatFontSize,
                                chatBubbleCorners: presentationData.chatBubbleCorners,
                                wallpaper: .color(theme.list.blocksBackgroundColor.rgb),
                                dateTimeFormat: environment.dateTimeFormat,
                                nameDisplayOrder: presentationData.nameDisplayOrder,
                                peers: peers,
                                subject: subject,
                                chatPeerId: component.peerId,
                                text: textInputText.string,
                                entities: generateChatInputTextEntities(textInputText),
                                upgradeStars: self.includeUpgrade ? upgradeStars : nil,
                                chargeStars: nil,
                                contentHeight: 280.0,
                                isGiftSetupPreview: true,
                                giftSetupPreviewStatus: giftPreviewStatusText
                            ),
                            params: listItemParams
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: fillingSize, height: 10000.0)
                )
                if let introContentView = self.introContent.view {
                    if introContentView.superview == nil {
                        introContentView.clipsToBounds = true
                        introContentView.layer.cornerRadius = 0.0
                        
                        self.scrollContentView.addSubview(introContentView)
                        introContentView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.previewTap)))
                    }
                    introContentView.isAccessibilityElement = true
                    introContentView.accessibilityIdentifier = "gift.preview"
                    introContentView.accessibilityLabel = BananaGiftCheckoutCopy.title(language) + ". " + giftPreviewStatusText
                    introContentView.accessibilityValue = [self.giftDescription(component: component, strings: environment.strings), self.peerMap[component.peerId]?.compactDisplayTitle, textInputText.string.isEmpty ? nil : textInputText.string].compactMap { $0 }.joined(separator: ", ")
                    transition.setFrame(view: introContentView, frame: CGRect(origin: CGPoint(x: rawSideInset, y: contentHeight), size: introContentSize))
                }
                
                let glassContainerFrame = CGRect(origin: CGPoint(x: rawSideInset + inputPanelInset, y: contentHeight + introContentSize.height + 8.0 - 20.0), size: CGSize(width: inputPanelSize.width, height: inputPanelSize.height + 40.0))
                self.glassContainerView.update(size: glassContainerFrame.size, isDark: theme.overallDarkAppearance, transition: transition)
                
                let inputPanelFrame = CGRect(origin: CGPoint(x: 0.0, y: 20.0), size: inputPanelSize)
                if let inputPanelView = self.inputPanel.view {
                    (inputPanelView as? MessageInputPanelComponent.View)?.inputTextView?.accessibilityIdentifier = "gift.message"
                    if inputPanelView.superview == nil {
                        self.scrollContentView.addSubview(self.glassContainerView)
                        self.glassContainerView.contentView.addSubview(inputPanelView)
                    }
                    transition.setFrame(view: self.glassContainerView, frame: glassContainerFrame)
                    transition.setFrame(view: inputPanelView, frame: inputPanelFrame)
                }
            }
            contentHeight += introContentSize.height + giftMessageEditorHeight
            contentHeight += sectionSpacing
            
            if case let .starGift(starGift, forceUnique) = component.subject, let availability = starGift.availability, availability.resale > 0 {
                if let forceUnique, !forceUnique {
                } else {
                    let resaleSectionSize = self.resaleSection.update(
                        transition: transition,
                        component: AnyComponent(ListSectionComponent(
                            theme: theme,
                            style: .glass,
                            header: nil,
                            footer: nil,
                            items: [
                                AnyComponentWithIdentity(id: 0, component: AnyComponent(ListActionItemComponent(
                                    theme: theme,
                                    style: .glass,
                                    title: AnyComponent(VStack([
                                        AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(
                                            MultilineTextComponent(
                                                text: .plain(NSAttributedString(string: environment.strings.Gift_Send_AvailableForResale, font: Font.regular(presentationData.listsFontSize.baseDisplaySize), textColor: theme.list.itemPrimaryTextColor))
                                            )
                                        )),
                                    ], alignment: .left, spacing: 2.0)),
                                    icon: ListActionItemComponent.Icon(component: AnyComponentWithIdentity(id: 0, component: AnyComponent(MultilineTextComponent(
                                        text: .plain(NSAttributedString(
                                            string: presentationStringsFormattedNumber(Int32(availability.resale), environment.dateTimeFormat.groupingSeparator),
                                            font: Font.regular(presentationData.listsFontSize.baseDisplaySize),
                                            textColor: theme.list.itemSecondaryTextColor
                                        )),
                                        maximumNumberOfLines: 1
                                    )))),
                                    accessory: .arrow,
                                    action: { [weak self] _ in
                                        guard let self, let component = self.component, let controller = environment.controller() else {
                                            return
                                        }
                                        let storeController = component.context.sharedContext.makeGiftStoreController(
                                            context: component.context,
                                            peerId: component.peerId,
                                            gift: starGift
                                        )
                                        controller.push(storeController)
                                    }
                                )))
                            ]
                        )),
                        environment: {},
                        containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 10000.0)
                    )
                    let resaleSectionFrame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: resaleSectionSize)
                    if let resaleSectionView = self.resaleSection.view {
                        if resaleSectionView.superview == nil {
                            self.scrollContentView.addSubview(resaleSectionView)
                        }
                        transition.setFrame(view: resaleSectionView, frame: resaleSectionFrame)
                    }
                    contentHeight += resaleSectionSize.height
                    contentHeight += sectionSpacing
                }
            }
            
            switch component.subject {
            case let .premium(product):
                let balance: Int64?
                if case let .known(value, _) = self.balanceSnapshot, !self.awaitingBalanceRefresh { balance = value } else { balance = nil }
                if let starsPrice = product.starsPrice { //}, balance >= starsPrice {
                    let balanceString = balance.map { presentationStringsFormattedNumber($0, environment.dateTimeFormat.groupingSeparator) } ?? "—"
                    
                    let starsFooterRawString = balance == nil ? BananaGiftCheckoutCopy.unavailableBalance(language) : environment.strings.Gift_Send_PayWithStars_Info("# \(balanceString)").string
                    let starsFooterText = NSMutableAttributedString(attributedString: parseMarkdownIntoAttributedString(starsFooterRawString, attributes: footerAttributes))
                    
                    if self.cachedChevronImage == nil || self.cachedChevronImage?.1 !== environment.theme {
                        self.cachedChevronImage = (generateTintedImage(image: UIImage(bundleImageName: "Item List/InlineTextRightArrow"), color: theme.list.itemAccentColor)!, environment.theme)
                    }
                    if let range = starsFooterText.string.range(of: "#") {
                        starsFooterText.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: false)), range: NSRange(range, in: starsFooterText.string))
                    }
                    if let range = starsFooterText.string.range(of: ">"), let chevronImage = self.cachedChevronImage?.0 {
                        starsFooterText.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: starsFooterText.string))
                    }
                    
                    let priceString = presentationStringsFormattedNumber(Int32(starsPrice), environment.dateTimeFormat.groupingSeparator)
                    let starsAttributedText = NSMutableAttributedString(string: environment.strings.Gift_Send_PayWithStars("#\(priceString)").string, font: Font.regular(presentationData.listsFontSize.baseDisplaySize), textColor: theme.list.itemPrimaryTextColor)
                    let range = (starsAttributedText.string as NSString).range(of: "#")
                    if range.location != NSNotFound {
                        starsAttributedText.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: false)), range: range)
                        starsAttributedText.addAttribute(.baselineOffset, value: 1.0, range: range)
                    }
                    
                    let starsSectionSize = self.starsSection.update(
                        transition: transition,
                        component: AnyComponent(ListSectionComponent(
                            theme: theme,
                            style: .glass,
                            header: nil,
                            footer: AnyComponent(MultilineTextWithEntitiesComponent(
                                context: component.context,
                                animationCache: component.context.animationCache,
                                animationRenderer: component.context.animationRenderer,
                                placeholderColor: .clear,
                                text: .plain(starsFooterText),
                                maximumNumberOfLines: 0,
                                highlightColor: theme.list.itemAccentColor.withAlphaComponent(0.1),
                                highlightInset: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: -8.0),
                                highlightAction: { attributes in
                                    if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                                        return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                                    } else {
                                        return nil
                                    }
                                },
                                tapAction: { [weak self] _, _ in
                                    guard let self, !self.inProgress, self.checkoutPolicy.stage == .idle, let component = self.component, component.fixtureBalance == nil,
                                          self.isCurrentVisibleCheckout(component: component), let controller = self.environment?.controller(), let starsContext = component.context.starsContext else { return }
                                    self.topUpRequestDisposable.set((self.optionsPromise.get()
                                    |> filter { $0 != nil }
                                    |> take(1)
                                    |> deliverOnMainQueue).start(next: { [weak self, weak controller] options in
                                        guard let self, let controller, !self.inProgress, self.checkoutPolicy.stage == .idle,
                                              self.isCurrentVisibleCheckout(component: component) else { return }
                                        let purchaseController = component.context.sharedContext.makeStarsPurchaseScreen(context: component.context, starsContext: starsContext, options: options ?? [], purpose: .generic, targetPeerId: nil, customTheme: nil, completion: { stars in
                                            starsContext.add(balance: StarsAmount(value: stars, nanos: 0))
                                        })
                                        self.topUpScreenPresented = true
                                        controller.push(purchaseController)
                                    }))
                                }
                            )),
                            items: [
                                AnyComponentWithIdentity(id: 0, component: AnyComponent(ListActionItemComponent(
                                    theme: theme,
                                    style: .glass,
                                    title: AnyComponent(VStack([
                                        AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(
                                            MultilineTextWithEntitiesComponent(
                                                context: component.context,
                                                animationCache: component.context.animationCache,
                                                animationRenderer: component.context.animationRenderer,
                                                placeholderColor: theme.list.mediaPlaceholderColor,
                                                text: .plain(starsAttributedText)
                                            )
                                        )),
                                    ], alignment: .left, spacing: 2.0)),
                                    accessory: .toggle(ListActionItemComponent.Toggle(style: .regular, isOn: self.payWithStars, isEnabled: !self.checkoutFormLocked, action: { [weak self] _ in
                                        guard let self, !self.checkoutFormLocked else {
                                            return
                                        }
                                        self.payWithStars = !self.payWithStars
                                        self.state?.updated(transition: .spring(duration: 0.4))
                                    })),
                                    action: nil
                                )))
                            ]
                        )),
                        environment: {},
                        containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 10000.0)
                    )
                    let starsSectionFrame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: starsSectionSize)
                    if let starsSectionView = self.starsSection.view {
                        if starsSectionView.superview == nil {
                            self.scrollContentView.addSubview(starsSectionView)
                        }
                        transition.setFrame(view: starsSectionView, frame: starsSectionFrame)
                    }
                    contentHeight += starsSectionSize.height
                    contentHeight += sectionSpacing
                }
            case let .starGift(gift, forceUnique):
                if let upgradeStars = gift.upgradeStars, component.peerId != component.context.account.peerId {
                    let upgradeFooterRawString: String
                    if isChannelGift {
                        upgradeFooterRawString = environment.strings.Gift_SendChannel_Upgrade_Info(peerName).string
                    } else {
                        if forceUnique == true {
                            upgradeFooterRawString = environment.strings.Gift_Send_Upgrade_ForcedInfo(peerName).string
                        } else {
                            upgradeFooterRawString = environment.strings.Gift_Send_Upgrade_Info(peerName).string
                        }
                    }
                    let parsedString = parseMarkdownIntoAttributedString(upgradeFooterRawString, attributes: footerAttributes)
                    
                    let upgradeFooterText = NSMutableAttributedString(attributedString: parsedString)
                    
                    if self.cachedChevronImage == nil || self.cachedChevronImage?.1 !== environment.theme {
                        self.cachedChevronImage = (generateTintedImage(image: UIImage(bundleImageName: "Item List/InlineTextRightArrow"), color: theme.list.itemAccentColor)!, environment.theme)
                    }
                    if let range = upgradeFooterText.string.range(of: ">"), let chevronImage = self.cachedChevronImage?.0 {
                        upgradeFooterText.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: upgradeFooterText.string))
                    }
                    
                    let upgradeAttributedText = NSMutableAttributedString(string: environment.strings.Gift_Send_Upgrade("#\(upgradeStars)").string, font: Font.regular(presentationData.listsFontSize.baseDisplaySize), textColor: theme.list.itemPrimaryTextColor)
                    let range = (upgradeAttributedText.string as NSString).range(of: "#")
                    if range.location != NSNotFound {
                        upgradeAttributedText.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: false)), range: range)
                        upgradeAttributedText.addAttribute(.baselineOffset, value: 1.0, range: range)
                    }
                    
                    let upgradeSectionSize = self.upgradeSection.update(
                        transition: transition,
                        component: AnyComponent(ListSectionComponent(
                            theme: theme,
                            style: .glass,
                            header: nil,
                            footer: AnyComponent(MultilineTextComponent(
                                text: .plain(upgradeFooterText),
                                maximumNumberOfLines: 0,
                                highlightColor: theme.list.itemAccentColor.withAlphaComponent(0.1),
                                highlightInset: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: -8.0),
                                highlightAction: { attributes in
                                    if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                                        return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                                    } else {
                                        return nil
                                    }
                                },
                                tapAction: { [weak self] _, _ in
                                    guard let self else {
                                        return
                                    }
                                    let _ = (self.previewPromise.get()
                                    |> take(1)
                                    |> deliverOnMainQueue).start(next: { [weak self] upgradePreview in
                                        guard let self, let component = self.component, let controller = self.environment?.controller(), let upgradePreview else {
                                            return
                                        }
                                        let previewController = component.context.sharedContext.makeGiftUpgradePreviewScreen(context: component.context, gift: gift, attributes: upgradePreview.attributes, peerName: peerName)
                                        controller.push(previewController)
                                    })
                                }
                            )),
                            items: [
                                AnyComponentWithIdentity(id: 0, component: AnyComponent(ListActionItemComponent(
                                    theme: theme,
                                    style: .glass,
                                    title: AnyComponent(VStack([
                                        AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(
                                            MultilineTextWithEntitiesComponent(
                                                context: component.context,
                                                animationCache: component.context.animationCache,
                                                animationRenderer: component.context.animationRenderer,
                                                placeholderColor: theme.list.mediaPlaceholderColor,
                                                text: .plain(upgradeAttributedText)
                                            )
                                        )),
                                    ], alignment: .left, spacing: 2.0)),
                                    accessory: .toggle(ListActionItemComponent.Toggle(style: .regular, isOn: self.includeUpgrade, isEnabled: forceUnique != true, action: { [weak self] _ in
                                        guard let self, forceUnique != true else {
                                            return
                                        }
                                        self.includeUpgrade = !self.includeUpgrade
                                        self.state?.updated(transition: .spring(duration: 0.4))
                                    })),
                                    action: nil
                                )))
                            ]
                        )),
                        environment: {},
                        containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 10000.0)
                    )
                    let upgradeSectionFrame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: upgradeSectionSize)
                    if let upgradeSectionView = self.upgradeSection.view {
                        if upgradeSectionView.superview == nil {
                            self.scrollContentView.addSubview(upgradeSectionView)
                        }
                        transition.setFrame(view: upgradeSectionView, frame: upgradeSectionFrame)
                    }
                    contentHeight += upgradeSectionSize.height
                    contentHeight += sectionSpacing
                }
                
                let hideSectionFooterString: String
                if isSelfGift {
                    hideSectionFooterString = environment.strings.Gift_SendSelf_HideMyName_Info
                } else if isChannelGift {
                    hideSectionFooterString = environment.strings.Gift_SendChannel_HideMyName_Info
                } else {
                    hideSectionFooterString = environment.strings.Gift_Send_HideMyName_Info(peerName, peerName).string
                }
                let hideSectionSize = self.hideSection.update(
                    transition: transition,
                    component: AnyComponent(ListSectionComponent(
                        theme: theme,
                        style: .legacy,
                        header: nil,
                        footer: AnyComponent(MultilineTextComponent(
                            text: .plain(NSAttributedString(
                                string: hideSectionFooterString,
                                font: Font.regular(max(13.0, footerFontSize)),
                                textColor: secondaryInk
                            )),
                            maximumNumberOfLines: 0
                        )),
                        items: [
                            AnyComponentWithIdentity(id: 0, component: AnyComponent(ListActionItemComponent(
                                theme: theme,
                                style: .legacy,
                                title: AnyComponent(VStack([
                                    AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(MultilineTextComponent(
                                        text: .plain(NSAttributedString(
                                            string: isSelfGift ? environment.strings.Gift_SendSelf_HideMyName : environment.strings.Gift_Send_HideMyName,
                                            font: Font.regular(presentationData.listsFontSize.baseDisplaySize),
                                            textColor: theme.list.itemPrimaryTextColor
                                        )),
                                        maximumNumberOfLines: 0
                                    ))),
                                ], alignment: .left, spacing: 2.0)),
                                contentInsets: UIEdgeInsets(top: 14.0, left: 0.0, bottom: 14.0, right: 0.0),
                                accessory: .toggle(ListActionItemComponent.Toggle(style: .regular, isOn: self.hideName, isEnabled: !self.checkoutFormLocked, action: { [weak self] _ in
                                    guard let self, !self.checkoutFormLocked else {
                                        return
                                    }
                                    self.hideName = !self.hideName
                                    self.state?.updated(transition: .spring(duration: 0.4))
                                })),
                                action: nil
                            )))
                        ]
                    )),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 10000.0)
                )
                let hideSectionFrame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: hideSectionSize)
                if let hideSectionView = self.hideSection.view {
                    if hideSectionView.superview == nil {
                        self.scrollContentView.addSubview(hideSectionView)
                    }
                    transition.setFrame(view: hideSectionView, frame: hideSectionFrame)
                }
                contentHeight += hideSectionSize.height
            }
            contentHeight += sectionSpacing
            
            if case let .starGift(starGift, _) = component.subject, let availability = starGift.availability {
                contentHeight -= 77.0
                contentHeight += 16.0
                
                var remains: Int32 = availability.remains
                if let auctionState = self.giftAuctionState {
                    switch auctionState.auctionState {
                    case let .ongoing(_, _, _, _, _, _, _, giftsLeft, _, _, _, _):
                        remains = giftsLeft
                    case .finished:
                        remains = 0
                    }
                }
                let total: Int32 = availability.total
                let position = CGFloat(remains) / CGFloat(total)
                let sold = total - remains
                let remainingCountSize = self.remainingCount.update(
                    transition: transition,
                    component: AnyComponent(GiftRemainingCountComponent(
                        inactiveColor: theme.list.itemBlocksBackgroundColor,
                        activeColors: [UIColor(rgb: 0x72d6ff), UIColor(rgb: 0x32a0f9)],
                        inactiveTitle: environment.strings.Gift_Send_Remains(remains),
                        inactiveValue: "",
                        inactiveTitleColor: theme.list.itemSecondaryTextColor,
                        activeTitle: "",
                        activeValue: sold > 0 ? environment.strings.Gift_Send_Sold(sold) : "",
                        activeTitleColor: .white,
                        badgeText: "",
                        badgePosition: position,
                        badgeGraphPosition: position,
                        invertProgress: true,
                        leftString: "",
                        groupingSeparator: environment.dateTimeFormat.groupingSeparator
                    )),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 10000.0)
                )
                let remainingCountFrame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: remainingCountSize)
                if let remainingCountView = self.remainingCount.view {
                    if remainingCountView.superview == nil {
                        self.scrollContentView.addSubview(remainingCountView)
                    }
                    transition.setFrame(view: remainingCountView, frame: remainingCountFrame)
                }
                contentHeight += remainingCountSize.height
                contentHeight += 7.0
                                
                if starGift.flags.contains(.isAuction), let giftsPerRound = starGift.auctionGiftsPerRound {
                    let parsedString = parseMarkdownIntoAttributedString(environment.strings.Gift_Setup_AuctionInfo(environment.strings.Gift_Setup_AuctionInfo_Gifts(giftsPerRound), environment.strings.Gift_Setup_AuctionInfo_Bidders(giftsPerRound)).string, attributes: footerAttributes)
                    let auctionFooterText = NSMutableAttributedString(attributedString: parsedString)
                    
                    if self.cachedChevronImage == nil || self.cachedChevronImage?.1 !== environment.theme {
                        self.cachedChevronImage = (generateTintedImage(image: UIImage(bundleImageName: "Item List/InlineTextRightArrow"), color: theme.list.itemAccentColor)!, environment.theme)
                    }
                    if let range = auctionFooterText.string.range(of: ">"), let chevronImage = self.cachedChevronImage?.0 {
                        auctionFooterText.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: auctionFooterText.string))
                    }
                    
                    let auctionFooterSize = self.auctionFooter.update(
                        transition: transition,
                        component: AnyComponent(MultilineTextComponent(
                            text: .plain(auctionFooterText),
                            maximumNumberOfLines: 0,
                            highlightColor: theme.list.itemAccentColor.withAlphaComponent(0.1),
                            highlightInset: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: -8.0),
                            highlightAction: { attributes in
                                if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                                    return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                                } else {
                                    return nil
                                }
                            },
                            tapAction: { [weak self] _, _ in
                                guard let self, let component = self.component,  let controller = self.environment?.controller(), let auctionContext = self.giftAuction else {
                                    return
                                }
                                let infoController = component.context.sharedContext.makeGiftAuctionInfoScreen(context: component.context, auctionContext: auctionContext, completion: nil)
                                controller.push(infoController)
                            }
                        )),
                        environment: {},
                        containerSize: CGSize(width: availableSize.width - sideInset * 2.0 - 16.0 * 2.0, height: 10000.0)
                    )
                    let auctionFooterFrame = CGRect(origin: CGPoint(x: sideInset + 16.0, y: contentHeight), size: auctionFooterSize)
                    if let auctionFooterView = self.auctionFooter.view {
                        if auctionFooterView.superview == nil {
                            self.scrollContentView.addSubview(auctionFooterView)
                        }
                        transition.setFrame(view: auctionFooterView, frame: auctionFooterFrame)
                    }
                    contentHeight += auctionFooterSize.height
                }
                
                contentHeight += sectionSpacing
            }
            
            initialContentHeight = contentHeight
            
            let buttonFill = theme.list.itemCheckColors.fillColor.withAlphaComponent(1.0)
            let buttonInk = theme.list.itemCheckColors.foregroundColor.readableThemeColor(on: buttonFill, minimumRatio: 4.5)
            if self.cachedStarImage == nil || self.cachedStarImage?.1 !== environment.theme {
                if let image = generateTintedImage(image: UIImage(bundleImageName: "Item List/PremiumIcon"), color: buttonInk) {
                    self.cachedStarImage = (image, environment.theme)
                }
            }

            var buttonIsEnabled = self.checkoutPolicy.stage == .idle && !self.inProgress && !self.storePurchaseFinished && !self.storePurchaseUnknown && self.checkoutContextActive
            var buttonString: String
            var summaryText: String?
            switch component.subject {
            case let .premium(product):
                if self.payWithStars, let starsPrice = product.starsPrice {
                    let amountString = presentationStringsFormattedNumber(starsPrice, presentationData.dateTimeFormat.groupingSeparator)
                    buttonString = "\(environment.strings.Gift_Send_Send)  # \(amountString)"
                } else {
                    buttonString = "\(environment.strings.Gift_Send_Send) \(product.price)"
                }
            case let .starGift(starGift, _):
                let finalPrice = self.requiredStars() ?? starGift.price
                let amountString = presentationStringsFormattedNumber(finalPrice, presentationData.dateTimeFormat.groupingSeparator)
                let buttonTitle = isSelfGift ? environment.strings.Gift_Send_Buy : environment.strings.Gift_Send_Send
                buttonString = "\(buttonTitle)  # \(amountString)"
                if let availability = starGift.availability, availability.remains == 0 {
                    buttonIsEnabled = false
                }
            }
            if self.isStarsCheckout(), let price = self.requiredStars() {
                let grouping = presentationData.dateTimeFormat.groupingSeparator
                let priceString = presentationStringsFormattedNumber(price, grouping)
                let displayBalance: BananaGiftCheckoutPolicy.Balance = self.awaitingBalanceRefresh ? .pending : self.balanceSnapshot
                if case let .known(value, nanos) = displayBalance {
                    summaryText = BananaGiftCheckoutCopy.balance(language, balance: presentationStringsFormattedNumber(StarsAmount(value: value, nanos: nanos), grouping), price: priceString)
                } else {
                    summaryText = BananaGiftCheckoutCopy.price(language, price: priceString)
                }
                switch self.checkoutAction() {
                case .unavailable:
                    buttonIsEnabled = false
                case .checkBalance:
                    buttonString = BananaGiftCheckoutCopy.checkBalance(language)
                    if case .pending = displayBalance {
                        summaryText = (summaryText ?? "") + "\n" + BananaGiftCheckoutCopy.pending(language)
                    } else {
                        summaryText = (summaryText ?? "") + "\n" + BananaGiftCheckoutCopy.unavailableBalance(language)
                    }
                    buttonIsEnabled = buttonIsEnabled && !self.awaitingBalanceRefresh && (component.context.starsContext != nil || component.fixtureBalance != nil)
                case let .topUp(missing):
                    buttonString = BananaGiftCheckoutCopy.topUp(language)
                    summaryText = (summaryText ?? "") + "\n" + BananaGiftCheckoutCopy.insufficient(language, missing: presentationStringsFormattedNumber(missing, grouping))
                case .send:
                    break
                }
                switch self.checkoutPolicy.stage {
                case .preparing:
                    summaryText = (summaryText ?? "") + "\n" + BananaGiftCheckoutCopy.preparing(language)
                case .submitted:
                    summaryText = (summaryText ?? "") + "\n" + BananaGiftCheckoutCopy.submitted(language)
                case .waitingForResult:
                    buttonString = BananaGiftCheckoutCopy.previewStatus(.processing, language)
                    summaryText = (summaryText ?? "") + "\n" + BananaGiftCheckoutCopy.longWait(language)
                    buttonIsEnabled = false
                case .verificationRequired:
                    buttonString = BananaGiftCheckoutCopy.verificationTitle(language)
                    summaryText = BananaGiftCheckoutCopy.verification(language)
                    buttonIsEnabled = false
                case .unconfirmed:
                    buttonString = BananaGiftCheckoutCopy.unconfirmedTitle(language)
                    summaryText = BananaGiftCheckoutCopy.unconfirmed(language)
                    buttonIsEnabled = false
                case .sent:
                    buttonString = giftPreviewStatusText
                    summaryText = giftPreviewStatusText
                    buttonIsEnabled = false
                default:
                    break
                }
            } else if self.isStarsCheckout() {
                buttonIsEnabled = false
            } else if self.preparingStorePurchase {
                summaryText = BananaGiftCheckoutCopy.preparing(language)
            } else if self.storePurchaseSubmitted {
                summaryText = BananaGiftCheckoutCopy.submittedStorePurchase(language)
            } else if self.storePurchaseUnknown {
                buttonString = BananaGiftCheckoutCopy.unconfirmedTitle(language)
                summaryText = BananaGiftCheckoutCopy.unconfirmed(language)
            } else if self.storePurchaseFinished {
                buttonString = BananaGiftCheckoutCopy.previewStatus(.purchased, language)
                summaryText = BananaGiftCheckoutCopy.previewStatus(.purchasedNotDelivered, language)
            }
            
            if self.checkoutPolicy.stage == .idle, !self.inProgress, !self.storePurchaseFinished, !self.storePurchaseUnknown, let pending = self.pendingEntry() {
                switch pending.status {
                case .inFlight:
                    buttonString = BananaGiftCheckoutCopy.previewStatus(.processing, language)
                    summaryText = BananaGiftCheckoutCopy.longWait(language)
                    buttonIsEnabled = false
                case .unconfirmed:
                    buttonString = BananaGiftCheckoutCopy.reviewStatus(language)
                    summaryText = BananaGiftCheckoutCopy.reviewWarning(language)
                    buttonIsEnabled = self.checkoutContextActive
                }
            }

            if component.fixtureBalance == nil, self.checkoutPolicy.stage == .idle, !self.inProgress,
               self.pendingEntry() == nil, !GiftSetupPendingRegistry.ledger.hasCapacity {
                buttonString = BananaGiftCheckoutCopy.reviewStatus(language)
                summaryText = BananaGiftCheckoutCopy.pendingLimit(language)
                buttonIsEnabled = false
            }

            var buttonTitleItems: [AnyComponentWithIdentity<Empty>] = []
            if let _ = self.giftAuction {
                var isUpcoming = false
                if let giftAuctionState = self.giftAuctionState {
                    switch giftAuctionState.auctionState {
                    case let .ongoing(_, startTime, endTime, _, _, _, _, _, _, _, _, _):
                        let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                        let endTimeout: Int32
                        if currentTime < startTime {
                            endTimeout = max(0, startTime - currentTime)
                            isUpcoming = true
                        } else {
                            endTimeout = max(0, endTime - currentTime)
                        }
                        
                        let hours = Int(endTimeout / 3600)
                        let minutes = Int((endTimeout % 3600) / 60)
                        let seconds = Int(endTimeout % 60)
                        
                        let rawString: String
                        if isUpcoming {
                            rawString = hours > 0 ? environment.strings.Gift_Auction_StartsInHours : environment.strings.Gift_Auction_StartsInMinutes
                        } else {
                            rawString = hours > 0 ? environment.strings.Gift_Auction_TimeLeftHours : environment.strings.Gift_Auction_TimeLeftMinutes
                        }
                        
                        var buttonAnimatedTitleItems: [AnimatedTextComponent.Item] = []
                        var startIndex = rawString.startIndex
                        while true {
                            if let range = rawString.range(of: "{", range: startIndex ..< rawString.endIndex) {
                                if range.lowerBound != startIndex {
                                    buttonAnimatedTitleItems.append(AnimatedTextComponent.Item(id: "prefix", content: .text(String(rawString[startIndex ..< range.lowerBound]))))
                                }
                                
                                startIndex = range.upperBound
                                if let endRange = rawString.range(of: "}", range: startIndex ..< rawString.endIndex) {
                                    let controlString = rawString[range.upperBound ..< endRange.lowerBound]
                                    if controlString == "h" {
                                        buttonAnimatedTitleItems.append(AnimatedTextComponent.Item(id: "h", content: .number(hours, minDigits: 2)))
                                    } else if controlString == "m" {
                                        buttonAnimatedTitleItems.append(AnimatedTextComponent.Item(id: "m", content: .number(minutes, minDigits: 2)))
                                    } else if controlString == "s" {
                                        buttonAnimatedTitleItems.append(AnimatedTextComponent.Item(id: "s", content: .number(seconds, minDigits: 2)))
                                    }
                                    
                                    startIndex = endRange.upperBound
                                }
                            } else {
                                break
                            }
                        }
                        if startIndex != rawString.endIndex {
                            buttonAnimatedTitleItems.append(AnimatedTextComponent.Item(id: "suffix", content: .text(String(rawString[startIndex ..< rawString.endIndex]))))
                        }
                        
                        buttonTitleItems.append(AnyComponentWithIdentity(id: "timer", component: AnyComponent(AnimatedTextComponent(
                            font: Font.with(size: floor(presentationData.listsFontSize.baseDisplaySize * 12.0 / 17.0), weight: .medium, traits: .monospacedNumbers),
                            color: environment.theme.list.itemCheckColors.foregroundColor.withAlphaComponent(0.7),
                            items: buttonAnimatedTitleItems,
                            noDelay: true
                        ))))
                    case .finished:
                        buttonIsEnabled = false
                    }
                }
                let buttonAttributedString = NSMutableAttributedString(string: isUpcoming ? environment.strings.Gift_Auction_EarlyBid : environment.strings.Gift_Setup_PlaceBid, font: Font.semibold(component.context.sharedContext.currentPresentationData.with { $0 }.listsFontSize.baseDisplaySize), textColor: buttonInk, paragraphAlignment: .center)
                buttonTitleItems.insert(AnyComponentWithIdentity(id: "bid", component: AnyComponent(
                    MultilineTextComponent(text: .plain(buttonAttributedString))
                )), at: 0)
            } else {
                let buttonAttributedString = NSMutableAttributedString(string: buttonString, font: Font.semibold(component.context.sharedContext.currentPresentationData.with { $0 }.listsFontSize.baseDisplaySize), textColor: buttonInk, paragraphAlignment: .center)
                if let range = buttonAttributedString.string.range(of: "#"), let starImage = self.cachedStarImage?.0 {
                    buttonAttributedString.addAttribute(.attachment, value: starImage, range: NSRange(range, in: buttonAttributedString.string))
                    buttonAttributedString.addAttribute(.foregroundColor, value: buttonInk, range: NSRange(range, in: buttonAttributedString.string))
                    buttonAttributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: buttonAttributedString.string))
                    buttonAttributedString.addAttribute(.kern, value: 2.0, range: NSRange(range, in: buttonAttributedString.string))
                }
                
                buttonTitleItems.append(AnyComponentWithIdentity(id: buttonString, component: AnyComponent(
                    MultilineTextComponent(text: .plain(buttonAttributedString))
                )))
            }
            
            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environment.safeInsets.bottom, innerDiameter: 52.0, sideInset: 32.0)
            let buttonWidth = fillingSize - buttonInsets.left - buttonInsets.right
            let buttonSizingText = buttonString.replacingOccurrences(of: "#", with: "★")
            let buttonSizingFont = Font.semibold(presentationData.listsFontSize.baseDisplaySize)
            let buttonMeasuredHeight = (buttonSizingText as NSString).boundingRect(with: CGSize(width: max(0.0, buttonWidth - 32.0), height: CGFloat.greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: buttonSizingFont], context: nil).height
            let buttonHeight: CGFloat = self.giftAuction != nil ? 52.0 : max(52.0, ceil(buttonMeasuredHeight) + 22.0)
            let checkoutTransition: ComponentTransition = UIAccessibility.isReduceMotionEnabled ? .immediate : transition
            let actionButtonSize = self.actionButton.update(
                transition: checkoutTransition,
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .legacy,
                        color: buttonFill,
                        foreground: buttonInk,
                        pressedColor: buttonFill.withMultipliedAlpha(0.9),
                        cornerRadius: buttonHeight * 0.5,
                        isShimmering: false
                    ),
                    content: AnyComponentWithIdentity(
                        id: AnyHashable("title"),
                        component: AnyComponent(VStack(buttonTitleItems, spacing: 1.0))
                    ),
                    accessibilityLabel: self.giftAuction == nil ? buttonSizingText : nil,
                    isEnabled: buttonIsEnabled,
                    displaysProgress: self.inProgress || self.checkoutPolicy.stage == .topUp,
                    action: { [weak self] in
                        self?.proceed()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: fillingSize - buttonInsets.left - buttonInsets.right, height: buttonHeight)
            )
            self.checkoutSummary.text = summaryText
            self.checkoutSummary.font = Font.regular(max(13.0, footerFontSize))
            self.checkoutSummary.textColor = secondaryInk
            self.checkoutSummary.textAlignment = .center
            self.checkoutSummary.numberOfLines = 0
            self.checkoutSummary.isAccessibilityElement = summaryText != nil
            self.checkoutSummary.accessibilityIdentifier = "gift.checkout.summary"
            self.checkoutSummary.isHidden = summaryText == nil
            let summaryHeight: CGFloat = summaryText == nil ? 0.0 : ceil(self.checkoutSummary.sizeThatFits(CGSize(width: max(0.0, fillingSize - 40.0), height: CGFloat.greatestFiniteMagnitude)).height) + 8.0
            var bottomPanelHeight = 13.0 + buttonInsets.bottom + actionButtonSize.height + summaryHeight
            
            let bottomEdgeEffectHeight: CGFloat = bottomPanelHeight
            let bottomEdgeEffectFrame = CGRect(origin: CGPoint(x: rawSideInset, y: availableSize.height - bottomEdgeEffectHeight), size: CGSize(width: fillingSize, height: bottomEdgeEffectHeight))
            checkoutTransition.setFrame(view: self.bottomEdgeEffectView, frame: bottomEdgeEffectFrame)
            self.bottomEdgeEffectView.update(content: pageColor, blur: false, alpha: 1.0, rect: bottomEdgeEffectFrame, edge: .bottom, edgeSize: bottomEdgeEffectFrame.height, transition: checkoutTransition)
            if self.bottomEdgeEffectView.superview == nil {
                self.containerView.addSubview(self.bottomEdgeEffectView)
            }
            
            let actionButtonFrame = CGRect(origin: CGPoint(x: rawSideInset + buttonInsets.left, y: availableSize.height - buttonInsets.bottom - actionButtonSize.height), size: actionButtonSize)
            if self.checkoutSummary.superview == nil { self.containerView.addSubview(self.checkoutSummary) }
            checkoutTransition.setFrame(view: self.checkoutSummary, frame: CGRect(x: rawSideInset + 20.0, y: actionButtonFrame.minY - summaryHeight, width: max(0.0, fillingSize - 40.0), height: max(0.0, summaryHeight - 8.0)))
            if let buttonView = self.actionButton.view {
                buttonView.accessibilityIdentifier = "gift.checkout.action"
                if buttonView.superview == nil {
                    self.containerView.addSubview(buttonView)
                }
                checkoutTransition.setFrame(view: buttonView, frame: actionButtonFrame)
            }
                        
            bottomPanelHeight -= 1.0
                        
            contentHeight += bottomPanelHeight
            initialContentHeight += bottomPanelHeight
            
            clippingY = actionButtonFrame.maxY + 24.0
                        
            var topInset: CGFloat = max(0.0, availableSize.height - containerInset - initialContentHeight)
            if self.inputPanelExternalState.isEditing {
                topInset = 0.0
            }
            
            let scrollContentHeight = max(topInset + contentHeight + containerInset, availableSize.height - containerInset)
            
            self.scrollContentClippingView.layer.cornerRadius = 38.0
            
            // iPhone Duo's cover screen: the container's bottom corners, which reach the screen's, follow each screen
            // corner (8pt on the hinge side, 59pt outside) instead of one radius. Nil where the corners are uniform.
            self.containerBottomCornerRadii = environment.screenCornerRadii.sheetBottomCornerRadii(inset: 0.0).map { CornerRadii(topLeft: 0.0, topRight: 0.0, bottomLeft: $0.left, bottomRight: $0.right) }
            // The scroll content's clip keeps its bottom corners within the container's.
            let _ = self.scrollContentClippingView.layer.applyCornerRadiiIfNeeded(self.containerBottomCornerRadii.map { CornerRadii(topLeft: 38.0, topRight: 38.0, bottomLeft: min(38.0, $0.bottomLeft), bottomRight: min(38.0, $0.bottomRight)) })
            self.itemLayout = ItemLayout(containerSize: availableSize, containerInset: containerInset, containerCornerRadius: environment.deviceMetrics.screenCornerRadius, bottomInset: environment.safeInsets.bottom, topInset: topInset)
            
            self.scrollContentView.isUserInteractionEnabled = !self.checkoutFormLocked
            transition.setFrame(view: self.scrollContentView, frame: CGRect(origin: CGPoint(x: 0.0, y: topInset + containerInset), size: CGSize(width: availableSize.width, height: contentHeight)))
            
            transition.setPosition(layer: self.backgroundLayer, position: CGPoint(x: availableSize.width / 2.0, y: availableSize.height / 2.0))
            transition.setBounds(layer: self.backgroundLayer, bounds: CGRect(origin: CGPoint(), size: CGSize(width: fillingSize, height: availableSize.height)))
            
            let scrollClippingFrame = CGRect(origin: CGPoint(x: 0.0, y: containerInset), size: CGSize(width: availableSize.width, height: clippingY - containerInset))
            transition.setPosition(view: self.scrollContentClippingView, position: scrollClippingFrame.center)
            transition.setBounds(view: self.scrollContentClippingView, bounds: CGRect(origin: CGPoint(x: scrollClippingFrame.minX, y: scrollClippingFrame.minY), size: scrollClippingFrame.size))
            
            self.ignoreScrolling = true
            transition.setFrame(view: self.scrollView, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: availableSize.width, height: availableSize.height)))
            let contentSize = CGSize(width: availableSize.width, height: scrollContentHeight)
            if contentSize != self.scrollView.contentSize {
                self.scrollView.contentSize = contentSize
            }
            if resetScrolling {
                self.scrollView.bounds = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: availableSize)
            }
            self.ignoreScrolling = false
            self.updateScrolling(transition: transition)
            
            transition.setPosition(view: self.containerView, position: CGRect(origin: CGPoint(), size: availableSize).center)
            transition.setBounds(view: self.containerView, bounds: CGRect(origin: CGPoint(), size: availableSize))
            
            if let controller = environment.controller(), !controller.automaticallyControlPresentationContextLayout {
                let bottomInset: CGFloat = contentHeight - 12.0
            
                let layout = ContainerViewLayout(
                    size: availableSize,
                    metrics: environment.metrics,
                    deviceMetrics: environment.deviceMetrics,
                    intrinsicInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: bottomInset, right: 0.0),
                    safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 0.0),
                    reservedCorners: environment.reservedCorners,
                    division: nil,
                    additionalInsets: .zero,
                    statusBarHeight: environment.fullStatusBarHeight,
                    inputHeight: nil,
                    inputHeightIsInteractivellyChanging: false,
                    inVoiceOver: false,
                    presentedInFormSheet: false
                )
                controller.presentationContext.containerLayoutUpdated(layout, transition: transition.containedViewLayoutTransition)
            }
            
            return availableSize
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

public class GiftSetupScreen: ViewControllerComponentContainer, GiftSetupScreenProtocol, DeviceContactPresentationLeaseOwner {
    public var deviceContactPresentationLease: DeviceContactPresentationLease?
    public enum Subject: Equatable {
        case premium(PremiumGiftProduct)
        case starGift(StarGift.Gift, Bool?)
    }
    
    private let context: AccountContext
    
    private var didPlayAppearAnimation: Bool = false
    private var isDismissed: Bool = false
    
    public init(
        context: AccountContext,
        peerId: EnginePeer.Id,
        subject: Subject,
        auctionAcquiredGifts: Signal<[GiftAuctionAcquiredGift], NoError>? = nil,
        completion: (() -> Void)? = nil,
        offlineFixtureBalance: BananaGiftCheckoutPolicy.Balance? = nil
    ) {
        self.context = context
        let fixtureBalance: BananaGiftCheckoutPolicy.Balance?
        #if targetEnvironment(simulator)
        if CommandLine.arguments.contains("--ui-test"), CommandLine.arguments.contains("--ui-test-gift-fixture"),
            context.account.peerId == EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777001)) {
            fixtureBalance = offlineFixtureBalance
        } else {
            fixtureBalance = nil
        }
        #else
        fixtureBalance = nil
        #endif
        
        super.init(context: context, component: GiftSetupScreenComponent(
            context: context,
            peerId: peerId,
            subject: subject,
            auctionAcquiredGifts: auctionAcquiredGifts,
            completion: completion,
            fixtureBalance: fixtureBalance
        ), navigationBarAppearance: .none, theme: .default)
        
        self.statusBar.statusBarStyle = .Ignore
        self.navigationPresentation = .flatModal
        self.blocksBackgroundWhenInOverlay = true
        self.automaticallyControlPresentationContextLayout = false
        self.attemptNavigation = { [weak self] _ in
            guard let self else { return false }
            if let componentView = self.node.hostView.componentView as? GiftSetupScreenComponent.View {
                if componentView.blocksDismissalForSubmittedPayment { return false }
                componentView.cancelPreparatoryCheckout()
            }
            return true
        }
    }
    
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
    }
    
    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        self.view.disablesInteractiveModalDismiss = true
        if let componentView = self.node.hostView.componentView as? GiftSetupScreenComponent.View {
            componentView.giftSetupDidAppear()
        }
        
        if !self.didPlayAppearAnimation {
            self.didPlayAppearAnimation = true
            
            if let componentView = self.node.hostView.componentView as? GiftSetupScreenComponent.View {
                componentView.alpha = 0.0
                Queue.mainQueue().after(0.01, {
                    componentView.alpha = 1.0
                    componentView.animateIn()
                })
            }
        }
    }
        
    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        (self.node.hostView.componentView as? GiftSetupScreenComponent.View)?.giftSetupWillDisappear()
    }

    override public func dismiss(completion: (() -> Void)? = nil) {
        if let componentView = self.node.hostView.componentView as? GiftSetupScreenComponent.View, componentView.blocksDismissalForSubmittedPayment {
            return
        }
        if !self.isDismissed {
            self.isDismissed = true
            
            if let componentView = self.node.hostView.componentView as? GiftSetupScreenComponent.View {
                componentView.cancelPreparatoryCheckout()
                componentView.animateOut(completion: { [weak self] in
                    completion?()
                    self?.dismiss(animated: false)
                })
            } else {
                self.dismiss(animated: false)
            }
        }
    }
}

public final class PremiumGiftProduct: Equatable {
    public let giftOption: CachedPremiumGiftOption
    public let starsGiftOption: CachedPremiumGiftOption?
    public let storeProduct: InAppPurchaseManager.Product?
    public let discount: Int?
    
    public var id: String {
        return self.storeProduct?.id ?? (self.giftOption.storeProductId ?? "")
    }
    
    public var months: Int32 {
        return self.giftOption.months
    }
    
    public var price: String {
        return self.storeProduct?.price ?? formatCurrencyAmount(self.giftOption.amount, currency: self.giftOption.currency)
    }
    
    public var starsPrice: Int64? {
        return self.starsGiftOption?.amount
    }
    
    public init(
        giftOption: CachedPremiumGiftOption,
        starsGiftOption: CachedPremiumGiftOption?,
        storeProduct: InAppPurchaseManager.Product?,
        discount: Int?
    ) {
        self.giftOption = giftOption
        self.starsGiftOption = starsGiftOption
        self.storeProduct = storeProduct
        self.discount = discount
    }
    
    public static func ==(lhs: PremiumGiftProduct, rhs: PremiumGiftProduct) -> Bool {
        if lhs.giftOption != rhs.giftOption {
            return false
        }
        if lhs.starsGiftOption != rhs.starsGiftOption {
            return false
        }
        if lhs.storeProduct != rhs.storeProduct {
            return false
        }
        if lhs.discount != rhs.discount {
            return false
        }
        return true
    }
}

func hasFirstResponder(_ view: UIView) -> Bool {
    if view.isFirstResponder {
        return true
    }
    for subview in view.subviews {
        if hasFirstResponder(subview) {
            return true
        }
    }
    return false
}
