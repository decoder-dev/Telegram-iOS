import Foundation
import UIKit
import TelegramCore
import TelegramPresentationData
import MergeLists

enum CallListNodeEntryId: Hashable {
    case setting(Int32)
    case groupCall(EnginePeer.Id)
    case hole(EngineMessage.Index)
    case message(EngineMessage.Index)
}

private func areMessagesEqual(_ lhsMessage: EngineMessage, _ rhsMessage: EngineMessage) -> Bool {
    return ArchiveCallMessageIdentity(lhsMessage) == ArchiveCallMessageIdentity(rhsMessage)
}

enum CallListNodeEntry: Comparable, Identifiable {
    enum SortIndex: Comparable {
        case displayTab
        case displayTabInfo
        case openNewCall
        case groupCall(EnginePeer.Id, String)
        case message(EngineMessage.Index)
        case hole(EngineMessage.Index)
        
        static func <(lhs: SortIndex, rhs: SortIndex) -> Bool {
            switch lhs {
            case .displayTab:
                return false
            case .displayTabInfo:
                switch rhs {
                case .displayTab:
                    return true
                default:
                    return false
                }
            case .openNewCall:
                switch rhs {
                case .displayTab, .displayTabInfo:
                    return true
                default:
                    return false
                }
            case let .groupCall(lhsPeerId, lhsTitle):
                switch rhs {
                case .displayTab, .displayTabInfo, .openNewCall:
                    return true
                case let .groupCall(rhsPeerId, rhsTitle):
                    if lhsTitle == rhsTitle {
                        return lhsPeerId < rhsPeerId
                    } else {
                        return lhsTitle < rhsTitle
                    }
                case .message, .hole:
                    return true
                }
            case let .hole(lhsIndex):
                switch rhs {
                case .displayTab, .displayTabInfo, .groupCall, .openNewCall:
                    return true
                case let .hole(rhsIndex):
                    return lhsIndex < rhsIndex
                case let .message(rhsIndex):
                    return lhsIndex < rhsIndex
                }
            case let .message(lhsIndex):
                switch rhs {
                case .displayTab, .displayTabInfo, .groupCall, .openNewCall:
                    return true
                case let .hole(rhsIndex):
                    return lhsIndex < rhsIndex
                case let .message(rhsIndex):
                    return lhsIndex < rhsIndex
                }
                
            }
        }
    }
    
    case displayTab(PresentationTheme, String, Bool)
    case displayTabInfo(PresentationTheme, String)
    case openNewCall
    case groupCall(peer: EnginePeer, editing: Bool, isActive: Bool)
    case messageEntry(topMessage: EngineMessage, messages: [EngineMessage], theme: PresentationTheme, strings: PresentationStrings, dateTimeFormat: PresentationDateTimeFormat, editing: Bool, hasActiveRevealControls: Bool, displayHeader: Bool, missed: Bool)
    case holeEntry(index: EngineMessage.Index, theme: PresentationTheme)
    
    var sortIndex: SortIndex {
        switch self {
        case .displayTab:
            return .displayTab
        case .displayTabInfo:
            return .displayTabInfo
        case .openNewCall:
            return .openNewCall
        case let .groupCall(peer, _, _):
            return .groupCall(peer.id, peer.compactDisplayTitle)
        case let .messageEntry(message, _, _, _, _, _, _, _, _):
            return .message(message.index)
        case let .holeEntry(index, _):
            return .hole(index)
        }
    }
    
    var stableId: CallListNodeEntryId {
        switch self {
        case .displayTab:
            return .setting(0)
        case .displayTabInfo:
            return .setting(1)
        case .openNewCall:
            return .setting(2)
        case let .groupCall(peer, _, _):
            return .groupCall(peer.id)
        case let .messageEntry(message, _, _, _, _, _, _, _, _):
            return .message(message.index)
        case let .holeEntry(index, _):
            return .hole(index)
        }
    }
    
    static func <(lhs: CallListNodeEntry, rhs: CallListNodeEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }
    
