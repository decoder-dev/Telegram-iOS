import Foundation
import UIKit
import Display
import Postbox
import TelegramUIPreferences
import TelegramCore

/// Neutral: your own messages in quiet gray bubbles.
public func neutralOutgoingBubbleColor(dark: Bool) -> UInt32 {
    return dark ? 0x2f2f2f : 0xf4f4f4
}

/// Only the bubbles are gray: the night half keeps Telegram's blue accent instead of Night's white.
private let neutralNightAccentColor = UIColor(rgb: 0x3e88f7)

private func makeDefaultNeutralPresentationTheme(dark: Bool, extendingThemeReference: PresentationThemeReference?, serviceBackgroundColor: UIColor?, preview: Bool) -> PresentationTheme {
    let reference = extendingThemeReference ?? .builtin(dark ? .neutralNight : .neutral)
    let theme: PresentationTheme
    if dark {
        theme = customizeDefaultDarkPresentationTheme(theme: makeDefaultDarkPresentationTheme(extendingThemeReference: reference, preview: preview), editing: true, title: nil, accentColor: neutralNightAccentColor, backgroundColors: [], bubbleColors: [neutralOutgoingBubbleColor(dark: true)], animateBubbleColors: false, wallpaper: .color(0x000000))
    } else {
        theme = customizeDefaultDayTheme(theme: makeDefaultDayPresentationTheme(extendingThemeReference: reference, serviceBackgroundColor: serviceBackgroundColor, day: true, preview: preview), editing: true, title: nil, accentColor: nil, outgoingAccentColor: nil, backgroundColors: [], bubbleColors: [neutralOutgoingBubbleColor(dark: false)], animateBubbleColors: false, serviceBackgroundColor: serviceBackgroundColor)
    }
    // Keep neutral fills, with readable timestamps, file details and links on both sides.
    let incoming = theme.chat.message.incoming
    let secondary = UIColor(rgb: dark ? 0xAEAFB7 : 0x64646C)
    let link = UIColor(rgb: dark ? 0x59A5FF : 0x005CBB)
    let readable = incoming.withUpdated(secondaryTextColor: secondary, linkTextColor: link, accentTextColor: link, accentControlColor: link, pendingActivityColor: secondary, fileDescriptionColor: secondary, fileDurationColor: secondary)
    let outline = UIColor(rgb: dark ? 0xA0A0A8 : 0x74747C)
    let list = theme.list.withUpdated(
        disclosureArrowColor: outline,
        itemSwitchColors: theme.list.itemSwitchColors.withUpdated(
            frameColor: outline,
            handleColor: dark ? UIColor.black : UIColor.white,
            contentColor: link
        ),
        controlSecondaryColor: outline
    )
    return neutralizedOutgoingColors(theme.withUpdated(chat: theme.chat.withUpdated(message: theme.chat.message.withUpdated(incoming: readable)), list: list))
}

/// Gives your own messages the colors the other side's have: tints derived from a gray bubble are too pale for text,
/// links and controls. The bubble itself keeps its own fill; read checks take the accent, as on Telegram's light bubbles.
func neutralizedOutgoingColors(_ theme: PresentationTheme) -> PresentationTheme {
    let message = theme.chat.message
    let incoming = message.incoming
    let outgoing = message.outgoing.withUpdated(primaryTextColor: incoming.primaryTextColor, secondaryTextColor: incoming.secondaryTextColor, linkTextColor: incoming.linkTextColor, linkHighlightColor: incoming.linkHighlightColor, scamColor: incoming.scamColor, textHighlightColor: incoming.textHighlightColor, accentTextColor: incoming.accentTextColor, accentControlColor: incoming.accentControlColor, accentControlDisabledColor: incoming.accentControlDisabledColor, mediaActiveControlColor: incoming.mediaActiveControlColor, mediaInactiveControlColor: incoming.mediaInactiveControlColor, pendingActivityColor: incoming.pendingActivityColor, fileTitleColor: incoming.fileTitleColor, fileDescriptionColor: incoming.fileDescriptionColor, fileDurationColor: incoming.fileDurationColor, mediaPlaceholderColor: incoming.mediaPlaceholderColor, polls: incoming.polls, textSelectionColor: incoming.textSelectionColor, textSelectionKnobColor: incoming.textSelectionKnobColor)
    return theme.withUpdated(chat: theme.chat.withUpdated(message: message.withUpdated(outgoing: outgoing, outgoingCheckColor: incoming.accentControlColor)))
}

public func makeDefaultPresentationTheme(reference: PresentationBuiltinThemeReference, extendingThemeReference: PresentationThemeReference? = nil, serviceBackgroundColor: UIColor?, preview: Bool = false) -> PresentationTheme {
    let theme = makeBasePresentationTheme(reference: reference, extendingThemeReference: extendingThemeReference, serviceBackgroundColor: serviceBackgroundColor, preview: preview)
    guard shouldPreserveBaseDefaults(reference: reference, hasAccent: false, hasOutgoingAccent: false, hasBubbleColors: false, hasExtendingTheme: extendingThemeReference != nil) else {
        return theme
    }
    return makeLiquidPresentationTheme(theme)
}

