import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AlertUI
import PresentationDataUtils
import MediaResources
import WallpaperResources

import AccountContext
import AlertComponent
import ContextUI
import UndoUI
import PremiumUI
import PeerNameColorScreen
import ThemeCarouselItem
import ThemeAccentColorScreen
import WallpaperGridScreen
import PeerNameColorItem
import DeviceModel

// Keep the palette value in the entry so edits to an inactive theme invalidate its row.
private struct ThemeSwatch: Equatable {
    let background: UInt32
    let incoming: UInt32
    let outgoing: [UInt32]

    func image() -> UIImage? {
        return generateImage(CGSize(width: 32, height: 32), rotatedContext: { [self] size, context in
            context.clear(CGRect(origin: .zero, size: size))
            func shape(_ rect: CGRect, _ radius: CGFloat, _ colors: [UInt32]) {
                guard let first = colors.first else { return }
                let path = UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath
                context.saveGState()
                context.addPath(path)
                context.clip()
                if colors.count > 1, let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map { UIColor(rgb: $0).cgColor } as CFArray, locations: nil) {
                    context.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.midY), end: CGPoint(x: rect.maxX, y: rect.midY), options: [])
                } else {
                    context.setFillColor(UIColor(rgb: first).cgColor)
                    context.fill(rect)
                }
                context.restoreGState()
                let brightness = 299 * Int((first >> 16) & 255) + 587 * Int((first >> 8) & 255) + 114 * Int(first & 255)
                let edge: UIColor = brightness > 150000 ? .black : .white
                context.setStrokeColor(edge.withAlphaComponent(0.20).cgColor)
                context.setLineWidth(0.5)
                context.addPath(path)
                context.strokePath()
            }
            shape(CGRect(x: 0.5, y: 0.5, width: 31, height: 31), 9, [self.background])
            shape(CGRect(x: 4, y: 7, width: 17, height: 8), 4, [self.incoming])
            shape(CGRect(x: 12, y: 17, width: 16, height: 8), 4, self.outgoing)
        })
    }
}

private let themeSwatches: [PresentationBuiltinThemeReference: ThemeSwatch] = {
    let colors: [(PresentationBuiltinThemeReference, UInt32, UInt32, UInt32)] = [
        (.dayClassic, 0x9aca92, 0xffffff, 0x00836a),
        (.day, 0xeff3fa, 0xffffff, 0x007aff),
        (.night, 0x060608, 0x28282a, 0x0065cc),
        (.nightAccent, 0x15202b, 0x263645, 0x356a9e),
        (.neutral, 0xffffff, 0xe9e9eb, 0xf4f4f4),
        (.neutralNight, 0x000000, 0x1d1d1f, 0x333333),
        (.bananaGramCream, 0xece6d9, 0xfffdf9, 0xf4deae),
        (.bananaGramGraphite, 0x292826, 0x33312e, 0x514938),
        (.bananaGramSnow, 0xd7eff4, 0xffffff, 0xa7e8d6),
        (.bananaGramHalloween, 0x050b0c, 0x1b292b, 0x0d433f)
    ]
    return Dictionary(uniqueKeysWithValues: colors.map {
        ($0.0, ThemeSwatch(background: $0.1, incoming: $0.2, outgoing: [$0.3]))
    })
}()

private let defaultSwatchImages = themeSwatches.compactMapValues { $0.image() }

private final class ThemeSettingsControllerArguments {
    let context: AccountContext
    let selectTheme: (PresentationThemeReference) -> Void
    let openStudio: () -> Void
    let openThemeSettings: () -> Void
    let openWallpaperSettings: () -> Void
    let openNameColorSettings: () -> Void
    let selectAccentColor: (PresentationThemeAccentColor?) -> Void
    let openAccentColorPicker: (PresentationThemeReference, Bool) -> Void
    let openTextSize: () -> Void
    let openBubbleSettings: () -> Void
    let openPowerSavingSettings: () -> Void
    let openStickersAndEmoji: () -> Void
    let toggleSendWithCmdEnter: (Bool) -> Void
    let toggleShowNextMediaOnTap: (Bool) -> Void
    let toggleUseRecentEmojiInReactions: (Bool) -> Void
    let selectAppIcon: (PresentationAppIcon) -> Void
    let editTheme: (PresentationCloudTheme) -> Void
    let themeContextAction: (Bool, PresentationThemeReference, ASDisplayNode, ContextGesture?) -> Void
    let colorContextAction: (Bool, PresentationThemeReference, ThemeSettingsColorOption?, ASDisplayNode, ContextGesture?) -> Void
    
    init(
        context: AccountContext,
        selectTheme: @escaping (PresentationThemeReference) -> Void,
        openStudio: @escaping () -> Void,
        openThemeSettings: @escaping () -> Void,
        openWallpaperSettings: @escaping () -> Void,
        openNameColorSettings: @escaping () -> Void,
        selectAccentColor: @escaping (PresentationThemeAccentColor?) -> Void,
        openAccentColorPicker: @escaping (PresentationThemeReference, Bool) -> Void,
        openTextSize: @escaping () -> Void,
        openBubbleSettings: @escaping () -> Void,
        openPowerSavingSettings: @escaping () -> Void,
        openStickersAndEmoji: @escaping () -> Void,
        toggleSendWithCmdEnter: @escaping (Bool) -> Void,
        toggleShowNextMediaOnTap: @escaping (Bool) -> Void,
        toggleUseRecentEmojiInReactions: @escaping (Bool) -> Void,
        selectAppIcon: @escaping (PresentationAppIcon) -> Void,
        editTheme: @escaping (PresentationCloudTheme) -> Void,
        themeContextAction: @escaping (Bool, PresentationThemeReference, ASDisplayNode, ContextGesture?) -> Void,
        colorContextAction: @escaping (Bool, PresentationThemeReference, ThemeSettingsColorOption?, ASDisplayNode, ContextGesture?) -> Void
    ) {
        self.context = context
        self.selectTheme = selectTheme
        self.openStudio = openStudio
        self.openThemeSettings = openThemeSettings
        self.openWallpaperSettings = openWallpaperSettings
        self.openNameColorSettings = openNameColorSettings
        self.selectAccentColor = selectAccentColor
        self.openAccentColorPicker = openAccentColorPicker
        self.openTextSize = openTextSize
        self.openBubbleSettings = openBubbleSettings
        self.openPowerSavingSettings = openPowerSavingSettings
        self.openStickersAndEmoji = openStickersAndEmoji
        self.toggleSendWithCmdEnter = toggleSendWithCmdEnter
        self.toggleShowNextMediaOnTap = toggleShowNextMediaOnTap
        self.toggleUseRecentEmojiInReactions = toggleUseRecentEmojiInReactions
        self.selectAppIcon = selectAppIcon
        self.editTheme = editTheme
        self.themeContextAction = themeContextAction
        self.colorContextAction = colorContextAction
    }
}

private enum ThemeSettingsControllerSection: Int32 {
    case chatPreview
    case palettes
    case brandPalettes
    case chatOptions
    case nightMode
    case message
    case icon
    case powerSaving
    case other
}

public enum ThemeSettingsEntryTag: ItemListItemTag {
    case fontSize
    case theme
    case tint
    case accentColor
    case icon
    case powerSaving
    case stickersAndEmoji
    case animations
    case sendWithCmdEnter
    case tapForNextMedia
    case useRecentEmojiInReactions
    case nightMode
    case edit
    
    public func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? ThemeSettingsEntryTag, self == other {
            return true
        } else {
            return false
        }
    }
}

private enum ThemeSettingsControllerEntry: ItemListNodeEntry {
    case studio(PresentationTheme, String)
    case themeButton(PresentationTheme, PresentationThemeReference, String, Bool, ThemeSwatch?)
    case themeListHeader(PresentationTheme, String)
    case chatPreview(PresentationTheme, TelegramWallpaper, PresentationFontSize, PresentationChatBubbleCorners, PresentationStrings, PresentationDateTimeFormat, PresentationPersonNameOrder, [ChatPreviewMessageItem])
    case chatTheme(PresentationTheme, String)
    case wallpaper(PresentationTheme, String)
    case nameColor(PresentationTheme, String, String, PeerNameColors.Colors?, PeerNameColors.Colors?)
    case textSize(PresentationTheme, String, String)
    case bubbleSettings(PresentationTheme, String, String)
    case iconHeader(PresentationTheme, String)
    case iconItem(PresentationTheme, PresentationStrings, [PresentationAppIcon], Bool, String?)
    case powerSaving
    case stickersAndEmoji
    case otherHeader(PresentationTheme, String)
    case sendWithCmdEnter(PresentationTheme, String, Bool)
    case showNextMediaOnTap(PresentationTheme, String, Bool)
    case showNextMediaOnTapInfo(PresentationTheme, String)
    case useRecentEmojiInReactions(PresentationTheme, String, Bool)
    case useRecentEmojiInReactionsInfo(PresentationTheme, String)
    
    var section: ItemListSectionId {
        switch self {
            case .studio:
                return -1
            case .themeButton(_, .builtin(.bananaGramCream), _, _, _),
                 .themeButton(_, .builtin(.bananaGramGraphite), _, _, _),
                 .themeButton(_, .builtin(.bananaGramSnow), _, _, _),
                 .themeButton(_, .builtin(.bananaGramHalloween), _, _, _),
                 .themeListHeader:
                return ThemeSettingsControllerSection.brandPalettes.rawValue
            case .themeButton:
                return ThemeSettingsControllerSection.palettes.rawValue
            case .chatTheme, .wallpaper, .nameColor:
                return ThemeSettingsControllerSection.chatOptions.rawValue
            case .chatPreview:
                return ThemeSettingsControllerSection.chatPreview.rawValue
            case .textSize, .bubbleSettings:
                return ThemeSettingsControllerSection.message.rawValue
            case .iconHeader, .iconItem:
                return ThemeSettingsControllerSection.icon.rawValue
            case .powerSaving, .stickersAndEmoji:
                return ThemeSettingsControllerSection.message.rawValue
            case .otherHeader, .sendWithCmdEnter, .showNextMediaOnTap, .showNextMediaOnTapInfo, .useRecentEmojiInReactions, .useRecentEmojiInReactionsInfo:
                return ThemeSettingsControllerSection.other.rawValue
        }
    }
    
    var stableId: Int32 {
        switch self {
        case .studio: return -14
        case let .themeButton(_, reference, _, _, _):
            switch reference {
            case .builtin(.dayClassic): return -11
            case .builtin(.day): return -10
            case .builtin(.night): return -9
            case .builtin(.nightAccent): return -8
            case .builtin(.neutral): return -7
            case .builtin(.neutralNight): return -6
            case .builtin(.bananaGramCream): return -4
            case .builtin(.bananaGramGraphite): return -3
            case .builtin(.bananaGramSnow): return -2
            case .builtin(.bananaGramHalloween): return -1
            case .local, .cloud: return -12
            }
        case .themeListHeader:
            return -5
        case .chatPreview:
            return -13
        case .chatTheme:
            return 3
        case .wallpaper:
            return 4
        case .nameColor:
            return 5
        case .textSize:
            return 9
        case .bubbleSettings:
            return 10
        case .powerSaving:
            return 11
        case .stickersAndEmoji:
            return 12
        case .iconHeader:
            return 13
        case .iconItem:
            return 14
        case .otherHeader:
            return 15
        case .sendWithCmdEnter:
            return 16
        case .showNextMediaOnTap:
            return 17
        case .showNextMediaOnTapInfo:
            return 18
        case .useRecentEmojiInReactions:
            return 19
        case .useRecentEmojiInReactionsInfo:
            return 20
        }
    }
    
