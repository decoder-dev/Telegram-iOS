import Foundation
public typealias CMTimeScale=Int32
public struct CMTime:Comparable{
 public var value:Int64; public var timescale:Int32
 public init(value:Int64,timescale:Int32){self.value=value;self.timescale=timescale}
 public var isNumeric:Bool {timescale>0}; public var seconds:Double{Double(value)/Double(timescale)}
 public static let zero = CMTime(value:0,timescale:1)
 public static func <(l:Self,r:Self)->Bool{l.value*Int64(r.timescale)<r.value*Int64(l.timescale)}
 public static func ==(l:Self,r:Self)->Bool{l.value*Int64(r.timescale)==r.value*Int64(l.timescale)}
}