func makeBasePresentationTheme(reference: PresentationBuiltinThemeReference, extendingThemeReference: PresentationThemeReference? = nil, serviceBackgroundColor: UIColor?, preview: Bool = false) -> PresentationTheme {
    let theme: PresentationTheme
    switch reference {
        case .dayClassic:
            theme = makeDefaultDayPresentationTheme(extendingThemeReference: extendingThemeReference, serviceBackgroundColor: serviceBackgroundColor, day: false, preview: preview)
        case .day:
            theme = makeDefaultDayPresentationTheme(extendingThemeReference: extendingThemeReference, serviceBackgroundColor: serviceBackgroundColor, day: true, preview: preview)
        case .night:
            theme = makeDefaultDarkPresentationTheme(extendingThemeReference: extendingThemeReference, preview: preview)
        case .nightAccent:
            theme = makeDefaultDarkTintedPresentationTheme(extendingThemeReference: extendingThemeReference, preview: preview)
        case .neutral:
            theme = makeDefaultNeutralPresentationTheme(dark: false, extendingThemeReference: extendingThemeReference, serviceBackgroundColor: serviceBackgroundColor, preview: preview)
        case .neutralNight:
            theme = makeDefaultNeutralPresentationTheme(dark: true, extendingThemeReference: extendingThemeReference, serviceBackgroundColor: serviceBackgroundColor, preview: preview)
        case .bananaGramCream:
            theme = makeBananaGramTheme(dark: false)
        case .bananaGramGraphite:
            theme = makeBananaGramTheme(dark: true)
        case .bananaGramSnow:
            theme = makeBananaGramTheme(dark: false, snow: true)
        case .bananaGramHalloween:
            theme = makeBananaGramTheme(dark: true, halloween: true)
    }
    return theme
}

