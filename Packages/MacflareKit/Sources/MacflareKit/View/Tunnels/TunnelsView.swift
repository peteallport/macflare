//
//  TunnelsView.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

struct TunnelsView: View {
    let account: CloudflareAccount?
    @Environment(CloudflareAuthManager.self) private var auth

    var body: some View {
        TunnelsWorkspace(controller: TunnelsController(account: account, auth: auth))
    }
}

struct TunnelsWorkspace: View {
    @State private var controller: TunnelsController
    @State private var action: TunnelAction?
    @State private var portEntry = ""
    @State private var editingPort = false

    init(controller: TunnelsController) {
        _controller = State(initialValue: controller)
    }

    private var rows: [TunnelRow] { controller.rows(filter: controller.browser.filter, search: controller.browser.search) }

    private var filterTitle: String {
        switch controller.browser.filter {
        case .all: String(localized: "All Tunnels", bundle: .module)
        case .account: String(localized: "Selected Account", bundle: .module)
        case .mac: String(localized: "This Mac", bundle: .module)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !controller.isDemo && !controller.available {
                Text("This build omits cloudflared. Use the packaged build to run connectors.")
                    .foregroundStyle(.secondary).padding(.bottom, 8)
            }
            if let message = controller.message {
                HStack {
                    Text(message).foregroundStyle(.secondary).textSelection(.enabled)
                    Spacer()
                    Button("Dismiss") { controller.message = nil }
                }.padding(.horizontal).padding(.bottom, 8)
            }
            let row = rows.first { $0.id == controller.browser.selected }
            HSplitView {
                MapTable(showingMap: controller.browser.showingMap && !rows.isEmpty) { header in
                    if let row {
                        if controller.isDemo {
                            ConnectionDiagram(map: TunnelFixture.map(for: row), headerHeight: header)
                                .id(row.id)
                        } else {
                            TunnelConnections(row: row, api: controller.api, revision: controller.revision, headerHeight: header)
                                .id(row.id)
                        }
                    } else {
                        ContentUnavailableView("Select a Tunnel", systemImage: "network")
                    }
                } table: {
                    table
                }
                .frame(minWidth: 310)
                if let row {
                    inspector(row).frame(minWidth: 245, idealWidth: 290, maxWidth: 400)
                }
            }
        }
        .searchable(text: $controller.browser.search, placement: .toolbar, prompt: Text("Find Tunnels", bundle: .module))
        .toolbar { controls }
        .sheet(item: $action, onDismiss: controller.refresh) { action in
            if let auth = controller.auth {
                TunnelSheet(form: TunnelSheetController(action: action, account: controller.account, auth: auth))
            }
        }
        .task(id: controller.revision) { await controller.load() }
        .onChange(of: controller.auth?.accessRevision) { controller.refresh() }
        .alert("Local Metrics Port", isPresented: $editingPort) {
            TextField("Port", text: $portEntry)
            Button("Cancel", role: .cancel) {}
            Button("Check Port") {
                if let port = Int(portEntry) { controller.checkPort(port) }
            }
        } message: {
            Text("Check a custom cloudflared metrics port on this Mac while this view is open.")
        }
        .onChange(of: controller.browser.filter) { controller.browser.selected = nil }
    }

    @ToolbarContentBuilder private var controls: some ToolbarContent {
        ToolbarItem(id: "tunnel-filter", placement: .navigation) {
            ToolbarSelectionMenu(title: Text(filterTitle)) {
                Picker("Show", selection: $controller.browser.filter) {
                    Text("All", bundle: .module).tag(TunnelFilter.all)
                    Text("Selected Account", bundle: .module).tag(TunnelFilter.account)
                    Text("This Mac", bundle: .module).tag(TunnelFilter.mac)
                }
                .pickerStyle(.inline)
            }
            .help("Filter Tunnels")
        }
        .toolbarControlMargins()
        if controller.partialCoverage {
            ToolbarItem(id: "tunnel-access") {
                accessMenu.help("Partial Coverage · Grant Access")
            }
        }
        if let auth = controller.auth, !auth.state.isSignedIn {
            ToolbarItemGroup {
                SignInPermissions(auth: auth)
                Button("Sign In") { Task { await auth.signIn() } }
                    .disabled(!auth.hasRegistration || auth.state.isAuthenticating)
            }
        }
        ToolbarItem(id: "tunnel-map") {
            Toggle("Connection Map", systemImage: "point.3.connected.trianglepath.dotted", isOn: $controller.browser.showingMap)
                .help("Show or Hide Connection Map")
        }
        ToolbarItem(id: "tunnel-refresh") {
            Button("Refresh Tunnels", systemImage: "arrow.clockwise", action: controller.refresh)
                .keyboardShortcut("r").help("Refresh Tunnels").disabled(controller.busy)
        }
        ToolbarItem(id: "tunnel-create") { createMenu.labelStyle(.iconOnly).help("New Tunnel") }
    }

