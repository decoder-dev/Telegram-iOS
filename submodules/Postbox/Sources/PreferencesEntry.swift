import Foundation

public final class CodableEntry: Equatable {
    public let data: Data

    public init(data: Data) {
        self.data = data
    }

    public init?<T: Encodable>(_ value: T) {
        let encoder = PostboxEncoder()
        encoder.encode(value, forKey: "_")
        self.data = encoder.makeData()
    }

    public init(legacyValue: PostboxCoding) {
        let encoder = PostboxEncoder()
        encoder.encodeRootObject(legacyValue)
        self.data = encoder.makeData()
    }

    public func get<T: Decodable>(_ type: T.Type) -> T? {
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: self.data))
        return decoder.decode(T.self, forKey: "_")
    }

    public func getLegacy<T: PostboxCoding>(_ type: T.Type) -> T? {
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: self.data))
        let object = decoder.decodeRootObject()
        if let object = object as? T {
            return object
        } else {
            return nil
        }
    }

    public func getLegacy() -> PostboxCoding? {
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: self.data))
        let object = decoder.decodeRootObject()
        if let object = object {
            return object
        } else {
            return nil
        }
    }

    public static func ==(lhs: CodableEntry, rhs: CodableEntry) -> Bool {
        return lhs.data == rhs.data
    }
}

public final class PreferencesEntry: Equatable {
    public let data: Data

    public init(data: Data) {
        self.data = data
    }

    public init?<T: Encodable>(_ value: T?) {
        guard let value = value else {
            return nil
        }
        let encoder = PostboxEncoder()
        encoder.encode(value, forKey: "_")
        self.data = encoder.makeData()
    }

    public func get<T: Decodable>(_ type: T.Type) -> T? {
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: self.data))
        let result = decoder.decode(T.self, forKey: "_")
        //assert(result != nil)
        return result
    }

    public static func ==(lhs: PreferencesEntry, rhs: PreferencesEntry) -> Bool {
        return lhs.data == rhs.data
    }
}

public extension PreferencesEntry {

    /// Reads a record consisting solely of the named, packed Int64 arrays.
    /// Used for privacy decisions that must distinguish an empty list from an
    /// absent, unreadable or differently typed field. Ordinary Codable reads
    /// and their backward-compatibility behavior are intentionally unchanged.
    func strictInt64ArrayFields(named keys: Set<String>, maximumCount: Int) -> [String: [Int64]]? {
        guard !keys.isEmpty, maximumCount >= 0 else { return nil }
        return self.data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> [String: [Int64]]? in
            var offset = 0
            func read<T: FixedWidthInteger>(_: T.Type) -> T? {
                let size = MemoryLayout<T>.size
                guard size <= bytes.count - offset else { return nil }
                var value: T = 0
                for i in 0 ..< size {
                    value |= T(truncatingIfNeeded: bytes[offset + i]) << (i * 8)
                }
                offset += size
                return value
            }
            func readKey() -> String? {
                guard let size = read(Int8.self), size > 0, Int(size) <= bytes.count - offset else { return nil }
                let end = offset + Int(size)
                defer { offset = end }
                return String(bytes: bytes[offset ..< end], encoding: .utf8)
            }
            // PostboxEncoder.encode(_:forKey:) writes key, tag, object type hash,
            // byte length, then keyed fields. Never ask a mismatched object for
            // an unkeyed Codable container. Require consumption of the full record.
            guard readKey() == "_", read(Int8.self) == ValueType.Object.rawValue,
                  read(Int32.self) != nil, let length = read(Int32.self),
                  Int(length) == bytes.count - offset else { return nil }

            var fields: [String: [Int64]] = [:]
            while offset < bytes.count {
                guard let key = readKey(), keys.contains(key), fields[key] == nil,
                      let tag = read(Int8.self), let count = read(Int32.self),
                      count >= 0, Int(count) <= maximumCount else { return nil }
                // The adapted encoder uses Int32Array(0) for every empty array.
                guard tag == ValueType.Int64Array.rawValue || (tag == ValueType.Int32Array.rawValue && count == 0),
                      Int(count) <= (bytes.count - offset) / 8 else { return nil }
                var values: [Int64] = []
                values.reserveCapacity(Int(count))
                for _ in 0 ..< Int(count) {
                    guard let value = read(Int64.self) else { return nil }
                    values.append(value)
                }
                fields[key] = values
            }
            return fields.count == keys.count ? fields : nil
        }
    }

    var relatedResources: [MediaResourceId] {
        return []
    }
}