/// BananaGram's branded themes, built on the stock Day / Night themes so every screen the stock themes cover stays
/// covered. Cream is a warm paper surface with a dark-gold accent; Graphite is a warm charcoal surface with a banana-yellow
/// accent. Accent foregrounds are chosen for contrast (white on dark gold, near-black on yellow), and the chat screen
/// (bubbles, input bar, scroll-down button, wallpaper) uses the same palette as the lists so the app reads as one theme.
private func makeBananaGramTheme(dark: Bool, halloween: Bool = false, snow: Bool = false) -> PresentationTheme {
    let background = UIColor(rgb: halloween ? 0x05090B : snow ? 0xF0F6F6 : dark ? 0x1D1D1B : 0xF5F1E9)
    let surface = UIColor(rgb: halloween ? 0x101819 : snow ? 0xFFFFFF : dark ? 0x272624 : 0xFCF9F3)
    let raisedSurface = UIColor(rgb: halloween ? 0x1A2729 : snow ? 0xFAFDFE : dark ? 0x33312E : 0xFFFDF9)
    let foreground = UIColor(rgb: halloween ? 0xF4FAF9 : snow ? 0x10272B : dark ? 0xF3EFE8 : 0x302C28)
    let secondary = UIColor(rgb: halloween ? 0xB8CECF : snow ? 0x435A60 : dark ? 0xC1BBB0 : 0x635B51)
    let accent = UIColor(rgb: halloween ? 0xFFDA83 : snow ? 0x00624F : dark ? 0xDFC67E : 0x76501A)
    // Text and glyphs drawn on an accent fill: white on dark gold, near-black on banana yellow.
    let onAccent = UIColor(rgb: halloween ? 0x132121 : snow ? 0xFFFFFF : dark ? 0x1B1A16 : 0xFFFFFF)
    let separator = UIColor(rgb: halloween ? 0x2C3D40 : snow ? 0xD1E0E1 : dark ? 0x3A3733 : 0xE6DDCC)
    let title = halloween ? "New Year Dark" : snow ? "New Year Light" : dark ? "BananaGram Graphite" : "BananaGram Cream"
    
    // Muted honey distinguishes outgoing messages from Cream's paper wallpaper;
    // warm mineral charcoal does the same in Graphite. Keep gold primarily in controls,
    // with explicit readable outgoing semantic text and link colors below.
    let outgoingBubbleColors: [UInt32] = halloween ? [0x13463D, 0x103934] : snow ? [0xC0F0DE, 0xACE7D3] : dark ? [0x514938, 0x433D32] : [0xF4DEAE, 0xEFDAA7]
    let outgoingAccent: UIColor? = dark ? nil : UIColor(rgb: snow ? 0x004A39 : 0x6A4510)
    // Branded pattern wallpaper. Negative intensity draws the colours through the pattern on a dark base.
    let wallpaper = defaultBuiltinWallpaper(
        data: (halloween || snow) ? .halloween : .default,
        colors: halloween ? [0x06151B, 0x062C27, 0x0D222D, 0x030708] : snow ? [0xEDF8FF, 0xD8EEEA, 0xFDFDF7, 0xDCEEF6] : dark ? [0x37342E, 0x292826, 0x423E35, 0x242321] : [0xF5F0E5, 0xECE6D9, 0xF9F5ED, 0xE6DFD0],
        intensity: halloween ? -22 : snow ? 17 : dark ? -19 : 18
    )
    
    let base = dark
        ? makeDefaultDarkPresentationTheme(extendingThemeReference: nil, preview: false)
        : makeDefaultDayPresentationTheme(extendingThemeReference: nil, serviceBackgroundColor: nil, day: true, preview: false)
    let theme = customizePresentationTheme(base, editing: false, title: title, accentColor: accent, outgoingAccentColor: outgoingAccent, backgroundColors: [], bubbleColors: outgoingBubbleColors, animateBubbleColors: false, wallpaper: wallpaper)
    
    // Pressed rows, the faint chevrons and disabled text, and the field boxes: the stock Day / Night values are neutral greys
    // that sit coldly on the warm surfaces, so they are replaced rather than inherited.
    let highlighted = UIColor(rgb: halloween ? 0x213739 : snow ? 0xDFEEEE : dark ? 0x36332E : 0xF1E8D6)
    let disclosure = UIColor(rgb: halloween ? 0x95AEAF : snow ? 0x5E7778 : dark ? 0x958E83 : 0x867966)
    let disabled = UIColor(rgb: halloween ? 0x95AEAF : snow ? 0x5E7778 : dark ? 0x77726A : 0xA39C8E)
    let selectedRow = surface.mixedWith(accent, alpha: dark ? 0.16 : 0.12)
    let fieldFill = dark ? raisedSurface : UIColor(rgb: 0xFFFFFF)
    // Keep ordinary controls in the brand palette; destructive/success colours remain semantic.
    let switchTrack = UIColor(rgb: halloween ? 0x758D8F : snow ? 0x637B79 : dark ? 0x958E83 : 0x867966)
    let switchColors = theme.list.itemSwitchColors.withUpdated(frameColor: switchTrack, handleColor: onAccent, contentColor: accent)
    let disclosureActions = theme.list.itemDisclosureActions.withUpdated(
        neutral1: PresentationThemeFillForeground(fillColor: accent, foregroundColor: onAccent),
        accent: PresentationThemeFillForeground(fillColor: accent, foregroundColor: onAccent)
    )
    // Both archive gradients are light in Cream, so a dark glyph stays legible across the whole fill.
    let archiveForeground = UIColor(rgb: halloween ? 0x132121 : snow ? 0xFFFFFF : dark ? 0x1B1A16 : 0x292D32)
    let list = theme.list.withUpdated(blocksBackgroundColor: background, modalBlocksBackgroundColor: background, plainBackgroundColor: surface, modalPlainBackgroundColor: surface, itemPrimaryTextColor: foreground, itemSecondaryTextColor: secondary, itemDisabledTextColor: disabled, itemAccentColor: accent, itemPlaceholderTextColor: secondary, itemBlocksBackgroundColor: surface, itemModalBlocksBackgroundColor: surface, itemHighlightedBackgroundColor: highlighted, itemBlocksSeparatorColor: separator, itemPlainSeparatorColor: separator, disclosureArrowColor: disclosure, sectionHeaderTextColor: secondary, freeTextColor: secondary, itemSwitchColors: switchColors, itemDisclosureActions: disclosureActions, itemCheckColors: theme.list.itemCheckColors.withUpdated(fillColor: accent, foregroundColor: onAccent), controlSecondaryColor: disclosure, freeInputField: theme.list.freeInputField.withUpdated(backgroundColor: fieldFill, strokeColor: separator, placeholderColor: secondary, primaryColor: foreground, controlColor: secondary), freePlainInputField: theme.list.freePlainInputField.withUpdated(backgroundColor: fieldFill, strokeColor: separator, placeholderColor: secondary, primaryColor: foreground, controlColor: secondary), itemInputField: theme.list.itemInputField.withUpdated(backgroundColor: surface, strokeColor: surface, placeholderColor: secondary, primaryColor: foreground, controlColor: secondary))
    let searchBar = UIColor(rgb: halloween ? 0x192728 : snow ? 0xE6F0EF : dark ? 0x302E2A : 0xF0E9DB)
    let root = theme.rootController.withUpdated(
        tabBar: theme.rootController.tabBar.withUpdated(backgroundColor: surface, separatorColor: separator, iconColor: secondary, selectedIconColor: accent, textColor: secondary, selectedTextColor: accent, badgeBackgroundColor: accent, badgeStrokeColor: accent, badgeTextColor: onAccent),
        navigationBar: theme.rootController.navigationBar.withUpdated(buttonColor: accent, disabledButtonColor: disabled, primaryTextColor: foreground, secondaryTextColor: secondary, controlColor: secondary, accentTextColor: accent, blurredBackgroundColor: surface.withAlphaComponent(0.95), opaqueBackgroundColor: surface, separatorColor: separator, badgeBackgroundColor: accent, badgeStrokeColor: accent, badgeTextColor: onAccent, segmentedBackgroundColor: searchBar, segmentedForegroundColor: raisedSurface, segmentedTextColor: foreground, segmentedDividerColor: separator),
        navigationSearchBar: theme.rootController.navigationSearchBar.withUpdated(backgroundColor: surface, accentColor: accent, inputFillColor: background, inputTextColor: foreground, inputPlaceholderTextColor: secondary, inputIconColor: secondary, separatorColor: separator)
    )
    // Pinned rows are only a breath apart from ordinary ones: a visible two-tone list reads as a mistake, not a hierarchy.
    let pinnedRow = UIColor(rgb: halloween ? 0x122427 : snow ? 0xEFF8F6 : dark ? 0x2B2926 : 0xFBF6EA)
    let inactiveBadgeBackground = UIColor(rgb: halloween ? 0x395252 : snow ? 0x506868 : dark ? 0x5A564E : 0x756F62)
    let chats = theme.chatList.withUpdated(backgroundColor: surface, itemSeparatorColor: separator, itemBackgroundColor: surface, pinnedItemBackgroundColor: pinnedRow, itemHighlightedBackgroundColor: highlighted, pinnedItemHighlightedBackgroundColor: highlighted, itemSelectedBackgroundColor: selectedRow, titleColor: foreground, dateTextColor: secondary, authorNameColor: foreground, messageTextColor: secondary, messageHighlightedTextColor: foreground, checkmarkColor: accent, muteIconColor: secondary, unreadBadgeActiveBackgroundColor: accent, unreadBadgeActiveTextColor: onAccent, unreadBadgeInactiveBackgroundColor: inactiveBadgeBackground, unreadBadgeInactiveTextColor: dark ? foreground : onAccent, reactionBadgeActiveBackgroundColor: accent, pinnedBadgeColor: disclosure, pinnedSearchBarColor: searchBar, regularSearchBarColor: searchBar, sectionHeaderFillColor: background, sectionHeaderTextColor: secondary, pinnedArchiveAvatarColor: PresentationThemeArchiveAvatarColors(backgroundColors: PresentationThemeGradientColors(topColor: UIColor(rgb: halloween ? 0xFFDF96 : snow ? 0x00715C : dark ? 0xF4D66F : 0xE9B949), bottomColor: UIColor(rgb: halloween ? 0xEFB85B : snow ? 0x005344 : dark ? 0xD9B34A : 0xC08A1E)), foregroundColor: archiveForeground), unpinnedArchiveAvatarColor: PresentationThemeArchiveAvatarColors(backgroundColors: PresentationThemeGradientColors(topColor: UIColor(rgb: halloween ? 0x395252 : snow ? 0x506868 : dark ? 0x5A564E : 0xC9C3B5), bottomColor: UIColor(rgb: halloween ? 0x31494C : snow ? 0x647575 : dark ? 0x4A4740 : 0xB3AC9C)), foregroundColor: dark ? foreground : archiveForeground), storyUnseenColors: PresentationThemeGradientColors(topColor: UIColor(rgb: halloween ? 0xFFDA83 : snow ? 0x00624F : dark ? 0xF9E08A : 0xEDBE50), bottomColor: UIColor(rgb: halloween ? 0xFF7E79 : snow ? 0xC02C40 : dark ? 0xE0B84A : 0xC48A18)), storySeenColors: PresentationThemeGradientColors(topColor: UIColor(rgb: halloween ? 0x456165 : snow ? 0xA3B5B7 : dark ? 0x4F4B44 : 0xCFC9BA), bottomColor: UIColor(rgb: halloween ? 0x456165 : snow ? 0xA3B5B7 : dark ? 0x4F4B44 : 0xCFC9BA)))
    
    // Chat screen: incoming bubbles on the raised surface, the input bar on the list surface, the send button in the accent.
    let incoming = theme.chat.message.incoming
    let incomingBubble = incoming.bubble.withUpdated(
        withWallpaper: incoming.bubble.withWallpaper.withUpdated(fill: [raisedSurface], highlightedFill: raisedSurface.withMultipliedBrightnessBy(dark ? 1.15 : 0.95), stroke: dark ? UIColor(white: 1.0, alpha: 0.06) : separator.withAlphaComponent(0.6)),
        withoutWallpaper: incoming.bubble.withoutWallpaper.withUpdated(fill: [raisedSurface], highlightedFill: raisedSurface.withMultipliedBrightnessBy(dark ? 1.15 : 0.95))
    )
    let inputPanel = theme.chat.inputPanel.withUpdated(
        panelBackgroundColor: surface.withAlphaComponent(0.94),
        panelBackgroundColorNoWallpaper: surface,
        panelSeparatorColor: separator,
        panelControlAccentColor: accent,
        panelControlColor: foreground,
        inputBackgroundColor: dark ? raisedSurface : UIColor(rgb: 0xFFFFFF),
        inputStrokeColor: separator,
        inputPlaceholderColor: secondary,
        inputTextColor: foreground,
        inputControlColor: secondary,
        actionControlFillColor: accent,
        actionControlForegroundColor: onAccent,
        primaryTextColor: foreground,
        secondaryTextColor: secondary
    )
    // The sticker / emoji / GIF panel and the bot keyboard sit under the input bar, so they take the same surface.
    let mediaPanel = theme.chat.inputMediaPanel.withUpdated(
        panelSeparatorColor: separator,
        panelIconColor: secondary,
        panelHighlightedIconBackgroundColor: accent.withAlphaComponent(0.2),
        panelHighlightedIconColor: accent,
        stickersBackgroundColor: surface,
        stickersSectionTextColor: secondary,
        stickersSearchBackgroundColor: searchBar,
        stickersSearchPlaceholderColor: secondary,
        stickersSearchPrimaryColor: foreground,
        stickersSearchControlColor: secondary,
        gifsBackgroundColor: surface,
        backgroundColor: surface
    )
    let buttonPanel = theme.chat.inputButtonPanel.withUpdated(
        panelSeparatorColor: separator,
        panelBackgroundColor: surface.withAlphaComponent(0.94),
        buttonFillColor: dark ? raisedSurface : UIColor(rgb: 0xFFFFFF),
        buttonStrokeColor: separator,
        buttonHighlightedFillColor: highlighted,
        buttonTextColor: foreground
    )
    // Cream: a thin dark-gold edge keeps the outgoing bubble apart from the lightest parts of the pattern wallpaper.
    let outgoing = theme.chat.message.outgoing
    let outgoingBubble = dark ? outgoing.bubble : outgoing.bubble.withUpdated(
        withWallpaper: outgoing.bubble.withWallpaper.withUpdated(stroke: accent.withAlphaComponent(0.28))
    )
    let chat = theme.chat.withUpdated(
        message: theme.chat.message.withUpdated(
            incoming: incoming.withUpdated(bubble: incomingBubble, primaryTextColor: foreground, secondaryTextColor: secondary, linkTextColor: accent, linkHighlightColor: accent.withAlphaComponent(0.3)),
            outgoing: (halloween || snow) ? outgoing.withUpdated(bubble: outgoingBubble) : outgoing.withUpdated(bubble: outgoingBubble, primaryTextColor: foreground, secondaryTextColor: dark ? UIColor(rgb: 0xD6CBBB) : UIColor(rgb: 0x5D4D36), linkTextColor: dark ? accent : UIColor(rgb: 0x65420F), linkHighlightColor: accent.withAlphaComponent(0.25), accentTextColor: dark ? accent : UIColor(rgb: 0x65420F)),
            infoLinkTextColor: accent,
            outgoingCheckColor: (halloween || snow) ? theme.chat.message.outgoingCheckColor : (dark ? accent : UIColor(rgb: 0x65420F))
        ),
        inputPanel: inputPanel,
        inputMediaPanel: mediaPanel,
        inputButtonPanel: buttonPanel,
        historyNavigation: theme.chat.historyNavigation.withUpdated(fillColor: surface, strokeColor: separator, foregroundColor: secondary, badgeBackgroundColor: accent, badgeTextColor: onAccent)
    )
    
    // The same palette for the sheets, menus, banners and the passcode screen that appear over every other screen.
    let actionSheet = theme.actionSheet.withUpdated(opaqueItemBackgroundColor: surface, itemBackgroundColor: surface, opaqueItemHighlightedBackgroundColor: highlighted, itemHighlightedBackgroundColor: highlighted.withAlphaComponent(0.8), opaqueItemSeparatorColor: separator, standardActionTextColor: accent, disabledActionTextColor: disabled, primaryTextColor: foreground, secondaryTextColor: secondary, controlAccentColor: accent, inputBackgroundColor: searchBar, inputHollowBackgroundColor: searchBar, inputBorderColor: separator, inputPlaceholderColor: secondary, inputTextColor: foreground, inputClearButtonColor: secondary, checkContentColor: onAccent)
    let contextMenu = theme.contextMenu.withUpdated(backgroundColor: surface, itemSeparatorColor: separator, sectionSeparatorColor: background, itemBackgroundColor: surface, itemHighlightedBackgroundColor: highlighted, primaryColor: foreground, secondaryColor: secondary, badgeFillColor: accent, badgeForegroundColor: onAccent)
    let inAppNotification = theme.inAppNotification.withUpdated(
        fillColor: raisedSurface,
        primaryTextColor: foreground,
        expandedNotification: theme.inAppNotification.expandedNotification.withUpdated(
            navigationBar: theme.inAppNotification.expandedNotification.navigationBar.withUpdated(backgroundColor: surface, primaryTextColor: foreground, controlColor: accent, separatorColor: separator)
        )
    )
    // The passcode screen is a full-bleed gradient with white keys: gold for Cream, charcoal for Graphite.
    let passcode = theme.passcode.withUpdated(backgroundColors: PresentationThemeGradientColors(topColor: UIColor(rgb: halloween ? 0x074A45 : snow ? 0x006554 : dark ? 0x57524A : 0xA7761C), bottomColor: UIColor(rgb: halloween ? 0x051219 : snow ? 0x003640 : dark ? 0x2A2824 : 0x7A5200)))
    
    let chart = theme.chart.withUpdated(
        labelsColor: secondary,
        helperLinesColor: separator,
        strongLinesColor: secondary.withAlphaComponent(0.45),
        barStrongLinesColor: secondary.withAlphaComponent(0.45),
        detailsTextColor: foreground,
        detailsArrowColor: secondary,
        detailsViewColor: raisedSurface,
        rangeViewFrameColor: separator,
        rangeViewMarkerColor: secondary
    )
    let intro = theme.intro.withUpdated(startButtonColor: accent, dotColor: secondary.withAlphaComponent(0.35))
    return PresentationTheme(name: .custom(title), index: PresentationThemeReference.builtin(halloween ? .bananaGramHalloween : snow ? .bananaGramSnow : dark ? .bananaGramGraphite : .bananaGramCream).index, referenceTheme: theme.referenceTheme, overallDarkAppearance: dark, intro: intro, passcode: passcode, rootController: root, list: list, chatList: chats, chat: chat, actionSheet: actionSheet, contextMenu: contextMenu, inAppNotification: inAppNotification, chart: chart)
}