    static func ==(lhs: ThemeSettingsControllerEntry, rhs: ThemeSettingsControllerEntry) -> Bool {
        switch lhs {
            case let .studio(theme, title):
                if case let .studio(otherTheme, otherTitle) = rhs { return theme === otherTheme && title == otherTitle }; return false
            case let .themeButton(theme, reference, text, selected, swatch):
                if case let .themeButton(otherTheme, otherReference, otherText, otherSelected, otherSwatch) = rhs { return theme === otherTheme && reference == otherReference && text == otherText && selected == otherSelected && swatch == otherSwatch }
                return false
            case let .chatPreview(lhsTheme, lhsWallpaper, lhsFontSize, lhsChatBubbleCorners, lhsStrings, lhsTimeFormat, lhsNameOrder, lhsItems):
                if case let .chatPreview(rhsTheme, rhsWallpaper, rhsFontSize, rhsChatBubbleCorners, rhsStrings, rhsTimeFormat, rhsNameOrder, rhsItems) = rhs, lhsTheme === rhsTheme, lhsWallpaper == rhsWallpaper, lhsFontSize == rhsFontSize, lhsChatBubbleCorners == rhsChatBubbleCorners, lhsStrings === rhsStrings, lhsTimeFormat == rhsTimeFormat, lhsNameOrder == rhsNameOrder, lhsItems == rhsItems {
                    return true
                } else {
                    return false
                }
            case let .chatTheme(lhsTheme, lhsText):
                if case let .chatTheme(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .wallpaper(lhsTheme, lhsText):
                if case let .wallpaper(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .nameColor(lhsTheme, lhsText, lhsName, lhsNameColor, lhsProfileColor):
                if case let .nameColor(rhsTheme, rhsText, rhsName, rhsNameColor, rhsProfileColor) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsName == rhsName, lhsNameColor == rhsNameColor, lhsProfileColor == rhsProfileColor {
                    return true
                } else {
                    return false
                }
            case let .textSize(lhsTheme, lhsText, lhsValue):
                if case let .textSize(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .bubbleSettings(lhsTheme, lhsText, lhsValue):
                if case let .bubbleSettings(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .themeListHeader(lhsTheme, lhsText):
                if case let .themeListHeader(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .iconHeader(lhsTheme, lhsText):
                if case let .iconHeader(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .iconItem(lhsTheme, lhsStrings, lhsIcons, lhsIsPremium, lhsValue):
                if case let .iconItem(rhsTheme, rhsStrings, rhsIcons, rhsIsPremium, rhsValue) = rhs, lhsTheme === rhsTheme, lhsStrings === rhsStrings, lhsIcons == rhsIcons, lhsIsPremium == rhsIsPremium, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case .powerSaving:
                if case .powerSaving = rhs {
                    return true
                } else {
                    return false
                }
            case .stickersAndEmoji:
                if case .stickersAndEmoji = rhs {
                    return true
                } else {
                    return false
                }
            case let .otherHeader(lhsTheme, lhsText):
                if case let .otherHeader(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .sendWithCmdEnter(lhsTheme, lhsTitle, lhsValue):
                if case let .sendWithCmdEnter(rhsTheme, rhsTitle, rhsValue) = rhs, lhsTheme === rhsTheme, lhsTitle == rhsTitle, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .showNextMediaOnTap(lhsTheme, lhsTitle, lhsValue):
                if case let .showNextMediaOnTap(rhsTheme, rhsTitle, rhsValue) = rhs, lhsTheme === rhsTheme, lhsTitle == rhsTitle, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .useRecentEmojiInReactions(lhsTheme, lhsTitle, lhsValue):
                if case let .useRecentEmojiInReactions(rhsTheme, rhsTitle, rhsValue) = rhs, lhsTheme === rhsTheme, lhsTitle == rhsTitle, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .useRecentEmojiInReactionsInfo(lhsTheme, lhsText):
                if case let .useRecentEmojiInReactionsInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .showNextMediaOnTapInfo(lhsTheme, lhsText):
                if case let .showNextMediaOnTapInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
        }
    }
    
    static func <(lhs: ThemeSettingsControllerEntry, rhs: ThemeSettingsControllerEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }
    
    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! ThemeSettingsControllerArguments
        switch self {
            case let .studio(_, title):
                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: "", sectionId: self.section, style: .blocks, action: arguments.openStudio)
            case let .themeButton(_, reference, text, selected, swatch):
                let icon: UIImage?
                if case let .builtin(builtin) = reference, swatch == themeSwatches[builtin] {
                    icon = defaultSwatchImages[builtin]
                } else {
                    icon = swatch?.image()
                }
                return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, icon: icon, title: text, style: .right, checked: selected, accessibilityIdentifier: selected ? "theme.selected" : "theme.option", zeroSeparatorInsets: false, sectionId: self.section, action: {
                    if case .builtin = reference {
                        arguments.selectTheme(reference)
                    } else {
                        arguments.openThemeSettings()
                    }
                })
            case let .chatPreview(theme, wallpaper, fontSize, chatBubbleCorners, strings, dateTimeFormat, nameDisplayOrder, items):
                return ThemeSettingsChatPreviewItem(context: arguments.context, systemStyle: .glass, theme: theme, componentTheme: theme, strings: strings, sectionId: self.section, fontSize: fontSize, chatBubbleCorners: chatBubbleCorners, wallpaper: wallpaper, dateTimeFormat: dateTimeFormat, nameDisplayOrder: nameDisplayOrder, messageItems: items)
            case let .chatTheme(_, text):
                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: text, label: "", sectionId: self.section, style: .blocks, action: {
                    arguments.openThemeSettings()
                })
            case let .wallpaper(_, text):
                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: text, label: "", sectionId: self.section, style: .blocks, action: {
                    arguments.openWallpaperSettings()
                })
            case let .nameColor(_, text, _, nameColor, profileColor):
                var colors: [PeerNameColors.Colors] = []
                if let nameColor {
                    colors.append(nameColor)
                }
                if let profileColor {
                    colors.append(profileColor)
                }
            
                let colorImage = generateSettingsMenuPeerColorsLabelIcon(colors: colors)
            
                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: text, label: "", labelStyle: .image(image: colorImage, size: colorImage.size), sectionId: self.section, style: .blocks, action: {
                    arguments.openNameColorSettings()
                })
            case let .textSize(_, text, value):
                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: nil, title: text, label: value, labelStyle: .text, sectionId: self.section, style: .blocks, disclosureStyle: .arrow, action: {
                    arguments.openTextSize()
                })
            case let .bubbleSettings(_, text, value):
                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: nil, title: text, label: value, labelStyle: .text, sectionId: self.section, style: .blocks, disclosureStyle: .arrow, action: {
                    arguments.openBubbleSettings()
                })
            case let .themeListHeader(_, text):
                return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
            case let .iconHeader(_, text):
                return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
            case let .iconItem(theme, strings, icons, isPremium, value):
                return ThemeSettingsAppIconItem(theme: theme, strings: strings, listFontSize: 17.0, systemStyle: .glass, sectionId: self.section, icons: icons, isPremium: isPremium, currentIconName: value, updated: { icon in
                    arguments.selectAppIcon(icon)
                }, tag: ThemeSettingsEntryTag.icon)
            case .powerSaving:
                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: nil, title: presentationData.strings.AppearanceSettings_Animations, label: "", labelStyle: .text, sectionId: self.section, style: .blocks, disclosureStyle: .arrow, action: {
                    arguments.openPowerSavingSettings()
                })
            case .stickersAndEmoji:
                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: nil, title: presentationData.strings.ChatSettings_StickersAndReactions, label: "", labelStyle: .text, sectionId: self.section, style: .blocks, disclosureStyle: .arrow, action: {
                    arguments.openStickersAndEmoji()
                })
            case let .otherHeader(_, text):
                return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
            case let .sendWithCmdEnter(_, title, value):
                return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                    arguments.toggleSendWithCmdEnter(value)
                }, tag: ThemeSettingsEntryTag.sendWithCmdEnter)
            case let .showNextMediaOnTap(_, title, value):
                return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                    arguments.toggleShowNextMediaOnTap(value)
                }, tag: ThemeSettingsEntryTag.tapForNextMedia)
            case let .showNextMediaOnTapInfo(_, text):
                return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
            case let .useRecentEmojiInReactions(_, title, value):
                return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                    arguments.toggleUseRecentEmojiInReactions(value)
                }, tag: ThemeSettingsEntryTag.useRecentEmojiInReactions)
            case let .useRecentEmojiInReactionsInfo(_, text):
                return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

