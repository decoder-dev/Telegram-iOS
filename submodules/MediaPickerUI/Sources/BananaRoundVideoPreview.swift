import Foundation
import UIKit
import Display
import AVFoundation
import CoreMedia
import Photos
import TelegramCore
import TelegramPresentationData
import MediaEditor
import DualRoundVideoModel
import DualRoundVideoMessageData

/// An already encoded local MP4. The consumer takes ownership of its path only when it
/// returns true. The preview deletes it on every other terminal path.
public struct BananaRoundVideoOutput {
    public let path: String
    public let duration: Double
    public let dimensions: PixelDimensions
    public let size: Int64
    public let thumbnail: Data?
    public let displayMetadata: TelegramMediaVideoDisplayMetadata?

    public func media(resource: LocalFileMediaResource, previewRepresentations: [TelegramMediaImageRepresentation]) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)), partialReference: nil, resource: resource, previewRepresentations: previewRepresentations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: size, attributes: [.FileName(fileName: "video.mp4"), .Video(duration: duration, size: dimensions, flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil, displayMetadata: self.displayMetadata)], alternativeRepresentations: [])
    }
}

/// Check every locally readable metadata namespace after export. Never inspect or
/// log values from the user's source; key names alone identify private tags.
public func bananaRoundVideoHasPrivateMetadata(_ asset: AVAsset) -> Bool {
    let privateKeys = ["location", "iso6709", "gps", "latitude", "longitude", "device", "serial", "make", "model", "author", "artist", "title", "©xyz", "©mak", "©mod"]
    let items = asset.commonMetadata + asset.availableMetadataFormats.flatMap { asset.metadata(forFormat: $0) }
    return items.contains { item in
        let key = ((item.identifier?.rawValue ?? "") + " " + (item.commonKey?.rawValue ?? "") + " " + (item.key.map { String(describing: $0) } ?? "")).lowercased()
        return privateKeys.contains { key.contains($0) }
    }
}

private final class BananaRoundTrimSlider: UISlider {
    private var adjustment: Float { self.maximumValue > 60 ? 1 : 0.5 }
    override func accessibilityIncrement() {
        guard self.isEnabled else { return }
        self.value = min(self.maximumValue, self.value + self.adjustment)
        self.sendActions(for: .valueChanged)
    }
    override func accessibilityDecrement() {
        guard self.isEnabled else { return }
        self.value = max(self.minimumValue, self.value - self.adjustment)
        self.sendActions(for: .valueChanged)
    }
}

private final class BananaRoundPlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { self.layer as! AVPlayerLayer }
    var shape: DualRoundVideoShape = .circle {
        didSet { if oldValue != self.shape { self.setNeedsLayout() } }
    }
    private var previousBounds = CGRect.null
    private var previousShape: DualRoundVideoShape?
    private let outline = CAShapeLayer()

    override func layoutSubviews() {
        super.layoutSubviews()
        guard self.previousBounds != self.bounds || self.previousShape != self.shape else { return }
        self.previousBounds = self.bounds
        self.previousShape = self.shape
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if self.shape == .circle {
            self.layer.mask = nil
            self.layer.cornerRadius = min(self.bounds.width, self.bounds.height) * 0.5
        } else {
            let canvas = CGRect(origin: .zero, size: self.bounds.size)
            let square = DualRoundVideoLayout.square(in: canvas)
            self.layer.cornerRadius = 0
            self.outline.frame = canvas
            self.outline.path = self.shape.profile.path(center: CGPoint(x: canvas.midX, y: canvas.midY), radius: square.width * 0.5)
            self.layer.mask = self.outline
        }
        CATransaction.commit()
    }
}