    private var accessMenu: some View {
        Menu("Partial Coverage") {
            Text("Grant Access")
            Button("Choose Configuration Folder", action: chooseFolder)
            if controller.needsTunnelAccess {
                Button("Update Cloudflare Access", action: controller.updateAccess)
            }
        }
    }

    private var createMenu: some View {
        Menu {
            Button("Quick Tunnel") { action = .quick }.disabled(!controller.available)
            Button("Named Tunnel") { action = .create }.disabled(controller.account == nil)
            Button("Connect With Token") { action = .connect }.disabled(!controller.available)
            Divider()
            Button("Choose Configuration Folder", action: chooseFolder)
            Button("Check Local Metrics Port") { editingPort = true }
        } label: {
            Label("New Tunnel", systemImage: "plus")
        }
        .menuStyle(.button).fixedSize().disabled(controller.isDemo || controller.busy)
    }

    private var table: some View {
        Table(rows, selection: $controller.browser.selected) {
            TableColumn("Tunnel") { row in
                Label(row.title, systemImage: row.quick != nil || row.id.hasPrefix("quick-") ? "bolt" : "network")
                    .lineLimit(1).help(row.title)
            }.width(min: 110, ideal: 210)
            TableColumn("Account") { row in
                Text(accountLabel(row))
            }
            TableColumn("Cloudflare") { row in
                status(row.named?.status?.capitalized ?? "—", selected: controller.browser.selected == row.id)
            }
            TableColumn("This Mac") { row in status(row.state, selected: controller.browser.selected == row.id) }
        }
        .overlay {
            if rows.isEmpty {
                if controller.busy { ProgressView() }
                else {
                    ContentUnavailableView {
                        Label("No Tunnels", systemImage: "network")
                    } description: {
                        if controller.browser.filter == .account, controller.account == nil, !controller.isDemo { Text("Sign in to browse account tunnels.") }
                    } actions: {
                        if controller.browser.filter != .account && controller.available {
                            Button("New Quick Tunnel") { action = .quick }
                        }
                    }
                }
            }
        }
    }

    private func status(_ label: String, selected: Bool) -> some View {
        let icon: (name: String, color: Color)? = switch label {
        case "Healthy", "Running": ("checkmark.circle.fill", .green)
        case "Degraded", "Down": ("exclamationmark.circle.fill", .orange)
        case "Connecting", "Starting": ("clock", .secondary)
        default: nil
        }
        return HStack(spacing: 6) {
            if let icon {
                let image = Image(systemName: icon.name).symbolRenderingMode(.monochrome).accessibilityHidden(true)
                if selected { image }
                else { image.foregroundStyle(icon.color) }
            }
            Text(label).foregroundStyle(label == "—" && !selected ? .secondary : .primary)
        }
    }

    private func accountLabel(_ row: TunnelRow) -> String {
        if row.named != nil { return controller.account?.name ?? "Sample" }
        if row.quick != nil || row.id.hasPrefix("quick-") { return "—" }
        if let owner = row.files.compactMap(\.accountID).first {
            return controller.auth?.accounts.first { $0.id == owner }?.name ?? "Other Account"
        }
        return "Unknown"
    }