private func themeSettingsControllerEntries(
    presentationData: PresentationData,
    presentationThemeSettings: PresentationThemeSettings,
    chatSettings: ChatSettings,
    mediaSettings: MediaDisplaySettings,
    availableAppIcons: [PresentationAppIcon],
    currentAppIconName: String?,
    accountPeer: EnginePeer?,
    nameColors: PeerNameColors
) -> [ThemeSettingsControllerEntry] {
    var entries: [ThemeSettingsControllerEntry] = []
    
    let strings = presentationData.strings
    
    let nameColor: PeerColor
    let profileColor: PeerNameColor?
    var authorName = presentationData.strings.Appearance_PreviewReplyAuthor
    if let accountPeer {
        nameColor = accountPeer.nameColor ?? .preset(.blue)
        if accountPeer.hasCustomNameColor {
            authorName = accountPeer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder)
        }
        profileColor = accountPeer.effectiveProfileColor
    } else {
        nameColor = .preset(.blue)
        profileColor = nil
    }
    
    entries.append(.studio(presentationData.theme, "Banana Studio"))
    entries.append(.chatPreview(presentationData.theme, presentationData.chatWallpaper, presentationData.chatFontSize, presentationData.chatBubbleCorners, presentationData.strings, presentationData.dateTimeFormat, presentationData.nameDisplayOrder, [ChatPreviewMessageItem(outgoing: false, reply: (authorName, presentationData.strings.Appearance_PreviewReplyText), text: presentationData.strings.Appearance_PreviewIncomingText, nameColor: nameColor, backgroundEmojiId: accountPeer?.backgroundEmojiId), ChatPreviewMessageItem(outgoing: true, reply: nil, text: presentationData.strings.Appearance_PreviewOutgoingText, nameColor: .preset(.blue), backgroundEmojiId: nil)]))

    let russianThemeNames = strings.primaryComponent.languageCode.lowercased().hasPrefix("ru")
    let themeButtons: [(PresentationBuiltinThemeReference, String)] = [
        (.dayClassic, russianThemeNames ? "Классика" : "Classic"),
        (.day, russianThemeNames ? "Белая" : "Classic White"),
        (.night, russianThemeNames ? "Чёрная" : "Classic Black"),
        (.nightAccent, russianThemeNames ? "Цветная" : "Tinted"),
        (.neutral, russianThemeNames ? "Нейтральная светлая" : "Neutral Light"),
        (.neutralNight, russianThemeNames ? "Нейтральная тёмная" : "Neutral Dark"),
        (.bananaGramCream, "BananaGram Cream"),
        (.bananaGramGraphite, "BananaGram Graphite"),
        (.bananaGramSnow, russianThemeNames ? "Новый год · Светлая" : "New Year Light"),
        (.bananaGramHalloween, russianThemeNames ? "Новый год · Тёмная" : "New Year Dark")
    ]
    let rendered = presentationData.theme
    let wallpaper = presentationData.chatWallpaper
    let message = rendered.chat.message
    let incoming = wallpaper.hasWallpaper ? message.incoming.bubble.withWallpaper.fill : message.incoming.bubble.withoutWallpaper.fill
    let outgoing = wallpaper.hasWallpaper ? message.outgoing.bubble.withWallpaper.fill : message.outgoing.bubble.withoutWallpaper.fill
    func activeSwatch(_ fallback: ThemeSwatch?) -> ThemeSwatch {
        let background: UInt32
        if case let .color(color) = wallpaper {
            background = color
        } else {
            background = fallback?.background ?? rendered.list.blocksBackgroundColor.rgb
        }
        return ThemeSwatch(background: background, incoming: incoming.first?.rgb ?? rendered.list.itemBlocksBackgroundColor.rgb, outgoing: outgoing.isEmpty ? [rendered.list.itemAccentColor.rgb] : outgoing.map { $0.rgb })
    }
    let activeReference = presentationData.autoNightModeTriggered ? presentationThemeSettings.currentModeAutomaticThemeSwitchSetting.theme : presentationThemeSettings.currentModeTheme
    if activeReference.index == rendered.index {
        let title: String?
        switch activeReference {
        case .builtin: title = nil
        case let .cloud(cloud): title = cloud.theme.title
        case let .local(local): title = local.title
        }
        if let title {
            entries.append(.themeButton(rendered, activeReference, title, true, activeSwatch(nil)))
        }
    }
    for (builtin, title) in themeButtons {
        if builtin == .bananaGramCream {
            entries.append(.themeListHeader(presentationData.theme, "BananaGram"))
        }
        // The settings transaction and presentation updates can arrive in either order.
        // Use the rendered theme for both the checkmark and the sample messages.
        let isSelected = presentationData.theme.index == PresentationThemeReference.builtin(builtin).index
        var swatch = themeSwatches[builtin]
        if isSelected {
            swatch = activeSwatch(swatch)
        } else if let base = swatch, let saved = presentationThemeSettings.themeSpecificAccentColors[PresentationThemeReference.builtin(builtin).index], !saved.customBubbleColors.isEmpty {
            swatch = ThemeSwatch(background: base.background, incoming: base.incoming, outgoing: saved.customBubbleColors)
        }
        entries.append(.themeButton(rendered, .builtin(builtin), title, isSelected, swatch))
    }
    
    entries.append(.chatTheme(presentationData.theme, strings.Themes_Title))
    entries.append(.wallpaper(presentationData.theme, strings.Settings_ChatBackground))
    
    let colors: PeerNameColors.Colors
    switch nameColor {
    case let .preset(nameColor):
        colors = nameColors.get(nameColor, dark: presentationData.theme.overallDarkAppearance)
    case let .collectible(collectibleColor):
        colors = collectibleColor.peerNameColors(dark: presentationData.theme.overallDarkAppearance)
    }
    let profileColors = profileColor.flatMap { nameColors.getProfile($0, dark: presentationData.theme.overallDarkAppearance, subject: .palette) }
    entries.append(.nameColor(presentationData.theme, presentationData.strings.Settings_YourColor, accountPeer?.compactDisplayTitle ?? "", colors, profileColors))

    let textSizeValue: String
    if presentationThemeSettings.useSystemFont {
        textSizeValue = strings.Appearance_TextSize_Automatic
    } else {
        if presentationThemeSettings.fontSize.baseDisplaySize == presentationThemeSettings.listsFontSize.baseDisplaySize {
            textSizeValue = "\(Int(presentationThemeSettings.fontSize.baseDisplaySize))pt"
        } else {
            textSizeValue = "\(Int(presentationThemeSettings.fontSize.baseDisplaySize))pt / \(Int(presentationThemeSettings.listsFontSize.baseDisplaySize))pt"
        }
    }
    entries.append(.textSize(presentationData.theme, strings.Appearance_TextSizeSetting, textSizeValue))
    entries.append(.bubbleSettings(presentationData.theme, strings.Appearance_BubbleCornersSetting, ""))
    entries.append(.powerSaving)
    entries.append(.stickersAndEmoji)
    
    if !availableAppIcons.isEmpty {
        entries.append(.iconHeader(presentationData.theme, strings.Appearance_AppIcon.uppercased()))
        // Always unlocked. Alternate app icons ship inside the bundle and are applied with
        // `UIApplication.setAlternateIconName`; nothing about them is requested from, granted by
        // or recorded on the server, so the Premium marker on some of them gated an asset this
        // build already contains. Passing the account's real flag here is what drew the padlock
        // badge over those icons. See `selectAppIcon` for the other half.
        entries.append(.iconItem(presentationData.theme, presentationData.strings, availableAppIcons, true, currentAppIconName))
    }
    
    entries.append(.otherHeader(presentationData.theme, strings.Appearance_Other.uppercased()))
    if DeviceModel.current.isIpad {
        entries.append(.sendWithCmdEnter(presentationData.theme, strings.Appearance_SendWithCmdEnter, chatSettings.sendWithCmdEnter))
    }
    entries.append(.showNextMediaOnTap(presentationData.theme, strings.Appearance_ShowNextMediaOnTap, mediaSettings.showNextMediaOnTap))
    entries.append(.showNextMediaOnTapInfo(presentationData.theme, strings.Appearance_ShowNextMediaOnTapInfo))
    
    return entries
}

public protocol ThemeSettingsController {
    
}

private final class ThemeSettingsControllerImpl: ItemListController, ThemeSettingsController {
}

func themeRemoveConfirmationController(context: AccountContext, presentationData: PresentationData, action: @escaping () -> Void) -> ViewController {
    return AlertScreen(
        title: presentationData.strings.Appearance_RemoveThemeAlert_Title,
        text: presentationData.strings.Appearance_RemoveThemeAlert_Text,
        actions: [
            AlertScreen.Action(title: presentationData.strings.Common_Cancel),
            AlertScreen.Action(title: presentationData.strings.Appearance_RemoveTheme, type: .defaultDestructive, action: action)
        ],
        updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
    )
}

private func selectingTheme(_ updatedTheme: PresentationThemeReference, in current: PresentationThemeSettings) -> PresentationThemeSettings {
    guard current.currentModeTheme != updatedTheme else { return current }
    if !current.chatBubbleSettings.bubbleMode {
        var updated = current
        updated.currentModeTheme = updatedTheme
        updated.currentModeAutomaticThemeSwitchSetting.theme = bubblelessAutomaticTheme(afterSelecting: updatedTheme, current: updated.currentModeAutomaticThemeSwitchSetting.theme)
        return updated
    }
    var updatedAutomaticThemeSwitchSetting = current.automaticThemeSwitchSetting
    if case let .cloud(info) = updatedTheme, info.theme.settings?.contains(where: { $0.baseTheme == .night || $0.baseTheme == .tinted }) ?? false {
        updatedAutomaticThemeSwitchSetting.theme = updatedTheme
    } else if case let .builtin(theme) = updatedTheme {
        if theme.baseTheme == .day || theme.baseTheme == .classic {
            if updatedAutomaticThemeSwitchSetting.theme.emoticon != nil || [.builtin(.dayClassic), .builtin(.day)].contains(updatedAutomaticThemeSwitchSetting.theme.generalThemeReference) {
                updatedAutomaticThemeSwitchSetting.theme = .builtin(.night)
            }
        } else {
            updatedAutomaticThemeSwitchSetting.theme = updatedTheme
        }
    }
    return current.withUpdatedTheme(updatedTheme).withUpdatedAutomaticThemeSwitchSetting(updatedAutomaticThemeSwitchSetting)
}

