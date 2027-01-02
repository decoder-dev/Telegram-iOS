import Postbox

// A raw packed Postbox CloudUser ID has three zero namespace bits and at most
// 56 user-ID bits. Reject malformed data before the asserting PeerId initializer.
private func validImportedCloudUserId(_ packed: Int64) -> Bool {
    guard packed > 0 else { return false }
    let value = UInt64(packed)
    return ((value >> 32) & 7) == 0 && (value >> 59) == 0
}

public enum TelegramDeviceContactImportedData: PostboxCoding {
    case imported(data: ImportableDeviceContactData, importedByCount: Int32, peerId: PeerId?)
    case retryLater
    
    public init(decoder: PostboxDecoder) {
        guard let tag = decoder.decodeOptionalInt32ForKey("_t") else { self = .retryLater; return }
        switch tag {
            case 0:
            guard let data = decoder.decodeObjectForKey("d", decoder: { ImportableDeviceContactData(decoder: $0) }) as? ImportableDeviceContactData else {
                self = .retryLater
                return
            }
            let packed = decoder.decodeOptionalInt64ForKey("pid")
            if let packed, !validImportedCloudUserId(packed) { self = .retryLater; return }
            self = .imported(data: data, importedByCount: decoder.decodeInt32ForKey("c", orElse: 0), peerId: packed.map(PeerId.init))
            case 1:
                self = .retryLater
            default:
                self = .retryLater
        }
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        switch self {
            case let .imported(data, importedByCount, peerId):
                encoder.encodeInt32(0, forKey: "_t")
                encoder.encodeObject(data, forKey: "d")
                encoder.encodeInt32(importedByCount, forKey: "c")
                if let peerId = peerId {
                    encoder.encodeInt64(peerId.toInt64(), forKey: "pid")
                } else {
                    encoder.encodeNil(forKey: "pid")
                }
            case .retryLater:
                encoder.encodeInt32(1, forKey: "_t")
        }
    }
}
