import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import Contacts
import TelegramUIPreferences
import DeviceAccess
import AccountContext
import PhoneNumberFormat
import ContactsHelper
import AccountContext

// Query the native, unified cards for exactly these stable IDs. nil is pending/failed;
// a missing entry is not accessible; a present empty set is genuinely unlinked.
// A cached peer->card map cannot represent multiple cards sharing the same Telegram URL.
private func archiveCandidateContactBatch(_ ids: Set<String>, current: () -> Bool, read: ([String]) throws -> [(String, ArchiveCandidateCard)]) -> [String: ArchiveCandidateCard]? {
    let input = Array(ids)
    var result: [String: ArchiveCandidateCard] = [:]
    for start in stride(from: 0, to: input.count, by: 48) {
        guard current() else { return nil }
        let chunk = Array(input[start ..< min(input.count, start + 48)])
        let expected = Set(chunk)
        guard let rows = try? read(chunk) else { return nil }
        // Unification can return a new identifier; it cannot authorize the old stable ID.
        for (id, card) in rows where expected.contains(id) {
            if let previous = result[id] {
                if previous.identity != card.identity || previous.nativeURLs != card.nativeURLs { result[id]?.ambiguousIdentity = true }
            } else { result[id] = card }
            result[id, default: ArchiveCandidateCard()].peerIds.formUnion(card.peerIds)
            if card.unresolvedTelegramURL { result[id]?.unresolvedTelegramURL = true }
        }
    }
    return current() ? result : nil
}

/// Recognize common Telegram aliases even when a contact uses an arbitrary localized label.
private func archiveCandidateIsTelegramLink(_ raw: String, label: String?) -> Bool {
    if label?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().contains("telegram") == true { return true }
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.lowercased().hasPrefix("tg:") { return true }
    let url = text.contains("://") ? text : "https://" + String(text.drop(while: { $0 == "/" }))
    guard let bits = URLComponents(string: url), let scheme = bits.scheme?.lowercased(),
          ["http", "https"].contains(scheme), var host = bits.host?.lowercased() else { return false }
    if host.hasSuffix(".") { host.removeLast() }
    if host.hasPrefix("www.") { host.removeFirst(4) }
    return ["t.me", "telegram.me", "telegram.dog"].contains(host)
}

/// Telegram can also be written into Contacts' social or instant-message
/// fields. An unresolved username/service cannot authorize a protected card.
private func archiveCandidateApplyReferences(_ references: Set<ArchiveCandidateCardURL>, to card: inout ArchiveCandidateCard) {
    card.nativeURLs = references
    for reference in references {
        let fields = [reference.value, reference.username]
        var knownLegacyId = false
        for raw in fields {
            if let id = parseAppSpecificContactReference(raw) {
                card.peerIds.insert(id); knownLegacyId = true
            } else if archiveCandidateIsTelegramLink(raw, label: nil) {
                card.unresolvedTelegramURL = true
            }
        }
        let namedTelegram = [reference.label, reference.service].contains { $0.lowercased().contains("telegram") }
        if namedTelegram && (!knownLegacyId || (reference.kind != .url && !reference.username.isEmpty && parseAppSpecificContactReference(reference.username) == nil)) {
            card.unresolvedTelegramURL = true
        }
    }
}

private protocol DeviceContactDataContext {
    func personNameDisplayOrder() -> PresentationPersonNameOrder
    func getExtendedContactData(stableId: DeviceContactStableId) -> DeviceContactExtendedData?
    func appendContactData(_ contactData: DeviceContactExtendedData, to stableId: DeviceContactStableId, admission: DeviceContactAppendAdmission?) -> DeviceContactExtendedData?
    func appendPhoneNumber(_ phoneNumber: DeviceContactPhoneNumberData, to stableId: DeviceContactStableId) -> DeviceContactExtendedData?
    func createContactWithData(_ contactData: DeviceContactExtendedData, stillAllowed: (() -> Bool)?) -> (DeviceContactStableId, DeviceContactExtendedData)?
    func deleteContactWithAppSpecificReference(peerId: EnginePeer.Id)
}

private struct DeviceContactAppendAdmission {
    let expectedIdentity: ArchiveCandidateCardIdentity
    let permittedAliases: Set<EnginePeer.Id>
    let protectedPolicy: Bool
    let stillAllowed: () -> Bool

    /// This executes on the Contacts queue. It never accesses a view controller.
    func permitsCurrentCard(_ card: CNContact, stableId: DeviceContactStableId) -> Bool {
        guard self.stillAllowed(), card.identifier == stableId else { return false }
        let identity = ArchiveCandidateCardIdentity(givenName: card.givenName, familyName: card.familyName, numbers: card.phoneNumbers.map { $0.value.stringValue }, labels: card.phoneNumbers.map { $0.label ?? "" })
        guard identity == self.expectedIdentity else { return false }
        for address in card.urlAddresses {
            let url = address.value as String
            if let id = parseAppSpecificContactReference(url) {
                if !self.permittedAliases.contains(id) { return false }
            } else if self.protectedPolicy && (address.label?.lowercased() == "telegram" || url.lowercased().hasPrefix("tg://") || url.lowercased().hasPrefix("https://t.me/") || url.lowercased().hasPrefix("https://telegram.me/")) {
                return false
            }
        }
        return self.stillAllowed()
    }

    /// The OS can edit or re-unify the card before notification delivery.
    /// Reread the exact retained record, compare the fetched contents and
    /// authorization, then execute synchronously without another queue hop.
    func commitFreshCard(original: CNContact, stableId: DeviceContactStableId, read: () -> CNContact?, perform: () throws -> Void) -> Bool {
        guard self.stillAllowed(), let fresh = read(), self.permitsCurrentCard(fresh, stableId: stableId),
              DeviceContactExtendedData(contact: fresh) == DeviceContactExtendedData(contact: original) else { return false }
        return self.commit(perform)
    }