public func themeSettingsController(context: AccountContext, focusOnItemTag: ThemeSettingsEntryTag? = nil) -> ViewController {
    if focusOnItemTag == .useRecentEmojiInReactions {
        return forkExtrasController(context: context, focus: .messages, focusItemId: 1521)
    }
    #if DEBUG
    BuiltinWallpaperData.generate(network: context.account.network)
    #endif

    var pushControllerImpl: ((ViewController) -> Void)?
    var presentControllerImpl: ((ViewController, Any?) -> Void)?
    var updateControllersImpl: ((([UIViewController]) -> [UIViewController]) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController, Any?) -> Void)?
    var getNavigationControllerImpl: (() -> NavigationController?)?
    var presentCrossfadeControllerImpl: ((Bool) -> Void)?
    
    var appIconChangeInProgress = false
    var selectThemeImpl: ((PresentationThemeReference) -> Void)?
    var selectAccentColorImpl: ((PresentationThemeAccentColor?) -> Void)?
    var openAccentColorPickerImpl: ((PresentationThemeReference, Bool) -> Void)?
    
    let _ = context.engine.themes.wallpapers().start()
    
    let currentAppIcon: PresentationAppIcon?
    let appIcons = context.sharedContext.applicationBindings.getAvailableAlternateIcons()
    if let alternateIconName = context.sharedContext.applicationBindings.getAlternateIconName() {
        currentAppIcon = appIcons.filter { $0.name == alternateIconName }.first
    } else {
        currentAppIcon = appIcons.filter { $0.isDefault }.first
    }
    
    // Fork ships a full premium-styled icon set already in the bundle; every entry is
    // marked isPremium for the Appearance crown. Do not strip them when server-side
    // Premium is disabled (stock filtered `!$0.isPremium` here).
    
    let availableAppIcons: Signal<[PresentationAppIcon], NoError> = .single(appIcons)
    let currentAppIconName = ValuePromise<String?>()
    currentAppIconName.set(currentAppIcon?.name ?? "Blue")
    
    let cloudThemes = Promise<[TelegramTheme]>()
    let updatedCloudThemes = context.engine.themes.themes(accountManager: context.sharedContext.accountManager)
    cloudThemes.set(updatedCloudThemes)
    
    let removedThemeIndexesPromise = Promise<Set<Int64>>(Set())
    let removedThemeIndexes = Atomic<Set<Int64>>(value: Set())
    
    let archivedPacks = Promise<[ArchivedStickerPackItem]?>()
    archivedPacks.set(.single(nil) |> then(context.engine.stickers.archivedStickerPacks() |> map(Optional.init)))
    
    var openStudioImpl: (() -> Void)?
    let arguments = ThemeSettingsControllerArguments(context: context, selectTheme: { theme in
        selectThemeImpl?(theme)
    }, openStudio: {
        openStudioImpl?()
    }, openThemeSettings: {
        pushControllerImpl?(themePickerController(context: context))
    }, openWallpaperSettings: {
        pushControllerImpl?(ThemeGridController(context: context))
    }, openNameColorSettings: {
        pushControllerImpl?(UserAppearanceScreen(context: context))
    }, selectAccentColor: { accentColor in
        selectAccentColorImpl?(accentColor)
    }, openAccentColorPicker: { themeReference, create in
        openAccentColorPickerImpl?(themeReference, create)
    }, openTextSize: {
        let _ = (context.sharedContext.accountManager.sharedData(keys: Set([ApplicationSpecificSharedDataKeys.presentationThemeSettings]))
        |> take(1)
        |> deliverOnMainQueue).start(next: { view in
            let settings = view.entries[ApplicationSpecificSharedDataKeys.presentationThemeSettings]?.get(PresentationThemeSettings.self) ?? PresentationThemeSettings.defaultSettings
            pushControllerImpl?(TextSizeSelectionController(context: context, presentationThemeSettings: settings))
        })
    }, openBubbleSettings: {
        let _ = (context.sharedContext.accountManager.sharedData(keys: Set([ApplicationSpecificSharedDataKeys.presentationThemeSettings]))
        |> take(1)
        |> deliverOnMainQueue).start(next: { view in
            let settings = view.entries[ApplicationSpecificSharedDataKeys.presentationThemeSettings]?.get(PresentationThemeSettings.self) ?? PresentationThemeSettings.defaultSettings
            pushControllerImpl?(BubbleSettingsController(context: context, presentationThemeSettings: settings))
        })
    }, openPowerSavingSettings: {
        pushControllerImpl?(energySavingSettingsScreen(context: context))
    }, openStickersAndEmoji: {
        let _ = (archivedPacks.get() |> take(1) |> deliverOnMainQueue).start(next: { archivedStickerPacks in
            pushControllerImpl?(installedStickerPacksController(context: context, mode: .general, archivedPacks: archivedStickerPacks, updatedPacks: { _ in
            }))
        })
    }, toggleSendWithCmdEnter: { value in
        let _ = updateChatSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            return current.withUpdatedSendWithCmdEnter(value)
        }).start()
    }, toggleShowNextMediaOnTap: { value in
        let _ = updateMediaDisplaySettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            return current.withUpdatedShowNextMediaOnTap(value)
        }).start()
    }, toggleUseRecentEmojiInReactions: { value in
        let _ = updateForkExtrasSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var current = current
            current.useRecentEmojiInReactions = value
            return current
        }).start()
    }, selectAppIcon: { icon in
        // Applied directly, with no premium check. The peer lookup that used to wrap this existed
        // only to decide between applying the icon and pushing the paywall instead; the apply
        // itself is `UIApplication.setAlternateIconName` against an asset already in the bundle,
        // so there is nothing here for an entitlement to gate.
        guard !appIconChangeInProgress else { return }
        appIconChangeInProgress = true
        context.sharedContext.applicationBindings.requestSetAlternateIconName(icon.isDefault ? nil : icon.name, { success in
            Queue.mainQueue().async {
                appIconChangeInProgress = false
                let actualName = context.sharedContext.applicationBindings.getAlternateIconName()
                    ?? appIcons.first(where: { $0.isDefault })?.name
                currentAppIconName.set(actualName)
                // Same name as `BananaIslandPalette.iconDidChangeNotification`, which repaints the island that follows the icon.
                NotificationCenter.default.post(name: Notification.Name("BananaIslandPalette.iconDidChange"), object: nil)
                if !success {
                    let data = context.sharedContext.currentPresentationData.with { $0 }
                    let text = ForkPresentationLanguage.prefersRussianStrings ? "Не удалось изменить иконку приложения. Попробуйте ещё раз." : "Couldn't change the app icon. Please try again."
                    presentControllerImpl?(textAlertController(context: context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: data.strings.Common_OK, action: {})]), nil)
                }
            }
        })
    }, editTheme: { theme in
        let controller = editThemeController(context: context, mode: .edit(theme), navigateToChat: { peerId in
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> deliverOnMainQueue).start(next: { peer in
                guard let peer = peer else {
                    return
                }
                if let navigationController = getNavigationControllerImpl?() {
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
                }
            })
        })
        pushControllerImpl?(controller)
    }, themeContextAction: { isCurrent, reference, node, gesture in
        let _ = (context.sharedContext.accountManager.transaction { transaction -> (PresentationThemeAccentColor?, TelegramWallpaper?) in
            let settings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.presentationThemeSettings)?.get(PresentationThemeSettings.self) ?? PresentationThemeSettings.defaultSettings
            let accentColor = settings.themeSpecificAccentColors[reference.index]
            var wallpaper: TelegramWallpaper?
            if let accentColor = accentColor {
                wallpaper = settings.themeSpecificChatWallpapers[coloredThemeIndex(reference: reference, accentColor: accentColor)]
            }
            if wallpaper == nil {
                wallpaper = settings.themeSpecificChatWallpapers[reference.index]
            }
            return (accentColor, wallpaper)
        }
        |> map { accentColor, wallpaper -> (PresentationThemeAccentColor?, TelegramWallpaper) in
            let effectiveWallpaper: TelegramWallpaper
            if let wallpaper = wallpaper {
                effectiveWallpaper = wallpaper
            } else {
                let theme = makePresentationTheme(mediaBox: context.sharedContext.accountManager.mediaBox, themeReference: reference, accentColor: accentColor?.color, bubbleColors: accentColor?.customBubbleColors ?? [], wallpaper: accentColor?.wallpaper)
                effectiveWallpaper = theme?.chat.defaultWallpaper ?? .builtin(WallpaperSettings())
            }
            return (accentColor, effectiveWallpaper)
        }
        |> mapToSignal { accentColor, wallpaper -> Signal<(PresentationThemeAccentColor?, TelegramWallpaper), NoError> in
            if case let .file(file) = wallpaper, file.id == 0 {
                return cachedWallpaper(engine: context.engine, network: context.account.network, slug: file.slug, settings: file.settings)
                |> map { cachedWallpaper in
                    if let wallpaper = cachedWallpaper?.wallpaper, case .file = wallpaper {
                        return (accentColor, wallpaper)
                    } else {
                        return (accentColor, .builtin(WallpaperSettings()))
                    }
                }
            } else {
                return .single((accentColor, wallpaper))
            }
        }
        |> mapToSignal { accentColor, wallpaper -> Signal<(PresentationTheme?, TelegramWallpaper?), NoError> in
            return chatServiceBackgroundColor(wallpaper: wallpaper, mediaBox: context.sharedContext.accountManager.mediaBox)
            |> map { serviceBackgroundColor in
                return (makePresentationTheme(mediaBox: context.sharedContext.accountManager.mediaBox, themeReference: reference, accentColor: accentColor?.color, bubbleColors: accentColor?.customBubbleColors ?? [], serviceBackgroundColor: serviceBackgroundColor), wallpaper)
            }
        }
        |> deliverOnMainQueue).start(next: { theme, wallpaper in
            guard let theme = theme else {
                return
            }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let strings = presentationData.strings
            let themeController = ThemePreviewController(context: context, previewTheme: theme, source: .settings(reference, wallpaper, true))
            var items: [ContextMenuItem] = []
            
            if case let .cloud(theme) = reference {
                if theme.theme.isCreator {
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.Appearance_EditTheme, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ApplyTheme"), color: theme.contextMenu.primaryColor) }, action: { c, f in
                        let controller = editThemeController(context: context, mode: .edit(theme), navigateToChat: { peerId in
                            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                            |> deliverOnMainQueue).start(next: { peer in
                                guard let peer = peer else {
                                    return
                                }
                                if let navigationController = getNavigationControllerImpl?() {
                                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
                                }
                            })
                        })
                        
                        c?.dismiss(completion: {
                            pushControllerImpl?(controller)
                        })
                    })))
                } else {
                    items.append(.action(ContextMenuActionItem(text: strings.Theme_Context_ChangeColors, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ApplyTheme"), color: theme.contextMenu.primaryColor) }, action: { c, f in
                        guard let theme = makePresentationTheme(mediaBox: context.sharedContext.accountManager.mediaBox, themeReference: reference, preview: false) else {
                            return
                        }
                        
                        let resolvedWallpaper: Signal<TelegramWallpaper, NoError>
                        if case let .file(file) = theme.chat.defaultWallpaper, file.id == 0 {
                            resolvedWallpaper = cachedWallpaper(engine: context.engine, network: context.account.network, slug: file.slug, settings: file.settings)
                            |> map { cachedWallpaper -> TelegramWallpaper in
                                return cachedWallpaper?.wallpaper ?? theme.chat.defaultWallpaper
                            }
                        } else {
                            resolvedWallpaper = .single(theme.chat.defaultWallpaper)
                        }
                        
                        let _ = (resolvedWallpaper
                        |> deliverOnMainQueue).start(next: { wallpaper in
                            let controller = ThemeAccentColorController(context: context, mode: .edit(settings: nil, theme: theme, wallpaper: wallpaper, generalThemeReference: reference.generalThemeReference, defaultThemeReference: nil, create: true, completion: { result, settings in
                                let controller = editThemeController(context: context, mode: .create(result, settings
                                ), navigateToChat: { peerId in
                                    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                                    |> deliverOnMainQueue).start(next: { peer in
                                        guard let peer = peer else {
                                            return
                                        }
                                        if let navigationController = getNavigationControllerImpl?() {
                                            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
                                        }
                                    })
                                })
                                updateControllersImpl?({ controllers in
                                    var controllers = controllers
                                    controllers = controllers.filter { controller in
                                        if controller is ThemeAccentColorController {
                                            return false
                                        }
                                        return true
                                    }
                                    controllers.append(controller)
                                    return controllers
                                })
                            }))
                            
                            c?.dismiss(completion: {
                                pushControllerImpl?(controller)
                            })
                        })
                    })))
                }
                items.append(.action(ContextMenuActionItem(text: presentationData.strings.Appearance_ShareTheme, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Share"), color: theme.contextMenu.primaryColor) }, action: { c, f in
                    c?.dismiss(completion: {
                        let shareController = context.sharedContext.makeShareScreen(context: context, params: ShareControllerParams(subject: .url("https://t.me/addtheme/\(theme.theme.slug)"), preferredAction: .default, actionCompleted: {
                            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                            presentControllerImpl?(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), nil)
                        }))
                        presentControllerImpl?(shareController, nil)
                    })
                })))
                items.append(.action(ContextMenuActionItem(text: presentationData.strings.Appearance_RemoveTheme, textColor: .destructive, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor) }, action: { c, f in
                    c?.dismiss(completion: {
                        presentControllerImpl?(themeRemoveConfirmationController(context: context, presentationData: presentationData, action: {
                            let _ = (cloudThemes.get()
                            |> take(1)
                            |> deliverOnMainQueue).start(next: { themes in
                                removedThemeIndexesPromise.set(.single(removedThemeIndexes.modify({ value in
                                    var updated = value
                                    updated.insert(theme.theme.id)
                                    return updated
                                })))
                                
                                if isCurrent, let currentThemeIndex = themes.firstIndex(where: { $0.id == theme.theme.id }) {
                                    if let settings = theme.theme.settings?.first {
                                        if settings.baseTheme == .night {
                                            selectAccentColorImpl?(PresentationThemeAccentColor(baseColor: .blue))
                                        } else {
                                            selectAccentColorImpl?(nil)
                                        }
                                    } else {
                                        let previousThemeIndex = themes.prefix(upTo: currentThemeIndex).reversed().firstIndex(where: { $0.file != nil })
                                        let newTheme: PresentationThemeReference
                                        if let previousThemeIndex = previousThemeIndex {
                                            let theme = themes[themes.index(before: previousThemeIndex.base)]
                                            newTheme = .cloud(PresentationCloudTheme(theme: theme, resolvedWallpaper: nil, creatorAccountId: theme.isCreator ? context.account.id : nil))
                                        } else {
                                            newTheme = .builtin(.nightAccent)
                                        }
                                        selectThemeImpl?(newTheme)
                                    }
                                }
                                
                                let _ = deleteThemeInteractively(account: context.account, accountManager: context.sharedContext.accountManager, theme: theme.theme).start()
                            })
                        }), nil)
                    })
                })))
            } else {
                items.append(.action(ContextMenuActionItem(text: strings.Theme_Context_ChangeColors, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ApplyTheme"), color: theme.contextMenu.primaryColor)
                }, action: { c, f in
                    c?.dismiss(completion: {
                        let controller = ThemeAccentColorController(context: context, mode: .colors(themeReference: reference, create: true))
                        pushControllerImpl?(controller)
                    })
                })))
            }
            
            let contextController = makeContextController(presentationData: presentationData, source: .controller(ContextControllerContentSourceImpl(controller: themeController, sourceNode: node)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
            presentInGlobalOverlayImpl?(contextController, nil)
        })
    }, colorContextAction: { isCurrent, reference, accentColor, node, gesture in
        let _ = (context.sharedContext.accountManager.transaction { transaction -> (ThemeSettingsColorOption?, TelegramWallpaper?) in
            let settings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.presentationThemeSettings)?.get(PresentationThemeSettings.self) ?? PresentationThemeSettings.defaultSettings
            var wallpaper: TelegramWallpaper?
            if let accentColor = accentColor {
                switch accentColor {
                    case let .accentColor(accentColor):
                        wallpaper = settings.themeSpecificChatWallpapers[coloredThemeIndex(reference: reference, accentColor: accentColor)]
                        if wallpaper == nil {
                            wallpaper = settings.themeSpecificChatWallpapers[reference.index]
                        }
                    case let .theme(theme):
                        wallpaper = settings.themeSpecificChatWallpapers[coloredThemeIndex(reference: theme, accentColor: nil)]
                }
            } else if wallpaper == nil {
                wallpaper = settings.themeSpecificChatWallpapers[reference.index]
            }
            return (accentColor, wallpaper)
        } |> mapToSignal { accentColor, wallpaper -> Signal<(PresentationTheme?, PresentationThemeReference, Bool, TelegramWallpaper?), NoError> in
            let generalThemeReference: PresentationThemeReference
            if let _ = accentColor, case let .cloud(theme) = reference, let settings = theme.theme.settings?.first {
                generalThemeReference = .builtin(PresentationBuiltinThemeReference(baseTheme: settings.baseTheme))
            } else {
                generalThemeReference = reference
            }
            
            let effectiveWallpaper: TelegramWallpaper
            let effectiveThemeReference: PresentationThemeReference
            if let accentColor = accentColor, case let .theme(themeReference) = accentColor {
                effectiveThemeReference = themeReference
            } else {
                effectiveThemeReference = reference
            }
            
            if let wallpaper = wallpaper {
                effectiveWallpaper = wallpaper
            } else {
                let theme: PresentationTheme?
                if let accentColor = accentColor, case let .theme(themeReference) = accentColor {
                    theme = makePresentationTheme(mediaBox: context.sharedContext.accountManager.mediaBox, themeReference: themeReference)
                } else {
                    var baseColor: PresentationThemeBaseColor?
                    switch accentColor {
                    case let .accentColor(value):
                        baseColor = value.baseColor
                    default:
                        break
                    }
                    theme = makePresentationTheme(mediaBox: context.sharedContext.accountManager.mediaBox, themeReference: generalThemeReference, accentColor: accentColor?.accentColor, bubbleColors: accentColor?.customBubbleColors ?? [], wallpaper: accentColor?.wallpaper, baseColor: baseColor)
                }
                effectiveWallpaper = theme?.chat.defaultWallpaper ?? .builtin(WallpaperSettings())
            }
            
            let wallpaperSignal: Signal<TelegramWallpaper, NoError>
            if case let .file(file) = effectiveWallpaper, file.id == 0 {
                wallpaperSignal = cachedWallpaper(engine: context.engine, network: context.account.network, slug: file.slug, settings: file.settings)
                |> map { cachedWallpaper in
                    return cachedWallpaper?.wallpaper ?? effectiveWallpaper
                }
            } else {
                wallpaperSignal = .single(effectiveWallpaper)
            }
            
            return wallpaperSignal
            |> mapToSignal { wallpaper in
                return chatServiceBackgroundColor(wallpaper: wallpaper, mediaBox: context.sharedContext.accountManager.mediaBox)
                |> map { serviceBackgroundColor in
                    return (wallpaper, serviceBackgroundColor)
                }
            }
            |> map { wallpaper, serviceBackgroundColor -> (PresentationTheme?, PresentationThemeReference, TelegramWallpaper) in
                if let accentColor = accentColor, case let .theme(themeReference) = accentColor {
                    return (makePresentationTheme(mediaBox: context.sharedContext.accountManager.mediaBox, themeReference: themeReference, serviceBackgroundColor: serviceBackgroundColor), effectiveThemeReference, wallpaper)
                } else {
                    return (makePresentationTheme(mediaBox: context.sharedContext.accountManager.mediaBox, themeReference: generalThemeReference, accentColor: accentColor?.accentColor, bubbleColors: accentColor?.customBubbleColors ?? [], serviceBackgroundColor: serviceBackgroundColor), effectiveThemeReference, wallpaper)
                }
            }
            |> mapToSignal { theme, reference, wallpaper in
                if case let .cloud(info) = reference {
                    return cloudThemes.get()
                    |> take(1)
                    |> map { themes -> Bool in
                        if let _ = themes.first(where: { $0.id == info.theme.id }) {
                            return true
                        } else {
                            return false
                        }
                    }
                    |> map { cloudThemeExists -> (PresentationTheme?, PresentationThemeReference, Bool, TelegramWallpaper) in
                        return (theme, reference, cloudThemeExists, wallpaper)
                    }
                } else {
                    return .single((theme, reference, false, wallpaper))
                }
            }
        }
        |> deliverOnMainQueue).start(next: { theme, effectiveThemeReference, cloudThemeExists, wallpaper in
            guard let theme = theme else {
                return
            }

            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let strings = presentationData.strings
            let themeController = ThemePreviewController(context: context, previewTheme: theme, source: .settings(effectiveThemeReference, wallpaper, true))
            var items: [ContextMenuItem] = []
            
            if let accentColor = accentColor {
                if case let .accentColor(color) = accentColor, color.baseColor != .custom {
                } else if case let .theme(theme) = accentColor, case let .cloud(cloudTheme) = theme {
                    if cloudTheme.theme.isCreator && cloudThemeExists {
                        items.append(.action(ContextMenuActionItem(text: presentationData.strings.Appearance_EditTheme, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ApplyTheme"), color: theme.contextMenu.primaryColor) }, action: { c, f in
                            let controller = editThemeController(context: context, mode: .edit(cloudTheme), navigateToChat: { peerId in
                                let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                                |> deliverOnMainQueue).start(next: { peer in
                                    guard let peer = peer else {
                                        return
                                    }
                                    if let navigationController = getNavigationControllerImpl?() {
                                        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
                                    }
                                })
                            })
                            
                            c?.dismiss(completion: {
                                pushControllerImpl?(controller)
                            })
                        })))
                    } else {
                        items.append(.action(ContextMenuActionItem(text: strings.Theme_Context_ChangeColors, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ApplyTheme"), color: theme.contextMenu.primaryColor) }, action: { c, f in
                            guard let theme = makePresentationTheme(mediaBox: context.sharedContext.accountManager.mediaBox, themeReference: effectiveThemeReference, preview: false) else {
                                return
                            }
                            
                            let resolvedWallpaper: Signal<TelegramWallpaper, NoError>
                            if case let .file(file) = theme.chat.defaultWallpaper, file.id == 0 {
                                resolvedWallpaper = cachedWallpaper(engine: context.engine, network: context.account.network, slug: file.slug, settings: file.settings)
                                |> map { cachedWallpaper -> TelegramWallpaper in
                                    return cachedWallpaper?.wallpaper ?? theme.chat.defaultWallpaper
                                }
                            } else {
                                resolvedWallpaper = .single(theme.chat.defaultWallpaper)
                            }
                            
                            let _ = (resolvedWallpaper
                            |> deliverOnMainQueue).start(next: { wallpaper in
                                var hasSettings = false
                                var settings: TelegramThemeSettings?
                                if case let .cloud(cloudTheme) = effectiveThemeReference, let themeSettings = cloudTheme.theme.settings?.first {
                                    hasSettings = true
                                    settings = themeSettings
                                }
                                let controller = ThemeAccentColorController(context: context, mode: .edit(settings: settings, theme: theme, wallpaper: wallpaper, generalThemeReference: effectiveThemeReference.generalThemeReference, defaultThemeReference: nil, create: true, completion: { result, settings in
                                    let controller = editThemeController(context: context, mode: .create(hasSettings ? nil : result, hasSettings ? settings : nil), navigateToChat: { peerId in
                                        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                                        |> deliverOnMainQueue).start(next: { peer in
                                            guard let peer = peer else {
                                                return
                                            }
                                            if let navigationController = getNavigationControllerImpl?() {
                                                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
                                            }
                                        })
                                    })
                                    updateControllersImpl?({ controllers in
                                        var controllers = controllers
                                        controllers = controllers.filter { controller in
                                            if controller is ThemeAccentColorController {
                                                return false
                                            }
                                            return true
                                        }
                                        controllers.append(controller)
                                        return controllers
                                    })
                                }))
                                
                                c?.dismiss(completion: {
                                    pushControllerImpl?(controller)
                                })
                            })
                        })))
                    }
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.Appearance_ShareTheme, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Share"), color: theme.contextMenu.primaryColor) }, action: { c, f in
                        c?.dismiss(completion: {
                            let shareController = context.sharedContext.makeShareScreen(context: context, params: ShareControllerParams(subject: .url("https://t.me/addtheme/\(cloudTheme.theme.slug)"), preferredAction: .default, actionCompleted: {
                                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                                presentControllerImpl?(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), nil)
                            }))
                            presentControllerImpl?(shareController, nil)
                        })
                    })))
                    if cloudThemeExists {
                        items.append(.action(ContextMenuActionItem(text: presentationData.strings.Appearance_RemoveTheme, textColor: .destructive, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor) }, action: { c, f in
                            c?.dismiss(completion: {
                                presentControllerImpl?(themeRemoveConfirmationController(context: context, presentationData: presentationData, action: {
                                    let _ = (cloudThemes.get()
                                    |> take(1)
                                    |> deliverOnMainQueue).start(next: { themes in
                                        removedThemeIndexesPromise.set(.single(removedThemeIndexes.modify({ value in
                                             var updated = value
                                             updated.insert(cloudTheme.theme.id)
                                             return updated
                                         })))
                                        
                                        if isCurrent, let settings = cloudTheme.theme.settings?.first {
                                            let colorThemes = themes.filter { theme in
                                                if let _ = theme.settings {
                                                    return true
                                                } else {
                                                    return false
                                                }
                                            }
                                            
                                            if let currentThemeIndex = colorThemes.firstIndex(where: { $0.id == cloudTheme.theme.id }) {
                                                let previousThemeIndex = themes.prefix(upTo: currentThemeIndex).reversed().firstIndex(where: { $0.file != nil })
                                                if let previousThemeIndex = previousThemeIndex {
                                                    let theme = themes[themes.index(before: previousThemeIndex.base)]
                                                    selectThemeImpl?(.cloud(PresentationCloudTheme(theme: theme, resolvedWallpaper: nil, creatorAccountId: theme.isCreator ? context.account.id : nil)))
                                                } else {
                                                    if settings.baseTheme == .night {
                                                        selectAccentColorImpl?(PresentationThemeAccentColor(baseColor: .blue))
                                                    } else {
                                                        selectAccentColorImpl?(nil)
                                                    }
                                                }
                                            }
                                        }
                                        
                                        let _ = deleteThemeInteractively(account: context.account, accountManager: context.sharedContext.accountManager, theme: cloudTheme.theme).start()
                                    })
                                }), nil)
                            })
                        })))
                    }
                }
            }
            let contextController = makeContextController(presentationData: presentationData, source: .controller(ContextControllerContentSourceImpl(controller: themeController, sourceNode: node)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
            presentInGlobalOverlayImpl?(contextController, nil)
        })
    })

    let signal = combineLatest(
        queue: .mainQueue(),
        context.sharedContext.presentationData,
        context.sharedContext.accountManager.sharedData(keys: [
            ApplicationSpecificSharedDataKeys.presentationThemeSettings,
            ApplicationSpecificSharedDataKeys.chatSettings,
            ApplicationSpecificSharedDataKeys.mediaDisplaySettings
        ]),
        availableAppIcons,
        currentAppIconName.get(),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
    )
    |> map { presentationData, sharedData, availableAppIcons, currentAppIconName, accountPeer -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.presentationThemeSettings]?.get(PresentationThemeSettings.self) ?? PresentationThemeSettings.defaultSettings
        let chatSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.chatSettings]?.get(ChatSettings.self) ?? ChatSettings.defaultSettings
        let mediaSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.mediaDisplaySettings]?.get(MediaDisplaySettings.self) ?? MediaDisplaySettings.defaultSettings

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(forkCustomizationSettingsTitle(presentationData.strings)), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let entries = themeSettingsControllerEntries(
            presentationData: presentationData,
            presentationThemeSettings: settings,
            chatSettings: chatSettings,
            mediaSettings: mediaSettings,
            availableAppIcons: availableAppIcons,
            currentAppIconName: currentAppIconName,
            accountPeer: accountPeer,
            nameColors: context.peerNameColors
        )
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, ensureVisibleItemTag: focusOnItemTag, animateChanges: false)

        return (controllerState, (listState, arguments))
    }
    
    openStudioImpl = { [weak arguments] in
        let _ = (context.sharedContext.accountManager.sharedData(keys: Set([ApplicationSpecificSharedDataKeys.presentationThemeSettings])) |> take(1) |> deliverOnMainQueue).start(next: { view in
            guard let arguments else { return }
            let settings = view.entries[ApplicationSpecificSharedDataKeys.presentationThemeSettings]?.get(PresentationThemeSettings.self) ?? PresentationThemeSettings.defaultSettings
            pushControllerImpl?(bananaStudioController(context: context, settings: settings, icons: appIcons, currentIcon: context.sharedContext.applicationBindings.getAlternateIconName() ?? appIcons.first(where: { $0.isDefault })?.name, selectIcon: arguments.selectAppIcon))
        })
    }
    let controller = ThemeSettingsControllerImpl(context: context, state: signal)
    controller.alwaysSynchronous = true
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    presentControllerImpl = { [weak controller] c, a in
        controller?.present(c, in: .window(.root), with: a, blockInteraction: true)
    }
    updateControllersImpl = { [weak controller] f in
        if let navigationController = controller?.navigationController as? NavigationController {
            navigationController.setViewControllers(f(navigationController.viewControllers), animated: true)
        }
    }
    presentInGlobalOverlayImpl = { [weak controller] c, a in
        controller?.presentInGlobalOverlay(c, with: a)
    }
    getNavigationControllerImpl = { [weak controller] in
        return controller?.navigationController as? NavigationController
    }
    presentCrossfadeControllerImpl = { [weak controller] hasAccentColors in
        if let controller = controller, controller.isNodeLoaded, let navigationController = controller.navigationController as? NavigationController, navigationController.topViewController === controller {
            var topOffset: CGFloat?
            var bottomOffset: CGFloat?
            var leftOffset: CGFloat?
            var themeItemNode: ThemeCarouselThemeItemNode?
            
            var view: UIView?
            if #available(iOS 11.0, *) {
                view = controller.navigationController?.view
            }
            
            let controllerFrame = controller.view.convert(controller.view.bounds, to: controller.navigationController?.view)
            if controllerFrame.minX > 0.0 {
                leftOffset = controllerFrame.minX
            }
            if controllerFrame.minY > 100.0 {
                view = nil
            }
            
            controller.forEachItemNode { node in
                if let itemNode = node as? ItemListItemNode {
                    if let itemTag = itemNode.tag {
                        if itemTag.isEqual(to: ThemeSettingsEntryTag.theme) {
                            let frame = node.view.convert(node.view.bounds, to: controller.navigationController?.view)
                            topOffset = frame.minY
                            bottomOffset = frame.maxY
                            if let itemNode = node as? ThemeCarouselThemeItemNode {
                                themeItemNode = itemNode
                            }
                        }
                    }
                }
            }
            
            if let navigationBar = controller.navigationBar {
                if let offset = topOffset {
                    topOffset = max(offset, navigationBar.frame.maxY)
                } else {
                    topOffset = navigationBar.frame.maxY
                }
            }
            
            if view != nil {
                themeItemNode?.prepareCrossfadeTransition()
            }
            
            let sectionInset = max(16.0, floor((controller.displayNode.frame.width - 674.0) / 2.0))
            // iPhone Duo: the list's margins are per side beside the side strip.
            let sectionMargins = controller.currentlyAppliedLayout?.listSideMargins(base: sectionInset) ?? (left: sectionInset, right: sectionInset)
            
            let crossfadeController = ThemeSettingsCrossfadeController(view: view, topOffset: topOffset, bottomOffset: bottomOffset, leftOffset: leftOffset, sideInset: sectionMargins.left, rightSideInset: sectionMargins.right)
            crossfadeController.didAppear = { [weak themeItemNode] in
                if view != nil {
                    themeItemNode?.animateCrossfadeTransition()
                }
            }
            
            context.sharedContext.presentGlobalController(crossfadeController, nil)
        }
    }
    selectThemeImpl = { theme in
        // Built-ins already bundle their wallpaper. Serialize taps on the account
        // manager so an older wallpaper lookup cannot overwrite a newer choice.
        if case .builtin = theme {
            let _ = applyTheme(accountManager: context.sharedContext.accountManager, account: context.account, theme: nil).start()
            let _ = updatePresentationThemeSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
                return selectingTheme(theme, in: current)
            }).start()
            return
        }
        guard let presentationTheme = makePresentationTheme(mediaBox: context.sharedContext.accountManager.mediaBox, themeReference: theme) else {
            return
        }
        
        let autoNightModeTriggered = context.sharedContext.currentPresentationData.with { $0 }.autoNightModeTriggered
        
        let resolvedWallpaper: Signal<TelegramWallpaper?, NoError>
        if case let .file(file) = presentationTheme.chat.defaultWallpaper, file.id == 0 {
            resolvedWallpaper = cachedWallpaper(engine: context.engine, network: context.account.network, slug: file.slug, settings: file.settings)
            |> map { wallpaper -> TelegramWallpaper? in
                return wallpaper?.wallpaper
            }
        } else {
            resolvedWallpaper = .single(nil)
        }
        
        var cloudTheme: TelegramTheme?
        if case let .cloud(theme) = theme {
            cloudTheme = theme.theme
        }
        let _ = applyTheme(accountManager: context.sharedContext.accountManager, account: context.account, theme: cloudTheme).start()
        
        let currentTheme = context.sharedContext.accountManager.transaction { transaction -> (PresentationThemeReference) in
            let settings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.presentationThemeSettings)?.get(PresentationThemeSettings.self) ?? PresentationThemeSettings.defaultSettings
            if autoNightModeTriggered {
                return settings.currentModeAutomaticThemeSwitchSetting.theme
            } else {
                return settings.currentModeTheme
            }
        }
        
        let _ = (combineLatest(resolvedWallpaper, currentTheme)
        |> map { resolvedWallpaper, currentTheme -> Bool in
            var updatedTheme = theme
            var currentThemeBaseIndex: Int64?
            if case let .cloud(info) = currentTheme, let settings = info.theme.settings?.first {
                currentThemeBaseIndex = PresentationThemeReference.builtin(PresentationBuiltinThemeReference(baseTheme: settings.baseTheme)).index
            } else {
                currentThemeBaseIndex = currentTheme.index
            }
            
            var baseThemeIndex: Int64?
            var updatedThemeBaseIndex: Int64?
            if case let .cloud(info) = theme {
                updatedTheme = .cloud(PresentationCloudTheme(theme: info.theme, resolvedWallpaper: resolvedWallpaper, creatorAccountId: info.theme.isCreator ? context.account.id : nil))
                if let settings = info.theme.settings?.first {
                    baseThemeIndex = PresentationThemeReference.builtin(PresentationBuiltinThemeReference(baseTheme: settings.baseTheme)).index
                    updatedThemeBaseIndex = baseThemeIndex
                }
            } else {
                updatedThemeBaseIndex = theme.index
            }

            let _ = updatePresentationThemeSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
                return selectingTheme(updatedTheme, in: current)

            }).start()
            
            return currentThemeBaseIndex != updatedThemeBaseIndex
        } |> deliverOnMainQueue).start(next: { crossfadeAccentColors in
            presentCrossfadeControllerImpl?((cloudTheme == nil || cloudTheme?.settings != nil) && !crossfadeAccentColors)
        })
    }
    openAccentColorPickerImpl = { [weak controller] themeReference, create in
        if let _ = controller?.navigationController?.viewControllers.first(where: { $0 is ThemeAccentColorController }) {
            return
        }
        let controller = ThemeAccentColorController(context: context, mode: .colors(themeReference: themeReference, create: create))
        pushControllerImpl?(controller)
    }
    selectAccentColorImpl = { accentColor in
        var wallpaperSignal: Signal<TelegramWallpaper?, NoError> = .single(nil)
        if let colorWallpaper = accentColor?.wallpaper, case let .file(file) = colorWallpaper {
            wallpaperSignal = cachedWallpaper(engine: context.engine, network: context.account.network, slug: file.slug, settings: colorWallpaper.settings)
            |> mapToSignal { cachedWallpaper in
                if let wallpaper = cachedWallpaper?.wallpaper, case let .file(file) = wallpaper {
                    let _ = context.engine.resources.fetch(reference: .wallpaper(wallpaper: .slug(file.slug), resource: file.file.resource), userLocation: .other, userContentType: .other).start()

                    return .single(wallpaper)
    
                } else {
                    return .single(nil)
                }
            }
        }
        
        let _ = (wallpaperSignal
        |> deliverOnMainQueue).start(next: { presetWallpaper in
            let _ = updatePresentationThemeSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
                let autoNightModeTriggered = context.sharedContext.currentPresentationData.with { $0 }.autoNightModeTriggered
                var currentTheme = current.currentModeTheme
                if autoNightModeTriggered {
                    currentTheme = current.currentModeAutomaticThemeSwitchSetting.theme
                }
                
                let generalThemeReference: PresentationThemeReference
                if case let .cloud(theme) = currentTheme, let settings = theme.theme.settings?.first {
                    generalThemeReference = .builtin(PresentationBuiltinThemeReference(baseTheme: settings.baseTheme))
                } else {
                    generalThemeReference = currentTheme
                }
                
                currentTheme = generalThemeReference
                var updatedTheme = current.currentModeTheme
                var updatedAutomaticThemeSwitchSetting = current.currentModeAutomaticThemeSwitchSetting
                
                if autoNightModeTriggered {
                    updatedAutomaticThemeSwitchSetting.theme = generalThemeReference
                } else {
                    updatedTheme = generalThemeReference
                }
                
                guard let _ = makePresentationTheme(mediaBox: context.sharedContext.accountManager.mediaBox, themeReference: generalThemeReference, accentColor: accentColor?.color, wallpaper: presetWallpaper, baseColor: accentColor?.baseColor) else {
                    return current
                }
                
                var themeSpecificChatWallpapers = current.themeSpecificChatWallpapers
                var themeSpecificAccentColors = current.themeSpecificAccentColors
                themeSpecificAccentColors[generalThemeReference.index] = accentColor?.withUpdatedWallpaper(presetWallpaper)
                
                if case .builtin = generalThemeReference {
                    let index = coloredThemeIndex(reference: currentTheme, accentColor: accentColor)
                    if let wallpaper = current.themeSpecificChatWallpapers[index] {
                        if wallpaper.isColorOrGradient || wallpaper.isPattern || wallpaper.isBuiltin {
                            themeSpecificChatWallpapers[index] = presetWallpaper
                        }
                    } else {
                        themeSpecificChatWallpapers[index] = presetWallpaper
                    }
                }
                
                var updated = current
                updated.currentModeTheme = updatedTheme
                updated.currentModeAutomaticThemeSwitchSetting = updatedAutomaticThemeSwitchSetting
                updated.themeSpecificAccentColors = themeSpecificAccentColors
                updated.themeSpecificChatWallpapers = themeSpecificChatWallpapers
                return updated
            }).start()
            
            presentCrossfadeControllerImpl?(true)
        })
    }
    
    if let focusOnItemTag {
        var didFocusOnItem = false
        controller.afterTransactionCompleted = { [weak controller] in
            if !didFocusOnItem, let controller {
                controller.forEachItemNode { itemNode in
                    if let itemNode = itemNode as? ItemListItemNode, let tag = itemNode.tag, tag.isEqual(to: focusOnItemTag) {
                        didFocusOnItem = true
                        itemNode.displayHighlight()
                    }
                }
            }
        }
    }
    
    return controller
}