public func customizePresentationTheme(_ theme: PresentationTheme, editing: Bool, title: String? = nil, accentColor: UIColor?, outgoingAccentColor: UIColor?, backgroundColors: [UInt32], bubbleColors: [UInt32], animateBubbleColors: Bool?, wallpaper: TelegramWallpaper? = nil, baseColor: PresentationThemeBaseColor? = nil) -> PresentationTheme {
    if accentColor == nil && bubbleColors.isEmpty && backgroundColors.isEmpty && wallpaper == nil {
        return theme
    }
    switch theme.referenceTheme {
        case .day, .dayClassic, .neutral, .bananaGramCream, .bananaGramSnow:
            return customizeDefaultDayTheme(theme: theme, editing: editing, title: title, accentColor: accentColor, outgoingAccentColor: outgoingAccentColor, backgroundColors: backgroundColors, bubbleColors: bubbleColors, animateBubbleColors: animateBubbleColors ?? false, wallpaper: wallpaper, serviceBackgroundColor: nil)
        case .night, .neutralNight, .bananaGramGraphite, .bananaGramHalloween:
            return customizeDefaultDarkPresentationTheme(theme: theme, editing: editing, title: title, accentColor: accentColor, backgroundColors: backgroundColors, bubbleColors: bubbleColors, animateBubbleColors: animateBubbleColors ?? false, wallpaper: wallpaper, baseColor: baseColor)
        case .nightAccent:
            return customizeDefaultDarkTintedPresentationTheme(theme: theme, editing: editing, title: title, accentColor: accentColor, backgroundColors: backgroundColors, bubbleColors: bubbleColors, animateBubbleColors: animateBubbleColors ?? false, wallpaper: wallpaper, baseColor: baseColor)
    }
}

