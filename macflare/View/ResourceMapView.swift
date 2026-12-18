//
//  ResourceMapView.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

struct ResourceMapView: View {
    var account: CloudflareAccount?
    var store = ResourceStore()
    var snapshot: InventorySnapshot?
    var fixture = false
    @Environment(CloudflareAuthManager.self) private var auth
    @State private var selection: Resource.ID?
    @State private var type = ""
    @State private var search = ""
    @State private var revision = 0
    @State private var maps = [Resource.ID: ResourceMap]()
    @State private var loading: Resource.ID?
    @State private var mapDate: Date?
    @State private var scanning = false
    @State private var completed = 0
    @State private var failed = 0
    @State private var limited = false

    private var rows: [Resource] {
        #if DEBUG
        if fixture { return Self.samples }
        #endif
        if let account { return store.resources(for: account.id) }
        return snapshot?.resources ?? []
    }

    private var updated: Date? { account == nil ? snapshot?.updated : store.snapshot?.updated }

    var body: some View {
        let items = rows
        let types = Set(items.map(\.id.type)).sorted { Resource.title($0) < Resource.title($1) }
        let filtered = items.filter { item in
            (type.isEmpty || type == item.id.type) && (search.isEmpty || item.name.localizedCaseInsensitiveContains(search)
                || item.id.raw.localizedCaseInsensitiveContains(search) || Resource.title(item.id.type).localizedCaseInsensitiveContains(search))
        }
        let services = items.filter { $0.id.type == "worker" || $0.id.type == "pages_project" }
        let focus = filtered.first { $0.id == selection }
            ?? filtered.first { $0.id.type == "worker" }
            ?? filtered.first { $0.id.type == "cloudflared_tunnel" }
            ?? filtered.first
        let issues = store.snapshot?.issues ?? snapshot?.issues ?? []
        NavigationSplitView {
            List(filtered, selection: Binding(get: { focus?.id }, set: { selection = $0 })) { item in
                HStack(spacing: 6) {
                    Image(systemName: item.symbol).foregroundStyle(.secondary).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        Text(Resource.title(item.id.type)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .help(item.name).padding(.vertical, 3).tag(item.id)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 155, ideal: 220, max: 360)
        } detail: {
            Group {
                if let focus {
                    if let map = maps[focus.id] {
                        ConnectionDiagram(map: map.withKnownInputs(from: maps)) { destination in
                            type = ""
                            search = ""
                            selection = destination
                        }
                        .id(focus.id)
                    } else { ProgressView() }
                } else if store.refreshing {
                    ProgressView("Loading Resources")
                } else {
                    ContentUnavailableView("No Resources", systemImage: "point.3.connected.trianglepath.dotted")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: Focus.resource(id: focus?.id, updated: updated, revision: revision)) {
                if mapDate != updated {
                    maps.removeAll()
                    mapDate = updated
                    failed = 0
                    limited = false
                    scanning = false
                }
                guard let focus else { loading = nil; return }
                loading = focus.id
                let result = await connections(focus, items: items)
                guard !Task.isCancelled else { return }
                maps[focus.id] = result
                loading = nil
            }
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    if scanning {
                        HStack {
                            ProgressView(value: Double(completed), total: Double(max(1, services.count))).frame(width: 72)
                            Button("Stop") { scanning = false }
                        }
                    } else if store.refreshing || (loading != nil && focus.flatMap({ maps[$0.id] }) != nil) {
                        ProgressView().controlSize(.small)
                    }
                    if limited { Text("Rate Limit Reached") }
                    else if let error = store.failure { Text(error) }
                    if failed > 0 || !issues.isEmpty {
                        Text("Partial Coverage")
                            .help((issues + (failed > 0 ? ["\(failed) services unavailable"] : [])).joined(separator: "\n"))
                    }
                }.foregroundStyle(.secondary).padding(12)
            }
            .searchable(text: $search, placement: .toolbar, prompt: "Search Resources")
            .toolbar {
                ToolbarItem(id: "map-filters") {
                    Menu("Filters", systemImage: type.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                        Picker("Resource Type", selection: $type) {
                            Text("All Types").tag("")
                            ForEach(types, id: \.self) { Text(Resource.title($0)).tag($0) }
                        }
                        Button("Clear Filters") { search = ""; type = "" }
                            .disabled(search.isEmpty && type.isEmpty)
                        Divider()
                        if (account != nil || fixture) && !services.isEmpty {
                            Button(scanning ? "Stop Finding Connections" : "Find Connections") { scanning.toggle() }
                                .disabled(store.refreshing)
                        }
                        if account != nil {
                            Button("Refresh Resources") { revision += 1 }.keyboardShortcut("r")
                                .disabled(store.refreshing || scanning)
                        }
                        Text("\(filtered.count) Resources")
                        if let updated { Text("Inventory \(updated, style: .relative) ago") }
                    }.help("Filter Resources and Find Connections")
                }
            }
        }
        .task(id: scanning) {
            guard scanning else { return }
            completed = 0
            failed = 0
            limited = false
            for service in services {
                guard !Task.isCancelled, scanning else { return }
                let result = await connections(service, items: items)
                guard !Task.isCancelled, scanning else { return }
                maps[service.id] = result
                completed += 1
                if !result.unavailable.isEmpty { failed += 1 }
                if result.rateLimited { limited = true; break }
            }
            scanning = false
        }
        .task(id: revision) {
            guard let account else { return }
            store.select(account.id)
            if revision == 0, let cached = store.snapshot, cached.issues.isEmpty, Date().timeIntervalSince(cached.updated) < 60 { return }
            await store.refresh { id in
                try await auth.makeAPIClient().inventory(account: id, name: account.name, preview: store.preview(for: id))
            }
        }
    }

    private enum Focus: Equatable {
        case resource(id: Resource.ID?, updated: Date?, revision: Int)
    }

    private func connections(_ row: Resource, items: [Resource]) async -> ResourceMap {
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
        guard let account else { return ResourceMap(row, rows: items) }
        let client = auth.makeAPIClient()
        do {
            if row.id.type == "cloudflared_tunnel" {
                let api = TunnelAPI(client: client, account: account.id)
                let named = try await api.tunnel(row.id.raw)
                return await .tunnel(TunnelRow(id: row.id.raw, named: named), api: api, fixture: false)
            }
            return try await .configured(row, rows: items, account: account.id, inventory: client.resourceInventory)
        } catch {
            var map = ResourceMap(row, rows: items)
            if case CloudflareAPIError.httpStatus(429) = error { map.rateLimited = true }
            map.unavailable.append(map.rateLimited ? "Rate Limit Reached" : "Service Settings")
            return map
        }
    }

    #if DEBUG
    private static let samples: [Resource] = [
        Resource(id: .init(type: "worker", raw: "edge"), name: "edge-router", zone: nil, tags: [:]),
        Resource(id: .init(type: "worker_domain", raw: "api"), name: "api.example.test", zone: nil, tags: nil, workerScript: "edge-router"),
        Resource(id: .init(type: "worker_route", raw: "route"), name: "example.test/v1/*", zone: nil, tags: nil, workerScript: "edge-router"),
        Resource(id: .init(type: "cloudflared_tunnel", raw: "sample"), name: "Development", zone: nil, tags: nil),
        Resource(id: .init(type: "d1_database", raw: "data"), name: "orders", zone: nil, tags: nil),
        Resource(id: .init(type: "queue", raw: "jobs"), name: "fulfillment", zone: nil, tags: nil),
        Resource(id: .init(type: "kv_namespace", raw: "cache"), name: "sessions", zone: nil, tags: nil),
        Resource(id: .init(type: "r2_bucket", raw: "images"), name: "product-images", zone: nil, tags: nil),
        Resource(id: .init(type: "pages_project", raw: "web"), name: "storefront", zone: nil, tags: nil),
    ]
    #endif
}
