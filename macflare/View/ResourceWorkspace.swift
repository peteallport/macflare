//
//  ResourceWorkspace.swift
//  macflare
//
//  Created by Peter C. Allport on 12/13/26.
//

import SwiftUI

struct ResourceWorkspace: View {
    let account: String
    let store: ResourceStore
    let load: @MainActor (String) async throws -> InventorySnapshot
    @Environment(\.scenePhase) private var phase
    @State private var filter = ResourceFilter()
    @State private var grouped = false
    @State private var selection: ResourceSelection?
    @State private var inspector = false
    @State private var revision = 0

    var body: some View {
        let rows = store.resources(for: account)
        let domains = rows.filter { $0.id.type == "zone" }
        let visible = rows.filter(filter.matches)
        NavigationSplitView {
            ResourceSidebar(rows: rows, scope: $filter.scope)
                .navigationSplitViewColumnWidth(min: 155, ideal: 210, max: 360)
        } detail: {
            VStack(spacing: 0) {
                ResourceControls(filter: $filter, grouped: $grouped, types: Set(rows.map(\.id.type)).sorted())
                Divider()
                ResourceList(rows: visible, grouped: grouped, selection: $selection)
                    .overlay {
                        if visible.isEmpty {
                            if store.refreshing && store.snapshot == nil {
                                ProgressView("Loading resources…")
                            } else if filter != ResourceFilter() {
                                ContentUnavailableView("No Matches", systemImage: "magnifyingglass")
                            } else if store.failure != nil || store.snapshot?.issues.isEmpty == false {
                                ContentUnavailableView("Resources Unavailable", systemImage: "exclamationmark.cloud",
                                                       description: Text("Check coverage and the OAuth client’s read permissions."))
                            } else {
                                ContentUnavailableView("No Resources Found", systemImage: "tray")
                            }
                        }
                    }
                Divider()
                ResourceStatus(store: store, count: visible.count)
            }
            .navigationTitle("Resources")
            .inspector(isPresented: $inspector) {
                ResourceInspector(row: visible.first { $0.id == selection?.id })
                    .inspectorColumnWidth(min: 190, ideal: 250, max: 400)
            }
            .toolbar {
                ToolbarItem {
                    Picker("Domains", selection: $filter.domain) {
                        Text("All Domains").tag(String?.none)
                        if let domain = filter.domain, !domains.contains(where: { $0.id.raw == domain }) {
                            Text("Saved Domain").tag(Optional(domain))
                        }
                        ForEach(domains) { domain in
                            Text(domain.name).tag(Optional(domain.id.raw))
                        }
                    }
                    .labelsHidden()
                    .help("Limit results to a zone and its resources")
                    .disabled(domains.isEmpty && filter.domain == nil)
                }
                ToolbarItem {
                    Button("Refresh Resources", systemImage: "arrow.clockwise") { revision += 1 }
                        .keyboardShortcut("r")
                        .disabled(store.refreshing)
                }
                ToolbarItem {
                    Button("Inspector", systemImage: "sidebar.right") { inspector.toggle() }
                        .keyboardShortcut("i", modifiers: [.command, .option])
                }
            }
        }
        .onChange(of: grouped) { selection = nil }
        .onChange(of: filter.domain) {
            UserDefaults.standard.set(filter.domain, forKey: "resourceDomain." + account)
        }
        .onChange(of: visible) { _, matches in
            guard let selection else { return }
            if !matches.contains(where: { $0.id == selection.id && ResourceFilter(scope: selection.section).matches($0) }) {
                self.selection = nil
            }
        }
        .onAppear {
            store.select(account)
            filter.domain = UserDefaults.standard.string(forKey: "resourceDomain." + account)
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .active && !store.refreshing { revision += 1 }
        }
        .task(id: revision) {
            guard !Task.isCancelled else { return }
            store.select(account)
            while !Task.isCancelled {
                await store.refresh(load)
                guard !Task.isCancelled else { return }
                if let snapshot = store.snapshot, snapshot.issues.isEmpty, store.failure == nil,
                   let domain = filter.domain, !snapshot.resources.contains(where: { $0.id.type == "zone" && $0.id.raw == domain }) {
                    filter.domain = nil
                }
                do { try await Task.sleep(for: .seconds(store.retrySeconds)) }
                catch { return }
            }
        }
    }
}

private struct ResourceSidebar: View {
    let rows: [Resource]
    @Binding var scope: ResourceScope

    var body: some View {
        let sections = ResourceGroup.sections(rows)
        List(selection: $scope) {
            Label("Resources", systemImage: "square.grid.2x2")
                .badge(rows.count).tag(ResourceScope.all)
            Label("Tagged", systemImage: "tag")
                .badge(rows.filter { $0.tags?.isEmpty == false }.count).tag(ResourceScope.tagged)
            Label("Untagged", systemImage: "tag.slash")
                .badge(rows.filter { $0.tags?.isEmpty == true }.count).tag(ResourceScope.untagged)
            if rows.contains(where: { $0.tags == nil }) {
                Label("Tags Unknown", systemImage: "questionmark.circle").tag(ResourceScope.unknown)
            }
            Section("Tag Keys") {
                ForEach(sections) { group in
                    if case .key = group.id {
                        Label(group.title, systemImage: "number").badge(group.rows.count).tag(group.id)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

private struct ResourceControls: View {
    @Binding var filter: ResourceFilter
    @Binding var grouped: Bool
    let types: [String]
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                TextField("Filter by Resource Name", text: $filter.name)
                    .focused($searching)
                    .accessibilityIdentifier("resourceName")
                TextField("Filter by Tag (env=prod)", text: $filter.tag)
                    .accessibilityIdentifier("resourceTag")
            }
            .textFieldStyle(.roundedBorder)
            HStack {
                Picker("Resource Type", selection: $filter.type) {
                    Text("All Types").tag(String?.none)
                    if let type = filter.type, !types.contains(type) {
                        Text(Resource.title(type)).tag(Optional(type))
                    }
                    ForEach(types, id: \.self) { type in
                        Text(Resource.title(type)).tag(Optional(type))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 180)
                Toggle("Group by Tag Key", isOn: $grouped)
                Spacer()
                Button("Clear Filters") { filter = ResourceFilter() }
                    .disabled(filter == ResourceFilter())
            }
        }
        .padding(12)
        .focusedSceneValue(\.findResource, { searching = true })
    }
}
