//
//  ResourceFixture.swift
//  macflare
//
//  Created by Peter C. Allport on 12/13/26.
//

#if DEBUG
import SwiftUI

struct ResourceFixture: View {
    @State private var store = ResourceStore()
    @Binding var section: Workspace
    var empty = false
    var snapshot: InventorySnapshot?

    var body: some View {
        ResourceWorkspace(account: snapshot == nil ? "fixture" : "snapshot", store: store, section: $section, fixture: true, frozen: snapshot != nil) { _ in
            if let snapshot { return snapshot }
            return InventorySnapshot(resources: empty ? [] : [
                Resource(id: .init(type: "zone", raw: "example"), name: "example.test", zone: "example",
                         tags: ["env": "prod", "team": "platform"]),
                Resource(id: .init(type: "worker", raw: "edge"), name: "edge-router", zone: nil,
                         tags: ["env": "staging"]),
                Resource(id: .init(type: "dns_record", raw: "www"), name: "www.example.test", zone: "example",
                         tags: [:]),
                Resource(id: .init(type: "worker_domain", raw: "api"), name: "api.example.test", zone: nil, tags: nil, workerScript: "edge-router"),
                Resource(id: .init(type: "worker_route", raw: "route"), name: "example.test/v1/*", zone: nil, tags: nil, workerScript: "edge-router"),
                Resource(id: .init(type: "cloudflared_tunnel", raw: "sample"), name: "Development", zone: nil, tags: nil),
                Resource(id: .init(type: "d1_database", raw: "data"), name: "orders", zone: nil, tags: nil),
                Resource(id: .init(type: "queue", raw: "jobs"), name: "fulfillment", zone: nil, tags: nil),
                Resource(id: .init(type: "kv_namespace", raw: "cache"), name: "sessions", zone: nil, tags: nil),
                Resource(id: .init(type: "r2_bucket", raw: "images"), name: "product-images", zone: nil, tags: nil),
                Resource(id: .init(type: "pages_project", raw: "web"), name: "storefront", zone: nil, tags: nil),
            ], issues: [], updated: Date())
        }
    }
}

#Preview("Resource Workspace") { ResourceFixture(section: .constant(.resources)).frame(width: 1000, height: 600) }
#Preview("Empty Workspace") { ResourceFixture(section: .constant(.resources), empty: true).frame(width: 900, height: 550) }
#endif