public final class ThemeSettingsCrossfadeController: ViewController {
    private var snapshotView: UIView?
    
    private var topSnapshotView: UIView?
    private var bottomSnapshotView: UIView?
    private var sideSnapshotView: UIView?
    
    private var leftSnapshotView: UIView?
    private var rightSnapshotView: UIView?
    
    var didAppear: (() -> Void)?
    
    /// `sideInset` is the left margin; `rightSideInset` the right one when it differs (iPhone Duo's side strip
    /// makes the list's right margin wider), else the left one.
    public init(view: UIView? = nil, topOffset: CGFloat? = nil, bottomOffset: CGFloat? = nil, leftOffset: CGFloat? = nil, sideInset: CGFloat = 0.0, rightSideInset: CGFloat? = nil) {
        let rightSideInset = rightSideInset ?? sideInset
        if let view = view {
            if let leftOffset = leftOffset {
                if let view = view.snapshotView(afterScreenUpdates: false) {
                    let clipView = UIView()
                    clipView.clipsToBounds = true
                    clipView.addSubview(view)
                    
                    view.clipsToBounds = true
                    view.contentMode = .topLeft
                    
                    if let topOffset = topOffset, let bottomOffset = bottomOffset {
                        var frame = view.frame
                        frame.origin.y = topOffset
                        frame.size.width = leftOffset + sideInset
                        frame.size.height = bottomOffset - topOffset
                        clipView.frame = frame
                        
                        frame = view.frame
                        frame.origin.y = -topOffset
                        frame.size.width = leftOffset + sideInset
                        frame.size.height = bottomOffset
                        view.frame = frame
                    }
                
                    self.sideSnapshotView = clipView
                }
            }
            
            if sideInset > 0.0 {
                if let view = view.snapshotView(afterScreenUpdates: false), leftOffset == nil {
                    let clipView = UIView()
                    clipView.clipsToBounds = true
                    clipView.addSubview(view)
                    
                    view.clipsToBounds = true
                    view.contentMode = .topLeft
                    
                    if let topOffset = topOffset, let bottomOffset = bottomOffset {
                        var frame = view.frame
                        frame.origin.y = topOffset
                        frame.size.width = sideInset
                        frame.size.height = bottomOffset - topOffset
                        clipView.frame = frame
                        
                        frame = view.frame
                        frame.origin.y = -topOffset
                        frame.size.width = sideInset
                        frame.size.height = bottomOffset
                        view.frame = frame
                    }
                
                    self.leftSnapshotView = clipView
                }
                if let view = view.snapshotView(afterScreenUpdates: false) {
                    let clipView = UIView()
                    clipView.clipsToBounds = true
                    clipView.addSubview(view)
                    
                    view.clipsToBounds = true
                    view.contentMode = .topRight
                    
                    if let topOffset = topOffset, let bottomOffset = bottomOffset {
                        var frame = view.frame
                        frame.origin.x = frame.width - rightSideInset
                        frame.origin.y = topOffset
                        frame.size.width = rightSideInset
                        frame.size.height = bottomOffset - topOffset
                        clipView.frame = frame
                        
                        frame = view.frame
                        frame.origin.y = -topOffset
                        frame.size.width = rightSideInset
                        frame.size.height = bottomOffset
                        view.frame = frame
                    }
                
                    self.rightSnapshotView = clipView
                }
            }
            
            if let view = view.snapshotView(afterScreenUpdates: false) {
                view.clipsToBounds = true
                view.contentMode = .top
                if let topOffset = topOffset {
                    var frame = view.frame
                    frame.size.height = topOffset
                    view.frame = frame
                }
                self.topSnapshotView = view
            }
            
            if let view = view.snapshotView(afterScreenUpdates: false) {
                view.clipsToBounds = true
                view.contentMode = .bottom
                if let bottomOffset = bottomOffset {
                    var frame = view.frame
                    frame.origin.y = bottomOffset
                    frame.size.height -= bottomOffset
                    view.frame = frame
                }
                self.bottomSnapshotView = view
            }
        } else {
            // The screen the app is on: while iPhone Duo is unfolded `UIScreen.main` is the cover screen.
            self.snapshotView = mainWindowScreen.snapshotView(afterScreenUpdates: false)
        }
        super.init(navigationBarPresentationData: nil)
        
        self.statusBar.statusBarStyle = .Ignore
    }
    
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override public func loadDisplayNode() {
        self.displayNode = ViewControllerTracingNode()
        
        self.displayNode.backgroundColor = nil
        self.displayNode.isOpaque = false
        self.displayNode.isUserInteractionEnabled = false
        if let snapshotView = self.snapshotView {
            self.displayNode.view.addSubview(snapshotView)
        }
        if let topSnapshotView = self.topSnapshotView {
            self.displayNode.view.addSubview(topSnapshotView)
        }
        if let bottomSnapshotView = self.bottomSnapshotView {
            self.displayNode.view.addSubview(bottomSnapshotView)
        }
        if let sideSnapshotView = self.sideSnapshotView {
             self.displayNode.view.addSubview(sideSnapshotView)
        }
        if let leftSnapshotView = self.leftSnapshotView {
             self.displayNode.view.addSubview(leftSnapshotView)
        }
        if let rightSnapshotView = self.rightSnapshotView {
             self.displayNode.view.addSubview(rightSnapshotView)
        }
    }
    
    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        self.displayNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { [weak self] _ in
            self?.presentingViewController?.dismiss(animated: false, completion: nil)
        })
        
        self.didAppear?()
    }
}

