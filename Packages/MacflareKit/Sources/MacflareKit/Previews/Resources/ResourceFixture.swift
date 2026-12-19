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

    @State private var demo = DemoEnvironment(snapshot: DemoEnvironment.sample(count: 11))

    var body: some View {
        if let snapshot {
            ResourceWorkspace(account: "snapshot", store: store, section: $section, frozen: true) { _ in snapshot }
        } else if empty {
            ResourceWorkspace(account: "empty", store: store, section: $section, frozen: true) { _ in DemoEnvironment.sample(profile: .empty) }
        } else {
            ResourceWorkspace(account: "fixture", store: store, section: $section, demo: demo) { try await demo.load($0) }
        }
    }
}

#Preview("Resource Workspace") { ResourceFixture(section: .constant(.resources)).frame(width: 1000, height: 600) }
#Preview("Empty Workspace") { ResourceFixture(section: .constant(.resources), empty: true).frame(width: 900, height: 550) }
#endif
