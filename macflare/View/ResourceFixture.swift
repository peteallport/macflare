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
    var empty = false
    var snapshot: InventorySnapshot?

    var body: some View {
        ResourceWorkspace(account: snapshot == nil ? "fixture" : "snapshot", store: store, frozen: snapshot != nil) { _ in
            if let snapshot { return snapshot }
            return InventorySnapshot(resources: empty ? [] : [
                Resource(id: .init(type: "zone", raw: "example"), name: "example.test", zone: "example",
                         tags: ["env": "prod", "team": "platform"]),
                Resource(id: .init(type: "worker", raw: "edge"), name: "edge-router", zone: nil,
                         tags: ["env": "staging"]),
                Resource(id: .init(type: "dns_record", raw: "www"), name: "www.example.test", zone: "example",
                         tags: [:]),
            ], issues: [], updated: Date())
        }
    }
}

#Preview("Resource Workspace") { ResourceFixture().frame(width: 1000, height: 600) }
#Preview("Empty Workspace") { ResourceFixture(empty: true).frame(width: 900, height: 550) }
#endif