private final class ContextControllerContentSourceImpl: ContextControllerContentSource {
    let controller: ViewController
    weak var sourceNode: ASDisplayNode?
    
    let navigationController: NavigationController? = nil
    
    let passthroughTouches: Bool = false
    
    init(controller: ViewController, sourceNode: ASDisplayNode?) {
        self.controller = controller
        self.sourceNode = sourceNode
    }
    
    func transitionInfo() -> ContextControllerTakeControllerInfo? {
        let sourceNode = self.sourceNode
        return ContextControllerTakeControllerInfo(contentAreaInScreenSpace: CGRect(origin: CGPoint(), size: CGSize(width: 10.0, height: 10.0)), sourceNode: { [weak sourceNode] in
            if let sourceNode = sourceNode {
                return (sourceNode.view, sourceNode.bounds)
            } else {
                return nil
            }
        })
    }
    
    func animatedIn() {
    }
}

// Studio uses the same production preview, sliders and icon picker as Appearance.
// Only the explicit Apply action crosses the persistence boundary.
private struct BananaStudioDraft: Equatable {
    var theme: PresentationBuiltinThemeReference?
    var systemFont: Bool
    var fontSize: PresentationFontSize
    var radius: Int
    var merge: Bool
    var iconName: String?
}

private func bananaStudioApplyingDraft(initial: BananaStudioDraft, selection: BananaStudioDraft, to current: PresentationThemeSettings) -> PresentationThemeSettings {
    var current = current
    if let theme = selection.theme { current = selectingTheme(.builtin(theme), in: current) }
    if selection.systemFont != initial.systemFont { current.useSystemFont = selection.systemFont }
    if selection.fontSize != initial.fontSize { current.fontSize = selection.fontSize }
    if selection.radius != initial.radius {
        let radius = max(4, min(30, selection.radius))
        current.chatBubbleSettings.mainRadius = Int32(radius)
        current.chatBubbleSettings.auxiliaryRadius = Int32(floor(4.0 + (Double(radius) - 4.0) * 0.4))
    }
    if selection.merge != initial.merge { current.chatBubbleSettings.mergeBubbleCorners = selection.merge }
    return current
}

