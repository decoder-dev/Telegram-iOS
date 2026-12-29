import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit

private let animationSpeed: TimeInterval = 50.0
private let animationDelay: TimeInterval = 2.5
private let spacing: CGFloat = 20.0

public final class MarqueeComponent: Component {
    let attributedText: NSAttributedString
    let maxWidth: CGFloat?
    
    public init(
        attributedText: NSAttributedString,
        maxWidth: CGFloat? = nil
    ) {
        self.attributedText = attributedText
        self.maxWidth = maxWidth
    }

    public static func ==(lhs: MarqueeComponent, rhs: MarqueeComponent) -> Bool {
        if lhs.attributedText != rhs.attributedText {
            return false
        }
        if lhs.maxWidth != rhs.maxWidth {
            return false
        }
        return true
    }
    
    public static let innerPadding: CGFloat = 16.0
    
    private final class MeasureState: Equatable {
        let attributedText: NSAttributedString
        let availableSize: CGSize
        let size: CGSize
        var visibleSize: CGSize {
            return CGSize(width: min(size.width, availableSize.width), height: size.height)
        }
        
        init(attributedText: NSAttributedString, availableSize: CGSize, size: CGSize) {
            self.attributedText = attributedText
            self.availableSize = availableSize
            self.size = size
        }

        static func ==(lhs: MeasureState, rhs: MeasureState) -> Bool {
            if !lhs.attributedText.isEqual(rhs.attributedText) {
                return false
            }
            if lhs.availableSize != rhs.availableSize {
                return false
            }
            if lhs.size != rhs.size {
                return false
            }
            return true
        }
    }
    
    public final class View: UIView {
        private var measureState: MeasureState?
        private let containerLayer = SimpleLayer()
        private let textLayer = SimpleLayer()
        private let duplicateTextLayer = SimpleLayer()
        private let maskContainerLayer = SimpleLayer()
        private let gradientMaskLayer = SimpleGradientLayer()
        private let solidEdgeMaskLayer = SimpleLayer()
        private var isAnimating = false
        private var isOverflowing = false
        private var animationGeneration = 0
        private let staticLabel = UILabel()

        override public func didMoveToWindow() {
            super.didMoveToWindow()
            self.refreshMotion()
        }

        @objc private func refreshMotion() {
            let stationary = self.isOverflowing && (UIAccessibility.isReduceMotionEnabled || UIAccessibility.isVoiceOverRunning)
            self.staticLabel.isHidden = !stationary
            self.containerLayer.isHidden = stationary
            if self.window != nil && self.isOverflowing && !stationary {
                self.layer.mask = self.maskContainerLayer
                self.startAnimation()
            } else {
                self.stopAnimation()
                self.layer.mask = nil
            }
        }
        
        private var component: MarqueeComponent?
                
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.clipsToBounds = true
            self.staticLabel.isAccessibilityElement = false
            self.staticLabel.isHidden = true
            self.addSubview(self.staticLabel)
            NotificationCenter.default.addObserver(self, selector: #selector(self.refreshMotion), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(self.refreshMotion), name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
            self.containerLayer.masksToBounds = true
            self.layer.addSublayer(self.containerLayer)
            
            self.containerLayer.addSublayer(self.textLayer)
            self.containerLayer.addSublayer(self.duplicateTextLayer)
            
            self.maskContainerLayer.addSublayer(self.gradientMaskLayer)
            self.maskContainerLayer.addSublayer(self.solidEdgeMaskLayer)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
                
        public func update(component: MarqueeComponent, availableSize: CGSize) -> CGSize {
            self.component = component
            
            var availableSize = availableSize
            if let maxWidth = component.maxWidth {
                availableSize.width = min(availableSize.width, maxWidth)
            }
            
            availableSize.width = max(0.0, availableSize.width)
            let attributedText = component.attributedText
            if let measureState = self.measureState {
                if measureState.attributedText.isEqual(to: attributedText) && measureState.availableSize == availableSize {
                    return measureState.visibleSize
                }
            }
            
            var boundingRect = attributedText.boundingRect(with: CGSize(width: 10000, height: availableSize.height), options: .usesLineFragmentOrigin, context: nil)
            boundingRect.size.width = ceil(boundingRect.size.width)
            boundingRect.size.height = ceil(boundingRect.size.height)
            
            let measureState = MeasureState(attributedText: attributedText, availableSize: availableSize, size: boundingRect.size)
            self.measureState = measureState
            
            self.containerLayer.frame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: measureState.size.width + innerPadding * 2.0, height: measureState.size.height))
            
