//
//  TunnelsView.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

@MainActor
extension CloudflareAuthManager {
    func tunnelAPI(_ account: String, requiring scopes: Set<String>) async throws -> TunnelAPI {
        if !scopes.isSubset(of: grantedScopes ?? []) {
            await updateAccess(account: account, tunnelScopes: scopes)
        }
        guard state.isSignedIn, accounts.contains(where: { $0.id == account }),
              scopes.isSubset(of: grantedScopes ?? []) else {
            throw TunnelProblem("Access is required for this action. Your draft has been kept.")
        }
        return TunnelAPI(client: makeAPIClient(), account: account)
    }
}

enum TunnelAction: Identifiable {
    case quick, connect, create, rename(NamedTunnel), config(NamedTunnel), file(TunnelFile)
    case routes(NamedTunnel), delete(NamedTunnel), remove(TunnelRow), boot(TunnelRow)

    var id: String {
        switch self {
        case .quick: "New Quick Tunnel"
        case .connect: "Connect With Token"
        case .create: "New Named Tunnel"
        case .rename: "Rename Tunnel"
        case .config: "Cloudflare Configuration"
        case .file: "Local Configuration"
        case .routes: "Private Routes"
        case .delete: "Delete From Cloudflare"
        case .remove: "Remove From This Mac"
        case .boot: "Start at Boot"
        }
    }
}

struct TunnelsView: View {
    let account: CloudflareAccount?
    var fixture = false
    var mapOnly = false
    @State private var showingMap = false
    @Environment(CloudflareAuthManager.self) private var auth
    @State private var selected: String?
    @State private var filter = TunnelFilter.all
    @State private var named = [NamedTunnel]()
    @State private var files = [TunnelFile]()
    @State private var diagnostics = [ConnectorObservation]()
    @State private var sessions = [ConnectorSession]()
    @State private var saved = [String: String]()
    @State private var partial = false
    @State private var accountPartial = false
    @State private var action: TunnelAction?
    @State private var busy = false
    @State private var message: String?
    @State private var extraPorts = Set<Int>()
    @State private var portEntry = ""
    @State private var editingPort = false
    @State private var refreshID = UUID()
    @State private var search = ""
    private var runner: ConnectorRunner { .shared }

