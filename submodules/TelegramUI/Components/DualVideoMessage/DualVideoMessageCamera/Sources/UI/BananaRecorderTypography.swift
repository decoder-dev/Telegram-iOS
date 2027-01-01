import UIKit

@available(iOS 17.0, *)
enum BananaRecorderTypography {
    static func font(_ size: CGFloat, weight: UIFont.Weight = .regular, style: UIFont.TextStyle = .subheadline,
                     digits: Bool = false, traits: UITraitCollection) -> UIFont {
        let base = digits ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: base, compatibleWith: traits)
    }
    static func rich(_ text: String, size: CGFloat, normal: UIFont.Weight, bold: UIFont.Weight,
                     color: UIColor = .white, kern: CGFloat? = nil, traits: UITraitCollection) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let style: UIFont.TextStyle = size <= 12 ? .caption2 : .subheadline
        for (index, part) in text.components(separatedBy: "**").enumerated() where !part.isEmpty {
            var attrs: [NSAttributedString.Key: Any] = [.font: self.font(size, weight: index % 2 == 1 ? bold : normal, style: style, traits: traits), .foregroundColor: color]
            if let kern { attrs[.kern] = kern }
            out.append(NSAttributedString(string: part, attributes: attrs))
        }
        return out
    }
}
