@_exported import Foundation
public struct CGAffineTransform {
 public var a,b,c,d,tx,ty:CGFloat
 public init(a:CGFloat,b:CGFloat,c:CGFloat,d:CGFloat,tx:CGFloat,ty:CGFloat){self.a=a;self.b=b;self.c=c;self.d=d;self.tx=tx;self.ty=ty}
 public func inverted()->Self{let v=a*d-b*c;return Self(a:d/v,b:-b/v,c:-c/v,d:a/v,tx:(c*ty-d*tx)/v,ty:(b*tx-a*ty)/v)}
}
extension CGPoint{ public func applying(_ v:CGAffineTransform)->Self{Self(x:v.a*x+v.c*y+v.tx,y:v.b*x+v.d*y+v.ty)} }
open class CGPath{}
open class CGMutablePath: CGPath{ public override init(){}; public func addLines(between:[CGPoint]){}; public func closeSubpath(){} }
