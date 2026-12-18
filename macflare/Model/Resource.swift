//
//  Resource.swift
//  macflare
//
//  Created by Peter C. Allport on 12/13/26.
//

import Foundation

struct Resource: Identifiable, Sendable, Equatable, Codable {
    struct ID: Hashable, Sendable, Codable {
        let type: String
        let raw: String
        var parent: String?
    }

    let id: ID
    var name: String
    let zone: String?
    // nil means tag coverage could not be established.
    var tags: [String: String]?
    var tagOnly = false
    var workerScript: String?
    var lastChanged: Date?

    static func ordered(_ lhs: Resource, _ rhs: Resource) -> Bool {
        let comparison = lhs.name.localizedStandardCompare(rhs.name)
        if comparison != .orderedSame { return comparison == .orderedAscending }
        return (lhs.id.type, lhs.id.raw, lhs.id.parent ?? "") < (rhs.id.type, rhs.id.raw, rhs.id.parent ?? "")
    }

    var supportsTags: Bool { tags != nil || ProductSource.taggable.contains(id.type) }

    static func title(_ type: String) -> String {
        switch type {
        case "mcp_portal": "MCP Portal"
        case "mcp_server": "MCP Server"
        case "dns_firewall": "DNS Firewall"
        case "dns_view": "DNS View"
        case "gateway_dns_destination": "Gateway DNS Destination"
        case "gateway_pac_file": "Gateway PAC File"
        case "magic_gre_tunnel": "Magic GRE Tunnel"
        case "magic_ipsec_tunnel": "Magic IPsec Tunnel"
        case "ai_gateway_provider": "AI Gateway Provider"
        case "kv_namespace": "KV Namespace"
        case "r2_bucket": "R2 Bucket"
        case "ai_gateway": "AI Gateway"
        case "ai_search_instance": "AI Search Instance"
        case "ai_search_namespace": "AI Search Namespace"
        case "api_gateway_operation": "API Gateway Operation"
        case "mtls_certificate": "mTLS Certificate"
        case "cloudflared_tunnel": "Cloudflare Tunnel"
        case "dns_record": "DNS Record"
        case "d1_database": "D1 Database"
        default: type.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func commonTags(_ rows: [Resource]) -> [String: String] {
        guard let first = rows.first?.tags else { return [:] }
        return first.filter { key, value in rows.dropFirst().allSatisfy { $0.tags?[key] == value } }
    }

    var keys: [String] { tags?.keys.sorted() ?? [] }

    static func tagLabel(_ value: String) -> String {
        guard value.allSatisfy(\.isLowercase) else { return value }
        return value.prefix(1).uppercased() + value.dropFirst()
    }

    func tagLabel(for key: String) -> String {
        guard let value = tags?[key], !value.isEmpty else { return key }
        return Self.tagLabel(value)
    }

    var tagValues: [String] {
        tags?.map { key, value in value.isEmpty ? key : value } ?? []
    }

    var tagText: String {
        guard let tags else { return supportsTags ? "Unknown" : "Not Supported" }
        if tags.isEmpty { return "Untagged" }
        return keys.map { key in
            let value = tags[key] ?? ""
            return value.isEmpty ? key : "\(key)=\(value)"
        }.joined(separator: "   ")
    }
}

enum ResourceScope: Hashable {
    case all, tagged, untagged, unknown, unsupported
    case key(String)
    case tagValue(String, String?)
}

enum SearchToken: Identifiable, Hashable {
    case type(String), tag(String), value(String)
    var id: Self { self }
    var title: String {
        switch self {
        case .type(let type): "Type: " + Resource.title(type)
        case .tag(let key): "Tag: " + key
        case .value(let value): "#" + value
        }
    }
}

struct ResourceQuery {
    let terms: [String]
    let types: Set<String>
    let keys: Set<String>
    let values: Set<String>

    init(_ text: String, tokens: [SearchToken] = []) {
        terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
        types = Set(tokens.compactMap { if case .type(let type) = $0 { return type }; return nil })
        values = Set(tokens.compactMap { if case .value(let value) = $0 { return value }; return nil })
        keys = Set(tokens.compactMap { if case .tag(let key) = $0 { return key }; return nil })
    }

    func matches(_ row: Resource, domain: String) -> Bool {
        guard types.isEmpty || types.contains(row.id.type),
              values.isEmpty || !values.isDisjoint(with: row.tagValues),
              keys.allSatisfy({ row.tags?[$0] != nil }) else { return false }
        return terms.allSatisfy { term in
            let pair = term.split(separator: ":", maxSplits: 1)
            if pair.count == 2 {
                let value = String(pair[1])
                switch pair[0].lowercased() {
                case "type": return row.id.type.localizedCaseInsensitiveContains(value) ||
                    Resource.title(row.id.type).localizedCaseInsensitiveContains(value)
                case "domain": return domain.localizedCaseInsensitiveContains(value)
                case "tag": return row.keys.contains { $0.localizedCaseInsensitiveContains(value) }
                default: break
                }
            }
            if !term.contains("="), row.name.localizedCaseInsensitiveContains(term) ||
                row.id.raw.localizedCaseInsensitiveContains(term) { return true }
            return ResourceFilter(tag: term).matches(row)
        }
    }
}

struct ResourceFilter: Equatable {
    var name = ""
    var tag = ""
    var type: String?
    var domain: String?
    var scope: ResourceScope = .all

    func matches(_ row: Resource) -> Bool {
        guard type == nil || type == row.id.type,
              domain == nil || domain == row.zone,
              name.isEmpty || row.name.localizedCaseInsensitiveContains(name) else { return false }
        switch scope {
        case .all: break
        case .tagged: guard row.tags?.isEmpty == false else { return false }
        case .untagged: guard row.tags?.isEmpty == true else { return false }
        case .unsupported: guard !row.supportsTags else { return false }
        case .unknown: guard row.tags == nil, row.supportsTags else { return false }
        case .key(let key): guard row.tags?[key] != nil else { return false }
        case .tagValue(let key, let value): guard let tags = row.tags, tags[key] == value else { return false }
        }
        let query = tag.trimmingCharacters(in: .whitespaces)
        if query.isEmpty { return true }
        let parts = query.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        return row.tags?.contains { key, value in
            if parts.count == 2 {
                return key.caseInsensitiveCompare(String(parts[0])) == .orderedSame &&
                    value.caseInsensitiveCompare(String(parts[1])) == .orderedSame
            }
            return key.localizedCaseInsensitiveContains(query) || value.localizedCaseInsensitiveContains(query)
        } == true
    }
}

enum ResourceGrouping: Hashable {
    case none, tagKey, values(String)
}

struct ResourceGroup: Identifiable {
    let id: ResourceScope
    let title: String
    let rows: [Resource]

    static func sections(_ rows: [Resource], by grouping: ResourceGrouping = .tagKey) -> [ResourceGroup] {
        if grouping == .none { return [.init(id: .all, title: "", rows: rows)] }
        var missing: [Resource] = []
        var keyed: [String: [Resource]] = [:]
        var unknown: [Resource] = []
        var unsupported: [Resource] = []
        var untagged: [Resource] = []
        for row in rows {
            if !row.supportsTags { unsupported.append(row) }
            else if row.tags == nil { unknown.append(row) }
            else if case .values(let key) = grouping {
                if let value = row.tags?[key] { keyed[value, default: []].append(row) }
                else { missing.append(row) }
            } else if row.tags?.isEmpty == true {
                untagged.append(row)
            } else {
                for key in row.keys { keyed[key, default: []].append(row) }
            }
        }
        var groups = keyed.keys.sorted().map { value -> ResourceGroup in
            if case .values(let key) = grouping {
                let title = value.isEmpty ? "Key Only" : Resource.tagLabel(value)
                return ResourceGroup(id: .tagValue(key, value), title: title, rows: keyed[value] ?? [])
            }
            return ResourceGroup(id: .key(value), title: value, rows: keyed[value] ?? [])
        }
        if case .values(let key) = grouping, !missing.isEmpty {
            groups.append(.init(id: .tagValue(key, nil), title: "No \(Resource.tagLabel(key)) Tag", rows: missing))
        }
        if !untagged.isEmpty { groups.append(.init(id: .untagged, title: "Untagged", rows: untagged)) }
        if !unknown.isEmpty { groups.append(.init(id: .unknown, title: "Tags Unknown", rows: unknown)) }
        if !unsupported.isEmpty { groups.append(.init(id: .unsupported, title: "Tags Not Supported", rows: unsupported)) }
        return groups
    }
}
