import Foundation
import UIKit
import AVFoundation
import Display
import AsyncDisplayKit
import ComponentFlow
import SwiftSignalKit
import ViewControllerComponent
import ComponentDisplayAdapters
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import TelegramCore
import PresentationDataUtils
import Camera
import CameraLegacy
import CameraNeo
import MultilineTextComponent
import BlurredBackgroundComponent
import PlainButtonComponent
import Photos
import TooltipUI
import BundleIconComponent
import CameraButtonComponent
import TelegramNotices
import DeviceAccess
import MediaEditor
import MediaResources
import LocalMediaResources
import ImageCompression
import LegacyMediaPickerUI
import TelegramAudio
import ChatSendMessageActionUI
import ChatControllerInteraction
import LottieComponent
import GlassBackgroundComponent

// Arena: the round-video zoom control. Collapsed, it is a glass capsule like the camera buttons next to it, with one
// button per lens; the button of the lens in use shows the live zoom, as in the Camera app. A swipe on it or a pinch turns
// the same capsule into a dial: the ticks move under a fixed center mark and the value sits above the mark, inside the
// capsule, so nothing covers the video.

// A finger move of this many points doubles or halves the zoom on the dial.
private let roundVideoZoomPointsPerOctave: CGFloat = 60.0

// The zoom as the titles show it, to one decimal. The highlighted button is picked by the same value, so a zoom that reads
// «1×» never shows up on the «0,5» button next to «1».
private func roundVideoZoomShownValue(_ value: CGFloat) -> CGFloat {
    return (value * 10.0).rounded() / 10.0
}

// «1×», «1,4×», «0,5»: one decimal at most, with the decimal separator of the app's number format.
private func roundVideoZoomTitle(_ value: CGFloat, decimalSeparator: String, suffix: Bool = true) -> String {
    var text = String(format: "%.1f", Double(roundVideoZoomShownValue(value)))
    if text.hasSuffix(".0") {
        text.removeLast(2)
    }
    text = text.replacingOccurrences(of: ".", with: decimalSeparator)
    return suffix ? text + "×" : text
}

// A swipe or a pinch passes a short dead zone at every lens, so it rests on 0.5×, 1×, 2×… and leaves it without a jump.
// A position is log2 of the zoom plus `2 × halfWidth` of extra travel for every lens below it; the zone spans the
// travel of В±4 % of zoom around the lens.
private struct RoundVideoZoomDetents {
    private let lenses: [(log: CGFloat, value: CGFloat)]
    private let halfWidth: CGFloat = log2(1.04)

    init(lensValues: [CGFloat]) {
        self.lenses = lensValues.map { (log: log2($0), value: $0) }.sorted(by: { $0.log < $1.log })
    }

    func position(for value: CGFloat) -> CGFloat {
        let logValue = log2(value)
        var position = logValue
        for lens in self.lenses {
            if lens.log < logValue - 0.0001 {
                position += 2.0 * self.halfWidth
            } else if abs(lens.log - logValue) <= 0.0001 {
                position += self.halfWidth
            }
        }
        return position
    }

    // The zoom at a position, and the lens it rests on when the position is inside a dead zone.
    func value(at position: CGFloat) -> (value: CGFloat, lens: CGFloat?) {
        var offset: CGFloat = 0.0
        for lens in self.lenses {
            let start = lens.log + offset
            if position < start {
                return (pow(2.0, position - offset), nil)
            }
            if position <= start + 2.0 * self.halfWidth {
                return (lens.value, lens.value)
            }
            offset += 2.0 * self.halfWidth
        }
        return (pow(2.0, position - offset), nil)
    }
}

// The whole values the dial labels besides the lenses, as a log ruler does: towards 10× an octave is too short to fit
// 7 and 9 as well.
private let roundVideoZoomDialWholeValues: [CGFloat] = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0]

// The expanded state: ticks every eighth of an octave, a longer labeled tick per lens and per whole value that has room
// for its label, and a fixed mark in the middle.
private final class RoundVideoZoomDialView: UIView {
    private struct Label {
        let logValue: CGFloat
        let text: NSString
        let size: CGSize
    }

    private let valueLabel = UILabel()
    private let fadeMaskLayer = CAGradientLayer()
    private var labelFont = Font.with(size: floor(PresentationFontSize.regular.baseDisplaySize * 11.0 / 17.0), design: .round, weight: .medium)
    private var labels: [Label] = []

    private var lensValues: [CGFloat] = []
    private var minimumValue: CGFloat = 1.0
    private var maximumValue: CGFloat = 1.0
    private var value: CGFloat = 1.0
    private var decimalSeparator: String = "."
    private var controlColor: UIColor = .white
    private var accentColor: UIColor = .white

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.isOpaque = false
        self.isUserInteractionEnabled = false
        self.contentMode = .redraw

        // Monospaced digits, so the centered value doesn't wobble sideways as it changes.
        self.valueLabel.textAlignment = .center
        self.addSubview(self.valueLabel)

        // The ticks fade out towards the ends of the capsule, like a wheel turning away.
        self.fadeMaskLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.fadeMaskLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.fadeMaskLayer.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        self.fadeMaskLayer.locations = [0.0, 0.22, 0.78, 1.0]
        self.layer.mask = self.fadeMaskLayer
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(lensValues: [CGFloat], minimumValue: CGFloat, maximumValue: CGFloat, value: CGFloat, decimalSeparator: String, controlColor: UIColor, accentColor: UIColor, fontSize: CGFloat) {
        let nextLabelFont = Font.with(size: floor(fontSize * 11.0 / 17.0), design: .round, weight: .medium)
        let nextValueFont = Font.with(size: floor(fontSize * 13.0 / 17.0), design: .round, weight: .semibold, traits: .monospacedNumbers)
        let labelsChanged = self.lensValues != lensValues || self.minimumValue != minimumValue || self.maximumValue != maximumValue || self.decimalSeparator != decimalSeparator || self.labelFont.pointSize != nextLabelFont.pointSize
        var changed = labelsChanged || self.value != value
        changed = changed || !self.controlColor.isEqual(controlColor) || !self.accentColor.isEqual(accentColor)
        self.lensValues = lensValues
        self.minimumValue = minimumValue
        self.maximumValue = maximumValue
        self.value = value
        self.decimalSeparator = decimalSeparator
        self.controlColor = controlColor
        self.accentColor = accentColor
        self.labelFont = nextLabelFont
        self.valueLabel.font = nextValueFont
        self.valueLabel.text = roundVideoZoomTitle(value, decimalSeparator: decimalSeparator)
        self.valueLabel.textColor = accentColor
        if labelsChanged {
            self.labels = self.placeLabels()
        }
        if changed {
            self.setNeedsDisplay()
        }
    }

    // The lenses are placed first, so a whole value equal to a lens, or one whose label would crowd a label already
    // placed, is the one left out.
    private func placeLabels() -> [Label] {
        let attributes: [NSAttributedString.Key: Any] = [.font: self.labelFont]
        var labels: [Label] = []
        for value in self.lensValues.sorted() + roundVideoZoomDialWholeValues {
            if value < self.minimumValue - 0.001 || value > self.maximumValue + 0.001 {
                continue
            }
            let text = roundVideoZoomTitle(value, decimalSeparator: self.decimalSeparator, suffix: false) as NSString
            let label = Label(logValue: log2(value), text: text, size: text.size(withAttributes: attributes))
            let isCrowded = labels.contains(where: { placed in
                let distance = abs(placed.logValue - label.logValue) * roundVideoZoomPointsPerOctave
                return distance < (placed.size.width + label.size.width) / 2.0 + 6.0
            })
            if !isCrowded {
                labels.append(label)
            }
        }
        return labels
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.fadeMaskLayer.frame = self.bounds
        CATransaction.commit()
        self.valueLabel.frame = CGRect(x: 0.0, y: 6.0, width: self.bounds.width, height: 16.0)
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), self.maximumValue > self.minimumValue else {
            return
        }
        let width = self.bounds.width
        let centerX = width / 2.0
        let logValue = log2(min(max(self.value, self.minimumValue), self.maximumValue))

        // Short ticks every eighth of an octave, none next to a labeled tick, and nothing past the ends of the range.
        context.setStrokeColor(self.controlColor.withAlphaComponent(0.4).cgColor)
        context.setLineWidth(1.0)
        var step = Int(ceil(log2(self.minimumValue) * 8.0 - 0.001))
        let lastStep = Int(floor(log2(self.maximumValue) * 8.0 + 0.001))
        while step <= lastStep {
            let logZoom = CGFloat(step) / 8.0
            step += 1
            let x = centerX + (logZoom - logValue) * roundVideoZoomPointsPerOctave
            if x < 0.0 || x > width || self.labels.contains(where: { abs($0.logValue - logZoom) < 0.06 }) {
                continue
            }
            context.move(to: CGPoint(x: x, y: 28.0))
            context.addLine(to: CGPoint(x: x, y: 36.0))
        }
        context.strokePath()

        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: self.labelFont,
            .foregroundColor: self.controlColor
        ]
        context.setStrokeColor(self.controlColor.cgColor)
        context.setLineWidth(1.5)
        for label in self.labels {
            let x = centerX + (label.logValue - logValue) * roundVideoZoomPointsPerOctave
            if x < -20.0 || x > width + 20.0 {
                continue
            }
            context.move(to: CGPoint(x: x, y: 25.0))
            context.addLine(to: CGPoint(x: x, y: 36.0))
            context.strokePath()
            label.text.draw(at: CGPoint(x: x - label.size.width / 2.0, y: 38.0), withAttributes: labelAttributes)
        }

        context.setStrokeColor(self.accentColor.cgColor)
        context.setLineWidth(2.5)
        context.setLineCap(.round)
        context.move(to: CGPoint(x: centerX, y: 23.0))
        context.addLine(to: CGPoint(x: centerX, y: 37.0))
        context.strokePath()
    }
}

// The parent sets the frame: the whole 56 pt high area the dial may take. The collapsed capsule (40 pt high) is centered
// in it, and the expanded one fills it.
private final class RoundVideoZoomControl: UIView {
    var presetPressed: ((CGFloat) -> Void)?

    private let backgroundView = GlassBackgroundView()
    private let clipView = UIView()
    private let presetsView = UIView()
    private let dialView = RoundVideoZoomDialView()
    private var presetButtons: [UIButton] = []
    private var buttonValues: [CGFloat] = []
    // The other lenses get a smaller font rather than a scaled-down button, which would shrink their touch area too.
    // Monospaced digits keep the live value from wobbling sideways.
    private var activeButtonFont = Font.with(size: floor(PresentationFontSize.regular.baseDisplaySize * 13.0 / 17.0), design: .round, weight: .semibold, traits: .monospacedNumbers)
    private var inactiveButtonFont = Font.with(size: floor(PresentationFontSize.regular.baseDisplaySize * 12.0 / 17.0), design: .round, weight: .semibold)

    override init(frame: CGRect) {
        super.init(frame: frame)

        // iOS 26/27 can drop real touches to an entirely empty layer, even when
        // hitTest returns it. Keep the pan target rendered without adding a tint.
        self.layer.contents = generateImage(CGSize(width: 1.0, height: 1.0), rotatedContext: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
        })?.cgImage
        self.clipView.clipsToBounds = true
        self.addSubview(self.backgroundView)
        self.addSubview(self.clipView)
        self.clipView.addSubview(self.presetsView)
        self.clipView.addSubview(self.dialView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let result = super.hitTest(point, with: event) else {
            return nil
        }
        // Preserve lens taps; the transparent clipping/preset containers must not
        // become the touch target while the expanded dial is being dragged.
        return result is UIButton ? result : self
    }

    @objc private func presetButtonPressed(_ sender: UIButton) {
        if let index = self.presetButtons.firstIndex(where: { $0 === sender }), index < self.buttonValues.count {
            self.presetPressed?(self.buttonValues[index])
        }
    }

    func update(buttonValues: [CGFloat], lensValues: [CGFloat], minimumValue: CGFloat, maximumValue: CGFloat, value: CGFloat, isExpanded: Bool, theme: PresentationTheme, decimalSeparator: String, fontSize: CGFloat, transition: ComponentTransition) {
        let controlColor = theme.chat.inputPanel.panelControlColor
        let accentColor = theme.chat.inputPanel.panelControlAccentColor
        let buttonSize: CGFloat = 34.0
        let buttonSpacing: CGFloat = 2.0
        let buttonInset: CGFloat = 3.0
        let collapsedHeight: CGFloat = 40.0
        self.activeButtonFont = Font.with(size: floor(fontSize * 13.0 / 17.0), design: .round, weight: .semibold, traits: .monospacedNumbers)
        self.inactiveButtonFont = Font.with(size: floor(fontSize * 12.0 / 17.0), design: .round, weight: .semibold)

        if self.buttonValues != buttonValues {
            self.buttonValues = buttonValues
            for button in self.presetButtons {
                button.removeFromSuperview()
            }
            self.presetButtons = buttonValues.map { _ in
                // Not `.system`: a system button fades every title change, and the active title follows the zoom.
                let button = UIButton(type: .custom)
                button.layer.cornerRadius = buttonSize / 2.0
                button.addTarget(self, action: #selector(self.presetButtonPressed(_:)), for: .touchUpInside)
                self.presetsView.addSubview(button)
                return button
            }
        }

        let size = self.bounds.size
        let count = CGFloat(buttonValues.count)
        let collapsedWidth = count * buttonSize + max(0.0, count - 1.0) * buttonSpacing + buttonInset * 2.0
        let collapsedFrame = CGRect(x: floorToScreenPixels((size.width - collapsedWidth) / 2.0), y: floorToScreenPixels((size.height - collapsedHeight) / 2.0), width: collapsedWidth, height: collapsedHeight)
        let capsuleFrame = isExpanded ? CGRect(origin: CGPoint(), size: size) : collapsedFrame

        transition.setFrame(view: self.backgroundView, frame: capsuleFrame)
        self.backgroundView.update(size: capsuleFrame.size, cornerRadius: capsuleFrame.height / 2.0, isDark: theme.overallDarkAppearance, tintColor: .init(kind: .panel), transition: transition)

        // The clip follows the capsule, while the buttons and the dial inside it keep their place in the control.
        transition.setFrame(view: self.clipView, frame: capsuleFrame)
        transition.setCornerRadius(layer: self.clipView.layer, cornerRadius: capsuleFrame.height / 2.0)
        let contentFrame = CGRect(origin: CGPoint(x: -capsuleFrame.minX, y: -capsuleFrame.minY), size: size)
        transition.setFrame(view: self.presetsView, frame: contentFrame)
        transition.setFrame(view: self.dialView, frame: contentFrame)
        transition.setAlpha(view: self.presetsView, alpha: isExpanded ? 0.0 : 1.0)
        transition.setAlpha(view: self.dialView, alpha: isExpanded ? 1.0 : 0.0)

        // Up to the next lens the camera still films through the previous one, so that button shows the live zoom.
        let shownValue = roundVideoZoomShownValue(value)
        var activeIndex = 0
        for (index, buttonValue) in buttonValues.enumerated() where buttonValue <= shownValue + 0.001 {
            activeIndex = index
        }
        for (index, button) in self.presetButtons.enumerated() {
            let isActive = index == activeIndex
            let titleColor = isActive ? accentColor : controlColor
            let title = isActive ? roundVideoZoomTitle(value, decimalSeparator: decimalSeparator) : roundVideoZoomTitle(buttonValues[index], decimalSeparator: decimalSeparator, suffix: false)
            button.titleLabel?.font = isActive ? self.activeButtonFont : self.inactiveButtonFont
            button.setTitle(title, for: .normal)
            button.setTitleColor(titleColor, for: .normal)
            button.setTitleColor(titleColor.withAlphaComponent(0.5), for: .highlighted)
            transition.setFrame(view: button, frame: CGRect(x: collapsedFrame.minX + buttonInset + CGFloat(index) * (buttonSize + buttonSpacing), y: collapsedFrame.minY + buttonInset, width: buttonSize, height: buttonSize))
            transition.setBackgroundColor(view: button, color: controlColor.withAlphaComponent(isActive ? 0.15 : 0.0))
        }

        self.dialView.update(lensValues: lensValues, minimumValue: minimumValue, maximumValue: maximumValue, value: value, decimalSeparator: decimalSeparator, controlColor: controlColor, accentColor: accentColor, fontSize: fontSize)
    }
}

// Keep useful zoom reachable on cameras whose raw digital limit is much larger.
private let maxRoundVideoZoom: CGFloat = 10.0

private func storeUneditedVideoMessage(
    path: String,
    hasAdjustments: Bool,
    liveUploadId: Int64?,
    store: (Int64, Data) -> Bool
) -> Int64? {
    guard !hasAdjustments,
          let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
          !data.isEmpty else {
        return nil
    }
    let id = liveUploadId ?? Int64.random(in: Int64.min ... Int64.max)
    guard store(id, data) else {
        return nil
    }
    return id
}

/// Telegram keeps `round_message` only for a square file of at most 480 px and at most 60 s.
/// Anything else is delivered as a regular video, even when the client set `.instantRoundVideo`.
/// An unread track reports a zero size; that used to pass the square check (`0 == 0`) and the
/// unverified file, including a dual-camera CameraLegacy capture, was uploaded as-is.
private func roundVideoTrackSizeIsServerSafe(width: CGFloat, height: CGFloat, maximumSide: CGFloat) -> Bool {
    if width < 1.0 || height < 1.0 {
        return false
    }
    if abs(width - height) > 1.0 {
        return false
    }
    if max(width, height) > maximumSide + 0.5 {
        return false
    }
    return true
}

private func roundVideoRecordingNeedsExport(path: String, dimensions: PixelDimensions, duration: Double) -> Bool {
    let maximumSide = Int32(RoundVideoRecordingProfile.maximumOutputSide)
    if dimensions.width != dimensions.height || dimensions.width <= 0 || dimensions.width > maximumSide {
        return true
    }
    if !duration.isFinite || duration <= 0.0 || duration > RoundVideoRecordingProfile.maximumDuration {
        return true
    }
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let assetDuration = asset.duration.seconds
    if assetDuration.isFinite && (assetDuration <= 0.0 || assetDuration > RoundVideoRecordingProfile.maximumDuration) {
        return true
    }
    guard let track = asset.tracks(withMediaType: .video).first else {
        return true
    }
    let natural = track.naturalSize
    let transformed = natural.applying(track.preferredTransform)
    if !roundVideoTrackSizeIsServerSafe(width: abs(natural.width), height: abs(natural.height), maximumSide: CGFloat(maximumSide)) {
        return true
    }
    if !roundVideoTrackSizeIsServerSafe(width: abs(transformed.width), height: abs(transformed.height), maximumSide: CGFloat(maximumSide)) {
        return true
    }
    var sawFormatSize = false
    for case let description as CMFormatDescription in track.formatDescriptions {
        let formatSize = CMVideoFormatDescriptionGetDimensions(description)
        sawFormatSize = true
        if !roundVideoTrackSizeIsServerSafe(width: CGFloat(formatSize.width), height: CGFloat(formatSize.height), maximumSide: CGFloat(maximumSide)) {
            return true
        }
    }
    if !sawFormatSize {
        return true
    }
    return false
}

struct CameraState: Equatable {
    enum Recording: Equatable {
        case none
        case holding
        case handsFree
    }
    enum FlashTint: Equatable {
        case white
        case yellow
        case blue
        
