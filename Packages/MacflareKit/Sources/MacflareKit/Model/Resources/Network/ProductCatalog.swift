//
//  ProductCatalog.swift
//  macflare
//
//  Created by Peter C. Allport on 12/13/26.
//

import Foundation

struct ProductSource: Sendable {
    enum Pagination: Sendable { case single, page, smallPage, cursor, image, video, library, token, limited }
    let type: String
    let path: String
    let pagination: Pagination

    init(_ type: String, _ path: String, _ pagination: Pagination = .single) {
        self.type = type
        self.path = path
        self.pagination = pagination
    }

    static let account = [
        ProductSource("access_group", "access/groups", .page),
        ProductSource("account_ruleset", "rulesets", .cursor),
        ProductSource("ai_gateway", "ai-gateway/gateways", .page),
        ProductSource("ai_search_namespace", "ai-search/namespaces", .page),
        ProductSource("ai_search_instance", "ai-search/instances", .page),
        ProductSource("alerting_policy", "alerting/v3/policies"),
        ProductSource("alerting_webhook", "alerting/v3/destinations/webhooks"),
        ProductSource("cloudflared_tunnel", "cfd_tunnel", .page),
        ProductSource("cws_deployment", "cws/deployments", .cursor),
        ProductSource("cws_policy", "cws/policies", .cursor),
        ProductSource("cws_policy_set", "cws/policy-sets", .cursor),
        ProductSource("cws_workload", "cws/workloads", .cursor),
        ProductSource("device", "devices/physical-devices", .cursor),
        ProductSource("gateway_list", "gateway/lists"),
        ProductSource("gateway_rule", "gateway/rules"),
        ProductSource("image", "images/v2", .image),
        ProductSource("infrastructure_target", "infrastructure/targets", .page),
        ProductSource("kv_namespace", "storage/kv/namespaces", .page),
        ProductSource("load_balancer_monitor", "load_balancers/monitors"),
        ProductSource("load_balancer_pool", "load_balancers/pools"),
        ProductSource("pages_project", "pages/projects", .smallPage),
        ProductSource("queue", "queues", .page),
        ProductSource("r2_bucket", "r2/buckets", .cursor),
        ProductSource("resource_share", "shares", .page),
        ProductSource("stream_live_input", "stream/live_inputs"),
        ProductSource("stream_video", "stream", .video),
        ProductSource("vectorize_index", "vectorize/v2/indexes"),
        ProductSource("app_library_application", "resource-library/applications", .library),
        ProductSource("dispatch_namespace", "workers/dispatch/namespaces"),
        ProductSource("worker_domain", "workers/domains"),
        ProductSource("workflow", "workflows", .page),
        ProductSource("hyperdrive_config", "hyperdrive/configs", .page),
        ProductSource("pipeline", "pipelines/v1/pipelines", .page),
        ProductSource("pipeline_stream", "pipelines/v1/streams", .page),
        ProductSource("pipeline_sink", "pipelines/v1/sinks", .page),
        ProductSource("turnstile_widget", "challenges/widgets", .page),
        ProductSource("container_application", "containers/applications", .token),
        ProductSource("identity_provider", "access/identity_providers", .page),
        ProductSource("access_policy", "access/policies", .page),
        ProductSource("access_bookmark", "access/bookmarks"),
        ProductSource("logpush_job", "logpush/jobs"),
        ProductSource("registered_domain", "registrar/registrations", .cursor),
        ProductSource("secrets_store", "secrets_store/stores", .page),
        ProductSource("rules_list", "rules/lists"),
        ProductSource("mtls_certificate", "mtls_certificates", .page),
        ProductSource("email_destination", "email/routing/addresses", .page),
        ProductSource("waiting_room", "waiting_rooms", .page),
        ProductSource("mcp_server", "access/ai-controls/mcp/servers", .page),
        ProductSource("gateway_location", "gateway/locations"),
        ProductSource("gateway_certificate", "gateway/certificates"),
        ProductSource("gateway_proxy_endpoint", "gateway/proxy_endpoints"),
        ProductSource("gateway_pac_file", "gateway/pacfiles", .page),
        ProductSource("access_custom_page", "access/custom_pages", .page),
        ProductSource("access_certificate", "access/certificates", .page),
        ProductSource("address_map", "addressing/address_maps"),
        ProductSource("address_prefix", "addressing/prefixes"),
        ProductSource("dns_firewall", "dns_firewall", .page),
        ProductSource("dns_view", "dns_settings/views", .page),
        ProductSource("nameserver_set", "dns_settings/nameserver_sets", .page),
        ProductSource("user_group", "iam/user_groups", .page),
        ProductSource("resource_group", "iam/resource_groups"),
        ProductSource("monitor_group", "load_balancers/monitor_groups"),
        ProductSource("stream_watermark", "stream/watermarks"),
        ProductSource("artifact_namespace", "artifacts/namespaces", .limited),
        ProductSource("account_load_balancer", "load_balancers"),
        ProductSource("notification_silence", "alerting/v3/silences"),
        ProductSource("connectivity_service", "connectivity/directory/services", .page),
        ProductSource("magic_site", "magic/sites"),
        ProductSource("magic_gre_tunnel", "magic/gre_tunnels"),
        ProductSource("magic_ipsec_tunnel", "magic/ipsec_tunnels"),
        ProductSource("magic_route", "magic/routes"),
        ProductSource("access_tag", "access/tags", .page),
        ProductSource("device_profile", "devices/policies"),
        ProductSource("device_posture", "devices/posture"),
        ProductSource("device_network", "devices/networks"),
        ProductSource("gateway_dns_destination", "gateway/dns_destination_ips"),
        ProductSource("account_firewall_rule", "firewall/access_rules/rules", .page),
        ProductSource("agent_memory_namespace", "agent-memory/namespaces", .cursor),
        ProductSource("r2_catalog", "r2-catalog"),
        ProductSource("ai_gateway_provider", "ai-gateway/custom-providers", .page),
        ProductSource("mcp_portal", "access/ai-controls/mcp/portals", .page),
    ]

