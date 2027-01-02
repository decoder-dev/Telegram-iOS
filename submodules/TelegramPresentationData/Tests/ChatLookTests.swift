import Foundation
import UIKit
import XCTest
import Postbox
import TelegramCore
import TelegramUIPreferences
import TelegramPresentationData

/// `resolveChatLook`: the chat screen's rule for a chat's theme and wallpaper, which the profile's chat tabs share.
final class ChatLookTests: XCTestCase {
    // Keep this suite self-contained: NeutralThemeTests (which supplied the old helper)
    // is not part of the LiquidThemeTests Bazel target.
    private let mediaBox: MediaBox = {
        let path = NSTemporaryDirectory() + "ChatLookTests-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return MediaBox(basePath: path, isMainProcess: false)
    }()
    private let baseTheme = makeDefaultPresentationTheme(reference: .dayClassic, serviceBackgroundColor: nil)

    private func inputs(
        bubbleMode: Bool = true,
        chatThemes: [TelegramTheme] = [],
        chatTheme: ChatTheme? = nil,
        chatWallpaper: TelegramWallpaper? = nil,
        isAccountPeer: Bool = false,
        forcesBubbleFreeMode: Bool = false,
        forcedWallpaper: TelegramWallpaper? = nil,
        usesLocalAppearance: Bool = true,
        chatThemePreview: ChatTheme? = nil
    ) -> ChatLookInputs {
        let corners = PresentationChatBubbleCorners(mainRadius: 16.0, auxiliaryRadius: 8.0, mergeBubbleCorners: true, bubbleMode: bubbleMode)
        return ChatLookInputs(
            base: ChatLook(theme: self.baseTheme, wallpaper: .color(0xffffff), bubbleCorners: corners),
            autoNightModeTriggered: false,
            themeSettings: PresentationThemeSettings.defaultSettings,
            chatThemes: chatThemes,
            chatTheme: chatTheme,
            chatWallpaper: chatWallpaper,
            chatThemePreview: chatThemePreview,
            darkAppearancePreview: nil,
            isAccountPeer: isAccountPeer,
            forcesBubbleFreeMode: forcesBubbleFreeMode,
            forcedTheme: nil,
            forcedWallpaper: forcedWallpaper,
            usesLocalAppearance: usesLocalAppearance
        )
    }

    private var homeTheme: TelegramTheme {
        return TelegramTheme(id: 1, accessHash: 0, slug: "home", emoticon: "🏠", title: "Home", file: nil, settings: [TelegramThemeSettings(baseTheme: .classic, accentColor: 0xff0000, outgoingAccentColor: nil, messageColors: [0x00ff00], animateMessageColors: false, wallpaper: .color(0x0000ff))], isCreator: false, isDefault: false, installCount: nil)
    }

    func testLocalAppearanceIsDefaultAndPreservesBaseLookOnPeerUpdates() {
        let cache = ChatLookCache()
        let resources = ChatLookThemeResources(mediaBox: self.mediaBox)
        let baseline = resolveChatLook(self.inputs(), resources: resources, cache: cache)
        let wallpapers: [TelegramWallpaper] = [.color(0x123456), .emoticon("🏠")]
        for wallpaper in wallpapers {
            let updated = resolveChatLook(self.inputs(chatThemes: [self.homeTheme], chatTheme: .emoticon("🏠"), chatWallpaper: wallpaper), resources: resources, cache: cache)
            XCTAssertTrue(updated.look.theme === baseline.look.theme)
            XCTAssertEqual(updated.look.wallpaper, baseline.look.wallpaper)
            XCTAssertEqual(updated.look.bubbleCorners, baseline.look.bubbleCorners)
            XCTAssertNil(updated.chatTheme)
            XCTAssertEqual(updated.useDarkAppearance, baseline.useDarkAppearance)
        }
    }

    func testExplicitSharedThemePreviewRequiresOptOut() {
        let resources = ChatLookThemeResources(mediaBox: self.mediaBox)
        let cache = ChatLookCache()
        let ignored = resolveChatLook(self.inputs(chatThemes: [self.homeTheme], chatWallpaper: .color(0x123456), chatThemePreview: .emoticon("🏠")), resources: resources, cache: cache)
        XCTAssertTrue(ignored.look.theme === self.baseTheme)
        XCTAssertNil(ignored.chatTheme)
        let preview = resolveChatLook(self.inputs(chatThemes: [self.homeTheme], chatWallpaper: .color(0x123456), usesLocalAppearance: false, chatThemePreview: .emoticon("🏠")), resources: resources, cache: cache)
        XCTAssertEqual(preview.chatTheme, .emoticon("🏠"))
        XCTAssertFalse(preview.look.theme === self.baseTheme)
        let dismissed = resolveChatLook(self.inputs(chatThemes: [self.homeTheme], chatTheme: .emoticon("🏠"), chatWallpaper: .color(0x123456)), resources: resources, cache: cache)
        XCTAssertTrue(dismissed.look.theme === self.baseTheme)
        XCTAssertEqual(dismissed.look.wallpaper, .color(0xffffff))
    }

