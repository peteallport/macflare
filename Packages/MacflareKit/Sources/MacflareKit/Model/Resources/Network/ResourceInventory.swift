//
//  ResourceInventory.swift
//  macflare
//
//  Created by Peter C. Allport on 12/13/26.
//

import Foundation

struct InventorySnapshot: Sendable {
    let resources: [Resource]
    let issues: [String]
    let updated: Date
}

private struct Page<Item: Decodable>: Decodable {
    struct Metadata: Decodable {
        let count: Int?
        let page: Int?
        let totalCount: Int?
        let totalPages: Int?
        let cursor: String?
    }

    let success: Bool
    let result: [Item]
    let resultInfo: Metadata?
}

/// Inventory endpoints use different names for ISO timestamps. Missing or malformed
/// metadata must not prevent a resource from appearing in the inventory.
enum ResourceDates {
    private enum Key: String, CodingKey, CaseIterable {
        case modifiedOn, modifiedAt, modified, updatedOn, updatedAt, updated, createdOn, createdAt, created, creationDate
    }

    static func latest(in decoder: Decoder) -> Date? {
        guard let fields = try? decoder.container(keyedBy: Key.self) else { return nil }
        return Key.allCases.compactMap { key -> Date? in
            guard fields.contains(key), let text = try? fields.decode(String.self, forKey: key) else { return nil }
            return (try? Date(text, strategy: .iso8601)) ??
                (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        }.max()
    }
}

private struct ListedItem: Decodable {
    let id: String?
    let uuid: String?
    let name: String
    let lastChanged: Date?

    private enum Field: CodingKey { case id, uuid, name }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Field.self)
        id = try fields.decodeIfPresent(String.self, forKey: .id)
        uuid = try fields.decodeIfPresent(String.self, forKey: .uuid)
        name = try fields.decode(String.self, forKey: .name)
        lastChanged = ResourceDates.latest(in: decoder)
    }
}

private struct TaggedItem: Decodable {
    let id: String
    let name: String
    let type: String
    let zoneId: String?
    let namespace: String?
    let workerId: String?
    let accessApplicationId: String?
    let tags: [String: String]
    let etag: String?
}

/// The entire result belongs to one account. No page is published independently.
struct ResourceInventory: Sendable {
    let read: @MainActor @Sendable (String, [URLQueryItem]) async throws -> Data

    private static let sources = [
        ("worker", "workers/workers"),
        ("d1_database", "d1/database"),
        ("durable_object_namespace", "workers/durable_objects/namespaces"),
        ("access_application", "access/apps"),
        ("access_service_token", "access/service_tokens"),
    ]

    /// The single-resource GET can fail for never-tagged resources. A complete
    /// filtered listing distinguishes an empty tag set from a failed request.
    func currentTags(account: String, row: Resource) async throws -> (tags: [String: String], etag: String?) {
        let query = [URLQueryItem(name: "type", value: row.id.type), URLQueryItem(name: "id", value: row.id.raw)]
        let items: [TaggedItem] = try await pages("accounts/\(account)/tags/resources", query: query, cursorBased: true)
        guard let item = items.first else { return ([:], nil) }
        guard items.count == 1, item.id == row.id.raw, item.type == row.id.type,
              item.zoneId == nil || item.zoneId == row.zone,
              (item.workerId ?? item.accessApplicationId ?? item.namespace) == nil ||
              (item.workerId ?? item.accessApplicationId ?? item.namespace) == row.id.parent,
              let etag = item.etag, !etag.isEmpty else { throw TagWriteError.conflict }
        return (item.tags, etag)
    }

