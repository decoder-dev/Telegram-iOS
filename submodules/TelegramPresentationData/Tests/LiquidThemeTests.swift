import Foundation
import UIKit
import XCTest
import Display
import Postbox
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences

final class LiquidThemeTests: XCTestCase {
    private static let mediaBox = MediaBox(
        basePath: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path,
        isMainProcess: false
    )

    private func theme(_ reference: PresentationBuiltinThemeReference, accent: UIColor? = nil, bubbles: [UInt32] = [], wallpaper: TelegramWallpaper? = nil) throws -> PresentationTheme {
        return try XCTUnwrap(makePresentationTheme(mediaBox: Self.mediaBox, themeReference: .builtin(reference), accentColor: accent, bubbleColors: bubbles, wallpaper: wallpaper))
    }

    func testDarkIncomingSemanticInkOnActualBubbleFill() {
        func luminance(_ color: UIColor) -> CGFloat {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: nil))
            func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
        func ratio(_ color: UIColor, on surface: UIColor) -> CGFloat {
            let composite = surface.mixedWith(color.withAlphaComponent(1), alpha: color.cgColor.alpha)
            let a = luminance(composite), b = luminance(surface)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        func overWhite(_ color: UIColor) -> UIColor {
            let c = color.components
            func channel(_ value: CGFloat) -> CGFloat {
                let linear = value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
                let composed = c.a * linear + 1.0 - c.a
                return composed <= 0.0031308 ? 12.92 * composed : 1.055 * pow(composed, 1.0 / 2.4) - 0.055
            }
            return UIColor(red: channel(c.r), green: channel(c.g), blue: channel(c.b), alpha: 1.0)
        }
        let accent = UIColor(rgb: 0x8357a8)
        let tinted = customizeDefaultDarkTintedPresentationTheme(theme: makeDefaultDarkTintedPresentationTheme(preview: false), editing: true, title: nil, accentColor: accent, backgroundColors: [], bubbleColors: [0x8357a8], animateBubbleColors: false)
        let night = customizeDefaultDarkPresentationTheme(theme: makeDefaultDarkPresentationTheme(preview: false), editing: true, title: nil, accentColor: accent, backgroundColors: [], bubbleColors: [0x8357a8], animateBubbleColors: false)
        XCTAssertEqual(tinted.chat.message.incoming.bubble.withoutWallpaper.fill.first?.rgb, 0x2c2c2e)
        let baseNight = makeDefaultDarkPresentationTheme(preview: false)
        XCTAssertEqual(baseNight.chat.message.incoming.bubble.withWallpaper.fill.first?.components.a ?? 0, 0.9, accuracy: 0.001)
        for theme in [tinted, night, makeDefaultDarkTintedPresentationTheme(preview: false), baseNight] {
            let incoming = theme.chat.message.incoming
            for fill in incoming.bubble.withWallpaper.fill + incoming.bubble.withoutWallpaper.fill {
                let surface = overWhite(fill)
                for color in [incoming.primaryTextColor, incoming.secondaryTextColor, incoming.linkTextColor, incoming.accentTextColor, incoming.fileTitleColor, incoming.fileDescriptionColor, incoming.fileDurationColor, incoming.pendingActivityColor] {
                    XCTAssertGreaterThanOrEqual(ratio(color, on: surface), 4.49)
                }
                for color in [incoming.accentControlColor, incoming.mediaActiveControlColor, incoming.mediaInactiveControlColor] {
                    XCTAssertGreaterThanOrEqual(ratio(color, on: surface), 2.99)
                }
            }
        }
    }

    func testLiquidDefaultsKeepTheStockMessageColors() throws {
        for reference: PresentationBuiltinThemeReference in [.dayClassic, .day, .night] {
            let theme = try self.theme(reference)
            let dark = theme.overallDarkAppearance
            XCTAssertEqual(theme.chat.message.incoming.bubble.withoutWallpaper.fill.first?.rgb, dark ? 0x2C2C2E : 0xE9E9EB)
            XCTAssertEqual(theme.chat.message.outgoing.bubble.withoutWallpaper.fill.first?.rgb, dark ? 0x0865CA : reference == .dayClassic ? 0x08745B : 0x0069DF)
            XCTAssertEqual(theme.chat.message.outgoing.primaryTextColor.rgb, 0xFFFFFF)
        }
    }