    /// Final check before the irreversible OS request is submitted.
    func commit(_ perform: () throws -> Void) -> Bool {
        guard self.stillAllowed() else { return false }
        do { try perform(); return true } catch { return false }
    }
}

private func commitScopedContactCreate(stillAllowed: () -> Bool, perform: () throws -> Void) -> Bool {
    guard stillAllowed() else { return false }
    do { try perform(); return true } catch { return false }
}

private final class DeviceContactDataModernContext: DeviceContactDataContext {
    let queue: Queue
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    let store = CNContactStore()
    var updateHandle: NSObjectProtocol?
    var currentContacts: [DeviceContactStableId: DeviceContactBasicData] = [:]
    var currentAppSpecificReferences: [EnginePeer.Id: DeviceContactBasicDataWithReference] = [:]
    
    private var retrieveContactsDisposable: Disposable?
    
    init(queue: Queue, accountManager: AccountManager<TelegramAccountManagerTypes>, updated: @escaping ([DeviceContactStableId: DeviceContactBasicData]) -> Void, appSpecificReferencesUpdated: @escaping ([EnginePeer.Id: DeviceContactBasicDataWithReference]) -> Void) {
        self.queue = queue
        self.accountManager = accountManager
        
        self.retrieveContactsDisposable?.dispose()
        self.retrieveContactsDisposable = (self.retrieveContacts()
        |> deliverOn(self.queue)).startStrict(next: { [weak self] contacts, references in
            guard let self else {
                return
            }
            
            self.currentContacts = contacts
            self.currentAppSpecificReferences = references
            updated(self.currentContacts)
            appSpecificReferencesUpdated(self.currentAppSpecificReferences)
            let handle = NotificationCenter.default.addObserver(forName: NSNotification.Name.CNContactStoreDidChange, object: nil, queue: nil, using: { [weak self] _ in
                queue.async {
                    guard let self else {
                        return
                    }
                    self.retrieveContactsDisposable?.dispose()
                    self.retrieveContactsDisposable = (self.retrieveContacts()
                    |> deliverOn(self.queue)).startStrict(next: { [weak self] contacts, references in
                        guard let self else {
                            return
                        }
                        
                        if self.currentContacts != contacts {
                            self.currentContacts = contacts
                            updated(self.currentContacts)
                        }
                        if self.currentAppSpecificReferences != references {
                            self.currentAppSpecificReferences = references
                            appSpecificReferencesUpdated(self.currentAppSpecificReferences)
                        }
                    })
                }
            })
            self.updateHandle = handle
        })
    }
    
    deinit {
        self.retrieveContactsDisposable?.dispose()
        if let updateHandle = self.updateHandle {
            NotificationCenter.default.removeObserver(updateHandle)
        }
    }
    
