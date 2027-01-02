import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import MtProtoKit
import ItemListUI
import PresentationDataUtils
import AccountContext
import ShareController
import UrlEscaping
import WebProxyTransport

private final class ProxySettingsControllerArguments {
    let toggleEnabled: (Bool) -> Void
    let presentAddProxyMenu: () -> Void
    let activateServer: (ProxyServerSettings) -> Void
    let editServer: (ProxyServerSettings) -> Void
    let removeServer: (ProxyServerSettings) -> Void
    let setServerWithRevealedOptions: (ProxyServerSettings?, ProxyServerSettings?) -> Void
    let toggleUseForCalls: (Bool) -> Void
    let toggleUseLocalDNS: (Bool) -> Void
    let toggleAutoRotate: (Bool) -> Void
    let openRotationTimeoutPicker: () -> Void
    let toggleAutoFetch: (Bool) -> Void
    let shareProxyList: () -> Void
    let openConnectionStatus: () -> Void

    init(toggleEnabled: @escaping (Bool) -> Void, presentAddProxyMenu: @escaping () -> Void, activateServer: @escaping (ProxyServerSettings) -> Void, editServer: @escaping (ProxyServerSettings) -> Void, removeServer: @escaping (ProxyServerSettings) -> Void, setServerWithRevealedOptions: @escaping (ProxyServerSettings?, ProxyServerSettings?) -> Void, toggleUseForCalls: @escaping (Bool) -> Void, toggleUseLocalDNS: @escaping (Bool) -> Void, toggleAutoRotate: @escaping (Bool) -> Void, openRotationTimeoutPicker: @escaping () -> Void, toggleAutoFetch: @escaping (Bool) -> Void, shareProxyList: @escaping () -> Void, openConnectionStatus: @escaping () -> Void = {}) {
        self.toggleEnabled = toggleEnabled
        self.presentAddProxyMenu = presentAddProxyMenu
        self.activateServer = activateServer
        self.editServer = editServer
        self.removeServer = removeServer
        self.setServerWithRevealedOptions = setServerWithRevealedOptions
        self.toggleUseForCalls = toggleUseForCalls
        self.toggleUseLocalDNS = toggleUseLocalDNS
        self.toggleAutoRotate = toggleAutoRotate
        self.openRotationTimeoutPicker = openRotationTimeoutPicker
        self.toggleAutoFetch = toggleAutoFetch
        self.shareProxyList = shareProxyList
        self.openConnectionStatus = openConnectionStatus
    }
}

private enum ProxySettingsControllerSection: Int32 {
    case status
    case automaticConnection
    case enabled
    case servers
    case share
    case advanced
    case calls
}

private enum ProxyServerAvailabilityStatus: Equatable {
    case checking
    case notAvailable
    case available(Int32)
}

private struct DisplayProxyServerStatus: Equatable {
    let activity: Bool
    let text: String
    let textActive: Bool
}

private enum ProxySettingsControllerEntryId: Equatable, Hashable {
    case index(Int)
    case server(String, Int32, ProxyServerConnection)
}

public enum ProxySettingsEntryTag: ItemListItemTag, Equatable {
    case edit
    case useProxy
    case automaticConnection
    case shareList
    case useForCalls
    
    public func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? ProxySettingsEntryTag, self == other {
            return true
        } else {
            return false
        }
    }
}

private enum ProxySettingsControllerEntry: ItemListNodeEntry {
    /// Scene 25: how the app connects right now, from the network's own state. `detail` is the proxy's kind and
    /// host, never a secret, a password or a link.
    case statusCard(PresentationTheme, String, String, Bool)
    case enabled(PresentationTheme, String, Bool, Bool)
    case serversHeader(PresentationTheme, String)
    case addProxy(PresentationTheme, String, Bool)
    case server(Int, PresentationTheme, PresentationStrings, ProxyServerSettings, Bool, DisplayProxyServerStatus, ProxySettingsServerItemEditing, Bool, Bool)
    case shareProxyList(PresentationTheme, String)
    case useLocalDNS(PresentationTheme, String, Bool)
    case useLocalDNSInfo(PresentationTheme, String)
    case autoRotate(PresentationTheme, String, Bool)
    case autoRotateTimeout(PresentationTheme, String, String)
    case autoRotateTimeoutInfo(PresentationTheme, String)
    case autoRotateInfo(PresentationTheme, String)
    case autoFetch(PresentationTheme, String, Bool)
    case autoFetchInfo(PresentationTheme, String)
    case useForCalls(PresentationTheme, String, Bool)
    case useForCallsInfo(PresentationTheme, String)
    
    var section: ItemListSectionId {
        switch self {
            case .statusCard:
                return ProxySettingsControllerSection.status.rawValue
            case .enabled:
                return ProxySettingsControllerSection.enabled.rawValue
            case .autoFetch, .autoFetchInfo:
                return ProxySettingsControllerSection.automaticConnection.rawValue
            case .serversHeader, .addProxy, .server:
                return ProxySettingsControllerSection.servers.rawValue
            case .shareProxyList:
                return ProxySettingsControllerSection.share.rawValue
            case .useLocalDNS, .useLocalDNSInfo, .autoRotate, .autoRotateTimeout, .autoRotateTimeoutInfo, .autoRotateInfo:
                return ProxySettingsControllerSection.advanced.rawValue
            case .useForCalls, .useForCallsInfo:
                return ProxySettingsControllerSection.calls.rawValue
        }
    }
    
