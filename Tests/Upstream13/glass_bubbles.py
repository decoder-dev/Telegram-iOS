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
        self.assertNotIn('UIGlassEffect(', surface)
        self.assertNotIn('UIGlassContainerEffect(', surface)
        self.assertNotIn('createBackdropLayer()', read(f'{SURFACES}/LegacyGlassView.swift').split('final class ClassicSurfaceView:')[1])
        self.assertNotIn('_UILiquidLensView', read(f'{COMPONENTS}/LiquidLens/Sources/LiquidLensView.swift'))
        waves = read(f'{COMPONENTS}/LiquidGlassShapes/Sources/LiquidGlassShapesLayer.swift')
        self.assertIn('self.isFlat ? .flat : .plain', waves)
        self.assertNotIn('LiquidGlassBackdropLayers(', waves)

    def test_mini_app_custom_header_keeps_classic_controls(self):
        controller = read('submodules/WebUI/Sources/WebAppController.swift')
        theme_update = controller.split('fileprivate func updateNavigationBarTheme', 1)[1].split('@objc fileprivate func cancelPressed', 1)[0]
        self.assertIn('classicBackgroundColor: backgroundColor', theme_update)
        self.assertIn('buttonColor: textColor', theme_update)
        self.assertIn('NavigationBarStrings(presentationStrings: strings)', theme_update)

    def test_action_sheets_and_context_menus_use_classic_appearance(self):
        sheet = read('submodules/Display/Source/ActionSheetItemGroupNode.swift')
        self.assertIn('groupCornerRadius: CGFloat = 16.0', sheet)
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
