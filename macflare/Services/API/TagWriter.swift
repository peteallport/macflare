//
//  TagWriter.swift
//  macflare
//
//  Created by Peter C. Allport on 12/15/26.
//

import Foundation

enum TagWriteError: Error {
    case conflict, unsupported
}

private struct TagPayload: Encodable {
    let resourceType: String
    let resourceId: String
    let workerId: String?
    let accessApplicationId: String?
    let tags: [String: String]

    private enum CodingKeys: String, CodingKey {
        case resourceType = "resource_type"
        case resourceId = "resource_id"
        case workerId = "worker_id"
        case accessApplicationId = "access_application_id"
        case tags
    }

    func encode(to encoder: Encoder) throws {
        var body = encoder.container(keyedBy: CodingKeys.self)
        try body.encode(resourceType, forKey: .resourceType)
        try body.encode(resourceId, forKey: .resourceId)
        try body.encodeIfPresent(workerId, forKey: .workerId)
        try body.encodeIfPresent(accessApplicationId, forKey: .accessApplicationId)
        try body.encode(tags, forKey: .tags)
    }
}

private struct TagResponse: Decodable {
    struct Record: Decodable {
        let type: String
        let id: String
        let tags: [String: String]
    }

    let success: Bool
    let result: Record
}

extension CloudflareAPIClient {
    private static let zoneTagTypes: Set<String> = [
        "access_application_policy", "api_gateway_operation", "custom_certificate", "custom_hostname",
        "dns_record", "healthcheck", "load_balancer", "managed_client_certificate", "worker_route", "zone", "zone_ruleset",
    ]

    /// Cloudflare replaces the entire map. Change only the keys the user edited
    /// and reject a concurrent edit to the same key.
    func writeTags(_ change: TagChange, account: String) async throws -> [String: String] {
        let row = change.original
        let id = row.id
        let zoneScoped = Self.zoneTagTypes.contains(id.type)
        let owner = zoneScoped ? (id.type == "zone" ? id.raw : row.zone) : account
        let worker = id.type == "worker_version" ? id.parent : nil
        let application = id.type == "access_application_policy" ? id.parent : nil
        guard row.canPreviewTags, let original = row.tags, !id.raw.isEmpty,
              let owner, !owner.isEmpty, owner != ".", owner != "..", !owner.contains("/"),
              id.type != "worker_version" || worker?.isEmpty == false,
              id.type != "access_application_policy" || application?.isEmpty == false,
              id.type != "account" || id.raw == account else { throw TagWriteError.unsupported }
        let current = try await resourceInventory.currentTags(account: account, row: row)
        var merged = current.tags
        for key in Set(original.keys).union(change.tags.keys) where original[key] != change.tags[key] {
            guard merged[key] == original[key] || merged[key] == change.tags[key] else { throw TagWriteError.conflict }
            merged[key] = change.tags[key]
        }
        guard merged != current.tags else { return merged }
        let path = zoneScoped ? "zones" : "accounts"
        let url = baseURL.appendingPathComponent(path).appendingPathComponent(owner).appendingPathComponent("tags")
        var request = URLRequest(url: url)
        if let etag = current.etag {
            let match = etag.hasPrefix("\"") ? etag : "\"\(etag)\""
            request.setValue(match, forHTTPHeaderField: "If-Match")
        } else {
            request.setValue("*", forHTTPHeaderField: "If-None-Match")
        }
        if merged.isEmpty {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            var query = [URLQueryItem(name: "resource_type", value: id.type), URLQueryItem(name: "resource_id", value: id.raw)]
            if let worker { query.append(URLQueryItem(name: "worker_id", value: worker)) }
            if let application { query.append(URLQueryItem(name: "access_application_id", value: application)) }
            components?.queryItems = query
            guard let target = components?.url else { throw CloudflareAPIError.invalidResponse }
            request.url = target
            request.httpMethod = "DELETE"
            _ = try await send(request, resource: true)
        } else {
            let payload = TagPayload(resourceType: id.type, resourceId: id.raw, workerId: worker,
                                     accessApplicationId: application, tags: merged)
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(payload)
            let data = try await send(request, resource: true)
            let response = try JSONDecoder().decode(TagResponse.self, from: data)
            guard response.success, response.result.id == id.raw, response.result.type == id.type,
                  response.result.tags == merged else { throw CloudflareAPIError.invalidResponse }
        }
        return merged
    }
}

struct TagSaveRequest: Identifiable {
    let id = UUID()
    let changes: [TagChange]

    struct Result {
        var confirmed: [Resource.ID: [String: String]] = [:]
        var notice: String?
    }

    @MainActor
    func submit(using client: CloudflareAPIClient, account: String) async -> Result {
        var result = Result()
        for change in changes {
            do {
                try Task.checkCancellation()
                result.confirmed[change.id] = try await client.writeTags(change, account: account)
            } catch {
                let reason: String
                switch error {
                case TagWriteError.conflict, CloudflareAPIError.httpStatus(412):
                    reason = "Tags changed in Cloudflare. Review the latest tags before retrying."
                case CloudflareAPIError.forbidden, CloudflareAPIError.unauthorized:
                    reason = "Cloudflare denied tag access. Check Tag Write access and your account role."
                case CloudflareAPIError.httpStatus(429):
                    reason = "Cloudflare rate limited the request. Try again later."
                case TagWriteError.unsupported:
                    reason = "The resource or its parent could not be verified."
                default:
                    reason = "Cloudflare did not confirm the change. Refresh before retrying."
                }
                result.notice = "\(result.confirmed.count) of \(changes.count) confirmed. Stopped at \(change.original.name). \(reason)"
                break
            }
        }
        return result
    }
}