    private func retrieveContacts() -> Signal<([DeviceContactStableId: DeviceContactBasicData], [EnginePeer.Id: DeviceContactBasicDataWithReference]), NoError> {
        return self.accountManager.transaction { transaction -> DeviceContactDataState? in
            return transaction.getSharedData(SharedDataKeys.deviceContacts)?.get(DeviceContactDataState.self)
        }
        |> deliverOn(self.queue)
        |> map { currentData -> ([DeviceContactStableId: DeviceContactBasicData], [EnginePeer.Id: DeviceContactBasicDataWithReference]) in
            if let currentData, let stateToken = currentData.stateToken, !sharedDisableDeviceContactDataDiffing {
                final class ChangeVisitor: NSObject, CNChangeHistoryEventVisitor {
                    let onDropEverything: () -> Void
                    let onAdd: (CNContact) -> Void
                    let onUpdate: (CNContact) -> Void
                    let onDelete: (String) -> Void
                    
                    init(onDropEverything: @escaping () -> Void, onAdd: @escaping (CNContact) -> Void, onUpdate: @escaping (CNContact) -> Void, onDelete: @escaping (String) -> Void) {
                        self.onDropEverything = onDropEverything
                        self.onAdd = onAdd
                        self.onUpdate = onUpdate
                        self.onDelete = onDelete
                        
                        super.init()
                    }
                    
                    func visit(_ event: CNChangeHistoryDropEverythingEvent) {
                        self.onDropEverything()
                    }
                    
                    func visit(_ event: CNChangeHistoryAddContactEvent) {
                        self.onAdd(event.contact)
                    }
                    
                    func visit(_ event: CNChangeHistoryUpdateContactEvent) {
                        self.onUpdate(event.contact)
                    }
                    
                    func visit(_ event: CNChangeHistoryDeleteContactEvent) {
                        self.onDelete(event.contactIdentifier)
                    }
                }
                
                let changeRequest = CNChangeHistoryFetchRequest()
                changeRequest.startingToken = stateToken
                changeRequest.additionalContactKeyDescriptors = [
                    CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                    CNContactPhoneNumbersKey as CNKeyDescriptor,
                    CNContactUrlAddressesKey as CNKeyDescriptor
                ]
                
                var contacts: [DeviceContactStableId: DeviceContactBasicData] = currentData.contacts
                var telegramReferences: [EnginePeer.Id: String] = currentData.telegramReferences
                var reverseTelegramReferences: [String: Set<EnginePeer.Id>] = [:]
                for (peerId, id) in telegramReferences {
                    if reverseTelegramReferences[id] == nil {
                        reverseTelegramReferences[id] = Set()
                    }
                    reverseTelegramReferences[id]?.insert(peerId)
                }
                
                let visitor = ChangeVisitor(
                    onDropEverything: {
                        contacts.removeAll()
                        telegramReferences.removeAll()
                        reverseTelegramReferences.removeAll()
                    },
                    onAdd: { contact in
                        let stableIdAndContact = DeviceContactDataModernContext.parseContact(contact)
                        contacts[stableIdAndContact.0] = stableIdAndContact.1
                        for address in contact.urlAddresses {
                            if address.label == "Telegram", let peerId = parseAppSpecificContactReference(address.value as String) {
                                telegramReferences[peerId] = stableIdAndContact.0
                                if reverseTelegramReferences[stableIdAndContact.0] == nil {
                                    reverseTelegramReferences[stableIdAndContact.0] = Set()
                                }
                                reverseTelegramReferences[stableIdAndContact.0]?.insert(peerId)
                            }
                        }
                    },
                    onUpdate: { contact in
                        let stableIdAndContact = DeviceContactDataModernContext.parseContact(contact)
                        contacts[stableIdAndContact.0] = stableIdAndContact.1
                        for address in contact.urlAddresses {
                            if address.label == "Telegram", let peerId = parseAppSpecificContactReference(address.value as String) {
                                telegramReferences[peerId] = stableIdAndContact.0
                                telegramReferences[peerId] = stableIdAndContact.0
                                if reverseTelegramReferences[stableIdAndContact.0] == nil {
                                    reverseTelegramReferences[stableIdAndContact.0] = Set()
                                }
                                reverseTelegramReferences[stableIdAndContact.0]?.insert(peerId)
                            }
                        }
                    },
                    onDelete: { contactId in
                        contacts.removeValue(forKey: contactId)
                        if let peerIds = reverseTelegramReferences[contactId] {
                            for peerId in peerIds {
                                telegramReferences.removeValue(forKey: peerId)
                            }
                            reverseTelegramReferences.removeValue(forKey: contactId)
                        }
                    }
                )
                
                let resultState = ContactsEnumerateChangeRequest(self.store, changeRequest, visitor)
                
                let _ = self.accountManager.transaction({ transaction -> Void in
                    transaction.updateSharedData(SharedDataKeys.deviceContacts, { _ in
                        return EnginePreferencesEntry(DeviceContactDataState(
                            contacts: contacts, telegramReferences: telegramReferences, stateToken: resultState?.stateToken))
                    })
                }).startStandalone()
                
                var references: [EnginePeer.Id: DeviceContactBasicDataWithReference] = [:]
                for (peerId, id) in telegramReferences {
                    if let basicData = contacts[id] {
                        references[peerId] = DeviceContactBasicDataWithReference(stableId: id, basicData: basicData)
                    }
                }
                
                return (contacts, references)
            } else {
                let keysToFetch: [CNKeyDescriptor] = [
                    CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                    CNContactPhoneNumbersKey as CNKeyDescriptor,
                    CNContactUrlAddressesKey as CNKeyDescriptor
                ]
                
                let request = CNContactFetchRequest(keysToFetch: keysToFetch)
                request.unifyResults = true
                
                var contacts: [String: DeviceContactBasicData] = [:]
                var telegramReferences: [EnginePeer.Id: String] = [:]
                let resultState = ContactsEnumerateRequest(self.store, request, { contact in
                    let stableIdAndContact = DeviceContactDataModernContext.parseContact(contact)
                    contacts[stableIdAndContact.0] = stableIdAndContact.1
                    for address in contact.urlAddresses {
                        if address.label == "Telegram", let peerId = parseAppSpecificContactReference(address.value as String) {
                            telegramReferences[peerId] = stableIdAndContact.0
                        }
                    }
                })
                
                let _ = self.accountManager.transaction({ transaction -> Void in
                    transaction.updateSharedData(SharedDataKeys.deviceContacts, { _ in
                        return EnginePreferencesEntry(DeviceContactDataState(
                            contacts: contacts, telegramReferences: telegramReferences, stateToken: resultState?.stateToken))
                    })
                }).startStandalone()
                
                var references: [EnginePeer.Id: DeviceContactBasicDataWithReference] = [:]
                for (peerId, id) in telegramReferences {
                    if let basicData = contacts[id] {
                        references[peerId] = DeviceContactBasicDataWithReference(stableId: id, basicData: basicData)
                    }
                }
                
                return (contacts, references)
            }
        }
    }
    
    private static func parseContact(_ contact: CNContact) -> (DeviceContactStableId, DeviceContactBasicData) {
        var phoneNumbers: [DeviceContactPhoneNumberData] = []
        for number in contact.phoneNumbers {
            phoneNumbers.append(DeviceContactPhoneNumberData(label: number.label ?? "", value: number.value.stringValue))
        }
        return (contact.identifier, DeviceContactBasicData(firstName: contact.givenName, lastName: contact.familyName, phoneNumbers: phoneNumbers))
    }
    
    func personNameDisplayOrder() -> PresentationPersonNameOrder {
        switch CNContactFormatter.nameOrder(for: CNContact()) {
            case .givenNameFirst:
                return .firstLast
            default:
                return .lastFirst
        }
    }
    
    func getExtendedContactData(stableId: DeviceContactStableId) -> DeviceContactExtendedData? {
        let keysToFetch: [CNKeyDescriptor] = [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactBirthdayKey as CNKeyDescriptor,
            CNContactSocialProfilesKey as CNKeyDescriptor,
            CNContactInstantMessageAddressesKey as CNKeyDescriptor,
            CNContactPostalAddressesKey as CNKeyDescriptor,
            CNContactUrlAddressesKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactJobTitleKey as CNKeyDescriptor,
            CNContactDepartmentNameKey as CNKeyDescriptor
        ]
        
        guard let contact = try? self.store.unifiedContact(withIdentifier: stableId, keysToFetch: keysToFetch) else {
            return nil
        }
        
        return DeviceContactExtendedData(contact: contact)
    }
    
