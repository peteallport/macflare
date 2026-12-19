//
//  TunnelAPI.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation

struct NamedTunnel: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var status: String?
    var config_src: String?
    var remote_config: Bool?
    var account_tag: String?

    var remote: Bool { config_src == "cloudflare" || remote_config == true }
}

struct TunnelConnector: Identifiable, Decodable, Sendable {
    let id: String
    let conns: [Connection]?

    struct Connection: Decodable, Sendable {
        let colo_name: String?
    }

    var locations: [String] { Set((conns ?? []).compactMap(\.colo_name)).sorted() }
}

struct PrivateRoute: Codable, Identifiable, Equatable, Sendable {
    var id: String?
    var tunnel_id: String
    var hostname: String?
    var network: String?
    var virtual_network_id: String?
    var comment: String?

    var target: String { hostname ?? network ?? "" }
    var path: String { hostname == nil ? "teamnet/routes" : "zerotrust/routes/hostname" }
}

struct TunnelZone: Decodable, Sendable {
    let id: String
    let name: String
}

struct TunnelRecord: Codable, Equatable, Sendable {
    var id: String?
    let name: String
    let content: String
    let type: String
    let proxied: Bool?
    var modified_on: String?
}

struct DNSChange: Identifiable, Equatable, Sendable {
    let zone: String
    let record: TunnelRecord
    var id: String { record.name }
    var removing: Bool { record.id != nil }
}

private struct TunnelResponse<T: Decodable>: Decodable {
    struct Info: Decodable {
        let page: Int?
        let per_page: Int?
        let total_pages: Int?
        let total_count: Int?
    }
    let result: T
    let success: Bool
    let result_info: Info?
}

@MainActor
struct TunnelAPI {
    let client: CloudflareAPIClient
    let account: String
    private var root: String { "accounts/\(account)" }

