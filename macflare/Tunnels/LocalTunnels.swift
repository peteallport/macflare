//
//  LocalTunnels.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation

struct TunnelFile: Hashable, Sendable, Identifiable {
    let url: URL
    let tunnel: String
    let source: String
    var accountID: String?
    var id: URL { url }

    /// Do not follow arbitrary paths from YAML during discovery. Only inspect the
    /// standard adjacent credential for a UUID in a folder already granted.
    private static func owner(_ url: URL, tunnel: String, config: TunnelValue) -> String? {
        guard let uuid = UUID(uuidString: tunnel), let path = config["credentials-file"]?.text else { return nil }
        let adjacent = url.deletingLastPathComponent().appending(path: tunnel + ".json")
        guard adjacent.path == path,
              let info = try? adjacent.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false, (info.fileSize ?? .max) < 16384,
              let data = try? Data(contentsOf: adjacent),
              let credential = try? JSONDecoder().decode(LocalCredential.self, from: data),
              UUID(uuidString: credential.TunnelID) == uuid, !credential.TunnelSecret.isEmpty else { return nil }
        return credential.AccountTag
    }

    static func read(_ url: URL) throws -> Self {
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              (attributes.fileSize ?? .max) <= 1_048_576 else { throw TunnelProblem.invalid }
        let source = try String(contentsOf: url, encoding: .utf8)
        let config = try TunnelYAML.decode(source)
        guard let tunnel = config["tunnel"]?.text, !tunnel.isEmpty else { throw TunnelProblem.invalid }
        guard config["token"] == nil, config["credentials-contents"] == nil else {
            throw TunnelProblem("Use a separate credential file before opening this configuration.")
        }
        return Self(url: url, tunnel: tunnel, source: source, accountID: owner(url, tunnel: tunnel, config: config))
    }

    func save(_ updated: String) throws {
        let new = try TunnelYAML.decode(updated).validated()
        guard new["token"] == nil, new["credentials-contents"] == nil, new["tunnel"]?.text == tunnel else { throw TunnelProblem("Changing the tunnel identity in place is unsafe.") }
        guard try Self.read(url).source == source else { throw TunnelProblem.changed }
        try Data(updated.utf8).write(to: url, options: .atomic)
        guard try Self.read(url).source == updated else { throw TunnelProblem.unconfirmed }
    }

    func remove() throws {
        guard try Self.read(url) == self else { throw TunnelProblem.changed }
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}

/// Retain access only for folders the user explicitly selected. The app needs
/// the scope for the lifetime of any connector reading its configuration.
@MainActor
final class TunnelFolders {
    static let shared = TunnelFolders()
    private let key = "tunnels.folders"
    private var grants = Set<URL>()
    private var expired = false
    static let managed = URL.applicationSupportDirectory.appending(path: "Macflare/Tunnels", directoryHint: .isDirectory)

    init() {
        for data in UserDefaults.standard.array(forKey: key) as? [Data] ?? [] {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                  relativeTo: nil, bookmarkDataIsStale: &stale), url.startAccessingSecurityScopedResource() {
                grants.insert(url)
            } else { expired = true }
        }
    }

    func grant(_ url: URL) throws {
        if grants.contains(url) { return }
        let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        var list = UserDefaults.standard.array(forKey: key) as? [Data] ?? []
        list.append(data)
        UserDefaults.standard.set(list, forKey: key)
        _ = url.startAccessingSecurityScopedResource()
        grants.insert(url)
    }

    func scan() -> (files: [TunnelFile], partial: Bool) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var folders = grants
        folders.insert(Self.managed)
        folders.insert(home.appending(path: ".cloudflared"))
        folders.insert(URL(filePath: "/etc/cloudflared"))
        folders.insert(URL(filePath: "/usr/local/etc/cloudflared"))
        folders.insert(URL(filePath: "/opt/homebrew/etc/cloudflared"))
        var files = [URL: TunnelFile]()
        var partial = expired || (grants.isEmpty && home.path.contains("/Library/Containers/"))
        for folder in folders {
            do {
                let contents = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                for url in contents where ["yml", "yaml"].contains(url.pathExtension.lowercased()) {
                    do { files[url.standardizedFileURL] = try TunnelFile.read(url) }
                    catch { partial = true }
                }
            } catch CocoaError.fileReadNoSuchFile {
                continue
            } catch { partial = true }
        }
        return (files.values.sorted { $0.url.path < $1.url.path }, partial)
    }
}

struct ConnectorObservation: Sendable, Identifiable, Equatable {
    var id: Int { port }
    let port: Int
    let tunnel: String?
    let connector: String?
    let quick: URL?
    let ready: Bool

