import Foundation

/// Give the full-size name its own row. At the top of the navigation buttons, the collapsed
/// title already fits between them. Interpolating avoids a one-frame jump during a slow scroll.
func peerInfoTitleWidth(expanded: CGFloat, collapsed: CGFloat, clearance: CGFloat) -> CGFloat {
    let full = max(0.0, expanded)
    let compact = min(full, max(0.0, collapsed))
    let fraction = max(0.0, min(1.0, clearance / 32.0))
    return compact + (full - compact) * fraction
}