    func testReactionAndPollForegroundsRemainOpaqueAfterCustomization() throws {
        for reference: PresentationBuiltinThemeReference in [.dayClassic, .day, .night] {
            let theme = try self.theme(reference, wallpaper: .color(0x17384B))
            let expected: UInt32 = theme.overallDarkAppearance ? 0x081523 : 0xFFFFFF
            for colors in [theme.chat.message.incoming, theme.chat.message.outgoing] {
                XCTAssertEqual(colors.bubble.withWallpaper.reactionActiveForeground.rgb, expected)
                XCTAssertEqual(colors.bubble.withWallpaper.reactionActiveForeground.alpha, 1.0)
                XCTAssertEqual(colors.bubble.withoutWallpaper.reactionActiveForeground.alpha, 1.0)
                XCTAssertEqual(colors.polls.barIconForeground.alpha, 1.0)
            }
        }
    }

    func testExplicitAccentAndMessageColorsArePreserved() throws {
        let theme = try self.theme(.day, accent: UIColor(rgb: 0x137249), bubbles: [0xFCE9AF])
        XCTAssertEqual(theme.list.itemAccentColor.rgb, 0x137249)
        XCTAssertEqual(theme.chat.message.outgoing.bubble.withoutWallpaper.fill.first?.rgb, 0xFCE9AF)
    }

    func testCustomizedDarkOutgoingReactionCountersFollowMessageText() throws {
        for reference: PresentationBuiltinThemeReference in [.night, .nightAccent] {
            for (fill, expected): (UInt32, UInt32) in [(0xFFFFFF, 0x000000), (0x313131, 0xFFFFFF)] {
                let theme = try self.theme(reference, accent: UIColor(rgb: 0x3E88F7), bubbles: [fill])
                let outgoing = theme.chat.message.outgoing
                XCTAssertEqual(outgoing.primaryTextColor.rgb, expected)
                for colors in [outgoing.bubble.withWallpaper, outgoing.bubble.withoutWallpaper] {
                    XCTAssertEqual(colors.reactionInactiveForeground.rgb, expected)
                    XCTAssertEqual(colors.reactionInactiveForeground.alpha, 1)
                    XCTAssertEqual(colors.reactionInactiveBackground.rgb, expected)
                    XCTAssertEqual(colors.reactionActiveBackground.rgb, expected)
                    XCTAssertEqual(colors.reactionActiveForeground.alpha, 0)
                }
            }
        }
    }

