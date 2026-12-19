//
//  DiagnosticsCatalog.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

#if DEBUG
import SwiftUI

struct DiagnosticsCatalog: View {
    enum Entry: String, CaseIterable, Identifiable {
        case sidebarTags = "Sidebar Tags"
        case inspector = "Resource Inspector"
        case tags = "Tag Editor"
        case editNames = "Edit Names"
        case delete = "Delete Records"
        case welcome = "Welcome"
        case workspace = "Resource Workspace"
        case resourceMap = "Resource Map"
        case tunnels = "Tunnels"
        case tunnelMap = "Tunnel Map"
        case replay = "Replay Scenarios"

        var id: Self { self }
    }

    @State private var entry: Entry
    @State private var reset = UUID()
    @State private var appearance: ColorScheme?
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.dismiss) private var dismiss

    init(startReplay: Bool = false) {
        _entry = State(initialValue: startReplay ? .replay : .inspector)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("UI Catalog").font(.headline)
                Picker("Example", selection: $entry) {
                    Section("Components") {
                        Text(Entry.sidebarTags.rawValue).tag(Entry.sidebarTags)
                        Text(Entry.inspector.rawValue).tag(Entry.inspector)
                        Text(Entry.tags.rawValue).tag(Entry.tags)
                        Text(Entry.editNames.rawValue).tag(Entry.editNames)
                        Text(Entry.delete.rawValue).tag(Entry.delete)
                    }
                    Section("Screens") {
                        Text(Entry.welcome.rawValue).tag(Entry.welcome)
                        Text(Entry.workspace.rawValue).tag(Entry.workspace)
                        Text("Resource Map", bundle: .module).tag(Entry.resourceMap)
                        Text("Tunnels", bundle: .module).tag(Entry.tunnels)
                        Text("Tunnel Map", bundle: .module).tag(Entry.tunnelMap)
                    }
                    Section("Scenarios") {
                        Text(Entry.replay.rawValue).tag(Entry.replay)
                    }
                }
                .labelsHidden()
                .frame(width: 200)
                Spacer()
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag(ColorScheme?.none)
                    Text("Light").tag(Optional(ColorScheme.light))
                    Text("Dark").tag(Optional(ColorScheme.dark))
                }
                .labelsHidden()
                .fixedSize()
                Button("Reset", systemImage: "arrow.counterclockwise") { reset = UUID() }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            example
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
                .environment(\.colorScheme, appearance ?? systemScheme)
                .id(reset)
        }
        .frame(minWidth: 800, idealWidth: 1020, minHeight: 510, idealHeight: 660)
        .accessibilityIdentifier("uiCatalog")
    }

    @ViewBuilder private var example: some View {
        switch entry {
        case .sidebarTags:
            SidebarTagsScenario()
        case .inspector, .tags:
            InspectorScenario(editor: entry == .tags).id(entry)
        case .editNames, .delete:
            BatchScenario(action: entry == .editNames ? .edit : .delete).id(entry)
        case .welcome:
            WelcomeScenario()
        case .workspace:
            WorkspaceScenario { entry = .welcome }
        case .resourceMap:
            ResourceMapScenario()
        case .tunnels, .tunnelMap:
            TunnelDemoView(showingMap: entry == .tunnelMap).id(entry)
        case .replay:
            ReplayWorkspace(start: .inspect)
        }
    }
}

private struct WorkspaceScenario: View {
    @State private var section = Workspace.resources
    let exit: () -> Void

    var body: some View {
        DemoWorkspace(section: $section, exit: exit)
            .modifier(ResourceHeader(section: section))
    }
}

enum ResourceMapExample {
    case connected, long, partial, empty

    @MainActor var map: ResourceMap {
        var map = ResourceMap.sample
        switch self {
        case .connected: break
        case .long:
            map.inputs = [MapEndpoint(String(repeating: "long-domain-", count: 5) + "example.test", "Worker Domain", "globe")]
        case .partial:
            map.outputs.removeAll()
            map.unavailable = ["Worker Bindings"]
        case .empty:
            map.inputs.removeAll()
            map.outputs.removeAll()
        }
        return map
    }
}

private struct ResourceMapScenario: View {
    @State private var example = ResourceMapExample.connected

    var body: some View {
        VStack(spacing: 0) {
            Picker("Connections", selection: $example) {
                Text("Connected", bundle: .module).tag(ResourceMapExample.connected)
                Text("Long Name", bundle: .module).tag(ResourceMapExample.long)
                Text("Partial Coverage", bundle: .module).tag(ResourceMapExample.partial)
                Text("No Connections", bundle: .module).tag(ResourceMapExample.empty)
            }
            .fixedSize()
            .padding(8)
            ConnectionDiagram(map: example.map).id(example)
        }
    }
}

