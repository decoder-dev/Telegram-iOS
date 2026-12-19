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
        tab_bar = read('submodules/TabBarUI/Sources/TabBarContollerNode.swift')
        self.assertIn('let usesClassicAppearance = true', tab_bar)
        self.assertIn('usesClassicAppearance: usesClassicAppearance', tab_bar)
        self.assertIn('let tabBarSideInset: CGFloat = 0.0', tab_bar)
        self.assertIn('usesClassicAppearance: true', read('submodules/SettingsUI/Sources/BananaTabBarPreviewItem.swift'))
        # App-wide classic nav: opaque bar + no Liquid Glass Back capsules (Appearance, Extras, …).
        self.assertIn('classicBackgroundColor: classicBackground', read('submodules/TelegramPresentationData/Sources/ComponentsThemes.swift'))
        # Chat-list (and other) search placeholders: flat classic field, not glass capsule.
        self.assertIn('fieldStyle: .classic', read('submodules/SearchUI/Sources/NavigationBarSearchContentNode.swift'))
        search_style = read('submodules/SearchBarNode/Sources/SearchBarNode.swift')
        self.assertIn('case classic', search_style)
        self.assertIn('/// Flat iOS 12 Telegram search field: small radius, opaque fill (no Liquid Glass capsule).', search_style)
        self.assertRegex(search_style, r'case \.classic:\s*\n\s*return 10\.0')
        # Placeholder must apply classic's small radius — not height*0.5 stadium ends.
        placeholder = read('submodules/SearchBarNode/Sources/SearchBarPlaceholderNode.swift')
        self.assertIn('case .classic:\n            cornerRadius = self.fieldStyle.cornerDiameter / 2.0', placeholder)
        self.assertNotRegex(placeholder, r'let cornerRadius = height \* 0\.5')

    def test_composer_uses_classic_solid_field_not_glass(self):
        # Flat classic Telegram iOS 12 composer on an opaque docked strip: no glass field/attach/menu/mic,
        # no left Ai+attach stack, ~4pt outlined rectangle, flat Send label on the bar (not a disc).
        # Chat nav also classic: opaque bar + classicBackgroundColor so Back/avatar Liquid Glass capsules stay off.
        chat_controller = read('submodules/TelegramUI/Sources/ChatController.swift')
        self.assertIn('ChatControllerImpl.makeClassicChatNavigationBarTheme', chat_controller)
        self.assertIn('classicBackgroundColor: bar.opaqueBackgroundColor', chat_controller)
        chat_node = read('submodules/TelegramUI/Sources/ChatControllerNode.swift')
        self.assertIn('enableBlur: false', chat_node)
        self.assertIn('panelBackgroundColor.withAlphaComponent(1.0)', chat_node)
        panel = read(f'{COMPONENTS}/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift')
        self.assertIn('classicBarVerticalInset', panel)
        self.assertIn('classicFieldCornerRadius', panel)
        self.assertIn('private let classicFieldCornerRadius: CGFloat = 4.0', panel)
        self.assertIn('classicComposerActionLabelImage', panel)
        self.assertIn('MediaPicker_Send', panel)
        self.assertIn('never grow an Ai+attach left stack', panel)
        self.assertIn('let sendActionButtonsInField = isAgentLayout', panel)
        self.assertIn('classicTrailingActionX', panel)
        self.assertIn('self.textInputBackgroundNode.backgroundColor = composerFillColor', panel)
        self.assertIn('inputStrokeColor.cgColor', panel)
        self.assertIn('isAgentLayout ? min(16.0, floor(max(minimalInputHeight, fieldBackgroundFrame.height) * 0.5)) : classicFieldCornerRadius', panel)
        for control in ['attachmentButtonBackground', 'textInputContainerBackgroundView', 'menuButtonBackgroundView']:
            updates = [line for line in panel.splitlines() if f'self.{control}.update(' in line]
            self.assertTrue(updates, control)
            self.assertTrue(any('isVisible: false' in line for line in updates), control)
        actions = read(f'{COMPONENTS}/Chat/ChatTextInputActionButtonsNode/Sources/ChatTextInputActionButtonsNode.swift')
        self.assertIn('return false', actions.split('func usesSendButtonGlass', 1)[1].split('func ', 1)[0])
        self.assertIn('no separate circular well', actions)
        self.assertIn('flat Send/Apply/Schedule label or glyph', actions)
        self.assertTrue(any('micButtonBackgroundView.update(' in line and 'isVisible: false' in line for line in actions.splitlines()))
        liquid = read('submodules/TelegramPresentationData/Sources/LiquidPresentationTheme.swift')
        self.assertIn('panelBackgroundColor: palette.background,', liquid)
        self.assertNotIn('panelBackgroundColor: palette.background.withAlphaComponent(0.9)', liquid)
        banana = read('submodules/TelegramPresentationData/Sources/MakePresentationTheme.swift')
        self.assertNotIn('panelBackgroundColor: surface.withAlphaComponent(0.94)', banana)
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