    func load(account: String) async throws -> InventorySnapshot {
        let root = "accounts/\(account)"
        var issues: [String] = []
        var rows: [Resource.ID: Resource] = [:]
        var tagsAvailable = true
        do {
            let items: [TaggedItem] = try await pages("\(root)/tags/resources", cursorBased: true)
            for item in items {
                let parent = item.type == "ai_search_instance" ? item.namespace : item.workerId ?? item.accessApplicationId
                let id = Resource.ID(type: item.type, raw: item.id, parent: parent)
                let zone = item.type == "zone" ? item.id : item.zoneId
                rows[id] = Resource(id: id, name: item.name, zone: zone, tags: item.tags, tagOnly: true)
            }
        } catch {
            issues.append(try issue("Tags", error))
            tagsAvailable = false
        }

        func include(_ type: String, _ path: String, zone: String? = nil) async throws -> [Resource]? {
            do {
                var query: [URLQueryItem] = []
                if type == "zone" { query.append(URLQueryItem(name: "account.id", value: account)) }
                if type == "d1_database" { query.append(URLQueryItem(name: "fields", value: "uuid,name")) }
                let items: [ListedItem] = try await pages(path, query: query)
                let listing = try items.map { item in
                    guard let raw = type == "d1_database" ? item.uuid : item.id, !raw.isEmpty else {
                        throw CloudflareAPIError.invalidResponse
                    }
                    let id = Resource.ID(type: type, raw: raw)
                    return Resource(id: id, name: item.name, zone: type == "zone" ? raw : zone,
                                    tags: tagsAvailable ? rows[id]?.tags ?? [:] : nil, lastChanged: item.lastChanged)
                }
                for row in listing { rows[row.id] = row }
                return listing
            } catch {
                let message = try issue(Resource.title(type), error)
                if !issues.contains(message) { issues.append(message) }
                return nil
            }
        }

        let zones = try await include("zone", "zones")
        for (type, path) in Self.sources {
            _ = try await include(type, "\(root)/\(path)")
        }
        var seen = Set<String>()
        for zone in zones ?? [] where seen.insert(zone.id.raw).inserted {
            _ = try await include("dns_record", "zones/\(zone.id.raw)/dns_records", zone: zone.id.raw)
        }
        if zones == nil {
            issues.append("DNS Record: zone list unavailable")
        }
        try Task.checkCancellation()
        let sorted = rows.values.sorted(by: Resource.ordered)
        return InventorySnapshot(resources: sorted, issues: issues, updated: Date())
    }

    private func issue(_ source: String, _ error: Error) throws -> String {
        try Task.checkCancellation()
        switch error {
        case CloudflareAPIError.planUnavailable: return "\(source): unavailable on this plan"
        case CloudflareAPIError.forbidden: return "\(source): access denied"
        case CloudflareAPIError.httpStatus(429): throw error
        case CloudflareAPIError.httpStatus(404): return "\(source): unavailable"
        case CloudflareAPIError.httpStatus(let code): return "\(source): HTTP \(code)"
        case CloudflareAPIError.invalidResponse, is DecodingError: return "\(source): invalid response"
        default: throw error
        }
    }

    private func pages<Item: Decodable>(
        _ path: String, query: [URLQueryItem] = [], cursorBased: Bool = false
    ) async throws -> [Item] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var items: [Item] = []
        var seen = Set<String>()
        var cursor: String?
        var total: Int?
        var pageCount: Int?
        for number in 1 ... 1000 {
            try Task.checkCancellation()
            var parameters = query
            if let cursor {
                parameters.append(URLQueryItem(name: "cursor", value: cursor))
            } else if !cursorBased {
                parameters.append(URLQueryItem(name: "page", value: String(number)))
                parameters.append(URLQueryItem(name: "per_page", value: "50"))
            }
            let data = try await read(path, parameters)
            try Task.checkCancellation()
            let page = try decoder.decode(Page<Item>.self, from: data)
            guard page.success else { throw CloudflareAPIError.invalidResponse }
            let info = page.resultInfo
            items += page.result
            if cursorBased {
                // A missing page envelope cannot establish absence of tags.
                guard let info, info.cursor != nil || info.count != nil,
                      info.count == nil || info.count == page.result.count else {
                    throw CloudflareAPIError.invalidResponse
                }
                guard let next = info.cursor, !next.isEmpty else { return items }
                guard seen.insert(next).inserted else { throw CloudflareAPIError.invalidResponse }
                cursor = next
            } else {
                guard info?.page == nil || info?.page == number else { throw CloudflareAPIError.invalidResponse }
                total = info?.totalCount ?? total
                pageCount = info?.totalPages ?? pageCount
                if let total {
                    guard total >= items.count else { throw CloudflareAPIError.invalidResponse }
                    if items.count == total { return items }
                } else if let count = pageCount {
                    if number >= count { return items }
                } else if page.result.count < 50 {
                    return items
                }
                guard !page.result.isEmpty else { throw CloudflareAPIError.invalidResponse }
            }
        }
        throw CloudflareAPIError.invalidResponse
    }
}