    var stableId: ProxySettingsControllerEntryId {
        switch self {
            case .statusCard:
                return .index(20)
            case .enabled:
                return .index(0)
            case .serversHeader:
                return .index(1)
            case .addProxy:
                return .index(2)
            case let .server(_, _, _, settings, _, _, _, _, _):
                let displayHost: String
                if case .vless = settings.connection, let vlessURL = settings.vlessProxyURL {
                    displayHost = vlessURL
                } else {
                    displayHost = settings.host
                }
                return .server(displayHost, settings.port, settings.connection)
            case .shareProxyList:
                return .index(3)
            case .useLocalDNS:
                return .index(4)
            case .useLocalDNSInfo:
                return .index(5)
            case .autoRotate:
                return .index(6)
            case .autoRotateTimeout:
                return .index(16)
            case .autoRotateTimeoutInfo:
                return .index(17)
            case .autoRotateInfo:
                return .index(7)
            case .autoFetch:
                return .index(8)
            case .autoFetchInfo:
                return .index(9)
            case .useForCalls:
                return .index(10)
            case .useForCallsInfo:
                return .index(11)
        }
    }
    
    static func ==(lhs: ProxySettingsControllerEntry, rhs: ProxySettingsControllerEntry) -> Bool {
        switch lhs {
            case let .statusCard(lhsTheme, lhsTitle, lhsDetail, lhsConnected):
                if case let .statusCard(rhsTheme, rhsTitle, rhsDetail, rhsConnected) = rhs, lhsTheme === rhsTheme, lhsTitle == rhsTitle, lhsDetail == rhsDetail, lhsConnected == rhsConnected {
                    return true
                } else {
                    return false
                }
            case let .enabled(lhsTheme, lhsText, lhsValue, lhsCreatesNew):
                if case let .enabled(rhsTheme, rhsText, rhsValue, rhsCreatesNew) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue, lhsCreatesNew == rhsCreatesNew {
                    return true
                } else {
                    return false
                }
            case let .serversHeader(lhsTheme, lhsText):
                if case let .serversHeader(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .addProxy(lhsTheme, lhsText, lhsEditing):
                if case let .addProxy(rhsTheme, rhsText, rhsEditing) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsEditing == rhsEditing {
                    return true
                } else {
                    return false
                }
            case let .server(lhsIndex, lhsTheme, lhsStrings, lhsSettings, lhsActive, lhsStatus, lhsEditing, lhsEnabled, lhsAutomatic):
                if case let .server(rhsIndex, rhsTheme, rhsStrings, rhsSettings, rhsActive, rhsStatus, rhsEditing, rhsEnabled, rhsAutomatic) = rhs, lhsIndex == rhsIndex, lhsTheme === rhsTheme, lhsStrings === rhsStrings, lhsSettings == rhsSettings, lhsActive == rhsActive, lhsStatus == rhsStatus, lhsEditing == rhsEditing, lhsEnabled == rhsEnabled, lhsAutomatic == rhsAutomatic {
                    return true
                } else {
                    return false
                }
            case let .shareProxyList(lhsTheme, lhsText):
                if case let .shareProxyList(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .useLocalDNS(lhsTheme, lhsText, lhsValue):
                if case let .useLocalDNS(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .useLocalDNSInfo(lhsTheme, lhsText):
                if case let .useLocalDNSInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .autoRotate(lhsTheme, lhsText, lhsValue):
                if case let .autoRotate(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .autoRotateTimeout(lhsTheme, lhsText, lhsValue):
                if case let .autoRotateTimeout(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .autoRotateTimeoutInfo(lhsTheme, lhsText):
                if case let .autoRotateTimeoutInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .autoRotateInfo(lhsTheme, lhsText):
                if case let .autoRotateInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .autoFetch(lhsTheme, lhsText, lhsValue):
                if case let .autoFetch(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .autoFetchInfo(lhsTheme, lhsText):
                if case let .autoFetchInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .useForCalls(lhsTheme, lhsText, lhsValue):
                if case let .useForCalls(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .useForCallsInfo(lhsTheme, lhsText):
                if case let .useForCallsInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
        }
    }
    
    /// Position in the list; must match the order `proxySettingsControllerEntries` appends rows in. The list diff
    /// relies on `<` matching the order in which entries are appended.
    private var sortRank: Int {
        switch self {
            case .statusCard: return -4
            case .enabled: return -1
            case .serversHeader: return 1
            case .addProxy: return 2
            case .server: return 3
            case .shareProxyList: return 4
            case .useLocalDNS: return 5
            case .useLocalDNSInfo: return 6
            case .autoFetch: return -3
            case .autoFetchInfo: return -2
            case .autoRotate: return 9
            case .autoRotateTimeout: return 10
            case .autoRotateTimeoutInfo: return 11
            case .autoRotateInfo: return 12
            case .useForCalls: return 13
            case .useForCallsInfo: return 14
        }
    }
    
    static func <(lhs: ProxySettingsControllerEntry, rhs: ProxySettingsControllerEntry) -> Bool {
        if case let .server(lhsIndex, _, _, _, _, _, _, _, _) = lhs, case let .server(rhsIndex, _, _, _, _, _, _, _, _) = rhs {
            return lhsIndex < rhsIndex
        }
        return lhs.sortRank < rhs.sortRank
    }
    
    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! ProxySettingsControllerArguments
        switch self {
            case let .statusCard(_, title, _, _):
                // A plain row with the state as its value, not a bold card with an icon: the server it goes through is
                // on the screen it opens, and each saved proxy below shows its own state.
                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: ForkPresentationLanguage.prefersRussianStrings ? "Статус соединения" : "Connection Status", label: title, sectionId: self.section, style: .blocks, action: {
                    arguments.openConnectionStatus()
                })
            case let .enabled(_, text, value, createsNew):
                return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: text, value: value, enableInteractiveChanges: !createsNew, enabled: true, sectionId: self.section, style: .blocks, updated: { value in
                    if createsNew {
                        arguments.presentAddProxyMenu()
                    } else {
                        arguments.toggleEnabled(value)
                    }
                }, tag: ProxySettingsEntryTag.useProxy)
            case let .serversHeader(_, text):
                return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
            case let .addProxy(_, text, editing):
                return ProxySettingsActionItem(presentationData: presentationData, systemStyle: .glass, title: text, icon: .add, sectionId: self.section, editing: editing, action: {
                    arguments.presentAddProxyMenu()
                })
            case let .server(_, theme, strings, settings, active, status, editing, enabled, _):
                return ProxySettingsServerItem(theme: theme, strings: strings, fontSize: presentationData.fontSize, systemStyle: .glass, server: settings, activity: status.activity, active: active, color: enabled ? .accent : .secondary, label: status.text, labelAccent: status.textActive, editing: editing, sectionId: self.section, action: {
                    arguments.activateServer(settings)
                }, infoAction: {
                    arguments.editServer(settings)
                }, setServerWithRevealedOptions: { lhs, rhs in
                    arguments.setServerWithRevealedOptions(lhs, rhs)
                }, removeServer: { _ in
                    arguments.removeServer(settings)
                })
            case let .shareProxyList(_, text):
                return ProxySettingsActionItem(presentationData: presentationData, systemStyle: .glass, title: text, sectionId: self.section, editing: false, action: {
                    arguments.shareProxyList()
                }, tag: ProxySettingsEntryTag.shareList)
            case let .useLocalDNS(_, text, value):
                return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: text, value: value, enableInteractiveChanges: true, enabled: true, sectionId: self.section, style: .blocks, updated: { value in
                    arguments.toggleUseLocalDNS(value)
                })
            case let .useLocalDNSInfo(_, text):
                return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
            case let .autoRotate(_, text, value):
                return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: text, value: value, enableInteractiveChanges: true, enabled: true, sectionId: self.section, style: .blocks, updated: { value in
                    arguments.toggleAutoRotate(value)
                })
            case let .autoRotateTimeout(_, text, value):
                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: text, label: value, labelStyle: .text, sectionId: self.section, style: .blocks, disclosureStyle: .arrow, action: {
                    arguments.openRotationTimeoutPicker()
                })
            case let .autoRotateTimeoutInfo(_, text):
                return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
            case let .autoRotateInfo(_, text):
                return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
            case let .autoFetch(_, text, value):
                return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: text, value: value, enableInteractiveChanges: true, enabled: true, sectionId: self.section, style: .blocks, updated: { value in
                    arguments.toggleAutoFetch(value)
                }, tag: ProxySettingsEntryTag.automaticConnection)
            case let .autoFetchInfo(_, text):
                return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
            case let .useForCalls(_, text, value):
                return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: text, value: value, enableInteractiveChanges: true, enabled: true, sectionId: self.section, style: .blocks, updated: { value in
                    arguments.toggleUseForCalls(value)
                }, tag: ProxySettingsEntryTag.useForCalls)
            case let .useForCallsInfo(_, text):
                return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

private func proxySettingsControllerEntries(theme: PresentationTheme, strings: PresentationStrings, state: ProxySettingsControllerState, proxySettings: ProxySettings, statuses: [ProxyServerSettings: ProxyServerStatus], connectionStatus: ConnectionStatus) -> [ProxySettingsControllerEntry] {
    var entries: [ProxySettingsControllerEntry] = []
    let russian = ForkPresentationLanguage.prefersRussianStrings

    do {
        let title: String
        var connected = false
        switch connectionStatus {
        case .waitingForNetwork:
            title = strings.State_WaitingForNetwork
        case .connecting, .updating:
            title = russian ? "Подключение…" : "Connecting…"
        case .online:
            title = russian ? "Подключено" : "Connected"
            connected = true
        }
        let detail: String
        if proxySettings.enabled, let server = proxySettings.effectiveActiveServer {
            detail = "\(proxyConnectionKindTitle(server.connection)) · \(server.host)"
        } else {
            detail = russian ? "Без прокси" : "No proxy"
        }
        if proxySettings.usesAutomaticProxy, proxySettings.activeServer == nil, case .connecting = connectionStatus {
            entries.append(.statusCard(theme, russian ? "Поиск прокси…" : "Finding a proxy…", detail, false))
        } else {
            entries.append(.statusCard(theme, title, detail, connected))
        }
    }
    let automaticInfo = russian
        ? "BananaGram сам подбирает публичный MTProxy. Оператор прокси видит ваш IP. Звонки могут требовать отдельного маршрута."
        : "BananaGram selects a public MTProxy automatically. The proxy operator can see your IP. Calls may need a separate route."
    entries.append(.autoFetch(theme, ForkProxySettingsStrings.automaticConnectionTitle, proxySettings.usesAutomaticProxy))
    entries.append(.autoFetchInfo(theme, automaticInfo))
    if !proxySettings.usesAutomaticProxy {
        entries.append(.enabled(theme, strings.ChatSettings_ConnectionType_UseProxy, proxySettings.enabled, proxySettings.servers.isEmpty))
    }
    entries.append(.serversHeader(theme, strings.SocksProxySetup_SavedProxies))
    entries.append(.addProxy(theme, strings.SocksProxySetup_AddProxy, state.editing))
    var index = 0
    var existingServers = Set<ProxyServerSettings>()
    let automatic = Set(proxySettings.automaticServers)
    for server in proxySettings.servers {
        if automatic.contains(server) {
            continue
        }
        if !existingServers.insert(server).inserted {
            continue
        }
        let status: ProxyServerStatus = statuses[server] ?? .checking
        let displayStatus: DisplayProxyServerStatus
        if proxySettings.enabled && server == proxySettings.activeServer {
            switch connectionStatus {
                case .waitingForNetwork:
                    displayStatus = DisplayProxyServerStatus(activity: true, text: strings.State_WaitingForNetwork, textActive: false)
                case .connecting, .updating:
                    displayStatus = DisplayProxyServerStatus(activity: true, text: strings.SocksProxySetup_ProxyStatusConnecting, textActive: false)
                case .online:
                    var text = strings.SocksProxySetup_ProxyStatusConnected
                    if case let .available(rtt) = status {
                        let pingTime: Int = Int(rtt * 1000.0)
                        text = text + ", \(strings.SocksProxySetup_ProxyStatusPing("\(pingTime)").string)"
                    }
                    displayStatus = DisplayProxyServerStatus(activity: false, text: text, textActive: true)
            }
        } else if case .web = server.connection {
            // ProxyServersStatuses never pings WEB servers, so consulting `status` here
            // would leave the row reading "checking..." forever. Composed the same way as the
            // active row below, which appends its ping to the type the same way.
            displayStatus = DisplayProxyServerStatus(activity: false, text: "\(strings.SocksProxySetup_ProxyWeb), \(strings.SocksProxySetup_ProxyStatusNotTested)", textActive: false)
        } else {
            var text: String
            switch server.connection {
                case .socks5:
                    text = strings.ChatSettings_ConnectionType_UseSocks5
                case .mtp:
                    text = strings.SocksProxySetup_ProxyTelegram
                case .web:
                    // Unreachable - the branch above catches every WEB server - but naming it
                    // MTProto here would be wrong if that ordering ever changed.
                    text = strings.SocksProxySetup_ProxyWeb
                case .vless:
                    text = "VLESS"
            }
            switch status {
                case .notChecked:
                    displayStatus = DisplayProxyServerStatus(activity: false, text: text, textActive: false)
                case .notAvailable:
                    text = text + ", " + strings.SocksProxySetup_ProxyStatusUnavailable
                    displayStatus = DisplayProxyServerStatus(activity: false, text: text, textActive: false)
                case .checking:
                    text = text + ", " + strings.SocksProxySetup_ProxyStatusChecking
                    displayStatus = DisplayProxyServerStatus(activity: false, text: text, textActive: false)
                case let .available(rtt):
                    let pingTime: Int = Int(rtt * 1000.0)
                    text = text + ", \(strings.SocksProxySetup_ProxyStatusPing("\(pingTime)").string)"
                    displayStatus = DisplayProxyServerStatus(activity: false, text: text, textActive: false)
            }
        }
        entries.append(.server(index, theme, strings, server, server == proxySettings.activeServer, displayStatus, ProxySettingsServerItemEditing(editable: true, editing: state.editing, revealed: state.revealedServer == server), proxySettings.enabled, false))
        index += 1
    }
    if !existingServers.isEmpty {
        entries.append(.shareProxyList(theme, strings.SocksProxySetup_ShareProxyList))
    }
    
    let useLocalDNSTitle: String
    let useLocalDNSInfo: String
    let autoRotateTitle: String
    let autoRotateTimeoutTitle: String
    let autoRotateTimeoutInfo: String
    let autoRotateInfo: String
    if russian {
        useLocalDNSTitle = "Локальный DNS для прокси"
        useLocalDNSInfo = "Резолвить домен прокси через системный DNS вместо Google DoH (быстрее, если DoH недоступен)."
        autoRotateTitle = "Автосмена прокси"
        autoRotateTimeoutTitle = "Таймаут перед сменой"
        autoRotateTimeoutInfo = "Сколько ждать подключения через текущий прокси, прежде чем проверить остальные и переключиться на самый быстрый."
        autoRotateInfo = "При зависании на подключении проверяет сохранённые MTProxy и SOCKS5 и переключается на самый быстрый."
    } else {
        useLocalDNSTitle = "Local DNS for Proxy"
        useLocalDNSInfo = "Resolve proxy hostnames via system DNS instead of Google DoH (avoids DoH timeouts)."
        autoRotateTitle = "Auto-rotate Proxies"
        autoRotateTimeoutTitle = "Switch Timeout"
        autoRotateTimeoutInfo = "How long to wait while connecting via the active proxy before probing the rest and switching to the fastest live one."
        autoRotateInfo = "When stuck connecting via the active proxy, BananaGram probes saved MTProxy and SOCKS5 servers and switches to the fastest available one."
    }
    entries.append(.useLocalDNS(theme, useLocalDNSTitle, proxySettings.useLocalDNSForProxyHosts))
    entries.append(.useLocalDNSInfo(theme, useLocalDNSInfo))
    let rotationEligibleCount = proxySettings.manualRotationEligibleServers.count
    if rotationEligibleCount > 1 && !proxySettings.usesAutomaticProxy {
        entries.append(.autoRotate(theme, autoRotateTitle, proxySettings.autoRotateProxies))
        if proxySettings.autoRotateProxies {
            let timeoutIndex = max(0, min(Int(proxySettings.proxyRotationTimeoutIndex), ProxyRotationTimeouts.seconds.count - 1))
            let timeoutSeconds = ProxyRotationTimeouts.seconds[timeoutIndex]
            let timeoutLabel: String
            if russian {
                timeoutLabel = "\(timeoutSeconds) с"
            } else {
                timeoutLabel = "\(timeoutSeconds) s"
            }
            entries.append(.autoRotateTimeout(theme, autoRotateTimeoutTitle, timeoutLabel))
            entries.append(.autoRotateTimeoutInfo(theme, autoRotateTimeoutInfo))
        }
        entries.append(.autoRotateInfo(theme, autoRotateInfo))
    }
    
    if let activeServer = proxySettings.activeServer {
        switch activeServer.connection {
            case .socks5:
                entries.append(.useForCalls(theme, strings.SocksProxySetup_UseForCalls, proxySettings.useForCalls))
                entries.append(.useForCallsInfo(theme, ForkProxyDescriptionStrings.socks5))
            case .web:
                // With opt-in enabled a missing WEB bridge blocks the call.
                entries.append(.useForCalls(theme, strings.SocksProxySetup_UseForCalls, proxySettings.useForCalls))
                entries.append(.useForCallsInfo(theme, ForkWebProxyStrings.callsNote))
            case .vless:
                entries.append(.useForCalls(theme, strings.SocksProxySetup_UseForCalls, proxySettings.useForCalls))
                let vlessCallsInfo = russian ? "Если включено, для звонка нужен готовый локальный туннель выбранного VLESS-профиля и совместимый режим звонка. Иначе звонок не начнётся. Если выключено, звонки используют системную сеть." : "When enabled, calls require the selected VLESS profile’s local tunnel and a supported call mode. Otherwise the call is blocked. When disabled, calls use the system network."
                entries.append(.useForCallsInfo(theme, vlessCallsInfo))
            case .mtp:
                let title = russian ? "Требовать прокси для звонков" : "Require a proxy for calls"
                let help = russian
                    ? "MTProxy работает только с сообщениями. Если включено, звонки не начнутся. Если выключено, звонки используют системную сеть."
                    : "MTProxy only carries messages. When enabled, calls are blocked. When disabled, calls use the system network."
                entries.append(.useForCalls(theme, title, proxySettings.useForCalls && proxySettings.requireCallProxyAcrossTypes))
                entries.append(.useForCallsInfo(theme, help))
        }
    }

    return entries
}

private struct ProxySettingsControllerState: Equatable {
    var editing: Bool = false
    var revealedServer: ProxyServerSettings? = nil
}

public enum ProxySettingsControllerMode {
    case `default`
    case modal
}

public func proxySettingsController(context: AccountContext, mode: ProxySettingsControllerMode = .default, focusOnItemTag: ProxySettingsEntryTag? = nil) -> ViewController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    return proxySettingsController(accountManager: context.sharedContext.accountManager, sharedContext: context.sharedContext, context: context, network: context.account.network, mode: mode, presentationData: presentationData, updatedPresentationData: context.sharedContext.presentationData, focusOnItemTag: focusOnItemTag)
}

public func proxySettingsController(accountManager: AccountManager<TelegramAccountManagerTypes>, sharedContext: SharedAccountContext, context: AccountContext? = nil, network: Network, mode: ProxySettingsControllerMode, presentationData: PresentationData, updatedPresentationData: Signal<PresentationData, NoError>, focusOnItemTag: ProxySettingsEntryTag? = nil) -> ViewController {
    var pushControllerImpl: ((ViewController) -> Void)?
    var dismissImpl: (() -> Void)?
    var openConnectionStatusImpl: (() -> Void)?
    let stateValue = Atomic(value: ProxySettingsControllerState())
    let statePromise = ValuePromise<ProxySettingsControllerState>(stateValue.with { $0 })
    let updateState: ((ProxySettingsControllerState) -> ProxySettingsControllerState) -> Void = { f in
        var changed = false
        let value = stateValue.modify { current in
            let updated = f(current)
            if updated != current {
                changed = true
            }
            return updated
        }
        if changed {
            statePromise.set(value)
        }
    }
    
    if focusOnItemTag == ProxySettingsEntryTag.edit {
        updateState { state in
            var state = state
            state.editing = true
            return state
        }
    }
    
    var shareProxyListImpl: (() -> Void)?
    var presentAddProxyMenuImpl: (() -> Void)?
    var presentRotationTimeoutPickerImpl: (() -> Void)?

    let arguments = ProxySettingsControllerArguments(toggleEnabled: { value in
        let _ = updateProxySettingsInteractively(accountManager: accountManager, { current in
            var current = current
            if current.autoFetchPublicMtProxy {
                current.setAutoFetchPublicMtProxy(false)
            }
            current.enabled = value
            return current
        }).start()
    }, presentAddProxyMenu: {
        presentAddProxyMenuImpl?()
    }, activateServer: { server in
        let _ = updateProxySettingsInteractively(accountManager: accountManager, { current in
            var current = current
            if current.manualServers.contains(server) {
                current.setAutoFetchPublicMtProxy(false)
                current.activeServer = server
                current.enabled = true
            }
            return current
        }).start()
    }, editServer: { server in
        pushControllerImpl?(proxyServerSettingsController(sharedContext: sharedContext, presentationData: presentationData, updatedPresentationData: updatedPresentationData, accountManager: accountManager, network: network, currentSettings: server))
    }, removeServer: { server in
        let _ = updateProxySettingsInteractively(accountManager: accountManager, { current in
            var current = current
            if let index = current.servers.firstIndex(of: server) {
                current.servers.remove(at: index)
                current.automaticServers.removeAll(where: { $0 == server })
                if current.activeServer == server {
                    current.activeServer = nil
                    current.enabled = false
                }
            }
            return current
        }).start()
    }, setServerWithRevealedOptions: { server, fromServer in
        updateState { state in
            var state = state
            if (server == nil && fromServer == state.revealedServer) || (server != nil && fromServer == nil) {
                state.revealedServer = server
            }
            return state
        }
    }, toggleUseForCalls: { value in
        let _ = updateProxySettingsInteractively(accountManager: accountManager, { current in
            var current = current
            current.setCallProxyRequired(value)
            return current
        }).start()
    }, toggleUseLocalDNS: { value in
        let _ = updateProxySettingsInteractively(accountManager: accountManager, { current in
            var current = current
            current.useLocalDNSForProxyHosts = value
            return current
        }).start()
    }, toggleAutoRotate: { value in
        let _ = updateProxySettingsInteractively(accountManager: accountManager, { current in
            var current = current
            if value {
                current.setAutoFetchPublicMtProxy(false)
            }
            current.autoRotateProxies = value
            return current
        }).start()
    }, openRotationTimeoutPicker: {
        presentRotationTimeoutPickerImpl?()
    }, toggleAutoFetch: { value in
        let _ = updateProxySettingsInteractively(accountManager: accountManager, { current in
            var current = current
            current.setAutoFetchPublicMtProxy(value)
            return current
        }).start()
    }, shareProxyList: {
       shareProxyListImpl?()
    }, openConnectionStatus: {
        openConnectionStatusImpl?()
    })
    
    let proxySettings = Promise<ProxySettings>()
    proxySettings.set(accountManager.sharedData(keys: [SharedDataKeys.proxySettings])
    |> map { sharedData -> ProxySettings in
        if let value = sharedData.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) {
            return value
        } else {
            return ProxySettings.defaultSettings
        }
    })
    
