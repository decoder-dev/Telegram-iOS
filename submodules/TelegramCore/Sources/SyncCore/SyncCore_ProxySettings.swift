import Foundation
import Postbox
import WebProxyTransport
import TelegramVLESS

public enum ProxyServerConnection: Equatable, Hashable, Codable {
    case socks5(username: String?, password: String?)
    case mtp(secret: Data)
    case web(secret: Data, path: String = "")
    /// The persisted tag 3 belongs to BananaGram VLESS profiles.
    case vless(secret: Data)
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        switch try container.decode(Int32.self, forKey: "_t") {
            case 0:
                self = .socks5(username: try container.decodeIfPresent(String.self, forKey: "username"), password: try container.decodeIfPresent(String.self, forKey: "password"))
            case 1:
                self = .mtp(secret: try container.decode(Data.self, forKey: "secret"))
            case 2:
                self = .web(secret: try container.decode(Data.self, forKey: "secret"), path: "")
            case 3:
                // Official Telegram also used 3 for a Web proxy with a required path.
                // The presence of that field disambiguates imported official profiles.
                if let path = try container.decodeIfPresent(String.self, forKey: "path") {
                    self = .web(secret: try container.decode(Data.self, forKey: "secret"), path: path)
                } else {
                    self = .vless(secret: try container.decode(Data.self, forKey: "secret"))
                }
            case 4:
                self = .web(secret: try container.decode(Data.self, forKey: "secret"), path: try container.decode(String.self, forKey: "path"))
            default:
                self = .socks5(username: nil, password: nil)
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        switch self {
            case let .socks5(username, password):
                try container.encode(0 as Int32, forKey: "_t")
                try container.encodeIfPresent(username, forKey: "username")
                try container.encodeIfPresent(password, forKey: "password")
            case let .mtp(secret):
                try container.encode(1 as Int32, forKey: "_t")
                try container.encode(secret, forKey: "secret")
            case let .web(secret, path):
                try container.encode((path.isEmpty ? 2 : 4) as Int32, forKey: "_t")
                try container.encode(secret, forKey: "secret")
                if !path.isEmpty {
                    try container.encode(path, forKey: "path")
                }
            case let .vless(secret):
                try container.encode(3 as Int32, forKey: "_t")
                try container.encode(secret, forKey: "secret")
        }
    }
    
    public var isWebProxy: Bool {
        if case .web = self {
            return true
        }
        return false
    }
    
    public var isVlessProxy: Bool {
        if case .vless = self {
            return true
        }
        return false
    }
}

public struct ProxyServerSettings: Codable, Equatable, Hashable {
    public let host: String
    public let port: Int32
    public let connection: ProxyServerConnection
    
    public init(host: String, port: Int32, connection: ProxyServerConnection) {
        self.host = host
        if case .web = connection {
            self.port = 443
        } else {
            self.port = port
        }
        self.connection = connection
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        let host = (try? container.decode(String.self, forKey: "host")) ?? ""
        let port = (try? container.decode(Int32.self, forKey: "port")) ?? 0
        let connection: ProxyServerConnection
        if let username = try container.decodeIfPresent(String.self, forKey: "username") {
            connection = .socks5(username: username, password: try container.decodeIfPresent(String.self, forKey: "password"))
        } else {
            connection = (try? container.decodeIfPresent(ProxyServerConnection.self, forKey: "connection")) ?? ProxyServerConnection.socks5(username: nil, password: nil)
        }
        self.init(host: host, port: port, connection: connection)
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.host, forKey: "host")
        try container.encode(self.port, forKey: "port")
        try container.encode(self.connection, forKey: "connection")
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(self.host)
        hasher.combine(self.port)
        hasher.combine(self.connection)
    }
}

/// SOCKS5 settings pointing at the WEB sidecar's local SOCKS5 bridge — for consumers that speak
/// SOCKS5 but not MTProto (tgcalls). Non-nil only while a WEB proxy is active AND its relay has
/// advertised arbitrary stream targets; callers must fall back to their un-proxied behavior on
/// nil rather than fail.
public func webProxySidecarCallProxySettings() -> ProxyServerSettings? {
    guard let bridge = WebProxyManager.shared.activeSocksBridgeEndpoint else {
        return nil
    }
    return ProxyServerSettings(host: bridge.host, port: Int32(bridge.port), connection: .socks5(username: bridge.username, password: bridge.password))
}

/// Android-style wait-before-probe values for manual proxy rotation (`ProxyRotationController`).
public enum ProxyRotationTimeouts {
    public static let seconds: [Int32] = [5, 10, 15, 30, 60]
    public static let defaultIndex: Int32 = 0
    
    public static func timeoutSeconds(at index: Int32) -> Double {
        let clamped = max(0, min(Int(index), seconds.count - 1))
        return Double(seconds[clamped])
    }
}