        var color: UIColor {
            switch self {
            case .white:
                return .white
            case .yellow:
                return UIColor(rgb: 0xffed8c)
            case .blue:
                return UIColor(rgb: 0x8cdfff)
            }
        }
    }
    
    let position: Camera.Position
    let flashMode: Camera.FlashMode
    let flashModeDidChange: Bool
    let flashTint: FlashTint
    let flashTintSize: CGFloat
    let recording: Recording
    let duration: Double
    let isDualCameraEnabled: Bool
    let isViewOnceEnabled: Bool
    
    func updatedPosition(_ position: Camera.Position) -> CameraState {
        return CameraState(position: position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: self.isViewOnceEnabled)
    }
    
    func updatedFlashMode(_ flashMode: Camera.FlashMode) -> CameraState {
        return CameraState(position: self.position, flashMode: flashMode, flashModeDidChange: self.flashMode != flashMode, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: self.isViewOnceEnabled)
    }
    
    func updatedFlashTint(_ flashTint: FlashTint) -> CameraState {
        return CameraState(position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: self.isViewOnceEnabled)
    }
    
    func updatedFlashTintSize(_ flashTintSize: CGFloat) -> CameraState {
        return CameraState(position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: self.isViewOnceEnabled)
    }

    func updatedRecording(_ recording: Recording) -> CameraState {
        var flashModeDidChange = self.flashModeDidChange
        if case .none = self.recording {
            flashModeDidChange = false
        }
        return CameraState(position: self.position, flashMode: self.flashMode, flashModeDidChange: flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: self.isViewOnceEnabled)
    }
    
    func updatedDuration(_ duration: Double) -> CameraState {
        return CameraState(position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: self.isViewOnceEnabled)
    }
    
    func updatedIsViewOnceEnabled(_ isViewOnceEnabled: Bool) -> CameraState {
        return CameraState(position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: isViewOnceEnabled)
    }
}

struct PreviewState: Equatable {
    let composition: AVComposition
    let trimRange: Range<Double>?
    let isMuted: Bool
}

enum CameraScreenTransition {
    case animateIn
    case animateOut
    case finishedAnimateIn
}

private let viewOnceButtonTag = GenericComponentViewTag()

private final class VideoMessageCameraScreenComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let cameraState: CameraState
    let containerSize: CGSize
    let previewFrame: CGRect
    let safeInsets: UIEdgeInsets
    let layoutHeight: CGFloat
    let chatPaneMinX: CGFloat?
    let isPreviewing: Bool
    let isMuted: Bool
    let totalDuration: Double
    let getController: () -> VideoMessageCameraScreen?
    let present: (ViewController) -> Void
    let push: (ViewController) -> Void
    let startRecording: ActionSlot<Void>
    let stopRecording: ActionSlot<Void>
    let cancelRecording: ActionSlot<Void>
    let completion: ActionSlot<VideoMessageCameraScreen.CaptureResult>
    
    init(
        context: AccountContext,
        cameraState: CameraState,
        containerSize: CGSize,
        previewFrame: CGRect,
        safeInsets: UIEdgeInsets,
        layoutHeight: CGFloat,
        chatPaneMinX: CGFloat?,
        isPreviewing: Bool,
        isMuted: Bool,
        totalDuration: Double,
        getController: @escaping () -> VideoMessageCameraScreen?,
        present: @escaping (ViewController) -> Void,
        push: @escaping (ViewController) -> Void,
        startRecording: ActionSlot<Void>,
        stopRecording: ActionSlot<Void>,
        cancelRecording: ActionSlot<Void>,
        completion: ActionSlot<VideoMessageCameraScreen.CaptureResult>
    ) {
        self.context = context
        self.cameraState = cameraState
        self.containerSize = containerSize
        self.previewFrame = previewFrame
        self.safeInsets = safeInsets
        self.layoutHeight = layoutHeight
        self.chatPaneMinX = chatPaneMinX
        self.isPreviewing = isPreviewing
        self.isMuted = isMuted
        self.totalDuration = totalDuration
        self.getController = getController
        self.present = present
        self.push = push
        self.startRecording = startRecording
        self.stopRecording = stopRecording
        self.cancelRecording = cancelRecording
        self.completion = completion
    }
    
    static func ==(lhs: VideoMessageCameraScreenComponent, rhs: VideoMessageCameraScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.previewFrame != rhs.previewFrame {
            return false
        }
        if lhs.safeInsets != rhs.safeInsets {
            return false
        }
        if lhs.layoutHeight != rhs.layoutHeight {
            return false
        }
        if lhs.chatPaneMinX != rhs.chatPaneMinX {
            return false
        }
        if lhs.cameraState != rhs.cameraState {
            return false
        }
        if lhs.containerSize != rhs.containerSize {
            return false
        }
        if lhs.isPreviewing != rhs.isPreviewing {
            return false
        }
        if lhs.isMuted != rhs.isMuted {
            return false
        }
        if lhs.totalDuration != rhs.totalDuration {
            return false
        }
        return true
    }
    