            self.stopAnimation()
            self.isOverflowing = boundingRect.width > availableSize.width && availableSize.width > 0.0
            self.staticLabel.attributedText = attributedText
            self.staticLabel.lineBreakMode = .byTruncatingTail
            self.staticLabel.frame = CGRect(origin: .zero, size: measureState.visibleSize)
            guard measureState.visibleSize.width > 0, measureState.visibleSize.height > 0 else {
                self.textLayer.contents = nil
                self.duplicateTextLayer.contents = nil
                self.refreshMotion()
                return measureState.visibleSize
            }
            
            let renderer = UIGraphicsImageRenderer(bounds: CGRect(origin: CGPoint(), size: measureState.size))
            let image = renderer.image { context in
                UIGraphicsPushContext(context.cgContext)
                measureState.attributedText.draw(at: CGPoint())
                UIGraphicsPopContext()
            }
            
            if self.isOverflowing {
                self.setupMarqueeTextLayers(textImage: image.cgImage!, textWidth: boundingRect.width, containerWidth: availableSize.width)
                self.setupGradientMask(size: CGSize(width: availableSize.width, height: boundingRect.height))
            } else {
                self.stopAnimation()
                self.textLayer.frame = CGRect(origin: .zero, size: boundingRect.size)
                self.textLayer.contents = image.cgImage
                self.duplicateTextLayer.frame = .zero
                self.duplicateTextLayer.contents = nil
                self.layer.mask = nil
            }
            
            self.refreshMotion()
            return measureState.visibleSize
        }
        
        private func setupMarqueeTextLayers(textImage: CGImage, textWidth: CGFloat, containerWidth: CGFloat) {
            self.textLayer.frame = CGRect(x: 0.0, y: 0, width: textWidth, height: self.containerLayer.bounds.height)
            self.textLayer.contents = textImage
            
            self.duplicateTextLayer.frame = CGRect(x: textWidth + spacing, y: 0, width: textWidth, height: self.containerLayer.bounds.height)
            self.duplicateTextLayer.contents = textImage
            
            self.containerLayer.frame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: textWidth * 2.0 + spacing, height: self.containerLayer.bounds.height))
        }
        
        private func setupGradientMask(size: CGSize) {
            let edgePercentage = min(0.45, innerPadding / size.width)
                        
            self.maskContainerLayer.frame = CGRect(origin: .zero, size: size)
            
            self.solidEdgeMaskLayer.frame = CGRect(origin: .zero, size: CGSize(width: innerPadding, height: size.height))
            self.solidEdgeMaskLayer.backgroundColor = UIColor.black.cgColor
            
            self.gradientMaskLayer.frame = CGRect(origin: .zero, size: size)
            self.gradientMaskLayer.colors = [
                UIColor.clear.cgColor,
                UIColor.clear.cgColor,
                UIColor.black.cgColor,
                UIColor.black.cgColor,
                UIColor.clear.cgColor,
                UIColor.clear.cgColor,
            ]
            self.gradientMaskLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
            self.gradientMaskLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
            self.gradientMaskLayer.locations = [
                0.0,
                NSNumber(value: edgePercentage * 0.1),
                NSNumber(value: edgePercentage),
                NSNumber(value: 1.0 - edgePercentage),
                NSNumber(value: 1.0 - edgePercentage * 0.1),
                1.0
            ]
  
            self.layer.mask = self.maskContainerLayer
        }
        
        private func startAnimation() {
            guard !self.isAnimating else {
                return
            }
            self.isAnimating = true

            self.containerLayer.removeAllAnimations()
            
            let distance = self.textLayer.frame.width + spacing
            let duration = distance / animationSpeed
            let generation = self.animationGeneration
            Queue.mainQueue().after(animationDelay, { [weak self] in
                guard let self, self.isAnimating, generation == self.animationGeneration else {
                    return
                }
                let values: [NSNumber] = [1.0, 0.0, 0.0, 1.0]
                let keyTimes: [NSNumber] = [0.0, 0.02, 0.98, 1.0]
                self.solidEdgeMaskLayer.animateKeyframes(
                    values: values,
                    keyTimes: keyTimes,
                    duration: duration,
                    keyPath: "opacity"
                )
                self.containerLayer.animateBoundsOriginXAdditive(from: 0.0, to: distance, duration: duration, delay: 0.0, timingFunction: CAMediaTimingFunctionName.linear.rawValue, completion: { [weak self] finished in
                    if let self, finished, generation == self.animationGeneration {
                        self.isAnimating = false
                        self.startAnimation()
                    }
                })
            })
        }
        
        private func stopAnimation() {
            self.animationGeneration += 1
            self.solidEdgeMaskLayer.removeAllAnimations()
            self.containerLayer.removeAllAnimations()
            self.isAnimating = false
        }
    }
        
    public func makeView() -> View {
        return View()
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize)
    }
}
