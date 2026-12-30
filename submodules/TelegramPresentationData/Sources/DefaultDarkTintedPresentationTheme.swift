import Foundation
import UIKit
import Display
import TelegramCore
import TelegramUIPreferences

private let defaultDarkTintedAccentColor = UIColor(rgb: 0x2ea6ff)
public let defaultDarkTintedPresentationTheme = makeDefaultDarkTintedPresentationTheme(preview: false)

private extension PresentationThemeBaseColor {
    var colorWallpaper: (BuiltinWallpaperData, Int32, [UInt32])? {
        switch self {
        case .blue:
            return (.variant7, 40, [0x1e3557, 0x182036, 0x1c4352, 0x16263a])
        case .cyan:
            return (.variant3, 40, [0x1e3557, 0x151a36, 0x1c4352, 0x2a4541])
        case .green:
            return (.variant3, 40, [0x2d4836, 0x172b19, 0x364331, 0x103231])
        case .pink:
            return (.variant9, 40, [0x2c0b22, 0x290020, 0x160a22, 0x3b1834])
        case .orange:
            return (.variant10, 40, [0x2c211b, 0x442917, 0x22191f, 0x3b2714])
        case .purple:
            return (.variant11, 40, [0x3a1c3a, 0x24193c, 0x392e3e, 0x1a1632])
        case .red:
            return (.variant4, 40, [0x2c211b, 0x44332a, 0x22191f, 0x3b2d36])
        case .yellow:
            return (.variant2, 40, [0x2c2512, 0x45360b, 0x221d08, 0x3b2f13])
        case .gray:
            return (.variant6, 40, [0x1c2731, 0x1a1c25, 0x27303b, 0x1b1b21])
        case .black:
            return nil
        case .white:
            return nil
        case .custom, .preset, .theme:
            return nil
        }
    }
}