    static let zone = [
        ProductSource("api_gateway_operation", "api_gateway/operations", .page),
        ProductSource("custom_certificate", "custom_certificates", .page),
        ProductSource("custom_hostname", "custom_hostnames", .page),
        ProductSource("healthcheck", "healthchecks", .page),
        ProductSource("load_balancer", "load_balancers"),
        ProductSource("managed_client_certificate", "client_certificates", .page),
        ProductSource("worker_route", "workers/routes"),
        ProductSource("zone_ruleset", "rulesets", .cursor),
        ProductSource("page_rule", "pagerules"),
        ProductSource("spectrum_application", "spectrum/apps", .page),
        ProductSource("email_routing_rule", "email/routing/rules", .page),
        ProductSource("certificate_pack", "ssl/certificate_packs", .page),
    ]

    static let taggable: Set<String> = [
        "access_application", "access_application_policy", "access_group", "access_service_token",
        "account", "account_ruleset", "ai_gateway", "ai_search_instance",
        "ai_search_namespace", "alerting_policy", "alerting_webhook", "api_gateway_operation",
        "app_library_application", "cloudflared_tunnel", "custom_certificate", "custom_hostname",
        "cws_deployment", "cws_policy", "cws_policy_set", "cws_workload",
        "d1_database", "device", "dns_record", "durable_object_namespace",
        "gateway_list", "gateway_rule", "healthcheck", "image",
        "infrastructure_target", "kv_namespace", "load_balancer", "load_balancer_monitor",
        "load_balancer_pool", "managed_client_certificate", "namespace_worker", "pages_project",
        "queue", "r2_bucket", "resource_share", "stream_live_input",
        "stream_video", "vectorize_index", "worker", "worker_route",
        "worker_version", "zone", "zone_ruleset",
    ]

    static let types = Set((account + zone).map(\.type)).union(taggable).union(["worker_deployment"])
}

/// Read only identity and display metadata. Ignore credentials, configuration and content.
private struct ProductItem: Decodable, Sendable {
    private enum Field: String, CodingKey {
        case id, uid, name, title, description, hostname, pattern, email, domainName, commonName
        case sitekey, queueName, queueId, namespaceName, namespaceId, zoneId, created, filename
        case networkId, serviceId, policyId, namespace, prefix
        case script, service, tag, operationId, endpoint, applicationSource, hosts, meta, internalId
    }

