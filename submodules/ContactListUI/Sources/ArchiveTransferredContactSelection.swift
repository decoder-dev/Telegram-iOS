import Foundation
import SwiftSignalKit
import AccountContext
import TelegramCore
import TelegramUIPreferences

/// A user's explicit selection, not a permission to enumerate a whole list.
/// The source rows must still be rendered at handoff. Thereafter only these
/// IDs, their native card mappings and the account's lock policy are retained.
final class ArchiveTransferredContactSelection {
    private struct Inputs {
        let peerIds: Set<EnginePeer.Id>
        let cards: [DeviceContactStableId: ArchiveCandidateCard]
        init?(_ selected: [ContactListPeer], renderedCard: (String) -> ArchiveCandidateCard?) {
            guard !selected.isEmpty, Set(selected.map { $0.id }).count == selected.count else { return nil }
            var peerIds = Set<EnginePeer.Id>()
            var cards: [DeviceContactStableId: ArchiveCandidateCard] = [:]
            for contact in selected {
                switch contact {
                case let .peer(peer, _, _):
                    peerIds.insert(peer.id)
                    if case let .secretChat(secret) = peer { peerIds.insert(secret.regularPeerId) }
                case let .deviceContact(id, data):
                    let identity = ArchiveCandidateCardIdentity(givenName: data.firstName, familyName: data.lastName, numbers: data.phoneNumbers.map { $0.value }, labels: data.phoneNumbers.map { $0.label })
                    guard let card = renderedCard(id), !card.ambiguousIdentity, card.identity == identity, card.nativeURLs != nil else { return nil }
                    cards[id] = card
                    peerIds.formUnion(card.peerIds)
                }
            }
            self.peerIds = peerIds
            self.cards = cards
        }
        func projected(_ evidence: ArchiveCandidateCardEvidence) -> (Set<EnginePeer.Id>, ArchiveCandidateCardEvidence)? {
            guard !self.cards.isEmpty else { return (self.peerIds, .noCandidates) }
            guard let fresh = evidence.cards, let stamp = evidence.stamp, stamp.isCurrent,
                  Set(fresh.keys) == Set(self.cards.keys) else { return nil }
            var cards = fresh, ids = self.peerIds
            for (id, original) in self.cards {
                guard var card = fresh[id], !card.ambiguousIdentity, let identity = card.identity, let urls = card.nativeURLs, original.matchesNativeContent(identity: identity, urls: urls) else { return nil }
                // The originating search may have learned a phone -> peer association
                // from a remote result that isn't in the address book import index.
                card.peerIds.formUnion(original.peerIds)
                card.unresolvedTelegramURL = card.unresolvedTelegramURL || original.unresolvedTelegramURL
                card.unresolvedPhone = card.unresolvedPhone || original.unresolvedPhone
                cards[id] = card
                ids.formUnion(card.peerIds)
            }
            return (ids, ArchiveCandidateCardEvidence(cards: cards, stamp: stamp))
        }
    }
    private let gate: ArchiveCandidateListGate
    private let device = ArchiveDeviceCandidateLookup()
    private let observations = MetaDisposable()
    private let admission = MetaDisposable()
    private var first: ((TransferredContactProof) -> Void)?
    private var origin: (() -> Bool)?
    private weak var issued: DeviceContactPresentationLease?
    private var handedOff = false

    private init(context: AccountContext) { self.gate = ArchiveCandidateListGate(engine: context.engine) }
    deinit { self.observations.dispose(); self.admission.dispose() }

    static func capture(context: AccountContext, selected: [ContactListPeer], renderedCard: (String) -> ArchiveCandidateCard?, origin: @escaping () -> Bool) -> Signal<TransferredContactProof, NoError> {
        guard origin(), let inputs = Inputs(selected, renderedCard: renderedCard) else { return .complete() }
        return Signal { subscriber in
            let transfer = ArchiveTransferredContactSelection(context: context)
            transfer.origin = origin
            transfer.first = { lease in subscriber.putNext(lease); subscriber.putCompletion() }
            transfer.start(context: context, inputs: inputs)
            return ActionDisposable {
                // The issued lease keeps its own monitors alive; disposing the
                // picker subscription must not revoke an already confirmed send.
                Queue.mainQueue().async { transfer.cancelPending() }
            }
        }
    }
    private func cancelPending() {
        self.first = nil; self.origin = nil
        if !self.handedOff { self.observations.dispose(); self.admission.dispose() }
    }

    private func start(context: AccountContext, inputs: Inputs) {
        self.gate.setCovered = { [weak self] covered in if covered { self?.issued?.revoke() } }
        self.gate.start()
        self.observations.set((self.device.observe(context: context, ids: Set(inputs.cards.keys)) |> deliverOnMainQueue).start(next: { [weak self] evidence in
            guard let self else { return }
            guard let (ids, evidence) = inputs.projected(evidence) else {
                self.admission.set(nil); self.gate.beginReplacement()
                return
            }
            self.admission.set((self.gate.decisions(for: ids, cardEvidence: evidence) |> deliverOnMainQueue).start(next: { [weak self] receipt in
                guard let self, !self.handedOff, let origin = self.origin, let ready = self.first else { return }
                // A confirmed hidden identity or invalid issuing surface is terminal:
                // unlocking later cannot execute an old tap. Missing initial native
                // import data may still resolve while that original surface is live.
                guard origin(), ids.isDisjoint(with: receipt.hidden) else { self.cancelPending(); return }
                guard let source = self.gate.sourceValidation(receipt) else { return }
                var permits: [() -> Bool] = []
                if !ids.isEmpty {
                    guard let check = self.gate.confirmedAction(receipt, peers: ids) else { return }
                    permits.append(check)
                }
                for id in inputs.cards.keys {
                    guard let check = self.gate.confirmedDeviceAction(receipt, cardId: id) else { return }
                    permits.append(check)
                }
                guard !permits.isEmpty, source(), permits.allSatisfy({ $0() }), origin() else { return }
                let retainedSource = { [self] in withExtendedLifetime(self) { source() } }
                let lease = DeviceContactPresentationLease(valid: { [self] in
                    withExtendedLifetime(self) { permits.allSatisfy { $0() } }
                }, sourceValid: retainedSource)
                guard let write = lease.captureSourceValidation(), origin() else { return }
                let admission = archiveContactEnqueueAdmission(accountId: context.account.id.int64, accountPeerId: context.account.peerId, peerIds: ids, cards: Array(evidence.cards?.values ?? [:].values), source: write)
                self.handedOff = true; self.issued = lease
                self.first = nil; self.origin = nil
                ready(TransferredContactProof(lease: lease, admission: admission, selectedCards: evidence.cards ?? [:]))
            }))
        }))
    }
}