    func appendContactData(_ contactData: DeviceContactExtendedData, to stableId: DeviceContactStableId, admission: DeviceContactAppendAdmission?) -> DeviceContactExtendedData? {
        guard admission?.stillAllowed() != false else { return nil }
        let keysToFetch: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactMiddleNameKey as CNKeyDescriptor,
            CNContactNamePrefixKey as CNKeyDescriptor,
            CNContactNameSuffixKey as CNKeyDescriptor,
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactBirthdayKey as CNKeyDescriptor,
            CNContactSocialProfilesKey as CNKeyDescriptor,
            CNContactInstantMessageAddressesKey as CNKeyDescriptor,
            CNContactPostalAddressesKey as CNKeyDescriptor,
            CNContactUrlAddressesKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactJobTitleKey as CNKeyDescriptor,
            CNContactDepartmentNameKey as CNKeyDescriptor
        ]
        
        guard let current = try? self.store.unifiedContact(withIdentifier: stableId, keysToFetch: keysToFetch) else {
            return nil
        }
        
        let contact = contactData.asMutableCNContact()
        
        guard admission?.permitsCurrentCard(current, stableId: stableId) != false else { return nil }
        let mutableContact = current.mutableCopy() as! CNMutableContact
        mutableContact.givenName = contact.givenName
        mutableContact.familyName = contact.familyName
        
        var phoneNumbers = mutableContact.phoneNumbers
        for phoneNumber in contact.phoneNumbers.reversed() {
            var found = false
            inner: for n in phoneNumbers {
                if n.value.stringValue == phoneNumber.value.stringValue {
                    found = true
                    break inner
                }
            }
            if !found {
                phoneNumbers.insert(phoneNumber, at: 0)
            }
        }
        mutableContact.phoneNumbers = phoneNumbers
        
        var urlAddresses = mutableContact.urlAddresses
        for urlAddress in contact.urlAddresses.reversed() {
            var found = false
            inner: for n in urlAddresses {
                if n.value.isEqual(urlAddress.value) {
                    found = true
                    break inner
                }
            }
            if !found {
                urlAddresses.insert(urlAddress, at: 0)
            }
        }
        mutableContact.urlAddresses = urlAddresses
        
        var emailAddresses = mutableContact.emailAddresses
        for emailAddress in contact.emailAddresses.reversed() {
            var found = false
            inner: for n in emailAddresses {
                if n.value.isEqual(emailAddress.value) {
                    found = true
                    break inner
                }
            }
            if !found {
                emailAddresses.insert(emailAddress, at: 0)
            }
        }
        mutableContact.emailAddresses = emailAddresses
        
        var postalAddresses = mutableContact.postalAddresses
        for postalAddress in contact.postalAddresses.reversed() {
            var found = false
            inner: for n in postalAddresses {
                if n.value.isEqual(postalAddress.value) {
                    found = true
                    break inner
                }
            }
            if !found {
                postalAddresses.insert(postalAddress, at: 0)
            }
        }
        mutableContact.postalAddresses = postalAddresses
        
        if contact.birthday != nil {
            mutableContact.birthday = contact.birthday
        }
        
        var socialProfiles = mutableContact.socialProfiles
        for socialProfile in contact.socialProfiles.reversed() {
            var found = false
            inner: for n in socialProfiles {
                if n.value.username.lowercased() == socialProfile.value.username.lowercased() && n.value.service.lowercased() == socialProfile.value.service.lowercased() {
                    found = true
                    break inner
                }
            }
            if !found {
                socialProfiles.insert(socialProfile, at: 0)
            }
        }
        mutableContact.socialProfiles = socialProfiles
        
        var instantMessageAddresses = mutableContact.instantMessageAddresses
        for instantMessageAddress in contact.instantMessageAddresses.reversed() {
            var found = false
            inner: for n in instantMessageAddresses {
                if n.value.isEqual(instantMessageAddress.value) {
                    found = true
                    break inner
                }
            }
            if !found {
                instantMessageAddresses.insert(instantMessageAddress, at: 0)
            }
        }
        mutableContact.instantMessageAddresses = instantMessageAddresses
        
        let saveRequest = CNSaveRequest()
        saveRequest.update(mutableContact)
        if let admission {
            // Read the retained OS card again immediately before save. A Contacts
            // notification can lag the underlying edit or unified-card replacement.
            guard admission.commitFreshCard(original: current, stableId: stableId, read: {
                try? self.store.unifiedContact(withIdentifier: stableId, keysToFetch: keysToFetch)
            }, perform: { try self.store.execute(saveRequest) }) else { return nil }
        } else {
            let _ = try? self.store.execute(saveRequest)
        }
        return DeviceContactExtendedData(contact: mutableContact)
    }
    
    func appendPhoneNumber(_ phoneNumber: DeviceContactPhoneNumberData, to stableId: DeviceContactStableId) -> DeviceContactExtendedData? {
        let keysToFetch: [CNKeyDescriptor] = [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactBirthdayKey as CNKeyDescriptor,
            CNContactSocialProfilesKey as CNKeyDescriptor,
            CNContactInstantMessageAddressesKey as CNKeyDescriptor,
            CNContactPostalAddressesKey as CNKeyDescriptor,
            CNContactUrlAddressesKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactJobTitleKey as CNKeyDescriptor,
            CNContactDepartmentNameKey as CNKeyDescriptor
        ]
        
        guard let current = try? self.store.unifiedContact(withIdentifier: stableId, keysToFetch: keysToFetch) else {
            return nil
        }
        
        let mutableContact = current.mutableCopy() as! CNMutableContact
        
        var phoneNumbers = mutableContact.phoneNumbers
        let appendPhoneNumbers: [CNLabeledValue<CNPhoneNumber>] = [CNLabeledValue<CNPhoneNumber>(label: phoneNumber.label, value: CNPhoneNumber(stringValue: phoneNumber.value))]
        for appendPhoneNumber in appendPhoneNumbers {
            var found = false
            inner: for n in phoneNumbers {
                if n.value.stringValue == appendPhoneNumber.value.stringValue {
                    found = true
                    break inner
                }
            }
            if !found {
                phoneNumbers.insert(appendPhoneNumber, at: 0)
            }
        }
        mutableContact.phoneNumbers = phoneNumbers
        
        let saveRequest = CNSaveRequest()
        saveRequest.update(mutableContact)
        let _ = try? self.store.execute(saveRequest)
        
        return DeviceContactExtendedData(contact: mutableContact)
    }
    
    func createContactWithData(_ contactData: DeviceContactExtendedData, stillAllowed: (() -> Bool)?) -> (DeviceContactStableId, DeviceContactExtendedData)? {
        let saveRequest = CNSaveRequest()
        let mutableContact = contactData.asMutableCNContact()
        saveRequest.add(mutableContact, toContainerWithIdentifier: nil)
        if let stillAllowed {
            guard commitScopedContactCreate(stillAllowed: stillAllowed, perform: { try self.store.execute(saveRequest) }) else { return nil }
        } else {
            let _ = try? self.store.execute(saveRequest)
        }
        
        return (mutableContact.identifier, contactData)
    }
    
    func deleteContactWithAppSpecificReference(peerId: EnginePeer.Id) {
        guard let reference = self.currentAppSpecificReferences[peerId] else {
            return
        }
        guard let current = try? self.store.unifiedContact(withIdentifier: reference.stableId, keysToFetch: []) else {
            return
        }
        
        let saveRequest = CNSaveRequest()
            saveRequest.delete(current.mutableCopy() as! CNMutableContact)
        let _ = try? self.store.execute(saveRequest)
    }
}

