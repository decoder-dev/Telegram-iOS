import Foundation
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences

public typealias ContactSelectionValue = ([ContactListPeer], ContactListAction, Bool, Int32?, NSAttributedString?, ChatSendMessageActionSheetController.SendParameters?)

public struct TransferredContactProof {
    public let lease: DeviceContactPresentationLease
    public let admission: ContactEnqueueAdmission
    private let selectedCards: [DeviceContactStableId: ArchiveCandidateCard]
    public init(lease: DeviceContactPresentationLease, admission: ContactEnqueueAdmission, selectedCards: [DeviceContactStableId: ArchiveCandidateCard] = [:]) {
        self.lease = lease; self.admission = admission; self.selectedCards = selectedCards
    }

    /// On main, after the separate actual extended Contacts read. This prevents
    /// a newly inserted URL/reference from entering an already-authorized card
    /// before the OS change notification revokes the earlier snapshot.
    public func permitsExtendedData(stableId: DeviceContactStableId, data: DeviceContactExtendedData) -> Bool {
        guard Thread.isMainThread, self.lease.isCurrent, let card = self.selectedCards[stableId] else { return false }
        let basic = data.basicData
        let identity = ArchiveCandidateCardIdentity(givenName: basic.firstName, familyName: basic.lastName, numbers: basic.phoneNumbers.map { $0.value }, labels: basic.phoneNumbers.map { $0.label })
        var urls = Set(data.urls.map { ArchiveCandidateCardURL(label: $0.label, value: $0.value) })
        urls.formUnion(data.socialProfiles.map { ArchiveCandidateCardURL(label: $0.label, value: $0.url, kind: .socialProfile, service: $0.service, username: $0.username) })
        urls.formUnion(data.instantMessagingProfiles.map { ArchiveCandidateCardURL(label: $0.label, value: "", kind: .instantMessage, service: $0.service, username: $0.username) })
        return card.matchesNativeContent(identity: identity, urls: urls) && self.lease.isCurrent
    }
}

public final class ContactSendDestination {
    public let target: ContactMessageDestination
    public let lease: DeviceContactPresentationLease
    public init(target: ContactMessageDestination, current: @escaping () -> Bool) {
        self.target = target
        // Local screen transitions revoke this marker synchronously. Only the
        // marker, never a UIKit closure, may be read from the writer queue.
        self.lease = DeviceContactPresentationLease(valid: current, sourceValid: { true })
    }
}

public struct ValidatedContactSelection {
    public let value: ContactSelectionValue
    public let proof: TransferredContactProof
    private let boundLease: DeviceContactPresentationLease?
    private let boundAdmission: ContactEnqueueAdmission?
    public var lease: DeviceContactPresentationLease { self.boundLease ?? self.proof.lease }
    public var admission: ContactEnqueueAdmission { self.boundAdmission ?? self.proof.admission }
    public init(value: ContactSelectionValue, proof: TransferredContactProof) {
        self.value = value; self.proof = proof; self.boundLease = nil; self.boundAdmission = nil
    }
    private init(_ original: Self, lease: DeviceContactPresentationLease, admission: ContactEnqueueAdmission) {
        self.value = original.value; self.proof = original.proof; self.boundLease = lease; self.boundAdmission = admission
    }
    public func sending(to intent: ContactSendDestination) -> Self? {
        guard let destination = intent.lease.captureSourceValidation(),
              let joint = self.lease.derived(alsoValid: { intent.lease.isCurrent }, sourceValid: destination),
              intent.lease.ownDerived(joint), let source = joint.captureSourceValidation(),
              let admission = self.admission.bound(to: intent.target, source: source) else { return nil }
        return Self(self, lease: joint, admission: admission)
    }
}

public protocol ContactSelectionCustomEnqueuing: AnyObject {
    var contactDestination: (peer: EnginePeer.Id, thread: Int64?) { get }
    func enqueueConfirmedContact(messages: [EnqueueMessage], admission: ContactEnqueueAdmission)
}

public protocol ContactSelectionController: ViewController {
    var validatedResult: Signal<ValidatedContactSelection?, NoError> { get }
    var result: Signal<([ContactListPeer], ContactListAction, Bool, Int32?, NSAttributedString?, ChatSendMessageActionSheetController.SendParameters?)?, NoError> { get }
    var displayProgress: Bool { get set }
    var dismissed: (() -> Void)? { get set }
    var presentScheduleTimePicker: (@escaping (Int32, Int32?, Bool) -> Void) -> Void { get set }
    
    func dismissSearch()
}

public enum ContactSelectionControllerMode {
    case generic
    case starsGifting(birthdays: [EnginePeer.Id: TelegramBirthday]?, hasActions: Bool, showSelf: Bool, selfSubtitle: String?)
}

public struct ContactListAdditionalOption: Equatable {
    public enum Style: Equatable {
        case accent
        case generic
    }
    
