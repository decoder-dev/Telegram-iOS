"""Pin official Telegram-iOS 13.5 Liquid Glass on the surfaces this fork had replaced."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class OfficialLiquidGlass(unittest.TestCase):
    def test_share_button_uses_static_glass_when_bubbles_are_off(self):
        source = read("submodules/TelegramUI/Components/Chat/ChatMessageShareButton/Sources/ChatMessageShareButton.swift")
        self.assertIn("private var glassView: StaticGlassBackgroundView?", source)
        self.assertIn("tint: .panel", source)
        self.assertIn("makeFreeBackground()", source)
        self.assertNotIn("NavigationBackgroundNode", source)
        self.assertNotIn("selectDateFillStaticColor", source)

    def test_featured_stickers_search_uses_glass_capsule_and_close(self):
        source = read("submodules/FeaturedStickersScreen/Sources/FeaturedStickersScreen.swift")
        search = source.split("private final class SearchNavigationContentNode:", 1)[1].split("private enum FeaturedSearchEntryId", 1)[0]
        self.assertIn("GlassBackgroundContainerView()", search)
        self.assertIn("fieldStyle: .inlineNavigation", search)
        self.assertIn("tintColor: .init(kind: .panel)", search)
        self.assertIn("contentFontSize: contentFontSize", search)
        self.assertNotIn("fieldStyle: .modern", search)
        self.assertNotIn("cancelText: strings.Common_Done", search)

    def test_story_pane_bottom_actions_use_glass_control_panel(self):
        source = read("submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/PeerInfoStoryPaneNode.swift")
        panel = source.split("private final class BottomActionsPanelComponent:", 1)[1]
        self.assertIn("GlassControlPanelComponent(", panel)
        self.assertIn("background: .panel", panel)
        self.assertNotIn("UIButton(type: .system)", panel)
        self.assertNotIn("itemBlocksBackgroundColor", panel)

    def test_keyboard_panels_draw_the_glass_rim(self):
        button = read("submodules/TelegramUI/Components/Chat/ChatButtonKeyboardInputNode/Sources/ChatButtonKeyboardInputNode.swift")
        entity = read("submodules/TelegramUI/Components/ChatEntityKeyboardInputNode/Sources/ChatEntityKeyboardInputNode.swift")
        for source in (button, entity):
            self.assertIn("GlassBackgroundView.generateForegroundImage", source)
            self.assertIn("backgroundFrame.insetBy(dx: -1.0, dy: 0.0)", source)

    def test_camera_shutter_and_gallery_draw_the_glass_rim(self):
        source = read("submodules/TelegramUI/Components/CameraScreen/Sources/CaptureControlsComponent.swift")
        self.assertIn("self.chromeView.image = GlassBackgroundView.generateForegroundImage(size: CGSize(width: 52.0, height: 52.0)", source)
        self.assertIn("self.galleryButtonChromeView.image = GlassBackgroundView.generateForegroundImage(size: CGSize(width: 48.0, height: 48.0)", source)
        self.assertNotIn("liveButtonBackgroundView", source)

    def test_compact_video_chat_mic_draws_the_glass_rim(self):
        source = read("submodules/TelegramUI/Components/Calls/VideoChatMicButtonComponent/Sources/VideoChatMicButtonComponent.swift")
        self.assertIn("if component.isCompact {", source)
        self.assertIn("GlassBackgroundView.generateForegroundImage(size: size, isDark: false, fillColor: .clear)", source)

    def test_reaction_picker_keeps_the_official_glass_tail_unless_asked_otherwise(self):
        node = read("submodules/ReactionSelectionNode/Sources/ReactionContextNode.swift")
        self.assertIn("glassHasTail: Bool = true", node)
        self.assertIn("hasTail: glassHasTail", node)
        background = read("submodules/ReactionSelectionNode/Sources/ReactionContextBackgroundNode.swift")
        self.assertIn("var hasTail: Bool", background)
        stories = read("submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift")
        self.assertIn("glassHasTail: false", stories)
        video_chat = read("submodules/TelegramCallsUI/Sources/VideoChatScreen.swift")
        self.assertIn("glassHasTail: false", video_chat)
        chat_menu = read("submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift")
        self.assertIn("hideReactionPanelTail = true", chat_menu)
        extracted = read("submodules/TelegramUI/Components/ContextControllerImpl/Sources/ContextControllerExtractedPresentationNode.swift")
        self.assertIn("reactionContextNode.displayTail = !hideReactionPanelTail", extracted)

    def test_news_island_replaces_glass_when_the_menu_width_changes(self):
        source = read("submodules/TelegramUI/Components/News/NewsChannelIsland/Sources/NewsChannelIslandView.swift")
        self.assertIn("private func moveToNewGlassView()", source)
        self.assertIn("self.moveToNewGlassView()", source)
        self.assertIn("self.glassView.transitionView.morphsIntoContextMenu = true", source)
        self.assertIn("tintColor: .init(kind: self.preferClearGlass ? .clear : .panel)", source)


if __name__ == "__main__":
    unittest.main()
