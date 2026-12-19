// Created by Peter C. Allport on 12/18/26.

import Foundation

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