private final class ExtendedContactDataContext {
    var value: DeviceContactExtendedData?
    let subscribers = Bag<(DeviceContactExtendedData) -> Void>()
}

private final class BasicDataForNormalizedNumberContext {
    var value: [(DeviceContactStableId, DeviceContactBasicData)]
    let subscribers = Bag<([(DeviceContactStableId, DeviceContactBasicData)]) -> Void>()
    
    init(value: [(DeviceContactStableId, DeviceContactBasicData)]) {
        self.value = value
    }
}

private final class DeviceContactDataManagerPrivateImpl {
    private let queue: Queue
    private let accountManager: AccountManager<TelegramAccountManagerTypes>
    
    private var accessInitialized = false
    
    private var dataContext: DeviceContactDataContext?
    let personNameDisplayOrder = ValuePromise<PresentationPersonNameOrder>()
    private var extendedContexts: [DeviceContactStableId: ExtendedContactDataContext] = [:]
    
    private var stableIdToBasicContactData: [DeviceContactStableId: DeviceContactBasicData] = [:]
    private var normalizedPhoneNumberToStableId: [DeviceContactNormalizedPhoneNumber: [DeviceContactStableId]] = [:]
    private var appSpecificReferences: [EnginePeer.Id: DeviceContactBasicDataWithReference] = [:]
    private var stableIdToAppSpecificReference: [DeviceContactStableId: EnginePeer.Id] = [:]
    
    private var importableContacts: [DeviceContactNormalizedPhoneNumber: ImportableDeviceContactData] = [:]
    
    private var accessDisposable: Disposable?
    private let dataDisposable = MetaDisposable()
    
    private let basicDataSubscribers = Bag<([DeviceContactStableId: DeviceContactBasicData]) -> Void>()
    private var basicDataForNormalizedNumberContexts: [DeviceContactNormalizedPhoneNumber: BasicDataForNormalizedNumberContext] = [:]
    private let importableContactsSubscribers = Bag<([DeviceContactNormalizedPhoneNumber: ImportableDeviceContactData]) -> Void>()
    private let appSpecificReferencesSubscribers = Bag<([EnginePeer.Id: DeviceContactBasicDataWithReference]) -> Void>()
    
    init(queue: Queue, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        self.queue = queue
        self.accountManager = accountManager
        self.accessDisposable = (DeviceAccess.authorizationStatus(subject: .contacts)
        |> delay(2.0, queue: .mainQueue())
        |> deliverOn(self.queue)).startStrict(next: { [weak self] authorizationStatus in
            guard let strongSelf = self, authorizationStatus != .notDetermined else {
                return
            }
            strongSelf.accessInitialized = true
            if authorizationStatus == .allowed {
                let dataContext = DeviceContactDataModernContext(queue: strongSelf.queue, accountManager: strongSelf.accountManager, updated: { stableIdToBasicContactData in
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.updateAll(stableIdToBasicContactData)
                }, appSpecificReferencesUpdated: { appSpecificReferences in
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.updateAppSpecificReferences(appSpecificReferences: appSpecificReferences)
                })
                strongSelf.dataContext = dataContext
                strongSelf.personNameDisplayOrder.set(dataContext.personNameDisplayOrder())
            } else {
                strongSelf.updateAll([:])
            }
        })
    }
    
    deinit {
        self.accessDisposable?.dispose()
    }
    