    final class State: ComponentState {
        enum ImageKey: Hashable {
            case flip
            case flash
            case flashImage
        }
        private var cachedImages: [ImageKey: UIImage] = [:]
        func image(_ key: ImageKey, theme: PresentationTheme) -> UIImage {
            if let image = self.cachedImages[key] {
                return image
            } else {
                var image: UIImage
                switch key {
                case .flip:
                    image = UIImage(bundleImageName: "Camera/VideoMessageFlip")!.withRenderingMode(.alwaysTemplate)
                case .flash:
                    image = UIImage(bundleImageName: "Camera/VideoMessageFlash")!.withRenderingMode(.alwaysTemplate)
                case .flashImage:
                    image = generateImage(CGSize(width: 393.0, height: 852.0), rotatedContext: { size, context in
                        context.clear(CGRect(origin: .zero, size: size))
                        
                        var locations: [CGFloat] = [0.0, 0.2, 0.6, 1.0]
                        let colors: [CGColor] = [UIColor(rgb: 0xffffff, alpha: 0.25).cgColor, UIColor(rgb: 0xffffff, alpha: 0.25).cgColor, UIColor(rgb: 0xffffff, alpha: 1.0).cgColor, UIColor(rgb: 0xffffff, alpha: 1.0).cgColor]
                        let colorSpace = CGColorSpaceCreateDeviceRGB()
                        let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations)!
                        
                        let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0 - 10.0)
                        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: size.width, options: .drawsAfterEndLocation)
                    })!.withRenderingMode(.alwaysTemplate)
                }
                cachedImages[key] = image
                return image
            }
        }
                
        private let context: AccountContext
        private let present: (ViewController) -> Void
        private let startRecording: ActionSlot<Void>
        private let stopRecording: ActionSlot<Void>
        private let cancelRecording: ActionSlot<Void>
        private let completion: ActionSlot<VideoMessageCameraScreen.CaptureResult>
        private let getController: () -> VideoMessageCameraScreen?
        
        private var resultDisposable = MetaDisposable()
        
        private var recordingSegmentDuration: Double = 0.0
        private var recordingSegmentId = 0
        private var recordingStartWatchdog: VideoMessageRecordingStartWatchdog?
        private var recordingStartWatchdogTimer: SwiftSignalKit.Timer?
                
        var cameraState: CameraState?
        
        var didDisplayViewOnce = false
        
        var displayingFlashTint = false
                    
        private let hapticFeedback = HapticFeedback()
        
        init(
            context: AccountContext,
            present: @escaping (ViewController) -> Void,
            startRecording: ActionSlot<Void>,
            stopRecording: ActionSlot<Void>,
            cancelRecording: ActionSlot<Void>,
            completion: ActionSlot<VideoMessageCameraScreen.CaptureResult>,
            getController: @escaping () -> VideoMessageCameraScreen? = {
                return nil
            }
        ) {
            self.context = context
            self.present = present
            self.startRecording = startRecording
            self.stopRecording = stopRecording
            self.cancelRecording = cancelRecording
            self.completion = completion
            self.getController = getController
            
            super.init()
            
            self.startRecording.connect({ [weak self] _ in
                if let self, let controller = getController() {
                    if controller.node.countdownEnabled && controller.node.results.isEmpty {
                        controller.beginRecordingCountdown { [weak self, weak controller] in
                            guard let self, let controller else { return }
                            self.startVideoRecording(pressing: !controller.scheduledLock)
                            controller.scheduledLock = false
                        }
                    } else {
                        self.startVideoRecording(pressing: !controller.scheduledLock)
                        controller.scheduledLock = false
                    }
                }
            })
            self.stopRecording.connect({ [weak self] _ in
                self?.stopVideoRecording()
            })
            
            self.cancelRecording.connect({ [weak self] _ in
                self?.cancelVideoRecording()
            })
        }
        
        deinit {
            self.resultDisposable.dispose()
            self.recordingStartWatchdogTimer?.invalidate()
        }
        
        func toggleViewOnce() {
            guard let controller = self.getController() else {
                return
            }
            controller.updateCameraState({ $0.updatedIsViewOnceEnabled(!$0.isViewOnceEnabled) }, transition: .easeInOut(duration: 0.2))
        }
        
        private var lastFlipTimestamp: Double?
        func togglePosition() {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            let currentTimestamp = CACurrentMediaTime()
            if let lastFlipTimestamp = self.lastFlipTimestamp, currentTimestamp - lastFlipTimestamp < 1.0 {
                return
            }
            self.lastFlipTimestamp = currentTimestamp
            
            let isFrontCamera = controller.cameraState.position == .back
            camera.togglePosition()
                                    
            self.hapticFeedback.impact(.veryLight)
            
            self.updateScreenBrightness(isFrontCamera: isFrontCamera)
            
            if isFrontCamera {
                camera.setTorchActive(false)
            } else {
                camera.setTorchActive(controller.cameraState.flashMode == .on)
            }
        }
        
        func toggleFlashMode() {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            var isFlashOn = false
            switch controller.cameraState.flashMode {
            case .off:
                isFlashOn = true
                camera.setFlashMode(.on)
            case .on:
                camera.setFlashMode(.off)
            default:
                camera.setFlashMode(.off)
            }
            self.hapticFeedback.impact(.light)
            
            self.updateScreenBrightness(isFlashOn: isFlashOn)
            
            if controller.cameraState.position == .back {
                camera.setTorchActive(isFlashOn)
            }
        }
        
        private var initialBrightness: CGFloat?
        private var brightnessArguments: (Double, Double, CGFloat, CGFloat)?
        private var brightnessAnimator: ConstantDisplayLinkAnimator?
        
        func updateScreenBrightness(isFrontCamera: Bool? = nil, isFlashOn: Bool? = nil) {
            guard let controller = self.getController() else {
                return
            }
            let isFrontCamera = isFrontCamera ?? (controller.cameraState.position == .front)
            let isFlashOn = isFlashOn ?? (controller.cameraState.flashMode == .on)
            
            if isFrontCamera && isFlashOn {
                if self.initialBrightness == nil {
                    self.initialBrightness = mainWindowScreen.brightness
                    self.brightnessArguments = (CACurrentMediaTime(), 0.2, mainWindowScreen.brightness, 1.0)
                    self.animateBrightnessChange()
                }
            } else {
                if let initialBrightness = self.initialBrightness {
                    self.initialBrightness = nil
                    self.brightnessArguments = (CACurrentMediaTime(), 0.2, mainWindowScreen.brightness, initialBrightness)
                    self.animateBrightnessChange()
                }
            }
        }
        
        private func animateBrightnessChange() {
            if self.brightnessAnimator == nil {
                self.brightnessAnimator = ConstantDisplayLinkAnimator(update: { [weak self] in
                    self?.animateBrightnessChange()
                })
                self.brightnessAnimator?.isPaused = true
            }
            
            if let (startTime, duration, initial, target) = self.brightnessArguments {
                self.brightnessAnimator?.isPaused = false
                
                let t = CGFloat(max(0.0, min(1.0, (CACurrentMediaTime() - startTime) / duration)))
                let value = initial + (target - initial) * t
                
                mainWindowScreen.brightness = value
                
                if t >= 1.0 {
                    self.brightnessArguments = nil
                    self.brightnessAnimator?.isPaused = true
                    self.brightnessAnimator?.invalidate()
                    self.brightnessAnimator = nil
                }
            } else {
                self.brightnessAnimator?.isPaused = true
                self.brightnessAnimator?.invalidate()
                self.brightnessAnimator = nil
            }
        }
        
        func startVideoRecording(pressing: Bool) {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            guard case .none = controller.cameraState.recording else {
                return
            }
            
            let currentTimestamp = CACurrentMediaTime()
            if let lastActionTimestamp = controller.lastActionTimestamp, currentTimestamp - lastActionTimestamp < 0.5 {
                return
            }
            controller.lastActionTimestamp = currentTimestamp
            controller.recordingStartGeneration += 1
            let generation = controller.recordingStartGeneration
        
            let initialDuration = controller.node.previewState?.composition.duration.seconds ?? 0.0
            let isFirstRecording = initialDuration.isZero
            controller.node.resumeCameraCapture()
            
            controller.node.dismissAllTooltips()
            controller.updateCameraState({ $0.updatedRecording(pressing ? .holding : .handsFree).updatedDuration(initialDuration) }, transition: .spring(duration: 0.4))
        
            controller.updatePreviewState({ _ in return nil }, transition: .spring(duration: 0.4))
            
            controller.isAwaitingFirstRecordedFrame = true
            self.startRecordingStartWatchdog(isResumedSegment: !controller.node.results.isEmpty)
            self.recordingSegmentId += 1
            controller.node.withReadyCamera(isFirstTime: !controller.node.cameraIsActive) { [weak self] in
                Queue.mainQueue().after(0.15) {
                    guard let self, let controller = self.getController(), !controller.isDismissed,
                          controller.recordingStartGeneration == generation, controller.cameraState.recording != .none else {
                        return
                    }
                    guard UIApplication.shared.applicationState == .active else {
                        controller.cancelRecordingCountdown()
                        controller.completion(nil, nil, nil, nil)
                        controller.requestDismiss(animated: false)
                        return
                    }
                    controller.recordingStartTime = controller.recordingStartTime ?? CACurrentMediaTime()
                    self.resultDisposable.set((camera.startRecording()
                    |> deliverOnMainQueue).startStrict(next: { [weak self] recordingData in
                        let duration = initialDuration + recordingData.duration
                        self?.recordingSegmentDuration = recordingData.duration
                        if let self, let controller = self.getController() {
                            if recordingData.duration > 0.0 {
                                controller.isAwaitingFirstRecordedFrame = false
                            }
                            controller.updateCameraState({ $0.updatedDuration(duration) }, transition: .easeInOut(duration: 0.1))
                            if isFirstRecording {
                                controller.node.setupLiveUpload(filePath: recordingData.filePath)
                            }
                            if duration > 59.5 {
                                controller.onStop()
                            }
                        }
                    }, error: { [weak self] _ in
                        self?.stopRecordingStartWatchdog()
                        if let self, let controller = self.getController() {
                            controller.isAwaitingFirstRecordedFrame = false
                            controller.completion(nil, nil, nil, nil)
                        }
                    }))
                }
            }
            
            if initialDuration > 0.0 {
                controller.onResume()
            }
            
            if controller.cameraState.position == .front && controller.cameraState.flashMode == .on {
                self.updateScreenBrightness()
            }
        }

        private func failVideoRecording() {
            guard let controller = self.getController(), !controller.isDismissed else {
                return
            }
            self.cancelVideoRecording()
            controller.completion(nil, nil, nil, nil)
        }
        
        func stopVideoRecording() {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            let currentTimestamp = CACurrentMediaTime()
            if let lastActionTimestamp = controller.lastActionTimestamp, currentTimestamp - lastActionTimestamp < 0.5 {
                return
            }
            controller.lastActionTimestamp = currentTimestamp
            
            var didReceiveResult = false
            self.resultDisposable.set((camera.stopRecording()
            |> deliverOnMainQueue).startStrict(next: { [weak self] result in
                didReceiveResult = true
                if let self, let controller = self.getController(), case let .finished(mainResult, _, duration, _, _) = result {
                    self.completion.invoke(
                        .video(VideoMessageCameraScreen.CaptureResult.Video(
                            videoPath: mainResult.path,
                            dimensions: PixelDimensions(mainResult.dimensions),
                            duration: duration,
                            thumbnail: mainResult.thumbnail
                        ))
                    )
                    controller.updateCameraState({ $0.updatedRecording(.none) }, transition: .spring(duration: 0.4))
                } else if case .failed = result {
                    self?.failVideoRecording()
                }
            }, completed: { [weak self] in
                if !didReceiveResult {
                    self?.failVideoRecording()
                }
            }))
            
            if let initialBrightness = self.initialBrightness {
                self.initialBrightness = nil
                self.brightnessArguments = (CACurrentMediaTime(), 0.2, mainWindowScreen.brightness, initialBrightness)
                self.animateBrightnessChange()
            }
        }
        
        func lockVideoRecording() {
            guard let controller = self.getController() else {
                return
            }
            controller.updateCameraState({ $0.updatedRecording(.handsFree) }, transition: .spring(duration: 0.4))
        }
        
        func cancelVideoRecording() {
            self.getController()?.cancelRecordingCountdown()
            if let initialBrightness = self.initialBrightness {
                self.initialBrightness = nil
                self.brightnessArguments = (CACurrentMediaTime(), 0.2, mainWindowScreen.brightness, initialBrightness)
                self.animateBrightnessChange()
            }
        }
        
        /// The recorders write nothing until the microphone delivers, so a silent microphone left the camera
        /// previewing with the timer at 0:00 for good (#256). See `VideoMessageRecordingStartWatchdog`.
        private func startRecordingStartWatchdog(isResumedSegment: Bool) {
            self.recordingStartWatchdogTimer?.invalidate()
            self.recordingSegmentDuration = 0.0
            self.recordingStartWatchdog = VideoMessageRecordingStartWatchdog(startTimestamp: CACurrentMediaTime(), isResumedSegment: isResumedSegment)
            
            let timer = SwiftSignalKit.Timer(timeout: 0.25, repeat: true, completion: { [weak self] in
                self?.checkRecordingStart()
            }, queue: Queue.mainQueue())
            self.recordingStartWatchdogTimer = timer
            timer.start()
        }
        
        private func stopRecordingStartWatchdog() {
            self.recordingStartWatchdogTimer?.invalidate()
            self.recordingStartWatchdogTimer = nil
            self.recordingStartWatchdog = nil
        }
        
        private func checkRecordingStart() {
            guard var watchdog = self.recordingStartWatchdog, let controller = self.getController() else {
                self.stopRecordingStartWatchdog()
                return
            }
            let timestamp = CACurrentMediaTime()
            let action = watchdog.update(timestamp: timestamp, duration: self.recordingSegmentDuration)
            self.recordingStartWatchdog = watchdog
            if watchdog.isFinished {
                self.stopRecordingStartWatchdog()
            }
            
            let elapsed = String(format: "%.2f", timestamp - watchdog.startTimestamp)
            let stage = watchdog.recorderRequestTimestamp.flatMap { String(format: "recorder requested %.2fs ago", timestamp - $0) } ?? "recorder not requested (no camera preview)"
            switch action {
            case .none:
                break
            case .reacquireAudioSession:
                Logger.shared.log("VideoMessageCamera", "nothing recorded \(elapsed)s after the press, \(stage): no microphone samples? reacquiring the audio session")
                controller.reacquireAudioSession()
            case .giveUp:
                Logger.shared.log("VideoMessageCamera", "nothing recorded \(elapsed)s after the press, \(stage): giving the recording up")
                controller.completion(nil, nil, nil, nil)
            case .stopWatching:
                // The chat's pause, as at the length limit: the segment ends without a result, back to the earlier ones.
                Logger.shared.log("VideoMessageCamera", "nothing recorded \(elapsed)s after the press, \(stage): back to the segments recorded before the pause")
                controller.onStop()
            }
        }
        
        func updateZoom(fraction: CGFloat) {
            guard let camera = self.getController()?.camera else {
                return
            }
            camera.setZoomLevel(fraction)
        }
    }
    
    func makeState() -> State {
        return State(context: self.context, present: self.present, startRecording: self.startRecording, stopRecording: self.stopRecording, cancelRecording: self.cancelRecording, completion: self.completion, getController: self.getController)
    }
    
    static var body: Body {
        let frontFlash = Child(Image.self)
        let flipButtonBackground = Child(GlassBackgroundComponent.self)
        let flipButton = Child(CameraButton.self)
        let flashButtonBackground = Child(GlassBackgroundComponent.self)
        let flashButton = Child(CameraButton.self)
        
        let viewOnceButton = Child(PlainButtonComponent.self)
        let recordMoreButton = Child(PlainButtonComponent.self)
        
        let muteIcon = Child(ZStack<Empty>.self)
        
        let flashAction = ActionSlot<Void>()
                        
        return { context in
            let environment = context.environment[ViewControllerComponentContainer.Environment.self].value
            let component = context.component
            let state = context.state
            let availableSize = context.component.containerSize
            
            var sideInset: CGFloat = 8.0
            if component.safeInsets.bottom <= 32.0 && environment.inputHeight == 0.0 {
                sideInset += 18.0
            }
            
            state.cameraState = component.cameraState
            
            var viewOnceOffset: CGFloat = 102.0
            
            var showViewOnce = false
            var showRecordMore = false
            if component.isPreviewing {
                showViewOnce = true
                if component.totalDuration < 59.0 {
                    showRecordMore = true
                    viewOnceOffset = 67.0
                } else {
                    viewOnceOffset = 14.0
                }
            } else if case .handsFree = component.cameraState.recording {
                showViewOnce = true
            }
            
            if let controller = component.getController() {
                if controller.scheduledLock {
                    showViewOnce = true
                }
                if !controller.viewOnceAvailable {
                    showViewOnce = false
                }
            }
            
            if state.didDisplayViewOnce {
                showViewOnce = true
            } else if showViewOnce {
                state.didDisplayViewOnce = true
            }
            
            if !component.isPreviewing {
                if case .on = component.cameraState.flashMode, case .front = component.cameraState.position {
                    let frontFlashPosition = CGPoint(x: component.previewFrame.midX, y: component.previewFrame.midY)
                    let frontFlashSize = CGSize(
                        width: max(abs(frontFlashPosition.x), abs(context.availableSize.width - frontFlashPosition.x)) * 2.0,
                        height: max(abs(frontFlashPosition.y), abs(context.availableSize.height - frontFlashPosition.y)) * 2.0
                    )
                    let frontFlash = frontFlash.update(
                        component: Image(image: state.image(.flashImage, theme: environment.theme), tintColor: component.cameraState.flashTint.color, contentMode: .scaleAspectFill),
                        availableSize: frontFlashSize,
                        transition: .easeInOut(duration: 0.2)
                    )
                    context.add(frontFlash
                        .position(frontFlashPosition)
                        .scale(1.5 - component.cameraState.flashTintSize * 0.5)
                        .appear(.default(alpha: true))
                        .disappear(ComponentTransition.Disappear({ view, transition, completion in
                            view.superview?.sendSubviewToBack(view)
                            transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                                completion()
                            })
                        }))
                    )
                }
                
                let flipButtonBackground = flipButtonBackground.update(
                    component: GlassBackgroundComponent(
                        size: CGSize(width: 40.0, height: 40.0),
                        cornerRadius: 40.0 * 0.5,
                        isDark: environment.theme.overallDarkAppearance,
                        tintColor: .init(kind: .panel)
                    ),
                    availableSize: CGSize(width: 40.0, height: 40.0),
                    transition: .immediate
                )
                
                let flipButton = flipButton.update(
                    component: CameraButton(
                        content: AnyComponentWithIdentity(
                            id: "flip",
                            component: AnyComponent(
                                Image(
                                    image: state.image(.flip, theme: environment.theme),
                                    tintColor: environment.theme.chat.inputPanel.panelControlColor,
                                    size: CGSize(width: 30.0, height: 30.0)
                                )
                            )
                        ),
                        minSize: CGSize(width: 40.0, height: 40.0),
                        isExclusive: false,
                        action: { [weak state] in
                            if let state {
                                state.togglePosition()
                            }
                        }
                    ),
                    availableSize: availableSize,
                    transition: context.transition
                )
                
                // iPhone Duo's unfolded screen is regular-width too, but it is a phone with a flash.
                var showFlash = !environment.metrics.isTablet
                if case .iPhoneDuo = environment.deviceMetrics {
                    showFlash = true
                }
                
                // On iPhone Duo's unfolded landscape, beside the chat list, the buttons keep to the chat's pane.
                let leadingControlsWidth = sideInset + flipButton.size.width + (showFlash ? 11.0 + 40.0 : 0.0)
                let leadingInset = videoMessageCameraLeadingControlInset(deviceMetrics: environment.deviceMetrics, isRegularWidth: environment.metrics.isTablet, chatPaneMinX: component.chatPaneMinX, minY: availableSize.height - 8.0 - flipButton.size.height, maxY: availableSize.height - 8.0, containerWidth: availableSize.width, containerHeight: component.layoutHeight, safeInsets: component.safeInsets, reservedCorners: environment.reservedCorners, previewFrame: component.previewFrame, controlsWidth: leadingControlsWidth)
                let flipFrame = videoMessageCameraLeadingControlFrames(containerHeight: availableSize.height, leadingInset: leadingInset, sideInset: sideInset, flipSize: flipButton.size, flashSize: flipButton.size).flip
                
                context.add(flipButtonBackground
                    .position(flipFrame.center)
                    .appear(.default(scale: true, alpha: true))
                    .disappear(.default(scale: true, alpha: true))
                )
                context.add(flipButton
                    .position(flipFrame.center)
                    .appear(.default(scale: true, alpha: true))
                    .disappear(.default(scale: true, alpha: true))
                )
                
                let flashContentComponent: AnyComponentWithIdentity<Empty>
                if "".isEmpty {
                    let flashIconName: String
                    switch component.cameraState.flashMode {
                    case .off:
                        flashIconName = "roundFlash_off"
                    case .on:
                        flashIconName = "roundFlash_on"
                    default:
                        flashIconName = "roundFlash_off"
                    }
                    
                    flashContentComponent = AnyComponentWithIdentity(
                        id: "animatedIcon",
                        component: AnyComponent(
                            LottieComponent(
                                content: LottieComponent.AppBundleContent(name: flashIconName),
                                color: environment.theme.chat.inputPanel.panelControlColor,
                                startingPosition: !component.cameraState.flashModeDidChange ? .end : .begin,
                                size: CGSize(width: 40.0, height: 40.0),
                                loop: false,
                                playOnce: flashAction
                            )
                        )
                    )
                } else {
                    flashContentComponent = AnyComponentWithIdentity(
                        id: "staticIcon",
                        component: AnyComponent(
                            Image(
                                image: state.image(.flash, theme: environment.theme),
                                tintColor: environment.theme.chat.inputPanel.panelControlColor,
                                size: CGSize(width: 30.0, height: 30.0)
                            )
                        )
                    )
                }
                
                if showFlash {
                    let flashButton = flashButton.update(
                        component: CameraButton(
                            content: flashContentComponent,
                            minSize: CGSize(width: 40.0, height: 40.0),
                            isExclusive: false,
                            action: { [weak state] in
                                if let state {
                                    state.toggleFlashMode()
                                    Queue.mainQueue().justDispatch {
                                        flashAction.invoke(Void())
                                    }
                                }
                            }
                        ),
                        availableSize: availableSize,
                        transition: context.transition
                    )
                    
                    let flashButtonBackground = flashButtonBackground.update(
                        component: GlassBackgroundComponent(
                            size: CGSize(width: 40.0, height: 40.0),
                            cornerRadius: 40.0 * 0.5,
                            isDark: environment.theme.overallDarkAppearance,
                            tintColor: .init(kind: .panel)
                        ),
                        availableSize: CGSize(width: 40.0, height: 40.0),
                        transition: .immediate
                    )
                    
                    let flashFrame = videoMessageCameraLeadingControlFrames(containerHeight: availableSize.height, leadingInset: leadingInset, sideInset: sideInset, flipSize: flipButton.size, flashSize: flashButton.size).flash
                    
                    context.add(flashButtonBackground
                        .position(flashFrame.center)
                        .appear(.default(scale: true, alpha: true))
                        .disappear(.default(scale: true, alpha: true))
                    )
                    
                    context.add(flashButton
                        .position(flashFrame.center)
                        .appear(.default(scale: true, alpha: true))
                        .disappear(.default(scale: true, alpha: true))
                    )
                }
            }
            
            // The view-once and record-more buttons (40pt circles) share one column, which keeps clear of a corner
            // block that reaches either of them.
            let trailingButtonSize: CGFloat = 40.0
            var trailingColumnRows: (minY: CGFloat, maxY: CGFloat)?
            if showViewOnce {
                trailingColumnRows = (availableSize.height - 8.0 - viewOnceOffset - trailingButtonSize, availableSize.height - 8.0 - viewOnceOffset)
            }
            if showRecordMore {
                let recordMoreRows: (minY: CGFloat, maxY: CGFloat) = (availableSize.height - 22.0 - trailingButtonSize, availableSize.height - 22.0)
                trailingColumnRows = trailingColumnRows.map { (min($0.minY, recordMoreRows.minY), max($0.maxY, recordMoreRows.maxY)) } ?? recordMoreRows
            }
            let trailingColumnInset = trailingColumnRows.map { videoMessageCameraTrailingControlInset(minY: $0.minY, maxY: $0.maxY, containerHeight: component.layoutHeight, safeInsets: component.safeInsets, reservedCorners: environment.reservedCorners) } ?? 0.0
            
            if showViewOnce {
                let viewOnceButton = viewOnceButton.update(
                    component: PlainButtonComponent(
                        content: AnyComponent(
                            ZStack([
                                AnyComponentWithIdentity(
                                    id: "background",
                                    component: AnyComponent(
                                        GlassBackgroundComponent(
                                            size: CGSize(width: 40.0, height: 40.0),
                                            cornerRadius: 40.0 * 0.5,
                                            isDark: environment.theme.overallDarkAppearance,
                                            tintColor: .init(kind: .panel)
                                        )
                                    )
                                ),
                                AnyComponentWithIdentity(
                                    id: "icon",
                                    component: AnyComponent(
                                        BundleIconComponent(
                                            name: component.cameraState.isViewOnceEnabled ? "Media Gallery/ViewOnceEnabled" : "Media Gallery/ViewOnce",
                                            tintColor: environment.theme.chat.inputPanel.panelControlColor
                                        )
                                    )
                                )
                            ])
                        ),
                        effectAlignment: .center,
                        action: { [weak state] in
                            if let state {
                                state.toggleViewOnce()
                            }
                        },
                        animateAlpha: false,
                        tag: viewOnceButtonTag
                    ),
                    availableSize: availableSize,
                    transition: context.transition
                )
                context.add(viewOnceButton
                    .position(CGPoint(x: availableSize.width - trailingColumnInset - viewOnceButton.size.width / 2.0 - sideInset, y: availableSize.height - viewOnceButton.size.height / 2.0 - 8.0 - viewOnceOffset))
                    .appear(.default(scale: true, alpha: true))
                    .disappear(.default(scale: true, alpha: true))
                )
            }
            
            if showRecordMore {
                let recordMoreButton = recordMoreButton.update(
                    component: PlainButtonComponent(
                        content: AnyComponent(
                            ZStack([
                                AnyComponentWithIdentity(
                                    id: "background",
                                    component: AnyComponent(GlassBackgroundComponent(
                                        size: CGSize(width: 40.0, height: 40.0),
                                        cornerRadius: 40.0 * 0.5,
                                        isDark: environment.theme.overallDarkAppearance,
                                        tintColor: .init(kind: .panel)
                                    ))
                                ),
                                AnyComponentWithIdentity(
                                    id: "icon",
                                    component: AnyComponent(
                                        BundleIconComponent(
                                            name: "Chat/Input/Text/IconVideo",
                                            tintColor: environment.theme.chat.inputPanel.panelControlColor
                                        )
                                    )
                                )
                            ])
                        ),
                        effectAlignment: .center,
                        action: { [weak state] in
                            state?.startVideoRecording(pressing: false)
                        }
                    ),
                    availableSize: availableSize,
                    transition: context.transition
                )
                context.add(recordMoreButton
                    .position(CGPoint(x: availableSize.width - trailingColumnInset - recordMoreButton.size.width / 2.0 - sideInset, y: availableSize.height - recordMoreButton.size.height / 2.0 - 22.0))
                    .appear(.default(scale: true, alpha: true))
                    .disappear(.default(scale: true, alpha: true))
                )
            }
            
            if component.isPreviewing && component.isMuted {
                let muteIcon = muteIcon.update(
                    component: ZStack([
                        AnyComponentWithIdentity(
                            id: "background",
                            component: AnyComponent(
                                RoundedRectangle(color: UIColor(rgb: 0x000000, alpha: 0.3), cornerRadius: 24.0)
                            )
                        ),
                        AnyComponentWithIdentity(
                            id: "icon",
                            component: AnyComponent(
                                BundleIconComponent(
                                    name: "Chat/Message/InstantVideoMute",
                                    tintColor: .white
                                )
                            )
                        )
                    ]),
                    availableSize: CGSize(width: 24.0, height: 24.0),
                    transition: context.transition
                )
                context.add(muteIcon
                    .position(CGPoint(x: component.previewFrame.midX, y: component.previewFrame.maxY - 24.0))
                    .appear(.default(scale: true, alpha: true))
                    .disappear(.default(scale: true, alpha: true))
                )
            }
            
            return context.availableSize
        }
    }
}