// Compare black and white in linear sRGB, including mid-tone custom fills.
private func tintedForeground(on fill: UIColor) -> UIColor {
    func linear(_ value: CGFloat) -> CGFloat {
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    let rgb = fill.components
    let luminance = 0.2126 * linear(rgb.r) + 0.7152 * linear(rgb.g) + 0.0722 * linear(rgb.b)
    return (luminance + 0.05) / 0.05 >= 1.05 / (luminance + 0.05) ? .black : .white
}

public func customizeDefaultDarkTintedPresentationTheme(theme: PresentationTheme, editing: Bool, title: String?, accentColor: UIColor?, backgroundColors: [UInt32], bubbleColors: [UInt32], animateBubbleColors: Bool?, wallpaper forcedWallpaper: TelegramWallpaper? = nil, baseColor: PresentationThemeBaseColor? = nil) -> PresentationTheme {
    if (theme.referenceTheme != .nightAccent) {
        return theme
    }
    
    var accentColor = accentColor
    if accentColor == PresentationThemeBaseColor.blue.color {
        accentColor = defaultDarkTintedAccentColor
    }
    
    var intro = theme.intro
    var passcode = theme.passcode
    var rootController = theme.rootController
    var list = theme.list
    var chatList = theme.chatList
    var chat = theme.chat
    var actionSheet = theme.actionSheet
    var contextMenu = theme.contextMenu
    var inAppNotification = theme.inAppNotification
    var chart = theme.chart
    
    var mainBackgroundColor: UIColor?
    var mainSelectionColor: UIColor?
    var additionalBackgroundColor: UIColor?
    var mainSeparatorColor: UIColor?
    var mainForegroundColor: UIColor?
    var mainSecondaryColor: UIColor?
    var mainSecondaryTextColor: UIColor?
    var mainFreeTextColor: UIColor?
    var secondaryBadgeTextColor: UIColor
    var mainInputColor: UIColor?
    var inputBackgroundColor: UIColor?
    var buttonStrokeColor: UIColor?
    
    var suggestedWallpaper: TelegramWallpaper?
    
    var bubbleColors = bubbleColors
    if bubbleColors.isEmpty, editing {
        if let accentColor = accentColor {
            if let baseColor = baseColor, let (variant, intensity, colors) = baseColor.colorWallpaper, !colors.isEmpty {
                suggestedWallpaper = defaultBuiltinWallpaper(data: variant, colors: colors, intensity: intensity)
            } else {
                let color = accentColor.withMultiplied(hue: 1.024, saturation: 0.573, brightness: 0.18)
                suggestedWallpaper = .color(color.argb)
            }
        }
        
        let accentColor = accentColor ?? defaultDarkTintedAccentColor
        let bottomColor = accentColor.withMultiplied(hue: 1.019, saturation: 0.731, brightness: 0.59)
        let topColor = bottomColor.withMultiplied(hue: 0.966, saturation: 0.61, brightness: 0.98)
        bubbleColors = [topColor.rgb, bottomColor.rgb]
    }
    
    if let initialAccentColor = accentColor {
        let hsb = initialAccentColor.hsb
        accentColor = UIColor(hue: hsb.0, saturation: hsb.1, brightness: max(hsb.2, 0.18), alpha: 1.0)
        
        secondaryBadgeTextColor = tintedForeground(on: accentColor ?? initialAccentColor)

        mainBackgroundColor = accentColor?.withMultiplied(hue: 1.024, saturation: 0.585, brightness: 0.25)
        mainSelectionColor = accentColor?.withMultiplied(hue: 1.03, saturation: 0.585, brightness: 0.12)
        additionalBackgroundColor = accentColor?.withMultiplied(hue: 1.024, saturation: 0.573, brightness: 0.18)
        mainSeparatorColor = accentColor?.withMultiplied(hue: 1.033, saturation: 0.426, brightness: 0.34)
        mainForegroundColor = accentColor?.withMultiplied(hue: 0.99, saturation: 0.256, brightness: 0.62)
        mainSecondaryColor = accentColor?.withMultiplied(hue: 1.019, saturation: 0.109, brightness: 0.59)
        mainSecondaryTextColor = accentColor?.withMultiplied(hue: 0.956, saturation: 0.17, brightness: 1.0)
        mainFreeTextColor = accentColor?.withMultiplied(hue: 1.019, saturation: 0.097, brightness: 0.56)
        mainInputColor = accentColor?.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.19)
        inputBackgroundColor = accentColor?.withMultiplied(hue: 1.02, saturation: 0.609, brightness: 0.15)
        buttonStrokeColor = accentColor?.withMultiplied(hue: 1.014, saturation: 0.56, brightness: 0.64).withAlphaComponent(0.15)

        // Keep the user's accent and background fills unchanged. Adjust only semantic ink.
        // A neutral upper bound covers both custom and inherited modal surfaces.
        let listSurface = UIColor(white: max(mainBackgroundColor?.brightness ?? 0, list.itemModalBlocksBackgroundColor.brightness), alpha: 1.0)
        let barSurface = (mainBackgroundColor ?? list.itemBlocksBackgroundColor).mixedWith(.white, alpha: 0.1)
        let searchSurface = barSurface.mixedWith(.white, alpha: 0.1)
        let readableListAccent = accentColor?.readableThemeColor(on: listSurface, minimumRatio: 4.5)
        let readableListSecondary = mainSecondaryTextColor?.withAlphaComponent(0.72).readableThemeColor(on: listSurface, minimumRatio: 4.5)
        let readableListControl = mainSecondaryTextColor?.withAlphaComponent(0.5).readableThemeColor(on: listSurface, minimumRatio: 3.0)
        let readableBarAccent = accentColor?.readableThemeColor(on: barSurface, minimumRatio: 4.5)
        let readableBarSecondary = mainSecondaryColor?.readableThemeColor(on: barSurface, minimumRatio: 4.5)
        let readableSearchSecondary = mainSecondaryColor?.readableThemeColor(on: searchSurface, minimumRatio: 4.5)
        let readableSheetAccent = accentColor?.readableThemeColor(on: (mainBackgroundColor ?? list.itemBlocksBackgroundColor).mixedWith(.white, alpha: 0.2), minimumRatio: 4.5)
        mainFreeTextColor = mainFreeTextColor?.readableThemeColor(on: listSurface, minimumRatio: 4.5)
        
        intro = intro.withUpdated(
            accentTextColor: accentColor,
            disabledTextColor: accentColor?.withMultiplied(hue: 1.033, saturation: 0.219, brightness: 0.44),
            startButtonColor: accentColor,
            dotColor: mainSecondaryColor
        )
        passcode = passcode.withUpdated(backgroundColors: passcode.backgroundColors.withUpdated(topColor: accentColor?.withMultiplied(hue: 1.049, saturation: 0.573, brightness: 0.47), bottomColor: additionalBackgroundColor), buttonColor: mainBackgroundColor)
        rootController = rootController.withUpdated(
            tabBar: rootController.tabBar.withUpdated(
                backgroundColor: mainBackgroundColor?.withAlphaComponent(0.9),
                separatorColor: mainSeparatorColor,
                iconColor: UIColor(rgb: 0xffffff),
                selectedIconColor: readableBarAccent,
                textColor: UIColor(rgb: 0xffffff),
                selectedTextColor: readableBarAccent
            ),
            navigationBar: rootController.navigationBar.withUpdated(
                buttonColor: readableBarAccent,
                disabledButtonColor: accentColor?.withMultiplied(hue: 1.033, saturation: 0.219, brightness: 0.44),
                secondaryTextColor: readableBarSecondary,
                controlColor: readableBarSecondary,
                accentTextColor: readableBarAccent,
                blurredBackgroundColor: mainBackgroundColor?.withAlphaComponent(0.9),
                opaqueBackgroundColor: mainBackgroundColor,
                separatorColor: mainSeparatorColor,
                segmentedBackgroundColor: mainInputColor,
                segmentedForegroundColor: mainSecondaryTextColor?.withAlphaComponent(0.4),
                segmentedDividerColor: mainSecondaryTextColor?.withAlphaComponent(0.5)
            ),
            navigationSearchBar: rootController.navigationSearchBar.withUpdated(
                backgroundColor: mainBackgroundColor,
                accentColor: readableBarAccent,
                inputFillColor: UIColor(white: 1.0, alpha: 0.1),
                inputPlaceholderTextColor: readableSearchSecondary,
                inputIconColor: readableSearchSecondary,
                inputClearButtonColor: readableSearchSecondary,
                separatorColor: additionalBackgroundColor
            )
        )
        list = list.withUpdated(
            blocksBackgroundColor: additionalBackgroundColor,
            plainBackgroundColor: additionalBackgroundColor,
            itemSecondaryTextColor: readableListSecondary,
            itemDisabledTextColor: mainSecondaryTextColor?.withAlphaComponent(0.5),
            itemAccentColor: readableListAccent,
            itemPlaceholderTextColor: readableListSecondary,
            itemBlocksBackgroundColor: mainBackgroundColor,
            itemHighlightedBackgroundColor: mainSelectionColor,
            itemBlocksSeparatorColor: mainSeparatorColor,
            itemPlainSeparatorColor: mainSeparatorColor,
            disclosureArrowColor: readableListControl,
            sectionHeaderTextColor: mainFreeTextColor,
            freeTextColor: mainFreeTextColor,
            freeMonoIconColor: mainFreeTextColor,
            itemSwitchColors: list.itemSwitchColors.withUpdated(
                frameColor: readableListControl,
                contentColor: accentColor
            ),
            itemDisclosureActions: list.itemDisclosureActions.withUpdated(
                neutral1: list.itemDisclosureActions.neutral1.withUpdated(fillColor: accentColor, foregroundColor: secondaryBadgeTextColor),
                accent: list.itemDisclosureActions.accent.withUpdated(fillColor: accentColor, foregroundColor: secondaryBadgeTextColor),
                inactive: list.itemDisclosureActions.inactive.withUpdated(fillColor: accentColor?.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.3))
            ),
            itemCheckColors: list.itemCheckColors.withUpdated(
                fillColor: accentColor,
                strokeColor: readableListControl,
                foregroundColor: secondaryBadgeTextColor
            ),
            controlSecondaryColor: readableListControl,
            freeInputField: list.freeInputField.withUpdated(
                backgroundColor: accentColor?.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.12),
                strokeColor: accentColor?.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.12),
                placeholderColor: readableListSecondary,
                controlColor: readableListControl
            ),
            freePlainInputField: list.freePlainInputField.withUpdated(
                backgroundColor: accentColor?.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.12),
                strokeColor: accentColor?.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.12),
                placeholderColor: readableListSecondary,
                controlColor: readableListControl
            ),
            mediaPlaceholderColor: UIColor(rgb: 0xffffff).mixedWith(mainBackgroundColor ?? list.itemBlocksBackgroundColor, alpha: 0.9),
            pageIndicatorInactiveColor: mainSecondaryTextColor?.withAlphaComponent(0.4),
            inputClearButtonColor: readableListControl,
            itemBarChart: list.itemBarChart.withUpdated(
                color1: accentColor,
                color2: mainSecondaryTextColor?.withAlphaComponent(0.5),
                color3: accentColor?.withMultiplied(hue: 1.038, saturation: 0.329, brightness: 0.33)
            )
        )
        chatList = chatList.withUpdated(
            backgroundColor: additionalBackgroundColor,
            itemSeparatorColor: mainSeparatorColor,
            itemBackgroundColor: additionalBackgroundColor,
            pinnedItemBackgroundColor: mainBackgroundColor,
            itemHighlightedBackgroundColor: mainSelectionColor,
            itemSelectedBackgroundColor: mainSelectionColor,
            dateTextColor: readableListSecondary,
            messageTextColor: readableListSecondary,
            checkmarkColor: readableListAccent,
            pendingIndicatorColor: mainSecondaryTextColor?.withAlphaComponent(0.4),
            muteIconColor: mainSecondaryTextColor?.withAlphaComponent(0.4),
            unreadBadgeActiveBackgroundColor: accentColor,
            unreadBadgeActiveTextColor: secondaryBadgeTextColor,
            unreadBadgeInactiveBackgroundColor: mainSecondaryTextColor?.withAlphaComponent(0.4),
            unreadBadgeInactiveTextColor: additionalBackgroundColor,
            reactionBadgeActiveBackgroundColor: UIColor(rgb: 0xFF2D55),
            pinnedBadgeColor: mainSecondaryTextColor?.withAlphaComponent(0.5),
            pinnedSearchBarColor: mainInputColor,
            regularSearchBarColor: accentColor?.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.12),
            sectionHeaderFillColor: mainBackgroundColor,
            sectionHeaderTextColor: readableListSecondary,
            verifiedIconFillColor: accentColor,
            unpinnedArchiveAvatarColor: chatList.unpinnedArchiveAvatarColor.withUpdated(
                backgroundColors: chatList.unpinnedArchiveAvatarColor.backgroundColors.withUpdated(
                    topColor: accentColor?.withMultiplied(hue: 0.985, saturation: 0.268, brightness: 0.47),
                    bottomColor: accentColor?.withMultiplied(hue: 0.98, saturation: 0.268, brightness: 0.39)
                ),
                foregroundColor: additionalBackgroundColor
            ),
            storySeenColors: mainForegroundColor.flatMap { mainForegroundColor in PresentationThemeGradientColors(topColor: mainForegroundColor, bottomColor: mainForegroundColor) }
        )
        actionSheet = actionSheet.withUpdated(
            opaqueItemBackgroundColor: mainBackgroundColor,
            itemBackgroundColor: mainBackgroundColor?.withAlphaComponent(0.8),
            opaqueItemHighlightedBackgroundColor: mainSelectionColor,
            itemHighlightedBackgroundColor: mainSelectionColor?.withAlphaComponent(0.2),
            opaqueItemSeparatorColor: additionalBackgroundColor,
            standardActionTextColor: readableSheetAccent,
            controlAccentColor: accentColor,
            inputBackgroundColor: mainInputColor,
            inputHollowBackgroundColor: mainInputColor,
            inputBorderColor: mainInputColor,
            inputPlaceholderColor: readableListSecondary,
            inputClearButtonColor: readableListControl,
            checkContentColor: secondaryBadgeTextColor
        )
        contextMenu = contextMenu.withUpdated(backgroundColor: mainBackgroundColor?.withAlphaComponent(0.78))
        inAppNotification = inAppNotification.withUpdated(
            fillColor: mainBackgroundColor,
            expandedNotification: inAppNotification.expandedNotification.withUpdated(navigationBar: inAppNotification.expandedNotification.navigationBar.withUpdated(
                backgroundColor: mainBackgroundColor,
                controlColor: readableBarAccent,
                separatorColor: mainSeparatorColor)
            )
        )
    }
    
    var defaultWallpaper: TelegramWallpaper?
    if let forcedWallpaper = forcedWallpaper {
        defaultWallpaper = forcedWallpaper
    } else if !backgroundColors.isEmpty {
        if backgroundColors.count >= 2 {
            defaultWallpaper = .gradient(TelegramWallpaper.Gradient(id: nil, colors: backgroundColors, settings: WallpaperSettings()))
        } else {
            defaultWallpaper = .color(backgroundColors[0])
        }
    } else if let forcedWallpaper = suggestedWallpaper {
        defaultWallpaper = forcedWallpaper
    }
    
    var outgoingBubbleFillColors: [UIColor]?
    var outgoingPrimaryTextColor: UIColor?
    var outgoingSecondaryTextColor: UIColor?
    var outgoingLinkTextColor: UIColor?
    var outgoingScamColor: UIColor?
    var outgoingCheckColor: UIColor?
    var highlightedIncomingBubbleColor: UIColor?
    var highlightedOutgoingBubbleColor: UIColor?
    
    if !bubbleColors.isEmpty {
        outgoingBubbleFillColors = [UIColor(rgb: bubbleColors.last ?? bubbleColors[0])]
     
        // Only the last stop is rendered here. Choose text against that actual fill.
        let foreground = tintedForeground(on: UIColor(rgb: bubbleColors.last ?? bubbleColors[0]))
        outgoingPrimaryTextColor = foreground
        outgoingSecondaryTextColor = foreground
        outgoingLinkTextColor = foreground
        outgoingScamColor = foreground
        outgoingCheckColor = foreground

        highlightedIncomingBubbleColor = accentColor?.withMultiplied(hue: 1.03, saturation: 0.463, brightness: 0.29)
        highlightedOutgoingBubbleColor = outgoingBubbleFillColors?.first?.withMultiplied(hue: 1.019, saturation: 0.609, brightness: 0.63)
    }

    let incomingFillColor = UIColor(rgb: 0x2C2C2E)
    
    chat = chat.withUpdated(
        defaultWallpaper: defaultWallpaper,
        animateMessageColors: animateBubbleColors,
        message: chat.message.withUpdated(
            incoming: chat.message.incoming.withUpdated(
                bubble: chat.message.incoming.bubble.withUpdated(
                    withWallpaper: chat.message.outgoing.bubble.withWallpaper.withUpdated(
                        fill: [incomingFillColor],
                        highlightedFill: highlightedIncomingBubbleColor,
                        stroke: mainBackgroundColor,
                        reactionInactiveBackground: UIColor(rgb: 0xffffff, alpha: 0.07),
                        reactionInactiveForeground: UIColor(rgb: 0xffffff),
                        reactionActiveBackground: accentColor,
                        reactionActiveForeground: UIColor(rgb: 0xffffff),
                        reactionInactiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1),
                        reactionActiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1)
                    ),
                    withoutWallpaper: chat.message.outgoing.bubble.withoutWallpaper.withUpdated(
                        fill: [incomingFillColor],
                        highlightedFill: highlightedIncomingBubbleColor,
                        stroke: mainBackgroundColor,
                        reactionInactiveBackground: UIColor(rgb: 0xffffff, alpha: 0.07),
                        reactionInactiveForeground: UIColor(rgb: 0xffffff),
                        reactionActiveBackground: accentColor,
                        reactionActiveForeground: UIColor(rgb: 0xffffff),
                        reactionInactiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1),
                        reactionActiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1)
                    )
                ),
                secondaryTextColor: mainSecondaryTextColor?.withAlphaComponent(0.72),
                linkTextColor: accentColor,
                linkHighlightColor: accentColor?.withAlphaComponent(0.5),
                accentTextColor: accentColor,
                accentControlColor: accentColor,
                mediaActiveControlColor: accentColor,
                mediaInactiveControlColor: accentColor?.withAlphaComponent(0.5),
                mediaControlInnerBackgroundColor: mainBackgroundColor,
                pendingActivityColor: mainSecondaryTextColor?.withAlphaComponent(0.72),
                fileTitleColor: accentColor,
                fileDescriptionColor: mainSecondaryTextColor?.withAlphaComponent(0.72),
                fileDurationColor: mainSecondaryTextColor?.withAlphaComponent(0.72),
                mediaPlaceholderColor: accentColor?.withMultiplied(hue: 1.019, saturation: 0.585, brightness: 0.23),
                polls: chat.message.incoming.polls.withUpdated(
                    radioButton: accentColor?.withMultiplied(hue: 0.995, saturation: 0.317, brightness: 0.51),
                    radioProgress: accentColor,
                    highlight: accentColor?.withAlphaComponent(0.12),
                    separator: mainSeparatorColor,
                    bar: accentColor
                ),
                actionButtonsFillColor: chat.message.incoming.actionButtonsFillColor.withUpdated(
                    withWallpaper: additionalBackgroundColor?.withAlphaComponent(0.5),
                    withoutWallpaper: additionalBackgroundColor?.withAlphaComponent(0.5)
                ),
                actionButtonsStrokeColor: buttonStrokeColor.flatMap { PresentationThemeVariableColor(color: $0) },
                textSelectionColor: accentColor?.withAlphaComponent(0.2),
                textSelectionKnobColor: accentColor
            ),
            outgoing: chat.message.outgoing.withUpdated(
                // Reaction pills follow the outgoing text colour, black on a light bubble (the base theme's are white).
                bubble: chat.message.outgoing.bubble.withUpdated(
                    withWallpaper: chat.message.outgoing.bubble.withWallpaper.withUpdated(
                        fill: outgoingBubbleFillColors,
                        highlightedFill: highlightedOutgoingBubbleColor,
                        stroke: .clear,
                        reactionInactiveBackground: outgoingPrimaryTextColor?.withAlphaComponent(0.1),
                        reactionInactiveForeground: outgoingPrimaryTextColor,
                        reactionActiveBackground: outgoingPrimaryTextColor,
                        reactionActiveForeground: outgoingPrimaryTextColor.map { _ in UIColor.clear }
                    ),
                    withoutWallpaper: chat.message.outgoing.bubble.withoutWallpaper.withUpdated(
                        fill: outgoingBubbleFillColors,
                        highlightedFill: highlightedOutgoingBubbleColor,
                        stroke: .clear,
                        reactionInactiveBackground: outgoingPrimaryTextColor?.withAlphaComponent(0.1),
                        reactionInactiveForeground: outgoingPrimaryTextColor,
                        reactionActiveBackground: outgoingPrimaryTextColor,
                        reactionActiveForeground: outgoingPrimaryTextColor.map { _ in UIColor.clear }
                    )
                ),
                primaryTextColor: outgoingPrimaryTextColor,
                secondaryTextColor: outgoingSecondaryTextColor,
                linkTextColor: outgoingLinkTextColor,
                scamColor: outgoingScamColor,
                accentTextColor: outgoingPrimaryTextColor,
                accentControlColor: outgoingPrimaryTextColor,
                mediaActiveControlColor: outgoingPrimaryTextColor,
                mediaInactiveControlColor: outgoingSecondaryTextColor,
                mediaControlInnerBackgroundColor: outgoingBubbleFillColors?.first,
                pendingActivityColor: outgoingSecondaryTextColor,
                fileTitleColor: outgoingPrimaryTextColor,
                fileDescriptionColor: outgoingSecondaryTextColor,
                fileDurationColor: outgoingSecondaryTextColor,
                mediaPlaceholderColor: accentColor?.withMultiplied(hue: 1.019, saturation: 0.804, brightness: 0.51),
                polls: chat.message.outgoing.polls.withUpdated(radioButton: outgoingPrimaryTextColor, radioProgress: outgoingPrimaryTextColor, highlight: outgoingPrimaryTextColor?.withAlphaComponent(0.12), separator: mainSeparatorColor, bar: outgoingPrimaryTextColor),
                actionButtonsFillColor: chat.message.outgoing.actionButtonsFillColor.withUpdated(withWallpaper: additionalBackgroundColor?.withAlphaComponent(0.5), withoutWallpaper: additionalBackgroundColor?.withAlphaComponent(0.5)),
                actionButtonsStrokeColor: buttonStrokeColor.flatMap { PresentationThemeVariableColor(color: $0) }
            ),
            freeform: chat.message.freeform.withUpdated(
                withWallpaper: chat.message.freeform.withWallpaper.withUpdated(
                    fill: mainBackgroundColor.flatMap({ [$0] }),
                    highlightedFill: highlightedIncomingBubbleColor,
                    stroke: mainBackgroundColor
                ), withoutWallpaper: chat.message.freeform.withoutWallpaper.withUpdated(
                    fill: mainBackgroundColor.flatMap({ [$0] }),
                    highlightedFill: highlightedIncomingBubbleColor,
                    stroke: mainBackgroundColor
                )
            ),
            infoLinkTextColor: accentColor,
            outgoingCheckColor: outgoingCheckColor,
            shareButtonFillColor: additionalBackgroundColor.flatMap { PresentationThemeVariableColor(color: $0.withAlphaComponent(0.5)) },
            shareButtonStrokeColor: buttonStrokeColor.flatMap { PresentationThemeVariableColor(color: $0) },
            selectionControlColors: chat.message.selectionControlColors.withUpdated(fillColor: accentColor)
        ),
        
        serviceMessage: chat.serviceMessage.withUpdated(
            components: chat.serviceMessage.components.withUpdated(
                withDefaultWallpaper: chat.serviceMessage.components.withDefaultWallpaper.withUpdated(
                    fill: additionalBackgroundColor,
                    dateFillStatic: additionalBackgroundColor?.withAlphaComponent(0.6),
                    dateFillFloating: additionalBackgroundColor?.withAlphaComponent(0.2)
                ),
                withCustomWallpaper: chat.serviceMessage.components.withCustomWallpaper.withUpdated(
                    fill: additionalBackgroundColor,
                    dateFillStatic: additionalBackgroundColor?.withAlphaComponent(0.6),
                    dateFillFloating: additionalBackgroundColor?.withAlphaComponent(0.2)
                )
            ),
            unreadBarFillColor: mainBackgroundColor,
            unreadBarStrokeColor: mainBackgroundColor
        ),
        inputPanel: chat.inputPanel.withUpdated(
            panelBackgroundColor: mainBackgroundColor?.withAlphaComponent(0.9),
            panelSeparatorColor: mainSeparatorColor,
            panelControlAccentColor: accentColor,
            panelControlColor: UIColor(rgb: 0xffffff),
            inputBackgroundColor: inputBackgroundColor,
            inputStrokeColor: accentColor?.withMultiplied(hue: 1.038, saturation: 0.463, brightness: 0.26),
            inputPlaceholderColor: mainSecondaryTextColor?.withAlphaComponent(0.72),
            inputControlColor: mainSecondaryTextColor?.withAlphaComponent(0.4),
            actionControlFillColor: accentColor,
            mediaRecordingDotColor: accentColor,
            mediaRecordingControl: chat.inputPanel.mediaRecordingControl.withUpdated(
                buttonColor: accentColor,
                micLevelColor: accentColor?.withAlphaComponent(0.2)
            )
        ),
        inputMediaPanel: chat.inputMediaPanel.withUpdated(
            panelSeparatorColor: mainBackgroundColor,
            panelIconColor: mainSecondaryTextColor?.withAlphaComponent(0.5),
            panelHighlightedIconBackgroundColor: mainSecondaryTextColor?.withAlphaComponent(0.5).withMultipliedAlpha(0.25),
            panelHighlightedIconColor: mainSecondaryTextColor?.withAlphaComponent(0.5).mixedWith(chat.inputPanel.primaryTextColor, alpha: 0.35),
            panelContentVibrantOverlayColor: mainSecondaryTextColor?.withAlphaComponent(0.5),
            panelContentControlVibrantOverlayColor: mainSecondaryTextColor?.withAlphaComponent(0.3),
            panelContentControlOpaqueOverlayColor: mainSecondaryTextColor?.withAlphaComponent(0.3),
            panelContentControlOpaqueSelectionColor: mainSecondaryTextColor?.withAlphaComponent(0.3),
            panelContentVibrantSearchOverlayColor: mainSecondaryTextColor?.withAlphaComponent(0.3),
            panelContentVibrantSearchOverlaySelectedColor: mainSecondaryTextColor?.withAlphaComponent(0.3),
            panelContentVibrantSearchOverlayHighlightColor: mainSecondaryTextColor?.withAlphaComponent(0.3 * 0.5),
            panelContentOpaqueSearchOverlayColor: mainSecondaryTextColor?.withAlphaComponent(0.3),
            panelContentOpaqueSearchOverlaySelectedColor: mainSecondaryTextColor?.withAlphaComponent(0.3),
            panelContentOpaqueSearchOverlayHighlightColor: mainSecondaryTextColor?.withAlphaComponent(0.3 * 0.5),
            stickersBackgroundColor: additionalBackgroundColor,
            stickersSectionTextColor: mainSecondaryTextColor?.withAlphaComponent(0.72),
            stickersSearchBackgroundColor: accentColor?.withMultiplied(hue: 1.009, saturation: 0.621, brightness: 0.15),
            stickersSearchPlaceholderColor: accentColor?.withMultiplied(hue: 0.99, saturation: 0.243, brightness: 0.59),
            stickersSearchControlColor: accentColor?.withMultiplied(hue: 0.99, saturation: 0.243, brightness: 0.59),
            gifsBackgroundColor: additionalBackgroundColor,
            backgroundColor: additionalBackgroundColor?.withMultipliedAlpha(0.75)
        ),
        inputButtonPanel: chat.inputButtonPanel.withUpdated(
            panelSeparatorColor: mainBackgroundColor,
            panelBackgroundColor: accentColor?.withMultiplied(hue: 1.048, saturation: 0.378, brightness: 0.13),
            buttonFillColor: accentColor?.withMultiplied(hue: 1.0, saturation: 0.085, brightness: 0.38),
            buttonStrokeColor: accentColor?.withMultiplied(hue: 1.019, saturation: 0.39, brightness: 0.07),
            buttonHighlightedFillColor: accentColor?.withMultiplied(hue: 1.0, saturation: 0.085, brightness: 0.38).withAlphaComponent(0.7),
            buttonHighlightedStrokeColor: accentColor?.withMultiplied(hue: 1.019, saturation: 0.39, brightness: 0.07)
        ),
        historyNavigation: chat.historyNavigation.withUpdated(
            fillColor: mainBackgroundColor?.withAlphaComponent(0.9),
            strokeColor: mainSeparatorColor,
            foregroundColor: mainSecondaryTextColor?.withAlphaComponent(0.5),
            badgeBackgroundColor: accentColor,
            badgeStrokeColor: accentColor
        )
    )
    
    chart = chart.withUpdated(
        labelsColor: accentColor?.withMultiplied(hue: 1.033, saturation: 0.211, brightness: 0.882).withAlphaComponent(0.6),
        helperLinesColor: accentColor?.withMultiplied(hue: 1.037, saturation: 0.271, brightness: 0.671).withAlphaComponent(0.35),
        strongLinesColor: accentColor?.withMultiplied(hue: 1.037, saturation: 0.271, brightness: 0.671).withAlphaComponent(0.35),
        barStrongLinesColor: accentColor?.withMultiplied(hue: 1.033, saturation: 0.211, brightness: 0.882).withAlphaComponent(0.45),
        detailsViewColor: accentColor?.withMultiplied(hue: 1.035, saturation: 0.571, brightness: 0.184),
        rangeViewFrameColor: accentColor?.withMultiplied(hue: 1.030, saturation: 0.494, brightness: 0.349)
    )
    
    return PresentationTheme(
        name: title.flatMap { .custom($0) } ?? theme.name,
        index: theme.index,
        referenceTheme: theme.referenceTheme,
        overallDarkAppearance: theme.overallDarkAppearance,
        intro: intro,
        passcode: passcode,
        rootController: rootController,
        list: list,
        chatList: chatList,
        chat: chat.withUpdated(message: chat.message.withUpdated(incoming: readableDarkIncomingMessageColors(chat.message.incoming))),
        actionSheet: actionSheet,
        contextMenu: contextMenu,
        inAppNotification: inAppNotification,
        chart: chart,
        preview: theme.preview
    )
}