    let id: String?
    let label: String?
    let created: String?
    let lastChanged: Date?
    let zone: String?
    let source: String?
    let internalID: String?
    let namespace: String?
    let workerScript: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Field.self)
        func string(_ key: Field) -> String? {
            if let value = try? values.decode(String.self, forKey: key), !value.isEmpty { return value }
            return (try? values.decode(Int.self, forKey: key)).map(String.init)
        }
        let script = try? values.nestedContainer(keyedBy: Field.self, forKey: .script)
        let meta = try? values.nestedContainer(keyedBy: Field.self, forKey: .meta)
        let childTag = try? script?.decode(String.self, forKey: .tag)
        let childName = try? script?.decode(String.self, forKey: .id)
        id = [.id, .uid, .queueId, .operationId, .namespaceId, .sitekey, .domainName, .serviceId, .networkId, .policyId].lazy.compactMap(string).first ?? childTag
        let primary = [.name, .title, .queueName, .namespaceName, .hostname, .pattern, .commonName,
                       .domainName, .email, .endpoint, .filename, .namespace, .prefix].lazy.compactMap(string).first
        let host = try? values.decode([String].self, forKey: .hosts).first
        let mediaName = try? meta?.decode(String.self, forKey: .name)
        label = primary ?? childName ?? mediaName ?? host ?? string(.description)
        created = string(.created)
        lastChanged = ResourceDates.latest(in: decoder)
        zone = string(.zoneId)
        source = string(.applicationSource)
        internalID = string(.internalId)
        namespace = string(.namespace)
        workerScript = string(.service) ?? string(.script)
    }
}

private struct ProductPage: Decodable {
    struct Info: Decodable {
        let cursor: String?
        let totalCount: Int?
        let count: Int?
        let totalPages: Int?
        let page: Int?
        let perPage: Int?
        let nextPageToken: String?
    }

    enum Field: String, CodingKey {
        case result, resultInfo, success, buckets, images, liveInputs, continuationToken
        case nextPageToken, applications, items, registrations, total
        case sites, greTunnels, ipsecTunnels, routes, warehouses, deployments
    }

    let info: Info?
    let items: [ProductItem]
    let continuation: String?
    let total: Int?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Field.self)
        guard try values.decode(Bool.self, forKey: .success) else { throw CloudflareAPIError.invalidResponse }
        info = try values.decodeIfPresent(Info.self, forKey: .resultInfo)
        var token = try values.decodeIfPresent(String.self, forKey: .nextPageToken)
        var reportedTotal = info?.totalCount
        if try values.decodeNil(forKey: .result), reportedTotal == 0, case .some(0) = info?.count {
            items = []
        } else if let object = try? values.nestedContainer(keyedBy: Field.self, forKey: .result) {
            let arrays: [Field] = [.buckets, .images, .liveInputs, .applications, .items, .registrations,
                                   .sites, .greTunnels, .ipsecTunnels, .routes, .warehouses, .deployments]
            guard let field = arrays.first(where: object.contains) else { throw CloudflareAPIError.invalidResponse }
            items = try object.decode([ProductItem].self, forKey: field)
            token = try object.decodeIfPresent(String.self, forKey: .continuationToken)
                ?? object.decodeIfPresent(String.self, forKey: .nextPageToken) ?? token
            reportedTotal = try object.decodeIfPresent(Int.self, forKey: .total) ?? reportedTotal
        } else {
            items = try values.decode([ProductItem].self, forKey: .result)
        }
        continuation = token ?? info?.nextPageToken ?? info?.cursor
        total = reportedTotal
    }
}

struct ProductRequest: Sendable {
    let source: ProductSource
    let root: String
    var zone: String?
    var parent: String?
    var prefix: String?

    var path: String { "\(root)/\(source.path)" }

    private func query(page: Int, cursor: String?) -> [URLQueryItem] {
        var values: [String: String] = [:]
        switch source.pagination {
        case .single: break
        case .page, .smallPage:
            values = ["page": String(page), "per_page": source.pagination == .smallPage ? "10" : "50"]
        case .cursor, .image, .library, .token, .limited:
            let key = source.pagination == .image ? "continuation_token" : source.pagination == .token ? "page_token" : "cursor"
            values[key] = cursor
            if source.pagination == .library { values["limit"] = "250" }
            else if source.pagination == .limited { values["limit"] = "100" }
            else { values["per_page"] = "50" }
        case .video:
            values["limit"] = "1000"
            values["before"] = cursor
        }
        if source.type == "cloudflared_tunnel" { values["is_deleted"] = "false" }
        return values.map { URLQueryItem(name: $0.key, value: $0.value) }
    }