private struct SidebarTagsScenario: View {
    @Environment(\.colorScheme) private var scheme
    @State private var width = 194
    @State private var tokens = [SearchToken]()
    private let rows = DemoEnvironment.sample().resources

    var body: some View {
        VStack {
            Spacer()
            SidebarTags(rows: rows, tokens: $tokens)
                .padding(8)
                .frame(width: CGFloat(width), alignment: .topLeading)
                .background(scheme == .light ? Color.white : Color.black)
            Spacer()
            HStack {
                Picker("Sidebar Width", selection: $width) {
                    ForEach([155, 194, 360], id: \.self) { Text("\($0) pt").tag($0) }
                }
                .fixedSize()
                Button("Select Staging") { tokens = [.value("staging")] }
            }
            .padding()
        }
    }
}

private struct WelcomeScenario: View {
    // No restore task, login registration, account credentials, or live dependencies from the parent window.
    @State private var auth = CloudflareAuthManager(configuration: .init(clientID: ""))
    @State private var browsing = false

    var body: some View {
        if browsing {
            WorkspaceScenario { browsing = false }
        } else {
            WelcomeView(exploreDemo: { browsing = true })
                .environment(auth)
        }
    }
}

private struct BatchScenario: View {
    let action: ResourceBatch.Action
    @State private var rows = DemoEnvironment.sample(count: 5).resources
    @State private var request: ResourceBatch?
    @State private var stale = false
    @State private var result = ""

    var body: some View {
        VStack(spacing: 16) {
            Toggle("Simulate Stale Selection", isOn: $stale)
            Button(action == .edit ? "Edit Names" : "Delete Records") {
                request = ResourceBatch(action, rows: rows)
            }
            .disabled(rows.isEmpty)
            if !result.isEmpty { Text(result).foregroundStyle(.secondary) }
        }
        .onAppear { request = ResourceBatch(action, rows: rows) }
        .sheet(item: $request) { batch in
            ResourceBatchSheet(batch: batch, resources: stale ? [] : rows, simulated: true) { edits, save in
                if save {
                    let changes = Dictionary(uniqueKeysWithValues: edits.map { ($0.original.id, $0) })
                    rows = rows.compactMap { row in
                        guard let edit = changes[row.id] else { return row }
                        return edit.updated
                    }
                }
                result = save ? "Applied \(edits.count) sample changes." : "Previewed \(edits.count) changes."
            }
        }
    }
}

private struct InspectorScenario: View {
    enum Example: String, CaseIterable {
        case one = "One Resource"
        case several = "Multiple Resources"
        case empty = "No Selection"
        case long = "Long Name"
        case unknown = "Tags Unknown"
    }

    let editor: Bool
    @State private var example = Example.one
    @State private var editing = false
    @State private var result = ""
    @State private var resources = DemoEnvironment.sample(count: 5).resources

    private var selection: [Resource] {
        let rows = resources.filter(\.canPreviewTags)
        guard var first = rows.first else { return [] }
        switch example {
        case .empty: return []
        case .one: break
        case .several: return rows
        case .long: first.name = String(repeating: "very-long-worker-name-", count: 4) + "example"
        case .unknown: first.tags = nil
        }
        return [first]
    }

    var body: some View {
        VStack {
            Picker("Selection", selection: $example) {
                ForEach(Example.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .fixedSize()
            .onChange(of: example) { result = "" }
            if editor {
                Spacer()
                Button("Manage Tags", systemImage: "tag") { editing = true }
                    .disabled(!selection.contains(where: \.canPreviewTags))
                Spacer()
            } else {
                ResourceInspector(rows: selection, domains: [:], simulated: true) { editing = true }
                    .frame(maxWidth: 380)
            }
            if !result.isEmpty { Text(result).foregroundStyle(.secondary) }
        }
        .padding()
        .onAppear { editing = editor }
        .sheet(isPresented: $editing) {
            TagEditor(rows: selection, operation: TagOperation(), live: false, simulated: true) { changes, save in
                if save {
                    for change in changes {
                        if let index = resources.firstIndex(where: { $0.id == change.id }) {
                            resources[index].tags = change.tags
                        }
                    }
                }
                result = save ? "Applied \(changes.count) sample changes." : "Previewed \(changes.count) changes."
            }
        }
    }
}

#Preview("Sidebar Tags") {
    SidebarTagsScenario()
}

#Preview("Resource Inspector") {
    InspectorScenario(editor: false)
}

#Preview("Replay Scenarios") {
    DiagnosticsCatalog(startReplay: true)
}
#endif