    let statusesContext = ProxyServersStatuses(network: network, servers: proxySettings.get()
    |> map { proxySettings -> [ProxyServerSettings] in
        return proxySettings.servers.filter { !proxySettings.automaticServers.contains($0) }
    })
    
    openConnectionStatusImpl = {
        pushControllerImpl?(proxyConnectionStatusController(presentationData: presentationData, updatedPresentationData: updatedPresentationData, proxySettings: proxySettings.get(), statuses: statusesContext.statuses(), connectionStatus: network.connectionStatus, network: network))
    }

    let signal = combineLatest(updatedPresentationData, statePromise.get(), proxySettings.get(), statusesContext.statuses(), network.connectionStatus)
    |> map { presentationData, state, proxySettings, statuses, connectionStatus -> (ItemListControllerState, (ItemListNodeState, ProxySettingsControllerArguments)) in
        var presentationData = presentationData
        let updatedTheme = presentationData.theme.withModalBlocksBackground()
        presentationData = presentationData.withUpdated(theme: updatedTheme)
        
        var leftNavigationButton: ItemListNavigationButton?
        if case .modal = mode {
            leftNavigationButton = ItemListNavigationButton(content: .icon(.close), style: .regular, enabled: true, action: {
                dismissImpl?()
            })
        }
        
        let rightNavigationButton: ItemListNavigationButton?
        if proxySettings.servers.isEmpty {
            rightNavigationButton = nil
        } else if state.editing {
            rightNavigationButton = ItemListNavigationButton(content: .icon(.done), style: .bold, enabled: true, staysInRow: true, action: {
                updateState { state in
                    var state = state
                    state.editing = false
                    return state
                }
            })
        } else {
            rightNavigationButton = ItemListNavigationButton(content: .text(presentationData.strings.Common_Edit), style: .regular, enabled: true, action: {
                updateState { state in
                    var state = state
                    state.editing = true
                    return state
                }
            })
        }
        
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(presentationData.strings.SocksProxySetup_Title), leftNavigationButton: leftNavigationButton, rightNavigationButton: rightNavigationButton, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: proxySettingsControllerEntries(theme: presentationData.theme, strings: presentationData.strings, state: state, proxySettings: proxySettings, statuses: statuses, connectionStatus: connectionStatus), style: .blocks, ensureVisibleItemTag: focusOnItemTag)
        
