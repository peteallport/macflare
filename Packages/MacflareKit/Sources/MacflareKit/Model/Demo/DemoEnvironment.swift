//
//  DemoEnvironment.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation

enum DemoProfile: String, CaseIterable, Sendable {
    case personal = "Personal"
    case smallBusiness = "Small Business"
    case enterprise = "Enterprise"
    case empty = "Empty Account"
    case restricted = "Restricted"
    case degraded = "Degraded Service"

    var resourceCount: Int {
        switch self {
        case .empty: 0
        case .enterprise: 10_000
        case .smallBusiness: 1_000
        case .personal, .restricted, .degraded: 100
        }
    }
}

enum DemoFailure: String, CaseIterable, Sendable {
    case none = "None"
    case offline = "Offline"
    case rateLimited = "Rate Limited"
    case denied = "Access Denied"
    case partial = "Partial Coverage"
}

/// A session owns exactly one simulated account. No client, credentials, or persistence are required.
@MainActor
final class DemoEnvironment {
    enum EditError: Error {
        case stale, readOnly
    }

    private(set) var snapshot: InventorySnapshot
    var latency: Duration
    var failure: DemoFailure
    var onCommit: ((InventorySnapshot) -> Void)?
    #if DEBUG
    struct WorkspaceState: Equatable {
        var proposals = [Resource.ID: ResourcePreview]()
        var notice: String?
        var filter = ResourceFilter()
        var tokens = [SearchToken]()
        var inspector = true
        var section = Workspace.resources
        var showMap = true
        var tunnels = TunnelBrowserState()
    }

    var replaySeed: WorkspaceState?
    var onReplayChange: ((WorkspaceState) -> Void)?
    #endif
    private let readOnly: Bool

    init(profile: DemoProfile = .personal, latency: Duration = .zero, failure: DemoFailure = .none) {
        snapshot = Self.sample(profile: profile)
        readOnly = profile == .restricted
        self.latency = latency
        self.failure = failure
    }

    init(snapshot: InventorySnapshot, latency: Duration = .zero, failure: DemoFailure = .none, readOnly: Bool = false) {
        self.snapshot = snapshot
        self.readOnly = readOnly
        self.latency = latency
        self.failure = failure
    }

    func load(_: String) async throws -> InventorySnapshot {
        if latency > .zero { try await Task.sleep(for: latency) }
        try Task.checkCancellation()
        switch failure {
        case .none: return snapshot
        case .offline: throw URLError(.notConnectedToInternet)
        case .rateLimited: throw CloudflareAPIError.httpStatus(429)
        case .denied: return InventorySnapshot(resources: [], issues: ["Resources: access denied"], updated: snapshot.updated)
        case .partial:
            return InventorySnapshot(resources: snapshot.resources.filter { $0.id.type != "worker" },
                                     issues: ["Workers: listing incomplete"], updated: snapshot.updated)
        }
    }

    /// Validate the complete batch against the current revision before publishing any changes.
    func commit(_ pending: [ResourcePreview]) throws {
        guard !readOnly, failure != .denied else { throw EditError.readOnly }
        if failure == .offline { throw URLError(.notConnectedToInternet) }
        if failure == .rateLimited { throw CloudflareAPIError.httpStatus(429) }
        let rows = Dictionary(snapshot.resources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var edits = [Resource.ID: ResourcePreview]()
        for change in pending {
            let id = change.original.id
            guard rows[id] == change.original, edits[id] == nil,
                  change.updated == nil || change.updated?.id == id else { throw EditError.stale }
            edits[id] = change
        }
        let updated = snapshot.resources.compactMap { row -> Resource? in
            guard let edit = edits[row.id] else { return row }
            return edit.updated
        }
        snapshot = InventorySnapshot(resources: updated, issues: snapshot.issues, updated: snapshot.updated.addingTimeInterval(1))
        onCommit?(snapshot)
    }

    static let edgeWorker = Resource(id: .init(type: "worker", raw: "sample-1"), name: "edge-router", zone: nil,
                                     tags: ["environment": "staging", "team": "Payments"])

    /// The same input always gives the same identities, parent relationships, and initial revision.
    static func sample(profile: DemoProfile = .personal, count: Int? = nil) -> InventorySnapshot {
        let total = max(0, count ?? profile.resourceCount)
        let timestamp = Date(timeIntervalSince1970: 1_735_689_600)
        var rows = [Resource]()
        rows.reserveCapacity(total)
        let services = ["worker", "d1_database", "kv_namespace", "r2_bucket", "queue", "dns_record"]
        let teams = ["Platform", "Payments", "Search", "Analytics"]
        // Keep the example relationships in the same inventory used by the table and replay.
        let tunnel = TunnelFixture.development
        let examples: [Int: Resource] = [
            1: edgeWorker,
            7: Resource(id: .init(type: "worker_domain", raw: "api"), name: "api.example.test",
                        zone: "example", tags: nil, workerScript: edgeWorker.name),
            8: Resource(id: .init(type: "worker_route", raw: "route"), name: "example.test/v1/*",
                        zone: "example", tags: nil, workerScript: edgeWorker.name),
            9: Resource(id: .init(type: "cloudflared_tunnel", raw: tunnel.id), name: tunnel.title, zone: nil, tags: nil),
            10: Resource(id: .init(type: "pages_project", raw: "web"), name: "storefront", zone: nil, tags: nil),
        ]
        let serviceNames = [2: "orders", 3: "sessions", 4: "product-images", 5: "fulfillment"]
        for index in 0 ..< total {
            if let example = examples[index] {
                rows.append(example)
                continue
            }
            let domain = index / 40
            let offset = index % 40
            let zone = domain == 0 ? "example" : "example-\(domain)"
            let type = offset == 0 ? "zone" : services[(offset - 1) % services.count]
            let name: String
            switch type {
            case "zone": name = "\(zone).test"
            case "dns_record": name = (offset == 6 ? "www" : "api-\(offset)") + ".\(zone).test"
            default: name = serviceNames[index] ?? type.replacingOccurrences(of: "_", with: "-") + "-\(index)"
            }
            let tags = index.isMultiple(of: 3) ? [:] : [
                "environment": index.isMultiple(of: 2) ? "production" : "staging",
                "team": teams[index % teams.count],
            ]
            rows.append(Resource(id: .init(type: type, raw: type == "zone" ? zone : "sample-\(index)"),
                                 name: name, zone: type == "zone" || type == "dns_record" ? zone : nil, tags: tags))
        }
        var issues = [String]()
        if profile == .restricted {
            rows.removeAll { $0.id.type == "dns_record" }
            issues = ["DNS records: access denied"]
        } else if profile == .degraded {
            rows.removeAll { $0.id.type == "worker" }
            issues = ["Workers: listing incomplete"]
        }
        return InventorySnapshot(resources: rows, issues: issues, updated: timestamp)
    }
}
