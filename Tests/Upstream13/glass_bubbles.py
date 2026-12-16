"""Source checks for the classic rendering used by the fork."""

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


class ClassicSurfaces(unittest.TestCase):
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

    def test_common_controls_and_call_waves_use_flat_color(self):
        surface = read(f'{SURFACES}/GlassBackgroundComponent.swift')
        self.assertIn('transition.setBackgroundColor(view: self.backgroundView, color: tintColor.surfaceColor', surface)
        # Upstream retains glass APIs and demo code in the source tree, but the app's shared surface is
        # explicitly backed by an opaque themed UIView implementation.
        self.assertIn('private let backgroundView = ClassicSurfaceView(frame: .zero)', surface)
        self.assertIn('public static let useCustomGlassImpl = true', surface)
        self.assertNotIn('UIVisualEffectView(effect: UIGlassEffect', surface)
        self.assertNotIn('UIVisualEffectView(effect: UIGlassContainerEffect', surface)
        self.assertNotIn('createBackdropLayer()', read(f'{SURFACES}/LegacyGlassView.swift').split('final class ClassicSurfaceView:')[1])
        self.assertNotIn('_UILiquidLensView', read(f'{COMPONENTS}/LiquidLens/Sources/LiquidLensView.swift'))

        # LiquidGlassShapes remains in the upstream tree for reference, but the app must not compile or start it.
        call_bar = read('submodules/TelegramCallsUI/Sources/CallStatusBarNode.swift')
        self.assertIn('private let gradientLayer: CAGradientLayer', call_bar)
        self.assertNotIn('CallStatusBarWavesLayer', call_bar)
        self.assertNotIn('layoutGlass(', call_bar)
        self.assertFalse((ROOT / 'submodules/TelegramCallsUI/Sources/CallStatusBarWavesLayer.swift').exists())
        self.assertFalse((ROOT / 'submodules/TelegramCallsUI/Sources/CallStatusBarWavesAppearance.swift').exists())

        composer = read('submodules/TelegramUI/Components/ChatTextInputMediaRecordingButton/Sources/ChatTextInputMediaRecordingButton.swift')
        self.assertIn('VoiceBlobView(', composer)
        self.assertNotIn('ChatRecordingBlobView', composer)
        self.assertNotIn('LiquidGlassShapes', composer)
        for path in ['ChatRecordingBlobView.swift', 'ChatRecordingBlobMotion.swift', 'ChatRecordingBlobKillswitch.swift']:
            self.assertFalse((ROOT / f'{COMPONENTS}/ChatTextInputMediaRecordingButton/Sources/{path}').exists(), path)

        for path in [
            'submodules/TelegramCallsUI/Sources/PresentationCall.swift',
            'submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift',
            'submodules/TelegramUI/Sources/AppDelegate.swift',
        ]:
            source = read(path)
            self.assertNotIn('import LiquidGlassShapes', source, path)
            self.assertNotIn('prewarmLiquidGlassShapes', source, path)

        dictation = read('submodules/TelegramUI/Components/Settings/SpeechToTextSettingsScreen/Sources/SpeechToTextAnimationComponent.swift')
        self.assertIn('VoiceBlobView(', dictation)
        self.assertNotIn('ChatRecordingBlobView', dictation)
        dictation_screen = read('submodules/TelegramUI/Components/Settings/SpeechToTextSettingsScreen/Sources/SpeechToTextInfoScreen.swift')
        self.assertNotIn('ChatRecordingBlobKillswitch', dictation_screen)
        self.assertNotIn('usesGlassBlob', dictation_screen)

    def test_mini_app_custom_header_keeps_classic_controls(self):
        controller = read('submodules/WebUI/Sources/WebAppController.swift')
        theme_update = controller.split('fileprivate func updateNavigationBarTheme', 1)[1].split('@objc fileprivate func cancelPressed', 1)[0]
        self.assertIn('classicBackgroundColor: backgroundColor', theme_update)
        self.assertIn('buttonColor: textColor', theme_update)
        self.assertIn('NavigationBarStrings(presentationStrings: strings)', theme_update)

    def test_action_sheets_and_context_menus_use_classic_appearance(self):
        sheet = read('submodules/Display/Source/ActionSheetItemGroupNode.swift')
        self.assertIn('private static let groupCornerRadius: CGFloat = 16.0', sheet)
        self.assertIn('self.clippingNode.cornerRadius = ActionSheetItemGroupNode.groupCornerRadius', sheet)
        self.assertNotIn('.systemMaterial', sheet)
        menu = read(f'{COMPONENTS}/LensTransition/Sources/LensTransitionContainer.swift')
        self.assertIn('isMorphSupported = false', menu)


class ChatTitleSize(unittest.TestCase):
    def test_title_does_not_outgrow_its_capsule(self):
        # Simulator QA: at the largest text size the status line under the chat name was cut off.
        title = read('submodules/TelegramUI/Components/ChatTitleView/Sources/ChatTitleComponent.swift')
        self.assertIn('return min(size, 19.0)', title)
        self.assertEqual(title.count('chatTitleCappedFontSize(component.context.sharedContext.currentPresentationData.with { $0 }.listsFontSize.baseDisplaySize)'), 2)


class NoMessagesLook(unittest.TestCase):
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
