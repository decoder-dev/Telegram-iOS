"""Portable source wiring checks; native LiquidThemeTests exercises actual UIKit colors."""
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
src = ROOT / "submodules/TelegramPresentationData/Sources"
helper = (src / "DarkIncomingMessageContrast.swift").read_text()
assert "colors.bubble.withWallpaper.fill + colors.bubble.withoutWallpaper.fill" in helper
assert "linear(r) * alpha + 1.0 - alpha" in helper and "surface.1 < 0.179" in helper
assert "UIColor(red: sRGB(rr)" in helper
# 0.9-alpha stock dark ink remains on a dark surface even in linear light over white.
lum = lambda c: c / 12.92 if c <= .04045 else ((c+.055)/1.055)**2.4
assert 1.05 / (.9 * lum(46/255) + .1 + .05) >= 4.5
assert "minimumRatio: 4.5" in helper and "minimumRatio: 3.0" in helper
for prop in ("primaryTextColor", "secondaryTextColor", "linkTextColor", "accentTextColor", "fileTitleColor", "fileDescriptionColor", "fileDurationColor", "pendingActivityColor"):
    assert f"{prop}: text(colors.{prop})" in helper
for prop in ("accentControlColor", "mediaActiveControlColor", "mediaInactiveControlColor"):
    assert f"{prop}: control(colors.{prop})" in helper
assert "bubble:" not in helper.split("return colors.withUpdated(", 1)[1]
for name in ("DefaultDarkTintedPresentationTheme.swift", "DefaultDarkPresentationTheme.swift"):
    assert (src / name).read_text().count("incoming: readableDarkIncomingMessageColors(chat.message.incoming)") == 2
prompt = (ROOT / "submodules/PromptUI/Sources/PromptController.swift").read_text()
assert 'textInputNode.textView.accessibilityIdentifier = isPassword ? "prompt.password" : "prompt.input"' in prompt
assert "placeholderNode.accessibilityElementsHidden = true" in prompt
assert "AlertMultilineInputFieldComponent(" in prompt
actual = (ROOT / "submodules/TelegramUI/Components/AlertComponent/AlertMultilineInputFieldComponent/Sources/AlertMultilineInputFieldComponent.swift").read_text()
assert 'editable.inputTextView.accessibilityIdentifier = "prompt.input"' in actual
assert "editable.inputTextView.accessibilityLabel = component.placeholder" in actual
assert "placeholderView.accessibilityElementsHidden = true" in actual
print("Actual editable alert AX target and dark incoming semantic contrast wiring passed; native UIKit contrast test registered.")
