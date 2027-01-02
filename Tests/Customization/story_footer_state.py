"""Portable production policy + call-site checks for the story footer.

The Swift functions below are extracted from the implementation, not a
reimplementation of the decisions. Native text attributes and AX/touch behavior
still need StoryFooterPanelComponentTests and simulator/device QA.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
components = root / 'submodules/TelegramUI/Components/Stories'
footer = (components / 'StoryFooterPanelComponent/Sources/StoryFooterPanelComponent.swift').read_text(encoding='utf-8')
story = (components / 'StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift').read_text(encoding='utf-8')
formatter = (root / 'submodules/TelegramPresentationData/Sources/DefaultPresentationStrings.swift').read_text(encoding='utf-8')


def top_level_function(source, signature):
    start = source.index(signature)
    end = source.index('\n}', start) + 2
    return source[start:end]


# Previously the compact helper had tests but no production call site: the
# reaction and repost labels displayed six or more full digits in tight space.
assert footer.count('storyFooterCountSegment(viewCount, fontSize: component.fontSize)') == 1
assert footer.count('storyFooterCountSegment(reactionCount, fontSize: component.fontSize)') == 2
assert footer.count('storyFooterCountSegment(forwardCount, fontSize: component.fontSize)') == 2
assert 'countString(Int64(count))' in top_level_function(footer, 'func storyFooterCountSegment(')
assert 'storyFooterShowsViewStats(displayViews: component.displayViews, isPending: isPending, isChannel: component.isChannel, hasViewLabel: !viewPart.isEmpty)' in footer
assert 'self.viewStatsButton.accessibilityTraits = displayViewLists && component.expandFraction == 0.0 ? .button : .staticText' in footer
assert 'if lhs.canShare != rhs.canShare' in footer
assert footer.count('guard case .up = action, component.canShare else {') == 2
per_item_footer = story.split('var canShare = true', 1)[1].split('if displayFooter {', 1)[0]
assert 'if item.storyItem.isForwardingDisabled || component.slice.item.storyItem.isForwardingDisabled' in per_item_footer
for callback in ('forwardAction:', 'repostAction:'):
    action = story.split(callback + ' { [weak self] in', 1)[1].split('},', 1)[0]
    assert 'self.component?.slice.item.id == item.id' in action

fixture = r'''
var checked = 0
for displayViews in [false, true] {
    for isPending in [false, true] {
        for isChannel in [false, true] {
            for hasViewLabel in [false, true] {
                let expected = displayViews && !isPending && (isChannel || hasViewLabel)
                precondition(storyFooterShowsViewStats(displayViews: displayViews, isPending: isPending, isChannel: isChannel, hasViewLabel: hasViewLabel) == expected)
                checked += 1
            }
        }
    }
}
for (count, expected): (Int64, String) in [(0, "0"), (999, "999"), (1000, "1K"), (151140, "151.1K"), (160936, "160.9K"), (1234567, "1.2M"), (3000000, "3M")] {
    precondition(countString(count) == expected)
    checked += 1
}
print("Story footer: \(checked) executed production policy/formatter assertions; five count entry points, accessibility and sharing state checked in source.")
'''
with tempfile.TemporaryDirectory(prefix='banana-story-footer-') as tmp:
    main = Path(tmp) / 'main.swift'
    executable = Path(tmp) / 'story-footer-policy'
    main.write_text('import Foundation\n' + top_level_function(formatter, 'public func countString(') + '\n' + top_level_function(footer, 'func storyFooterShowsViewStats(') + '\n' + fixture, encoding='utf-8')
    subprocess.run(['swiftc', '-warnings-as-errors', '-module-cache-path', str(Path(tmp) / 'swift-cache'), str(main), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
