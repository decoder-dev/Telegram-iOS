import Foundation
import UIKit
import Display

private struct LiquidPalette {
    let background: UIColor
    let groupedBackground: UIColor
    let surface: UIColor
    let primaryText: UIColor
    let secondaryText: UIColor
    let controlOutline: UIColor
    let separator: UIColor
    let accent: UIColor
    let onAccent: UIColor
    let link: UIColor
    let incoming: UIColor
    let outgoing: UIColor
    let destructive: UIColor
    let positive: UIColor

    init(dark: Bool) {
        self.background = UIColor(rgb: dark ? 0x000000 : 0xFFFFFF)
        self.groupedBackground = UIColor(rgb: dark ? 0x1C1C1E : 0xF2F2F7)
        self.surface = UIColor(rgb: dark ? 0x252527 : 0xFFFFFF)
        self.primaryText = UIColor(rgb: dark ? 0xF5F5F7 : 0x171719)
        self.secondaryText = UIColor(rgb: dark ? 0xAEAFB7 : 0x64646C)
        self.controlOutline = UIColor(rgb: dark ? 0x92929C : 0x808088)
        self.separator = UIColor(rgb: dark ? 0x3A3A3C : 0xDEDEE3)
        self.accent = UIColor(rgb: dark ? 0x59A5FF : 0x0069DF)
        self.onAccent = UIColor(rgb: dark ? 0x081523 : 0xFFFFFF)
        self.link = UIColor(rgb: dark ? 0x59A5FF : 0x005CBB)
        self.incoming = UIColor(rgb: dark ? 0x2C2C2E : 0xE9E9EB)
        self.outgoing = UIColor(rgb: dark ? 0x0865CA : 0x0069DF)
        self.destructive = UIColor(rgb: dark ? 0xFF756E : 0xC52B24)
        self.positive = UIColor(rgb: dark ? 0x6BDD8B : 0x08782F)
    }
}

private func liquidBubble(_ bubble: PresentationThemeBubbleColor, fill: UIColor, palette: LiquidPalette, outgoing: Bool = false) -> PresentationThemeBubbleColor {
    func update(_ colors: PresentationThemeBubbleColorComponents) -> PresentationThemeBubbleColorComponents {
        return colors.withUpdated(
            fill: [fill],
            highlightedFill: fill.mixedWith(outgoing ? .black : palette.primaryText, alpha: 0.08),
            stroke: .clear,
            reactionInactiveBackground: palette.groupedBackground,
            reactionInactiveForeground: palette.link,
            reactionActiveBackground: palette.accent,
            reactionActiveForeground: palette.onAccent
        )
    }
    return bubble.withUpdated(withWallpaper: update(bubble.withWallpaper), withoutWallpaper: update(bubble.withoutWallpaper))
}