    private func updateAll(_ stableIdToBasicContactData: [DeviceContactStableId: DeviceContactBasicData]) {
        self.stableIdToBasicContactData = stableIdToBasicContactData
        var normalizedPhoneNumberToStableId: [DeviceContactNormalizedPhoneNumber: [DeviceContactStableId]] = [:]
        for (stableId, basicData) in self.stableIdToBasicContactData {
            for phoneNumber in basicData.phoneNumbers {
                let normalizedPhoneNumber = DeviceContactNormalizedPhoneNumber(rawValue: formatPhoneNumber(phoneNumber.value))
                if normalizedPhoneNumberToStableId[normalizedPhoneNumber] == nil {
                    normalizedPhoneNumberToStableId[normalizedPhoneNumber] = []
                }
                normalizedPhoneNumberToStableId[normalizedPhoneNumber]!.append(stableId)
            }
        }
        self.normalizedPhoneNumberToStableId = normalizedPhoneNumberToStableId
        for f in self.basicDataSubscribers.copyItems() {
            f(self.stableIdToBasicContactData)
        }
        
        for (normalizedNumber, context) in self.basicDataForNormalizedNumberContexts {
            var value: [(DeviceContactStableId, DeviceContactBasicData)] = []
            if let ids = self.normalizedPhoneNumberToStableId[normalizedNumber] {
                for id in ids {
                    if let basicData = self.stableIdToBasicContactData[id] {
                        value.append((id, basicData))
                    }
                }
            }
            
            var updated = false
            if value.count != context.value.count {
                updated = true
            } else {
                for i in 0 ..< value.count {
                    if value[i].0 != context.value[i].0 || value[i].1 != context.value[i].1 {
                        updated = true
                        break
                    }
                }
            }
            
            if updated {
                context.value = value
                for f in context.subscribers.copyItems() {
                    f(value)
                }
            }
        }
        
        var importableContactData: [String: (DeviceContactStableId, ImportableDeviceContactData)] = [:]
        for (stableId, basicData) in self.stableIdToBasicContactData {
            for phoneNumber in basicData.phoneNumbers {
                var replace = false
                var currentLocalIdentifiers: [String] = []
                if let current = importableContactData[phoneNumber.value] {
                    if stableId < current.0 {
                        replace = true
                        currentLocalIdentifiers = current.1.localIdentifiers
                    }
                } else {
                    replace = true
                }
                if replace {
                    if !currentLocalIdentifiers.contains(stableId) {
                        currentLocalIdentifiers.append(stableId)
                    }
                    importableContactData[phoneNumber.value] = (stableId, ImportableDeviceContactData(firstName: basicData.firstName, lastName: basicData.lastName, localIdentifiers: currentLocalIdentifiers))
                }
            }
        }
        var importabledContacts: [DeviceContactNormalizedPhoneNumber: ImportableDeviceContactData] = [:]
        for (number, data) in importableContactData {
            importabledContacts[DeviceContactNormalizedPhoneNumber(rawValue: number)] = data.1
        }
        self.importableContacts = importabledContacts
        for f in self.importableContactsSubscribers.copyItems() {
            f(importableContacts)
        }
    }
    
    private func updateAppSpecificReferences(appSpecificReferences: [EnginePeer.Id: DeviceContactBasicDataWithReference]) {
        self.appSpecificReferences = appSpecificReferences
        var stableIdToAppSpecificReference: [DeviceContactStableId: EnginePeer.Id] = [:]
        for (peerId, value) in appSpecificReferences {
            stableIdToAppSpecificReference[value.stableId] = peerId
        }
        self.stableIdToAppSpecificReference = stableIdToAppSpecificReference
        for f in self.appSpecificReferencesSubscribers.copyItems() {
            f(appSpecificReferences)
        }
    }
    
    func basicData(updated: @escaping ([DeviceContactStableId: DeviceContactBasicData]) -> Void) -> Disposable {
        let queue = self.queue
        
        let index = self.basicDataSubscribers.add({ data in
            updated(data)
        })
        
        updated(self.stableIdToBasicContactData)
        
        return ActionDisposable { [weak self] in
            queue.async {
                guard let strongSelf = self else {
                    return
                }
                strongSelf.basicDataSubscribers.remove(index)
            }
        }
    }
    
    func basicDataForNormalizedPhoneNumber(_ normalizedNumber: DeviceContactNormalizedPhoneNumber, updated: @escaping ([(DeviceContactStableId, DeviceContactBasicData)]) -> Void) -> Disposable {
        let queue = self.queue
        let context: BasicDataForNormalizedNumberContext
        if let current = self.basicDataForNormalizedNumberContexts[normalizedNumber] {
            context = current
        } else {
            var value: [(DeviceContactStableId, DeviceContactBasicData)] = []
            if let ids = self.normalizedPhoneNumberToStableId[normalizedNumber] {
                for id in ids {
                    if let basicData = self.stableIdToBasicContactData[id] {
                        value.append((id, basicData))
                    }
                }
            }
            context = BasicDataForNormalizedNumberContext(value: value)
            self.basicDataForNormalizedNumberContexts[normalizedNumber] = context
        }
        updated(context.value)
        let index = context.subscribers.add({ value in
            updated(value)
        })
        return ActionDisposable { [weak self, weak context] in
            queue.async {
                if let strongSelf = self, let foundContext = strongSelf.basicDataForNormalizedNumberContexts[normalizedNumber], foundContext === context {
                    foundContext.subscribers.remove(index)
                    if foundContext.subscribers.isEmpty {
                        strongSelf.basicDataForNormalizedNumberContexts.removeValue(forKey: normalizedNumber)
                    }
                }
            }
        }
    }
    
    func extendedData(stableId: String, updated: @escaping (DeviceContactExtendedData?) -> Void) -> Disposable {
        let current = self.dataContext?.getExtendedContactData(stableId: stableId)
        updated(current)
        
        return ActionDisposable {
        }
    }
    
    func importable(updated: @escaping ([DeviceContactNormalizedPhoneNumber: ImportableDeviceContactData]) -> Void) -> Disposable {
        let queue = self.queue
        
        let index = self.importableContactsSubscribers.add({ data in
            updated(data)
        })
        if self.accessInitialized {
            updated(self.importableContacts)
        }
        
        return ActionDisposable { [weak self] in
            queue.async {
                guard let strongSelf = self else {
                    return
                }
                strongSelf.importableContactsSubscribers.remove(index)
            }
        }
    }
    
