"""Source checks for the native glass rendering used by the fork."""

from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[2]
SETTINGS = 'submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift'
EXTRAS = 'submodules/SettingsUI/Sources/ForkExtrasController.swift'
COMPONENTS = 'submodules/TelegramUI/Components'
BUBBLE = f'{COMPONENTS}/Chat/ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift'
BACKGROUND = 'submodules/ChatMessageBackground/Sources'
SURFACES = f'{COMPONENTS}/GlassBackgroundComponent/Sources'


def read(path):
    return (ROOT / path).read_text(encoding='utf-8')


class GlassSurfaces(unittest.TestCase):
    def test_chat_bubbles_use_theme_fill_and_wallpaper(self):
        item = read(BUBBLE)
        self.assertIn('strongSelf.backgroundNode.setType(type: backgroundType', item)
        self.assertIn('strongSelf.backgroundWallpaperNode.setType(type: backgroundType', item)
        self.assertNotIn('.setGlass(', item)
        background = read(f'{BACKGROUND}/ChatMessageBackground.swift')
        message_background = background.split('public final class ChatMessageBubbleBackdrop:')[0]
        self.assertIn('public var customHighlightColor:', message_background)
        self.assertIn('public var backgroundFrame:', message_background)
        self.assertIn('public var hasImage:', message_background)
        self.assertNotIn('hidesContentForGlass', background)
        self.assertFalse((ROOT / BACKGROUND / 'ChatMessageGlassBubble.swift').exists())

    def test_old_settings_cannot_enable_glass_bubbles(self):
        for path in (SETTINGS, EXTRAS, 'submodules/TelegramCore/Sources/Arena/ArenaSettings.swift'):
            with self.subTest(path=path):
                self.assertNotRegex(read(path), r'glassBubble|GlassBubbles')
        self.assertNotIn('Стеклянные пузыри', read(EXTRAS))

    def test_native_glass_and_legacy_fallback(self):
        surface = read(f'{SURFACES}/GlassBackgroundComponent.swift')
        self.assertIn('public static var useCustomGlassImpl: Bool = false', surface)
        self.assertIn('UIGlassEffect(style:', surface)
        self.assertIn('UIGlassContainerEffect()', surface)
        self.assertIn('LegacyGlassView(frame:', surface)
        for path in ['Telegram/BUILD', 'Telegram/Telegram-iOS/Info.plist', 'Telegram/Telegram-iOS/InfoBazel.plist']:
            self.assertNotIn('UIDesignRequiresCompatibility', read(path))
        for path in ['submodules/TabBarUI/Sources/TabBarContollerNode.swift', 'submodules/SettingsUI/Sources/BananaTabBarPreviewItem.swift']:
            self.assertIn('usesClassicAppearance: false', read(path))
        self.assertNotIn('classicBackgroundColor:', read('submodules/TelegramPresentationData/Sources/ComponentsThemes.swift'))
        # Official 13.x floating tab bar: iOS 27 system layout insets the platter 21pt from the sides.
        tab_bar = read('submodules/TabBarUI/Sources/TabBarContollerNode.swift')
        self.assertIn('tabBarSideInset = 21.0', tab_bar)
        self.assertNotIn('let usesClassicAppearance = true', tab_bar)
        self.assertNotIn('let tabBarSideInset: CGFloat = 0.0', tab_bar)
        # Chat-list search stays the official glass capsule, not a homemade classic rounded-rect.
        self.assertIn('fieldStyle: .glass', read('submodules/SearchUI/Sources/NavigationBarSearchContentNode.swift'))
        self.assertNotIn('case classic', read('submodules/SearchBarNode/Sources/SearchBarNode.swift'))

    def test_composer_and_shared_controls_use_glass(self):
        panel = read(f'{COMPONENTS}/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift')
        self.assertIn('self.glassBackgroundContainer.listsShownContentForAccessibility = true', panel)
        self.assertNotIn('classicFieldCornerRadius', panel)
        self.assertNotIn('classicComposerActionLabelImage', panel)
        self.assertIn('usesSendButtonGlass(interfaceState:', panel)
        # Send and mic share the slot at maxX + 6, outside the field capsule. Parenting send inside
        # the field glass while it is laid out there clips it on iOS 26 and misses hits.
        self.assertIn('textInputContainerBackgroundFrame.maxX + 6.0', panel)
        self.assertIn('self.glassBackgroundContainer.contentView.addSubview(self.sendActionButtons.view)', panel)
        self.assertNotIn('self.textInputContainerBackgroundView.contentView.addSubview(self.sendActionButtons.view)', panel)
        self.assertIn('let sendActionButtonsParent: UIView = actionButtonsInsideField ? self.textInputContainerBackgroundView.contentView : self.glassBackgroundContainer.contentView', panel)
        self.assertNotIn('let sendActionButtonsInField = isAgentLayout || !self.sendActionButtons.usesSendButtonGlass', panel)
        self.assertIn('chatInputPanelScheduleButtonImage', panel)
        self.assertIn('chatInputPanelScheduleIconImage', panel)
        for control in ['attachmentButtonBackground', 'textInputContainerBackgroundView', 'menuButtonBackgroundView']:
            updates = [line for line in panel.splitlines() if f'self.{control}.update(' in line]
            self.assertTrue(updates, control)
            self.assertTrue(all('isVisible: false' not in line for line in updates), control)
        actions = read(f'{COMPONENTS}/Chat/ChatTextInputActionButtonsNode/Sources/ChatTextInputActionButtonsNode.swift')
        self.assertNotIn('return false', actions.split('func usesSendButtonGlass', 1)[1].split('func ', 1)[0])
        chat_controller = read('submodules/TelegramUI/Sources/ChatController.swift')
        self.assertNotIn('makeClassicChatNavigationBarTheme', chat_controller)
        header = chat_controller.split('func updateNavigationBarPresentation()', 1)[1].split('self.navigationBar?.updatePresentationData', 1)[0]
        self.assertEqual(header.count('NavigationBarTheme(rootControllerTheme:'), 2)
        self.assertNotIn('edgeEffectColor: .clear', header)
        self.assertIn('openContextMenu.subFrame, gesture, nil)', read(BUBBLE))
        self.assertIn('openContextMenu.subFrame, nil, point)', read(BUBBLE))
        chat_node = read('submodules/TelegramUI/Sources/ChatControllerNode.swift')
        self.assertIn('NavigationBackgroundNode(color: .clear)', chat_node)
        self.assertNotIn('enableBlur: false', chat_node)
        self.assertIn('GlassControlPanelComponent(', read('submodules/TabBarUI/Sources/TabBarContollerNode.swift'))
        self.assertIn('self.glass = glass', read('submodules/SolidRoundedButtonNode/Sources/SolidRoundedButtonNode.swift'))
        for name in ['AttachmentController', 'AttachmentPanel']:
            self.assertNotIn('style == .glass ? .legacy', read(f'submodules/AttachmentUI/Sources/{name}.swift'))

    def test_call_and_recording_visuals(self):
        call_bar = read('submodules/TelegramCallsUI/Sources/CallStatusBarNode.swift')
        self.assertIn('private let gradientLayer: CAGradientLayer', call_bar)
        self.assertNotIn('CallStatusBarWavesLayer', call_bar)
        self.assertNotIn('layoutGlass(', call_bar)
        self.assertFalse((ROOT / 'submodules/TelegramCallsUI/Sources/CallStatusBarWavesLayer.swift').exists())
        self.assertFalse((ROOT / 'submodules/TelegramCallsUI/Sources/CallStatusBarWavesAppearance.swift').exists())

        composer = read('submodules/TelegramUI/Components/ChatTextInputMediaRecordingButton/Sources/ChatTextInputMediaRecordingButton.swift')
        self.assertIn('VoiceBlobView(', composer)
        self.assertIn('ChatRecordingBlobView', composer)
        self.assertIn('self.cancelTranslation = 0.0', composer)
        dictation = read(f'{COMPONENTS}/Settings/SpeechToTextSettingsScreen/Sources/SpeechToTextAnimationComponent.swift')
        self.assertIn('ChatRecordingBlobView', dictation)
        self.assertIn('VoiceBlobView(', dictation)
        self.assertIn('ChatRecordingBlobKillswitch', read(f'{COMPONENTS}/Settings/SpeechToTextSettingsScreen/Sources/SpeechToTextInfoScreen.swift'))

    def test_mini_app_custom_header_keeps_theme_colors(self):
        controller = read('submodules/WebUI/Sources/WebAppController.swift')
        theme_update = controller.split('fileprivate func updateNavigationBarTheme', 1)[1].split('@objc fileprivate func cancelPressed', 1)[0]
        self.assertNotIn('classicBackgroundColor:', theme_update)
        self.assertIn('buttonColor: textColor', theme_update)
        self.assertIn('NavigationBarStrings(presentationStrings: strings)', theme_update)

    def test_context_menu_respects_reduce_motion(self):
        self.assertIn('return LiquidMorphTransition.isSupported', read(f'{COMPONENTS}/LensTransition/Sources/LensTransitionContainer.swift'))
        self.assertIn('!UIAccessibility.isReduceMotionEnabled', read(f'{COMPONENTS}/LensTransition/Sources/LiquidMorphTransition.swift'))