func makeLiquidPresentationTheme(_ theme: PresentationTheme, updateWallpaper: Bool = true) -> PresentationTheme {
    let dark = theme.overallDarkAppearance
    let palette = LiquidPalette(dark: dark)
    let classic = theme.referenceTheme == .dayClassic
    let outgoingFill = classic ? UIColor(rgb: 0x08745B) : palette.outgoing
    let highlighted = palette.background.mixedWith(palette.primaryText, alpha: 0.08)
    let selected = palette.background.mixedWith(palette.accent, alpha: 0.12)
    let inputField = theme.list.freeInputField.withUpdated(
        backgroundColor: palette.groupedBackground,
        strokeColor: palette.separator,
        placeholderColor: palette.secondaryText,
        primaryColor: palette.primaryText,
        controlColor: palette.secondaryText
    )
    let list = theme.list.withUpdated(
        blocksBackgroundColor: palette.groupedBackground,
        modalBlocksBackgroundColor: palette.groupedBackground,
        plainBackgroundColor: palette.background,
        modalPlainBackgroundColor: palette.background,
        itemPrimaryTextColor: palette.primaryText,
        itemSecondaryTextColor: palette.secondaryText,
        itemAccentColor: palette.accent,
        itemDestructiveColor: palette.destructive,
        itemPlaceholderTextColor: palette.secondaryText,
        itemBlocksBackgroundColor: palette.surface,
        itemModalBlocksBackgroundColor: palette.surface,
        itemHighlightedBackgroundColor: highlighted,
        itemBlocksSeparatorColor: palette.separator,
        itemPlainSeparatorColor: palette.separator,
        disclosureArrowColor: palette.controlOutline,
        sectionHeaderTextColor: palette.secondaryText,
        freeTextColor: palette.secondaryText,
        freeTextErrorColor: palette.destructive,
        freeTextSuccessColor: palette.positive,
        itemSwitchColors: theme.list.itemSwitchColors.withUpdated(
            frameColor: palette.controlOutline,
            handleColor: palette.onAccent,
            contentColor: palette.accent
        ),
        itemCheckColors: theme.list.itemCheckColors.withUpdated(fillColor: palette.accent, foregroundColor: palette.onAccent),
        controlSecondaryColor: palette.controlOutline,
        freeInputField: inputField,
        freePlainInputField: inputField,
        itemInputField: inputField
    )
    let root = theme.rootController.withUpdated(
        tabBar: theme.rootController.tabBar.withUpdated(
            backgroundColor: palette.surface,
            separatorColor: palette.separator,
            iconColor: palette.secondaryText,
            selectedIconColor: palette.accent,
            textColor: palette.secondaryText,
            selectedTextColor: palette.accent,
            badgeBackgroundColor: palette.accent,
            badgeStrokeColor: palette.accent,
            badgeTextColor: palette.onAccent
        ),
        navigationBar: theme.rootController.navigationBar.withUpdated(
            buttonColor: palette.accent,
            primaryTextColor: palette.primaryText,
            secondaryTextColor: palette.secondaryText,
            controlColor: palette.secondaryText,
            accentTextColor: palette.accent,
            blurredBackgroundColor: palette.background.withAlphaComponent(0.9),
            opaqueBackgroundColor: palette.background,
            separatorColor: palette.separator,
            badgeBackgroundColor: palette.accent,
            badgeStrokeColor: palette.accent,
            badgeTextColor: palette.onAccent
        ),
        navigationSearchBar: theme.rootController.navigationSearchBar.withUpdated(
            backgroundColor: palette.background,
            accentColor: palette.accent,
            inputFillColor: palette.groupedBackground,
            inputTextColor: palette.primaryText,
            inputPlaceholderTextColor: palette.secondaryText,
            inputIconColor: palette.secondaryText,
            separatorColor: palette.separator
        )
    )
    let chatList = theme.chatList.withUpdated(
        backgroundColor: palette.background,
        itemSeparatorColor: palette.separator,
        itemBackgroundColor: palette.background,
        pinnedItemBackgroundColor: palette.background,
        itemHighlightedBackgroundColor: highlighted,
        pinnedItemHighlightedBackgroundColor: highlighted,
        itemSelectedBackgroundColor: selected,
        titleColor: palette.primaryText,
        dateTextColor: palette.secondaryText,
        authorNameColor: palette.primaryText,
        messageTextColor: palette.secondaryText,
        messageHighlightedTextColor: palette.primaryText,
        checkmarkColor: palette.accent,
        muteIconColor: palette.secondaryText,
        unreadBadgeActiveBackgroundColor: palette.accent,
        unreadBadgeActiveTextColor: palette.onAccent,
        unreadBadgeInactiveBackgroundColor: palette.secondaryText,
        unreadBadgeInactiveTextColor: palette.background,
        pinnedSearchBarColor: palette.groupedBackground,
        regularSearchBarColor: palette.groupedBackground,
        sectionHeaderFillColor: palette.groupedBackground,
        sectionHeaderTextColor: palette.secondaryText
    )
    let incoming = theme.chat.message.incoming
    let outgoing = theme.chat.message.outgoing
    let incomingBubble = liquidBubble(incoming.bubble, fill: palette.incoming, palette: palette)
    let outgoingBubble = liquidBubble(outgoing.bubble, fill: outgoingFill, palette: palette, outgoing: true)
    let chat = theme.chat.withUpdated(
        defaultWallpaper: updateWallpaper && !classic ? .color(palette.background.rgb) : nil,
        message: theme.chat.message.withUpdated(
            incoming: incoming.withUpdated(
                bubble: incomingBubble,
                primaryTextColor: palette.primaryText,
                secondaryTextColor: palette.secondaryText,
                linkTextColor: palette.link,
                scamColor: palette.destructive,
                accentTextColor: palette.link,
                accentControlColor: palette.link,
                fileTitleColor: palette.primaryText,
                fileDescriptionColor: palette.secondaryText,
                fileDurationColor: palette.secondaryText,
                polls: incoming.polls.withUpdated(radioButton: palette.link, radioProgress: palette.link, bar: palette.link, barIconForeground: palette.onAccent, barPositive: palette.positive, barNegative: palette.destructive)
            ),
            outgoing: outgoing.withUpdated(
                bubble: outgoingBubble,
                primaryTextColor: .white,
                secondaryTextColor: .white,
                linkTextColor: .white,
                scamColor: .white,
                accentTextColor: .white,
                accentControlColor: .white,
                fileTitleColor: .white,
                fileDescriptionColor: .white,
                fileDurationColor: .white,
                polls: outgoing.polls.withUpdated(radioButton: .white, radioProgress: .white, bar: .white, barIconForeground: outgoingFill, barPositive: .white, barNegative: .white)
            ),
            outgoingCheckColor: .white
        ),
        inputPanel: theme.chat.inputPanel.withUpdated(
            panelBackgroundColor: palette.background.withAlphaComponent(0.9),
            panelBackgroundColorNoWallpaper: palette.background,
            panelSeparatorColor: palette.separator,
            panelControlAccentColor: palette.accent,
            panelControlColor: palette.primaryText,
            inputBackgroundColor: palette.groupedBackground,
            inputStrokeColor: palette.separator,
            inputPlaceholderColor: palette.secondaryText,
            inputTextColor: palette.primaryText,
            inputControlColor: palette.secondaryText,
            actionControlFillColor: palette.accent,
            actionControlForegroundColor: palette.onAccent,
            primaryTextColor: palette.primaryText,
            secondaryTextColor: palette.secondaryText
        ),
        inputMediaPanel: theme.chat.inputMediaPanel.withUpdated(
            panelSeparatorColor: palette.separator,
            panelIconColor: palette.secondaryText,
            panelHighlightedIconBackgroundColor: selected,
            panelHighlightedIconColor: palette.accent,
            stickersBackgroundColor: palette.surface,
            stickersSectionTextColor: palette.secondaryText,
            stickersSearchBackgroundColor: palette.groupedBackground,
            stickersSearchPlaceholderColor: palette.secondaryText,
            stickersSearchPrimaryColor: palette.primaryText,
            stickersSearchControlColor: palette.secondaryText,
            gifsBackgroundColor: palette.surface,
            backgroundColor: palette.surface
        ),
        inputButtonPanel: theme.chat.inputButtonPanel.withUpdated(
            panelSeparatorColor: palette.separator,
            panelBackgroundColor: palette.background,
            buttonFillColor: palette.groupedBackground,
            buttonStrokeColor: palette.separator,
            buttonHighlightedFillColor: highlighted,
            buttonTextColor: palette.primaryText
        ),
        historyNavigation: theme.chat.historyNavigation.withUpdated(fillColor: palette.surface, strokeColor: palette.separator, foregroundColor: palette.secondaryText, badgeBackgroundColor: palette.accent, badgeTextColor: palette.onAccent)
    )
    return PresentationTheme(
        name: theme.name, index: theme.index, referenceTheme: theme.referenceTheme, overallDarkAppearance: dark,
        intro: theme.intro.withUpdated(startButtonColor: palette.accent, dotColor: palette.secondaryText.withAlphaComponent(0.35)),
        passcode: theme.passcode, rootController: root, list: list, chatList: chatList, chat: chat,
        actionSheet: theme.actionSheet.withUpdated(
            opaqueItemBackgroundColor: palette.surface,
            itemBackgroundColor: palette.surface,
            opaqueItemHighlightedBackgroundColor: highlighted,
            itemHighlightedBackgroundColor: highlighted,
            opaqueItemSeparatorColor: palette.separator,
            standardActionTextColor: palette.accent,
            destructiveActionTextColor: palette.destructive,
            primaryTextColor: palette.primaryText,
            secondaryTextColor: palette.secondaryText,
            controlAccentColor: palette.accent,
            inputBackgroundColor: palette.groupedBackground,
            inputHollowBackgroundColor: palette.groupedBackground,
            inputBorderColor: palette.separator,
            inputPlaceholderColor: palette.secondaryText,
            inputTextColor: palette.primaryText,
            inputClearButtonColor: palette.secondaryText,
            checkContentColor: palette.onAccent
        ),
        contextMenu: theme.contextMenu.withUpdated(
            backgroundColor: palette.surface,
            itemSeparatorColor: palette.separator,
            sectionSeparatorColor: palette.groupedBackground,
            itemBackgroundColor: palette.surface,
            itemHighlightedBackgroundColor: highlighted,
            primaryColor: palette.primaryText,
            secondaryColor: palette.secondaryText,
            destructiveColor: palette.destructive,
            badgeFillColor: palette.accent,
            badgeForegroundColor: palette.onAccent
        ),
        inAppNotification: theme.inAppNotification.withUpdated(
            fillColor: palette.surface,
            primaryTextColor: palette.primaryText,
            expandedNotification: theme.inAppNotification.expandedNotification.withUpdated(
                navigationBar: theme.inAppNotification.expandedNotification.navigationBar.withUpdated(
                    backgroundColor: palette.surface,
                    primaryTextColor: palette.primaryText,
                    controlColor: palette.accent,
                    separatorColor: palette.separator
                )
            )
        ),
        chart: theme.chart.withUpdated(
            labelsColor: palette.secondaryText,
            helperLinesColor: palette.separator,
            strongLinesColor: palette.secondaryText.withAlphaComponent(0.45),
            barStrongLinesColor: palette.secondaryText.withAlphaComponent(0.45),
            detailsTextColor: palette.primaryText,
            detailsArrowColor: palette.secondaryText,
            detailsViewColor: palette.surface,
            rangeViewFrameColor: palette.separator,
            rangeViewMarkerColor: palette.secondaryText
        )
    )
}