public class VideoMessageCameraScreen: ViewController {
    public enum CaptureResult {
        public struct Video {
            public let videoPath: String
            public let dimensions: PixelDimensions
            public let duration: Double
            public let thumbnail: UIImage
        }
        
        case video(Video)
    }
    
    fileprivate final class Node: ViewControllerTracingNode, ASGestureRecognizerDelegate {
        private weak var controller: VideoMessageCameraScreen?
        private let context: AccountContext
        private let cameraImpl: CameraImpl
        let recordingProfile: RoundVideoRecordingProfile
        let encodingProfile: VideoMessageEncodingProfile
        let countdownEnabled: Bool
        private let focusOnTap: Bool
        private let alwaysResetZoom: Bool
        fileprivate var camera: CameraProtocol?
        private var pinchStartTimestamp: Double?
        private let updateState: ActionSlot<CameraState>
        
        fileprivate var liveUploadInterface: LegacyLiveUploadInterface?
        private var currentLiveUploadPath: String?
        fileprivate var currentLiveUploadData: LegacyLiveUploadInterfaceResult?
                
        fileprivate let backgroundView: UIVisualEffectView
        fileprivate let containerView: UIView
        fileprivate let componentHost: ComponentView<ViewControllerComponentContainer.Environment>
        fileprivate let previewContainerView: UIView
        fileprivate let previewContainerContentView: UIView
        private var previewSnapshotView: UIView?
        private var previewBlurView: BlurView
        
        fileprivate var mainPreviewView: CameraSimplePreviewView
        fileprivate var additionalPreviewView: CameraSimplePreviewView
        private var progressView: RecordingProgressView
        private let countdownLabel = UILabel()
        private let loadingView: LoadingEffectView
        private let zoomControlsView = RoundVideoZoomControl()
        private var zoomPanGestureRecognizer: UIPanGestureRecognizer?
        private var zoomPresets: [CGFloat] = []
        private var zoomControlsExpanded = false
        private var zoomCollapseToken = 0
        private var zoomGesturePosition: CGFloat = 0.0
        private var zoomGestureLens: CGFloat?
        private var zoomBeforePinch: CGFloat = 1.0
        private var isPinchZooming = false
        private var isPanZooming = false
        private let zoomHapticFeedback = HapticFeedback()
        private var displayedZoom: CGFloat = 1.0
        // What the controls show: it trails `displayedZoom` only while the dial glides along with a ramp of the camera.
        private var shownZoom: CGFloat = 1.0
        private var zoomRampAnimator: DisplayLinkAnimator?
        private var minZoom: CGFloat = 1.0
        private var maxZoom: CGFloat = 1.0
        private var zoomPosition: Camera.Position?
        private let zoomRangeDisposable = MetaDisposable()
        
        private var resultPreviewView: ResultPreviewView?
        
        private var cameraStateDisposable: Disposable?
                
        private let idleTimerExtensionDisposable = MetaDisposable()
        
        fileprivate var cameraIsActive = true {
            didSet {
                if self.cameraIsActive {
                    self.idleTimerExtensionDisposable.set(self.context.sharedContext.applicationBindings.pushIdleTimerExtension())
                } else {
                    self.idleTimerExtensionDisposable.set(nil)
                }
            }
        }
        
        private var presentationData: PresentationData
        private var validLayout: ContainerViewLayout?
        
        fileprivate var didAppear: () -> Void = {}
        
        fileprivate let startRecording = ActionSlot<Void>()
        fileprivate let stopRecording = ActionSlot<Void>()
        fileprivate let cancelRecording = ActionSlot<Void>()
        private let completion = ActionSlot<VideoMessageCameraScreen.CaptureResult>()
                
        var cameraState: CameraState {
            didSet {
                if self.cameraState.isViewOnceEnabled != oldValue.isViewOnceEnabled {
                    if self.cameraState.isViewOnceEnabled {
                        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                        self.displayViewOnceTooltip(text: presentationData.strings.Chat_PlayVideoMessageOnceTooltip, hasIcon: true)
                        
                        let _ = ApplicationSpecificNotice.incrementVideoMessagesPlayOnceSuggestion(accountManager: self.context.sharedContext.accountManager, count: 3).startStandalone()
                    } else {
                        self.dismissAllTooltips()
                    }
                }
            }
        }
        var previewState: PreviewState? {
            didSet {
                self.previewStatePromise.set(.single(self.previewState))
                self.resultPreviewView?.isMuted = self.previewState?.isMuted ?? true
            }
        }
        var previewStatePromise = Promise<PreviewState?>()
        
        var transitioningToPreview = false
        
        init(controller: VideoMessageCameraScreen) {
            self.controller = controller
            self.context = controller.context
            
            let experimentalSettings = self.context.sharedContext.immediateExperimentalUISettings
            let captureSettings = self.context.sharedContext.immediateForkExtrasSettings
            let useModernVideoMessagePipeline = experimentalSettings.resolvedUseModernVideoMessagePipeline
            let mode: NeoCameraImpl.RoundVideoMode?
            switch useModernVideoMessagePipeline ? experimentalSettings.videoMessageCameraMode : .legacy {
            case .legacy:
                mode = captureSettings.roundVideoRecordAt60FPS || captureSettings.roundVideoMaximumQuality ? .hdLanczos : nil
            case .vga:
                mode = .vga
            case .hdBilinear:
                mode = .hdBilinear
            case .hdLanczos:
                mode = .hdLanczos
            }
            self.recordingProfile = RoundVideoRecordingProfile(recordAt60FPS: mode != nil && captureSettings.roundVideoRecordAt60FPS, maximumQuality: mode != nil && captureSettings.roundVideoMaximumQuality, limitToVga: mode == .vga)
            let encodingConfiguration = controller.context.currentAppConfiguration.with { $0.data?["round_video_encoding"] as? [String: Any] }
            let serverLimit = (encodingConfiguration?["max_size"] as? NSNumber)?.int64Value
            self.encodingProfile = VideoMessageEncodingProfile(maximumDimension: self.recordingProfile.outputSide, videoBitrate: self.recordingProfile.videoBitrate, audioBitrate: self.recordingProfile.audioBitrate, frameRate: self.recordingProfile.frameRate, maximumFileSize: serverLimit.flatMap { $0 > 0 ? $0 : nil } ?? VideoMessageEncodingProfile.defaultMaximumFileSize)
            self.countdownEnabled = captureSettings.roundVideoCountdown
            self.focusOnTap = captureSettings.roundVideoFocusOnTap
            self.alwaysResetZoom = captureSettings.roundVideoAlwaysResetZoom
            if let mode {
                self.cameraImpl = NeoCameraImpl(roundVideoMode: mode == .hdBilinear && captureSettings.roundVideoMaximumQuality ? .hdLanczos : mode, log: { message in
                    Logger.shared.log("CameraNeo", message)
                })
            } else {
                self.cameraImpl = LegacyCameraImpl.shared
            }
            self.updateState = ActionSlot<CameraState>()
            
            self.presentationData = controller.updatedPresentationData?.initial ?? self.context.sharedContext.currentPresentationData.with { $0 }
            
            self.backgroundView = UIVisualEffectView(effect: UIBlurEffect(style: self.presentationData.theme.overallDarkAppearance ? .dark : .light))
            
            self.containerView = UIView()
            
            self.componentHost = ComponentView<ViewControllerComponentContainer.Environment>()
            
            self.previewContainerView = UIView()
            
            self.previewContainerContentView = UIView()
            self.previewContainerContentView.clipsToBounds = true
            self.previewContainerView.addSubview(self.previewContainerContentView)
                        
            let isDualCameraEnabled = self.recordingProfile.frameRate <= 30.0 && cameraImpl.isDualCameraSupported(forRoundVideo: true)
            
            self.mainPreviewView = cameraImpl.makeCameraSimplePreviewView(frame: .zero, main: true, roundVideo: true)
            self.additionalPreviewView = cameraImpl.makeCameraSimplePreviewView(frame: .zero, main: false, roundVideo: true)
            
            self.progressView = RecordingProgressView(frame: .zero)
            
            self.loadingView = LoadingEffectView(effectAlpha: 0.1, borderAlpha: 0.25, duration: 1.0)
            
            self.previewBlurView = BlurView()
            self.previewBlurView.isUserInteractionEnabled = false
            
            let opensWithRear = BananaRoundVideoCamera.opensWithRear
            if isDualCameraEnabled {
                self.mainPreviewView.resetPlaceholder(front: false)
                self.additionalPreviewView.resetPlaceholder(front: true)
            } else {
                self.mainPreviewView.resetPlaceholder(front: !opensWithRear)
            }
            
            self.cameraState = CameraState(
                position: opensWithRear ? .back : .front,
                flashMode: .off,
                flashModeDidChange: false,
                flashTint: .white,
                flashTintSize: 1.0,
                recording: .none,
                duration: 0.0,
                isDualCameraEnabled: isDualCameraEnabled,
                isViewOnceEnabled: false
            )
            
            self.previewState = nil
            
            super.init()
            
            self.backgroundColor = .clear
            
            self.view.addSubview(self.containerView)
            
            self.containerView.addSubview(self.previewContainerView)

            // The buttons come with the camera's lenses, in `resetZoomForVisibleCamera`.
            self.containerView.addSubview(self.zoomControlsView)
            self.zoomControlsView.presetPressed = { [weak self] value in
                self?.zoomPresetPressed(value)
            }
            let zoomPanGestureRecognizer = UIPanGestureRecognizer(target: self, action: #selector(self.handleZoomPan(_:)))
            self.zoomControlsView.addGestureRecognizer(zoomPanGestureRecognizer)
            self.zoomPanGestureRecognizer = zoomPanGestureRecognizer
            self.updateZoomControls()

            self.previewContainerContentView.addSubview(self.mainPreviewView)
            if isDualCameraEnabled {
                self.previewContainerContentView.addSubview(self.additionalPreviewView)
            }
            self.previewContainerContentView.addSubview(self.progressView)
            self.previewContainerContentView.addSubview(self.previewBlurView)
            self.previewContainerContentView.addSubview(self.loadingView)
            self.countdownLabel.font = Font.with(size: floor(self.presentationData.listsFontSize.baseDisplaySize * 76.0 / 17.0), design: .round, weight: .bold, traits: .monospacedNumbers)
            self.countdownLabel.textColor = .white
            self.countdownLabel.textAlignment = .center
            self.countdownLabel.layer.shadowColor = UIColor.black.cgColor
            self.countdownLabel.layer.shadowOpacity = 0.45
            self.countdownLabel.layer.shadowRadius = 6.0
            self.countdownLabel.layer.shadowOffset = CGSize(width: 0.0, height: 2.0)
            self.countdownLabel.isUserInteractionEnabled = false
            self.countdownLabel.isHidden = true
            self.countdownLabel.accessibilityTraits = [.staticText, .updatesFrequently]
            self.previewContainerContentView.addSubview(self.countdownLabel)
            
            self.completion.connect { [weak self] result in
                if let self {
                    self.addCaptureResult(result)
                }
            }
            if isDualCameraEnabled {
                self.mainPreviewView.removePlaceholder(delay: 0.0)
            }
            self.withReadyCamera(isFirstTime: true, { [weak self] in
                guard let self else {
                    return
                }
                if !isDualCameraEnabled {
                    self.mainPreviewView.removePlaceholder(delay: 0.0)
                }
                self.loadingView.alpha = 0.0
                self.additionalPreviewView.removePlaceholder(delay: 0.0)
            })
                        
            self.idleTimerExtensionDisposable.set(self.context.sharedContext.applicationBindings.pushIdleTimerExtension())
        }
        
        deinit {
            self.cameraStateDisposable?.dispose()
            self.idleTimerExtensionDisposable.dispose()
            self.zoomRangeDisposable.dispose()
            self.backgroundView.removeFromSuperview()
        }
        
        func withReadyCamera(isFirstTime: Bool = false, _ f: @escaping () -> Void) {
            let previewReady: Signal<Bool, NoError>
            if #available(iOS 13.0, *) {
                previewReady = self.cameraState.isDualCameraEnabled ? self.additionalPreviewView.isPreviewing : self.mainPreviewView.isPreviewing |> delay(0.3, queue: Queue.mainQueue())
            } else {
                previewReady = .single(true) |> delay(0.35, queue: Queue.mainQueue())
            }
            
            let _ = (previewReady
            |> filter { $0 }
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { _ in
                f()
            })
        }
        
        func updateRecordingCountdown(_ value: Int?) {
            self.countdownLabel.text = value.map(String.init)
            self.countdownLabel.isHidden = value == nil
            self.countdownLabel.isAccessibilityElement = value != nil
        }

        func setupLiveUpload(filePath: String) {
            guard let controller = self.controller, controller.allowLiveUpload, self.liveUploadInterface == nil else {
                return
            }
            let maximumRecordingBytes = Int64(self.recordingProfile.videoBitrate + self.recordingProfile.audioBitrate) * 60 / 8
            guard self.recordingProfile == RoundVideoRecordingProfile(), maximumRecordingBytes <= self.encodingProfile.maximumFileSize else { return }
            let liveUploadInterface = LegacyLiveUploadInterface(context: self.context)
            Queue.mainQueue().after(1.5, {
                liveUploadInterface.setup(withFileURL: URL(fileURLWithPath: filePath))
            })
            self.liveUploadInterface = liveUploadInterface
        }
        
        override func didLoad() {
            super.didLoad()
            
            self.view.disablesInteractiveModalDismiss = true
            self.view.disablesInteractiveKeyboardGestureRecognizer = true
            
            let pinchGestureRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(self.handlePinch(_:)))
            self.view.addGestureRecognizer(pinchGestureRecognizer)
            if self.focusOnTap {
                let focusTap = UITapGestureRecognizer(target: self, action: #selector(self.handleFocusTap(_:)))
                focusTap.cancelsTouchesInView = false
                self.previewContainerView.addGestureRecognizer(focusTap)
            }
        }

        @objc private func handleFocusTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let camera = self.camera, self.previewState == nil, !self.animatingOut else { return }
            let point = gesture.location(in: self.previewContainerView)
            let bounds = self.previewContainerView.bounds
            guard hypot(point.x - bounds.midX, point.y - bounds.midY) <= min(bounds.width, bounds.height) * 0.5 else { return }
            let preview = self.cameraState.isDualCameraEnabled && self.cameraState.position == .front ? self.additionalPreviewView : self.mainPreviewView
            camera.focus(at: preview.cameraPoint(for: gesture.location(in: preview)), autoFocus: true)

            let indicator = UIView(frame: CGRect(x: point.x - 32.0, y: point.y - 32.0, width: 64.0, height: 64.0))
            indicator.isUserInteractionEnabled = false
            indicator.layer.cornerRadius = 32.0
            indicator.layer.borderWidth = 1.5
            indicator.layer.borderColor = UIColor.white.cgColor
            self.previewContainerView.addSubview(indicator)
            indicator.layer.animateScale(from: 1.3, to: 1.0, duration: 0.2)
            indicator.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, delay: 0.7, removeOnCompletion: false, completion: { [weak indicator] _ in
                indicator?.removeFromSuperview()
            })
        }
                
        fileprivate func setupCamera() {
            guard self.camera == nil else {
                return
            }
            
            let camera = self.cameraImpl.makeCamera(
                configuration: Camera.Configuration(
                    preset: .hd1920x1080,
                    position: self.cameraState.position,
                    isDualEnabled: self.cameraState.isDualCameraEnabled,
                    audio: true,
                    photo: false,
                    metadata: false,
                    isRoundVideo: true,
                    roundVideoProfile: self.recordingProfile
                ),
                previewView: self.mainPreviewView,
                secondaryPreviewView: self.additionalPreviewView
            )
            // Assigned before subscribing: the position callback resets the zoom through `self.camera`.
            self.camera = camera
            
            self.cameraStateDisposable = combineLatest(
                queue: Queue.mainQueue(),
                camera.flashMode,
                camera.position
            ).startStrict(next: { [weak self] flashMode, position in
                guard let self else {
                    return
                }
                let previousPosition = self.cameraState.position
                self.cameraState = self.cameraState.updatedPosition(position).updatedFlashMode(flashMode)
                BananaRoundVideoCamera.noteCameraInUse(isRear: position == .back)
                if self.zoomPosition != position {
                    self.zoomPosition = position
                    self.resetZoomForVisibleCamera()
                }
                
                // A single-camera session restarts on a flip, so a still picture covers the circle meanwhile. Only a flip
                // needs one: this also fires for the first state and for every flash tap.
                if !self.cameraState.isDualCameraEnabled && position != previousPosition {
                    self.animatePositionChange()
                }
                
                self.requestUpdateLayout(transition: .easeInOut(duration: 0.2))
            })
            
            camera.focus(at: CGPoint(x: 0.5, y: 0.5), autoFocus: true)
            camera.startCapture()
            
            Queue.mainQueue().justDispatch {
                self.startRecording.invoke(Void())
            }
        }
        
        // Pinch, buttons and dial all go through `setDisplayedZoom`, so the camera is always at the value shown.
        // Only a pinch that starts on the live camera zooms, and its end is handled even if the recording was paused
        // under the fingers; otherwise the next segment would start with the dial open and the zoom still held.
        @objc private func handlePinch(_ gestureRecognizer: UIPinchGestureRecognizer) {
            guard self.camera != nil else {
                return
            }
            switch gestureRecognizer.state {
            case .began:
                self.isPinchZooming = self.previewState == nil
                if self.isPinchZooming {
                    self.zoomBeforePinch = self.displayedZoom
                    self.beginZoomGesture()
                }
            case .changed:
                // The camera is stopped during the preview; the scale is consumed anyway, so resuming mid-pinch doesn't jump.
                if self.isPinchZooming && self.previewState == nil {
                    self.moveZoomGesture(by: log2(max(gestureRecognizer.scale, 0.01)))
                }
                gestureRecognizer.scale = 1.0
            case .ended, .cancelled:
                guard self.isPinchZooming else {
                    return
                }
                self.isPinchZooming = false
                // Fork (Donutgram staticRoundVideoZoom): the zoom can stay where the pinch left it.
                if self.alwaysResetZoom {
                    self.setDisplayedZoom(1.0, rampRate: self.previewState == nil ? 8.0 : nil, followsRamp: true)
                } else if !BananaMediaTweaks.staticRoundVideoZoom {
                    // Back to where the pinch started, such as a lens picked with a button, not always to 1×, and the
                    // dial glides back along with the picture. A paused camera has nothing to animate, so it gets the
                    // value at once.
                    self.setDisplayedZoom(self.zoomBeforePinch, rampRate: self.previewState == nil ? 8.0 : nil, followsRamp: true)
                }
                self.endZoomGesture()
            default:
                break
            }
        }

        // A tap on another lens zooms over to it. The lone «1×» of a single-lens camera has nowhere to go, so its tap shows
        // the dial for a moment instead; with several lenses a missed tap on the active one must not hide the others.
        private func zoomPresetPressed(_ value: CGFloat) {
            guard self.previewState == nil else {
                return
            }
            if abs(self.displayedZoom - value) > 0.01 {
                // A ramp, so the recorded video glides over to the lens instead of jumping.
                self.setDisplayedZoom(value, rampRate: 6.0, transition: .spring(duration: 0.3))
            } else if self.maxZoom > self.minZoom && self.zoomButtonValues().count == 1 {
                self.setZoomControlsExpanded(true)
                self.scheduleZoomControlsCollapse(delay: 1.5)
            }
        }

        @objc private func handleZoomPan(_ gesture: UIPanGestureRecognizer) {
            // Only the start and the moves are gated: a swipe that outlives a pause must still close the dial.
            let canZoom = self.previewState == nil && self.maxZoom > self.minZoom
            switch gesture.state {
            case .began:
                self.isPanZooming = canZoom
                if self.isPanZooming {
                    gesture.setTranslation(CGPoint(), in: self.zoomControlsView)
                    self.beginZoomGesture()
                }
            case .changed:
                // Consumed even while paused, so a swipe that outlives the pause doesn't jump on «record more».
                let translation = gesture.translation(in: self.zoomControlsView)
                gesture.setTranslation(CGPoint(), in: self.zoomControlsView)
                guard self.isPanZooming && canZoom else {
                    return
                }
                // A dial: moving the finger to the left brings the higher values under the center mark.
                self.moveZoomGesture(by: -translation.x / roundVideoZoomPointsPerOctave)
            case .ended, .cancelled, .failed:
                if self.isPanZooming {
                    self.isPanZooming = false
                    self.endZoomGesture()
                }
            default:
                break
            }
        }

        // A swipe and a pinch both move through `RoundVideoZoomDetents` positions, so they rest on every lens for a moment
        // and tick there.
        private func beginZoomGesture() {
            // A gesture that catches the dial gliding back takes the zoom from where it is now, so neither the dial nor
            // the picture jumps to the end of the glide.
            if self.zoomRampAnimator != nil {
                self.setDisplayedZoom(self.shownZoom)
            }
            self.zoomCollapseToken += 1
            self.zoomHapticFeedback.prepareTap()
            let detents = self.zoomDetents()
            self.zoomGesturePosition = detents.position(for: self.displayedZoom)
            self.zoomGestureLens = detents.value(at: self.zoomGesturePosition).lens
            self.setZoomControlsExpanded(true)
        }

        private func moveZoomGesture(by delta: CGFloat) {
            let detents = self.zoomDetents()
            let lowerPosition = detents.position(for: self.minZoom)
            let upperPosition = detents.position(for: self.maxZoom)
            // Clamped, so a finger that went past an end turns the zoom back as soon as it turns around.
            self.zoomGesturePosition = min(max(self.zoomGesturePosition + delta, lowerPosition), upperPosition)
            let resting = detents.value(at: self.zoomGesturePosition)
            var value = resting.value
            if self.zoomGesturePosition >= upperPosition {
                value = self.maxZoom
            } else if self.zoomGesturePosition <= lowerPosition {
                value = self.minZoom
            }
            if let lens = resting.lens, lens != self.zoomGestureLens {
                self.zoomHapticFeedback.tap()
                // Kept warm for the next lens of a long swipe.
                self.zoomHapticFeedback.prepareTap()
            }
            self.zoomGestureLens = resting.lens
            self.setDisplayedZoom(value)
        }

        // The dial stays for a moment after the fingers lift, so the value it stopped at can be read and adjusted.
        private func endZoomGesture() {
            self.zoomGestureLens = nil
            self.scheduleZoomControlsCollapse(delay: 1.2)
        }

        private func zoomDetents() -> RoundVideoZoomDetents {
            return RoundVideoZoomDetents(lensValues: self.zoomLensValues())
        }

        // The lenses within the camera's range: the dial labels and rests on all of them.
        private func zoomLensValues() -> [CGFloat] {
            return self.zoomPresets.filter { $0 >= self.minZoom && $0 <= self.maxZoom }
        }

        // With the zoom slider turned off only the lenses up to 1× get a button, as before the dial existed.
        private func zoomButtonValues() -> [CGFloat] {
            return self.zoomLensValues()
        }

        private func scheduleZoomControlsCollapse(delay: Double) {
            self.zoomCollapseToken += 1
            let token = self.zoomCollapseToken
            Queue.mainQueue().after(delay, { [weak self] in
                guard let self, self.zoomCollapseToken == token else {
                    return
                }
                self.setZoomControlsExpanded(false)
            })
        }

        private func setZoomControlsExpanded(_ expanded: Bool) {
            guard self.zoomControlsExpanded != expanded else {
                return
            }
            self.zoomControlsExpanded = expanded
            self.updateZoomControls(transition: .spring(duration: 0.4))
        }

        // With `followsRamp` the controls glide along with the camera's ramp instead of showing its end at once.
        // AVFoundation ramps by a constant number of doublings per second, which is an even pace on the dial's log scale.
        private func setDisplayedZoom(_ value: CGFloat, rampRate: CGFloat? = nil, followsRamp: Bool = false, transition: ComponentTransition = .immediate) {
            self.displayedZoom = min(max(value, self.minZoom), self.maxZoom)
            self.camera?.setZoomFactor(self.displayedZoom, rampRate: rampRate)

            self.zoomRampAnimator?.invalidate()
            self.zoomRampAnimator = nil
            let fromLogValue = log2(self.shownZoom)
            let toLogValue = log2(self.displayedZoom)
            if let rampRate, followsRamp, rampRate > 0.0, abs(toLogValue - fromLogValue) > 0.001 {
                let target = self.displayedZoom
                self.zoomRampAnimator = DisplayLinkAnimator(duration: Double(abs(toLogValue - fromLogValue) / rampRate), from: fromLogValue, to: toLogValue, update: { [weak self] logValue in
                    guard let self else {
                        return
                    }
                    self.shownZoom = pow(2.0, logValue)
                    self.updateZoomControls()
                }, completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.zoomRampAnimator?.invalidate()
                    self.zoomRampAnimator = nil
                    self.shownZoom = target
                    self.updateZoomControls()
                })
            } else {
                self.shownZoom = self.displayedZoom
                self.updateZoomControls(transition: transition)
            }
        }

        // Each camera has its own zoom, limit and lenses, so a flip starts over at 1×. The limit and the buttons come
        // from the camera, not from `camera.metrics.zoomLevels`: that table belongs to the attachment camera, ends at 2×
        // on every iPhone except the Pro models from the 14 Pro on, gives the 16 Pro 3× instead of its 5× lens and
        // knows neither the 11–13 nor the plain 16.
        private func resetZoomForVisibleCamera() {
            guard let camera = self.camera else {
                return
            }
            self.zoomControlsExpanded = false
            self.zoomCollapseToken += 1
            // A swipe or a pinch still under the fingers belonged to the other camera: the rest of it is ignored, and a
            // pinch end doesn't carry that camera's zoom over.
            self.isPinchZooming = false
            self.isPanZooming = false
            self.zoomGestureLens = nil
            self.zoomBeforePinch = 1.0
            self.minZoom = 1.0
            self.maxZoom = 1.0
            self.setDisplayedZoom(1.0)
            self.zoomRangeDisposable.set((combineLatest(camera.zoomFactorRange, camera.nativeZoomFactors)
            |> deliverOnMainQueue).startStrict(next: { [weak self] zoomRange, nativeZoomFactors in
                guard let self else {
                    return
                }
                self.minZoom = max(0.5, zoomRange.lowerBound)
                self.maxZoom = max(self.minZoom, min(zoomRange.upperBound, maxRoundVideoZoom))
                // One button per lens or 48 MP crop of the camera on screen, so a digital step never looks like a lens;
                // the dial labels the same values and rests on them. A single-lens camera, like the front one, gets «1×».
                self.zoomPresets = nativeZoomFactors
                // Re-clamps a value set while the previous camera's limit still applied.
                self.setDisplayedZoom(self.displayedZoom)
            }))
        }

        private func updateZoomControls(transition: ComponentTransition = .immediate) {
            // While the screen animates out the strip only fades: a zoom range arriving late must not show it again.
            guard !self.animatingOut else {
                return
            }
            // With the zoom slider turned off only the 0.5× lens switch is offered, as before the dial existed,
            // so a camera without an ultra-wide lens shows no zoom strip at all.
            let enabled = self.previewState == nil && self.maxZoom > self.minZoom
            if !enabled {
                // A hidden strip comes back collapsed, such as on «record more» right after a gesture.
                self.zoomControlsExpanded = false
            }
            let decimalSeparator = self.presentationData.dateTimeFormat.decimalSeparator
            self.zoomControlsView.update(
                buttonValues: self.zoomButtonValues(),
                lensValues: self.zoomLensValues(),
                minimumValue: self.minZoom,
                maximumValue: self.maxZoom,
                value: self.shownZoom,
                isExpanded: self.zoomControlsExpanded,
                theme: self.presentationData.theme,
                decimalSeparator: decimalSeparator,
                fontSize: self.presentationData.listsFontSize.baseDisplaySize,
                transition: transition
            )
            // The zoom range comes in after the screen is already up, so the strip fades in instead of popping up.
            if enabled && self.zoomControlsView.isHidden {
                self.zoomControlsView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            }
            self.zoomControlsView.isHidden = !enabled
            self.zoomControlsView.accessibilityValue = roundVideoZoomTitle(self.displayedZoom, decimalSeparator: decimalSeparator)
            // The swipe only drives the dial, so with the slider turned off it must not begin at all: once begun, it
            // cancels the touch of the zoom button under the finger, and a tap that slides a little would be lost.
            self.zoomPanGestureRecognizer?.isEnabled = true
        }
                
        private var animatingIn = false
        private var animatingOut = false
        func animateIn() {
            self.animatingIn = true
            
            self.backgroundView.alpha = 0.0
            UIView.animate(withDuration: 0.4, animations: {
                self.backgroundView.alpha = 1.0
            })
            
            let targetPosition = self.previewContainerView.center
            self.previewContainerView.center = CGPoint(x: targetPosition.x, y: self.frame.height + self.previewContainerView.frame.height / 2.0)
            
            UIView.animate(withDuration: 0.5, delay: 0.0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0.2, animations: {
                self.previewContainerView.center = targetPosition
            }, completion: { [weak self] _ in
                self?.animatingIn = false
            })
            
            if let view = self.componentHost.view {
                view.layer.animateAlpha(from: 0.1, to: 1.0, duration: 0.25)
            }
        }

        func animateOut(completion: @escaping () -> Void) {
            self.animatingOut = true
            self.camera?.stopCapture(invalidate: true)
                                    
            UIView.animate(withDuration: 0.25, animations: {
                self.backgroundView.alpha = 0.0
            }, completion: { [weak self] _ in
                self?.backgroundView.removeFromSuperview()
                completion()
            })
            
            self.componentHost.view?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
            // The zoom strip sits in `containerView`, outside the component, so it fades on its own, in step with the
            // component. It may still be fading in, so it starts from what is on screen.
            let zoomControlsAlpha = CGFloat(self.zoomControlsView.layer.presentation()?.opacity ?? 1.0)
            self.zoomControlsView.layer.animateAlpha(from: zoomControlsAlpha, to: 0.0, duration: 0.15, removeOnCompletion: false)
            self.previewContainerView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false)
        }
        
        private func animatePositionChange() {
            if let snapshotView = self.mainPreviewView.snapshotView(afterScreenUpdates: false) {
                self.setPreviewSnapshotView(snapshotView, below: self.progressView)

                Queue.mainQueue().after(1.0) { [weak self] in
                    self?.removePreviewSnapshotView(snapshotView, duration: 0.2)
                }

                self.requestUpdateLayout(transition: .immediate)
            }
        }

        // One still picture at a time covers the camera while it restarts. A new one replaces the old: a picture nobody
        // removes stays over the live camera until the end of the recording.
        private func setPreviewSnapshotView(_ snapshotView: UIView, below siblingView: UIView) {
            self.previewSnapshotView?.removeFromSuperview()
            self.previewContainerContentView.insertSubview(snapshotView, belowSubview: siblingView)
            self.previewSnapshotView = snapshotView
        }

        // Fades this picture out, unless a newer one has already replaced it.
        private func removePreviewSnapshotView(_ snapshotView: UIView, duration: Double) {
            guard self.previewSnapshotView === snapshotView else {
                return
            }
            self.previewSnapshotView = nil
            UIView.animate(withDuration: duration, animations: {
                snapshotView.alpha = 0.0
            }, completion: { _ in
                snapshotView.removeFromSuperview()
            })
        }
        
        /// Fork: a picked video (`existingVideo`) never starts the camera, so the camera's placeholder picture, the
        /// shimmer that waits for its first frame and the blur over a paused camera would show through the circle
        /// while the video fades in. None of them is used.
        func prepareForExistingVideo() {
            self.mainPreviewView.isHidden = true
            self.additionalPreviewView.isHidden = true
            self.loadingView.alpha = 0.0
            self.previewBlurView.isHidden = true
            self.previewContainerContentView.backgroundColor = .black
        }

        func pauseCameraCapture() {
            self.mainPreviewView.isEnabled = false
            self.additionalPreviewView.isEnabled = false
            self.camera?.stopCapture()
            
            self.cameraIsActive = false
            self.requestUpdateLayout(transition: .immediate)
        }
        
        func resumeCameraCapture() {
            if !self.mainPreviewView.isEnabled {
                let snapshotView = self.resultPreviewView?.snapshotView(afterScreenUpdates: false)
                if let snapshotView {
                    self.setPreviewSnapshotView(snapshotView, below: self.previewBlurView)
                }
                self.mainPreviewView.isEnabled = true
                self.additionalPreviewView.isEnabled = true
                self.camera?.startCapture()
                
                UIView.animate(withDuration: 0.25, animations: {
                    self.loadingView.alpha = 1.0
                    self.previewBlurView.effect = UIBlurEffect(style: .dark)
                })
                
                let action = { [weak self] in
                    guard let self else {
                        return
                    }
                    UIView.animate(withDuration: 0.4, animations: {
                        self.previewBlurView.effect = nil
                    })
                    if let snapshotView {
                        self.removePreviewSnapshotView(snapshotView, duration: 0.4)
                    }
                }
                // On the main queue, like every other change of the picture over the camera.
                let _ = (self.mainPreviewView.isPreviewing
                |> filter { $0 }
                |> take(1)
                |> deliverOnMainQueue).startStandalone(next: { _ in
                    action()
                })

                self.cameraIsActive = true
                self.requestUpdateLayout(transition: .immediate)
            }
        }
        
        fileprivate var results: [VideoMessageCameraScreen.CaptureResult] = []
        fileprivate var resultsPipe = ValuePipe<VideoMessageCameraScreen.CaptureResult>()
        
        func addCaptureResult(_ result: VideoMessageCameraScreen.CaptureResult) {
            guard let controller = self.controller else {
                return
            }
            
            if self.results.isEmpty {
                if let liveUploadData = self.liveUploadInterface?.fileUpdated(true) as? LegacyLiveUploadInterfaceResult {
                    self.currentLiveUploadData = liveUploadData
                }
            } else {
                self.currentLiveUploadData = nil
            }
            
            let _ = ApplicationSpecificNotice.incrementVideoMessagesPauseSuggestion(accountManager: self.context.sharedContext.accountManager, count: 3).startStandalone()
            
            self.pauseCameraCapture()
            
            self.results.append(result)
            self.resultsPipe.putNext(result)
            
            self.transitioningToPreview = false
            
            if !controller.isSendingImmediately {
                let composition = composition(with: self.results)
                controller.updatePreviewState({ _ in
                    return PreviewState(composition: composition, trimRange: nil, isMuted: true)
                }, transition: .spring(duration: 0.4))
            }
        }
        
        /// A segment that recorded nothing ends without a result (#256): the screen goes back to the segments recorded
        /// before it, and a send or the chat's pause takes those. With none it closes, as a recording too short to send does.
        func restoreRecordedSegments() {
            guard let controller = self.controller else {
                return
            }
            controller.waitingForNextResult = false
            self.transitioningToPreview = false
            if self.results.isEmpty {
                controller.completion(nil, nil, nil, nil)
                return
            }
            
            self.pauseCameraCapture()
            if !controller.isSendingImmediately {
                let composition = composition(with: self.results)
                controller.updatePreviewState({ _ in
                    return PreviewState(composition: composition, trimRange: nil, isMuted: true)
                }, transition: .spring(duration: 0.4))
            }
        }
        
        private func debugSaveResult(path: String) {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else {
                return
            }
            let id = Int64.random(in: Int64.min ... Int64.max)
            let fileResource = LocalFileReferenceMediaResource(localFilePath: path, randomId: id)
            
            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: Int64(data.count), attributes: [.FileName(fileName: "video.mp4")], alternativeRepresentations: [])
            let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])

            let _ = enqueueMessages(account: self.context.engine.account, peerId: self.context.engine.account.peerId, messages: [message]).startStandalone()
        }
        
        /// Whether `view` is a control the component host put on screen (the record-more, view-once,
        /// flip and flash buttons are all `UIButton`s; the mute badge and the front-flash image are not).
        private func isComponentControl(_ view: UIView?) -> Bool {
            guard let view, let componentView = self.componentHost.view, view.isDescendant(of: componentView) else {
                return false
            }
            if view is UIControl {
                return true
            }
            if let gestureRecognizers = view.gestureRecognizers, !gestureRecognizers.isEmpty {
                return true
            }
            return false
        }
        
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let result = super.hitTest(point, with: event)
            
            // The component host and the preview can both return non-control views over
            // the zoom row. Route the visible dial before the preview's bounding square.
            if !self.isComponentControl(result), let zoomResult = self.zoomControlsView.hitTest(self.view.convert(point, to: self.zoomControlsView), with: event) {
                return zoomResult
            }

            // The preview is claimed by its *bounding square*, while only the inscribed circle is
            // visible - `previewContainerContentView` clips to a corner radius. The component host is a
            // full-screen sibling above `previewContainerView`, and when the keyboard is up the container
            // is only as tall as the input panel's top edge, so on a small screen the controls pinned to
            // its bottom edge sit inside that square's bottom corners while remaining outside the circle.
            // `super.hitTest` has already resolved which of the two the touch really landed on, so only
            // fall back to the preview when it did not land on a control. Over the input panel's rows the
            // square's corners cover the panel's trash and send, so there only the circle is the preview's.
            var passesToInputPanel = false
            if let controller = self.controller, let layout = self.validLayout {
                let insets = layout.insets(options: .input)
                passesToInputPanel = videoMessageCameraPassesTouchToInputPanel(y: point.y, layoutHeight: layout.size.height, bottomInset: max(insets.bottom, layout.additionalInsets.bottom), inputPanelFrame: controller.inputPanelFrame.0, hasInputNode: controller.inputPanelFrame.1)
            }

            if let resultPreviewView = self.resultPreviewView, !self.isComponentControl(result) {
                if videoMessageCameraPreviewClaimsTouch(point: self.view.convert(point, to: resultPreviewView), bounds: resultPreviewView.bounds, overInputPanel: passesToInputPanel) {
                    return resultPreviewView
                }
            }

            if passesToInputPanel, let layout = self.validLayout {
                if layout.metrics.isTablet {
                    if point.x < layout.size.width * 0.33 {
                        return result
                    }
                }
                return nil
            }

            return result
        }
        
        fileprivate func maybePresentTooltips() {
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            
            let _ = (ApplicationSpecificNotice.getVideoMessagesPauseSuggestion(accountManager: self.context.sharedContext.accountManager)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] pauseCounter in
                guard let self else {
                    return
                }
                
                if pauseCounter >= 3 {
                    let _ = (ApplicationSpecificNotice.getVideoMessagesPlayOnceSuggestion(accountManager: self.context.sharedContext.accountManager)
                    |> deliverOnMainQueue).startStandalone(next: { [weak self] counter in
                        guard let self else {
                            return
                        }
                        if counter >= 3 {
                            return
                        }
                        Queue.mainQueue().after(0.3) {
                            self.displayViewOnceTooltip(text: presentationData.strings.Chat_TapToPlayVideoMessageOnceTooltip, hasIcon: true)
                        }
                        let _ = ApplicationSpecificNotice.incrementVideoMessagesPlayOnceSuggestion(accountManager: self.context.sharedContext.accountManager).startStandalone()
                    })
                } else {
                    Queue.mainQueue().after(0.3) {
                        self.displayPauseTooltip(text: presentationData.strings.Chat_PauseVideoMessageTooltip)
                    }
                    let _ = ApplicationSpecificNotice.incrementVideoMessagesPauseSuggestion(accountManager: self.context.sharedContext.accountManager).startStandalone()
                }
            })
        }
        
        private func displayViewOnceTooltip(text: String, hasIcon: Bool) {
            guard let controller = self.controller, let sourceView = self.componentHost.findTaggedView(tag: viewOnceButtonTag) else {
                return
            }
            
            self.dismissAllTooltips()
            
            let absoluteFrame = sourceView.convert(sourceView.bounds, to: self.view)
            let location = CGRect(origin: CGPoint(x: absoluteFrame.midX - 20.0, y: absoluteFrame.midY), size: CGSize())
            
            let tooltipController = TooltipScreen(
                account: context.account,
                sharedContext: context.sharedContext,
                text: .markdown(text: text),
                balancedTextLayout: true,
                constrainWidth: 240.0,
                style: .customBlur(UIColor(rgb: 0x18181a), 0.0),
                arrowStyle: .small,
                icon: hasIcon ? .animation(name: "anim_autoremove_on", delay: 0.1, tintColor: nil) : nil,
                location: .point(location, .right),
                displayDuration: .default,
                inset: 8.0,
                cornerRadius: 8.0,
                shouldDismissOnTouch: { _, _ in
                    return .ignore
                }
            )
            controller.present(tooltipController, in: .window(.root))
        }
        
        private func displayPauseTooltip(text: String) {
            guard let controller = self.controller, let sourceView = self.componentHost.findTaggedView(tag: viewOnceButtonTag) else {
                return
            }
            
            self.dismissAllTooltips()
            
            let absoluteFrame = sourceView.convert(sourceView.bounds, to: self.view)
            // The tooltip points at the chat's pause button, under the view-once button unless that one keeps clear of
            // iPhone Duo's status corner (the pause button stays in the input panel's column).
            var columnInset: CGFloat = 0.0
            if let layout = self.validLayout {
                columnInset = videoMessageCameraTrailingControlInset(minY: absoluteFrame.minY, maxY: absoluteFrame.maxY, containerHeight: layout.size.height, safeInsets: layout.safeInsets, reservedCorners: layout.reservedCorners)
            }
            let location = CGRect(origin: CGPoint(x: absoluteFrame.midX + columnInset - 20.0, y: absoluteFrame.midY + 53.0), size: CGSize())
            
            let tooltipController = TooltipScreen(
                account: context.account,
                sharedContext: context.sharedContext,
                text: .markdown(text: text),
                balancedTextLayout: true,
                constrainWidth: 240.0,
                style: .customBlur(UIColor(rgb: 0x18181a), 0.0),
                arrowStyle: .small,
                icon: nil,
                location: .point(location, .right),
                displayDuration: .default,
                inset: 8.0,
                cornerRadius: 8.0,
                shouldDismissOnTouch: { _, _ in
                    return .ignore
                }
            )
            controller.present(tooltipController, in: .window(.root))
        }

        fileprivate func dismissAllTooltips() {
            guard let controller = self.controller else {
                return
            }
            controller.window?.forEachController({ controller in
                if let controller = controller as? TooltipScreen {
                    controller.dismiss()
                }
            })
            controller.forEachController({ controller in
                if let controller = controller as? TooltipScreen {
                    controller.dismiss()
                }
                return true
            })
        }
        
        func updateTrimRange(start: Double, end: Double, updatedEnd: Bool, apply: Bool) {
            guard let controller = self.controller else {
                return
            }
            self.resultPreviewView?.updateTrimRange(start: start, end: end, updatedEnd: updatedEnd, apply: apply)
            controller.updatePreviewState({ state in
                if let state {
                    return PreviewState(composition: state.composition, trimRange: start..<end, isMuted: state.isMuted)
                } else {
                    return nil
                }
            }, transition: .immediate)
        }
        
        @objc func resultTapped() {
            guard let controller = self.controller else {
                return
            }
            controller.updatePreviewState({ state in
                if let state {
                    return PreviewState(composition: state.composition, trimRange: state.trimRange, isMuted: !state.isMuted)
                } else {
                    return nil
                }
            }, transition: .easeInOut(duration: 0.2))
        }
        
        func requestUpdateLayout(transition: ComponentTransition) {
            if let layout = self.validLayout {
                self.containerLayoutUpdated(layout: layout, forceUpdate: true, transition: transition)
            }
        }

        func containerLayoutUpdated(layout: ContainerViewLayout, forceUpdate: Bool = false, transition: ComponentTransition) {
            guard let controller = self.controller else {
                return
            }
            let isFirstTime = self.validLayout == nil
            self.validLayout = layout
            
            let environment = ViewControllerComponentContainer.Environment(
                statusBarHeight: layout.statusBarHeight ?? 0.0,
                navigationHeight: 0.0,
                safeInsets: UIEdgeInsets(
                    top: (layout.statusBarHeight ?? 0.0) + 5.0,
                    left: layout.safeInsets.left,
                    bottom: 44.0,
                    right: layout.safeInsets.right
                ),
                reservedCorners: layout.reservedCorners,
                additionalInsets: layout.additionalInsets,
                inputHeight: layout.inputHeight ?? 0.0,
                metrics: layout.metrics,
                deviceMetrics: layout.deviceMetrics,
                orientation: nil,
                isVisible: true,
                theme: self.presentationData.theme,
                strings: self.presentationData.strings,
                dateTimeFormat: self.presentationData.dateTimeFormat,
                controller: { [weak self] in
                    return self?.controller
                }
            )

            if isFirstTime {
                self.didAppear()
            }

            var backgroundFrame = CGRect(origin: .zero, size: CGSize(width: layout.size.width, height: controller.inputPanelFrame.0.minY))
            let actualBackgroundFrame = CGRect(origin: .zero, size: CGSize(width: layout.size.width, height: layout.size.height))
            if backgroundFrame.maxY < layout.size.height - 100.0 && (layout.inputHeight ?? 0.0).isZero && !controller.inputPanelFrame.1 && layout.additionalInsets.bottom.isZero {
                backgroundFrame = CGRect(origin: .zero, size: CGSize(width: layout.size.width, height: layout.size.height - layout.intrinsicInsets.bottom - controller.inputPanelFrame.0.height - 8.0))
            }

            transition.setPosition(view: self.backgroundView, position: actualBackgroundFrame.center)
            transition.setBounds(view: self.backgroundView, bounds: CGRect(origin: .zero, size: actualBackgroundFrame.size))
            
            transition.setPosition(view: self.containerView, position: backgroundFrame.center)
            transition.setBounds(view: self.containerView, bounds: CGRect(origin: .zero, size: backgroundFrame.size))
                        
            let availableHeight = layout.size.height - (layout.inputHeight ?? 0.0)
            // iPhone Duo: the circle keeps to the band beside the side strip (folded portrait: clear of the status
            // corner at the strip's top). Equal insets keep it centred on the full width.
            let previewBandInsets: (left: CGFloat, right: CGFloat) = layout.safeInsets.left != layout.safeInsets.right ? (layout.safeInsets.left, layout.safeInsets.right) : (0.0, 0.0)
            let previewBandWidth = layout.size.width - previewBandInsets.left - previewBandInsets.right
            let previewSide = min(369.0, previewBandWidth - 24.0)
            let previewFrame: CGRect
            if layout.metrics.isTablet {
                // Use the scene this view actually lives in; `connectedScenes` is unordered and a
                // tablet can have several window scenes. The first layout comes before the view is in a window.
                let statusBarOrientation = videoMessageCameraInterfaceOrientation(windowScene: self.containerView.window?.windowScene?.interfaceOrientation, layout: layout.metrics.orientation)
                
                // The side the circle sits at keeps that side's strip inset too (iPhone Duo's unfolded screen in landscape).
                if statusBarOrientation == .landscapeLeft {
                    previewFrame = CGRect(origin: CGPoint(x: layout.size.width - previewBandInsets.right - 44.0 - previewSide, y: floorToScreenPixels((layout.size.height - previewSide) / 2.0)), size: CGSize(width: previewSide, height: previewSide))
                } else if statusBarOrientation == .landscapeRight {
                    previewFrame = CGRect(origin: CGPoint(x: previewBandInsets.left + 44.0, y: floorToScreenPixels((layout.size.height - previewSide) / 2.0)), size: CGSize(width: previewSide, height: previewSide))
                } else {
                    previewFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((layout.size.width - previewSide) / 2.0), y: max(layout.statusBarHeight ?? 0.0 + 24.0, availableHeight * 0.2 - previewSide / 2.0)), size: CGSize(width: previewSide, height: previewSide))
                }
            } else {
                // iPhone Duo: the folded screen is too short for the phone placement above a keyboard.
                previewFrame = videoMessageCameraPhonePreviewFrame(size: layout.size, safeInsets: layout.safeInsets, statusBarHeight: layout.statusBarHeight, inputHeight: layout.inputHeight ?? 0.0, panelTop: backgroundFrame.maxY, fitsAbovePanel: videoMessageCameraPreviewFitsAbovePanel(deviceMetrics: layout.deviceMetrics, reservedCorners: layout.reservedCorners))
            }
            let cameraLayout = VideoMessageCameraLayout(
                preferredPreviewFrame: previewFrame,
                containerSize: backgroundFrame.size,
                topInset: (layout.statusBarHeight ?? 0.0) + 24.0
            )
            if !self.animatingIn {
                transition.setFrame(view: self.previewContainerView, frame: previewFrame)
                transition.setFrame(view: self.previewContainerContentView, frame: CGRect(origin: CGPoint(), size: previewFrame.size))
            }
            transition.setFrame(view: self.zoomControlsView, frame: cameraLayout.zoomFrame)
            self.updateZoomControls()
            transition.setCornerRadius(layer: self.previewContainerContentView.layer, cornerRadius: previewFrame.width / 2.0)
                        
            let previewBounds = CGRect(origin: .zero, size: previewFrame.size)
           
            let previewInnerSize: CGSize
            let additionalPreviewInnerSize: CGSize
            
            if self.cameraState.isDualCameraEnabled {
                previewInnerSize = CGSize(width: previewFrame.size.width, height: previewFrame.size.width / 9.0 * 16.0)
                additionalPreviewInnerSize = CGSize(width: previewFrame.size.width, height: previewFrame.size.width / 3.0 * 4.0)
            } else {
                previewInnerSize = CGSize(width: previewFrame.size.width, height: previewFrame.size.width / 3.0 * 4.0)
                additionalPreviewInnerSize = CGSize(width: previewFrame.size.width, height: previewFrame.size.width / 3.0 * 4.0)
            }
            
            let previewInnerFrame = CGRect(origin: CGPoint(x: 0.0, y: floorToScreenPixels((previewFrame.height - previewInnerSize.height) / 2.0)), size: previewInnerSize)
            
            let additionalPreviewInnerFrame = CGRect(origin: CGPoint(x: 0.0, y: floorToScreenPixels((previewFrame.height - additionalPreviewInnerSize.height) / 2.0)), size: additionalPreviewInnerSize)
            if self.cameraState.isDualCameraEnabled {
                self.mainPreviewView.frame = previewInnerFrame
                self.additionalPreviewView.frame = additionalPreviewInnerFrame
            } else {
                self.mainPreviewView.frame = self.cameraState.position == .front ? additionalPreviewInnerFrame : previewInnerFrame
            }
            
            self.progressView.frame = previewBounds
            self.countdownLabel.frame = previewBounds
            self.progressView.value = CGFloat(self.cameraState.duration / 60.0)
            
            transition.setAlpha(view: self.additionalPreviewView, alpha: self.cameraState.position == .front ? 1.0 : 0.0)
            
            self.previewBlurView.frame = previewBounds
            self.previewSnapshotView?.center = previewBounds.center
            self.loadingView.update(size: previewBounds.size, transition: .immediate)
            
            // Where the chat sits: beside the chat list on iPhone Duo's unfolded landscape (nil elsewhere, unused there).
            var chatPaneMinX: CGFloat?
            if videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: layout.deviceMetrics, isRegularWidth: layout.metrics.isTablet), let chatNode = controller.chatNode, chatNode.isNodeLoaded {
                chatPaneMinX = videoMessageCameraChatPaneMinX(chatView: chatNode.view, screenView: self.view)
            }
            
            let componentSize = self.componentHost.update(
                transition: transition,
                component: AnyComponent(
                    VideoMessageCameraScreenComponent(
                        context: self.context,
                        cameraState: self.cameraState,
                        containerSize: backgroundFrame.size,
                        previewFrame: previewFrame,
                        safeInsets: layout.safeInsets,
                        layoutHeight: layout.size.height,
                        chatPaneMinX: chatPaneMinX,
                        isPreviewing: self.previewState != nil || self.transitioningToPreview,
                        isMuted: self.previewState?.isMuted ?? true,
                        totalDuration: self.previewState?.composition.duration.seconds ?? 0.0,
                        getController: { [weak self] in
                            return self?.controller
                        },
                        present: { [weak self] c in
                            self?.controller?.present(c, in: .window(.root))
                        },
                        push: { [weak self] c in
                            self?.controller?.push(c)
                        },
                        startRecording: self.startRecording,
                        stopRecording: self.stopRecording,
                        cancelRecording: self.cancelRecording,
                        completion: self.completion
                    )
                ),
                environment: {
                    environment
                },
                forceUpdate: forceUpdate,
                containerSize: actualBackgroundFrame.size
            )
            if let componentView = self.componentHost.view {
                if componentView.superview == nil {
                    self.containerView.addSubview(componentView)
                }
            
                let componentFrame = CGRect(origin: .zero, size: componentSize)
                transition.setFrame(view: componentView, frame: componentFrame)
            }
            
            if let previewState = self.previewState {
                if previewState.composition !== self.resultPreviewView?.composition {
                    self.resultPreviewView?.removeFromSuperview()
                    self.resultPreviewView = nil
                }
                
                let resultPreviewView: ResultPreviewView
                if let current = self.resultPreviewView {
                    resultPreviewView = current
                } else {
                    resultPreviewView = ResultPreviewView(composition: previewState.composition)
                    resultPreviewView.onLoop = { [weak self] in
                        if let self, let controller = self.controller {
                            controller.updatePreviewState({ state in
                                if let state {
                                    return PreviewState(composition: state.composition, trimRange: state.trimRange, isMuted: true)
                                }
                                return nil
                            }, transition: .easeInOut(duration: 0.2))
                        }
                    }
                    self.previewContainerContentView.addSubview(resultPreviewView)
                    
                    self.resultPreviewView = resultPreviewView
                    resultPreviewView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    
                    resultPreviewView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.resultTapped)))
                }
                resultPreviewView.frame = previewBounds
            } else if let resultPreviewView = self.resultPreviewView {
                self.resultPreviewView = nil
                resultPreviewView.removeFromSuperview()
            }
            
            if isFirstTime {
                self.animateIn()
            }
        }
    }

    fileprivate var node: Node {
        return self.displayNode as! Node
    }

    private let context: AccountContext
    private let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?
    fileprivate let inputPanelFrame: (CGRect, Bool)
    fileprivate var allowLiveUpload: Bool
    fileprivate var viewOnceAvailable: Bool
    /// Fork: a video picked elsewhere and shown as a finished recording, without the camera (`prepareRoundVideo`).
    public let existingVideo: CaptureResult.Video?
    
    fileprivate let completion: (EnqueueMessage?, Bool?, Int32?, Int32?) -> Void
    
    private var audioSessionDisposable: Disposable?
    private var audioSessionReady = false
    private var didConfigureCamera = false
    
    private let hapticFeedback = HapticFeedback()
    
    private var validLayout: ContainerViewLayout?
    
    fileprivate var camera: CameraProtocol? {
        return self.node.camera
    }
    
    fileprivate var cameraState: CameraState {
        return self.node.cameraState
    }
    
    fileprivate func updateCameraState(_ f: (CameraState) -> CameraState, transition: ComponentTransition) {
        self.node.cameraState = f(self.node.cameraState)
        self.node.requestUpdateLayout(transition: transition)
        self.durationValue.set(self.cameraState.duration)
    }
    
    fileprivate func updatePreviewState(_ f: (PreviewState?) -> PreviewState?, transition: ComponentTransition) {
        self.node.previewState = f(self.node.previewState)
        self.node.requestUpdateLayout(transition: transition)
    }
    
    public final class RecordingStatus {
        public let micLevel: Signal<Float, NoError>
        public let duration: Signal<TimeInterval, NoError>
        
        public init(micLevel: Signal<Float, NoError>, duration: Signal<TimeInterval, NoError>) {
            self.micLevel = micLevel
            self.duration = duration
        }
    }
    
    private let micLevelValue = ValuePromise<Float>(0.0)
    private let durationValue = ValuePromise<TimeInterval>(0.0)
    public let recordingStatus: RecordingStatus

    public var onStop: () -> Void = {
    }
    
    public var onResume: () -> Void = {
    }
    
    public var backgroundView: UIVisualEffectView {
        return self.node.backgroundView
    }
    
    public struct RecordedVideoData {
        public let duration: Double
        public let frames: [UIImage]
        public let framesUpdateTimestamp: Double
        public let trimRange: Range<Double>?
    }
    
    private var currentResults: Signal<[VideoMessageCameraScreen.CaptureResult], NoError> {
        var results: Signal<[VideoMessageCameraScreen.CaptureResult], NoError> = .single(self.node.results)
        if self.waitingForNextResult {
            results = results
            |> mapToSignal { initial in
                return self.node.resultsPipe.signal()
                |> take(1)
                |> map { next in
                    var updatedResults = initial
                    updatedResults.append(next)
                    return updatedResults
                }
            }
        }
        self.waitingForNextResult = false
        return results
    }
        
    public func takenRecordedData() -> Signal<RecordedVideoData?, NoError> {
        let previewState = self.node.previewStatePromise.get()
        let count = 13
        
        let initialPlaceholder: Signal<UIImage?, NoError>
        if let firstResult = self.node.results.first {
            if case let .video(video) = firstResult {
                initialPlaceholder = .single(video.thumbnail)
            } else {
                initialPlaceholder = .single(nil)
            }
        } else {
            initialPlaceholder = self.camera?.transitionImage ?? .single(nil)
        }
        
        var approximateDuration: Double
        if let recordingStartTime = self.recordingStartTime {
            approximateDuration = CACurrentMediaTime() - recordingStartTime
        } else {
            approximateDuration = 1.0
        }
        
        let immediateResult: Signal<RecordedVideoData?, NoError> = initialPlaceholder
        |> take(1)
        |> mapToSignal { initialPlaceholder in
            return videoFrames(asset: nil, count: count, initialPlaceholder: initialPlaceholder)
            |> map { framesAndUpdateTimestamp in
                return RecordedVideoData(
                    duration: approximateDuration,
                    frames: framesAndUpdateTimestamp.0,
                    framesUpdateTimestamp: framesAndUpdateTimestamp.1,
                    trimRange: nil
                )
            }
        }
        
        return immediateResult
        |> mapToSignal { immediateResult in
            return .single(immediateResult)
            |> then(
                self.currentResults
                |> take(1)
                |> mapToSignal { results in
                    var totalDuration: Double = 0.0
                    for result in results {
                        if case let .video(video) = result {
                            totalDuration += video.duration
                        }
                    }
                    let composition = composition(with: results)
                    return combineLatest(
                        queue: Queue.mainQueue(),
                        videoFrames(asset: composition, count: count, initialTimestamp: immediateResult?.framesUpdateTimestamp),
                        previewState
                    )
                    |> map { framesAndUpdateTimestamp, previewState in
                        return RecordedVideoData(
                            duration: totalDuration,
                            frames: framesAndUpdateTimestamp.0,
                            framesUpdateTimestamp: framesAndUpdateTimestamp.1,
                            trimRange: previewState?.trimRange
                        )
                    }
                }
            )
        }
    }
    
    fileprivate weak var chatNode: ASDisplayNode?
    
    public init(
        context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?,
        allowLiveUpload: Bool,
        viewOnceAvailable: Bool,
        inputPanelFrame: (CGRect, Bool),
        chatNode: ASDisplayNode?,
        existingVideo: CaptureResult.Video? = nil,
        completion: @escaping (EnqueueMessage?, Bool?, Int32?, Int32?) -> Void
    ) {
        self.existingVideo = existingVideo
        self.context = context
        self.updatedPresentationData = updatedPresentationData
        self.allowLiveUpload = allowLiveUpload
        self.viewOnceAvailable = viewOnceAvailable
        self.inputPanelFrame = inputPanelFrame
        self.chatNode = chatNode
        self.completion = completion
        
        self.recordingStatus = RecordingStatus(micLevel: self.micLevelValue.get(), duration: self.durationValue.get())

        super.init(navigationBarPresentationData: nil)

        self.statusBar.statusBarStyle = .Ignore
        self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)
        
        self.navigationPresentation = .flatModal
        
        self.requestAudioSession()
    }

    required public init(coder: NSCoder) {
        preconditionFailure()
    }
    
    deinit {
        self.recordingCountdownTimer?.invalidate()
        for observer in self.countdownObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        self.audioSessionDisposable?.dispose()
        if #available(iOS 13.0, *) {
            try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(false)
        }
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        self.configureCameraIfReady()
    }

    private func configureCameraIfReady() {
        guard self.existingVideo == nil, self.audioSessionReady, !self.didConfigureCamera, self.view.window != nil else { return }
        self.didConfigureCamera = true
        self.node.setupCamera()
    }

    override public func loadDisplayNode() {
        self.displayNode = Node(controller: self)
        for name in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification] {
            self.countdownObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let self, self.isRecordingCountdownPending else { return }
                // A camera permission prompt may resign active before the preview is ready.
                // Actual backgrounding always cancels; an interruption cancels an active countdown.
                guard self.recordingCountdown.isRunning || notification.name == UIApplication.didEnterBackgroundNotification else { return }
                self.cancelRecordingCountdown()
                self.completion(nil, nil, nil, nil)
                self.requestDismiss(animated: false)
            })
        }

        super.displayNodeDidLoad()

        if let existingVideo = self.existingVideo {
            // Shown as a recording that has just stopped: the circle plays it, the chat's panel trims it.
            self.node.prepareForExistingVideo()
            self.node.addCaptureResult(.video(existingVideo))
        }
    }
        
    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let wasPending = self.isRecordingCountdownPending
        self.cancelRecordingCountdown()
        if wasPending {
            self.completion(nil, nil, nil, nil)
        }
    }

    fileprivate var didSend = false
    fileprivate var lastActionTimestamp: Double?
    fileprivate var isSendingImmediately = false
    public func sendVideoRecording(silentPosting: Bool? = nil, scheduleTime: Int32? = nil, repeatPeriod: Int32? = nil, messageEffect: ChatSendMessageEffect? = nil) {
        guard !self.didSend else {
            return
        }
        if self.isRecordingCountdownPending || (self.recordingStartTime == nil && self.node.results.isEmpty) {
            self.cancelRecordingCountdown()
            self.completion(nil, nil, nil, nil)
            return
        }
        
        var skipAction = false
        let currentTimestamp = CACurrentMediaTime()
        if let lastActionTimestamp = self.lastActionTimestamp, currentTimestamp - lastActionTimestamp < 0.5 {
            skipAction = true
        }
        
        if case .none = self.cameraState.recording, self.node.results.isEmpty {
            self.completion(nil, nil, nil, nil)
            return
        }
        
        if case .none = self.cameraState.recording {
        } else {
            if self.cameraState.duration > 0.5 {
                if skipAction {
                    return
                }
                self.isSendingImmediately = true
                self.waitingForNextResult = true
                self.node.stopRecording.invoke(Void())
            } else {
                self.completion(nil, nil, nil, nil)
                return
            }
        }
        
        guard !skipAction else {
            return
        }
        
        self.didSend = true
        
        let _ = (self.currentResults
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] results in
            guard let self, let firstResult = results.first, case let .video(video) = firstResult else {
                return
            }

            var videoPaths: [String] = []
            var duration: Double = 0.0
            
            // A picked video was only cut to a square; it is always encoded as a video message here.
            var hasAdjustments = results.count > 1 || self.existingVideo != nil
            for result in results {
                if case let .video(video) = result {
                    videoPaths.append(video.videoPath)
                    duration += video.duration
                }
            }
            
            if duration < 1.0 {
                self.completion(nil, nil, nil, nil)
                return
            }
            
            var startTime: Double = 0.0
            var trimRange = self.node.previewState?.trimRange
            var finalDuration: Double
            if let currentTrimRange = trimRange {
                startTime = currentTrimRange.lowerBound
                finalDuration = currentTrimRange.upperBound - currentTrimRange.lowerBound
                if finalDuration != duration {
                    hasAdjustments = true
                }
            } else {
                finalDuration = duration
            }
            if finalDuration > RoundVideoRecordingProfile.maximumDuration {
                let trimStart = trimRange?.lowerBound ?? 0.0
                trimRange = trimStart ..< (trimStart + RoundVideoRecordingProfile.maximumDuration)
                startTime = trimStart
                finalDuration = RoundVideoRecordingProfile.maximumDuration
                hasAdjustments = true
            }

            if let attributes = try? FileManager.default.attributesOfItem(atPath: video.videoPath),
               let fileSize = attributes[.size] as? NSNumber, fileSize.int64Value > self.node.encodingProfile.maximumFileSize {
                hasAdjustments = true
            }
            if roundVideoRecordingNeedsExport(path: video.videoPath, dimensions: video.dimensions, duration: finalDuration) {
                hasAdjustments = true
            }
            
            let dimensions = video.dimensions
            
            let thumbnailImage: Signal<UIImage, NoError>
            if startTime > 0.0 {
                thumbnailImage = Signal { subscriber in
                    let composition = composition(with: results)
                    let imageGenerator = AVAssetImageGenerator(asset: composition)
                    imageGenerator.maximumSize = dimensions.cgSize
                    imageGenerator.appliesPreferredTrackTransform = true
                    
                    imageGenerator.generateCGImagesAsynchronously(forTimes: [NSValue(time: CMTime(seconds: startTime, preferredTimescale: composition.duration.timescale))], completionHandler: { _, image, _, _, _ in
                        if let image {
                            subscriber.putNext(UIImage(cgImage: image))
                        } else {
                            subscriber.putNext(video.thumbnail)
                        }
                        subscriber.putCompletion()
                    })
                    
                    return ActionDisposable {
                        imageGenerator.cancelAllCGImageGeneration()
                    }
                }
            } else {
                thumbnailImage = .single(video.thumbnail)
            }
            
            let _ = (thumbnailImage
            |> deliverOnMainQueue).startStandalone(next: { [weak self] thumbnailImage in
                guard let self else {
                    return
                }
                let values = MediaEditorValues(
                    peerId: self.context.account.peerId,
                    originalDimensions: dimensions,
                    cropOffset: .zero,
                    cropRect: CGRect(origin: .zero, size: dimensions.cgSize),
                    cropScale: 1.0,
                    cropRotation: 0.0,
                    cropMirroring: false,
                    cropOrientation: nil,
                    cropPerspective: .zero,
                    gradientColors: nil,
                    videoTrimRange: trimRange,
                    videoBounce: false,
                    videoIsMuted: false,
                    videoIsFullHd: false,
                    videoIsMirrored: false,
                    videoVolume: nil,
                    additionalVideoPath: nil,
                    additionalVideoIsDual: false,
                    additionalVideoMirroringChanges: [],
                    additionalVideoPosition: nil,
                    additionalVideoScale: nil,
                    additionalVideoRotation: nil,
                    additionalVideoPositionChanges: [],
                    additionalVideoTrimRange: nil,
                    additionalVideoOffset: nil,
                    additionalVideoVolume: nil,
                    collage: [],
                    nightTheme: false,
                    drawing: nil,
                    maskDrawing: nil,
                    entities: [],
                    toolValues: [:],
                    audioTrack: nil,
                    audioTrackTrimRange: nil,
                    audioTrackOffset: nil,
                    audioTrackVolume: nil,
                    audioTrackSamples: nil,
                    collageTrackSamples: nil,
                    coverImageTimestamp: nil,
                    coverDimensions: nil,
                    qualityPreset: .videoMessage,
                    videoMessageEncoding: self.node.encodingProfile
                )
                
                var resourceAdjustments: VideoMediaResourceAdjustments? = nil
                if let valuesData = try? JSONEncoder().encode(values) {
                    let data = EngineMemoryBuffer(data: valuesData)
                    let digest = EngineMemoryBuffer(data: data.md5Digest())
                    resourceAdjustments = VideoMediaResourceAdjustments(data: data, digest: digest, isStory: false)
                }
     
                let resource: TelegramMediaResource
                let liveUploadData: LegacyLiveUploadInterfaceResult?
                if hasAdjustments {
                    // A live upload of an unverified recording must not be reused: the server drops
                    // `round_message` when that file is not a square of at most 480 px.
                    liveUploadData = nil
                } else if let current = self.node.currentLiveUploadData {
                    liveUploadData = current
                } else {
                    liveUploadData = self.node.liveUploadInterface?.fileUpdated(true) as? LegacyLiveUploadInterfaceResult
                }
                let outputDimensions: PixelDimensions
                let storedFileId = storeUneditedVideoMessage(
                    path: video.videoPath,
                    hasAdjustments: hasAdjustments,
                    liveUploadId: liveUploadData?.id,
                    store: { id, data in
                        let resourceId = EngineMediaResource.Id(LocalFileMediaResource(fileId: id).id)
                        self.context.engine.resources.storeResourceData(id: resourceId, data: data, synchronous: true)
                        guard let path = self.context.engine.resources.completedResourcePath(id: resourceId),
                              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                              let size = attributes[.size] as? NSNumber else {
                            return false
                        }
                        return size.int64Value == Int64(data.count)
                    }
                )
                if let storedFileId {
                    resource = LocalFileMediaResource(fileId: storedFileId)
                    outputDimensions = video.dimensions
                } else {
                    // Without adjustments the fetch path converts this as a regular video, and the server
                    // then drops `round_message`.
                    guard let resourceAdjustments else {
                        self.completion(nil, nil, nil, nil)
                        return
                    }
                    resource = LocalFileVideoMediaResource(randomId: Int64.random(in: Int64.min ... Int64.max), paths: videoPaths, adjustments: resourceAdjustments)
                    let exportConfiguration = recommendedVideoExportConfiguration(values: values, duration: duration, frameRate: Float(self.node.recordingProfile.frameRate))
                    let exportWidth = exportConfiguration.videoSettings[AVVideoWidthKey] as? Int ?? Int(video.dimensions.width)
                    let exportHeight = exportConfiguration.videoSettings[AVVideoHeightKey] as? Int ?? Int(video.dimensions.height)
                    let exportSide = min(exportWidth, exportHeight, RoundVideoRecordingProfile.maximumOutputSide)
                    outputDimensions = PixelDimensions(width: Int32(exportSide), height: Int32(exportSide))
                }
                
                var previewRepresentations: [TelegramMediaImageRepresentation] = []
                            
                let thumbnailResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                let thumbnailSize = video.dimensions.cgSize.aspectFitted(CGSize(width: 320.0, height: 320.0))
                if let thumbnailData = scaleImageToPixelSize(image: thumbnailImage, size: thumbnailSize)?.jpegData(compressionQuality: 0.4) {
                    self.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(thumbnailResource.id), data: thumbnailData)
                    previewRepresentations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(thumbnailSize), resource: thumbnailResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                }
                
                let tempFile = EngineTempBox.shared.tempFile(fileName: "file")
                defer {
                    EngineTempBox.shared.dispose(tempFile)
                }
                if let data = compressImageToJPEG(thumbnailImage, quality: 0.7, tempFilePath: tempFile.path) {
                    context.engine.resources.storeCachedRepresentation(resource: EngineMediaResource(resource), representation: CachedVideoFirstFrameRepresentation(), data: data)
                }

                let media = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)), partialReference: nil, resource: resource, previewRepresentations: previewRepresentations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.FileName(fileName: "video.mp4"), .Video(duration: finalDuration, size: outputDimensions, flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
                
                var attributes: [EngineMessage.Attribute] = []
                if self.cameraState.isViewOnceEnabled {
                    attributes.append(AutoremoveTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: nil))
                }
                if let messageEffect {
                    attributes.append(EffectMessageAttribute(id: messageEffect.id))
                }
        
                self.completion(.message(
                    text: "",
                    attributes: attributes,
                    inlineStickers: [:],
                    mediaReference: .standalone(media: media),
                    threadId: nil,
                    replyToMessageId: nil,
                    replyToStoryId: nil,
                    localGroupingKey: nil,
                    correlationId: nil,
                    bubbleUpEmojiOrStickersets: []
                ), silentPosting, scheduleTime, repeatPeriod)
            })
        })
    }
    
    fileprivate var waitingForNextResult = false
    /// From a press until its segment's recorder has written something.
    fileprivate var isAwaitingFirstRecordedFrame = false
    public func stopVideoRecording() -> Bool {
        guard !self.didSend else {
            return false
        }
        if self.isRecordingCountdownPending || (self.recordingStartTime == nil && self.node.results.isEmpty) {
            self.cancelRecordingCountdown()
            self.completion(nil, nil, nil, nil)
            return false
        }
        
        if self.isAwaitingFirstRecordedFrame && self.node.results.isEmpty {
            // Nothing recorded, and its recorder would deliver no result (#256): it closes, as a send of under half a
            // second does, and the chat waits for no recorded data.
            Logger.shared.log("VideoMessageCamera", "stopped before anything was recorded, closing")
            self.completion(nil, nil, nil, nil)
            return false
        }
        
        self.node.dismissAllTooltips()
        
        self.waitingForNextResult = true
        self.node.transitioningToPreview = true
        self.node.requestUpdateLayout(transition: .spring(duration: 0.4))
        
        self.node.stopRecording.invoke(Void())
        
        return true
    }

    fileprivate var recordingStartTime: Double?
    fileprivate var recordingStartGeneration = 0
    private var isRecordingCountdownPending = false
    private var recordingCountdown = RoundVideoRecordingCountdown()
    private var recordingCountdownTimer: Foundation.Timer?
    private var countdownObservers: [NSObjectProtocol] = []

    fileprivate func beginRecordingCountdown(start: @escaping () -> Void) {
        guard !self.isRecordingCountdownPending, !self.isDismissed, !self.didSend else { return }
        self.isRecordingCountdownPending = true
        self.recordingStartGeneration += 1
        let generation = self.recordingStartGeneration
        self.node.withReadyCamera { [weak self] in
            guard let self, self.isRecordingCountdownPending, !self.isDismissed, self.recordingStartGeneration == generation else { return }
            self.recordingCountdown.start(at: CACurrentMediaTime())
            self.node.updateRecordingCountdown(3)
            let timer = Foundation.Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                guard let self, self.isRecordingCountdownPending, !self.isDismissed, self.recordingStartGeneration == generation,
                      let remaining = self.recordingCountdown.remaining(at: CACurrentMediaTime()) else { return }
                if remaining > 0 {
                    self.node.updateRecordingCountdown(remaining)
                } else {
                    self.cancelRecordingCountdown()
                    start()
                }
            }
            self.recordingCountdownTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    fileprivate func cancelRecordingCountdown() {
        self.recordingStartGeneration += 1
        self.isRecordingCountdownPending = false
        self.recordingCountdown.cancel()
        self.recordingCountdownTimer?.invalidate()
        self.recordingCountdownTimer = nil
        self.node.updateRecordingCountdown(nil)
    }
    fileprivate var scheduledLock = false
    public func lockVideoRecording() {
        guard !self.didSend else {
            return
        }
        
        if case .none = self.cameraState.recording {
            self.scheduledLock = true
            self.node.requestUpdateLayout(transition: .spring(duration: 0.4))
        } else {
            self.updateCameraState({ $0.updatedRecording(.handsFree) }, transition: .spring(duration: 0.4))
        }
        
        self.node.maybePresentTooltips()
    }
    
    public func discardVideo() {
        self.node.cancelRecording.invoke(Void())
        
        self.requestDismiss(animated: true)
    }
    
    public func extractVideoSnapshot() -> UIView? {
        if let snapshotView = self.node.previewContainerView.snapshotView(afterScreenUpdates: false) {
            snapshotView.frame = self.node.previewContainerView.convert(self.node.previewContainerView.bounds, to: nil)
            return snapshotView
        }
        return nil
    }

    public func hideVideoSnapshot() {
        self.node.previewContainerView.isHidden = true
    }
    
    public func updateTrimRange(start: Double, end: Double, updatedEnd: Bool, apply: Bool) {
        self.node.updateTrimRange(start: start, end: end, updatedEnd: updatedEnd, apply: apply)
    }
    
    private func requestAudioSession() {
        let audioSessionType: ManagedAudioSessionType
        if self.existingVideo != nil {
            // Nothing is recorded, so the microphone stays off; the circle only plays.
            audioSessionType = .play(mixWithOthers: false)
        } else if self.context.sharedContext.currentMediaInputSettings.with({ $0 }).pauseMusicOnRecording {
            audioSessionType = .record(speaker: false, video: true, withOthers: false)
        } else {
            audioSessionType = .record(speaker: false, video: true, withOthers: true)
        }
      
        self.audioSessionDisposable = self.context.sharedContext.mediaManager.audioSession.push(audioSessionType: audioSessionType, activate: { [weak self] _ in
            // iOS mutes haptics while audio is recorded unless asked, and the zoom dial ticks on every lens. Reset in deinit,
            // as the story camera does.
            if #available(iOS 13.0, *) {
                try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
            }
            if let self {
                Queue.mainQueue().after(0.05) {
                    self.audioSessionReady = true
                    self.configureCameraIfReady()
                }
            }
        }, deactivate: { temporary in
            // The microphone delivers nothing without the session, and the recorders start writing only once it has.
            Logger.shared.log("VideoMessageCamera", "audio session deactivated, temporary: \(temporary)")
            return .single(Void())
        })
    }
    
    /// Pushes the audio session again: on top of a holder that took it, and with another `setActive(true)` where the last
    /// one failed (the category is set again only if another type took the session). The new holder is queued before the
    /// old one goes, so the session is never left with none; the old one logs a deactivation.
    fileprivate func reacquireAudioSession() {
        let previousAudioSessionDisposable = self.audioSessionDisposable
        self.requestAudioSession()
        previousAudioSessionDisposable?.dispose()
    }
            
    fileprivate var isDismissed = false
    fileprivate func requestDismiss(animated: Bool) {
        guard !self.isDismissed else {
            return
        }
        self.cancelRecordingCountdown()
        
        self.node.dismissAllTooltips()
        
        self.node.camera?.stopCapture(invalidate: true)
        self.isDismissed = true
        if animated {
            self.node.animateOut(completion: {
                self.dismiss(animated: false)
            })
        } else {
            self.dismiss(animated: false)
        }
    }
        
    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        self.validLayout = layout
        
        super.containerLayoutUpdated(layout, transition: transition)

        if !self.isDismissed {
            (self.displayNode as! Node).containerLayoutUpdated(layout: layout, transition: ComponentTransition(transition))
        }
    }
    
    public func makeSendMessageContextPreview() -> ChatSendMessageContextScreenMediaPreview? {
        return VideoMessageSendMessageContextPreview(node: self.node)
    }
}