class ChatTitleSize(unittest.TestCase):
    def test_navigation_title_uses_its_interactive_glass_capsule(self):
        title = read(f'{COMPONENTS}/ChatTitleView/Sources/ChatTitleComponent.swift')
        navigation = title.split('public final class ChatNavigationBarTitleView:', 1)[1].split('public final class ChatTitleComponent:', 1)[0]
        self.assertIn('displayBackground: true,', navigation)
        self.assertIn('labelsWithoutGlass: contentData.labelsWithoutGlass', navigation)
        self.assertIn('isInteractive: isEnabled, isVisible: !hidesGlass', title)

    def test_title_does_not_outgrow_its_capsule(self):
        # Simulator QA: at the largest text size the status line under the chat name was cut off.
        title = read('submodules/TelegramUI/Components/ChatTitleView/Sources/ChatTitleComponent.swift')
        self.assertIn('return min(size, 19.0)', title)
        self.assertEqual(title.count('chatTitleCappedFontSize(component.context.sharedContext.currentPresentationData.with { $0 }.listsFontSize.baseDisplaySize)'), 2)


class NoMessagesLook(unittest.TestCase):
    def test_attachment_tabs_expose_the_scroll_containers_actions(self):
        panel = read("submodules/AttachmentUI/Sources/AttachmentPanel.swift")
        self.assertIn("tabAccessibilityElements.append(tabElement)", panel)
        self.assertIn("tabElement.accessibilityLabel = accessibilityTitle", panel)
        self.assertIn("tabElement.activate = { [weak self]", panel)
        self.assertIn("self?.selectButton(at: i, type: type, buttonCount: buttons.count) ?? false", panel)
        self.assertIn("self.scrollNode.tabAccessibilityElements = self.hideButtons ? [] : tabAccessibilityElements", panel)

    def test_the_messages_look_and_glass_pills_are_gone(self):
        # The iOS Messages look, its motion and the glass pills were taken out again before 4511.
        for path in ['submodules/Display/Source/ChatBubbleMotion.swift',
                     'submodules/TelegramUI/Sources/ChatTypingBubbleNode.swift',
                     'submodules/ChatListUI/Sources/Node/ChatListPinnedGridItem.swift']:
            self.assertFalse((ROOT / path).exists(), path)
        self.assertNotIn('glassChatElements', read(SETTINGS))
        self.assertNotIn('glassChatElements', read(EXTRAS))
        self.assertNotIn('forkIsBottomMost', read(BUBBLE))


if __name__ == '__main__':
    unittest.main()