private func bananaStudioPreviewMessages(strings: PresentationStrings, russian: Bool) -> [ChatPreviewMessageItem] {
    return [
        ChatPreviewMessageItem(outgoing: false, reply: nil, text: strings.Appearance_PreviewIncomingText, nameColor: .preset(.blue), backgroundEmojiId: nil),
        ChatPreviewMessageItem(outgoing: true, reply: nil, text: strings.Appearance_PreviewOutgoingText, nameColor: .preset(.blue), backgroundEmojiId: nil),
        ChatPreviewMessageItem(outgoing: true, reply: nil, text: russian ? "Отлично, договорились!" : "Sounds good!", nameColor: .preset(.blue), backgroundEmojiId: nil)
    ]
}

private struct BananaStudioEntry: ItemListNodeEntry {
    enum Kind {
        case preview
        case theme(PresentationBuiltinThemeReference?, String)
        case automatic
        case size
        case corners
        case merge
        case icons
        case reset
        case viewPreview
        case note
        case header(String)
    }
    let stableId: Int32
    let section: ItemListSectionId
    let kind: Kind
    let draft: BananaStudioDraft
    let data: PresentationData
    let previewTheme: PresentationTheme
    let wallpaper: TelegramWallpaper
    let corners: PresentationChatBubbleCorners
    let icons: [PresentationAppIcon]
    let context: AccountContext
    let update: ((inout BananaStudioDraft) -> Void) -> Void
    let reset: () -> Void
    let viewPreview: () -> Void

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.stableId < rhs.stableId }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.stableId == rhs.stableId && lhs.draft == rhs.draft && lhs.data.theme === rhs.data.theme && lhs.data.strings === rhs.data.strings && lhs.previewTheme === rhs.previewTheme && lhs.wallpaper == rhs.wallpaper && lhs.corners == rhs.corners && lhs.data.chatFontSize == rhs.data.chatFontSize && lhs.data.listsFontSize == rhs.data.listsFontSize
    }
    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let strings = data.strings
        let russian = ForkPresentationLanguage.prefersRussianStrings
        switch kind {
        case .preview:
            return ThemeSettingsChatPreviewItem(context: context, systemStyle: .glass, theme: previewTheme, componentTheme: previewTheme, strings: strings, sectionId: section, fontSize: draft.systemFont ? PresentationFontSize(systemFontSize: UIFont.preferredFont(forTextStyle: .body).pointSize) : draft.fontSize, chatBubbleCorners: corners, wallpaper: wallpaper, dateTimeFormat: data.dateTimeFormat, nameDisplayOrder: data.nameDisplayOrder, messageItems: bananaStudioPreviewMessages(strings: strings, russian: russian))
        case let .theme(reference, title):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, icon: reference.flatMap { defaultSwatchImages[$0] }, title: title, style: .right, checked: draft.theme == reference, accessibilityIdentifier: "studio.theme.\(stableId)" + (draft.theme == reference ? ".selected" : ""), zeroSeparatorInsets: false, sectionId: section, action: { update { $0.theme = reference } })
        case .automatic:
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: strings.Appearance_TextSize_Automatic, value: draft.systemFont, sectionId: section, style: .blocks, updated: { value in update { $0.systemFont = value } }, rowWideToggle: true)
        case .size:
            return ThemeSettingsFontSizeItem(theme: data.theme, fontSize: draft.systemFont ? PresentationFontSize(systemFontSize: UIFont.preferredFont(forTextStyle: .body).pointSize) : draft.fontSize, enabled: !draft.systemFont, sectionId: section, updated: { value in update { $0.fontSize = value } }, accessibilityLabel: strings.Appearance_TextSizeSetting, accessibilitySizeUnits: "pt")
        case .corners:
            return BubbleSettingsRadiusItem(theme: data.theme, accessibilityLabel: strings.Appearance_BubbleCornersSetting, listFontSize: data.listsFontSize.baseDisplaySize, value: draft.radius, enabled: true, sectionId: section, updated: { value in update { $0.radius = max(4, min(30, value)) } })
        case .merge:
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: strings.Appearance_BubbleCorners_AdjustAdjacent, value: draft.merge, sectionId: section, style: .blocks, updated: { value in update { $0.merge = value } }, rowWideToggle: true)
        case .icons:
            return ThemeSettingsAppIconItem(theme: data.theme, strings: strings, listFontSize: data.listsFontSize.baseDisplaySize, systemStyle: .glass, sectionId: section, icons: icons, isPremium: true, currentIconName: draft.iconName, updated: { icon in update { $0.iconName = icon.name } }, tag: nil)
        case .viewPreview:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: russian ? "К предпросмотру" : "View preview", kind: .generic, alignment: .natural, sectionId: section, style: .blocks, action: viewPreview)
        case .reset:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: russian ? "Отменить изменения предпросмотра" : "Reset preview changes", kind: .generic, alignment: .natural, sectionId: section, style: .blocks, action: reset)
        case .note:
            return ItemListTextItem(presentationData: presentationData, text: .plain(russian ? "Изменения сохраняются после нажатия «Применить». Иконку подтверждает iOS; если смена иконки не удастся, остальные изменения сохранятся." : "Changes are saved when you tap Apply. iOS confirms the app icon; other changes remain saved if the icon cannot be changed."), sectionId: section)
        case let .header(title):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: title, sectionId: section)
        }
    }
}

