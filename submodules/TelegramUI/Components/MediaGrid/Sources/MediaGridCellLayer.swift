import Foundation
import UIKit
import QuartzCore

public enum MediaGridCellDetail {
    case full
    case compact
}

open class MediaGridCellLayer: CALayer {
    public private(set) var index: Int = -1

    var imageRequest: MediaGridImageRequest?
    var bindingToken: Int = 0
    var hasFinalImage = false
    var isAwaitingSharpImage = false
    public private(set) var isShowingThumbnail = false
    public internal(set) var isBinding = false
    public internal(set) var imageRequestTime: CFTimeInterval = 0.0
    private(set) var sharpImage: UIImage?
    private(set) var isImageStale = false
    private(set) var thumbnailPixelWidth: CGFloat = 0.0
    private(set) var thumbnailPixelSize: CGFloat = 0.0
    private(set) var launchCoverage: CGFloat = 0.0
    private var photoLayer = CALayer()

    public var displayedImage: UIImage? {
        return self.sharpImage
    }

    var hasImage: Bool {
        return self.isShowingThumbnail || self.sharpImage != nil
    }

    public override init() {
        super.init()
        self.masksToBounds = false
        self.installPhotoLayer()
    }

    public override init(layer: Any) {
        super.init(layer: layer)
        if let other = layer as? MediaGridCellLayer {
            self.index = other.index
        }
        if let copied = self.sublayers?.first(where: { $0.name == "photo" }) {
            self.photoLayer = copied
        } else {
            self.installPhotoLayer()
        }
        self.masksToBounds = false
    }

    private func installPhotoLayer() {
        self.photoLayer.name = "photo"
        self.photoLayer.masksToBounds = true
        self.photoLayer.cornerRadius = 10.0
        if #available(iOS 13.0, *) {
            self.photoLayer.cornerCurve = .continuous
        }
        self.photoLayer.contentsGravity = .resizeAspectFill
        self.photoLayer.contentsScale = super.contentsScale
        if self.photoLayer.superlayer !== self {
            self.insertSublayer(self.photoLayer, at: 0)
        }
    }

    open override var contents: Any? {
        get {
            return self.photoLayer.contents
        }
        set {
            self.photoLayer.contents = newValue
        }
    }

    open override var contentsRect: CGRect {
        get {
            return self.photoLayer.contentsRect
        }
        set {
            self.photoLayer.contentsRect = newValue
        }
    }

    open override var contentsScale: CGFloat {
        get {
            return self.photoLayer.contentsScale
        }
        set {
            self.photoLayer.contentsScale = newValue
            super.contentsScale = newValue
        }
    }

    open override var contentsGravity: CALayerContentsGravity {
        get {
            return self.photoLayer.contentsGravity
        }
        set {
            self.photoLayer.contentsGravity = newValue
        }
    }

    open override func layoutSublayers() {
        super.layoutSublayers()
        self.photoLayer.frame = self.bounds
        self.photoLayer.cornerRadius = 10.0
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    open override func action(forKey event: String) -> CAAction? {
        return NSNull()
    }

    open func bind(index: Int, detail: MediaGridCellDetail) {
        self.index = index
    }

    open func setSelected(_ selected: Bool) {
    }

    open func setThumbnail(_ thumbnail: MediaGridThumbnail, cellAspect: CGFloat) {
        let rect = thumbnail.contentsRect(fillingAspect: cellAspect)
        self.contentsRect = rect
        if !self.isShowingThumbnail || (self.contents as AnyObject?) !== thumbnail.image {
            self.contents = thumbnail.image
        }
        self.isShowingThumbnail = true
        self.sharpImage = nil
        self.launchCoverage = 0.0
        self.isImageStale = false
        self.thumbnailPixelWidth = rect.width * CGFloat(thumbnail.image.width)
        self.thumbnailPixelSize = thumbnail.pixelSize
    }

    open func setImage(_ image: UIImage?) {
        guard let image, let cgImage = image.cgImage else {
            self.clearImage()
            return
        }
        if self.isShowingThumbnail && MediaGridCellLayer.visiblePixelWidth(of: image, in: self.bounds.size) <= self.thumbnailPixelWidth {
            return
        }
        if self.isShowingThumbnail {
            self.contentsRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        }
        self.contentsScale = image.scale
        self.contents = cgImage
        self.isShowingThumbnail = false
        self.sharpImage = image
        self.launchCoverage = 0.0
        self.isImageStale = false
        self.thumbnailPixelWidth = 0.0
        self.thumbnailPixelSize = 0.0
    }

    func setLaunchImage(_ launchImage: MediaGridLaunchImage) {
        self.isShowingThumbnail = false
        self.thumbnailPixelWidth = 0.0
        self.thumbnailPixelSize = 0.0
        self.setImage(UIImage(cgImage: launchImage.image, scale: 1.0, orientation: .up))
        self.launchCoverage = CGFloat(launchImage.coveredPixelWidth)
    }

    func shownPixelWidth(in size: CGSize) -> CGFloat {
        if self.isShowingThumbnail {
            return self.thumbnailPixelWidth
        }
        if let sharpImage = self.sharpImage {
            return MediaGridCellLayer.visiblePixelWidth(of: sharpImage, in: size)
        }
        return 0.0
    }

    func accepts(_ image: UIImage, isDegraded: Bool, in size: CGSize, targetPixelWidth: CGFloat) -> Bool {
        guard self.hasImage, !self.isImageStale else {
            return true
        }
        let width = MediaGridCellLayer.visiblePixelWidth(of: image, in: size)
        if self.isShowingThumbnail {
            return width > self.thumbnailPixelWidth
        }
        let current = min(self.shownPixelWidth(in: size), targetPixelWidth)
        return isDegraded ? width > current : width >= current
    }

    func markImageStale() {
        self.isImageStale = true
    }

    func resetBinding() {
        if let request = self.imageRequest {
            self.imageRequest = nil
            request.cancel()
        }
        self.bindingToken += 1
        self.hasFinalImage = false
        self.isAwaitingSharpImage = false
    }

    static func visiblePixelWidth(of image: UIImage, in size: CGSize) -> CGFloat {
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        guard size.width > 0.0, size.height > 0.0 else {
            return width
        }
        return min(width, height * size.width / size.height)
    }

    func clearImage() {
        self.contents = nil
        self.contentsRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        self.isShowingThumbnail = false
        self.sharpImage = nil
        self.launchCoverage = 0.0
        self.isImageStale = false
        self.thumbnailPixelWidth = 0.0
        self.thumbnailPixelSize = 0.0
    }

    open func prepareForReuse() {
    }
}