/// A real circle preview over the gallery's own view, not another window underneath its
/// context menu. The view never sends; it produces an encoded file for the guarded caller.
public final class BananaRoundVideoPreview: UIView {
    private let russian: Bool
    private let commit: (BananaRoundVideoOutput) -> Bool
    private let shapeButton = UIButton(type: .system)
    private let canChooseShape: () -> Bool
    private let onCancel: (() -> Void)?
    private let validate: () -> Bool
    private var playRequest = 0
    private var committed = false
    private var inactiveObserver: NSObjectProtocol?
    private static let maximumTrim = 59.95 // Leave one frame for encoder/timebase rounding.
    private static let maximumBytes: Int64 = 32 * 1024 * 1024
    private let scrollViewport = UIScrollView()
    private let playerView = BananaRoundPlayerView()
    private let startSlider = BananaRoundTrimSlider()
    private let endSlider = BananaRoundTrimSlider()
    private let startLabel = UILabel()
    private let endLabel = UILabel()
    private let statusLabel = UILabel()
    private let playButton = UIButton(type: .system)
    private let sendButton = UIButton(type: .system)
    private let cancelButton = UIButton(type: .system)
    private var requestId: PHImageRequestID?
    private var player: AVPlayer?
    private var playbackObserver: NSObjectProtocol?
    private var asset: AVAsset?
    private var audioMix: AVAudioMix?
    private var duration = 0.0
    private var start = 0.0
    private var end = 0.0
    private var export: AVAssetExportSession?
    private var outputURL: URL?
    private var cancelled = false
    private var didAttach = false

    private func tr(_ en: String, _ ru: String) -> String { self.russian ? ru : en }

    private func shapeName(_ shape: DualRoundVideoShape) -> String {
        switch shape {
        case .circle: return self.tr("Circle", "Круг")
        case .heart: return self.tr("Heart", "Сердце")
        case .hexagon: return self.tr("Hexagon", "Шестиугольник")
        case .squircle: return self.tr("Rounded square", "Скруглённый квадрат")
        }
    }

    @available(iOS 17.0, *)
    private func setUpShapeMenu() {
        let selected = self.playerView.shape
        let name = self.shapeName(selected)
        let title = self.tr("Shape", "Форма")
        self.shapeButton.setTitle(title + ": " + name, for: .normal)
        self.shapeButton.accessibilityLabel = title
        self.shapeButton.accessibilityValue = name
        self.playerView.accessibilityValue = name
        self.shapeButton.menu = UIMenu(title: title, children: DualRoundVideoShape.allCases.map { shape in
            UIAction(title: self.shapeName(shape), state: shape == selected ? .on : .off) { [weak self] _ in
                guard let self, !self.cancelled, self.export == nil else { return }
                // Capability and account entitlements can change while UIKit is displaying its menu.
                guard shape == .circle || self.canChooseShape() else {
                    self.playerView.shape = .circle
                    self.setUpShapeMenu()
                    self.shapeButton.isHidden = true
                    UIAccessibility.post(notification: .announcement, argument: self.tr("Shapes are unavailable. Circle selected.", "Формы недоступны. Выбран круг."))
                    return
                }
                self.playerView.shape = shape
                self.setUpShapeMenu()
            }
        })
        self.shapeButton.showsMenuAsPrimaryAction = true
    }

