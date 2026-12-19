//
//  MapBindings.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation

// Decode only relationship identifiers. Worker and Pages settings may also contain secrets.
private struct SettingsResponse<Value: Decodable>: Decodable {
    let success: Bool
    let result: Value
}

private struct WorkerSettings: Decodable {
    struct Binding: Decodable {
        let name: String?
        let type: String?
        let database_id: String?
        let id: String?
        let namespace_id: String?
        let queue_name: String?
        let bucket_name: String?
        let service: String?
        let class_name: String?
    }
    let bindings: [Binding]?
}

private struct PagesSettings: Decodable {
    struct Destination: Decodable {
        let id: String?
        let name: String?
        let namespace_id: String?
        let service: String?
    }
    struct Configuration: Decodable {
        let d1_databases: [String: Destination]?
        let kv_namespaces: [String: Destination]?
        let r2_buckets: [String: Destination]?
        let queue_producers: [String: Destination]?
        let durable_object_namespaces: [String: Destination]?
        let services: [String: Destination]?
    }
    struct Environments: Decodable { let production: Configuration? }
    let domains: [String]?
    let deployment_configs: Environments?
}

extension ResourceMap {
    /// Only fetch settings for the current service, never every script in the account on launch.
    static func configured(_ row: Resource, rows: [Resource], account: String, inventory: ResourceInventory) async throws -> Self {
        var map = Self(row, rows: rows)
        guard ["worker", "pages_project"].contains(row.id.type) else { return map }
        guard !row.name.isEmpty, row.name != ".", row.name != "..",
              !row.name.contains("/"), !row.name.contains("%") else { throw CloudflareAPIError.invalidResponse }
        let root = "accounts/\(account)"
        let decoder = JSONDecoder()
        func endpoint(_ type: String, _ value: String?, _ name: String, byName: Bool = false) -> MapEndpoint? {
            guard let value, !value.isEmpty else { return nil }
            let matches = rows.filter { $0.id.type == type && (byName ? $0.name : $0.id.raw) == value }
            let target = matches.count == 1 ? matches.first : nil
            let reference = target ?? Resource(id: .init(type: type, raw: value), name: value, zone: nil, tags: nil)
            return MapEndpoint(reference.name, Resource.title(type) + " · " + name, reference.symbol, resource: target?.id,
                               lastChanged: target?.lastChanged)
        }
        if row.id.type == "worker" {
            let data = try await inventory.read(root + "/workers/scripts/\(row.name)/settings", [])
            let response = try decoder.decode(SettingsResponse<WorkerSettings>.self, from: data)
            guard response.success else { throw CloudflareAPIError.invalidResponse }
            for binding in response.result.bindings ?? [] {
                guard let key = binding.name else { continue }
                let target: MapEndpoint?
                switch binding.type {
                case "d1": target = endpoint("d1_database", binding.database_id ?? binding.id, key)
                case "r2_bucket": target = endpoint("r2_bucket", binding.bucket_name, key, byName: true)
                case "queue": target = endpoint("queue", binding.queue_name, key, byName: true)
                case "service": target = endpoint("worker", binding.service, key, byName: true)
                case "kv_namespace": target = endpoint("kv_namespace", binding.namespace_id, key)
                case "durable_object_namespace":
                    if let id = binding.namespace_id { target = endpoint("durable_object_namespace", id, key) }
                    else { target = binding.class_name.map { MapEndpoint($0, "Durable Object · " + key, "cylinder") } }
                default: continue
                }
                if let target { map.outputs.append(target) }
                else { map.unavailable.append(key) }
            }
        } else {
            let data = try await inventory.read(root + "/pages/projects/\(row.name)", [])
            let response = try decoder.decode(SettingsResponse<PagesSettings>.self, from: data)
            guard response.success else { throw CloudflareAPIError.invalidResponse }
            map.inputs += (response.result.domains ?? []).map { MapEndpoint($0, "Pages Domain", "globe") }
            let config = response.result.deployment_configs?.production
            func append(_ items: [String: PagesSettings.Destination]?, type: String, byName: Bool = false) {
                for (name, ref) in items ?? [:] {
                    if let target = endpoint(type, ref.namespace_id ?? ref.id ?? ref.service ?? ref.name, name, byName: byName) {
                        map.outputs.append(target)
                    } else { map.unavailable.append(name) }
                }
            }
            append(config?.kv_namespaces, type: "kv_namespace")
            append(config?.d1_databases, type: "d1_database")
            append(config?.r2_buckets, type: "r2_bucket", byName: true)
            append(config?.queue_producers, type: "queue", byName: true)
            append(config?.durable_object_namespaces, type: "durable_object_namespace")
            append(config?.services, type: "worker", byName: true)
            map.status = "Production"
        }
        map.outputs.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return map
    }

    /// Only use Cloudflare's original names and IDs to request settings.
    @MainActor static func connections(_ row: Resource, rows items: [Resource], account: String,
                                       client: CloudflareAPIClient?) async -> Self {
        guard let client else { return ResourceMap(row, rows: items) }
        do {
            if row.id.type == "cloudflared_tunnel" {
                let api = TunnelAPI(client: client, account: account)
                let named = try await api.tunnel(row.id.raw)
                return await .tunnel(TunnelRow(id: row.id.raw, named: named), api: api, fixture: false)
            }
            return try await .configured(row, rows: items, account: account, inventory: client.resourceInventory)
        } catch {
            var map = ResourceMap(row, rows: items)
            if case CloudflareAPIError.httpStatus(429) = error { map.rateLimited = true }
            map.unavailable.append(map.rateLimited ? "Rate Limit Reached" : "Service Settings")
            return map
        }
    }
}
