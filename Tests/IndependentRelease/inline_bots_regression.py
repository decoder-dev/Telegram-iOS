"""Exercise the production ordered-inline-bot store through its transaction boundary."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
source = (ROOT / "submodules/TelegramCore/Sources/TelegramEngine/Peers/RecentPeers.swift").read_text()
# Keep the real store function, not a reimplementation. The database seam below
# checks unique primary keys and captures the actual submitted ordered ratings.
begin = source.index("private func storeRecentlyUsedInlineBots(")
end = source.index("\n}", begin) + 2
production = source[begin:end]
helper = "private func uniqueRankedRecentBots"
if helper in source:
    at = source.index(helper)
    production = source[at:source.index("\n}", at) + 2] + "\n" + production
harness = """
import Foundation
typealias PeerId = Int64
struct AccumulatedPeers {}
struct NoError: Error {}
struct Signal<Value, Failure: Error> {}
struct RecentPeerItem { let rating: Double }
struct RecentPeerItemId {
    let rawValue: PeerId
    init(_ peerId: PeerId) { rawValue = peerId }
}
struct CodableEntry {
    let value: RecentPeerItem
    init?(_ value: RecentPeerItem) { self.value = value }
}
struct OrderedItemListEntry {
    let id: PeerId
    let contents: CodableEntry
}
enum Namespaces { enum OrderedItemList { static let CloudRecentInlineBots = 7 } }
final class Transaction {
    var entries: [OrderedItemListEntry] = []
    var updates = 0
    func replaceOrderedItemListItems(collectionId: Int, items: [OrderedItemListEntry]) {
        precondition(collectionId == Namespaces.OrderedItemList.CloudRecentInlineBots)
        precondition(Set(items.map { $0.id }).count == items.count, "Duplicate ordered inline-bot peer")
        entries = items
    }
}
final class Postbox {
    let storage = Transaction()
    func transaction(_ action: (Transaction) -> Void) -> Signal<Void, NoError> {
        action(storage)
        return Signal()
    }
}
func updatePeers(transaction: Transaction, accountPeerId: PeerId, peers: AccumulatedPeers) {
    precondition(accountPeerId == 777)
    transaction.updates += 1
}
"""
cases = """
func requireRatings(_ input: [(PeerId, Double)], _ expected: [PeerId: Double]) {
    let postbox = Postbox()
    _ = storeRecentlyUsedInlineBots(postbox: postbox, accountPeerId: 777, parsed: (AccumulatedPeers(), input))
    let entries = postbox.storage.entries
    precondition(postbox.storage.updates == 1, "Bot peers were not updated")
    precondition(entries.count == expected.count)
    let ratings = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.contents.value.rating) })
    precondition(ratings == expected, "A peer was lost or lower rating retained")
    let values = entries.map { $0.contents.value.rating }
    precondition(values == values.sorted(by: >), "Bot list lost descending rating order")
}
requireRatings([(11, 1), (22, 4), (11, 9), (33, 2), (22, 3), (44, 7)], [11:9, 22:4, 33:2, 44:7])
requireRatings([(11, 9), (11, 1), (88, 9), (44, 5), (88, 9)], [11:9, 44:5, 88:9])
requireRatings([(Int64(Int32.max) + 123, 5), (Int64(Int32.max) + 124, 2)], [Int64(Int32.max) + 123:5, Int64(Int32.max) + 124:2])
requireRatings([], [:])
print("Inline bot storage: unique IDs, highest rating, descending order, no peer loss")
"""
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(harness + "\n" + production + "\n" + cases)
    out = main.with_name("inline-bots")
    subprocess.run(["swiftc", "-warnings-as-errors", str(main), "-o", str(out)], check=True)
    subprocess.run([str(out)], check=True)