private func composition(with results: [VideoMessageCameraScreen.CaptureResult]) -> AVComposition {
    let composition = AVMutableComposition()
    var currentTime = CMTime.zero
    
    for result in results {
        guard case let .video(video) = result else {
            continue
        }
        let asset = AVAsset(url: URL(fileURLWithPath: video.videoPath))
        let duration = asset.duration
        do {
            try composition.insertTimeRange(
                CMTimeRangeMake(start: .zero, duration: duration),
                of: asset,
                at: currentTime
            )
            currentTime = CMTimeAdd(currentTime, duration)
        } catch {
        }
    }
    return composition
}

private class BlurView: UIVisualEffectView {
    private func setup() {
        for subview in self.subviews {
            if subview.description.contains("VisualEffectSubview") {
                subview.isHidden = true
            }
        }
        
        if let sublayer = self.layer.sublayers?[0], let filters = sublayer.filters {
            sublayer.backgroundColor = nil
            sublayer.isOpaque = false
            let allowedKeys: [String] = [
                "gaussianBlur"
            ]
            sublayer.filters = filters.filter { filter in
                guard let filter = filter as? NSObject else {
                    return true
                }
                let filterName = String(describing: filter)
                if !allowedKeys.contains(filterName) {
                    return false
                }
                return true
            }
        }
    }
    
