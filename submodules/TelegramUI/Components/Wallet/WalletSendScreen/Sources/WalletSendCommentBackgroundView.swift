import UIKit
import Display
import TelegramPresentationData

public final class WalletSendCommentBackgroundView: UIView {
    private struct Parameters: Equatable {
        let size: CGSize
        let scale: CGFloat
        let maxCornerRadius: CGFloat
        let minCornerRadius: CGFloat
        let incoming: Bool
        let hasTail: Bool
        let backgroundColor: UIColor
    }

    private let imageView = UIImageView()
    private var parameters: Parameters?

    override public init(frame: CGRect) {
        super.init(frame: frame)

        self.imageView.contentMode = .scaleToFill
        self.addSubview(self.imageView)
        self.isUserInteractionEnabled = false
    }

    required public init?(coder: NSCoder) {
        preconditionFailure()
    }

    public func update(size: CGSize, maxCornerRadius: CGFloat, minCornerRadius: CGFloat, theme: PresentationTheme, incoming: Bool = false, hasTail: Bool = true) {
        guard size.width > 0.0, size.height > 0.0 else { return }
        self.imageView.frame = CGRect(origin: .zero, size: size)
        let imageSize = CGSize(width: hasTail ? size.width : min(size.width, maxCornerRadius * 2.0 + 1.0), height: size.height)
        let parameters = Parameters(
            size: imageSize,
            scale: self.window?.screen.scale ?? UIScreen.main.scale,
            maxCornerRadius: maxCornerRadius,
            minCornerRadius: minCornerRadius,
            incoming: incoming,
            hasTail: hasTail,
            backgroundColor: theme.list.modalPlainBackgroundColor.mixedWith(theme.list.itemPrimaryTextColor, alpha: 0.045)
        )
        guard self.parameters != parameters else { return }
        if let image = Self.generateImage(parameters: parameters) {
            self.parameters = parameters
            if hasTail {
                self.imageView.image = image
            } else {
                let capWidth = max(0.0, (imageSize.width - 1.0) * 0.5)
                self.imageView.image = image.resizableImage(withCapInsets: UIEdgeInsets(top: 0.0, left: capWidth, bottom: 0.0, right: capWidth), resizingMode: .stretch)
            }
        }
    }

    private static func generateImage(parameters: Parameters) -> UIImage? {
        let size = parameters.size
        let bounds = CGRect(origin: .zero, size: size)
        if parameters.hasTail {
            let bubble = messageBubbleImage(
                maxCornerRadius: parameters.maxCornerRadius,
                minCornerRadius: parameters.minCornerRadius,
                incoming: parameters.incoming,
                fillColor: .white,
                strokeColor: .clear,
                neighbors: .none,
                shadow: nil,
                wallpaper: .color(0),
                knockout: false,
                mask: true
            )
            return Display.generateImage(size, scale: parameters.scale, rotatedContext: { _, context in
                context.setFillColor(parameters.backgroundColor.cgColor)
                context.fill(bounds)
                UIGraphicsPushContext(context)
                bubble.draw(in: bounds, blendMode: .destinationIn, alpha: 1.0)
                UIGraphicsPopContext()
            })
        }
        let radius = min(parameters.maxCornerRadius, min(size.width, size.height) * 0.5)
        return Display.generateImage(size, scale: parameters.scale, rotatedContext: { _, context in
            context.setFillColor(parameters.backgroundColor.cgColor)
            context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        })
    }
}