public struct ProxySettings: Codable, Equatable {
    private struct SavedProxySelection: Codable, Equatable {
        let enabled: Bool
        let server: ProxyServerSettings?
        let autoRotate: Bool
    }

    private var savedProxySelection: SavedProxySelection?
    public var enabled: Bool
    public var servers: [ProxyServerSettings]
    public var activeServer: ProxyServerSettings?
    public var useForCalls: Bool
    /// Resolve SOCKS/MTProxy hostnames via system DNS (skip Google DoH-first).
    public var useLocalDNSForProxyHosts: Bool
    /// When stuck connecting via the active proxy, probe saved servers and switch to the lowest-latency live one.
    public var autoRotateProxies: Bool
    /// Index into `ProxyRotationTimeouts.seconds` (5/10/15/30/60 s wait while connecting via proxy).
    public var proxyRotationTimeoutIndex: Int32
    /// Fetch public MTProxy servers, probe RTT, and fail over to the fastest live one.
    public var autoFetchPublicMtProxy: Bool
    /// Servers last pulled by auto-fetch (kept separate from manually added entries).
    public var automaticServers: [ProxyServerSettings]
    /// Native WebSocket MTProto transport (routes traffic through `kwsN.web.telegram.org/apiws` instead
    /// of a raw TCP socket). Independent of `enabled`/`servers`/`activeServer` — it changes how MtProtoKit
    /// opens its socket, not which SOCKS5/MTProxy server is used. See docs/websocket-transport.md.
    public var webSocketTransportEnabled: Bool
    /// When true, falls back to MtProtoKit's normal TCP transport after repeated WebSocket endpoint
    /// failures for the rest of the session. When false, the app keeps retrying WebSocket endpoints only
    /// (appropriate when the user's whole point is bypassing TCP-level blocking).
    public var webSocketFallbackToDirect: Bool
    
    public static var defaultSettings: ProxySettings {
        // `useForCalls: true` so a new install (or a first write of never-stored prefs) routes
        // VoIP through the proxy once one is enabled. Existing accounts keep whatever was last
        // encoded in SharedData — `init(from:)` reads the stored Int32 and does not consult this.
        return ProxySettings(enabled: false, servers: [], activeServer: nil, useForCalls: true, useLocalDNSForProxyHosts: false, autoRotateProxies: false, proxyRotationTimeoutIndex: ProxyRotationTimeouts.defaultIndex, autoFetchPublicMtProxy: false, automaticServers: [], webSocketTransportEnabled: true, webSocketFallbackToDirect: true)
    }
    
