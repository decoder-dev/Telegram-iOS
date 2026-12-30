import UIKit
import Display

/// Incoming themes share their semantic ink between with/without-wallpaper
/// variants. Bound translucent dark stops over white in linear light, then use the lightest stop so both variants
/// remain legible without replacing accent fills, reaction backgrounds or wallpaper.
func readableDarkIncomingMessageColors(_ colors: PresentationThemePartedColors) -> PresentationThemePartedColors {
    let fills = colors.bubble.withWallpaper.fill + colors.bubble.withoutWallpaper.fill
    func linear(_ value: CGFloat) -> CGFloat {
        let c = max(0, min(1, value))
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    func sRGB(_ value: CGFloat) -> CGFloat {
        return value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1.0 / 2.4) - 0.055
    }
    func worstSurface(_ color: UIColor) -> (UIColor, CGFloat)? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a), a.isFinite else { return nil }
        let alpha = max(0, min(1, a))
        let rr = linear(r) * alpha + 1.0 - alpha
        let gg = linear(g) * alpha + 1.0 - alpha
        let bb = linear(b) * alpha + 1.0 - alpha
        let opaque = alpha >= 0.999999 ? color.withAlphaComponent(1.0) : UIColor(red: sRGB(rr), green: sRGB(gg), blue: sRGB(bb), alpha: 1.0)
        return (opaque, 0.2126 * rr + 0.7152 * gg + 0.0722 * bb)
    }
    let surfaces = fills.compactMap(worstSurface)
    guard surfaces.count == fills.count, let surface = surfaces.max(by: { $0.1 < $1.1 }), surface.1 < 0.179 else { return colors }
    func text(_ color: UIColor) -> UIColor { color.readableThemeColor(on: surface.0, minimumRatio: 4.5) }
    func control(_ color: UIColor) -> UIColor { color.readableThemeColor(on: surface.0, minimumRatio: 3.0) }

    return colors.withUpdated(
        primaryTextColor: text(colors.primaryTextColor),
        secondaryTextColor: text(colors.secondaryTextColor),
        linkTextColor: text(colors.linkTextColor),
        scamColor: text(colors.scamColor),
        accentTextColor: text(colors.accentTextColor),
        accentControlColor: control(colors.accentControlColor),
        mediaActiveControlColor: control(colors.mediaActiveControlColor),
        mediaInactiveControlColor: control(colors.mediaInactiveControlColor),
        pendingActivityColor: text(colors.pendingActivityColor),
        fileTitleColor: text(colors.fileTitleColor),
        fileDescriptionColor: text(colors.fileDescriptionColor),
        fileDurationColor: text(colors.fileDurationColor),
        textSelectionKnobColor: control(colors.textSelectionKnobColor)
    )
}
