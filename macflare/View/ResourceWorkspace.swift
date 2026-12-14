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
    var frozen = false
    let load: @MainActor (String) async throws -> InventorySnapshot
    @Environment(\.scenePhase) private var phase
    @State private var filter = ResourceFilter()
    @State private var grouped = false
    @State private var selection = Set<ResourceSelection>()
    @State private var editing = false
    @State private var proposals: [Resource.ID: TagChange] = [:]
    @State private var invalidated = false
    @State private var sort = ResourceSort.name
    @State private var inspector = false
    @State private var revision = 0

    var body: some View {
        let original = store.resources(for: account)
        let rows = proposals.isEmpty ? original : original.map { item in
            var row = item
            if let proposed = proposals[item.id], proposed.original.tags == item.tags, item.canPreviewTags {
                row.tags = proposed.tags
            }
            return row
        }
        let domains = rows.filter { $0.id.type == "zone" }
        let visible = sort.sorted(rows.filter(filter.matches))
        let ids = Set(selection.map(\.id))
        let selected = visible.filter { ids.contains($0.id) }
        NavigationSplitView {
            ResourceSidebar(rows: rows, scope: $filter.scope)
                .navigationSplitViewColumnWidth(min: 155, ideal: 210, max: 360)
        } detail: {
            VStack(spacing: 0) {
                ResourceControls(filter: $filter, grouped: $grouped, types: Set(rows.map(\.id.type)).sorted())
                Divider()
                if !proposals.isEmpty || invalidated {
                    HStack {
                        Label("Local Preview · \(proposals.count) Resources", systemImage: "pencil.circle")
                        if invalidated { Text("Source changed. Conflicting edits were discarded.").font(.caption) }
                        Spacer()
                        Button("Discard Preview") { proposals.removeAll(); invalidated = false }
                    }
                    .padding(10).background(.orange.opacity(0.12))
                }
                ResourceList(rows: visible, grouped: grouped, selection: $selection, sort: $sort,
                             proposed: Set(proposals.keys), showInspector: { inspector = true })
                    .overlay {
                        if visible.isEmpty {
                            if store.refreshing && store.snapshot == nil {
                                ProgressView("Loading resources…")
                            } else if rows.isEmpty,
                                      store.snapshot?.issues.contains(where: { $0.hasSuffix("access denied") }) == true {
                                ContentUnavailableView {
                                    Label("Resource Access Required", systemImage: "lock.icloud")
                                } description: {
                                    Text("Check your registered read permissions and sign in again.")
                                }
                            } else if store.refreshing {
                                ProgressView("Checking more resource types…")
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
                ResourceStatus(store: store, count: visible.count, frozen: frozen, selectionCount: selected.count) { type in
                    filter = ResourceFilter(type: type)
                }
            }
            .navigationTitle("Resources")
            .inspector(isPresented: $inspector) {
                ResourceInspector(rows: selected, edit: { editing = true })
                    .inspectorColumnWidth(min: 230, ideal: 280, max: 440)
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
                    Button("Manage Tags", systemImage: "tag") { editing = true }
                        .help("Manage Tags")
                        .disabled(!selected.contains(where: \.canPreviewTags))
                        .keyboardShortcut("t", modifiers: [.command, .shift])
                }
                if !frozen {
                    ToolbarItem {
                        Button("Refresh Resources", systemImage: "arrow.clockwise") { revision += 1 }
                            .keyboardShortcut("r")
                            .disabled(store.refreshing)
                    }
                }
                ToolbarItem {
                    Button("Inspector", systemImage: "sidebar.right") { inspector.toggle() }
                        .keyboardShortcut("i", modifiers: [.command, .option])
                }
            }
        }
        .sheet(isPresented: $editing) {
            TagEditor(rows: selected) { changes in
                let source = Dictionary(uniqueKeysWithValues: original.map { ($0.id, $0) })
                for change in changes {
                    guard let row = source[change.id] else { continue }
                    proposals[change.id] = row.tags == change.tags ? nil : TagChange(original: row, tags: change.tags)
                }
            }
        }
        .onChange(of: original) { _, current in
            guard !proposals.isEmpty else { return }
            let source = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
            let previous = proposals.count
            proposals = proposals.filter { id, proposal in
                source[id]?.tags == proposal.original.tags && source[id]?.canPreviewTags == true
            }
            if proposals.count < previous { invalidated = true }
        }
        .onChange(of: grouped) { selection.removeAll() }
        .onChange(of: filter.domain) {
            guard !frozen else { return }
            UserDefaults.standard.set(filter.domain, forKey: "resourceDomain." + account)
        }
        .onChange(of: visible) { _, matches in
            guard !selection.isEmpty else { return }
            let current = Dictionary(uniqueKeysWithValues: matches.map { ($0.id, $0) })
            selection = selection.filter { entry in
                guard let row = current[entry.id] else { return false }
                return ResourceFilter(scope: entry.section).matches(row)
            }
        }
        .onAppear {
            store.select(account)
            guard !frozen else { return }
            filter.domain = UserDefaults.standard.string(forKey: "resourceDomain." + account)
        }
        .onChange(of: phase) { _, newPhase in
            if !frozen && newPhase == .active && !store.refreshing,
               store.snapshot.map({ Date().timeIntervalSince($0.updated) >= 60 }) ?? true { revision += 1 }
        }
        .task(id: revision) {
            guard !Task.isCancelled else { return }
            store.select(account)
            while !Task.isCancelled {
                await store.refresh(load)
                guard !frozen, !Task.isCancelled else { return }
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
    #if DEBUG
    @AppStorage("debug.showTagStatus") private var showStatus = true
    @AppStorage("debug.showTagKeys") private var showKeys = true
    #else
    private let showStatus = true
    private let showKeys = true
    #endif

    var body: some View {
        let sections = ResourceGroup.sections(rows)
        List(selection: $scope) {
            Label("Resources", systemImage: "square.grid.2x2")
                .badge(rows.count).tag(ResourceScope.all)
            if showStatus {
                Label("Tagged", systemImage: "tag")
                    .badge(rows.filter { $0.tags?.isEmpty == false }.count).tag(ResourceScope.tagged)
                Label("Untagged", systemImage: "tag.slash")
                    .badge(rows.filter { $0.tags?.isEmpty == true }.count).tag(ResourceScope.untagged)
                if rows.contains(where: { $0.tags == nil && $0.supportsTags }) {
                    Label("Tags Unknown", systemImage: "questionmark.circle").tag(ResourceScope.unknown)
                }
            }
            if showStatus && rows.contains(where: { !$0.supportsTags }) {
                Label("Not Taggable", systemImage: "minus.circle")
                    .help("This resource type is outside Cloudflare’s resource tagging catalog.")
                    .badge(rows.filter { !$0.supportsTags }.count).tag(ResourceScope.unsupported)
            }
            if showKeys {
                Section("Tag Keys") {
                    ForEach(sections) { group in
                        if case .key = group.id {
                            Label(group.title, systemImage: "number").badge(group.rows.count).tag(group.id)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .monospacedDigit()
        #if DEBUG
        .onChange(of: showKeys) {
            if !showKeys, case .key = scope { scope = .all }
        }
        .onChange(of: showStatus) {
            if !showStatus, [.tagged, .untagged, .unknown, .unsupported].contains(scope) { scope = .all }
        }
        #endif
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
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter by Resource Name", text: $filter.name)
                    .focused($searching)
                    .accessibilityIdentifier("resourceName")
                Image(systemName: "tag").foregroundStyle(.secondary)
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