    public let title: String
    public let subtitle: String?
    public let icon: ContactListActionItemIcon
    public let style: Style
    public let action: () -> Void
    public let clearHighlightAutomatically: Bool
    
    public init(title: String, subtitle: String? = nil, icon: ContactListActionItemIcon, style: Style = .accent, action: @escaping () -> Void, clearHighlightAutomatically: Bool = false) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.style = style
        self.action = action
        self.clearHighlightAutomatically = clearHighlightAutomatically
    }
    
    public static func ==(lhs: ContactListAdditionalOption, rhs: ContactListAdditionalOption) -> Bool {
        return lhs.title == rhs.title && lhs.subtitle == rhs.subtitle && lhs.icon == rhs.icon && lhs.style == rhs.style
    }
}

public enum ContactListPeerId: Hashable {
    case peer(EnginePeer.Id)
    case deviceContact(DeviceContactStableId)
}

public enum ContactListAction: Equatable {
    case generic
    case voiceCall
    case videoCall
    case more
}

public enum ContactListPeer: Equatable {
    case peer(peer: EnginePeer, isGlobal: Bool, participantCount: Int32?)
    case deviceContact(DeviceContactStableId, DeviceContactBasicData)

    public var id: ContactListPeerId {
        switch self {
        case let .peer(peer, _, _):
            return .peer(peer.id)
        case let .deviceContact(id, _):
            return .deviceContact(id)
        }
    }

    public var indexName: EnginePeer.IndexName {
        switch self {
        case let .peer(peer, _, _):
            return peer.indexName
        case let .deviceContact(_, contact):
            return .personName(first: contact.firstName, last: contact.lastName, addressNames: [], phoneNumber: "")
        }
    }

    public static func ==(lhs: ContactListPeer, rhs: ContactListPeer) -> Bool {
        switch lhs {
        case let .peer(lhsPeer, lhsIsGlobal, lhsParticipantCount):
            if case let .peer(rhsPeer, rhsIsGlobal, rhsParticipantCount) = rhs, lhsPeer == rhsPeer, lhsIsGlobal == rhsIsGlobal, lhsParticipantCount == rhsParticipantCount {
                return true
            } else {
                return false
            }
        case let .deviceContact(id, contact):
            if case .deviceContact(id, contact) = rhs {
                return true
            } else {
                return false
            }
        }
    }
}

public final class ContactSelectionControllerParams {
    public enum MultipleSelectionMode {
        case disabled
        case possible
        case always
    }
    
    public enum Style {
        case glass
        case legacy
    }
    
    public let context: AccountContext
    public let style: Style
    public let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?
    public let mode: ContactSelectionControllerMode
    public let autoDismiss: Bool
    public let title: (PresentationStrings) -> String
    public let options: Signal<[ContactListAdditionalOption], NoError>
    public let displayDeviceContacts: Bool
    public let displayCallIcons: Bool
    public let multipleSelection: MultipleSelectionMode
    public let requirePhoneNumbers: Bool
    public let allowChannelsInSearch: Bool
    public let confirmation: (ContactListPeer) -> Signal<Bool, NoError>
    public let isPeerEnabled: (ContactListPeer) -> Bool
    public let openProfile: ((EnginePeer) -> Void)?
    public let sendMessage: ((EnginePeer) -> Void)?
    
    public init(
        context: AccountContext,
        style: Style = .legacy,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil,
        mode: ContactSelectionControllerMode = .generic,
        autoDismiss: Bool = true,
        title: @escaping (PresentationStrings) -> String,
        options: Signal<[ContactListAdditionalOption], NoError> = .single([]),
        displayDeviceContacts: Bool = false,
        displayCallIcons: Bool = false,
        multipleSelection: MultipleSelectionMode = .disabled,
        requirePhoneNumbers: Bool = false,
        allowChannelsInSearch: Bool = false,
        confirmation: @escaping (ContactListPeer) -> Signal<Bool, NoError> = { _ in .single(true) },
        isPeerEnabled: @escaping (ContactListPeer) -> Bool = { _ in true },
        openProfile: ((EnginePeer) -> Void)? = nil,
        sendMessage: ((EnginePeer) -> Void)? = nil
    ) {
        self.context = context
        self.style = style
        self.updatedPresentationData = updatedPresentationData
        self.mode = mode
        self.autoDismiss = autoDismiss
        self.title = title
        self.options = options
        self.displayDeviceContacts = displayDeviceContacts
        self.displayCallIcons = displayCallIcons
        self.multipleSelection = multipleSelection
        self.requirePhoneNumbers = requirePhoneNumbers
        self.allowChannelsInSearch = allowChannelsInSearch
        self.confirmation = confirmation
        self.isPeerEnabled = isPeerEnabled
        self.openProfile = openProfile
        self.sendMessage = sendMessage
    }
}
