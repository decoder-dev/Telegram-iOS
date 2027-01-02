import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramNotices
import TelegramPresentationData
import AccountContext
import PresentationDataUtils
import BotPaymentsUI
import UndoUI

/// Buys a star gift for the current account without the setup screen: a gift to oneself carries no message, so there
/// is nothing to set up. The name is hidden, as the setup screen defaulted to for a self gift, and an upgrade is
/// included only when the gift can only be sent upgraded (`forceUnique == true`), since the setup screen offered no
/// upgrade toggle for a self gift. An auction gift goes straight to the bid screen; any other asks to confirm the
/// payment, then pays and opens Saved Messages.
public func buyStarGiftForSelf(
    context: AccountContext,
    gift: StarGift.Gift,
    forceUnique: Bool?,
    auctionAcquiredGifts: Signal<[GiftAuctionAcquiredGift], NoError>? = nil,
    controller: ViewController,
    selectionLease: DeviceContactPresentationLease? = nil,
    completion: (() -> Void)? = nil
) {
    guard selectionLease?.isCurrent != false else { return }
    let peerId = context.account.peerId

    if gift.flags.contains(.isAuction) {
        guard let giftAuctionsManager = context.giftAuctionsManager else {
            return
        }
        let _ = (giftAuctionsManager.auctionContext(for: .giftId(gift.id))
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak controller] auctionContext in
            guard selectionLease?.isCurrent != false, let controller, let auctionContext, let navigationController = controller.navigationController as? NavigationController else {
                return
            }
            let bidController = context.sharedContext.makeGiftAuctionBidScreen(
                context: context,
                toPeerId: peerId,
                text: "",
                entities: [],
                hideName: true,
                auctionContext: auctionContext,
                acquiredGifts: auctionAcquiredGifts
            )
            guard selectionLease?.ownPushed(bidController, navigation: navigationController) != false else { return }
            navigationController.pushViewController(bidController, animated: selectionLease == nil, completion: {})
        })
        return
    }

    guard let starsContext = context.starsContext else {
        return
    }

    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings

    let includeUpgrade = forceUnique == true && gift.upgradeStars != nil
    var finalPrice = gift.price
    if includeUpgrade, let upgradeStars = gift.upgradeStars {
        finalPrice += upgradeStars
    }
    let source: BotPaymentInvoiceSource = .starGift(hideName: true, includeUpgrade: includeUpgrade, peerId: peerId, giftId: gift.id, text: "", entities: [])

    let send: () -> Void = { [weak controller] in
        guard selectionLease?.isCurrent != false else { return }
        let signal = BotCheckoutController.InputData.fetch(context: context, source: source)
        |> `catch` { error -> Signal<BotCheckoutController.InputData, SendBotPaymentFormError> in
            switch error {
            case .disallowedStarGifts:
                return .fail(.disallowedStarGift)
            case .starGiftsUserLimit:
                return .fail(.starGiftUserLimit)
            default:
                return .fail(.generic)
            }
        }
        |> deliverOnMainQueue
        |> mapToSignal { inputData -> Signal<SendBotPaymentResult, SendBotPaymentFormError> in
            guard selectionLease?.isCurrent != false else { return .complete() }
            return context.engine.payments.sendStarsPaymentForm(formId: inputData.form.id, source: source, admission: selectionLease.map { lease in { lease.isCurrent } })
        }
        |> deliverOnMainQueue

        let _ = signal.startStandalone(next: { [weak controller] _ in
            Queue.mainQueue().after(2.5) {
                starsContext.load(force: true)
            }
            guard selectionLease?.isCurrent != false else { return }
            completion?()

            guard let navigationController = controller?.navigationController as? NavigationController else {
                return
            }
            var controllers = navigationController.viewControllers
            controllers = controllers.filter { !($0 is GiftSetupScreen) && !($0 is GiftOptionsScreenProtocol) && !($0 is PeerInfoScreen) && !($0 is ContactSelectionController) }
            var foundController = false
            for controller in controllers.reversed() {
                if let chatController = controller as? ChatController, case .peer(id: peerId) = chatController.chatLocation {
                    chatController.hintPlayNextOutgoingGift()
                    foundController = true
                    break
                }
            }
            if !foundController {
                let chatController = context.sharedContext.makeChatController(context: context, chatLocation: .peer(id: peerId), subject: nil, botStart: nil, mode: .standard(.default), params: nil)
                guard selectionLease?.ownPushed(chatController, navigation: navigationController) != false else { return }
                chatController.hintPlayNextOutgoingGift()
                controllers.append(chatController)
            }
            guard selectionLease?.isCurrent != false else { return }
            navigationController.setViewControllers(controllers, animated: selectionLease == nil)

            if let perUserLimit = gift.perUserLimit {
                Queue.mainQueue().after(0.5) {
                    guard selectionLease?.isCurrent != false else { return }
                    let remains = max(0, perUserLimit.remains - 1)
                    let text: String
                    if remains == 0 {
                        text = strings.Gift_Send_Limited_Success_Text_None
                    } else {
                        text = strings.Gift_Send_Limited_Success_Text(remains)
                    }
                    let tooltipController = UndoOverlayController(
                        presentationData: presentationData,
                        content: .sticker(
                            context: context,
                            file: gift.file,
                            loop: true,
                            title: strings.Gift_Send_Limited_Success_Title,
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
        }, error: { [weak controller] error in
            guard selectionLease?.isCurrent != false, let controller else {
                return
            }
            let errorText: String
            switch error {
            case .starGiftUserLimit:
                if let perUserLimit = gift.perUserLimit {
                    let undoController = UndoOverlayController(
                        presentationData: presentationData,
                        content: .sticker(context: context, file: gift.file, loop: true, title: nil, text: strings.Gift_Options_Gift_BuyLimitReached(perUserLimit.total), undoText: nil, customAction: nil),
                        elevatedLayout: true,
                        action: { _ in return false }
                    )
                    guard selectionLease?.ownPresented(undoController) != false else { return }
                    controller.present(undoController, in: .current)
                }
                return
            case .starGiftOutOfStock:
                errorText = strings.Gift_Send_ErrorOutOfStock
            default:
                errorText = strings.Gift_Send_ErrorUnknown
            }
            let alertController = textAlertController(context: context, title: nil, text: errorText, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})], parseMarkdown: true)
            guard selectionLease?.ownPresented(alertController) != false else { return }
            controller.present(alertController, in: .window(.root))
        })
    }

    let confirmed: () -> Void = { [weak controller] in
        guard selectionLease?.isCurrent != false else { return }
        if let balance = starsContext.currentState?.balance, !(balance < StarsAmount(value: finalPrice, nanos: 0)) {
            send()
            return
        }
        let _ = (context.engine.payments.starsTopUpOptions()
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak controller] options in
            guard selectionLease?.isCurrent != false, let controller else {
                return
            }
            let purchaseController = context.sharedContext.makeStarsPurchaseScreen(
                context: context,
                starsContext: starsContext,
                options: options,
                purpose: .starGift(peerId: peerId, requiredStars: finalPrice),
                targetPeerId: nil,
                customTheme: nil,
                completion: { stars in
                    starsContext.add(balance: StarsAmount(value: stars, nanos: 0))
                    guard selectionLease?.isCurrent != false else { return }
                    let _ = (starsContext.onUpdate
                    |> take(1)
                    |> deliverOnMainQueue).startStandalone(next: {
                        send()
                    })
                }
            )
            if let selectionLease {
                guard let navigation = controller.navigationController as? NavigationController, selectionLease.ownPushed(purchaseController, navigation: navigation) else { return }
                navigation.pushViewController(purchaseController, animated: false, completion: {})
            } else { controller.push(purchaseController) }
        })
    }

    let giftTitle = gift.title ?? strings.Notification_StarGift_TitleShort
    let alertController = textAlertController(
        context: context,
        title: strings.Gift_Buy_Confirm_Title,
        text: strings.Gift_Buy_Confirm_Text(giftTitle, strings.Gift_Buy_Confirm_Text_Stars(Int32(clamping: finalPrice))).string,
        actions: [
            TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: strings.Gift_Buy_Confirm_BuyFor(Int32(clamping: finalPrice)), action: {
                confirmed()
            })
        ],
        parseMarkdown: true
    )
    guard selectionLease?.ownPresented(alertController) != false else { return }
    controller.present(alertController, in: .window(.root))
}
