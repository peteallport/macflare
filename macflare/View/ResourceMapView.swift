//
//  ResourceMapView.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

/// Draw through the window toolbar, but fit the cards in the unobscured part of the map.
struct MapTable<Map: View, Table: View>: View {
    let showingMap: Bool
    @ViewBuilder let map: (CGFloat) -> Map
    @ViewBuilder let table: () -> Table
    @Environment(\.self) private var environment

    var body: some View {
        GeometryReader { proxy in
            let header = proxy.safeAreaInsets.top
            if showingMap {
                MapSplit(map: map(header).environment(\.self, environment),
                         table: table().environment(\.self, environment))
                    .ignoresSafeArea(.container, edges: .top)
                    .background {
                        if #available(macOS 26, *) { MapTitlebar() }
                    }
            } else { table() }
        }
    }
}

/// A nested SwiftUI split can repeatedly invalidate the window's constraints at narrow widths.
/// Let AppKit own the divider and pane sizes. The map already accounts for the toolbar inset.
private struct MapSplit<Map: View, Table: View>: NSViewControllerRepresentable {
    let map: Map
    let table: Table

    func makeCoordinator() -> (map: NSHostingController<Map>, table: NSHostingController<Table>) {
        (NSHostingController(rootView: map), NSHostingController(rootView: table))
    }

    func makeNSViewController(context: Context) -> NSSplitViewController {
        let controller = NSSplitViewController()
        controller.splitView.isVertical = false
        controller.splitView.dividerStyle = .thin
        func addPane<Content: View>(_ host: NSHostingController<Content>, minimum: CGFloat) {
            host.sizingOptions = []
            host.safeAreaRegions = []
            let item = NSSplitViewItem(viewController: host)
            item.minimumThickness = minimum
            controller.addSplitViewItem(item)
        }
        addPane(context.coordinator.map, minimum: 160)
        addPane(context.coordinator.table, minimum: 120)
        return controller
    }

    func updateNSViewController(_ controller: NSSplitViewController, context: Context) {
        context.coordinator.map.rootView = map
        context.coordinator.table.rootView = table
    }
}

/// A nested split view can keep an opaque title bar even with a hidden SwiftUI toolbar background.
/// Keep the native toolbar controls and restore the window's original style when the map closes.
private struct MapTitlebar: NSViewRepresentable {
    final class Anchor: NSView {
        private var restore: (() -> Void)?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            restore?()
            restore = nil
            guard let newWindow, newWindow.styleMask.contains(.fullSizeContentView) else { return }
            let transparent = newWindow.titlebarAppearsTransparent
            let separator = newWindow.titlebarSeparatorStyle
            newWindow.titlebarAppearsTransparent = true
            newWindow.titlebarSeparatorStyle = .none
            restore = { [weak newWindow] in
                newWindow?.titlebarAppearsTransparent = transparent
                newWindow?.titlebarSeparatorStyle = separator
            }
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {}
}

struct ResourceMapView: View {
    let account: String
    let access: CloudflareAuthManager?
    let fixture: Bool
    let items: [Resource]
    let focus: Resource.ID
    let headerHeight: CGFloat
    @Binding var scanning: Bool
    let select: (Resource.ID) -> Void
    @State private var maps = [Resource.ID: ResourceMap]()
    @State private var completed = 0
    @State private var failed = 0
    @State private var limited = false

    var body: some View {
        let services = items.filter { $0.id.type == "worker" || $0.id.type == "pages_project" }
        Group {
            if let map = maps[focus] {
                ConnectionDiagram(map: map.withKnownInputs(from: maps), headerHeight: headerHeight, focus: select)
                    .id(focus)
            } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: focus) {
            // Only use Cloudflare's original names and IDs to request settings.
            guard maps[focus] == nil, let row = items.first(where: { $0.id == focus }) else { return }
            let result = await connections(row)
            guard !Task.isCancelled else { return }
            maps[focus] = result
        }
        .overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 4) {
                if scanning {
                    HStack {
                        ProgressView(value: Double(completed), total: Double(max(1, services.count))).frame(width: 72)
                        Button("Stop") { scanning = false }
                    }
                }
                if limited { Text("Rate Limit Reached") }
                if failed > 0 { Text("Partial Coverage").help("\(failed) services unavailable") }
            }
            .foregroundStyle(.secondary).padding(12).padding(.top, headerHeight)
        }
        .task(id: scanning) {
            guard scanning else { return }
            completed = 0
            failed = 0
            limited = false
            for service in services {
                guard !Task.isCancelled, scanning else { return }
                let result = await connections(service)
                guard !Task.isCancelled, scanning else { return }
                maps[service.id] = result
                completed += 1
                if !result.unavailable.isEmpty { failed += 1 }
                if result.rateLimited { limited = true; break }
            }
            scanning = false
        }
        .onDisappear { scanning = false }
    }

    private func connections(_ row: Resource) async -> ResourceMap {
        #if DEBUG
        if fixture {
            var map = ResourceMap(row, rows: items)
            if row.id.type == "worker" {
                map.outputs = items.filter { ["d1_database", "kv_namespace", "queue", "r2_bucket"].contains($0.id.type) }
                    .map { MapEndpoint($0) }
            } else if row.id.type == "cloudflared_tunnel" {
                return await .tunnel(TunnelRow(id: row.id.raw, named: NamedTunnel(id: row.id.raw, name: row.name, status: "healthy")),
                                     api: nil, fixture: true)
            }
            return map
        }
        #endif
        guard let access else { return ResourceMap(row, rows: items) }
        let client = access.makeAPIClient()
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