    private func inspector(_ row: TunnelRow) -> some View {
        Form {
            Section {
                Text(row.title).font(.headline).textSelection(.enabled)
                if UUID(uuidString: row.id) != nil {
                    Text(row.id).font(.caption.monospaced()).textSelection(.enabled)
                }
                if let url = row.quick {
                    Text(url.absoluteString).textSelection(.enabled)
                    if !controller.isDemo {
                        HStack {
                            Button("Copy URL") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                            }
                            Link("Open", destination: url)
                        }
                    }
                }
            }
            if let tunnel = row.named {
                Section("Cloudflare") {
                    LabeledContent("Status", value: tunnel.status?.capitalized ?? "Unknown")
                    LabeledContent("Configuration", value: tunnel.remote ? "Cloudflare" : "Local")
                    if controller.isDemo {
                        ConnectorDetails(connectors: TunnelFixture.connectors(for: tunnel.id))
                    } else {
                        ConnectorSummary(id: tunnel.id, api: controller.api, revision: controller.revision)
                            .id(tunnel.id)
                    }
                    Button("Rename") { action = .rename(tunnel) }
                    if tunnel.remote { Button("Edit Configuration") { action = .config(tunnel) } }
                    Button("Private Routes") { action = .routes(tunnel) }
                    Button("Delete From Cloudflare", role: .destructive) { action = .delete(tunnel) }
                }
            }
            Section("This Mac") {
                ForEach(row.files) { file in
                    Button(file.url.lastPathComponent) { action = .file(file) }.help(file.url.path)
                }
                ForEach(row.observations) { info in
                    LabeledContent("Metrics Port", value: String(info.port))
                    if let id = info.connector { Text(id).font(.caption.monospaced()).textSelection(.enabled) }
                }
                if !row.running.isEmpty {
                    Button("Stop on This Mac") {
                        controller.stop(row)
                    }
                } else if !row.observations.isEmpty {
                    Text("Stop this connector in the app that started it.").foregroundStyle(.secondary)
                } else if row.named?.remote == true || row.savedName != nil || !row.files.isEmpty {
                    if row.files.count > 1 {
                        ForEach(row.files) { file in
                            Button("Start \(file.url.lastPathComponent)") { controller.start(row, file: file) }
                        }
                    } else if row.files.isEmpty, row.named?.remote == true, row.savedName == nil,
                              let auth = controller.auth, let account = controller.account,
                              !CloudflareWriteAccess(tunnels: true).scopes.isSubset(of: auth.effectiveScopes) {
                        Button("Update Access") {
                            Task { await auth.updateAccess(account: account.id, request: .tunnels(CloudflareWriteAccess(tunnels: true).scopes)) }
                        }
                        .disabled(auth.updatingAccess)
                    } else {
                        Button("Start on This Mac") { controller.start(row, file: row.files.first) }.disabled(!controller.available)
                    }
                }
                if row.files.count <= 1, row.savedName != nil || !row.files.isEmpty {
                    Picker("Startup", selection: Binding(get: {
                        controller.startsAtLogin(row) ? "Start at Login" : "Manual"
                    }, set: { value in
                        if value == "Start at Boot" { action = .boot(row); return }
                        controller.setLogin(row, enabled: value != "Manual")
                    })) {
                        Text("Manual").tag("Manual")
                        Text("Start at Login").tag("Start at Login")
                        Text("Start at Boot").tag("Start at Boot")
                    }
                    Button("Remove From This Mac", role: .destructive) { action = .remove(row) }
                        .disabled(!row.running.isEmpty || !row.observations.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(controller.isDemo || controller.busy)
    }

    private func chooseFolder() {
        guard !controller.isDemo else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Grant Access"
        if panel.runModal() == .OK, let url = panel.url {
            controller.grant(url)
        }
    }
}

private struct ConnectorDetails: View {
    let connectors: [TunnelConnector]

    var body: some View {
        LabeledContent("Connectors", value: connectors.count.formatted())
        ForEach(connectors) { connector in
            Text(([String(connector.id.prefix(8))] + connector.locations).joined(separator: " · "))
                .font(.caption).help(connector.id)
        }
    }
}

/// Fetch details for the selected tunnel without issuing one request per inventory row.
private struct ConnectorSummary: View {
    let id: String
    let api: TunnelAPI?
    let revision: UUID
    @State private var connectors: [TunnelConnector]?
    @State private var failed = false

    var body: some View {
        Group {
            if let connectors {
                ConnectorDetails(connectors: connectors)
            } else {
                LabeledContent("Connectors", value: failed ? "Unavailable" : "Loading…")
            }
        }
        .task(id: revision) {
            connectors = nil
            failed = false
            guard let api else { failed = true; return }
            do {
                let result = try await api.connectors(id)
                if !Task.isCancelled { connectors = result }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

private struct TunnelConnections: View {
    let row: TunnelRow
    let api: TunnelAPI?
    let revision: UUID
    let headerHeight: CGFloat
    @State private var map: ResourceMap?

    private enum Request: Equatable {
        case tunnel(revision: UUID, named: NamedTunnel?, files: [TunnelFile], quick: URL?, state: String)
    }

    var body: some View {
        Group {
            if let map { ConnectionDiagram(map: map, headerHeight: headerHeight) }
            else { ProgressView() }
        }
        .task(id: Request.tunnel(revision: revision, named: row.named, files: row.files,
                                 quick: row.quick, state: row.state)) {
            let result = await ResourceMap.tunnel(row, api: api, fixture: false)
            if !Task.isCancelled { map = result }
        }
    }
}