    private var rows: [TunnelRow] {
        TunnelRow.combine(named: named, files: files, observations: diagnostics,
                          running: sessions, saved: saved, filter: filter).filter {
            search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.id.contains(search)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !mapOnly && !showingMap { controls }
            if !fixture && !runner.available && !mapOnly && !showingMap {
                Text("This build omits cloudflared. Use the packaged build to run connectors.")
                    .foregroundStyle(.secondary).padding(.bottom, 8)
            }
            if let message {
                HStack {
                    Text(message).foregroundStyle(.secondary).textSelection(.enabled)
                    Spacer()
                    Button("Dismiss") { self.message = nil }
                }.padding(.horizontal).padding(.bottom, 8)
            }
            if mapOnly || showingMap {
                tunnelMap
            } else {
                Divider()
                HSplitView {
                    table.frame(minWidth: 420)
                    if let row = rows.first(where: { $0.id == selected }) {
                        inspector(row).frame(minWidth: 245, idealWidth: 290, maxWidth: 400)
                    }
                }
            }
        }
        .sheet(item: $action, onDismiss: refresh) { action in
            TunnelSheet(action: action, account: account)
                .environment(auth)
        }
        .task(id: refreshID) { await load() }
        .onChange(of: auth.accessRevision) { refresh() }
        .alert("Local Metrics Port", isPresented: $editingPort) {
            TextField("Port", text: $portEntry)
            Button("Cancel", role: .cancel) {}
            Button("Check Port") {
                if let port = Int(portEntry), (1 ... 65535).contains(port) {
                    extraPorts.insert(port)
                    refresh()
                }
            }
        } message: {
            Text("Check a custom cloudflared metrics port on this Mac while this view is open.")
        }
        .onChange(of: filter) { selected = nil }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Picker("Show", selection: $filter) {
                ForEach(TunnelFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            Spacer()
            if partial || accountPartial {
                Text("Partial Coverage").foregroundStyle(.secondary)
                accessMenu.fixedSize()
            }
            if !fixture, !auth.state.isSignedIn {
                Button("Sign In") { Task { await auth.signIn() } }.disabled(!auth.hasRegistration)
            }
            if !mapOnly {
                Picker("View", selection: $showingMap) {
                    Image(systemName: "tablecells").accessibilityLabel("Table").tag(false)
                    Image(systemName: "point.3.connected.trianglepath.dotted").accessibilityLabel("Map").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                .help("Table or Connection Map")
            }
            Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
                .labelStyle(.iconOnly).disabled(busy)
            createMenu
        }
        .padding(12)
    }

    private var accessMenu: some View {
        Menu("Grant Access") {
            Button("Choose Configuration Folder…", action: chooseFolder)
            if let account {
                Button("Update Cloudflare Access…") {
                    run { _ = try await auth.tunnelAPI(account.id, requiring: ["argotunnel.read"]) }
                }
            }
        }
    }

    private var createMenu: some View {
        Menu {
            Button("Quick Tunnel…") { action = .quick }.disabled(!runner.available)
            Button("Named Tunnel…") { action = .create }.disabled(account == nil)
            Button("Connect With Token…") { action = .connect }.disabled(!runner.available)
            Divider()
            Button("Choose Configuration Folder…", action: chooseFolder)
            Button("Check Local Metrics Port…") { editingPort = true }
        } label: {
            Label("New Tunnel", systemImage: "plus")
        }
        .menuStyle(.button).fixedSize().disabled(fixture || busy)
    }

    private var tunnelMap: some View {
        let items = rows
        return NavigationSplitView {
            List(items, selection: $selected) { row in
                HStack(spacing: 6) {
                    Image(systemName: row.quick == nil ? "network" : "bolt").foregroundStyle(.secondary).frame(width: 18)
                    Text(row.title).lineLimit(1).truncationMode(.middle)
                }.help(row.title).tag(row.id)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 155, ideal: 220, max: 360)
        } detail: {
            Group {
                if let row = items.first(where: { $0.id == selected }) {
                    TunnelConnections(row: row, api: account.map { TunnelAPI(client: auth.makeAPIClient(), account: $0.id) },
                                      fixture: fixture, revision: refreshID)
                        .id(row.id)
                } else {
                    ContentUnavailableView(items.isEmpty ? "No Tunnels" : "Select a Tunnel", systemImage: "network")
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if partial || accountPartial {
                    HStack {
                        Text("Partial Coverage").foregroundStyle(.secondary)
                        accessMenu
                    }.padding(12)
                }
            }
            .searchable(text: $search, placement: .toolbar, prompt: "Find Tunnels")
            .toolbar {
                if !mapOnly {
                    ToolbarItem(id: "tunnel-table") {
                        Button("Show Table", systemImage: "tablecells") { showingMap = false }.help("Show Table")
                    }
                }
                ToolbarItem(id: "map-create-tunnel") { createMenu.labelStyle(.iconOnly).help("New Tunnel") }
                ToolbarItem(id: "tunnel-map-filters") {
                    Menu("Filters", systemImage: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                        Picker("Show", selection: $filter) {
                            ForEach(TunnelFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.inline)
                        Divider()
                        Button("Refresh Tunnels", action: refresh).keyboardShortcut("r").disabled(busy)
                        if !fixture, !auth.state.isSignedIn {
                            Button("Sign In") { Task { await auth.signIn() } }.disabled(!auth.hasRegistration)
                        }
                        if !fixture && !runner.available {
                            Text("Use the packaged build to run connectors.")
                        }
                    }.help("Filter Tunnels")
                }
            }
        }
    }

    private var table: some View {
        Table(rows, selection: $selected) {
            TableColumn("Tunnel") { row in
                Label(row.title, systemImage: row.quick != nil || row.id.hasPrefix("quick-") ? "bolt" : "network")
                    .lineLimit(1).help(row.title)
            }.width(min: 110, ideal: 210)
            TableColumn("Account") { row in
                Text(accountLabel(row))
            }
            TableColumn("Cloudflare") { row in
                status(row.named?.status?.capitalized ?? "—", selected: selected == row.id)
            }
            TableColumn("This Mac") { row in status(row.state, selected: selected == row.id) }
        }
        .searchable(text: $search, prompt: "Find Tunnels")
        .overlay {
            if rows.isEmpty {
                if busy { ProgressView() }
                else {
                    ContentUnavailableView {
                        Label("No Tunnels", systemImage: "network")
                    } description: {
                        if filter == .account, account == nil { Text("Sign in to browse account tunnels.") }
                    } actions: {
                        if !fixture && filter != .account && runner.available {
                            Button("New Quick Tunnel…") { action = .quick }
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
        if row.named != nil { return account?.name ?? "Sample" }
        if row.quick != nil || row.id.hasPrefix("quick-") { return "—" }
        if let owner = row.files.compactMap(\.accountID).first {
            return auth.accounts.first { $0.id == owner }?.name ?? "Other Account"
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
                    HStack {
                        Button("Copy URL") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        }
                        Link("Open", destination: url)
                    }
                }
            }
            if let tunnel = row.named {
                Section("Cloudflare") {
                    LabeledContent("Status", value: tunnel.status?.capitalized ?? "Unknown")
                    LabeledContent("Configuration", value: tunnel.remote ? "Cloudflare" : "Local")
                    ConnectorSummary(id: tunnel.id, account: account, fixture: fixture, revision: refreshID)
                        .id(tunnel.id)
                    Button("Rename…") { action = .rename(tunnel) }
                    if tunnel.remote { Button("Edit Configuration…") { action = .config(tunnel) } }
                    Button("Private Routes…") { action = .routes(tunnel) }
                    Button("Delete From Cloudflare…", role: .destructive) { action = .delete(tunnel) }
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
                        run { for session in row.running { try runner.stop(session) } }
                    }
                } else if !row.observations.isEmpty {
                    Text("Stop this connector in the app that started it.").foregroundStyle(.secondary)
                } else if row.named?.remote == true || row.savedName != nil || !row.files.isEmpty {
                    if row.files.count > 1 {
                        ForEach(row.files) { file in
                            Button("Start \(file.url.lastPathComponent)") { start(row, file: file) }
                        }
                    } else {
                        Button("Start on This Mac") { start(row, file: row.files.first) }.disabled(!runner.available)
                    }
                }
                if row.files.count <= 1, row.savedName != nil || !row.files.isEmpty {
                    Picker("Startup", selection: Binding(get: {
                        runner.loginItems[row.id] == nil ? "Manual" : "Start at Login"
                    }, set: { value in
                        if value == "Start at Boot" { action = .boot(row); return }
                        run { try await runner.setLogin(row.id, name: value == "Manual" ? nil : row.title, file: row.files.first) }
                    })) {
                        Text("Manual").tag("Manual")
                        Text("Start at Login").tag("Start at Login")
                        Text("Start at Boot…").tag("Start at Boot")
                    }
                    Button("Remove From This Mac…", role: .destructive) { action = .remove(row) }
                        .disabled(!row.running.isEmpty || !row.observations.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(fixture || busy)
    }

    private func start(_ row: TunnelRow, file: TunnelFile?) {
        run {
            var token: String?
            if file == nil, try runner.token(row.id) == nil, let account, row.named?.remote == true {
                let api = try await auth.tunnelAPI(account.id, requiring: ["argotunnel.read", "argotunnel.write"])
                token = try await api.token(row.id)
            }
            try runner.start(id: row.id, name: row.title, file: file, credential: token)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Grant Access"
        if panel.runModal() == .OK, let url = panel.url {
            run { try TunnelFolders.shared.grant(url) }
        }
    }

    private func refresh() { refreshID = UUID() }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        message = nil
        Task {
            do { try await work() }
            catch { message = (error as? TunnelProblem)?.errorDescription ?? "Couldn’t complete this operation. Check access and refresh." }
            refresh()
        }
    }

    private static let accountFailure = "Couldn’t refresh account tunnels. Check Cloudflare access and retry."

    private func load() async {
        if fixture {
            named = [
                NamedTunnel(id: "sample", name: "Development", status: "healthy", config_src: "cloudflare"),
                NamedTunnel(id: "docs", name: "Documentation", status: "healthy", config_src: "cloudflare"),
                NamedTunnel(id: "preview", name: "Preview", status: "inactive", config_src: "local"),
                NamedTunnel(id: "staging", name: "Staging", status: "degraded", config_src: "cloudflare"),
            ]
            diagnostics = [.init(port: 20241, tunnel: "sample", connector: "demo-west", quick: nil, ready: true),
                           .init(port: 20242, tunnel: nil, connector: nil, quick: URL(string: "https://sample.trycloudflare.com"), ready: true)]
            return
        }
        busy = true
        let scan = TunnelFolders.shared.scan()
        files = scan.files
        partial = scan.partial
        saved = runner.savedNames
        sessions = runner.sessions
        accountPartial = false
        if let account {
            do {
                let incoming = try await TunnelAPI(client: auth.makeAPIClient(), account: account.id).tunnels()
                try Task.checkCancellation()
                named = incoming
                if message == Self.accountFailure { message = nil }
            } catch {
                guard !Task.isCancelled else { return }
                accountPartial = true
                message = Self.accountFailure
            }
        }
        while !Task.isCancelled {
            let active = runner.sessions
            let results = await ConnectorDiscovery.scan(extra: Set(active.map(\.port)).union(extraPorts))
            guard !Task.isCancelled else { return }
            if sessions.contains(where: { !active.contains($0) }) {
                message = "A local connector stopped. Check the configuration before restarting."
            }
            sessions = active
            diagnostics = results
            busy = false
            try? await Task.sleep(for: .seconds(active.isEmpty ? 15 : 3))
        }
    }
}

/// Fetch details for the selected tunnel without issuing one request per inventory row.
private struct ConnectorSummary: View {
    let id: String
    let account: CloudflareAccount?
    let fixture: Bool
    let revision: UUID
    @Environment(CloudflareAuthManager.self) private var auth
    @State private var connectors: [TunnelConnector]?
    @State private var failed = false

    var body: some View {
        Group {
            if let connectors {
                LabeledContent("Connectors", value: String(connectors.count))
                ForEach(connectors) { connector in
                    Text(([String(connector.id.prefix(8))] + connector.locations).joined(separator: " · "))
                        .font(.caption).help(connector.id)
                }
            } else {
                LabeledContent("Connectors", value: failed ? "Unavailable" : "Loading…")
            }
        }
        .task(id: revision) {
            connectors = nil
            failed = false
            if fixture {
                connectors = id == "sample" ? [.init(id: "demo-west", conns: [.init(colo_name: "SFO")])] : []
                return
            }
            guard let account else { failed = true; return }
            do {
                let result = try await TunnelAPI(client: auth.makeAPIClient(), account: account.id).connectors(id)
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
    let fixture: Bool
    let revision: UUID
    @State private var map: ResourceMap?

    private enum Request: Equatable {
        case tunnel(revision: UUID, named: NamedTunnel?, files: [TunnelFile], quick: URL?, state: String)
    }

    var body: some View {
        Group {
            if let map { ConnectionDiagram(map: map) }
            else { ProgressView() }
        }
        .task(id: Request.tunnel(revision: revision, named: row.named, files: row.files,
                                 quick: row.quick, state: row.state)) {
            let result = await ResourceMap.tunnel(row, api: api, fixture: fixture)
            if !Task.isCancelled { map = result }
        }
    }
}
