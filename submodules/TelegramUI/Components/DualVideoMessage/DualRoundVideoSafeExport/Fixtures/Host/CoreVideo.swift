import Foundation
public struct CVPixelBufferLockFlags:OptionSet { public let rawValue:UInt32; public init(rawValue:UInt32){self.rawValue=rawValue}; public static let readOnly=Self(rawValue:1) }
public final class CVPixelBuffer {
 public let width:Int,height:Int,pitch:Int,data:UnsafeMutableRawPointer; var locks=0
 public init(_ w:Int,_ h:Int){width=w;height=h;pitch=w*4+32;data = .allocate(byteCount:pitch*h,alignment:16); data.initializeMemory(as:UInt8.self,repeating:0xfe,count:pitch*h)}
 deinit {precondition(locks==0);data.deallocate()}
}
public let kCVPixelFormatType_32BGRA:UInt32=1111970369, kCVReturnSuccess:Int32=0
public func CVPixelBufferGetPixelFormatType(_ b:CVPixelBuffer)->UInt32{kCVPixelFormatType_32BGRA}
public func CVPixelBufferGetWidth(_ b:CVPixelBuffer)->Int{b.width}
public func CVPixelBufferGetHeight(_ b:CVPixelBuffer)->Int{b.height}
public func CVPixelBufferGetBytesPerRow(_ b:CVPixelBuffer)->Int{b.pitch}
public func CVPixelBufferGetBaseAddress(_ b:CVPixelBuffer)->UnsafeMutableRawPointer?{precondition(b.locks>0);return b.data}
@discardableResult public func CVPixelBufferLockBaseAddress(_ b:CVPixelBuffer,_ f:CVPixelBufferLockFlags)->Int32{b.locks+=1;return 0}
@discardableResult public func CVPixelBufferUnlockBaseAddress(_ b:CVPixelBuffer,_ f:CVPixelBufferLockFlags)->Int32{b.locks-=1;precondition(b.locks>=0);return 0}