    override var effect: UIVisualEffect? {
        get {
            return super.effect
        }
        set {
            super.effect = newValue
            self.setup()
        }
    }
    
    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        self.setup()
    }
}

private final class VideoMessageSendMessageContextPreview: UIView, ChatSendMessageContextScreenMediaPreview {
    var isReady: Signal<Bool, NoError> {
        return .single(true)
    }
    
    var view: UIView {
        return self
    }
    
    var globalClippingRect: CGRect? {
        return nil
    }
    
    var layoutType: ChatSendMessageContextScreenMediaPreviewLayoutType {
        return .videoMessage
    }
    
    private weak var previewContainerContentParentView: UIView?
    private let previewContainerContentView: UIView
    
    init(node: VideoMessageCameraScreen.Node) {
        self.previewContainerContentParentView = node.previewContainerView
        self.previewContainerContentView = node.previewContainerContentView
        
        super.init(frame: CGRect())
    }
    
    required init(coder: NSCoder) {
        preconditionFailure()
    }
    
    func animateIn(transition: ComponentTransition) {
        self.addSubview(self.previewContainerContentView)
        
        guard let previewContainerContentParentView = self.previewContainerContentParentView else {
            return
        }
        
        let fromFrame = previewContainerContentParentView.convert(CGRect(origin: CGPoint(), size: self.previewContainerContentView.bounds.size), to: self)
        let toFrame = self.previewContainerContentView.frame
        
        transition.animatePosition(view: self.previewContainerContentView, from: CGPoint(x: fromFrame.midX - toFrame.midX, y: fromFrame.midY - toFrame.midY), to: CGPoint(), additive: true)
    }
    