    private func request<T: Decodable>(_ path: String, _ method: String = "GET",
                                       query: [String: String] = [:], body: (any Encodable)? = nil,
                                       as type: T.Type) async throws -> TunnelResponse<T> {
        let parts = path.components(separatedBy: "/")
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("%") }),
              var components = URLComponents(url: client.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        else { throw TunnelProblem.invalid }
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = components.url else { throw TunnelProblem.invalid }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let body {
            req.httpBody = try JSONEncoder().encode(body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data = try await client.send(req, resource: true)
        guard let response = try? JSONDecoder().decode(TunnelResponse<T>.self, from: data),
              response.success else { throw TunnelProblem.unconfirmed }
        return response
    }

    private func list<T: Decodable & Identifiable>(_ path: String, _ query: [String: String], as type: T.Type,
                                                   totalIncludesUnmatched: Bool = false) async throws -> [T] {
        var seen = Set<T.ID>()
        var rows = [T]()
        let pageSize = 50
        for page in 1 ... 1000 {
            var q = query
            q["page"] = String(page)
            q["per_page"] = String(pageSize)
            let response = try await request(path, query: q, as: [T].self)
            let info = response.result_info
            guard info?.page == nil || info?.page == page,
                  response.result.allSatisfy({ seen.insert($0.id).inserted }) else { throw TunnelProblem.unconfirmed }
            rows += response.result
            // Filtered tunnel, route, and virtual network listings can report account-wide totals.
            if totalIncludesUnmatched {
                if response.result.isEmpty { return rows }
                if let pages = info?.total_pages {
                    if page >= pages { return rows }
                } else if response.result.count < (info?.per_page ?? pageSize) { return rows }
                continue
            }
            if let total = info?.total_count, total == rows.count { return rows }
            if let pages = info?.total_pages, pages <= page {
                guard info?.total_count == nil || info?.total_count == rows.count else { throw TunnelProblem.unconfirmed }
                return rows
            }
            if response.result.isEmpty {
                guard info?.total_count == nil, info?.total_pages == nil else { throw TunnelProblem.unconfirmed }
                return rows
            }
        }
        throw TunnelProblem.unconfirmed
    }

    func tunnels() async throws -> [NamedTunnel] {
        let rows = try await list(root + "/cfd_tunnel", ["is_deleted": "false"], as: NamedTunnel.self,
                                  totalIncludesUnmatched: true)
        guard rows.allSatisfy({ UUID(uuidString: $0.id) != nil && ($0.account_tag == nil || $0.account_tag == account) })
        else { throw TunnelProblem.unconfirmed }
        return rows.map { row in
            var result = row
            result.account_tag = account
            return result
        }
    }

    func create(_ name: String, secret: String? = nil) async throws -> NamedTunnel {
        var body = ["name": name, "config_src": secret == nil ? "cloudflare" : "local"]
        body["tunnel_secret"] = secret
        let row = try await request(root + "/cfd_tunnel", "POST", body: body, as: NamedTunnel.self).result
        guard UUID(uuidString: row.id) != nil, row.name == name else { throw TunnelProblem.unconfirmed }
        return row
    }

    private func path(_ id: String) throws -> String {
        guard UUID(uuidString: id) != nil else { throw TunnelProblem.invalid }
        return root + "/cfd_tunnel/" + id
    }

    func tunnel(_ id: String) async throws -> NamedTunnel {
        let row = try await request(path(id), as: NamedTunnel.self).result
        guard row.id == id else { throw TunnelProblem.unconfirmed }
        return row
    }

    func connectors(_ id: String) async throws -> [TunnelConnector] {
        let response = try await request(path(id) + "/connections", as: [TunnelConnector].self)
        let rows = response.result
        guard rows.allSatisfy({ !$0.id.isEmpty }), Set(rows.map(\.id)).count == rows.count,
              (response.result_info?.total_pages ?? 1) <= 1 else { throw TunnelProblem.unconfirmed }
        return rows.sorted { $0.id < $1.id }
    }

    func rename(_ original: NamedTunnel, to name: String) async throws {
        guard try await tunnel(original.id).name == original.name else { throw TunnelProblem.changed }
        let updated = try await request(path(original.id), "PATCH", body: ["name": name], as: NamedTunnel.self).result
        guard updated.id == original.id, updated.name == name else { throw TunnelProblem.unconfirmed }
    }

    func token(_ id: String) async throws -> String {
        try await request(path(id) + "/token", as: String.self).result
    }

    func config(_ id: String) async throws -> TunnelValue {
        struct Configuration: Decodable { let config: TunnelValue? }
        do {
            return try await request(path(id) + "/configurations", as: Configuration.self).result.config ?? .emptyConfig
        } catch CloudflareAPIError.httpStatus(404) {
            guard try await tunnel(id).remote else { throw TunnelProblem.invalid }
            return .emptyConfig
        }
    }

    func save(_ value: TunnelValue, for id: String) async throws {
        let body = ["config": try value.validated()]
        _ = try await request(path(id) + "/configurations", "PUT", body: body, as: TunnelValue.self)
        guard try await config(id) == value else { throw TunnelProblem.unconfirmed }
    }

    func routes(_ id: String) async throws -> [PrivateRoute] {
        let q = ["tunnel_id": id, "is_deleted": "false"]
        var rows = try await list(root + "/teamnet/routes", q, as: PrivateRoute.self, totalIncludesUnmatched: true)
        rows += try await list(root + "/zerotrust/routes/hostname", q, as: PrivateRoute.self, totalIncludesUnmatched: true)
        guard rows.allSatisfy({ $0.tunnel_id == id && $0.id != nil }) else { throw TunnelProblem.unconfirmed }
        return rows
    }

    private func defaultNetworkID() async throws -> String {
        struct Network: Decodable, Identifiable {
            let id: UUID
            let is_default_network: Bool
        }
        let networks = try await list(root + "/teamnet/virtual_networks", ["is_default_network": "true", "is_deleted": "false"],
                                      as: Network.self, totalIncludesUnmatched: true)
        guard networks.count == 1, let network = networks.first, network.is_default_network else {
            throw TunnelProblem("Couldn’t identify the default virtual network.")
        }
        return network.id.uuidString.lowercased()
    }

    func write(_ route: PrivateRoute, replacing old: PrivateRoute?, remove: Bool) async throws {
        var endpoint = root + "/" + route.path
        if let old {
            guard let id = old.id, old.path == route.path, old.tunnel_id == route.tunnel_id,
                  (try await routes(route.tunnel_id)).contains(old) else { throw TunnelProblem.changed }
            endpoint += "/" + id
        }
        guard !remove || old != nil else { throw TunnelProblem.invalid }
        guard !remove || route.id == old?.id else { throw TunnelProblem.changed }
        var body = route
        body.id = nil
        if remove {
            _ = try await request(endpoint, "DELETE", as: TunnelValue.self)
        } else {
            // Omitting this field on PATCH preserves the previous network.
            if old != nil, body.network != nil, body.virtual_network_id == nil {
                body.virtual_network_id = try await defaultNetworkID()
            }
            let saved = try await request(endpoint, old == nil ? "POST" : "PATCH", body: body, as: PrivateRoute.self).result
            guard saved.target == route.target, saved.tunnel_id == route.tunnel_id else { throw TunnelProblem.unconfirmed }
            if let network = body.virtual_network_id, saved.virtual_network_id?.lowercased() != network.lowercased() {
                throw TunnelProblem.unconfirmed
            }
        }
    }

    func delete(_ original: NamedTunnel, confirmation: String, connectors expectedConnectors: [TunnelConnector], routes expected: [PrivateRoute],
                config expectedConfig: TunnelValue?) async throws {
        guard confirmation == original.name, !confirmation.isEmpty else { throw TunnelProblem.invalid }
        let latest = try await tunnel(original.id)
        guard latest.name == original.name,
              try await routes(original.id) == expected else { throw TunnelProblem.changed }
        if let expectedConfig, try await config(original.id) != expectedConfig { throw TunnelProblem.changed }
        let current = try await connectors(original.id)
        guard Set(current.map(\.id)) == Set(expectedConnectors.map(\.id)) else { throw TunnelProblem.changed }
        guard current.isEmpty, latest.status != "healthy", latest.status != "degraded"
        else { throw TunnelProblem("Stop active connectors before deleting this tunnel.") }
        let removed = try await request(path(original.id), "DELETE", as: TunnelValue.self).result
        guard removed["id"]?.text == original.id else { throw TunnelProblem.unconfirmed }
    }

    /// Deletion must also preview aliases outside the ingress rules, including
    /// records for locally managed tunnels whose rules are on a different Mac.
    func linkedDNS(_ id: String) async throws -> [DNSChange] {
        guard UUID(uuidString: id) != nil else { throw TunnelProblem.invalid }
        let zones = try await list("zones", ["account.id": account], as: TunnelZone.self)
        let target = id.lowercased() + ".cfargotunnel.com"
        var found = [DNSChange]()
        for zone in zones {
            let rows = try await list("zones/\(zone.id)/dns_records",
                                      ["type": "CNAME", "content.exact": target], as: TunnelRecord.self)
            for row in rows where row.content.lowercased() == target && row.type == "CNAME" && row.id != nil {
                found.append(DNSChange(zone: zone.id, record: row))
            }
        }
        return found.sorted { $0.id < $1.id }
    }

    func dnsPlan(id: String, from old: Set<String>, to new: Set<String>) async throws -> [DNSChange] {
        let hosts = old.symmetricDifference(new)
        guard !hosts.isEmpty else { return [] }
        let zones = try await list("zones", ["account.id": account], as: TunnelZone.self)
        var changes = [DNSChange]()
        for host in hosts.sorted() {
            guard let zone = zones.filter({ host == $0.name || host.hasSuffix("." + $0.name) })
                .max(by: { $0.name.count < $1.name.count }) else { throw TunnelProblem("Zone unavailable for \(host). Check access or opt out of DNS.") }
            let matches = try await records(zone.id, host)
            if let change = try Self.dnsChange(zone: zone.id, host: host, id: id, adding: new.contains(host), records: matches) {
                changes.append(change)
            }
        }
        return changes
    }

    static func dnsChange(zone: String, host: String, id: String, adding: Bool, records: [TunnelRecord]) throws -> DNSChange? {
        let target = id.lowercased() + ".cfargotunnel.com"
        let pointing = records.filter { $0.type == "CNAME" && $0.content.lowercased() == target && $0.name.lowercased() == host }
        if !adding {
            guard let match = pointing.first, match.id != nil else { return nil }
            return DNSChange(zone: zone, record: match)
        }
        if pointing.first?.proxied == true { return nil }
        guard !records.contains(where: { ["CNAME", "A", "AAAA"].contains($0.type) }) else {
            throw TunnelProblem("A conflicting DNS record exists for \(host). Review it or opt out of DNS.")
        }
        return DNSChange(zone: zone, record: TunnelRecord(name: host, content: target, type: "CNAME", proxied: true))
    }

    private func records(_ zone: String, _ name: String) async throws -> [TunnelRecord] {
        try await list("zones/\(zone)/dns_records", ["name": name], as: TunnelRecord.self)
    }

    func apply(_ change: DNSChange) async throws {
        let path = "zones/\(change.zone)/dns_records"
        let record = change.record
        let latest = try await records(change.zone, record.name)
        if let id = record.id {
            if latest.isEmpty { return }
            guard let found = latest.first(where: { $0.id == id }), found.modified_on == record.modified_on, found == record else { throw TunnelProblem.changed }
            _ = try await request(path + "/" + id, "DELETE", as: TunnelValue.self)
        } else {
            if latest.contains(where: { $0.type == record.type && $0.content == record.content && $0.proxied == record.proxied }) { return }
            guard !latest.contains(where: { ["CNAME", "A", "AAAA"].contains($0.type) }) else { throw TunnelProblem.changed }
            _ = try await request(path, "POST", body: record, as: TunnelRecord.self)
        }
    }
}

extension TunnelZone: Identifiable {}
extension TunnelRecord: Identifiable {}