    func testLocalAppearanceKeepsForcedBubbleFreeAndForcedWallpaper() {
        let resources = ChatLookThemeResources(mediaBox: self.mediaBox)
        let cache = ChatLookCache()
        let first = resolveChatLook(self.inputs(forcesBubbleFreeMode: true, forcedWallpaper: .color(0xabcdef)), resources: resources, cache: cache)
        let updated = resolveChatLook(self.inputs(chatThemes: [self.homeTheme], chatTheme: .emoticon("🏠"), chatWallpaper: .color(0x123456), forcesBubbleFreeMode: true, forcedWallpaper: .color(0xabcdef)), resources: resources, cache: cache)
        XCTAssertFalse(updated.look.bubbleCorners.bubbleMode)
        XCTAssertTrue(updated.look.theme === first.look.theme)
        XCTAssertEqual(updated.look.wallpaper, .color(0xabcdef))
        XCTAssertNil(updated.chatTheme)
    }

    func testLocalAppearanceMigratesOldDefaultAndRemembersExplicitOptOut() throws {
        var settings = ForkExtrasSettings.defaultSettings
        XCTAssertTrue(settings.disableCustomBackgrounds)
        settings.disableCustomBackgrounds = false
        let encoded = try JSONEncoder().encode(settings)
        XCTAssertFalse(try JSONDecoder().decode(ForkExtrasSettings.self, from: encoded).disableCustomBackgrounds)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "localChatAppearanceV1")
        XCTAssertEqual(legacy["disableCustomBackgrounds"] as? Bool, false)
        let migrated = try JSONDecoder().decode(ForkExtrasSettings.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertTrue(migrated.disableCustomBackgrounds)
        settings.disableCustomBackgrounds = true
        XCTAssertTrue(try JSONDecoder().decode(ForkExtrasSettings.self, from: JSONEncoder().encode(settings)).disableCustomBackgrounds)
    }

    func testTheChatsWallpaperReplacesTheAppsWallpaper() {
        let resolution = resolveChatLook(self.inputs(chatWallpaper: .color(0x123456), usesLocalAppearance: false), resources: ChatLookThemeResources(mediaBox: self.mediaBox), cache: ChatLookCache())
        XCTAssertEqual(resolution.look.wallpaper, .color(0x123456))
        XCTAssertTrue(resolution.look.theme === self.baseTheme)
        XCTAssertNil(resolution.chatTheme)
    }

    func testAnEmojiChatThemeBringsItsThemeAndWallpaper() {
        let resolution = resolveChatLook(self.inputs(chatThemes: [self.homeTheme], chatTheme: .emoticon("🏠"), usesLocalAppearance: false), resources: ChatLookThemeResources(mediaBox: self.mediaBox), cache: ChatLookCache())
        XCTAssertEqual(resolution.chatTheme, .emoticon("🏠"))
        XCTAssertFalse(resolution.look.theme === self.baseTheme)
        XCTAssertEqual(resolution.look.wallpaper, resolution.look.theme.chat.defaultWallpaper)
    }

    func testTheAccountPeerHasNoChatTheme() {
        let resolution = resolveChatLook(self.inputs(chatThemes: [self.homeTheme], chatTheme: .emoticon("🏠"), isAccountPeer: true, usesLocalAppearance: false), resources: ChatLookThemeResources(mediaBox: self.mediaBox), cache: ChatLookCache())
        XCTAssertTrue(resolution.look.theme === self.baseTheme)
        XCTAssertNil(resolution.chatTheme)
    }

    func testWithoutBubblesTheChatsWallpaperGivesWayToThePage() {
        let resolution = resolveChatLook(self.inputs(bubbleMode: false, chatWallpaper: .color(0x123456), usesLocalAppearance: false), resources: ChatLookThemeResources(mediaBox: self.mediaBox), cache: ChatLookCache())
        XCTAssertEqual(resolution.look.wallpaper, bubblelessChatWallpaper(theme: resolution.look.theme))
    }

    func testAForcedWallpaperWinsOverTheChatsAndThePage() {
        let resolution = resolveChatLook(self.inputs(bubbleMode: false, chatWallpaper: .color(0x123456), forcedWallpaper: .color(0xabcdef), usesLocalAppearance: false), resources: ChatLookThemeResources(mediaBox: self.mediaBox), cache: ChatLookCache())
        XCTAssertEqual(resolution.look.wallpaper, .color(0xabcdef))
    }

    func testAChatForcedIntoTheBubbleFreeModeKeepsOneThemePerSettings() {
        let cache = ChatLookCache()
        let first = resolveChatLook(self.inputs(forcesBubbleFreeMode: true), resources: ChatLookThemeResources(mediaBox: self.mediaBox), cache: cache)
        let second = resolveChatLook(self.inputs(forcesBubbleFreeMode: true), resources: ChatLookThemeResources(mediaBox: self.mediaBox), cache: cache)
        XCTAssertFalse(first.look.bubbleCorners.bubbleMode)
        XCTAssertTrue(second.look.theme === first.look.theme)
    }

    func testOnlyTheBotIsForcedIntoTheBubbleFreeMode() {
        XCTAssertTrue(chatForcesBubbleFreeMode(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(8597026276))))
        XCTAssertFalse(chatForcesBubbleFreeMode(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))))
        XCTAssertFalse(chatForcesBubbleFreeMode(peerId: nil))
    }
}