    func appSpecificReferences(updated: @escaping ([EnginePeer.Id: DeviceContactBasicDataWithReference]) -> Void) -> Disposable {
        let queue = self.queue
        
        let index = self.appSpecificReferencesSubscribers.add({ data in
            updated(data)
        })
        if self.accessInitialized {
            updated(self.appSpecificReferences)
        }
        
        return ActionDisposable { [weak self] in
            queue.async {
                guard let strongSelf = self else {
                    return
                }
                strongSelf.appSpecificReferencesSubscribers.remove(index)
            }
        }
    }
    
    func search(query: String, updated: @escaping ([DeviceContactStableId: (DeviceContactBasicData, EnginePeer.Id?)]) -> Void) -> Disposable {
        let normalizedQuery = query.lowercased()
        var result: [DeviceContactStableId: (DeviceContactBasicData, EnginePeer.Id?)] = [:]
        for (stableId, basicData) in self.stableIdToBasicContactData {
            if basicData.firstName.lowercased().hasPrefix(normalizedQuery) || basicData.lastName.lowercased().hasPrefix(normalizedQuery) {
                result[stableId] = (basicData, self.stableIdToAppSpecificReference[stableId])
            }
        }
        updated(result)
        return EmptyDisposable
    }
    
    func appendContactData(_ contactData: DeviceContactExtendedData, to stableId: DeviceContactStableId, admission: DeviceContactAppendAdmission? = nil, completion: @escaping (DeviceContactExtendedData?) -> Void) {
        guard admission?.stillAllowed() != false else { completion(nil); return }
        let result = self.dataContext?.appendContactData(contactData, to: stableId, admission: admission)
        completion(result)
    }
    
    func appendPhoneNumber(_ phoneNumber: DeviceContactPhoneNumberData, to stableId: DeviceContactStableId, completion: @escaping (DeviceContactExtendedData?) -> Void) {
        let result = self.dataContext?.appendPhoneNumber(phoneNumber, to: stableId)
        completion(result)
    }
    
    func createContactWithData(_ contactData: DeviceContactExtendedData, stillAllowed: (() -> Bool)? = nil, completion: @escaping ((DeviceContactStableId, DeviceContactExtendedData)?) -> Void) {
        guard stillAllowed?() != false else { completion(nil); return }
        let result = self.dataContext?.createContactWithData(contactData, stillAllowed: stillAllowed)
        completion(result)
    }
    
    func deleteContactWithAppSpecificReference(peerId: EnginePeer.Id, completion: @escaping () -> Void) {
        self.dataContext?.deleteContactWithAppSpecificReference(peerId: peerId)
        completion()
    }
}

public final class DeviceContactDataManagerImpl: DeviceContactDataManager {
    private let queue = Queue()
    private let impl: QueueLocalObject<DeviceContactDataManagerPrivateImpl>
    
