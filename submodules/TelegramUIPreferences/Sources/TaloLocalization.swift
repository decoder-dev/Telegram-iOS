import Foundation

public func taloLocalize(sample: String, arValue: String, enValue: String, ruValue: String? = nil) -> String {
    let language = sample.lowercased()
    if language.hasPrefix("ar") { return arValue }
    if language.hasPrefix("ru"), let ruValue { return ruValue }
    return enValue
}