public func makePresentationTheme(settings: TelegramThemeSettings, title: String? = nil, serviceBackgroundColor: UIColor? = nil) -> PresentationTheme? {
    let defaultTheme = makeBasePresentationTheme(reference: PresentationBuiltinThemeReference(baseTheme: settings.baseTheme), extendingThemeReference: nil, serviceBackgroundColor: serviceBackgroundColor, preview: false)
    return customizePresentationTheme(defaultTheme, editing: true, title: title, accentColor: UIColor(argb: settings.accentColor), outgoingAccentColor: settings.outgoingAccentColor.flatMap { UIColor(argb: $0) }, backgroundColors: [], bubbleColors: settings.messageColors, animateBubbleColors: settings.animateMessageColors, wallpaper: settings.wallpaper)
}

public func makePresentationTheme(cloudTheme: TelegramTheme, dark: Bool = false) -> PresentationTheme? {
    let settings: TelegramThemeSettings?
    if let exactSettings = cloudTheme.settings?.first(where: { dark ? ($0.baseTheme == .night || $0.baseTheme == .tinted) : ($0.baseTheme == .classic || $0.baseTheme == .day) }) {
        settings = exactSettings
    } else if let firstSettings = cloudTheme.settings?.first {
        settings = firstSettings
    } else {
        settings = nil
    }
    guard let settings else {
        return nil
    }
    let defaultTheme = makeBasePresentationTheme(reference: PresentationBuiltinThemeReference(baseTheme: settings.baseTheme), extendingThemeReference: .cloud(PresentationCloudTheme(theme: cloudTheme, resolvedWallpaper: nil, creatorAccountId: nil)), serviceBackgroundColor: nil, preview: false)
    return customizePresentationTheme(defaultTheme, editing: true, accentColor: UIColor(argb: settings.accentColor), outgoingAccentColor: settings.outgoingAccentColor.flatMap { UIColor(argb: $0) }, backgroundColors: [], bubbleColors: settings.messageColors, animateBubbleColors: settings.animateMessageColors, wallpaper: settings.wallpaper)
}