    init(accountManager: AccountManager<TelegramAccountManagerTypes>) {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return DeviceContactDataManagerPrivateImpl(queue: queue, accountManager: accountManager)
        })
    }
    
    public func personNameDisplayOrder() -> Signal<PresentationPersonNameOrder, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with({ impl in
                disposable.set(impl.personNameDisplayOrder.get().start(next: { value in
                    subscriber.putNext(value)
                }))
            })
            return disposable
        }
    }
    
    public func basicData() -> Signal<[DeviceContactStableId: DeviceContactBasicData], NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with({ impl in
                disposable.set(impl.basicData(updated: { value in
                    subscriber.putNext(value)
                }))
            })
            return disposable
        }
    }
    
    public func basicDataForNormalizedPhoneNumber(_ normalizedNumber: DeviceContactNormalizedPhoneNumber) -> Signal<[(DeviceContactStableId, DeviceContactBasicData)], NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with({ impl in
                disposable.set(impl.basicDataForNormalizedPhoneNumber(normalizedNumber, updated: { value in
                    subscriber.putNext(value)
                }))
            })
            return disposable
        }
    }
    
    public func extendedData(stableId: DeviceContactStableId) -> Signal<DeviceContactExtendedData?, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with({ impl in
                disposable.set(impl.extendedData(stableId: stableId, updated: { value in
                    subscriber.putNext(value)
                }))
            })
            return disposable
        }
    }
    
    public func importable() -> Signal<[DeviceContactNormalizedPhoneNumber: ImportableDeviceContactData], NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with({ impl in
                disposable.set(impl.importable(updated: { value in
                    subscriber.putNext(value)
                }))
            })
            return disposable
        }
    }
    
    public func archiveCandidateContacts(for stableIds: Set<DeviceContactStableId>) -> Signal<ArchiveCandidateCardEvidence, NoError> {
        guard !stableIds.isEmpty else { return .single(.noCandidates) }
        let queue = self.queue
        return Signal { subscriber in
            let version = ArchiveCandidateSourceEpoch()
            let disposed = Atomic<Bool>(value: false)
            let center = NotificationCenter.default
            func refresh(_ fetch: Bool) {
                // This line runs on the OS notification's posting queue, not after the main hop.
                let stamp = version.advance()
                Queue.mainQueue().async {
                    guard stamp.isCurrent, !disposed.with({ $0 }) else { return }
                    // Revocation/pending is published before any asynchronous Contacts work.
                    subscriber.putNext(ArchiveCandidateCardEvidence(cards: nil, stamp: stamp))
                    guard fetch, UIApplication.shared.applicationState == .active else { return }
                    queue.async {
                        func current() -> Bool { !disposed.with({ $0 }) && stamp.isCurrent }
                        guard current() else { return }
                        let status = CNContactStore.authorizationStatus(for: .contacts)
                        var canRead = status == .authorized
                        if #available(iOS 18.0, *), status == .limited { canRead = true }
                        let result: [DeviceContactStableId: ArchiveCandidateCard]?
                        if !canRead {
                            // No Contacts permission is requested. There are no readable cards.
                            result = [:]
                        } else {
                            let store = CNContactStore()
                            result = archiveCandidateContactBatch(stableIds, current: current, read: { chunk in
                                let contacts = try store.unifiedContacts(matching: CNContact.predicateForContacts(withIdentifiers: chunk), keysToFetch: [CNContactIdentifierKey as CNKeyDescriptor, CNContactUrlAddressesKey as CNKeyDescriptor, CNContactSocialProfilesKey as CNKeyDescriptor, CNContactInstantMessageAddressesKey as CNKeyDescriptor, CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor])
                                return contacts.map { card in
                                    var result = ArchiveCandidateCard()
                                    result.identity = ArchiveCandidateCardIdentity(givenName: card.givenName, familyName: card.familyName, numbers: card.phoneNumbers.map { $0.value.stringValue }, labels: card.phoneNumbers.map { $0.label ?? "" })
                                    var references = Set(card.urlAddresses.map { ArchiveCandidateCardURL(label: $0.label ?? "", value: $0.value as String) })
                                    references.formUnion(card.socialProfiles.map { ArchiveCandidateCardURL(label: $0.label ?? "", value: $0.value.urlString, kind: .socialProfile, service: $0.value.service, username: $0.value.username) })
                                    references.formUnion(card.instantMessageAddresses.map { ArchiveCandidateCardURL(label: $0.label ?? "", value: "", kind: .instantMessage, service: $0.value.service, username: $0.value.username) })
                                    archiveCandidateApplyReferences(references, to: &result)
                                    return (card.identifier, result)
                                }
                            })
                        }
                        Queue.mainQueue().async {
                            guard current(), UIApplication.shared.applicationState == .active else { return }
                            // Authorization may have changed while Contacts was materializing a batch.
                            guard CNContactStore.authorizationStatus(for: .contacts) == status else { refresh(true); return }
                            subscriber.putNext(ArchiveCandidateCardEvidence(cards: result, stamp: stamp))
                        }
                    }
                }
            }
            let changed = center.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: nil) { _ in refresh(true) }
            let resume = center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in refresh(true) }
            let background = center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: nil) { _ in refresh(false) }
            refresh(true)
            return ActionDisposable {
                _ = disposed.swap(true)
                version.advance()
                center.removeObserver(changed); center.removeObserver(resume); center.removeObserver(background)
            }
        } |> distinctUntilChanged
    }

    public func appSpecificReferences() -> Signal<[EnginePeer.Id: DeviceContactBasicDataWithReference], NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with({ impl in
                disposable.set(impl.appSpecificReferences(updated: { value in
                    subscriber.putNext(value)
                }))
            })
            return disposable
        }
    }
    
    public func search(query: String) -> Signal<[DeviceContactStableId: (DeviceContactBasicData, EnginePeer.Id?)], NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with({ impl in
                disposable.set(impl.search(query: query, updated: { value in
                    subscriber.putNext(value)
                    subscriber.putCompletion()
                }))
            })
            return disposable
        }
    }
    
    public func appendContactData(_ contactData: DeviceContactExtendedData, to stableId: DeviceContactStableId) -> Signal<DeviceContactExtendedData?, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with({ impl in
                impl.appendContactData(contactData, to: stableId, completion: { next in
                    subscriber.putNext(next)
                    subscriber.putCompletion()
                })
            })
            return disposable
        }
    }
    
    public func appendContactData(_ contactData: DeviceContactExtendedData, to stableId: DeviceContactStableId, expectedIdentity: ArchiveCandidateCardIdentity, permittedAliases: Set<EnginePeer.Id>, protectedPolicy: Bool, stillAllowed: @escaping () -> Bool) -> Signal<DeviceContactExtendedData?, NoError> {
        let admission = DeviceContactAppendAdmission(expectedIdentity: expectedIdentity, permittedAliases: permittedAliases, protectedPolicy: protectedPolicy, stillAllowed: stillAllowed)
        return Signal { subscriber in
            guard stillAllowed() else { subscriber.putNext(nil); subscriber.putCompletion(); return EmptyDisposable }
            self.impl.with({ impl in
                impl.appendContactData(contactData, to: stableId, admission: admission, completion: { next in
                    subscriber.putNext(next)
                    subscriber.putCompletion()
                })
            })
            return EmptyDisposable
        }
    }

    public func appendPhoneNumber(_ phoneNumber: DeviceContactPhoneNumberData, to stableId: DeviceContactStableId) -> Signal<DeviceContactExtendedData?, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with({ impl in
                impl.appendPhoneNumber(phoneNumber, to: stableId, completion: { next in
                    subscriber.putNext(next)
                    subscriber.putCompletion()
                })
            })
            return disposable
        }
    }
    
    public func createContactWithData(_ contactData: DeviceContactExtendedData) -> Signal<(DeviceContactStableId, DeviceContactExtendedData)?, NoError> {
        return self.createContactWithDataChecked(contactData, stillAllowed: nil)
    }

    public func createContactWithData(_ contactData: DeviceContactExtendedData, stillAllowed: @escaping () -> Bool) -> Signal<(DeviceContactStableId, DeviceContactExtendedData)?, NoError> {
        return self.createContactWithDataChecked(contactData, stillAllowed: stillAllowed)
    }

    private func createContactWithDataChecked(_ contactData: DeviceContactExtendedData, stillAllowed: (() -> Bool)?) -> Signal<(DeviceContactStableId, DeviceContactExtendedData)?, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with({ impl in
                impl.createContactWithData(contactData, stillAllowed: stillAllowed, completion: { next in
                    subscriber.putNext(next)
                    subscriber.putCompletion()
                })
            })
            return disposable
        }
    }
    
    public func deleteContactWithAppSpecificReference(peerId: EnginePeer.Id) -> Signal<Never, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with({ impl in
                impl.deleteContactWithAppSpecificReference(peerId: peerId, completion: {
                    subscriber.putCompletion()
                })
            })
            return disposable
        }
    }
}
