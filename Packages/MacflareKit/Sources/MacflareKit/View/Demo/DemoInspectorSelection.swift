//
//  DemoInspectorSelection.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

/// Presentation values for one simulated selection. Identifiers and write access stay in the workspace.
public struct DemoInspectorSelection: Sendable {
    public let name: String
    public let typeName: String
    public let tagCount: Int

    init?(rows: [Resource], simulated: Bool) {
        guard simulated, rows.count == 1, let row = rows.first else { return nil }
        name = row.name
        typeName = Resource.title(row.id.type)
        tagCount = row.keys.count
    }
}

struct DemoInspectorAccessoryKey: EnvironmentKey {
    typealias Value = (@MainActor (DemoInspectorSelection) -> AnyView)?
    static let defaultValue: Value = nil
}

extension EnvironmentValues {
    var demoInspectorAccessory: DemoInspectorAccessoryKey.Value {
        get { self[DemoInspectorAccessoryKey.self] }
        set { self[DemoInspectorAccessoryKey.self] = newValue }
    }
}

public extension MacflareRootView {
    /// Supply an optional accessory for a single resource in the offline demo.
    /// Live accounts, imported snapshots, and empty or multiple selections omit it.
    func demoInspectorAccessory<Accessory: View>(
        @ViewBuilder content: @escaping @MainActor (DemoInspectorSelection) -> Accessory
    ) -> some View {
        environment(\.demoInspectorAccessory, { selection in AnyView(content(selection)) })
    }
}