public func makePresentationTheme(chatTheme: ChatTheme, dark: Bool = false) -> PresentationTheme? {
    guard case let .gift(_, themeSettings) = chatTheme else {
        return nil
    }
    let settings: TelegramThemeSettings?
    if let exactSettings = themeSettings.first(where: { dark ? ($0.baseTheme == .night || $0.baseTheme == .tinted) : ($0.baseTheme == .classic || $0.baseTheme == .day) }) {
        settings = exactSettings
    } else if let firstSettings = themeSettings.first {
        settings = firstSettings
    } else {
        settings = nil
    }
    guard let settings else {
        return nil
    }
    let defaultTheme = makeBasePresentationTheme(reference: PresentationBuiltinThemeReference(baseTheme: settings.baseTheme), serviceBackgroundColor: nil, preview: false)
    let theme = customizePresentationTheme(defaultTheme, editing: false, accentColor: UIColor(rgb: settings.accentColor), outgoingAccentColor: settings.outgoingAccentColor.flatMap { UIColor(rgb: $0) }, backgroundColors: [], bubbleColors: settings.messageColors, animateBubbleColors: settings.animateMessageColors, wallpaper: settings.wallpaper)
    if case let .gift(starGiftValue, _) = chatTheme {
        theme.starGift = starGiftValue
    }
    return theme
}

