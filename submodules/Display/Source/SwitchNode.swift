import Foundation
import UIKit
import AsyncDisplayKit

private final class SwitchNodeViewLayer: CALayer {
    override func setNeedsDisplay() {
    }
}

private final class SwitchNodeView: UISwitch {
    // iOS 26 may ignore tintColor on the off track. Draw the themed outline
    // on the switch itself without clipping the thumb or its pressed animation.
    override func layoutSubviews() {
        super.layoutSubviews()
        if #available(iOS 26.0, *) {
            self.layer.cornerRadius = self.bounds.height * 0.5
            self.layer.borderWidth = self.isOn ? 0.0 : 1.0
            self.layer.borderColor = self.tintColor.cgColor
        }
    }

    override class var layerClass: AnyClass {
        if #available(iOS 26.0, *) {
            return super.layerClass
        } else {
            return SwitchNodeViewLayer.self
        }
    }
}

open class SwitchNode: ASDisplayNode {
    public var valueUpdated: ((Bool) -> Void)?
    
    public var frameColor = UIColor(rgb: 0xe0e0e0) {
        didSet {
            if self.isNodeLoaded {
                if oldValue != self.frameColor {
                    (self.view as! UISwitch).tintColor = self.frameColor
                    self.view.setNeedsLayout()
                }
            }
        }
    }
    public var handleColor = UIColor(rgb: 0xffffff) {
        didSet {
            self.updateHandleColor()
        }
    }
    public var contentColor = UIColor(rgb: 0x42d451) {
        didSet {
            if self.isNodeLoaded {
                if oldValue != self.contentColor {
                    (self.view as! UISwitch).onTintColor = self.contentColor
                }
            }
        }
    }
    
    private var _isOn: Bool = false
    public var isOn: Bool {
        get {
            return self._isOn
        } set(value) {
            if (value != self._isOn) {
                self._isOn = value
                if self.isNodeLoaded {
                    self.updateHandleColor()
                    (self.view as! UISwitch).setOn(value, animated: false)
                }
            }
        }
    }
    
    override public init() {
        super.init()
        
        self.setViewBlock({
            return SwitchNodeView()
        })
    }
    
    override open func didLoad() {
        super.didLoad()
        
        self.view.isAccessibilityElement = false
        
        (self.view as! UISwitch).backgroundColor = self.backgroundColor
        (self.view as! UISwitch).tintColor = self.frameColor
        (self.view as! UISwitch).onTintColor = self.contentColor
        
        self.updateHandleColor()
        (self.view as! UISwitch).setOn(self._isOn, animated: false)
        
        (self.view as! UISwitch).addTarget(self, action: #selector(switchValueChanged(_:)), for: .valueChanged)
    }
    
    public func setOn(_ value: Bool, animated: Bool) {
        self._isOn = value
        if self.isNodeLoaded {
            self.updateHandleColor()
            (self.view as! UISwitch).setOn(value, animated: animated)
        }
    }
    
    override open func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        if #available(iOS 26.0, *) {
            return CGSize(width: 63.0, height: 28.0)
        } else {
            return CGSize(width: 51.0, height: 31.0)
        }
    }
    
    private func updateHandleColor() {
        if self.isNodeLoaded {
            // The dark on-accent thumb is legible on Graphite's yellow ON track. OFF keeps the
            // system thumb, so a dark thumb does not disappear against the dark disabled track.
            (self.view as! UISwitch).thumbTintColor = self._isOn ? self.handleColor : nil
            self.view.setNeedsLayout()
        }
    }

    @objc func switchValueChanged(_ view: UISwitch) {
        self._isOn = view.isOn
        self.updateHandleColor()
        self.valueUpdated?(view.isOn)
    }
}
