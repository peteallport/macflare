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

    var body: some View {
        ResourceWorkspace(account: "fixture", store: store) { _ in
            InventorySnapshot(resources: empty ? [] : [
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