    func list(using inventory: ResourceInventory, tagged: Set<Resource.ID>) async throws -> [Resource] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var rows: [Resource] = []
        var seen = Set<String>()
        var cursor: String?
        var received = 0
        var total: Int?
        for number in 1 ... 1000 {
            try Task.checkCancellation()
            let data = try await inventory.read(path, query(page: number, cursor: cursor))
            let page = try decoder.decode(ProductPage.self, from: data)
            try Task.checkCancellation()
            for item in page.items {
                if source.type == "app_library_application" {
                    guard let origin = item.source else { throw CloudflareAPIError.invalidResponse }
                    if origin.lowercased() == "cloudflare" { continue }
                }
                let type = source.type
                let nameIsID = ["r2_bucket", "vectorize_index", "ai_search_namespace", "artifact_namespace", "access_tag"].contains(type)
                guard var raw = nameIsID ? item.label : item.id, !raw.isEmpty else { throw CloudflareAPIError.invalidResponse }
                if type == "ai_gateway", let internalID = item.internalID, tagged.contains(.init(type: type, raw: internalID)) {
                    raw = internalID
                }
                let owner = type == "ai_search_instance" ? parent ?? item.namespace ?? "default" : parent
                let id = Resource.ID(type: type, raw: raw, parent: owner)
                let name = item.label ?? item.id ?? raw
                let script = type == "worker_route" || type == "worker_domain" ? item.workerScript : nil
                rows.append(Resource(id: id, name: prefix.map { "\($0) · \(name)" } ?? name, zone: zone ?? item.zone,
                                     tags: nil, workerScript: script, lastChanged: item.lastChanged))
            }
            received += page.items.count
            total = page.total ?? total
            var next = page.continuation
            switch source.pagination {
            case .page, .smallPage:
                guard page.info?.page == nil || page.info?.page == number else { throw CloudflareAPIError.invalidResponse }
                let size = page.info?.perPage ?? (source.pagination == .smallPage ? 10 : 50)
                let more = total.map { received < $0 } ?? page.info?.totalPages.map { number < $0 } ?? (size > 0 && page.items.count >= size)
                if more {
                    guard !page.items.isEmpty else { throw CloudflareAPIError.invalidResponse }
                    continue
                }
            case .video:
                if page.items.count == 1000 {
                    guard let created = page.items.last?.created else { throw CloudflareAPIError.invalidResponse }
                    next = created
                }
            case .single:
                guard next?.isEmpty != false, (page.info?.totalPages ?? 1) <= 1 else {
                    throw CloudflareAPIError.invalidResponse
                }
            default:
                if let next, !next.isEmpty {
                    guard seen.insert(next).inserted else { throw CloudflareAPIError.invalidResponse }
                    cursor = next
                    continue
                }
            }
            if source.pagination == .video, let next, !next.isEmpty {
                guard seen.insert(next).inserted else { throw CloudflareAPIError.invalidResponse }
                cursor = next
                continue
            }
            guard total == nil || total == received else { throw CloudflareAPIError.invalidResponse }
            return rows
        }
        throw CloudflareAPIError.invalidResponse
    }
}

extension ResourceInventory {
    private struct Outcome: Sendable {
        var rows: [Resource] = []
        var issue: String?
    }

    /// Limit simultaneous reads across every product and zone in the account.
    private func collect(_ requests: [ProductRequest], tagged: Set<Resource.ID>) async throws -> [Outcome] {
        try await withThrowingTaskGroup(of: Outcome.self) { group in
            var results: [Outcome] = []
            var iterator = requests.makeIterator()
            func enqueue(_ request: ProductRequest) {
                group.addTask {
                    let type = request.source.type
                    do {
                        return try await Outcome(rows: request.list(using: self, tagged: tagged))
                    } catch {
                        try Task.checkCancellation()
                        let reason: String
                        switch error {
                        case CloudflareAPIError.featureDisabled: reason = "feature not enabled"
                        case CloudflareAPIError.planUnavailable: reason = "unavailable on this plan"
                        case CloudflareAPIError.forbidden: reason = "access denied"
                        case CloudflareAPIError.httpStatus(429), CloudflareAPIError.unauthorized: throw error
                        case CloudflareAPIError.httpStatus(let code): reason = "HTTP \(code)"
                        case CloudflareAPIError.invalidResponse, is DecodingError: reason = "incomplete response"
                        case URLError.timedOut: reason = "timed out"
                        default: throw error
                        }
                        return Outcome(issue: "\(Resource.title(type)): \(reason)")
                    }
                }
            }
            for _ in 0 ..< 4 {
                if let request = iterator.next() { enqueue(request) }
            }
            while let result = try await group.next() {
                results.append(result)
                if let request = iterator.next() { enqueue(request) }
            }
            return results
        }
    }

