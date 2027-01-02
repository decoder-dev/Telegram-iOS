import Foundation

enum PreferencesOperation {
    case update(ValueBoxKey, PreferencesEntry?)
}

private struct CachedEntry {
    let entry: PreferencesEntry?
}

final class PreferencesTable: Table {
    private var cachedEntries: [ValueBoxKey: CachedEntry] = [:]
    private var updatedEntryKeys = Set<ValueBoxKey>()
    
    static func tableSpec(_ id: Int32) -> ValueBoxTable {
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: false)
    }
    
    func enumerateEntries(_ f: (PreferencesEntry) -> Bool) {
        self.valueBox.scan(self.table, values: { _, value in
            return f(PreferencesEntry(data: value.makeData()))
        })
    }
    
    func getFresh(key: ValueBoxKey) -> PreferencesEntry? {
        // The owning write transaction has not flushed its modified entries to the table yet.
        if updatedEntryKeys.contains(key) { return cachedEntries[key]?.entry }
        return valueBox.get(table, key: key).map { PreferencesEntry(data: $0.makeData()) }
    }

    func get(key: ValueBoxKey) -> PreferencesEntry? {
        if let cached = self.cachedEntries[key] {
            return cached.entry
        } else {
            if let value = self.valueBox.get(self.table, key: key) {
                let object = PreferencesEntry(data: value.makeData())
                self.cachedEntries[key] = CachedEntry(entry: object)
                return object
            } else {
                self.cachedEntries[key] = CachedEntry(entry: nil)
                return nil
            }
        }
    }
    
    func getKeysWithPrefix(keyPrefix: ValueBoxKey) -> [ValueBoxKey] {
        var result: [ValueBoxKey] = []
        
        self.valueBox.range(self.table, start: keyPrefix, end: keyPrefix.successor, keys: { key in
            result.append(key)
            return true
        }, limit: 100000)
        
        return result
    }
    
    func set(key: ValueBoxKey, value: PreferencesEntry?, operations: inout [PreferencesOperation]) {
        self.cachedEntries[key] = CachedEntry(entry: value)
        updatedEntryKeys.insert(key)
        operations.append(.update(key, value))
    }
    
    override func clearMemoryCache() {
        // Postbox calls this after detecting another process's committed
        // transaction. Both cached entries and cached misses must be invalidated.
        // Ordinary transactions keep their cache and pending writes are preserved.
        assert(self.updatedEntryKeys.isEmpty)
        if self.updatedEntryKeys.isEmpty {
            self.cachedEntries.removeAll()
        } else {
            self.cachedEntries = self.cachedEntries.filter { self.updatedEntryKeys.contains($0.key) }
        }
    }
    
    override func beforeCommit() {
        if !self.updatedEntryKeys.isEmpty {
            for key in self.updatedEntryKeys {
                if let value = self.cachedEntries[key]?.entry {
                    self.valueBox.set(self.table, key: key, value: ReadBuffer(data: value.data))
                } else {
                    self.valueBox.remove(self.table, key: key, secure: false)
                }
            }
            
            self.updatedEntryKeys.removeAll()
        }
    }
}
