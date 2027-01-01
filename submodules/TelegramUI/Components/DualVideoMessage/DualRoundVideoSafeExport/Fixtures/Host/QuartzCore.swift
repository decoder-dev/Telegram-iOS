@_exported import Foundation
import CoreGraphics
public func CACurrentMediaTime()->Double {ProcessInfo.processInfo.systemUptime}
public struct CATransform3D {public var m11,m22,m44:CGFloat; public var m12,m14,m21,m24,m41,m42,m34:CGFloat}
public let CATransform3DIdentity = CATransform3D(m11:1,m22:1,m44:1,m12:0,m14:0,m21:0,m24:0,m41:0,m42:0,m34:0)
public func CATransform3DMakeAffineTransform(_ x:CGAffineTransform)->CATransform3D{fatalError("not invoked")}
public func CATransform3DRotate(_ t:CATransform3D,_ a:CGFloat,_ x:CGFloat,_ y:CGFloat,_ z:CGFloat)->CATransform3D{fatalError("not invoked")}
public func CATransform3DScale(_ t:CATransform3D,_ x:CGFloat,_ y:CGFloat,_ z:CGFloat)->CATransform3D{fatalError("not invoked")}
