//
//  ResourceToolbar.swift
//  macflare
//
//  Created by Peter C. Allport on 12/15/26.
//

import SwiftUI

struct ResourceFiltersToolbar: ToolbarContent {
    let domains: [Resource]
    let names: [String: String]
    let types: [String]
    let keys: [String]
    @Binding var filter: ResourceFilter
    @Binding var tokens: [SearchToken]
    @Binding var search: String
    @Binding var showMap: Bool
    @Binding var scanning: Bool
    let canScan: Bool

    private func tokenToggle(_ token: SearchToken, label: String) -> some View {
        Toggle(label, isOn: Binding(get: { tokens.contains(token) }, set: { enabled in
            tokens.removeAll { $0 == token }
            if enabled { tokens.append(token) }
        }))
    }

    private func domainLabel(_ names: [String: String]) -> Text {
        guard let id = filter.domain else { return Text("All Domains") }
        guard let name = names[id] else { return Text("Saved Domain") }
        return Text(name)
    }

    var body: some ToolbarContent {
        ToolbarItem(id: "domain", placement: .navigation) {
            ToolbarSelectionMenu(title: domainLabel(names)) {
                Picker("Domains", selection: $filter.domain) {
                    Text("All Domains").tag(String?.none)
                    if let domain = filter.domain, !domains.contains(where: { $0.id.raw == domain }) {
                        Text("Saved Domain").tag(Optional(domain))
                    }
                    ForEach(domains) { domain in
                        Text(domain.name).tag(Optional(domain.id.raw))
                    }
                }
                .pickerStyle(.inline)
            }
            .frame(maxWidth: 190)
            .help("Limit results to a zone and its resources")
            .disabled(domains.isEmpty && filter.domain == nil)
        }
        .toolbarControlMargins()
        ToolbarItem(id: "filters") {
            Menu("Filters", systemImage: tokens.isEmpty && filter.scope == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                Picker("Tag Status", selection: $filter.scope) {
                    Text("All").tag(ResourceScope.all)
                    Text("Tagged").tag(ResourceScope.tagged)
                    Text("Untagged").tag(ResourceScope.untagged)
                    Text("Tags Unknown").tag(ResourceScope.unknown)
                    Text("Not Taggable").tag(ResourceScope.unsupported)
                }
                .pickerStyle(.menu)
                Menu("Resource Type") {
                    ForEach(types, id: \.self) { type in
                        tokenToggle(.type(type), label: Resource.title(type))
                    }
                }
                Menu("Tag Key") {
                    ForEach(keys, id: \.self) { key in tokenToggle(.tag(key), label: key) }
                }
                Button("Clear Filters") { search = ""; tokens = []; filter.scope = .all }
                    .disabled(tokens.isEmpty && search.isEmpty && filter.scope == .all)
                if canScan || scanning {
                    Divider()
                    Button(scanning ? "Stop Finding Connections" : "Find Connections") {
                        showMap = true
                        scanning.toggle()
                    }
                }
            }.help("Filter Resources and Find Connections")
        }
    }
}

struct ResourceLayoutToolbar: ToolbarContent {
    @Binding var groupChoice: ResourceGrouping
    let keys: [String]
    @Binding var compact: Bool
    @Binding var alternate: Bool
    @Binding var showKeys: Bool
    @Binding var showMap: Bool
    @Binding var columns: TableColumnCustomization<InventoryRow>
    let resetLayout: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(id: "view") {
            Menu("View Options", systemImage: "slider.horizontal.3") {
                ResourceGroupingPicker(grouping: $groupChoice, keys: keys)
                Toggle(isOn: $showMap) { Text("Show Resource Map", bundle: .module) }
                Toggle("Compact Rows", isOn: $compact)
                Toggle("Alternating Rows", isOn: $alternate)
                Menu("Columns") {
                    ForEach(["Type", "Domain", "Tags", "Resource ID", "Tag Count", "Tag Support"], id: \.self) { key in
                        Toggle(key, isOn: Binding(get: { columns[visibility: key] != .hidden },
                                                  set: { columns[visibility: key] = $0 ? .visible : .hidden }))
                    }
                }
                Menu("Sidebar") {
                    Toggle("Tags", isOn: $showKeys)
                }
                Button("Reset Table Layout", action: resetLayout)
            }.help("View Options")
        }
    }
}

struct ResourceActionsToolbar: ToolbarContent {
    let selected: [Resource]
    let frozen: Bool
    let refreshing: Bool
    @Binding var batch: ResourceBatch?
    @Binding var editing: TagEditRequest?
    @Binding var inspector: Bool
    let refresh: () -> Void

    var body: some ToolbarContent {
        if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
        ToolbarItem(id: "resource-actions") {
            Menu("Actions", systemImage: "ellipsis.circle") {
                ResourceActionButtons(rows: selected, review: { batch = $0 },
                                      tag: { editing = TagEditRequest(rows: selected) })
            }
            .disabled(selected.isEmpty)
            .help("Actions for Selected Resources")
        }
        ToolbarItem(id: "tags") {
            Button("Manage Tags", systemImage: "tag") { editing = TagEditRequest(rows: selected) }
                .help("Manage Tags")
                .disabled(!selected.contains(where: \.canPreviewTags))
                .keyboardShortcut("t", modifiers: [.command, .shift])
        }
        if !frozen {
            ToolbarItem(id: "refresh") {
                Button("Refresh Resources", systemImage: "arrow.clockwise") { refresh() }
                    .keyboardShortcut("r").help("Refresh Resources")
                    .disabled(refreshing)
            }
        }
        if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
        ToolbarItem(id: "inspector") {
            Button("Inspector", systemImage: "sidebar.right") { inspector.toggle() }
                .help("Show or Hide Inspector")
        }
    }
}

struct ResourceGroupingPicker: View {
    @Binding var grouping: ResourceGrouping
    let keys: [String]

    private var choices: [String] {
        var result = Set(keys)
        result.insert("environment")
        if case .values(let selected) = grouping { result.insert(selected) }
        return result.sorted()
    }

    var body: some View {
        Picker("Group By", selection: $grouping) {
            Text("No Grouping").tag(ResourceGrouping.none)
            Text("Group by Tag Key").tag(ResourceGrouping.tagKey)
            ForEach(choices, id: \.self) { key in
                let title = key == "environment" ? "Environment" : key == "project" ? "Project" : key
                Text("Group by \(title)").tag(ResourceGrouping.values(key))
            }
        }
        .pickerStyle(.inline)
    }
}