public func makePresentationTheme(cloudTheme: TelegramTheme, baseTheme: TelegramBaseTheme? = nil) -> PresentationTheme? {
    let settings: TelegramThemeSettings?
    if let exactSettings = cloudTheme.settings?.first(where: { $0.baseTheme == baseTheme }) {
        settings = exactSettings
    } else if let firstSettings = cloudTheme.settings?.first {
        settings = firstSettings
    } else {
        settings = nil
    }
    guard let settings = settings else {
        return nil
    }
    let defaultTheme = makeBasePresentationTheme(reference: PresentationBuiltinThemeReference(baseTheme: settings.baseTheme), extendingThemeReference: nil, serviceBackgroundColor: nil, preview: false)
    return customizePresentationTheme(defaultTheme, editing: true, accentColor: UIColor(argb: settings.accentColor), outgoingAccentColor: settings.outgoingAccentColor.flatMap { UIColor(argb: $0) }, backgroundColors: [], bubbleColors: settings.messageColors, animateBubbleColors: settings.animateMessageColors, wallpaper: settings.wallpaper)
}

func shouldPreserveBaseDefaults(reference: PresentationBuiltinThemeReference, hasAccent: Bool, hasOutgoingAccent: Bool, hasBubbleColors: Bool, hasExtendingTheme: Bool = false) -> Bool {
    guard !hasAccent, !hasOutgoingAccent, !hasBubbleColors, !hasExtendingTheme else {
        return false
    }
    switch reference {
    case .dayClassic, .day, .night:
        return true
    default:
        return false
    }
}

public func makePresentationTheme(mediaBox: MediaBox, themeReference: PresentationThemeReference, baseTheme: TelegramBaseTheme? = nil, extendingThemeReference: PresentationThemeReference? = nil, accentColor: UIColor? = nil, outgoingAccentColor: UIColor? = nil, backgroundColors: [UInt32] = [], bubbleColors: [UInt32] = [], animateBubbleColors: Bool? = nil, wallpaper: TelegramWallpaper? = nil, baseColor: PresentationThemeBaseColor? = nil, serviceBackgroundColor: UIColor? = nil, preview: Bool = false) -> PresentationTheme? {
    var accentColor = accentColor
    if accentColor == .clear {
        accentColor = nil
    }
    let theme: PresentationTheme
    switch themeReference {
        case let .builtin(reference):
            let defaultTheme = makeDefaultPresentationTheme(reference: reference, extendingThemeReference: extendingThemeReference, serviceBackgroundColor: serviceBackgroundColor, preview: preview)
            let preserveDefaults = shouldPreserveBaseDefaults(reference: reference, hasAccent: accentColor != nil, hasOutgoingAccent: outgoingAccentColor != nil, hasBubbleColors: !bubbleColors.isEmpty, hasExtendingTheme: extendingThemeReference != nil)
            let customizedTheme = customizePresentationTheme(defaultTheme, editing: !preserveDefaults, accentColor: accentColor, outgoingAccentColor: outgoingAccentColor, backgroundColors: backgroundColors, bubbleColors: bubbleColors, animateBubbleColors: animateBubbleColors, wallpaper: wallpaper, baseColor: baseColor)
            theme = preserveDefaults ? makeLiquidPresentationTheme(customizedTheme, updateWallpaper: false) : customizedTheme
        case let .local(info):
            if let path = mediaBox.completedResourcePath(info.resource), let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedRead), let loadedTheme = makePresentationTheme(data: data, themeReference: themeReference, resolvedWallpaper: info.resolvedWallpaper) {
                theme = customizePresentationTheme(loadedTheme, editing: false, accentColor: accentColor, outgoingAccentColor: outgoingAccentColor, backgroundColors: backgroundColors, bubbleColors: bubbleColors, animateBubbleColors: animateBubbleColors, wallpaper: wallpaper)
            } else {
                return nil
            }
        case let .cloud(info):
            let settings: TelegramThemeSettings?
            if let exactSettings = info.theme.settings?.first(where: { $0.baseTheme == baseTheme }) {
                settings = exactSettings
            } else if let firstSettings = info.theme.settings?.first {
                settings = firstSettings
            } else {
                settings = nil
            }
            if let settings = settings {
                if let loadedTheme = makePresentationTheme(mediaBox: mediaBox, themeReference: .builtin(PresentationBuiltinThemeReference(baseTheme: settings.baseTheme)), extendingThemeReference: themeReference, accentColor: accentColor ?? UIColor(argb: settings.accentColor), outgoingAccentColor: outgoingAccentColor ?? settings.outgoingAccentColor.flatMap { UIColor(argb: $0) }, backgroundColors: [], bubbleColors: bubbleColors.isEmpty ? settings.messageColors : bubbleColors, animateBubbleColors: animateBubbleColors ?? settings.animateMessageColors, wallpaper: wallpaper ?? settings.wallpaper, serviceBackgroundColor: serviceBackgroundColor, preview: preview) {
                    theme = loadedTheme
                } else {
                    return nil
                }
            } else if let file = info.theme.file, let path = mediaBox.completedResourcePath(file.resource), let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedRead), let loadedTheme = makePresentationTheme(data: data, themeReference: themeReference, resolvedWallpaper: info.resolvedWallpaper) {
                theme = customizePresentationTheme(loadedTheme, editing: false, accentColor: accentColor, outgoingAccentColor: outgoingAccentColor, backgroundColors: backgroundColors, bubbleColors: bubbleColors, animateBubbleColors: animateBubbleColors, wallpaper: wallpaper)
            } else {
                return nil
            }
    }
    return theme
}