    static func ==(lhs: CallListNodeEntry, rhs: CallListNodeEntry) -> Bool {
        switch lhs {
        case let .displayTab(lhsTheme, lhsText, lhsValue):
            if case let .displayTab(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                return true
            } else {
                return false
            }
        case let .displayTabInfo(lhsTheme, lhsText):
            if case let .displayTabInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                return true
            } else {
                return false
            }
        case .openNewCall:
            if case .openNewCall = rhs {
                return true
            } else {
                return false
            }
        case let .groupCall(lhsPeer, lhsEditing, lhsIsActive):
            if case let .groupCall(rhsPeer, rhsEditing, rhsIsActive) = rhs {
                if lhsPeer != rhsPeer {
                    return false
                }
                if lhsEditing != rhsEditing {
                    return false
                }
                if lhsIsActive != rhsIsActive {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .messageEntry(lhsMessage, lhsMessages, lhsTheme, lhsStrings, lhsDateTimeFormat, lhsEditing, lhsHasRevealControls, lhsDisplayHeader, lhsMissed):
            if case let .messageEntry(rhsMessage, rhsMessages, rhsTheme, rhsStrings, rhsDateTimeFormat, rhsEditing, rhsHasRevealControls, rhsDisplayHeader, rhsMissed) = rhs {
                if lhsTheme !== rhsTheme {
                    return false
                }
                if lhsStrings !== rhsStrings {
                    return false
                }
                if lhsDateTimeFormat != rhsDateTimeFormat {
                    return false
                }
                if lhsMissed != rhsMissed {
                    return false
                }
                if lhsEditing != rhsEditing {
                    return false
                }
                if lhsHasRevealControls != rhsHasRevealControls {
                    return false
                }
                if lhsDisplayHeader != rhsDisplayHeader {
                    return false
                }
                if !areMessagesEqual(lhsMessage, rhsMessage) {
                    return false
                }
                if lhsMessages.count != rhsMessages.count {
                    return false
                }
                for i in 0 ..< lhsMessages.count {
                    if !areMessagesEqual(lhsMessages[i], rhsMessages[i]) {
                        return false
                    }
                }
                return true
            } else {
                return false
            }
        case let .holeEntry(lhsIndex, lhsTheme):
            if case let .holeEntry(rhsIndex, rhsTheme) = rhs, lhsIndex == rhsIndex, lhsTheme === rhsTheme {
                return true
            } else {
                return false
            }
        }
    }
}

// CallListCallItem renders conference participant titles/avatars and can route to a
// prefilled invitation. The message's peer alone is not the entire row's disclosure.
struct ArchiveCallMessageIdentity: Equatable {
    let id: EngineMessage.Id
    let stableId: UInt32
    let version: UInt32
    let flags: EngineMessage.Flags
    let actions: [TelegramMediaActionType]
    init(_ message: EngineMessage) {
        self.id = message.id
        self.stableId = message.stableId
        self.version = message.stableVersion
        self.flags = message.flags
        self.actions = message.media.compactMap { ($0 as? TelegramMediaAction)?.action }
    }
}

/// Identity of the row that supplied the gesture, not just a list-wide set of message IDs.
/// Exact ordered grouped members, action, version, and all participants are part of it.
struct ArchiveCallRowIdentity: Equatable {
    let head: ArchiveCallMessageIdentity
    let members: [ArchiveCallMessageIdentity]
    let peers: Set<EnginePeer.Id>
    init(top: EngineMessage, messages: [EngineMessage]) {
        self.head = ArchiveCallMessageIdentity(top)
        self.members = messages.map(ArchiveCallMessageIdentity.init)
        self.peers = archiveCallRowPeers(top: top, messages: messages)
    }
    func isAllowed(in displayed: [EngineMessage.Id: ArchiveCallRowIdentity], permits: (EnginePeer.Id) -> Bool) -> Bool {
        return displayed[self.head.id] == self && self.peers.allSatisfy(permits)
    }
}

func archiveCallRowPeers(top: EngineMessage, messages: [EngineMessage]) -> Set<EnginePeer.Id> {
    var result = Set<EnginePeer.Id>()
    func add(_ message: EngineMessage) {
        result.insert(message.id.peerId)
        for item in message.media {
            if let action = item as? TelegramMediaAction, case let .conferenceCall(conference) = action.action {
                result.formUnion(conference.otherParticipants)
            }
        }
    }
    add(top)
    for message in messages { add(message) }
    return result
}

func callListNodeEntriesForView(view: EngineCallList, displayOpenNewCall: Bool, groupCalls: [EnginePeer], state: CallListNodeState, showSettings: Bool, showCallsTab: Bool, isRecentCalls: Bool, currentGroupCallPeerId: EnginePeer.Id?, lockedPeerIds: Set<EnginePeer.Id> = []) -> [CallListNodeEntry] {
    var result: [CallListNodeEntry] = []
    for entry in view.items {
        switch entry {
            case let .message(topMessage, messages):
                if !lockedPeerIds.isEmpty && !archiveCallRowPeers(top: topMessage, messages: messages).isDisjoint(with: lockedPeerIds) {
                    continue
                }
                result.append(.messageEntry(topMessage: topMessage, messages: messages, theme: state.presentationData.theme, strings: state.presentationData.strings, dateTimeFormat: state.dateTimeFormat, editing: state.editing, hasActiveRevealControls: state.messageIdWithRevealedOptions == topMessage.id, displayHeader: !showSettings && isRecentCalls, missed: !isRecentCalls))
            case let .hole(index):
                result.append(.holeEntry(index: index, theme: state.presentationData.theme))
        }
    }
    
    if !view.hasLater {
        if !showSettings && isRecentCalls {
            for peer in groupCalls.sorted(by: { lhs, rhs in
                let lhsTitle = lhs.compactDisplayTitle
                let rhsTitle = rhs.compactDisplayTitle
                if lhsTitle != rhsTitle {
                    return lhsTitle < rhsTitle
                }
                return lhs.id < rhs.id
            }).reversed() {
                if lockedPeerIds.contains(peer.id) {
                    continue
                }
                result.append(.groupCall(peer: peer, editing: state.editing, isActive: currentGroupCallPeerId == peer.id))
            }
        }

        // From Settings, a list without calls keeps its settings rows above the empty placeholder, whose
        // own "Start New Call" button stands in for this row.
        if displayOpenNewCall && (!showSettings || countMeaningfulCallListEntries(result) != 0) {
            result.append(.openNewCall)
        }
        
        if showSettings {
            result.append(.displayTabInfo(state.presentationData.theme, state.presentationData.strings.CallSettings_TabIconDescription))
            result.append(.displayTab(state.presentationData.theme, state.presentationData.strings.CallSettings_TabIcon, showCallsTab))
        }
    }
    return result
}

func countMeaningfulCallListEntries(_ entries: [CallListNodeEntry]) -> Int {
    var count: Int = 0
    for entry in entries {
        switch entry.stableId {
        case .setting:
            break
        default:
            count += 1
        }
    }
    return count
}