        return (controllerState, (listState, arguments))
    }
    
    let controller = ItemListController(presentationData: ItemListPresentationData(presentationData), updatedPresentationData: updatedPresentationData |> map { ItemListPresentationData($0) }, state: signal, tabBarItem: nil)
    controller.navigationPresentation = .modal
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    dismissImpl = { [weak controller] in
        controller?.dismiss()
    }
    controller.setReorderEntry({ (fromIndex: Int, toIndex: Int, entries: [ProxySettingsControllerEntry]) -> Signal<Bool, NoError> in
        let fromEntry = entries[fromIndex]
        guard case let .server(_, _, _, fromServer, _, _, _, _, _) = fromEntry else {
            return .single(false)
        }
        var referenceServer: ProxyServerSettings?
        var beforeAll = false
        var afterAll = false
        if toIndex < entries.count {
            switch entries[toIndex] {
                case let .server(_, _, _, toServer, _, _, _, _, _):
                    referenceServer = toServer
                default:
                    if entries[toIndex] < fromEntry {
                        beforeAll = true
                    } else {
                        afterAll = true
                    }
            }
        } else {
            afterAll = true
        }

        return updateProxySettingsInteractively(accountManager: accountManager, { current in
            var current = current
            if let index = current.servers.firstIndex(of: fromServer) {
                current.servers.remove(at: index)
            }
            if let referenceServer = referenceServer {
                var inserted = false
                for i in 0 ..< current.servers.count {
                    if current.servers[i] == referenceServer {
                        if fromIndex < toIndex {
                            current.servers.insert(fromServer, at: i + 1)
                        } else {
                            current.servers.insert(fromServer, at: i)
                        }
                        inserted = true
                        break
                    }
                }
                if !inserted {
                    current.servers.append(fromServer)
                }
            } else if beforeAll {
                current.servers.insert(fromServer, at: 0)
            } else if afterAll {
                current.servers.append(fromServer)
            }
            return current
        })
    })
    
    shareProxyListImpl = { [weak controller] in
        guard let context = context, let strongController = controller else {
            return
        }
        let _ = (proxySettings.get()
            |> take(1)
            |> deliverOnMainQueue).start(next: { settings in
                var result = ""
                for server in settings.servers {
                    if settings.automaticServers.contains(server) { continue }
                    var string: String
                    switch server.connection {
                    case let .mtp(secret):
                        let secret = MTProxySecret.parseData(secret)?.serializeToString() ?? ""
                        string = "https://t.me/proxy?server=\(server.host)&port=\(server.port)"
                        string += "&secret=\((secret as NSString).addingPercentEncoding(withAllowedCharacters: CharacterSet.urlQueryValueAllowed) ?? "")"
                    case let .socks5(username, password):
                        string = "https://t.me/socks?server=\(server.host)&port=\(server.port)"
                        if let username = username, let password = password {
                            string += "&user=\((username as NSString).addingPercentEncoding(withAllowedCharacters: CharacterSet.urlQueryValueAllowed) ?? "")&pass=\((password as NSString).addingPercentEncoding(withAllowedCharacters: CharacterSet.urlQueryValueAllowed) ?? "")"
                        }
                    case .web:
                        // nil when a stored server no longer canonicalizes. Skip it rather
                        // than contributing an empty entry and a stray blank line.
                        guard let link = webProxySettingsLink(server) else {
                            continue
                        }
                        string = link
                    case let .vless(secret):
                        string = String(data: secret, encoding: .utf8) ?? ""
                    }
                    
                    if !result.isEmpty {
                        result += "\n\n"
                    }
                    result += string
                }
                
                presentExternalShare(context: context, text: result, parentController: strongController)
            })
    }

    presentAddProxyMenuImpl = { [weak controller] in
        guard let strongController = controller else {
            return
        }
        let presentationData = sharedContext.currentPresentationData.with { $0 }
        let addServer: (ProxyServerSettingsPreferredMode) -> Void = { mode in
            pushControllerImpl?(proxyServerSettingsController(sharedContext: sharedContext, presentationData: presentationData, updatedPresentationData: updatedPresentationData, accountManager: accountManager, network: network, currentSettings: nil, preferredInitialMode: mode))
        }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        actionSheet.setItemGroups([ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: "SOCKS5", color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                addServer(.socks5)
            }),
            ActionSheetTextItem(title: ForkProxyDescriptionStrings.Menu.socks5),
            ActionSheetButtonItem(title: presentationData.strings.SocksProxySetup_ProxyTelegram, color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                addServer(.mtp)
            }),
            ActionSheetTextItem(title: ForkProxyDescriptionStrings.Menu.mtp),
            ActionSheetButtonItem(title: "VLESS", color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                addServer(.vless)
            }),
            ActionSheetTextItem(title: ForkProxyDescriptionStrings.Menu.vless),
            ActionSheetButtonItem(title: ForkWebProxyStrings.proxyType, color: .accent, action: { [weak actionSheet, weak strongController] in
                actionSheet?.dismissAnimated()
                // If there are catalog entries, offer a pick sheet; otherwise go straight to manual.
                let bootstrap = WebProxyCatalog.bootstrapEntries
                if bootstrap.isEmpty {
                    addServer(.web)
                    return
                }
                // Offer catalog + manual option.
                WebProxyCatalog.load { entries in
                    guard let controller = strongController else { return }
                    let sheet = ActionSheetController(presentationData: presentationData)
                    var items: [ActionSheetItem] = [ActionSheetTextItem(title: ForkWebProxyStrings.catalogTitle)]
                    for entry in entries {
                        items.append(ActionSheetButtonItem(title: entry.title, color: .accent, action: { [weak sheet] in
                            sheet?.dismissAnimated()
                            guard let parsedSecret = MTProxySecret.parse(entry.secretHex),
                                  isSupportedWebProxySecret(parsedSecret.serialize()) else {
                                addServer(.web)
                                return
                            }
                            let server = ProxyServerSettings(host: entry.host, port: 443, connection: .web(secret: parsedSecret.serialize()))
                            let _ = updateProxySettingsInteractively(accountManager: accountManager, { current in
                                var current = current
                                if !current.servers.contains(server) {
                                    current.servers.insert(server, at: 0)
                                }
                                current.activeServer = server
                                current.enabled = true
                                return current
                            }).start()
                        }))
                    }
                    items.append(ActionSheetButtonItem(title: ForkWebProxyStrings.catalogManual, color: .accent, action: { [weak sheet] in
                        sheet?.dismissAnimated()
                        addServer(.web)
                    }))
                    sheet.setItemGroups([
                        ActionSheetItemGroup(items: items),
                        ActionSheetItemGroup(items: [
                            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in
                                sheet?.dismissAnimated()
                            })
                        ])
                    ])
                    controller.present(sheet, in: .window(.root))
                }
            }),
            ActionSheetTextItem(title: ForkProxyDescriptionStrings.Menu.web),
        ]), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        strongController.present(actionSheet, in: .window(.root))
    }

    presentRotationTimeoutPickerImpl = { [weak controller] in
        guard let strongController = controller else {
            return
        }
        let presentationData = sharedContext.currentPresentationData.with { $0 }
        let preferRussian = ForkPresentationLanguage.prefersRussianStrings
        let _ = (proxySettings.get()
        |> take(1)
        |> deliverOnMainQueue).start(next: { settings in
            let actionSheet = ActionSheetController(presentationData: presentationData)
            var items: [ActionSheetItem] = []
            for (index, seconds) in ProxyRotationTimeouts.seconds.enumerated() {
                let title: String
                if preferRussian {
                    title = "\(seconds) с"
                } else {
                    title = "\(seconds) s"
                }
                let selected = Int32(index) == settings.proxyRotationTimeoutIndex
                items.append(ActionSheetButtonItem(title: selected ? "✓ \(title)" : title, color: .accent, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                    let _ = updateProxySettingsInteractively(accountManager: accountManager, { current in
                        var current = current
                        current.proxyRotationTimeoutIndex = Int32(index)
                        return current
                    }).start()
                }))
            }
            actionSheet.setItemGroups([
                ActionSheetItemGroup(items: items),
                ActionSheetItemGroup(items: [
                    ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                        actionSheet?.dismissAnimated()
                    })
                ])
            ])
            strongController.present(actionSheet, in: .window(.root))
        })
    }

    if let focusOnItemTag {
        var didFocusOnItem = false
        controller.afterTransactionCompleted = { [weak controller] in
            if !didFocusOnItem, let controller {
                controller.forEachItemNode { itemNode in
                    if let itemNode = itemNode as? ItemListItemNode, let tag = itemNode.tag, tag.isEqual(to: focusOnItemTag) {
                        didFocusOnItem = true
                        itemNode.displayHighlight()
                    }
                }
            }
        }
    }
    
    return controller
}
