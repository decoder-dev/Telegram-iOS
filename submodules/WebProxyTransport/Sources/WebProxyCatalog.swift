import Foundation

/// A single entry in the WEB-proxy public catalog.
public struct WebProxyCatalogEntry: Equatable, Decodable {
    public var title: String
    public var host: String
    /// Raw hex of the proxy secret (`dd…` or `ee…` prefix).
    public var secretHex: String

    public init(title: String, host: String, secretHex: String) {
        self.title = title
        self.host = host
        self.secretHex = secretHex
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.title = try container.decode(String.self, forKey: .title)
        self.host = try container.decode(String.self, forKey: .host)
        // Accept both `secret` and `secretHex` in the JSON.
        let hex = (try? container.decode(String.self, forKey: .secretHex))
            ?? (try? container.decode(String.self, forKey: .secret))
            ?? ""
        self.secretHex = hex
    }

    private enum CodingKeys: String, CodingKey {
        case title, host, secretHex, secret
    }
}

/// Hardcoded bootstrap list + optional remote directory URLs.
/// Operator fills real entries before shipping; empty keeps the catalog UI hidden by default.
public enum WebProxyCatalogBootstrap {
    public static let entries: [WebProxyCatalogEntry] = [
        // WebProxyCatalogEntry(title: "Example", host: "mask.example.com", secretHex: "dd..."),
    ]

    public static let directoryURLs: [String] = [
        // "https://cdn.example.com/webproxy/catalog.json",
    ]
}

private struct CatalogDirectory: Decodable {
    struct Item: Decodable {
        let title: String
        let host: String
        // server-side can use either key
        let secretHex: String?
        let secret: String?
        var resolvedSecret: String { secretHex ?? secret ?? "" }
    }
    let proxies: [Item]
}

/// Per-request timeout flag so abandoning one mirror URL never discards later mirrors.
private final class RequestCancellationState: @unchecked Sendable {
    private let lock = NSLock()
    private var abandoned = false

    func isAbandoned() -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.abandoned
    }

    func markAbandoned() {
        self.lock.lock()
        self.abandoned = true
        self.lock.unlock()
    }
}

/// Holds one catalog fetch's merge state so the `@Sendable` `URLSession` completion never
/// mutates captured locals. All access goes through `NSLock`.
private final class CatalogFetchAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [WebProxyCatalogEntry]
    private var seen: Set<String>

    init(entries: [WebProxyCatalogEntry]) {
        self.entries = entries
        self.seen = Set(entries.map { $0.host.lowercased() })
    }

    func appendIfNotAbandoned(_ items: [CatalogDirectory.Item], requestState: RequestCancellationState) {
        guard !requestState.isAbandoned() else {
            return
        }
        self.lock.lock()
        defer { self.lock.unlock() }
        guard !requestState.isAbandoned() else {
            return
        }
        for item in items {
            guard !item.host.isEmpty, !item.resolvedSecret.isEmpty,
                  WebProxyHostname.isValid(item.host),
                  self.seen.insert(item.host.lowercased()).inserted else {
                continue
            }
            self.entries.append(WebProxyCatalogEntry(title: item.title.isEmpty ? item.host : item.title,
                                                    host: item.host,
                                                    secretHex: item.resolvedSecret))
        }
    }

    func snapshot() -> [WebProxyCatalogEntry] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.entries
    }
}

/// Loads WEB-proxy catalog entries (bootstrap first, then remote).
public enum WebProxyCatalog {
    /// Instant access: bootstrap entries only (no network).
    public static var bootstrapEntries: [WebProxyCatalogEntry] {
        return WebProxyCatalogBootstrap.entries
    }

    /// Merge bootstrap + fetched lists and return via callback on the main queue.
    /// Dedupes by lowercase host. Fetch is best-effort; if all URLs fail returns bootstrap only.
    public static func load(completion: @escaping ([WebProxyCatalogEntry]) -> Void) {
        let urls = WebProxyCatalogBootstrap.directoryURLs
        guard !urls.isEmpty else {
            DispatchQueue.main.async { completion(WebProxyCatalogBootstrap.entries) }
            return
        }
        DispatchQueue.global(qos: .utility).async {
            let accumulator = CatalogFetchAccumulator(entries: WebProxyCatalogBootstrap.entries)
            for urlString in urls {
                guard let url = URL(string: urlString) else { continue }
                let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
                let sema = DispatchSemaphore(value: 0)
                let requestState = RequestCancellationState()
                let task = URLSession.shared.dataTask(with: req) { data, response, _ in
                    defer { sema.signal() }
                    guard !requestState.isAbandoned() else {
                        return
                    }
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                          let data = data,
                          let dir = try? JSONDecoder().decode(CatalogDirectory.self, from: data) else { return }
                    accumulator.appendIfNotAbandoned(dir.proxies, requestState: requestState)
                }
                task.resume()
                if sema.wait(timeout: .now() + 12) == .timedOut {
                    requestState.markAbandoned()
                    task.cancel()
                }
            }
            let snapshot = accumulator.snapshot()
            DispatchQueue.main.async { completion(snapshot) }
        }
    }
}