public func makeDefaultDarkTintedPresentationTheme(extendingThemeReference: PresentationThemeReference? = nil, preview: Bool) -> PresentationTheme {
    let accentColor = defaultDarkTintedAccentColor
    
    let secondaryBadgeTextColor = tintedForeground(on: accentColor)

    let mainBackgroundColor = accentColor.withMultiplied(hue: 1.024, saturation: 0.585, brightness: 0.25)
    let mainSelectionColor = accentColor.withMultiplied(hue: 1.03, saturation: 0.585, brightness: 0.12)
    let additionalBackgroundColor = accentColor.withMultiplied(hue: 1.024, saturation: 0.573, brightness: 0.18)
    let mainSeparatorColor = accentColor.withMultiplied(hue: 1.033, saturation: 0.426, brightness: 0.34)
    let mainForegroundColor = accentColor.withMultiplied(hue: 0.99, saturation: 0.256, brightness: 0.62)
    let mainSecondaryColor = accentColor.withMultiplied(hue: 1.019, saturation: 0.109, brightness: 0.59)
    let mainSecondaryTextColor = accentColor.withMultiplied(hue: 0.956, saturation: 0.17, brightness: 1.0)
    let listSurface = UIColor(white: mainBackgroundColor.brightness, alpha: 1.0)
    let barSurface = mainBackgroundColor.mixedWith(.white, alpha: 0.1)
    let searchSurface = barSurface.mixedWith(.white, alpha: 0.1)
    let readableListAccent = accentColor.readableThemeColor(on: listSurface, minimumRatio: 4.5)
    let readableListSecondary = mainSecondaryTextColor.withAlphaComponent(0.72).readableThemeColor(on: listSurface, minimumRatio: 4.5)
    let readableListControl = mainSecondaryTextColor.withAlphaComponent(0.5).readableThemeColor(on: listSurface, minimumRatio: 3.0)
    let readableBarAccent = accentColor.readableThemeColor(on: barSurface, minimumRatio: 4.5)
    let readableBarSecondary = mainSecondaryColor.readableThemeColor(on: barSurface, minimumRatio: 4.5)
    let readableSearchSecondary = mainSecondaryColor.readableThemeColor(on: searchSurface, minimumRatio: 4.5)
    let readableSheetAccent = accentColor.readableThemeColor(on: mainBackgroundColor.mixedWith(.white, alpha: 0.2), minimumRatio: 4.5)
    let mainFreeTextColor = accentColor.withMultiplied(hue: 1.019, saturation: 0.097, brightness: 0.56).readableThemeColor(on: listSurface, minimumRatio: 4.5)
    
    let outgoingBubbleFillGradientColor = accentColor.withMultiplied(hue: 1.019, saturation: 0.731, brightness: 0.59)

    let outgoingBubbleFillColors: [UIColor] = [outgoingBubbleFillGradientColor]

    let outgoingScamColor = UIColor(rgb: 0xffffff)
    let outgoingPrimaryTextColor = UIColor(rgb: 0xffffff)
    let outgoingSecondaryTextColor = outgoingPrimaryTextColor
    let outgoingLinkTextColor = UIColor(rgb: 0xffffff)
    let outgoingCheckColor = outgoingPrimaryTextColor
    
    let highlightedIncomingBubbleColor = accentColor.withMultiplied(hue: 1.03, saturation: 0.463, brightness: 0.29)
    let highlightedOutgoingBubbleColor = accentColor.withMultiplied(hue: 1.019, saturation: 0.609, brightness: 0.63)
    
    let mainInputColor = accentColor.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.19)
    let inputBackgroundColor = accentColor.withMultiplied(hue: 1.02, saturation: 0.609, brightness: 0.15)
    
    let rootTabBar = PresentationThemeRootTabBar(
        backgroundColor: mainBackgroundColor,
        separatorColor: mainSeparatorColor,
        iconColor: UIColor(rgb: 0xffffff),
        selectedIconColor: readableBarAccent,
        textColor: UIColor(rgb: 0xffffff),
        selectedTextColor: readableBarAccent,
        badgeBackgroundColor: UIColor(rgb: 0xC52B24),
        badgeStrokeColor: UIColor(rgb: 0xC52B24),
        badgeTextColor: UIColor(rgb: 0xffffff)
    )

    let rootNavigationBar = PresentationThemeRootNavigationBar(
        buttonColor: readableBarAccent,
        disabledButtonColor: accentColor.withMultiplied(hue: 1.033, saturation: 0.219, brightness: 0.44),
        primaryTextColor: .white,
        secondaryTextColor: readableBarSecondary,
        controlColor: readableBarSecondary,
        accentTextColor: readableBarAccent,
        blurredBackgroundColor: mainBackgroundColor.withAlphaComponent(0.9),
        opaqueBackgroundColor: mainBackgroundColor,
        separatorColor: mainSeparatorColor,
        badgeBackgroundColor: UIColor(rgb: 0xC52B24),
        badgeStrokeColor: UIColor(rgb: 0xC52B24),
        badgeTextColor: UIColor(rgb: 0xffffff),
        segmentedBackgroundColor: mainInputColor,
        segmentedForegroundColor: mainSecondaryTextColor.withAlphaComponent(0.4),
        segmentedTextColor: UIColor(rgb: 0xffffff),
        segmentedDividerColor: mainSecondaryTextColor.withAlphaComponent(0.5),
        clearButtonBackgroundColor: UIColor(rgb: 0xffffff, alpha: 0.1),
        clearButtonForegroundColor: UIColor(rgb: 0xffffff)
    )

    let navigationSearchBar = PresentationThemeNavigationSearchBar(
        backgroundColor: mainBackgroundColor,
        accentColor: readableBarAccent,
        inputFillColor: UIColor(white: 1.0, alpha: 0.1),
        inputTextColor: UIColor(rgb: 0xffffff),
        inputPlaceholderTextColor: readableSearchSecondary,
        inputIconColor: readableSearchSecondary,
        inputClearButtonColor: readableSearchSecondary,
        separatorColor: additionalBackgroundColor
    )

    let intro = PresentationThemeIntro(
        statusBarStyle: .white,
        primaryTextColor: .white,
        accentTextColor: readableBarAccent,
        disabledTextColor: accentColor.withMultiplied(hue: 1.033, saturation: 0.219, brightness: 0.44),
        startButtonColor: accentColor,
        dotColor: mainSecondaryColor
    )

    let passcode = PresentationThemePasscode(
        backgroundColors: PresentationThemeGradientColors(topColor: accentColor.withMultiplied(hue: 1.049, saturation: 0.573, brightness: 0.47), bottomColor: additionalBackgroundColor),
        buttonColor: mainBackgroundColor
    )

    let rootController = PresentationThemeRootController(
        statusBarStyle: .white,
        tabBar: rootTabBar,
        navigationBar: rootNavigationBar,
        navigationSearchBar: navigationSearchBar,
        keyboardColor: .dark
    )

    let controlOutline = extendingThemeReference == nil ? UIColor(rgb: 0x98AEC3) : readableListControl
    let switchColors = PresentationThemeSwitch(
        frameColor: controlOutline,
        handleColor: UIColor(rgb: 0x121212),
        contentColor: accentColor,
        positiveColor: UIColor(rgb: 0x08a723),
        negativeColor: UIColor(rgb: 0xff6767)
    )

    let list = PresentationThemeList(
        blocksBackgroundColor: additionalBackgroundColor,
        modalBlocksBackgroundColor: additionalBackgroundColor,
        plainBackgroundColor: additionalBackgroundColor,
        modalPlainBackgroundColor: mainBackgroundColor,
        itemPrimaryTextColor: UIColor(rgb: 0xffffff),
        itemSecondaryTextColor: readableListSecondary,
        itemDisabledTextColor: mainSecondaryTextColor.withAlphaComponent(0.5),
        itemAccentColor: readableListAccent,
        itemHighlightedColor: UIColor(rgb: 0x28b772),
        itemDestructiveColor: UIColor(rgb: 0xff6767),
        itemPlaceholderTextColor: readableListSecondary,
        itemBlocksBackgroundColor: mainBackgroundColor,
        itemModalBlocksBackgroundColor: mainBackgroundColor,
        itemHighlightedBackgroundColor: mainSelectionColor,
        itemBlocksSeparatorColor: mainSeparatorColor,
        itemPlainSeparatorColor: mainSeparatorColor,
        disclosureArrowColor: controlOutline,
        sectionHeaderTextColor: mainFreeTextColor,
        freeTextColor: mainFreeTextColor,
        freeTextErrorColor: UIColor(rgb: 0xff6767),
        freeTextSuccessColor: UIColor(rgb: 0x30cf30),
        freeMonoIconColor: mainFreeTextColor,
        itemSwitchColors: switchColors,
        itemDisclosureActions: PresentationThemeItemDisclosureActions(
            neutral1: PresentationThemeFillForeground(fillColor: accentColor, foregroundColor: secondaryBadgeTextColor),
            neutral2: PresentationThemeFillForeground(fillColor: UIColor(rgb: 0xcd7800), foregroundColor: .white),
            destructive: PresentationThemeFillForeground(fillColor: UIColor(rgb: 0xc70c0c), foregroundColor: .white),
            constructive: PresentationThemeFillForeground(fillColor: UIColor(rgb: 0x08a723), foregroundColor: .white),
            accent: PresentationThemeFillForeground(fillColor: accentColor, foregroundColor: secondaryBadgeTextColor),
            warning: PresentationThemeFillForeground(fillColor: UIColor(rgb: 0xcd7800), foregroundColor: .white),
            inactive: PresentationThemeFillForeground(fillColor: accentColor.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.3), foregroundColor: .white)
        ),
        itemCheckColors: PresentationThemeFillStrokeForeground(
            fillColor: accentColor,
            strokeColor: readableListControl,
            foregroundColor: secondaryBadgeTextColor
        ),
        controlSecondaryColor: readableListControl,
        freeInputField: PresentationInputFieldTheme(
            backgroundColor: accentColor.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.12),
            strokeColor: accentColor.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.12),
            placeholderColor: readableListSecondary,
            primaryColor: .white,
            controlColor: readableListControl
        ),
        freePlainInputField: PresentationInputFieldTheme(
            backgroundColor: accentColor.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.12),
            strokeColor: accentColor.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.12),
            placeholderColor: readableListSecondary,
            primaryColor: .white,
            controlColor: readableListControl
        ),
        mediaPlaceholderColor: UIColor(rgb: 0xffffff).mixedWith(mainBackgroundColor, alpha: 0.9),
        scrollIndicatorColor: UIColor(white: 1.0, alpha: 0.5),
        pageIndicatorInactiveColor: mainSecondaryTextColor.withAlphaComponent(0.4),
        inputClearButtonColor: readableListControl,
        itemBarChart: PresentationThemeItemBarChart(color1: accentColor, color2: mainSecondaryTextColor.withAlphaComponent(0.5), color3: accentColor.withMultiplied(hue: 1.038, saturation: 0.329, brightness: 0.33)),
        itemInputField: PresentationInputFieldTheme(backgroundColor: mainInputColor, strokeColor: mainInputColor, placeholderColor: readableListSecondary, primaryColor: UIColor(rgb: 0xffffff), controlColor: readableListControl),
        paymentOption: PresentationThemeList.PaymentOption(
            inactiveFillColor: UIColor(rgb: 0x00A650).withMultipliedAlpha(0.3),
            inactiveForegroundColor: UIColor(rgb: 0x00A650),
            activeFillColor: UIColor(rgb: 0x00A650),
            activeForegroundColor: UIColor(rgb: 0xffffff)
        )
    )
    
    let chatList = PresentationThemeChatList(
        backgroundColor: additionalBackgroundColor,
        itemSeparatorColor: mainSeparatorColor,
        itemBackgroundColor: additionalBackgroundColor,
        pinnedItemBackgroundColor: mainBackgroundColor,
        itemHighlightedBackgroundColor: mainSelectionColor,
        pinnedItemHighlightedBackgroundColor: mainSelectionColor,
        itemSelectedBackgroundColor: mainSelectionColor,
        titleColor: UIColor(rgb: 0xffffff),
        secretTitleColor: UIColor(rgb: 0x89df9e),
        dateTextColor: readableListSecondary,
        authorNameColor: UIColor(rgb: 0xffffff),
        messageTextColor: readableListSecondary,
        messageHighlightedTextColor: UIColor(rgb: 0xffffff),
        messageDraftTextColor: UIColor(rgb: 0xdd4b39),
        checkmarkColor: readableListAccent,
        pendingIndicatorColor: mainSecondaryTextColor.withAlphaComponent(0.4),
        failedFillColor: UIColor(rgb: 0xff6767),
        failedForegroundColor: .white,
        muteIconColor: mainSecondaryTextColor.withAlphaComponent(0.4),
        unreadBadgeActiveBackgroundColor: accentColor,
        unreadBadgeActiveTextColor: secondaryBadgeTextColor,
        unreadBadgeInactiveBackgroundColor: mainSecondaryTextColor.withAlphaComponent(0.4),
        unreadBadgeInactiveTextColor: additionalBackgroundColor,
        reactionBadgeActiveBackgroundColor: UIColor(rgb: 0xFF2D55),
        pinnedBadgeColor: mainSecondaryTextColor.withAlphaComponent(0.5),
        pinnedSearchBarColor: accentColor.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.12),
        regularSearchBarColor: accentColor.withMultiplied(hue: 1.029, saturation: 0.609, brightness: 0.12),
        sectionHeaderFillColor: .black,
        sectionHeaderTextColor: readableListSecondary,
        verifiedIconFillColor: accentColor,
        verifiedIconForegroundColor: .white,
        secretIconColor: UIColor(rgb: 0x89df9e),
        pinnedArchiveAvatarColor: PresentationThemeArchiveAvatarColors(backgroundColors: PresentationThemeGradientColors(topColor: UIColor(rgb: 0x72d5fd), bottomColor: UIColor(rgb: 0x2a9ef1)), foregroundColor: .white),
        unpinnedArchiveAvatarColor: PresentationThemeArchiveAvatarColors(backgroundColors: PresentationThemeGradientColors(topColor: accentColor.withMultiplied(hue: 0.985, saturation: 0.268, brightness: 0.47), bottomColor: accentColor.withMultiplied(hue: 0.98, saturation: 0.268, brightness: 0.39)), foregroundColor: additionalBackgroundColor),
        onlineDotColor: UIColor(rgb: 0x4cc91f),
        storyUnseenColors: PresentationThemeGradientColors(topColor: UIColor(rgb: 0x34C76F), bottomColor: UIColor(rgb: 0x3DA1FD)),
        storyUnseenPrivateColors: PresentationThemeGradientColors(topColor: UIColor(rgb: 0x7CD636), bottomColor: UIColor(rgb: 0x26B470)),
        storySeenColors: PresentationThemeGradientColors(topColor: mainForegroundColor, bottomColor: mainForegroundColor)
    )
    
    let buttonStrokeColor = accentColor.withMultiplied(hue: 1.014, saturation: 0.56, brightness: 0.64).withAlphaComponent(0.15)
    let incomingFillColor = UIColor(rgb: 0x2C2C2E)
    
    let incomingBubbleAlpha: CGFloat = 1.0
    
    let message = PresentationThemeChatMessage(
        incoming: PresentationThemePartedColors(
            bubble: PresentationThemeBubbleColor(
                withWallpaper: PresentationThemeBubbleColorComponents(
                    fill: [incomingFillColor.withAlphaComponent(incomingBubbleAlpha)],
                    highlightedFill: highlightedIncomingBubbleColor,
                    stroke: mainBackgroundColor,
                    shadow: nil,
                    reactionInactiveBackground: UIColor(rgb: 0xffffff, alpha: 0.07),
                    reactionInactiveForeground: UIColor(rgb: 0xffffff, alpha: 1.0),
                    reactionActiveBackground: accentColor,
                    reactionActiveForeground: UIColor(rgb: 0xffffff, alpha: 1.0),
                    reactionStarsInactiveBackground: UIColor(rgb: 0xFEF1D4, alpha: 1.0),
                    reactionStarsInactiveForeground: UIColor(rgb: 0xD3720A),
                    reactionStarsActiveBackground: UIColor(rgb: 0xD3720A, alpha: 1.0),
                    reactionStarsActiveForeground: .white,
                    reactionInactiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1),
                    reactionActiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1)
                ),
                withoutWallpaper: PresentationThemeBubbleColorComponents(
                    fill: [incomingFillColor.withAlphaComponent(incomingBubbleAlpha)],
                    highlightedFill: highlightedIncomingBubbleColor,
                    stroke: mainBackgroundColor,
                    shadow: nil,
                    reactionInactiveBackground: UIColor(rgb: 0xffffff, alpha: 0.07),
                    reactionInactiveForeground: UIColor(rgb: 0xffffff, alpha: 1.0),
                    reactionActiveBackground: accentColor,
                    reactionActiveForeground: UIColor(rgb: 0xffffff, alpha: 1.0),
                    reactionStarsInactiveBackground: UIColor(rgb: 0xFEF1D4, alpha: 1.0),
                    reactionStarsInactiveForeground: UIColor(rgb: 0xD3720A),
                    reactionStarsActiveBackground: UIColor(rgb: 0xD3720A, alpha: 1.0),
                    reactionStarsActiveForeground: .white,
                    reactionInactiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1),
                    reactionActiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1)
                )
            ), primaryTextColor: .white, secondaryTextColor: mainSecondaryTextColor.withAlphaComponent(0.72), linkTextColor: accentColor, linkHighlightColor: accentColor.withAlphaComponent(0.5), scamColor: UIColor(rgb: 0xff6767), textHighlightColor: UIColor(rgb: 0xf5c038), accentTextColor: accentColor, accentControlColor: accentColor, accentControlDisabledColor: mainSecondaryTextColor.withAlphaComponent(0.5), mediaActiveControlColor: accentColor, mediaInactiveControlColor: accentColor.withAlphaComponent(0.5), mediaControlInnerBackgroundColor: mainBackgroundColor, pendingActivityColor: mainSecondaryTextColor.withAlphaComponent(0.72), fileTitleColor: accentColor, fileDescriptionColor: mainSecondaryTextColor.withAlphaComponent(0.72), fileDurationColor: mainSecondaryTextColor.withAlphaComponent(0.72), mediaPlaceholderColor: accentColor.withMultiplied(hue: 1.019, saturation: 0.585, brightness: 0.23), polls: PresentationThemeChatBubblePolls(radioButton: accentColor.withMultiplied(hue: 0.995, saturation: 0.317, brightness: 0.51), radioProgress: accentColor, highlight: accentColor.withAlphaComponent(0.12), separator: mainSeparatorColor, bar: accentColor, barIconForeground: .white, barPositive: UIColor(rgb: 0x00A700), barNegative: UIColor(rgb: 0xFE3824)), actionButtonsFillColor: PresentationThemeVariableColor(withWallpaper: additionalBackgroundColor.withAlphaComponent(0.5), withoutWallpaper: additionalBackgroundColor.withAlphaComponent(0.5)), actionButtonsStrokeColor: PresentationThemeVariableColor(color: buttonStrokeColor), actionButtonsTextColor: PresentationThemeVariableColor(color: .white), textSelectionColor: accentColor.withAlphaComponent(0.2), textSelectionKnobColor: accentColor
        ),
        outgoing: PresentationThemePartedColors(
            bubble: PresentationThemeBubbleColor(
                withWallpaper: PresentationThemeBubbleColorComponents(
                    fill: outgoingBubbleFillColors,
                    highlightedFill: highlightedOutgoingBubbleColor,
                    stroke: outgoingBubbleFillColors[0],
                    shadow: nil,
                    reactionInactiveBackground: UIColor(rgb: 0xffffff, alpha: 0.1),
                    reactionInactiveForeground: UIColor(rgb: 0xffffff),
                    reactionActiveBackground: UIColor(rgb: 0xffffff, alpha: 1.0),
                    reactionActiveForeground: .clear,
                    reactionStarsInactiveBackground: UIColor(rgb: 0xFEF1D4, alpha: 1.0),
                    reactionStarsInactiveForeground: UIColor(rgb: 0xD3720A),
                    reactionStarsActiveBackground: UIColor(rgb: 0xD3720A, alpha: 1.0),
                    reactionStarsActiveForeground: .white,
                    reactionInactiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1),
                    reactionActiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1)
                ),
                withoutWallpaper: PresentationThemeBubbleColorComponents(
                    fill: outgoingBubbleFillColors,
                    highlightedFill: highlightedOutgoingBubbleColor,
                    stroke: outgoingBubbleFillColors[0],
                    shadow: nil,
                    reactionInactiveBackground: UIColor(rgb: 0xffffff, alpha: 0.1),
                    reactionInactiveForeground: UIColor(rgb: 0xffffff),
                    reactionActiveBackground: UIColor(rgb: 0xffffff, alpha: 1.0),
                    reactionActiveForeground: .clear,
                    reactionStarsInactiveBackground: UIColor(rgb: 0xFEF1D4, alpha: 1.0),
                    reactionStarsInactiveForeground: UIColor(rgb: 0xD3720A),
                    reactionStarsActiveBackground: UIColor(rgb: 0xD3720A, alpha: 1.0),
                    reactionStarsActiveForeground: .white,
                    reactionInactiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1),
                    reactionActiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1)
                )
            ), primaryTextColor: outgoingPrimaryTextColor, secondaryTextColor: outgoingSecondaryTextColor, linkTextColor: outgoingLinkTextColor, linkHighlightColor: UIColor.white.withAlphaComponent(0.5), scamColor: outgoingScamColor, textHighlightColor: UIColor(rgb: 0xf5c038), accentTextColor: outgoingPrimaryTextColor, accentControlColor: outgoingPrimaryTextColor, accentControlDisabledColor: mainSecondaryTextColor.withAlphaComponent(0.5), mediaActiveControlColor: outgoingPrimaryTextColor, mediaInactiveControlColor: outgoingSecondaryTextColor, mediaControlInnerBackgroundColor: outgoingBubbleFillColors[0], pendingActivityColor: outgoingSecondaryTextColor, fileTitleColor: outgoingPrimaryTextColor, fileDescriptionColor: outgoingSecondaryTextColor, fileDurationColor: outgoingSecondaryTextColor, mediaPlaceholderColor: accentColor.withMultiplied(hue: 1.019, saturation: 0.804, brightness: 0.51), polls: PresentationThemeChatBubblePolls(radioButton: outgoingPrimaryTextColor, radioProgress: accentColor.withMultiplied(hue: 0.99, saturation: 0.56, brightness: 1.0), highlight: accentColor.withMultiplied(hue: 0.99, saturation: 0.56, brightness: 1.0).withAlphaComponent(0.12), separator: mainSeparatorColor, bar: outgoingPrimaryTextColor, barIconForeground: .clear, barPositive: outgoingPrimaryTextColor, barNegative: outgoingPrimaryTextColor), actionButtonsFillColor: PresentationThemeVariableColor(withWallpaper: additionalBackgroundColor.withAlphaComponent(0.5), withoutWallpaper: additionalBackgroundColor.withAlphaComponent(0.5)), actionButtonsStrokeColor: PresentationThemeVariableColor(color: buttonStrokeColor), actionButtonsTextColor: PresentationThemeVariableColor(color: .white), textSelectionColor: UIColor.white.withAlphaComponent(0.2), textSelectionKnobColor: UIColor.white
        ),
        freeform: PresentationThemeBubbleColor(
            withWallpaper: PresentationThemeBubbleColorComponents(
                fill: [mainBackgroundColor],
                highlightedFill: highlightedIncomingBubbleColor,
                stroke: mainBackgroundColor,
                shadow: nil,
                reactionInactiveBackground: incomingFillColor.withAlphaComponent(incomingBubbleAlpha),
                reactionInactiveForeground: UIColor(rgb: 0xffffff),
                reactionActiveBackground: accentColor,
                reactionActiveForeground: UIColor(rgb: 0xffffff),
                reactionStarsInactiveBackground: UIColor(rgb: 0xFEF1D4, alpha: 1.0),
                reactionStarsInactiveForeground: UIColor(rgb: 0xD3720A),
                reactionStarsActiveBackground: UIColor(rgb: 0xD3720A, alpha: 1.0),
                reactionStarsActiveForeground: .white,
                reactionInactiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1),
                reactionActiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1)
            ),
            withoutWallpaper: PresentationThemeBubbleColorComponents(
                fill: [mainBackgroundColor],
                highlightedFill: highlightedIncomingBubbleColor,
                stroke: mainBackgroundColor,
                shadow: nil,
                reactionInactiveBackground: incomingFillColor.withAlphaComponent(incomingBubbleAlpha),
                reactionInactiveForeground: UIColor(rgb: 0xffffff),
                reactionActiveBackground: accentColor,
                reactionActiveForeground: UIColor(rgb: 0xffffff),
                reactionStarsInactiveBackground: UIColor(rgb: 0xFEF1D4, alpha: 1.0),
                reactionStarsInactiveForeground: UIColor(rgb: 0xD3720A),
                reactionStarsActiveBackground: UIColor(rgb: 0xD3720A, alpha: 1.0),
                reactionStarsActiveForeground: .white,
                reactionInactiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1),
                reactionActiveMediaPlaceholder: UIColor(rgb: 0x000000, alpha: 0.1)
            )
        ),
        infoPrimaryTextColor: UIColor(rgb: 0xffffff),
        infoLinkTextColor: accentColor,
        outgoingCheckColor: outgoingCheckColor,
        mediaDateAndStatusFillColor: UIColor(white: 0.0, alpha: 0.3),
        mediaDateAndStatusTextColor: UIColor(rgb: 0xffffff),
        shareButtonFillColor: PresentationThemeVariableColor(color: additionalBackgroundColor.withAlphaComponent(0.5)),
        shareButtonStrokeColor: PresentationThemeVariableColor(color: buttonStrokeColor),
        shareButtonForegroundColor: PresentationThemeVariableColor(color: UIColor(rgb: 0xb2b2b2)),
        mediaOverlayControlColors: PresentationThemeFillForeground(fillColor: UIColor(rgb: 0x000000, alpha: 0.6), foregroundColor: .white),
        selectionControlColors: PresentationThemeFillStrokeForeground(fillColor: accentColor, strokeColor: .white, foregroundColor: .white),
        deliveryFailedColors: PresentationThemeFillForeground(fillColor: UIColor(rgb: 0xff6767), foregroundColor: .white),
        mediaHighlightOverlayColor: UIColor(white: 1.0, alpha: 0.6),
        stickerPlaceholderColor: PresentationThemeVariableColor(color: mainBackgroundColor.withAlphaComponent(0.5)),
        stickerPlaceholderShimmerColor: PresentationThemeVariableColor(color: UIColor(rgb: 0xffffff, alpha: 0.05))
    )
    
    let serviceMessage = PresentationThemeServiceMessage(
        components: PresentationThemeServiceMessageColor(withDefaultWallpaper: PresentationThemeServiceMessageColorComponents(fill: additionalBackgroundColor, primaryText: .white, linkHighlight: UIColor(rgb: 0xffffff, alpha: 0.12), scam: UIColor(rgb: 0xff6767), dateFillStatic: additionalBackgroundColor.withAlphaComponent(0.6), dateFillFloating: additionalBackgroundColor.withAlphaComponent(0.2)), withCustomWallpaper: PresentationThemeServiceMessageColorComponents(fill: additionalBackgroundColor, primaryText: .white, linkHighlight: UIColor(rgb: 0xffffff, alpha: 0.12), scam: UIColor(rgb: 0xff6767), dateFillStatic: additionalBackgroundColor.withAlphaComponent(0.6), dateFillFloating: additionalBackgroundColor.withAlphaComponent(0.2))),
        unreadBarFillColor: mainBackgroundColor,
        unreadBarStrokeColor: mainBackgroundColor,
        unreadBarTextColor: .white,
        dateTextColor: PresentationThemeVariableColor(color: .white)
    )

    let inputPanelMediaRecordingControl = PresentationThemeChatInputPanelMediaRecordingControl(
        buttonColor: accentColor,
        micLevelColor: accentColor.withAlphaComponent(0.2),
        activeIconColor: .white
    )
    
    let inputPanel = PresentationThemeChatInputPanel(
        panelBackgroundColor: mainBackgroundColor,
        panelBackgroundColorNoWallpaper: accentColor.withMultiplied(hue: 1.024, saturation: 0.573, brightness: 0.18),
        panelSeparatorColor: mainSeparatorColor,
        panelControlAccentColor: accentColor,
        panelControlColor: UIColor(rgb: 0xffffff),
        panelControlDisabledColor: UIColor(rgb: 0x90979F, alpha: 0.5),
        panelControlDestructiveColor: UIColor(rgb: 0xff6767),
        inputBackgroundColor: inputBackgroundColor,
        inputStrokeColor: accentColor.withMultiplied(hue: 1.038, saturation: 0.463, brightness: 0.26),
        inputPlaceholderColor: mainSecondaryTextColor.withAlphaComponent(0.72),
        inputTextColor: UIColor(rgb: 0xffffff),
        inputControlColor: mainSecondaryTextColor.withAlphaComponent(0.4),
        actionControlFillColor: accentColor,
        actionControlForegroundColor: .white,
        primaryTextColor: UIColor(rgb: 0xffffff),
        secondaryTextColor: UIColor(rgb: 0xffffff, alpha: 0.5),
        mediaRecordingDotColor: accentColor,
        mediaRecordingControl: inputPanelMediaRecordingControl
    )

    let inputMediaPanel = PresentationThemeInputMediaPanel(
        panelSeparatorColor: mainBackgroundColor,
        panelIconColor: mainSecondaryTextColor.withAlphaComponent(0.5),
        panelHighlightedIconBackgroundColor: mainSecondaryTextColor.withAlphaComponent(0.5).withMultipliedAlpha(0.25),
        panelHighlightedIconColor: mainSecondaryTextColor.withAlphaComponent(0.5).mixedWith(inputPanel.primaryTextColor, alpha: 0.35),
        panelContentVibrantOverlayColor: mainSecondaryTextColor.withAlphaComponent(0.5),
        panelContentControlVibrantOverlayColor: mainSecondaryTextColor.withAlphaComponent(0.3),
        panelContentControlVibrantSelectionColor: mainSecondaryTextColor.withAlphaComponent(0.1),
        panelContentControlOpaqueOverlayColor: mainSecondaryTextColor.withAlphaComponent(0.1),
        panelContentControlOpaqueSelectionColor: mainSecondaryTextColor.withAlphaComponent(0.1),
        panelContentVibrantSearchOverlayColor: mainSecondaryTextColor.withAlphaComponent(0.5),
        panelContentVibrantSearchOverlaySelectedColor: mainSecondaryTextColor.withAlphaComponent(0.5),
        panelContentVibrantSearchOverlayHighlightColor: mainSecondaryTextColor.withAlphaComponent(0.1),
        panelContentOpaqueSearchOverlayColor: mainSecondaryTextColor.withAlphaComponent(0.5),
        panelContentOpaqueSearchOverlaySelectedColor: mainSecondaryTextColor.withAlphaComponent(0.5),
        panelContentOpaqueSearchOverlayHighlightColor: mainSecondaryTextColor.withAlphaComponent(0.1),
        stickersBackgroundColor: additionalBackgroundColor,
        stickersSectionTextColor: mainSecondaryTextColor.withAlphaComponent(0.72),
        stickersSearchBackgroundColor: accentColor.withMultiplied(hue: 1.009, saturation: 0.621, brightness: 0.15),
        stickersSearchPlaceholderColor: accentColor.withMultiplied(hue: 0.99, saturation: 0.243, brightness: 0.59),
        stickersSearchPrimaryColor: .white,
        stickersSearchControlColor: accentColor.withMultiplied(hue: 0.99, saturation: 0.243, brightness: 0.59),
        gifsBackgroundColor: additionalBackgroundColor,
        backgroundColor: additionalBackgroundColor.withMultipliedAlpha(0.75)
    )

    let inputButtonPanel = PresentationThemeInputButtonPanel(
        panelSeparatorColor: mainBackgroundColor,
        panelBackgroundColor: accentColor.withMultiplied(hue: 1.048, saturation: 0.378, brightness: 0.13),
        buttonFillColor: accentColor.withMultiplied(hue: 1.0, saturation: 0.085, brightness: 0.38),
        buttonHighlightColor: UIColor(rgb: 0xffffff, alpha: 0.2),
        buttonStrokeColor: accentColor.withMultiplied(hue: 1.019, saturation: 0.39, brightness: 0.07),
        buttonHighlightedFillColor: accentColor.withMultiplied(hue: 1.0, saturation: 0.085, brightness: 0.38).withAlphaComponent(0.7),
        buttonHighlightedStrokeColor: accentColor.withMultiplied(hue: 1.019, saturation: 0.39, brightness: 0.07),
        buttonTextColor: UIColor(rgb: 0xffffff)
    )

    let historyNavigation = PresentationThemeChatHistoryNavigation(
        fillColor: mainBackgroundColor,
        strokeColor: mainSeparatorColor,
        foregroundColor: mainSecondaryTextColor.withAlphaComponent(0.5),
        badgeBackgroundColor: accentColor,
        badgeStrokeColor: accentColor,
        badgeTextColor: .white
    )

    let chat = PresentationThemeChat(
        defaultWallpaper: defaultBuiltinWallpaper(data: .default, colors: [0x1b2836, 0x121a22, 0x1b2836, 0x121a22]),
        animateMessageColors: false,
        message: message,
        serviceMessage: serviceMessage,
        inputPanel: inputPanel,
        inputMediaPanel: inputMediaPanel,
        inputButtonPanel: inputButtonPanel,
        historyNavigation: historyNavigation
    )

    let actionSheet = PresentationThemeActionSheet(
        dimColor: UIColor(white: 0.0, alpha: 0.5),
        backgroundType: .dark,
        opaqueItemBackgroundColor: mainBackgroundColor,
        itemBackgroundColor: mainBackgroundColor.withAlphaComponent(0.8),
        opaqueItemHighlightedBackgroundColor: mainSelectionColor,
        itemHighlightedBackgroundColor: mainSelectionColor.withAlphaComponent(0.2),
        opaqueItemSeparatorColor: additionalBackgroundColor,
        standardActionTextColor: readableSheetAccent,
        destructiveActionTextColor: UIColor(rgb: 0xff6767),
        disabledActionTextColor: UIColor(white: 1.0, alpha: 0.5),
        primaryTextColor: .white,
        secondaryTextColor: UIColor(white: 1.0, alpha: 0.5),
        controlAccentColor: accentColor,
        inputBackgroundColor: mainInputColor,
        inputHollowBackgroundColor: mainInputColor,
        inputBorderColor: mainInputColor,
        inputPlaceholderColor: readableListSecondary,
        inputTextColor: .white,
        inputClearButtonColor: readableListControl,
        checkContentColor: secondaryBadgeTextColor
    )
    
    let contextMenu = PresentationThemeContextMenu(
        dimColor: UIColor(rgb: 0x000000, alpha: 0.6),
        backgroundColor: rootNavigationBar.opaqueBackgroundColor.withAlphaComponent(0.78),
        itemSeparatorColor: UIColor(rgb: 0xffffff, alpha: 0.15),
        sectionSeparatorColor: UIColor(rgb: 0x000000, alpha: 0.2),
        itemBackgroundColor: UIColor(rgb: 0x000000, alpha: 0.0),
        itemHighlightedBackgroundColor: UIColor(rgb: 0xffffff, alpha: 0.15),
        primaryColor: UIColor(rgb: 0xffffff, alpha: 1.0),
        secondaryColor: UIColor(rgb: 0xffffff, alpha: 0.5),
        destructiveColor: UIColor(rgb: 0xff6767),
        badgeFillColor: accentColor,
        badgeForegroundColor: secondaryBadgeTextColor,
        badgeInactiveFillColor: mainSecondaryTextColor.withAlphaComponent(0.4),
        badgeInactiveForegroundColor: secondaryBadgeTextColor,
        extractedContentTintColor: UIColor(rgb: 0xffffff, alpha: 1.0)
    )

    let inAppNotification = PresentationThemeInAppNotification(
        fillColor: mainBackgroundColor,
        primaryTextColor: .white,
        expandedNotification: PresentationThemeExpandedNotification(
            backgroundType: .dark,
            navigationBar: PresentationThemeExpandedNotificationNavigationBar(
                backgroundColor: mainBackgroundColor,
                primaryTextColor: UIColor(rgb: 0xffffff),
                controlColor: readableBarAccent,
                separatorColor: mainSeparatorColor
            )
        )
    )
        
    let chart = PresentationThemeChart(
        labelsColor: UIColor(rgb: 0xbacce1, alpha: 0.6),
        helperLinesColor: UIColor(rgb: 0xbacce1, alpha: 0.35),
        strongLinesColor: UIColor(rgb: 0xbacce1, alpha: 0.35),
        barStrongLinesColor: UIColor(rgb: 0xbacce1, alpha: 0.45),
        detailsTextColor: UIColor(rgb: 0xffffff),
        detailsArrowColor: UIColor(rgb: 0xffffff),
        detailsViewColor: UIColor(rgb: 0x19232f),
        rangeViewFrameColor: UIColor(rgb: 0x354659),
        rangeViewMarkerColor: UIColor(rgb: 0xffffff)
    )

    return PresentationTheme(
        name: extendingThemeReference?.name ?? .builtin(.nightAccent),
        index: extendingThemeReference?.index ?? PresentationThemeReference.builtin(.nightAccent).index,
        referenceTheme: .nightAccent,
        overallDarkAppearance: true,
        intro: intro,
        passcode: passcode,
        rootController: rootController,
        list: list,
        chatList: chatList,
        chat: chat.withUpdated(message: chat.message.withUpdated(incoming: readableDarkIncomingMessageColors(chat.message.incoming))),
        actionSheet: actionSheet,
        contextMenu: contextMenu,
        inAppNotification: inAppNotification,
        chart: chart,
        preview: preview
    )
}