    func animateOut(transition: ComponentTransition) {
        guard let previewContainerContentParentView = self.previewContainerContentParentView else {
            return
        }
        
        let toFrame = previewContainerContentParentView.convert(CGRect(origin: CGPoint(), size: self.previewContainerContentView.bounds.size), to: self)
        
        let previewContainerContentView = self.previewContainerContentView
        transition.setPosition(view: self.previewContainerContentView, position: toFrame.center, completion: { [weak previewContainerContentParentView, weak previewContainerContentView] _ in
            guard let previewContainerContentParentView, let previewContainerContentView else {
                return
            }
            
            previewContainerContentView.frame = CGRect(origin: CGPoint(), size: previewContainerContentView.bounds.size)
            previewContainerContentParentView.addSubview(previewContainerContentView)
        })
    }
    
    func animateOutOnSend(transition: ComponentTransition) {
        guard let previewContainerContentParentView = self.previewContainerContentParentView else {
            return
        }
        
        if let snapshotView = self.previewContainerContentView.snapshotView(afterScreenUpdates: false) {
            self.addSubview(snapshotView)
            transition.setAlpha(view: snapshotView, alpha: 0.0)
        }
        
        self.previewContainerContentView.frame = CGRect(origin: CGPoint(), size: self.previewContainerContentView.bounds.size)
        previewContainerContentParentView.addSubview(self.previewContainerContentView)
    }
    
    func update(containerSize: CGSize, transition: ComponentTransition) -> CGSize {
        return self.previewContainerContentView.bounds.size
    }
}