private func bananaStudioController(context: AccountContext, settings: PresentationThemeSettings, icons: [PresentationAppIcon], currentIcon: String?, selectIcon: @escaping (PresentationAppIcon) -> Void) -> ViewController {
    let initial = BananaStudioDraft(theme: nil, systemFont: settings.useSystemFont, fontSize: settings.fontSize, radius: Int(settings.chatBubbleSettings.mainRadius), merge: settings.chatBubbleSettings.mergeBubbleCorners, iconName: currentIcon)
    var draft = initial
    let changes = ValuePromise(initial, ignoreRepeated: true)
    var committing = false
    var close: (() -> Void)?
    var scrollToPreview: (() -> Void)?
    let update: ((inout BananaStudioDraft) -> Void) -> Void = { f in
        guard !committing else { return }
        f(&draft)
        changes.set(draft)
    }
    let reset: () -> Void = { update { $0 = initial }; scrollToPreview?() }
    // Render each built-in candidate only once. Saved accent and wallpaper overrides are retained.
    var previews: [PresentationBuiltinThemeReference: (PresentationTheme, TelegramWallpaper)] = [:]
    let options: [PresentationBuiltinThemeReference] = [.bananaGramCream, .bananaGramGraphite, .dayClassic, .day, .night, .nightAccent, .neutral, .neutralNight, .bananaGramSnow, .bananaGramHalloween]
    func preview(for builtin: PresentationBuiltinThemeReference) -> (PresentationTheme, TelegramWallpaper)? {
        if let cached = previews[builtin] { return cached }
        let reference = PresentationThemeReference.builtin(builtin)
        let accent = settings.themeSpecificAccentColors[reference.index]
        guard let theme = makePresentationTheme(mediaBox: context.sharedContext.accountManager.mediaBox, themeReference: reference, baseTheme: settings.themePreferredBaseTheme[reference.index], accentColor: accent?.color, bubbleColors: accent?.customBubbleColors ?? [], baseColor: accent?.baseColor) else { return nil }
        let wallpaper = settings.themeSpecificChatWallpapers[coloredThemeIndex(reference: reference, accentColor: accent)] ?? settings.themeSpecificChatWallpapers[reference.index] ?? theme.chat.defaultWallpaper
        previews[builtin] = (theme, wallpaper)
        return (theme, wallpaper)
    }
    let apply: () -> Void = {
        guard !committing else { return }
        committing = true
        let selection = draft
        let _ = (updatePresentationThemeSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            return bananaStudioApplyingDraft(initial: initial, selection: selection, to: current)
        }) |> deliverOnMainQueue).start(completed: {
            if selection.theme != nil {
                let _ = applyTheme(accountManager: context.sharedContext.accountManager, account: context.account, theme: nil).start()
            }
            if selection.iconName != initial.iconName, let icon = icons.first(where: { $0.name == selection.iconName }) {
                selectIcon(icon)
            }
            close?()
        })
    }
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, changes.get()) |> map { data, draft -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let russian = ForkPresentationLanguage.prefersRussianStrings
        let selected = draft.theme.flatMap { preview(for: $0) }
        var bubbleSettings = settings.chatBubbleSettings
        bubbleSettings.mainRadius = Int32(max(4, min(30, draft.radius)))
        bubbleSettings.mergeBubbleCorners = draft.merge
        let corners = higChatBubbleCorners(from: bubbleSettings)
        func row(_ id: Int32, _ section: Int32, _ kind: BananaStudioEntry.Kind) -> BananaStudioEntry {
            BananaStudioEntry(stableId: id, section: section, kind: kind, draft: draft, data: data, previewTheme: selected?.0 ?? data.theme, wallpaper: selected?.1 ?? data.chatWallpaper, corners: corners, icons: icons, context: context, update: update, reset: reset, viewPreview: { scrollToPreview?() })
        }
        var rows: [BananaStudioEntry] = []
        let titles = russian
            ? ["BananaGram Cream", "BananaGram Graphite", "Классическая", "Дневная", "Ночная", "Тонированная", "Светлая нейтральная", "Тёмная нейтральная", "Новый год: светлая", "Новый год: тёмная"]
            : ["BananaGram Cream", "BananaGram Graphite", "Classic", "Day", "Night", "Tinted", "Neutral Light", "Neutral Dark", "New Year Light", "New Year Dark"]
        let previewTitle = draft.theme.flatMap { option in options.firstIndex(of: option).map { titles[$0] } } ?? (russian ? "Текущая тема" : "Current theme")
        rows.append(row(-1, 0, .header((russian ? "Предпросмотр" : "Preview") + " · " + previewTitle)))
        rows.append(row(0, 0, .preview))
        rows.append(row(1, 0, .note))
        rows.append(row(2, 1, .theme(nil, russian ? "Текущая тема" : "Current theme")))
        for index in 0..<2 { rows.append(row(Int32(3 + index), 1, .theme(options[index], titles[index]))) }
        rows.append(row(19, 2, .header(data.strings.Appearance_TextSizeSetting)))
        rows.append(row(20, 2, .automatic))
        rows.append(row(21, 2, .size))
        if settings.chatBubbleSettings.bubbleMode {
            rows.append(row(22, 3, .header(data.strings.Appearance_BubbleCornersSetting)))
            rows.append(row(23, 3, .corners))
            rows.append(row(24, 3, .merge))
        }
        if !icons.isEmpty {
            rows.append(row(25, 4, .header(data.strings.Appearance_AppIcon)))
            rows.append(row(26, 4, .icons))
        }
        rows.append(row(28, 4, .viewPreview))
        rows.append(row(29, 5, .header(russian ? "Другие темы" : "Other themes")))
        for index in 2..<options.count {
            rows.append(row(Int32(30 + index), 5, .theme(options[index], titles[index])))
        }
        rows.append(row(50, 6, .reset))
        let header = ItemListControllerState(presentationData: ItemListPresentationData(data), title: .text("Banana Studio"), leftNavigationButton: ItemListNavigationButton(content: .text(data.strings.Common_Cancel), style: .regular, enabled: true, action: { if !committing { close?() } }), rightNavigationButton: ItemListNavigationButton(content: .text(russian ? "Применить" : "Apply"), style: .bold, enabled: draft != initial, action: apply), backNavigationButton: nil)
        return (header, (ItemListNodeState(presentationData: ItemListPresentationData(data), entries: rows, style: .blocks, animateChanges: false), ()))
    }
    let controller = ItemListController(context: context, state: signal)
    close = { [weak controller] in
        _ = controller?.navigationController?.popViewController(animated: true)
    }
    scrollToPreview = { [weak controller] in
        guard let node = controller?.displayNode as? ItemListControllerNode else { return }
        let data = context.sharedContext.currentPresentationData.with { $0 }
        node.listNode.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], scrollToItem: ListViewScrollToItem(index: 0, position: .top(0.0), animated: !data.reduceMotion && !UIAccessibility.isReduceMotionEnabled, curve: .Default(duration: nil), directionHint: .Up), updateSizeAndInsets: nil, stationaryItemRange: nil, updateOpaqueState: nil, completion: { _ in })
    }
    return controller
}