    static func quickURL(_ value: String) -> URL? {
        let host = value.hasPrefix("https://") ? String(value.dropFirst(8)).lowercased() : value.lowercased()
        guard host.range(of: #"^[a-z0-9][a-z0-9-]{0,62}\.trycloudflare\.com$"#, options: .regularExpression) != nil,
              !host.contains(where: \.isWhitespace) else { return nil }
        return URL(string: "https://" + host)
    }
}

private final class LocalOnlyDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum ConnectorDiscovery {
    static let ports = Set(20241 ... 20245)
    private struct Diagnostic: Decodable { let tunnelID: String?; let connectorID: String? }
    private struct Quick: Decodable { let hostname: String }

    static func scan(extra: Set<Int>) async -> [ConnectorObservation] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 1
        configuration.timeoutIntervalForResource = 2
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration, delegate: LocalOnlyDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return await withTaskGroup(of: ConnectorObservation?.self) { group in
            for port in ports.union(extra) where (1 ... 65535).contains(port) {
                group.addTask { await inspect(session, port: port) }
            }
            var rows = [ConnectorObservation]()
            for await result in group { if let result { rows.append(result) } }
            return rows.sorted { $0.port < $1.port }
        }
    }

    private static func inspect(_ session: URLSession, port: Int) async -> ConnectorObservation? {
        func read(_ path: String) async -> Data? {
            guard let url = URL(string: "http://127.0.0.1:\(port)/\(path)"),
                  let (bytes, response) = try? await session.bytes(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            var result = Data()
            do {
                for try await byte in bytes {
                    guard result.count < 65536 else { return nil }
                    result.append(byte)
                }
            } catch { return nil }
            return result
        }
        let decoder = JSONDecoder()
        let diagnostic = await read("diag/tunnel").flatMap { try? decoder.decode(Diagnostic.self, from: $0) }
        let quick = await read("quicktunnel").flatMap { try? decoder.decode(Quick.self, from: $0) }
        let url = quick.flatMap { ConnectorObservation.quickURL($0.hostname) }
        let tunnel = diagnostic?.tunnelID.flatMap(UUID.init(uuidString:))?.uuidString.lowercased()
        guard url != nil || tunnel != nil else { return nil }
        let ready = await read("ready") != nil
        return ConnectorObservation(port: port, tunnel: url == nil ? tunnel : nil,
                                    connector: diagnostic?.connectorID, quick: url, ready: ready)
    }
}

enum TunnelFilter: String, CaseIterable {
    case all = "All", account = "Selected Account", mac = "This Mac"
}

struct TunnelRow: Identifiable {
    let id: String
    var named: NamedTunnel?
    var files = [TunnelFile]()
    var observations = [ConnectorObservation]()
    var running = [ConnectorSession]()
    var savedName: String?
    var quick: URL? { observations.compactMap(\.quick).first }
    var local: Bool { savedName != nil || !files.isEmpty || !observations.isEmpty || !running.isEmpty }
    var title: String { named?.name ?? savedName ?? quick?.host ?? files.first?.tunnel ?? running.first?.name ?? id }
    var state: String {
        if observations.contains(where: \.ready) { return "Running" }
        if !observations.isEmpty { return "Connecting" }
        if !running.isEmpty { return "Starting" }
        return !local ? "—" : "Configured"
    }

    static func combine(named: [NamedTunnel], files: [TunnelFile], observations: [ConnectorObservation],
                        running: [ConnectorSession], saved: [String: String] = [:], filter: TunnelFilter) -> [Self] {
        var rows = [String: Self]()
        func identity(_ raw: String) -> String {
            UUID(uuidString: raw)?.uuidString.lowercased() ?? raw
        }
        for item in named {
            let key = identity(item.id)
            rows[key] = TunnelRow(id: key, named: item)
        }
        for (id, name) in saved {
            rows[id, default: TunnelRow(id: id)].savedName = name
        }
        for file in files {
            let sameOwner = file.accountID == nil || rows[identity(file.tunnel)]?.named?.account_tag == nil
                || rows[identity(file.tunnel)]?.named?.account_tag == file.accountID
            let key = UUID(uuidString: file.tunnel) == nil || !sameOwner ? file.url.path : identity(file.tunnel)
            rows[key, default: TunnelRow(id: key)].files.append(file)
        }
        for session in running {
            let key = identity(session.id)
            rows[key, default: TunnelRow(id: key)].running.append(session)
        }
        for info in observations {
            let key = info.tunnel.map(identity) ?? running.first(where: { $0.port == info.port })?.id ?? "quick-\(info.port)"
            rows[key, default: TunnelRow(id: key)].observations.append(info)
        }
        return rows.values.filter {
            switch filter {
            case .all: true
            case .account: $0.named != nil
            case .mac: $0.local
            }
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
