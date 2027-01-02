import Foundation

final class DeviceContactImportInfoTable: Table {
    static func tableSpec(_ id: Int32) -> ValueBoxTable {
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: true)
    }
    
    func get(_ identifier: ValueBoxKey) -> PostboxCoding? {
        if let value = self.valueBox.get(self.table, key: identifier), let object = PostboxDecoder(buffer: value).decodeRootObject() {
            return object
        } else {
            return nil
        }
    }
    
    func set(_ identifier: ValueBoxKey, value: PostboxCoding?) {
        if let value = value {
            let encoder = PostboxEncoder()
            encoder.encodeRootObject(value)
            withExtendedLifetime(encoder, {
                self.valueBox.set(self.table, key: identifier, value: encoder.readBufferNoCopy())
            })
        } else {
            self.valueBox.remove(self.table, key: identifier, secure: false)
        }
    }
    
    func getIdentifiers() -> [ValueBoxKey] {
        var result: [ValueBoxKey] = []
        self.valueBox.scan(self.table, keys: { key in
            result.append(key)
            return true
        })
        return result
    }
    
    func enumerateDeviceContactImportInfoItems(_ f: (ValueBoxKey, PostboxCoding) -> Bool) {
        self.valueBox.scan(self.table, values: { key, value in
            if let object = PostboxDecoder(buffer: value).decodeRootObject() {
                return f(key, object)
            } else {
                return true
            }
        })
    }
}

// Watches only exact candidate keys. A contact-sync transaction may replace or
// delete an alias without any change to the device Contacts store notification.
final class MutableDeviceContactImportInfoView: MutablePostboxView {
    private let identifiers: Set<ValueBoxKey>
    fileprivate var values: [ValueBoxKey: PostboxCoding] = [:]
    init(postbox: PostboxImpl, identifiers: Set<ValueBoxKey>) {
        self.identifiers = identifiers
        for id in identifiers { self.values[id] = postbox.deviceContactImportInfoTable.get(id) }
    }
    func replay(postbox: PostboxImpl, transaction: PostboxTransaction) -> Bool {
        let changed = self.identifiers.intersection(transaction.changedDeviceContactImportIdentifiers)
        for id in changed { self.values[id] = postbox.deviceContactImportInfoTable.get(id) }
        return !changed.isEmpty
    }
    func refreshDueToExternalTransaction(postbox: PostboxImpl) -> Bool {
        for id in self.identifiers { self.values[id] = postbox.deviceContactImportInfoTable.get(id) }
        return true
    }
    func immutableView() -> PostboxView { return DeviceContactImportInfoView(self) }
}
public final class DeviceContactImportInfoView: PostboxView {
    public let values: [ValueBoxKey: PostboxCoding]
    fileprivate init(_ source: MutableDeviceContactImportInfoView) { self.values = source.values }
}
