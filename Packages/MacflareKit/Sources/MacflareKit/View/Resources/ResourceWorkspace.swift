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
    @Binding var section: Workspace
    var frozen = false
    var remember = false
    let access: CloudflareAuthManager?
    let demo: DemoEnvironment?
    let onDemoChange: ((String, Set<Resource.ID>) -> Void)?
    let load: @MainActor (String) async throws -> InventorySnapshot
    @Environment(\.scenePhase) private var phase
    @State private var filter = ResourceFilter()
    @State private var saved = SavedRows()
    @State private var selection = Set<ResourceSelection>()
    @State private var editing: TagEditRequest?
    @State private var batch: ResourceBatch?
    @State private var proposals: [Resource.ID: ResourcePreview] = [:]
    @State private var invalidated = false
    @State private var local = LocalResourceChanges()
    @State private var tagSave: TagSaveRequest?
    @State private var saveNotice: String?
    @State private var needsTagAccess = false
    @State private var storageError = false
    @State private var restoring = false
    @State private var search = ""
    @State private var tokens: [SearchToken] = []
    @State private var searching = false
    @State private var columns = InventoryRow.defaults
    @State private var compact = false
    @State private var alternate = true
    @State private var showKeys = true
    @State private var inspector = true
    @State private var showMap = true
    @State private var sampleTunnels: TunnelsController?
    @State private var scanning = false
    // WorkspaceNavigation and TablePreference share the projected width binding.
    // periphery:ignore
    @State private var sidebarWidth: Double
    @State private var inspectorWidth: Double
    @State private var revision = 0

    init(account: String, store: ResourceStore, section: Binding<Workspace> = .constant(.resources),
         frozen: Bool = false, remember: Bool = false,
         access: CloudflareAuthManager? = nil, demo: DemoEnvironment? = nil,
         initialSearch: String = "", initialSelection: Set<Resource.ID> = [],
         onDemoChange: ((String, Set<Resource.ID>) -> Void)? = nil,
         load: @escaping @MainActor (String) async throws -> InventorySnapshot) {
        self.account = account
        self.store = store
        _section = section
        self.frozen = frozen
        self.demo = demo
        self.onDemoChange = demo == nil ? nil : onDemoChange
        self.access = demo == nil ? access : nil
        var browser = TunnelBrowserState()
        #if DEBUG
        if let seed = demo?.replaySeed { browser = seed.tunnels }
        #endif
        _sampleTunnels = State(initialValue: self.access == nil ? TunnelFixture.controller(browser: browser) : nil)
        let persist = remember && demo == nil
        self.remember = persist
        _sidebarWidth = State(initialValue: persist ? WorkspacePanel.sidebar.preferredWidth() : WorkspacePanel.sidebar.initial)
        _inspectorWidth = State(initialValue: persist ? WorkspacePanel.inspector.preferredWidth() : WorkspacePanel.inspector.initial)
        if let demo {
            self.load = { try await demo.load($0) }
            _search = State(initialValue: initialSearch)
            #if DEBUG
            if let seed = demo.replaySeed {
                _proposals = State(initialValue: seed.proposals)
                _saveNotice = State(initialValue: seed.notice)
                _filter = State(initialValue: seed.filter)
                _tokens = State(initialValue: seed.tokens)
                _inspector = State(initialValue: seed.inspector)
                _showMap = State(initialValue: seed.showMap)
            }
            #endif
            var initial = SavedRows()
            initial.select(Set(initialSelection.map { ResourceSelection(id: $0, section: .all) }), account: account)
            _saved = State(initialValue: initial)
        } else {
            self.load = load
        }
    }

    #if DEBUG
    private var replayState: DemoEnvironment.WorkspaceState? {
        guard demo?.onReplayChange != nil else { return nil }
        return .init(proposals: proposals, notice: saveNotice, filter: filter, tokens: tokens, inspector: inspector,
                     section: section, showMap: showMap, tunnels: sampleTunnels?.browser ?? .init())
    }
    #endif

    private var changesURL: URL {
        URL.applicationSupportDirectory.appending(path: "LocalChanges")
            .appendingPathComponent(SavedRows.key(account).replacingOccurrences(of: "/", with: "_") + ".json")
    }

    private func commitPreview(_ pending: [ResourcePreview]) {
        guard !pending.isEmpty, tagSave == nil else { return }
        if let demo {
            do {
                try demo.commit(pending)
                for change in pending { proposals[change.original.id] = nil }
                invalidated = false
                revision += 1
            } catch DemoEnvironment.EditError.readOnly {
                saveNotice = "This sample account has read-only access."
            } catch {
                saveNotice = "Couldn’t apply demo changes. Check the scenario and try again."
            }
            return
        }
        let tags = pending.compactMap(\.tagChange)
        if !tags.isEmpty {
            guard access != nil, tags.count == pending.count else { return }
            tagSave = TagSaveRequest(changes: tags)
            return
        }
        guard remember else { return }
        do {
            try local.save(pending, source: store.resources(for: account), to: changesURL)
            for change in pending { proposals.removeValue(forKey: change.original.id) }
            if filter.scope != .all, pending.contains(where: { change in
                guard let updated = change.updated else { return false }
                return filter.matches(change.original) && !filter.matches(updated)
            }) {
                filter.scope = .all
            }
            invalidated = false
        } catch {
            storageError = true
        }
    }

    private func preview(_ changes: [ResourcePreview], original: [Resource], save: Bool) {
        guard tagSave == nil else { return }
        if let first = proposals.values.first, let next = changes.first,
           (first.tagChange != nil) != (next.tagChange != nil) {
            saveNotice = "Save or discard the existing preview before switching between tag and local edits."
            return
        }
        let source = Dictionary(uniqueKeysWithValues: original.map { ($0.id, $0) })
        for change in changes {
            guard let row = source[change.original.id] else { continue }
            proposals[row.id] = row == change.updated ? nil : ResourcePreview(original: row, updated: change.updated)
        }
        if save { commitPreview(changes.compactMap { proposals[$0.original.id] }) }
    }

    private func submitTags(_ request: TagSaveRequest) async {
        guard let access else { return }
        defer { tagSave = nil }
        guard !Task.isCancelled else { return }
        guard access.canWriteTags, access.accounts.contains(where: { $0.id == account }) else {
            needsTagAccess = !access.canWriteTags
            saveNotice = "Tag Write access is required. Your changes are still in preview."
            return
        }
        let result = await request.submit(using: access.makeAPIClient(), account: account)
        guard !Task.isCancelled else { return }
        for id in result.confirmed.keys { proposals[id] = nil }
        if request.changes.contains(where: { change in
            guard let tags = result.confirmed[change.id] else { return false }
            var after = change.original
            after.tags = tags
            return filter.matches(change.original) && !filter.matches(after)
        }) { filter.scope = .all }
        store.applyConfirmedTags(result.confirmed, account: account)
        saveNotice = result.notice
    }

    private func clearSearch() {
        search = ""
        tokens = []
    }

    private func resetLayout() {
        columns = InventoryRow.defaults
        compact = false
        alternate = true
        saved.setGrouping(.none, account: account)
    }

    private func suggestions(types: [String], keys: [String]) -> [SearchToken] {
        func matches(_ token: SearchToken) -> Bool {
            !tokens.contains(token) && (search.isEmpty || token.title.localizedCaseInsensitiveContains(search))
        }
        let suggestedTypes = types.map(SearchToken.type).filter(matches)
        let suggestedKeys = keys.map(SearchToken.tag).filter(matches)
        let typeCount = max(4, 8 - suggestedKeys.count)
        let keyCount = max(4, 8 - suggestedTypes.count)
        return Array(suggestedTypes.prefix(typeCount)) + suggestedKeys.prefix(keyCount)
    }

    private func restoreSelection(from preferences: SavedRows, rows: [Resource], grouping: ResourceGrouping) {
        let restored = preferences.restore(rows, by: grouping, account: account)
        if selection != restored { selection = restored }
    }

    private func inventory(rows: [Resource], visible: [Resource], selected: [Resource], names: [String: String],
                           grouping: ResourceGrouping, selection selectedRows: Binding<Set<ResourceSelection>>) -> some View {
        let focus = selected.first ?? visible.first { $0.id.type == "worker" }
            ?? visible.first { $0.id.type == "cloudflared_tunnel" } ?? visible.first
        return MapTable(showingMap: showMap && focus != nil) { header in
            if let focus {
                ResourceMapView(account: account, access: access, simulated: demo != nil,
                                items: store.resources(for: account), focus: focus.id, headerHeight: header,
                                scanning: $scanning) { destination in
                    guard let row = rows.first(where: { $0.id == destination }),
                          let group = ResourceGroup.sections([row], by: grouping).first else { return }
                    if !visible.contains(where: { $0.id == destination }) {
                        clearSearch()
                        filter = ResourceFilter()
                    }
                    selectedRows.wrappedValue = [ResourceSelection(id: destination, section: group.id)]
                }
                .id(store.snapshot?.updated)
            }
        } table: {
            ResourceList(rows: visible, domains: names, grouping: grouping, selection: selectedRows, columns: $columns,
                         proposed: Set(proposals.keys), showInspector: { inspector = true },
                         editTags: { row, key in editing = TagEditRequest(rows: [row], key: key) },
                         review: { batch = $0 }, manageTags: { editing = TagEditRequest(rows: $0) }, compact: compact, alternate: alternate)
                .overlay {
                    if visible.isEmpty {
                        if store.refreshing && store.snapshot == nil {
                            ProgressView("Loading resources")
                        } else if rows.isEmpty, !proposals.isEmpty || !local.entries.isEmpty {
                            ContentUnavailableView("No Resources to Show", systemImage: "tray")
                        } else if rows.isEmpty,
                                  store.snapshot?.issues.contains(where: { $0.hasSuffix("access denied") }) == true {
                            ContentUnavailableView {
                                Label("Resource Access Required", systemImage: "lock.icloud")
                            } description: {
                                Text("Check your registered read permissions and sign in again.")
                            }
                        } else if store.refreshing {
                            ProgressView("Checking more resource types")
                        } else if !search.isEmpty || !tokens.isEmpty || filter != ResourceFilter() {
                            ContentUnavailableView {
                                Label("No Matches", systemImage: "magnifyingglass")
                            } actions: {
                                if !search.isEmpty || !tokens.isEmpty {
                                    Button("Clear Search", action: clearSearch)
                                } else {
                                    Button("Show All Resources") { filter = ResourceFilter() }
                                }
                            }
                        } else if store.failure != nil || store.snapshot?.issues.isEmpty == false {
                            ContentUnavailableView("Resources Unavailable", systemImage: "exclamationmark.cloud",
                                                   description: Text("Check coverage and the OAuth client’s read permissions."))
                        } else {
                            ContentUnavailableView {
                                Label("No Resources Found", systemImage: "tray")
                            } actions: {
                                if !frozen { Button("Refresh Resources") { revision += 1 } }
                            }
                        }
                    }
                }
        }
    }

    private func refreshResources() async {
        guard section == .resources, tagSave == nil, !Task.isCancelled else { return }
        store.select(account)
        while !Task.isCancelled {
            await store.refresh(load)
            guard demo == nil, !frozen, !Task.isCancelled else { return }
            if let snapshot = store.snapshot, snapshot.issues.isEmpty, store.failure == nil,
               let domain = filter.domain, !snapshot.resources.contains(where: { $0.id.type == "zone" && $0.id.raw == domain }) {
                filter.domain = nil
            }
            do { try await Task.sleep(for: .seconds(store.retrySeconds)) }
            catch { return }
        }
    }

    var body: some View {
        let original = local.applying(to: store.resources(for: account))
        let earlierTags = local.earlierTags(in: original)
        let editingTags = proposals.values.first?.tagChange != nil
        let rows = proposals.isEmpty ? original : original.compactMap { item -> Resource? in
            guard let proposed = proposals[item.id], proposed.original == item else { return item }
            return proposed.updated
        }
        let domains = rows.filter { $0.id.type == "zone" }
        let names = Dictionary(domains.map { ($0.id.raw, $0.name) }, uniquingKeysWith: { first, _ in first })
        let query = ResourceQuery(search, tokens: tokens)
        let visible = rows.filter { row in
            @MainActor func matches(_ candidate: Resource) -> Bool {
                filter.matches(candidate) && query.matches(candidate, domain: names[candidate.zone ?? ""] ?? "")
            }
            return matches(row) || proposals[row.id].map { matches($0.original) } == true
        }
        let types = Set(rows.map(\.id.type)).sorted()
        let keys = Set(rows.flatMap(\.keys)).sorted()
        let grouping = saved.resolvedGrouping(keys: keys, account: account)
        let groupChoice = Binding(get: { grouping }, set: { saved.setGrouping($0, account: account) })
        let selectedRows = Binding(get: { selection }, set: { newValue in
            guard newValue != selection else { return }
            if !newValue.isEmpty, !inspector { inspector = true }
            selection = newValue
            saved.select(newValue, account: account)
        })
        // Restore only incoming preferences. A local selection already belongs to the table.
        let preferences = Binding(get: { saved }, set: { incoming in
            saved = incoming
            restoreSelection(from: incoming, rows: visible, grouping: incoming.resolvedGrouping(keys: keys, account: account))
        })
        let ids = Set(selection.map(\.id))
        let selected = visible.filter { ids.contains($0.id) }
        let tunnelAccount = access?.accounts.first { $0.id == account }
        WorkspaceNavigation(section: $section, account: tunnelAccount, sampleTunnels: sampleTunnels,
                            sidebarWidth: $sidebarWidth, showKeys: showKeys, rows: rows, tokens: $tokens) {
            VStack(spacing: 0) {
                if !proposals.isEmpty || invalidated {
                    HStack {
                        if tagSave != nil {
                            ProgressView("Saving Tags to Cloudflare").controlSize(.small)
                        } else {
                            Label("Preview · \(proposals.count)", systemImage: "pencil.circle")
                        }
                        if invalidated { Text("Source changed. Conflicting edits were discarded.").font(.caption) }
                        Spacer()
                        Button("Discard Changes") { proposals.removeAll(); invalidated = false }
                        Button(editingTags || demo != nil ? "Save" : "Save on This Mac") { commitPreview(Array(proposals.values)) }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut("s")
                            .help(demo != nil ? "Apply demo changes" : editingTags ? "Save tags to Cloudflare" : "Save changes on this Mac only")
                            .disabled(proposals.isEmpty || (demo == nil && (editingTags ? access == nil : !remember)))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8).background(.tint.opacity(0.12))
                } else if !earlierTags.isEmpty, access != nil {
                    HStack {
                        Text("Earlier tag changes were saved only on this Mac.")
                        Spacer()
                        Button("Preview Earlier Tags") { preview(earlierTags, original: original, save: false) }
                        Button("Remove Local Changes") { restoring = true }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                } else if local.entries.values.contains(where: { $0.updated?.name != $0.original.name }) {
                    HStack {
                        Label("Saved on This Mac", systemImage: "internaldrive")
                        Spacer()
                        Button("Restore Cloudflare Data") { restoring = true }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                }
                inventory(rows: rows, visible: visible, selected: selected, names: names, grouping: grouping, selection: selectedRows)
                Divider()
                ResourceStatus(store: store, count: visible.count, frozen: frozen, selectionCount: selected.count,
                               account: account, access: access, simulated: demo != nil) { type in
                    filter.scope = .all
                    search = ""
                    tokens = [.type(type)]
                }
            }
            .inspector(isPresented: $inspector) {
                ResourceInspector(rows: selected, domains: names, simulated: demo != nil, edit: { editing = TagEditRequest(rows: selected) })
                    .inspectorColumnWidth(min: 230, ideal: inspectorWidth, max: 440)
                    .background { WorkspacePanel.inspector.trackWidth($inspectorWidth) }
            }
            .searchable(text: $search, tokens: $tokens, isPresented: $searching, placement: .toolbar,
                        prompt: "Search Resources") { Text($0.title) }
            .searchSuggestions {
                ForEach(suggestions(types: types, keys: keys)) { suggestion in
                    Text(suggestion.title).searchCompletion(suggestion)
                }
            }
            .focusedSceneValue(\.findResource, { searching = true })
            .focusedSceneValue(\.resourceActions, ResourceActions(
                copy: selected.isEmpty ? nil : { ResourceClipboard.copyRows(selected) },
                grouping: groupChoice, keys: keys, inspector: $inspector, reset: resetLayout
            ))
            // The window owns the toolbar identity across sign-in. Changing it
            // while AppKit assembles navigation items can invalidate minSize.
            .toolbar {
                ResourceFiltersToolbar(domains: domains, names: names, types: types, keys: keys,
                                       filter: $filter, tokens: $tokens, search: $search,
                                       showMap: $showMap, scanning: $scanning,
                                       canScan: !frozen && (demo != nil || access != nil) && !visible.isEmpty && !store.refreshing
                                           && (types.contains("worker") || types.contains("pages_project")))
                ResourceLayoutToolbar(groupChoice: groupChoice, keys: keys, compact: $compact,
                                      alternate: $alternate, showKeys: $showKeys, showMap: $showMap, columns: $columns,
                                      resetLayout: resetLayout)
                ResourceActionsToolbar(selected: selected, frozen: frozen, refreshing: store.refreshing || scanning,
                                       batch: $batch, editing: $editing, inspector: $inspector,
                                       refresh: { revision += 1 })
            }
        }
        .disabled(tagSave != nil)
        .task(id: tagSave?.id) {
            if let tagSave { await submitTags(tagSave) }
        }
        .alert(demo == nil ? "Tag Changes" : "Demo Changes", isPresented: Binding(get: { saveNotice != nil }, set: { if !$0 { saveNotice = nil } })) {
            if needsTagAccess, let access {
                Button("Update Access") {
                    needsTagAccess = false
                    Task { await access.updateAccess(account: account, request: .tags) }
                }
            }
            Button("OK", role: .cancel) { saveNotice = nil; needsTagAccess = false }
        } message: {
            Text(saveNotice ?? "")
        }
        .sheet(item: $editing) { request in
            TagEditor(rows: rows.filter { request.targets.contains($0.id) }, operation: request.operation, live: access != nil, simulated: demo != nil) { changes, save in
                preview(changes.map { change in
                    var updated = change.original
                    updated.tags = change.tags
                    return ResourcePreview(original: change.original, updated: updated)
                }, original: original, save: save)
            }
        }
        .sheet(item: $batch) { request in
            ResourceBatchSheet(batch: request, resources: rows, simulated: demo != nil, canSave: demo != nil || remember) { changes, save in
                preview(changes, original: original, save: save)
            }
        }
        .alert("Couldn’t Update Local Changes", isPresented: $storageError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check the current resources and try again. Cloudflare is unchanged.")
        }
        .confirmationDialog("Remove saved changes for this account from this Mac?", isPresented: $restoring, titleVisibility: .visible) {
            Button("Remove Local Changes", role: .destructive) {
                guard remember else { return }
                do { try local.clear(at: changesURL) }
                catch { storageError = true }
            }
        }
        .onChange(of: original) { _, current in
            guard !proposals.isEmpty else { return }
            let source = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
            let previous = proposals.count
            proposals = proposals.filter { id, proposal in
                source[id] == proposal.original
            }
            if proposals.count < previous { invalidated = true }
        }
        .modifier(TablePreference(key: "table.columns", value: $columns, enabled: remember))
        .modifier(TablePreference(key: "table.compact", value: $compact, enabled: remember))
        .modifier(TablePreference(key: "table.alternate", value: $alternate, enabled: remember))
        .modifier(TablePreference(key: "table.inspector", value: $inspector, enabled: remember))
        .modifier(TablePreference(key: WorkspacePanel.sidebar.key, value: $sidebarWidth, enabled: remember))
        .modifier(TablePreference(key: WorkspacePanel.inspector.key, value: $inspectorWidth, enabled: remember))
        .modifier(TablePreference(key: SavedRows.key(account), value: preferences, enabled: remember))
        .background {
            if remember { LiveWorkspacePreferences(showKeys: $showKeys, showMap: $showMap) }
        }
        #if DEBUG
        .onChange(of: replayState) { _, state in
            if let state { demo?.onReplayChange?(state) }
        }
        #endif
        .onChange(of: search) { onDemoChange?(search, Set(selection.map(\.id))) }
        .onChange(of: selection) { onDemoChange?(search, Set(selection.map(\.id))) }
        .onChange(of: filter.domain) {
            guard remember, !frozen else { return }
            UserDefaults.standard.set(filter.domain, forKey: "resourceDomain." + account)
        }
        .onChange(of: visible) {
            restoreSelection(from: saved, rows: visible, grouping: grouping)
        }
        .onChange(of: grouping) {
            restoreSelection(from: saved, rows: visible, grouping: grouping)
        }
        .onAppear {
            store.select(account)
            guard remember else { return }
            do { try local.reload(from: changesURL) }
            catch { storageError = true }
            guard !frozen else { return }
            filter.domain = UserDefaults.standard.string(forKey: "resourceDomain." + account)
        }
        .onChange(of: phase) { _, newPhase in
            if section == .resources && demo == nil && !frozen && newPhase == .active && !store.refreshing,
               store.snapshot.map({ Date().timeIntervalSince($0.updated) >= 60 }) ?? true { revision += 1 }
        }
        .task(id: [revision, access?.accessRevision ?? 0, tagSave == nil ? 0 : 1, section == .resources ? 1 : 0]) {
            await refreshResources()
        }
    }
}

/// Only the live workspace reads or writes these local preferences.
private struct LiveWorkspacePreferences: View {
    @Binding var showKeys: Bool
    @Binding var showMap: Bool
    @AppStorage("showResourceMap") private var storedMap = true
    @AppStorage("debug.showTagKeys") private var stored = true

    var body: some View {
        Color.clear
            .onChange(of: storedMap, initial: true) { showMap = storedMap }
            .onChange(of: showMap) { storedMap = showMap }
            .onChange(of: stored, initial: true) { showKeys = stored }
            .onChange(of: showKeys) { stored = showKeys }
            .allowsHitTesting(false)
    }
}