    func testTintedDarkSemanticInkContrastAcrossCustomAccents() {
        func ratio(_ foreground: UIColor, _ background: UIColor) -> CGFloat {
            let f = foreground.components
            let b = background.components
            func linear(_ value: CGFloat) -> CGFloat {
                let c = max(0.0, min(1.0, value))
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            func luminance(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGFloat {
                return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
            }
            let fl = luminance(f.r * f.a + b.r * (1.0 - f.a), f.g * f.a + b.g * (1.0 - f.a), f.b * f.a + b.b * (1.0 - f.a))
            let bl = luminance(b.r, b.g, b.b)
            return (max(fl, bl) + 0.05) / (min(fl, bl) + 0.05)
        }
        let accents: [UInt32] = [0x000000, 0x111111, 0x2ea6ff, 0x8457a8, 0xffffff, 0x00ff00, 0xff0000, 0xffff00, 0x0000ff, 0x583920]
        let original = makeDefaultDarkTintedPresentationTheme(preview: false)
        let themes = [original] + accents.map { accent in
            customizeDefaultDarkTintedPresentationTheme(theme: original, editing: false, title: nil, accentColor: UIColor(rgb: accent), backgroundColors: [], bubbleColors: [], animateBubbleColors: false)
        }
        for theme in themes {
            let list = theme.list
            for surface in [list.blocksBackgroundColor, list.itemBlocksBackgroundColor, list.itemModalBlocksBackgroundColor] {
                for ink in [list.sectionHeaderTextColor, list.freeTextColor, list.itemSecondaryTextColor, list.itemAccentColor, list.itemPlaceholderTextColor] {
                    XCTAssertGreaterThanOrEqual(ratio(ink, surface), 4.5)
                }
                XCTAssertGreaterThanOrEqual(ratio(list.controlSecondaryColor, surface), 3.0)
            }
            let nav = theme.rootController.navigationBar
            let bar = nav.opaqueBackgroundColor.mixedWith(.white, alpha: 0.1)
            XCTAssertGreaterThanOrEqual(ratio(nav.buttonColor, bar), 4.5)
            XCTAssertGreaterThanOrEqual(ratio(nav.secondaryTextColor, bar), 4.5)
            XCTAssertGreaterThanOrEqual(ratio(theme.rootController.tabBar.selectedTextColor, bar), 4.5)
            let search = theme.rootController.navigationSearchBar
            let searchSurface = bar.mixedWith(.white, alpha: 0.1)
            XCTAssertGreaterThanOrEqual(ratio(search.inputPlaceholderTextColor, searchSurface), 4.5)
            XCTAssertGreaterThanOrEqual(ratio(search.inputClearButtonColor, searchSurface), 3.0)
            let badge = theme.chatList
            XCTAssertGreaterThanOrEqual(ratio(badge.unreadBadgeActiveTextColor, badge.unreadBadgeActiveBackgroundColor), 4.5)
        }
    }

    func testExplicitWallpaperIsPreservedWithDefaultColors() throws {
        let wallpaper = TelegramWallpaper.color(0x17384B)
        let theme = try self.theme(.dayClassic, wallpaper: wallpaper)
        XCTAssertEqual(theme.chat.defaultWallpaper, wallpaper)
        XCTAssertEqual(theme.chat.message.outgoing.bubble.withoutWallpaper.fill.first?.rgb, 0x08745B)
    }

    func testStartupThemeUsesTheSamePaletteAsClassic() throws {
        let theme = try self.theme(.dayClassic)
        XCTAssertEqual(defaultPresentationTheme.list.plainBackgroundColor, theme.list.plainBackgroundColor)
        XCTAssertEqual(defaultPresentationTheme.chat.message.incoming.primaryTextColor, theme.chat.message.incoming.primaryTextColor)
        XCTAssertEqual(defaultPresentationTheme.chat.message.outgoing.bubble.withoutWallpaper.fill, theme.chat.message.outgoing.bubble.withoutWallpaper.fill)
    }

    func testCustomThemeBasesDoNotInheritLiquidColors() {
        let reference = PresentationThemeReference.local(PresentationLocalTheme(title: "Imported", resource: LocalFileMediaResource(fileId: 42), resolvedWallpaper: nil))
        for builtin: PresentationBuiltinThemeReference in [.dayClassic, .day, .night] {
            let stock = builtin == .night
                ? makeDefaultDarkPresentationTheme(extendingThemeReference: reference, preview: false)
                : makeDefaultDayPresentationTheme(extendingThemeReference: reference, serviceBackgroundColor: nil, day: builtin == .day, preview: false)
            let theme = makeDefaultPresentationTheme(reference: builtin, extendingThemeReference: reference, serviceBackgroundColor: nil)
            XCTAssertEqual(theme.list.itemPrimaryTextColor, stock.list.itemPrimaryTextColor)
            XCTAssertEqual(theme.chatList.backgroundColor, stock.chatList.backgroundColor)
            XCTAssertEqual(theme.chat.message.outgoing.bubble.withoutWallpaper.fill, stock.chat.message.outgoing.bubble.withoutWallpaper.fill)
            XCTAssertEqual(theme.chat.defaultWallpaper, stock.chat.defaultWallpaper)
        }
    }

    func testCloudSettingsPreserveStockFallbacksAndExplicitColors() throws {
        let settings = TelegramThemeSettings(baseTheme: .day, accentColor: 0xFF137249, outgoingAccentColor: nil, messageColors: [0xFCE9AF], animateMessageColors: false, wallpaper: .color(0x17384B))
        let stock = makeDefaultDayPresentationTheme(serviceBackgroundColor: nil, day: true, preview: false)
        let expected = customizePresentationTheme(stock, editing: true, accentColor: UIColor(argb: settings.accentColor), outgoingAccentColor: nil, backgroundColors: [], bubbleColors: settings.messageColors, animateBubbleColors: false, wallpaper: settings.wallpaper)
        let theme = try XCTUnwrap(makePresentationTheme(settings: settings))
        XCTAssertEqual(theme.list.itemPrimaryTextColor, expected.list.itemPrimaryTextColor)
        XCTAssertEqual(theme.chatList.backgroundColor, expected.chatList.backgroundColor)
        XCTAssertEqual(theme.list.itemAccentColor.rgb, 0x137249)
        XCTAssertEqual(theme.chat.message.outgoing.bubble.withoutWallpaper.fill.first?.rgb, 0xFCE9AF)
        XCTAssertEqual(theme.chat.defaultWallpaper, settings.wallpaper)
    }

    func testImportedThemeOmissionsUseStockFallbacks() throws {
        let stock = makeDefaultDayPresentationTheme(serviceBackgroundColor: defaultServiceBackgroundColor, day: true, preview: false)
        let encoded = try XCTUnwrap(encodePresentationTheme(stock))
        let olderTheme = encoded.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("  modalBlocksBg:") }
            .joined(separator: "\n")
        let theme = try XCTUnwrap(makePresentationTheme(data: Data(olderTheme.utf8)))
        XCTAssertEqual(theme.list.modalBlocksBackgroundColor, stock.list.blocksBackgroundColor)
    }

    func testBrandedThemesKeepTheirPalettes() throws {
        let cream = try self.theme(.bananaGramCream)
        let graphite = try self.theme(.bananaGramGraphite)
        let halloween = try self.theme(.bananaGramHalloween)
        XCTAssertEqual(cream.list.itemPrimaryTextColor.rgb, 0x3A3430)
        XCTAssertEqual(graphite.list.itemPrimaryTextColor.rgb, 0xEFEBE0)
        XCTAssertEqual(halloween.list.itemPrimaryTextColor.rgb, 0xF4FAF9)
    }

    func testSettingsControlsRemainVisibleWhenPressed() throws {
        for reference: PresentationBuiltinThemeReference in [.dayClassic, .day, .night, .nightAccent, .neutral, .neutralNight, .bananaGramCream, .bananaGramGraphite, .bananaGramSnow, .bananaGramHalloween] {
            let list = try self.theme(reference).list
            let toggle = list.itemSwitchColors
            for background in [list.itemBlocksBackgroundColor, list.itemModalBlocksBackgroundColor, list.itemHighlightedBackgroundColor] {
                for control in [list.disclosureArrowColor, toggle.frameColor, toggle.contentColor] {
                    XCTAssertGreaterThanOrEqual(self.contrast(control, background), 3.0, "\(reference)")
                }
            }
            XCTAssertGreaterThanOrEqual(self.contrast(toggle.handleColor, toggle.contentColor), 3.0)
        }
    }

    func testNavigationPreservesSeparateControlTitleAndBadgeRoles() throws {
        for reference: PresentationBuiltinThemeReference in [.dayClassic, .day, .night, .bananaGramCream, .bananaGramGraphite, .bananaGramSnow, .bananaGramHalloween] {
            let theme = try self.theme(reference)
            let colors = theme.rootController.navigationBar
            let navigation = NavigationBarTheme(rootControllerTheme: theme)
            XCTAssertEqual(navigation.buttonColor.rgb, colors.buttonColor.rgb)
            XCTAssertEqual(navigation.disabledButtonColor, colors.disabledButtonColor)
            XCTAssertEqual(navigation.primaryTextColor.rgb, colors.primaryTextColor.rgb)
            XCTAssertEqual(navigation.badgeBackgroundColor.rgb, colors.badgeBackgroundColor.rgb)
            XCTAssertEqual(navigation.badgeTextColor.rgb, colors.badgeTextColor.rgb)
            let hiddenBadge = NavigationBarTheme(rootControllerTheme: theme, hideBadge: true)
            XCTAssertEqual(hiddenBadge.badgeBackgroundColor.alpha, 0.0)
            XCTAssertEqual(hiddenBadge.badgeTextColor.alpha, 0.0)
        }
    }

    func testSecondaryComposerAndMenusShareContentSurfaces() throws {
        let wallpapers: [TelegramWallpaper?] = [nil, .color(0x17384B)]
        for reference: PresentationBuiltinThemeReference in [.dayClassic, .day, .night] {
            for wallpaper in wallpapers {
                let theme = try self.theme(reference, wallpaper: wallpaper)
                let list = theme.list
                let media = theme.chat.inputMediaPanel
                XCTAssertEqual(media.backgroundColor, list.itemBlocksBackgroundColor)
                XCTAssertEqual(media.stickersBackgroundColor, media.gifsBackgroundColor)
                XCTAssertEqual(media.stickersSearchPrimaryColor, list.itemPrimaryTextColor)
                XCTAssertEqual(media.stickersSearchPlaceholderColor, list.itemSecondaryTextColor)
                XCTAssertEqual(theme.chat.inputButtonPanel.buttonTextColor, list.itemPrimaryTextColor)
                XCTAssertEqual(theme.actionSheet.inputTextColor, list.itemPrimaryTextColor)
                XCTAssertEqual(theme.actionSheet.inputPlaceholderColor, list.itemSecondaryTextColor)
                XCTAssertEqual(theme.actionSheet.itemBackgroundColor, list.itemBlocksBackgroundColor)
                XCTAssertEqual(theme.contextMenu.itemBackgroundColor, list.itemBlocksBackgroundColor)
                XCTAssertEqual(theme.contextMenu.primaryColor, list.itemPrimaryTextColor)
                XCTAssertEqual(theme.contextMenu.badgeFillColor, list.itemCheckColors.fillColor)
                XCTAssertEqual(theme.contextMenu.badgeForegroundColor, list.itemCheckColors.foregroundColor)
            }
        }
    }

    func testQuizMarksRemainLegibleForEveryResult() throws {
        let wallpapers: [TelegramWallpaper?] = [nil, .color(0x17384B)]
        for reference: PresentationBuiltinThemeReference in [.dayClassic, .day, .night] {
            for wallpaper in wallpapers {
                let theme = try self.theme(reference, wallpaper: wallpaper)
                for colors in [theme.chat.message.incoming.polls, theme.chat.message.outgoing.polls] {
                    XCTAssertEqual(colors.barIconForeground.alpha, 1.0)
                    for fill in [colors.bar, colors.barPositive, colors.barNegative] {
                        XCTAssertGreaterThanOrEqual(self.contrast(colors.barIconForeground, fill), 4.5)
                    }
                }
            }
        }
    }

    func testClassicAndWhiteHaveDistinctWallpapersAndBubbles() throws {
        let classic = try self.theme(.dayClassic).chat
        let white = try self.theme(.day).chat
        XCTAssertNotEqual(classic.defaultWallpaper, white.defaultWallpaper)
        XCTAssertNotEqual(classic.message.outgoing.bubble.withWallpaper.fill, white.message.outgoing.bubble.withWallpaper.fill)
        XCTAssertGreaterThanOrEqual(self.contrast(.white, try XCTUnwrap(classic.message.outgoing.bubble.withWallpaper.fill.first)), 4.5)
    }

    func testTintedTimeAndChecksContrastWithRenderedFill() throws {
        for stops: [UInt32] in [[], [0xffffff, 0x111111], [0, 0xffffff], [0x808080], [0x3c6a97]] {
            let message = try self.theme(.nightAccent, bubbles: stops).chat.message
            let fill = try XCTUnwrap(message.outgoing.bubble.withWallpaper.fill.first)
            for color in [message.outgoing.primaryTextColor, message.outgoing.secondaryTextColor, message.outgoingCheckColor, message.outgoing.fileDurationColor] {
                XCTAssertGreaterThanOrEqual(self.contrast(color, fill), 4.5)
            }
        }
    }

    private func contrast(_ first: UIColor, _ second: UIColor) -> CGFloat {
        func luminance(_ color: UIColor) -> CGFloat {
            var red: CGFloat = 0.0
            var green: CGFloat = 0.0
            var blue: CGFloat = 0.0
            var alpha: CGFloat = 0.0
            XCTAssertTrue(color.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
            XCTAssertEqual(alpha, 1.0)
            func linear(_ value: CGFloat) -> CGFloat {
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return linear(red) * 0.2126 + linear(green) * 0.7152 + linear(blue) * 0.0722
        }
        let firstValue = luminance(first)
        let secondValue = luminance(second)
        return (max(firstValue, secondValue) + 0.05) / (min(firstValue, secondValue) + 0.05)
    }

}