    public init(enabled: Bool, servers: [ProxyServerSettings], activeServer: ProxyServerSettings?, useForCalls: Bool, useLocalDNSForProxyHosts: Bool = false, autoRotateProxies: Bool = false, proxyRotationTimeoutIndex: Int32 = ProxyRotationTimeouts.defaultIndex, autoFetchPublicMtProxy: Bool = false, automaticServers: [ProxyServerSettings] = [], webSocketTransportEnabled: Bool = true, webSocketFallbackToDirect: Bool = true) {
        self.enabled = enabled
        self.servers = servers
        self.activeServer = activeServer
        self.useForCalls = useForCalls
        self.useLocalDNSForProxyHosts = useLocalDNSForProxyHosts
        self.autoRotateProxies = autoRotateProxies
        self.proxyRotationTimeoutIndex = proxyRotationTimeoutIndex
        self.autoFetchPublicMtProxy = autoFetchPublicMtProxy
        self.automaticServers = automaticServers
        self.webSocketTransportEnabled = webSocketTransportEnabled
        self.webSocketFallbackToDirect = webSocketFallbackToDirect
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.enabled = ((try? container.decode(Int32.self, forKey: "enabled")) ?? 0) != 0
        self.servers = try container.decode([ProxyServerSettings].self, forKey: "servers")
        self.activeServer = try container.decodeIfPresent(ProxyServerSettings.self, forKey: "activeServer")
        self.useForCalls = ((try? container.decode(Int32.self, forKey: "useForCalls")) ?? 0) != 0
        self.useLocalDNSForProxyHosts = ((try? container.decode(Int32.self, forKey: "useLocalDNSForProxyHosts")) ?? 0) != 0
        self.autoRotateProxies = ((try? container.decode(Int32.self, forKey: "autoRotateProxies")) ?? 0) != 0
        self.proxyRotationTimeoutIndex = (try? container.decode(Int32.self, forKey: "proxyRotationTimeoutIndex")) ?? ProxyRotationTimeouts.defaultIndex
        if let stored = try? container.decode(Int32.self, forKey: "autoFetchMtProxy") {
            self.autoFetchPublicMtProxy = stored != 0
        } else {
            // No stored value means the user never opted in — including every account upgrading
            // from a build without this feature. Defaulting to true here would route their
            // traffic through a public proxy they never chose, on the first launch after update.
            self.autoFetchPublicMtProxy = false
        }
        self.automaticServers = (try? container.decode([ProxyServerSettings].self, forKey: "automaticServers")) ?? []
        self.savedProxySelection = try? container.decode(SavedProxySelection.self, forKey: "savedProxySelection")
        // Fork invariant: WebSocket MTProto transport is always on (no settings toggle).
        self.webSocketTransportEnabled = true
        self.webSocketFallbackToDirect = ((try? container.decode(Int32.self, forKey: "webSocketFallbackToDirect")) ?? 1) != 0
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode((self.enabled ? 1 : 0) as Int32, forKey: "enabled")
        try container.encode(self.servers, forKey: "servers")
        try container.encodeIfPresent(self.activeServer, forKey: "activeServer")
        try container.encode((self.useForCalls ? 1 : 0) as Int32, forKey: "useForCalls")
        try container.encode((self.useLocalDNSForProxyHosts ? 1 : 0) as Int32, forKey: "useLocalDNSForProxyHosts")
        try container.encode((self.autoRotateProxies ? 1 : 0) as Int32, forKey: "autoRotateProxies")
        try container.encode(self.proxyRotationTimeoutIndex, forKey: "proxyRotationTimeoutIndex")
        // Key name is "autoFetchMtProxy" because that is what init(from:) reads; a second copy
        // under "autoFetchPublicMtProxy" was written here and never read by anything.
        try container.encode((self.autoFetchPublicMtProxy ? 1 : 0) as Int32, forKey: "autoFetchMtProxy")
        try container.encode(self.automaticServers, forKey: "automaticServers")
        try container.encodeIfPresent(self.savedProxySelection, forKey: "savedProxySelection")
        try container.encode((self.webSocketTransportEnabled ? 1 : 0) as Int32, forKey: "webSocketTransportEnabled")
        try container.encode((self.webSocketFallbackToDirect ? 1 : 0) as Int32, forKey: "webSocketFallbackToDirect")
    }
    
    public var effectiveActiveServer: ProxyServerSettings? {
        if self.enabled, let activeServer = self.activeServer {
            return activeServer
        } else {
            return nil
        }
    }
    
    /// Manually added servers (excludes auto-fetched MTProxy entries hidden from the list).
    public var manualServers: [ProxyServerSettings] {
        let automatic = Set(self.automaticServers)
        return self.servers.filter { !automatic.contains($0) }
    }
    
    /// Saved servers eligible for ping-based auto-rotation (manual MTProxy and SOCKS5).
    public var manualRotationEligibleServers: [ProxyServerSettings] {
        return self.manualServers.filter { server in
            switch server.connection {
                case .socks5, .mtp:
                    return true
                case .web, .vless:
                    return false
            }
        }
    }
    
    public var usesAutomaticProxy: Bool {
        return self.enabled && self.autoFetchPublicMtProxy
            && (self.activeServer == nil || self.activeServer.map(self.automaticServers.contains) == true)
    }

    /// Temporarily switch to automatic MTProxy selection and restore the previous route on exit.
    public mutating func setAutoFetchPublicMtProxy(_ enabled: Bool) {
        let wasAutomatic = self.autoFetchPublicMtProxy
        let automatic = Set(self.automaticServers)
        self.autoFetchPublicMtProxy = enabled
        if enabled {
            let hasManualSelection = self.activeServer.map { !automatic.contains($0) } ?? false
            if !wasAutomatic || hasManualSelection {
                self.savedProxySelection = SavedProxySelection(
                    enabled: self.enabled,
                    server: self.activeServer,
                    autoRotate: self.autoRotateProxies
                )
                self.activeServer = nil
            }
            self.enabled = true
            self.autoRotateProxies = false
            return
        }
        if !automatic.isEmpty {
            self.servers = self.servers.filter { !automatic.contains($0) }
        }
        self.automaticServers = []
        if let saved = self.savedProxySelection {
            self.savedProxySelection = nil
            let currentManual = self.activeServer.flatMap { automatic.contains($0) ? nil : $0 }
            if currentManual == nil {
                self.activeServer = saved.server.flatMap { self.servers.contains($0) ? $0 : nil }
                self.enabled = saved.enabled && self.activeServer != nil
            }
            self.autoRotateProxies = saved.autoRotate
        } else if let active = self.activeServer, automatic.contains(active) {
            self.activeServer = self.servers.first
            self.enabled = self.activeServer != nil
        } else if wasAutomatic, self.activeServer == nil {
            self.enabled = false
        }
    }
}