    func expanded(account: String, name: String, preview: (@MainActor @Sendable (InventorySnapshot) -> Void)? = nil) async throws -> InventorySnapshot {
        let initial = try await load(account: account)
        try Task.checkCancellation()
        await preview?(initial)
        var rows = Dictionary(uniqueKeysWithValues: initial.resources.map { ($0.id, $0) })
        let tagged = Set(rows.keys)
        let tagsAvailable = !initial.issues.contains { $0.hasPrefix("Tags:") }
        var issues = initial.issues
        let root = "accounts/\(account)"
        func merge(_ row: Resource) {
            var item = row
            if tagsAvailable, ProductSource.taggable.contains(row.id.type) {
                item.tags = rows[row.id]?.tags ?? [:]
            }
            rows[row.id] = item
        }
        merge(Resource(id: .init(type: "account", raw: account), name: name, zone: nil, tags: nil))
        var requests = ProductSource.account.map { ProductRequest(source: $0, root: root) }
        for row in initial.resources where !row.tagOnly {
            let raw = row.id.raw
            guard Self.safeSegment(raw) else { continue }
            switch row.id.type {
            case "zone":
                requests += ProductSource.zone.map { ProductRequest(source: $0, root: "zones/\(raw)", zone: raw) }
            case "worker":
                if Self.safeSegment(row.name) {
                    let deployments = ProductSource("worker_deployment", "workers/scripts/\(row.name)/deployments", .page)
                    requests.append(ProductRequest(source: deployments, root: root, parent: raw, prefix: row.name))
                }
                let source = ProductSource("worker_version", "workers/workers/\(raw)/versions", .page)
                requests.append(ProductRequest(source: source, root: root, parent: raw, prefix: row.name))
            case "access_application":
                let source = ProductSource("access_application_policy", "access/apps/\(raw)/policies", .page)
                requests.append(ProductRequest(source: source, root: root, zone: row.zone, parent: raw, prefix: row.name))
            default: break
            }
        }
        var failures: [String: Int] = [:]
        for depth in 0 ... 1 {
            let results = try await collect(requests, tagged: tagged)
            requests = []
            for result in results {
                if let issue = result.issue { failures[issue, default: 0] += 1 }
                for row in result.rows {
                    merge(row)
                    guard depth == 0 else { continue }
                    if row.id.type == "dispatch_namespace", Self.safeSegment(row.name) {
                        let source = ProductSource("namespace_worker", "workers/dispatch/namespaces/\(row.name)/scripts")
                        requests.append(ProductRequest(source: source, root: root, prefix: row.name))
                    }
                    if row.id.type == "ai_search_namespace", row.name != "default", Self.safeSegment(row.name) {
                        let source = ProductSource("ai_search_instance", "ai-search/namespaces/\(row.name)/instances", .page)
                        requests.append(ProductRequest(source: source, root: root, parent: row.id.raw, prefix: row.name))
                    }
                }
            }
        }
        Self.joinUnscopedSearchTags(&rows, failures: &failures)
        issues += failures.keys.sorted().map { key in
            let count = failures[key] ?? 0
            return count > 1 ? "\(key) (\(count) listings)" : key
        }
        try Task.checkCancellation()
        return InventorySnapshot(resources: rows.values.sorted(by: Resource.ordered), issues: issues, updated: Date())
    }

    /// Account-level tag rows can omit the namespace. Never guess across incomplete listings.
    private static func joinUnscopedSearchTags(_ rows: inout [Resource.ID: Resource], failures: inout [String: Int]) {
        let instances = rows.values.filter { $0.id.type == "ai_search_instance" }
        let listed = Dictionary(grouping: instances.filter { !$0.tagOnly }, by: { $0.id.raw })
        let complete = !failures.keys.contains { $0.hasPrefix("AI Search Instance:") || $0.hasPrefix("AI Search Namespace:") }
        for tag in instances where tag.tagOnly && tag.id.parent == nil {
            guard let matches = listed[tag.id.raw] else { continue }
            rows.removeValue(forKey: tag.id)
            if complete, matches.count == 1, let match = matches.first, match.tags?.isEmpty == true {
                rows[match.id]?.tags = tag.tags
            } else {
                for match in matches where match.tags?.isEmpty == true {
                    rows[match.id]?.tags = nil
                }
                failures["AI Search Instance: tag namespace unknown", default: 0] += 1
            }
        }
    }

    private static func safeSegment(_ id: String) -> Bool {
        !id.isEmpty && id != "." && id != ".." && !id.contains("/")
    }
}
