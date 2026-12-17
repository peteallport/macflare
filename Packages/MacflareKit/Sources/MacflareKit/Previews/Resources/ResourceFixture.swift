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

    @State private var demo = DemoEnvironment()

    var body: some View {
        if let snapshot {
            ResourceWorkspace(account: "snapshot", store: store, frozen: true) { _ in snapshot }
        } else if empty {
            ResourceWorkspace(account: "empty", store: store, frozen: true) { _ in DemoEnvironment.sample(profile: .empty) }
        } else {
            ResourceWorkspace(account: "fixture", store: store, demo: demo) { try await demo.load($0) }
        }
    }
}

#Preview("Resource Workspace") { ResourceFixture().frame(width: 1000, height: 600) }
#Preview("Empty Workspace") { ResourceFixture(empty: true).frame(width: 900, height: 550) }
#endif