    public init(presentationData: PresentationData, canChooseShape: @escaping () -> Bool = { false }, onCancel: (() -> Void)? = nil, validate: @escaping () -> Bool = { true }, commit: @escaping (BananaRoundVideoOutput) -> Bool) {
        self.russian = String(presentationData.strings.primaryComponent.languageCode.prefix(2)).lowercased() == "ru"
        self.canChooseShape = { BananaGalleryShapeSanitizer.nativeExportVerified && TelegramMediaVideoDisplayMetadata.supportsOutgoingShapes && canChooseShape() }
        self.commit = commit
        self.onCancel = onCancel
        self.validate = validate
        super.init(frame: .zero)
        let surface = presentationData.theme.list.plainBackgroundColor.withAlphaComponent(1)
        let ink = presentationData.theme.list.itemPrimaryTextColor.readableThemeColor(on: surface, minimumRatio: 4.5)
        let accent = presentationData.theme.list.itemAccentColor.withAlphaComponent(1).readableThemeColor(on: surface, minimumRatio: 4.5)
        let control = presentationData.theme.list.itemAccentColor.withAlphaComponent(1).readableThemeColor(on: surface, minimumRatio: 3.0)
        self.backgroundColor = surface
        self.tintColor = accent
        self.accessibilityViewIsModal = true
        self.accessibilityIdentifier = "banana.roundVideo.preview"

        let scroll = self.scrollViewport
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .fill
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(scroll)
        scroll.addSubview(stack)
        self.cancelButton.translatesAutoresizingMaskIntoConstraints = false
        self.cancelButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        self.sendButton.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(self.cancelButton)
        self.addSubview(self.sendButton)
        NSLayoutConstraint.activate([
            self.cancelButton.topAnchor.constraint(equalTo: self.safeAreaLayoutGuide.topAnchor, constant: 4),
            self.cancelButton.leadingAnchor.constraint(equalTo: self.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            self.cancelButton.trailingAnchor.constraint(lessThanOrEqualTo: self.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            self.sendButton.leadingAnchor.constraint(equalTo: self.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            self.sendButton.trailingAnchor.constraint(equalTo: self.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            self.sendButton.bottomAnchor.constraint(equalTo: self.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            scroll.leadingAnchor.constraint(equalTo: self.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: self.safeAreaLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: self.cancelButton.bottomAnchor, constant: 2),
            scroll.bottomAnchor.constraint(equalTo: self.sendButton.topAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        ])

        let header = UILabel()
        header.text = self.tr("Video message", "Видеосообщение")
        header.font = .preferredFont(forTextStyle: .title2)
        header.adjustsFontForContentSizeCategory = true
        header.numberOfLines = 0
        header.textAlignment = .center
        header.accessibilityTraits = .header
        header.textColor = ink
        stack.addArrangedSubview(header)
        let container = UIView()
        self.playerView.backgroundColor = .black
        self.playerView.clipsToBounds = true
        self.playerView.playerLayer.videoGravity = .resizeAspectFill
        self.playerView.translatesAutoresizingMaskIntoConstraints = false
        self.playerView.isAccessibilityElement = true
        self.playerView.accessibilityIdentifier = "banana.roundVideo.player"
        self.playerView.accessibilityLabel = self.tr("Circular video preview", "Предпросмотр кружка")
        container.addSubview(self.playerView)
        let preferredWidth = self.playerView.widthAnchor.constraint(equalTo: container.widthAnchor)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            self.playerView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            self.playerView.topAnchor.constraint(equalTo: container.topAnchor),
            self.playerView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            self.playerView.widthAnchor.constraint(lessThanOrEqualToConstant: 280),
            self.playerView.heightAnchor.constraint(equalTo: self.playerView.widthAnchor),
            preferredWidth
        ])
        stack.addArrangedSubview(container)
        if #available(iOS 17.0, *), self.canChooseShape() {
            self.playerView.accessibilityLabel = self.tr("Video preview", "Предпросмотр видео")
            self.shapeButton.setTitleColor(accent, for: .normal)
            self.shapeButton.titleLabel?.font = .preferredFont(forTextStyle: .body)
            self.shapeButton.titleLabel?.adjustsFontForContentSizeCategory = true
            self.shapeButton.titleLabel?.numberOfLines = 0
            self.shapeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            self.shapeButton.accessibilityIdentifier = "banana.roundVideo.shape"
            self.setUpShapeMenu()
            stack.addArrangedSubview(self.shapeButton)
        }

        for label in [self.startLabel, self.endLabel, self.statusLabel] {
            label.font = .preferredFont(forTextStyle: .body)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.textColor = ink
        }
        for (label, slider, title, id) in [(self.startLabel, self.startSlider, self.tr("Start", "Начало"), "start"), (self.endLabel, self.endSlider, self.tr("End", "Конец"), "end")] {
            label.text = title
            stack.addArrangedSubview(label)
            slider.accessibilityLabel = title
            slider.accessibilityIdentifier = "banana.roundVideo." + id
            slider.minimumTrackTintColor = control
            slider.maximumTrackTintColor = presentationData.theme.list.itemSecondaryTextColor.readableThemeColor(on: surface, minimumRatio: 3.0)
            slider.thumbTintColor = ink
            slider.isEnabled = false
            slider.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            slider.addTarget(self, action: #selector(self.trimChanged(_:)), for: .valueChanged)
            stack.addArrangedSubview(slider)
        }
        self.statusLabel.text = self.tr("Opening local video…", "Открываем видео…")
        stack.addArrangedSubview(self.statusLabel)
        for (button, title, action, identifier) in [
            (self.playButton, self.tr("Play selected part", "Воспроизвести фрагмент"), #selector(self.playPressed), "play"),
            (self.sendButton, self.tr("Send as Video Message", "Отправить как кружок"), #selector(self.sendPressed), "send"),
            (self.cancelButton, self.tr("Cancel", "Отмена"), #selector(self.cancelPressed), "cancel")
        ] {
            button.setTitle(title, for: .normal)
            button.setTitleColor(accent, for: .normal)
            button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.titleLabel?.numberOfLines = 0
            button.titleLabel?.textAlignment = .center
            button.accessibilityIdentifier = "banana.roundVideo." + identifier
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.addTarget(self, action: action, for: .touchUpInside)
            if button === self.playButton {
                stack.addArrangedSubview(button)
            }
        }
        self.playButton.isEnabled = false
        self.sendButton.isEnabled = false
        let sendFill = control.withAlphaComponent(1)
        let sendInk = presentationData.theme.list.itemCheckColors.foregroundColor.readableThemeColor(on: sendFill, minimumRatio: 4.5)
        self.sendButton.backgroundColor = sendFill
        self.sendButton.setTitleColor(sendInk, for: .normal)
        self.sendButton.layer.cornerRadius = 14
        self.sendButton.alpha = 0.5
        self.inactiveObserver = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.cancelFromGallery()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public func attach(to host: UIView, asset: PHAsset) {
        guard host.window != nil, asset.mediaType == .video else { return }
        self.attachView(to: host)
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false
        options.version = .current
        options.deliveryMode = .highQualityFormat
        self.requestId = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { [weak self] avAsset, mix, _ in
            DispatchQueue.main.async {
                guard let self, !self.cancelled, self.window != nil else { return }
                self.requestId = nil
                guard let avAsset else {
                    self.fail(self.tr("This video must be available on your device.", "Это видео должно быть загружено на устройство."))
                    return
                }
                self.open(asset: avAsset, audioMix: mix)
            }
        }
    }

    public func attachView(to host: UIView) {
        self.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(self)
        NSLayoutConstraint.activate([self.leadingAnchor.constraint(equalTo: host.leadingAnchor), self.trailingAnchor.constraint(equalTo: host.trailingAnchor), self.topAnchor.constraint(equalTo: host.topAnchor), self.bottomAnchor.constraint(equalTo: host.bottomAnchor)])
        UIAccessibility.post(notification: .screenChanged, argument: self)
    }

    /// Also used by the offline fixture: no photo library or actual chat dependency.
    public func open(asset: AVAsset, audioMix: AVAudioMix? = nil) {
        asset.loadValuesAsynchronously(forKeys: ["duration", "tracks", "exportable", "hasProtectedContent"]) { [weak self] in
            DispatchQueue.main.async {
                guard let self, !self.cancelled, self.window != nil else { return }
                guard asset.statusOfValue(forKey: "tracks", error: nil) == .loaded,
                      asset.statusOfValue(forKey: "duration", error: nil) == .loaded,
                      asset.statusOfValue(forKey: "exportable", error: nil) == .loaded,
                      asset.statusOfValue(forKey: "hasProtectedContent", error: nil) == .loaded,
                      !asset.hasProtectedContent, asset.isExportable,
                      asset.tracks(withMediaType: .video).count == 1,
                      asset.duration.seconds.isFinite, asset.duration.seconds > 0, asset.duration.seconds <= 24 * 60 * 60 else {
                    self.fail(self.tr("This video cannot be converted.", "Не удалось открыть видео."))
                    return
                }
                self.asset = asset
                self.audioMix = audioMix
                self.duration = asset.duration.seconds
                self.start = 0
                self.end = min(self.duration, Self.maximumTrim)
                self.startSlider.maximumValue = Float(max(0, self.duration - min(0.25, self.duration)))
                self.endSlider.maximumValue = Float(self.duration)
                self.startSlider.isEnabled = self.duration > 0.25
                self.endSlider.isEnabled = self.duration > 0.25
                let item = AVPlayerItem(asset: asset)
                item.audioMix = audioMix
                let player = AVPlayer(playerItem: item)
                self.player = player
                self.playerView.playerLayer.player = player
                self.playbackObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                    self?.pausePreview()
                }
                self.playButton.isEnabled = true
                self.sendButton.isEnabled = true
                self.sendButton.alpha = 1
                self.updateTrim(seek: true)
            }
        }
    }

    private func format(_ seconds: Double) -> String {
        let value = Int((seconds * 10).rounded())
        let separator = self.russian ? "," : "."
        return String(format: "%d:%02d", value / 600, (value / 10) % 60) + separator + String(value % 10)
    }

    private func updateTrim(seek: Bool) {
        self.startSlider.value = Float(self.start)
        self.endSlider.value = Float(self.end)
        self.startLabel.text = self.tr("Start", "Начало") + "  " + self.format(self.start)
        self.endLabel.text = self.tr("End", "Конец") + "  " + self.format(self.end)
        self.startSlider.accessibilityValue = self.format(self.start)
        self.endSlider.accessibilityValue = self.format(self.end)
        self.statusLabel.text = self.tr("Center crop · up to 1 minute", "Кадр по центру · до 1 минуты") + "  " + self.format(self.end - self.start)
        self.player?.currentItem?.forwardPlaybackEndTime = CMTime(seconds: self.end, preferredTimescale: 600)
        if seek {
            self.pausePreview()
            self.player?.seek(to: CMTime(seconds: self.start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    @objc private func trimChanged(_ sender: UISlider) {
        let minimum = min(0.25, self.duration)
        if sender === self.startSlider {
            self.start = min(max(0, Double(sender.value)), max(0, self.duration - minimum))
            self.end = min(self.duration, max(self.start + minimum, min(self.end, self.start + Self.maximumTrim)))
        } else {
            self.end = min(self.duration, max(minimum, Double(sender.value)))
            self.start = max(0, min(self.end - minimum, max(self.start, self.end - Self.maximumTrim)))
        }
        self.updateTrim(seek: true)
        if sender === self.endSlider {
            self.player?.seek(to: CMTime(seconds: max(self.start, self.end - 0.05), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    private func pausePreview() {
        self.playRequest += 1
        self.player?.pause()
        self.playButton.setTitle(self.tr("Play selected part", "Воспроизвести фрагмент"), for: .normal)
    }

    @objc private func playPressed() {
        if self.player?.timeControlStatus != .paused {
            self.pausePreview()
            return
        }
        self.playRequest += 1
        let request = self.playRequest
        self.player?.seek(to: CMTime(seconds: self.start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] complete in
            DispatchQueue.main.async {
                if complete, let self, !self.cancelled, self.export == nil, self.playRequest == request {
                    self.player?.play()
                    self.playButton.setTitle(self.tr("Pause", "Пауза"), for: .normal)
                }
            }
        }
    }

    /// A mounted view alone is not evidence of visibility. Check the preview's
    /// actual visible viewport, not the Send target: after explicit confirmation
    /// the user may scroll or text may reflow, and the CTA is disabled.
    public func isForegroundVisible(in host: UIView) -> Bool {
        guard !self.cancelled, self.superview === host, let window = self.window,
              window === host.window, window.isKeyWindow, !window.isHidden,
              UIApplication.shared.applicationState == .active,
              isViewVisibleInHierarchy(self), isViewVisibleInHierarchy(host),
              !self.bounds.isEmpty else { return false }
        if #available(iOS 13.0, *), let scene = window.windowScene, scene.activationState != .foregroundActive {
            return false
        }
        let viewport = self.scrollViewport.convert(self.scrollViewport.bounds, to: window).intersection(window.bounds)
        if !viewport.isNull, viewport.width > 1, viewport.height > 1 {
            // Sample actual viewport points, so a shifted clip/label or partial
            // overlay does not falsely invalidate the user's visible preview.
            for y in [CGFloat(0.5), 0.25, 0.75] {
                for x in [CGFloat(0.5), 0.25, 0.75] {
                    let point = CGPoint(x: viewport.minX + viewport.width * x, y: viewport.minY + viewport.height * y)
                    if let hit = window.hitTest(point, with: nil), hit === self || hit.isDescendant(of: self) {
                        return true
                    }
                }
            }
        }
        // In extreme Dynamic Type/landscape layouts the pinned cancel control
        // may be the only remaining visible preview surface. It is not the CTA.
        let cancelPoint = self.cancelButton.convert(CGPoint(x: self.cancelButton.bounds.midX, y: self.cancelButton.bounds.midY), to: window)
        guard !self.cancelButton.bounds.isEmpty, window.bounds.contains(cancelPoint),
              let hit = window.hitTest(cancelPoint, with: nil) else { return false }
        return hit === self.cancelButton || hit.isDescendant(of: self.cancelButton)
    }

    /// Only the initial explicit action still requires its own rendered target.
    private func isExplicitSendTargetVisible(in host: UIView) -> Bool {
        guard self.isForegroundVisible(in: host), self.sendButton.isEnabled,
              let window = self.window, !self.sendButton.bounds.isEmpty else { return false }
        let point = self.sendButton.convert(CGPoint(x: self.sendButton.bounds.midX, y: self.sendButton.bounds.midY), to: window)
        guard window.bounds.contains(point), let hit = window.hitTest(point, with: nil) else { return false }
        return hit === self.sendButton || hit.isDescendant(of: self.sendButton)
    }

    @objc private func sendPressed() {
        guard !self.cancelled, self.export == nil, let asset, let track = asset.tracks(withMediaType: .video).first,
              self.end > self.start, self.end - self.start <= 60.000001,
              let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else { return }
        guard let host = self.superview, self.isExplicitSendTargetVisible(in: host), self.validate() else {
            self.fail(self.tr("Video messages are not available in this chat now.", "Сейчас кружки недоступны в этом чате."))
            return
        }
        let selectedShape = self.playerView.shape
        guard selectedShape == .circle || self.canChooseShape() else {
            self.fail(self.tr("This shape is no longer available. Cancel and choose Circle.", "Эта форма больше недоступна. Нажмите «Отмена» и выберите круг."))
            return
        }
        self.pausePreview()
        let original = CGRect(origin: .zero, size: track.naturalSize)
        let oriented = original.applying(track.preferredTransform).standardized
        guard let (crop, trimStart, trimEnd) = bananaRoundVideoGeometry(size: oriented.size, crop: nil, duration: asset.duration.seconds, trimStart: self.start, trimEnd: self.end) else {
            self.fail(self.tr("This video cannot be converted.", "Не удалось преобразовать видео."))
            return
        }
        let side = crop.width
        let dimensions = videoMessageDimensions(for: crop.size)
        guard dimensions.width == dimensions.height, dimensions.width >= 16, dimensions.width <= 480 else {
            self.fail(self.tr("This video cannot be converted.", "Не удалось преобразовать видео."))
            return
        }
        let transform = track.preferredTransform
            .concatenating(CGAffineTransform(translationX: -oriented.minX - crop.minX, y: -oriented.minY - crop.minY))
            .concatenating(CGAffineTransform(scaleX: dimensions.width / side, y: dimensions.height / side))
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: asset.duration)
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.renderSize = dimensions
        composition.frameDuration = CMTime(value: 1, timescale: 30)
        composition.instructions = [instruction]
        if selectedShape != .circle {
            guard BananaGalleryShapeSanitizer.install(shape: selectedShape, on: composition) else {
                self.fail(self.tr("Could not prepare this video shape. Nothing was sent.", "Не удалось подготовить форму. Ничего не отправлено."))
                return
            }
        }
        session.videoComposition = composition
        session.audioMix = self.audioMix
        session.timeRange = CMTimeRange(start: CMTime(seconds: trimStart, preferredTimescale: 600), end: CMTime(seconds: trimEnd, preferredTimescale: 600))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("banana-round-" + UUID().uuidString + ".mp4")
        session.outputURL = url
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        // Do not carry library GPS, device, author, or private metadata into
        // the outgoing round-video resource. Only normal container tags remain.
        session.metadata = []
        session.metadataItemFilter = .forSharing()
        session.fileLengthLimit = Self.maximumBytes
        self.shapeButton.isEnabled = false
        self.export = session
        self.outputURL = url
        self.startSlider.isEnabled = false
        self.endSlider.isEnabled = false
        self.playButton.isEnabled = false
        self.sendButton.isEnabled = false
        self.sendButton.alpha = 0.5
        self.statusLabel.text = self.tr("Preparing video message…", "Подготовка кружка…")
        let requiresAudio = !asset.tracks(withMediaType: .audio).isEmpty
        session.exportAsynchronously { [weak self] in
            var result: BananaRoundVideoOutput?
            if session.status == .completed {
                let output = AVURLAsset(url: url)
                let videoTracks = output.tracks(withMediaType: .video)
                if videoTracks.count == 1, let video = videoTracks.first {
                    let size = video.naturalSize.applying(video.preferredTransform)
                    let width = abs(size.width).rounded()
                    let height = abs(size.height).rounded()
                    let duration = output.duration.seconds
                    let codec = (video.formatDescriptions as? [CMFormatDescription])?.first.map { CMFormatDescriptionGetMediaSubType($0) }
                    if codec == kCMVideoCodecType_H264, width.isFinite, height.isFinite, width == height, width >= 16, width <= 480, duration.isFinite, duration > 0, duration <= 60,
                       !bananaRoundVideoHasPrivateMetadata(output),
                       (!requiresAudio || !output.tracks(withMediaType: .audio).isEmpty),
                       let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                       let fileSize = attributes[.size] as? NSNumber, fileSize.int64Value > 0, fileSize.int64Value <= Self.maximumBytes {
                        let thumbnail: Data?
                        if selectedShape == .circle {
                            let generator = AVAssetImageGenerator(asset: output)
                            generator.appliesPreferredTrackTransform = true
                            generator.maximumSize = CGSize(width: 240, height: 240)
                            thumbnail = (try? generator.copyCGImage(at: .zero, actualTime: nil)).flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.7) }
                        } else {
                            thumbnail = BananaGalleryShapeSanitizer.thumbnail(fromEncodedURL: url)
                        }
                        let events = BananaGalleryVideoShape.events(shape: selectedShape, width: Int32(width), height: Int32(height), tracks: videoTracks.count, timescale: video.naturalTimeScale, duration: duration)
                        // Never silently downgrade an explicitly chosen shape to an ordinary video message.
                        if selectedShape == .circle || (events != nil && thumbnail != nil) {
                            result = BananaRoundVideoOutput(path: url.path, duration: duration, dimensions: PixelDimensions(width: Int32(width), height: Int32(height)), size: fileSize.int64Value, thumbnail: thumbnail, displayMetadata: events.map { TelegramMediaVideoDisplayMetadata($0) })
                        }
                    }
                }
            }
            DispatchQueue.main.async {
                guard let self, !self.cancelled else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                self.export = nil
                self.outputURL = nil
                guard let host = self.superview, self.isForegroundVisible(in: host) else {
                    try? FileManager.default.removeItem(at: url)
                    if UIApplication.shared.applicationState == .active, self.window != nil {
                        UIAccessibility.post(notification: .announcement, argument: self.tr("Video message was not sent.", "Кружок не отправлен."))
                    }
                    self.cancelFromGallery()
                    return
                }
                guard self.validate() else {
                    try? FileManager.default.removeItem(at: url)
                    self.fail(self.tr("Video message was not sent. Return to the gallery and try again.", "Кружок не отправлен. Вернитесь в галерею и попробуйте снова."))
                    return
                }
                guard selectedShape == .circle || self.canChooseShape() else {
                    try? FileManager.default.removeItem(at: url)
                    self.fail(self.tr("This shape is no longer available. Video message was not sent.", "Эта форма больше недоступна. Видеосообщение не отправлено."))
                    return
                }
                if let result, self.commit(result) {
                    self.committed = true
                    self.cancel()
                    self.removeFromSuperview()
                } else {
                    try? FileManager.default.removeItem(at: url)
                    self.fail(self.tr("Video message was not sent. Return to the gallery and try again.", "Кружок не отправлен. Вернитесь в галерею и попробуйте снова."))
                }
            }
        }
    }

    private func fail(_ reason: String) {
        self.statusLabel.text = reason
        self.sendButton.isEnabled = false
        self.sendButton.alpha = 0.5
        UIAccessibility.post(notification: .announcement, argument: reason)
    }

    public func cancelFromGallery() {
        self.cancel()
        self.removeFromSuperview()
    }

    @objc private func cancelPressed() {
        self.cancel()
        self.removeFromSuperview()
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private func cancel() {
        guard !self.cancelled else { return }
        self.cancelled = true
        if let requestId = self.requestId {
            PHImageManager.default().cancelImageRequest(requestId)
        }
        self.requestId = nil
        self.player?.pause()
        self.playerView.playerLayer.player = nil
        self.player = nil
        if let observer = self.playbackObserver { NotificationCenter.default.removeObserver(observer) }
        self.playbackObserver = nil
        if let observer = self.inactiveObserver { NotificationCenter.default.removeObserver(observer) }
        self.inactiveObserver = nil
        if !self.committed { self.onCancel?() }
        // The export callback owns removal after cancellation (avoid racing an active writer).
        self.export?.cancelExport()
        if self.export == nil, let outputURL = self.outputURL { try? FileManager.default.removeItem(at: outputURL) }
        self.export = nil
        self.outputURL = nil
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window != nil {
            self.didAttach = true
        } else if self.didAttach {
            self.cancel()
        }
    }

    deinit {
        self.cancel()
    }
}