public extension PresentationTheme {
    /// Which BananaGram theme this is, if any. `referenceTheme` can't say: both are built on the stock Day / Night themes and
    /// keep their `referenceTheme`, so code that switches on it sees plain Day or Night and, with the yellow accent, an
    /// unknown custom theme. The theme's index is the only thing that identifies it.
    var bananaGramReference: PresentationBuiltinThemeReference? {
        if self.index == PresentationThemeReference.builtin(.bananaGramSnow).index {
            return .bananaGramSnow
        } else if self.index == PresentationThemeReference.builtin(.bananaGramCream).index {
            return .bananaGramCream
        } else if self.index == PresentationThemeReference.builtin(.bananaGramGraphite).index {
            return .bananaGramGraphite
        } else if self.index == PresentationThemeReference.builtin(.bananaGramHalloween).index {
            return .bananaGramHalloween
        } else {
            return nil
        }
    }
}

public struct ChatLookThemeResources {
    let mediaBox: MediaBox

    public init(mediaBox: MediaBox) {
        self.mediaBox = mediaBox
    }
}

public func makeBubblelessPresentationTheme(mediaBox: MediaBox, themeSettings: PresentationThemeSettings, autoNightModeTriggered: Bool) -> PresentationTheme {
    let reference: PresentationThemeReference
    var preferredBaseTheme: TelegramBaseTheme?
    if autoNightModeTriggered {
        reference = themeSettings.currentModeAutomaticThemeSwitchSetting.theme
        if let baseTheme = themeSettings.themePreferredBaseTheme[reference.index], [.night, .tinted].contains(baseTheme) {
            preferredBaseTheme = baseTheme
        } else {
            preferredBaseTheme = .night
        }
    } else {
        reference = themeSettings.currentModeTheme
        if let baseTheme = themeSettings.themePreferredBaseTheme[reference.index], [.classic, .day].contains(baseTheme) {
            preferredBaseTheme = baseTheme
        }
    }

    let storedColors = themeSettings.themeSpecificAccentColors[reference.index]
    var colors = storedColors
    // As with bubbles, Night at night without colours of its own takes Telegram's blue.
    if autoNightModeTriggered && reference == .builtin(.night) && colors == nil {
        colors = PresentationThemeAccentColor(baseColor: .blue)
    }
    if let current = colors, current.baseColor == .theme {
        colors = nil
    }

    // Outgoing bubbles: the theme's own bubble colours; a builtin theme without colours of its own is light green
    // rather than the colour its wallpaper was made for; Neutral keeps its gray.
    let bubbleColors: [UInt32]
    var wallpaper = colors?.wallpaper
    if let colors, !colors.customBubbleColors.isEmpty {
        bubbleColors = colors.customBubbleColors
    } else if case let .builtin(builtin) = reference, !builtin.isNeutral, storedColors == nil || storedColors?.baseColor == .theme {
        bubbleColors = bubblelessDefaultOutgoingBubbleColors(dark: builtin == .night || builtin == .nightAccent)
        wallpaper = nil
    } else {
        bubbleColors = []
    }

    // The recolouring replaces every service colour the plain page shows, so no service colour is derived from a
    // wallpaper here.
    let theme = makePresentationTheme(mediaBox: mediaBox, themeReference: reference, baseTheme: preferredBaseTheme, accentColor: colors?.colorFor(baseTheme: preferredBaseTheme ?? .day), bubbleColors: bubbleColors, wallpaper: wallpaper, baseColor: colors?.baseColor, serviceBackgroundColor: nil) ?? defaultPresentationTheme
    return bubblelessPresentationTheme(theme)
}
