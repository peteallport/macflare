//
//  Resource.swift
//  macflare
//
//  Created by Peter C. Allport on 12/13/26.
//

import Foundation

struct Resource: Identifiable, Sendable, Equatable {
    struct ID: Hashable, Sendable {
        let type: String
        let raw: String
    }

    let id: ID
    let name: String
    let zone: String?
    // nil means tag coverage could not be established.
    var tags: [String: String]?
    var tagOnly = false

    static func title(_ type: String) -> String {
        switch type {
        case "dns_record": "DNS Record"
        case "d1_database": "D1 Database"
        default: type.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    var keys: [String] { tags?.keys.sorted() ?? [] }

    var tagText: String {
        guard let tags else { return "Unknown" }
        if tags.isEmpty { return "Untagged" }
        return keys.map { key in
            let value = tags[key] ?? ""
            return value.isEmpty ? key : "\(key)=\(value)"
        }.joined(separator: "   ")
    }
}

enum ResourceScope: Hashable {
    case all, tagged, untagged, unknown
    case key(String)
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
        case .unknown: guard row.tags == nil else { return false }
        case .key(let key): guard row.tags?[key] != nil else { return false }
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

struct ResourceGroup: Identifiable {
    let id: ResourceScope
    let title: String
    let rows: [Resource]

    static func sections(_ rows: [Resource]) -> [ResourceGroup] {
        var keyed: [String: [Resource]] = [:]
        var unknown: [Resource] = []
        var untagged: [Resource] = []
        for row in rows {
            if row.tags == nil { unknown.append(row) }
            else if row.tags?.isEmpty == true { untagged.append(row) }
            for key in row.keys { keyed[key, default: []].append(row) }
        }
        var groups = keyed.keys.sorted().map { ResourceGroup(id: .key($0), title: $0, rows: keyed[$0] ?? []) }
        if !untagged.isEmpty { groups.append(.init(id: .untagged, title: "Untagged", rows: untagged)) }
        if !unknown.isEmpty { groups.append(.init(id: .unknown, title: "Tags Unknown", rows: unknown)) }
        return groups
    }
}
