//
//  TunnelSheet.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

struct TunnelSheet: View {
    let action: TunnelAction
    let account: CloudflareAccount?
    @Environment(CloudflareAuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var name = ""
    @State private var connectorToken = ""
    @State private var local = false
    @State private var access: QuickAccess?
    @State private var audience = ""
    @State private var origin = "http://localhost:3000"
    @State private var routes = [PrivateRoute]()
    @State private var connectors = [TunnelConnector]()
    @State private var selection: String?
    @State private var target = ""
    @State private var network = false
    @State private var virtualNetwork = ""
    @State private var comment = ""
    @State private var removing = false
    @State private var base = TunnelValue.emptyConfig
    @State private var latest: TunnelValue?
    @State private var localFile: TunnelFile?
    @State private var prepared: TunnelValue?
    @State private var dns = true
    @State private var changes = [DNSChange]()
    @State private var preview = false
    @State private var committed = false
    @State private var confirmation = ""
    @State private var busy = false
    @State private var loaded = false
    @State private var message: String?
    @State private var instructions: String?

    private var api: TunnelAPI? {
        guard let account else { return nil }
        return TunnelAPI(client: auth.makeAPIClient(), account: account.id)
    }

    private var deleting: NamedTunnel? {
        if case let .delete(row) = action { return row }
        return nil
    }

    private var canEditDNS: Bool {
        guard let file = localFile else { return true }
        guard let account else { return false }
        return file.accountID == account.id && UUID(uuidString: file.tunnel) != nil
    }

    private var oldRoute: PrivateRoute? { routes.first { $0.id == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(action.id).font(.title2.bold())
            if let instructions {
                ScrollView { Text(instructions).font(.body.monospaced()).textSelection(.enabled) }
            } else if let latest {
                Text("Changes overlap. Compare the latest version with your draft, then resolve the differences.")
                HStack {
                    VStack {
                        Text("Latest").bold()
                        ScrollView { Text(render(latest)).font(.body.monospaced()).textSelection(.enabled) }
                    }
                    VStack {
                        Text("Your Draft").bold()
                        TextEditor(text: $draft).font(.body.monospaced())
                    }
                }
                HStack {
                    Button("Use Latest") { draft = render(latest); resolve(latest) }
                    Button("Use Edited Draft") { resolve(latest) }
                }
            } else if preview {
                summary
            } else if loaded {
                editor
            } else if !busy {
                Button("Retry") { perform(load) }
            }
            Spacer(minLength: 0)
            if let message {
                Text(message).foregroundStyle(.red).textSelection(.enabled)
            }
            Divider()
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(instructions == nil && !committed ? "Cancel" : "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if latest == nil && instructions == nil && loaded {
                    if preview && !committed { Button("Back") { preview = false } }
                    Button(primary) {
                        if preview { perform(save) } else { perform(prepare) }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(preview && deleting != nil && confirmation != deleting?.name && !committed)
                }
            }
        }
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .padding(20)
        .frame(minWidth: 520, idealWidth: 640, minHeight: 370, idealHeight: 500)
        .task { await execute(load) }
    }

    private var primary: String {
        if committed { return "Retry DNS" }
        if !preview { return "Preview" }
        switch action {
        case .quick, .connect: return "Start Tunnel"
        case .delete: return "Delete From Cloudflare"
        case .remove: return "Remove From This Mac"
        case .file: return changes.isEmpty ? "Save on This Mac" : "Save Configuration and DNS"
        case .boot: return "Export Service…"
        default: return "Save"
        }
    }

    @ViewBuilder private var editor: some View {
        switch action {
        case .quick:
            Form {
                TextField("Local Service", text: $origin)
                Picker("Access", selection: $access) {
                    Text("Choose Access").tag(nil as QuickAccess?)
                    ForEach(QuickAccess.allCases) { Text($0.rawValue).tag(Optional($0)) }
                }
                if let access, access != .anyone {
                    TextField(access == .domains ? "Domains" : "Email Addresses", text: $audience,
                              prompt: Text(access == .domains ? "example.com" : "name@example.com"))
                }
            }.formStyle(.grouped)
        case .connect:
            SecureField("Tunnel Token", text: $connectorToken)
            Text("Only use a token you trust. The tunnel owner controls which services on this Mac become reachable.")
            Text(KeychainStore.signedApplicationID == nil
                ? "This build keeps the token in memory until you quit."
                : "Macflare saves the token in this Mac’s Keychain when you start the connector.")
            .foregroundStyle(.secondary)
        case .create:
            Form {
                TextField("Tunnel Name", text: $name)
                Picker("Configuration", selection: $local) {
                    Text("Cloudflare").tag(false)
                    Text("This Mac").tag(true)
                }
            }.formStyle(.grouped)
        case .rename:
            TextField("Tunnel Name", text: $name)
        case .config, .file:
            TunnelEditor(source: $draft, local: localFile != nil)
            if canEditDNS { Toggle("Include DNS Changes", isOn: $dns) }
            else { Text("Local settings only. Sign in to the matching account to manage DNS.").foregroundStyle(.secondary) }
        case .routes:
            PrivateRouteForm(routes: routes, selection: $selection, target: $target, network: $network,
                             virtualNetwork: $virtualNetwork, comment: $comment, removing: $removing)
        case let .delete(item):
            Text(item.name).bold()
            Text("Deleting this tunnel affects every connected machine. Stop its connectors first.")
            Toggle("Include DNS Changes", isOn: $dns)
        case let .remove(row):
            Text("Remove \(row.title)’s local configuration, saved connector access, and login registration. Cloudflare and other Macs are unaffected.")
        case let .boot(row):
            Text("Export a launch daemon for \(row.title). An administrator must install it with a standalone copy of cloudflared. The configuration and credentials must be readable before login.")
        }
    }

    @ViewBuilder private var summary: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if committed { Text("Tunnel change saved. Remaining DNS changes").bold() }
                else {
                    switch action {
                    case .quick:
                        Text(origin).bold()
                        Text(access?.rawValue ?? "")
                        if access != .anyone { Text(audience) }
                        Text("Sharing continues after you quit Macflare. Stop the tunnel to expire its link.")
                    case .connect:
                        Text("Tunnel ID").bold()
                        Text(name).font(.body.monospaced())
                        Text("This connector will keep running after you quit Macflare.")
                    case .create:
                        Text("Create \(name) · \(local ? "This Mac" : "Cloudflare")")
                    case let .rename(row): Text("\(row.name) → \(name)")
                    case .config, .file:
                        HStack(alignment: .top) {
                            VStack(alignment: .leading) {
                                Text("Current").bold()
                                Text(localFile?.source ?? base.json).font(.caption.monospaced())
                            }
                            Divider()
                            VStack(alignment: .leading) {
                                Text("Proposed").bold()
                                Text(draft).font(.caption.monospaced())
                            }
                        }
                    case .routes:
                        Text(removing ? "Remove \(oldRoute?.target ?? "")" : "\(oldRoute?.target ?? "New Route") → \(target)")
                        if network { Text(virtualNetwork.isEmpty ? "Default Virtual Network" : virtualNetwork) }
                        Text(comment)
                    case let .delete(row):
                        Text("\(row.name) · \(row.status ?? "Unknown")").bold()
                        LabeledContent("Connectors", value: String(connectors.count))
                        ForEach(connectors) { connector in
                            Text(([connector.id] + connector.locations).joined(separator: " · "))
                        }
                        ForEach(base.hosts.sorted(), id: \.self) { Text($0) }
                        ForEach(routes) { Text($0.target) }
                        if !row.remote { Text("Deletion leaves local configuration files on each Mac.") }
                        if !dns { Text("DNS records will remain unchanged.") }
                        else { Text("DNS coverage is limited to zones available to this account.") }
                    case let .remove(row):
                        Text("Remove \(row.title) from this Mac only.")
                        ForEach(row.files) { Text($0.url.path) }
                    case let .boot(row): Text("Export a startup service for \(row.title).")
                    }
                }
                ForEach(changes) { change in
                    Text("\(change.removing ? "Remove" : "Create") CNAME · \(change.id) → \(change.record.content)")
                }
            }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }
        if let deleting, !committed {
            TextField("Type \(deleting.name) to confirm", text: $confirmation)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func render(_ value: TunnelValue) -> String {
        localFile == nil ? value.json : TunnelYAML.encode(value) + "\n"
    }

    private func resolve(_ value: TunnelValue) {
        base = value
        latest = nil
        preview = false
    }

    private func perform(_ work: @escaping @MainActor () async throws -> Void) {
        Task { await execute(work) }
    }

    private func execute(_ work: @MainActor () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        do { try await work() }
        catch is CancellationError {}
        catch let problem as TunnelProblem { message = problem.errorDescription }
        catch CloudflareAPIError.forbidden { message = "Access denied. Check your account permissions." }
        catch CloudflareAPIError.httpStatus(let status) { message = "Cloudflare returned HTTP \(status). Review the change and refresh." }
        catch { message = "Couldn’t complete the operation. Check access and configuration." }
    }

    private func load() async throws {
        switch action {
        case let .file(file):
            localFile = file
            draft = file.source
            base = try TunnelYAML.decode(draft)
        case let .rename(item): name = item.name
        case let .config(item):
            guard let api else { throw TunnelProblem.invalid }
            base = try await api.config(item.id)
            draft = base.json
        case let .routes(item), let .delete(item):
            guard let api else { throw TunnelProblem.invalid }
            routes = try await api.routes(item.id)
            if deleting != nil, item.remote { base = try await api.config(item.id) }
        default: break
        }
        loaded = true
    }

    private func sourceValue() throws -> TunnelValue {
        guard draft.utf8.count <= 1_048_576 else { throw TunnelProblem.invalid }
        if localFile != nil { return try TunnelYAML.decode(draft).validated() }
        return try JSONDecoder().decode(TunnelValue.self, from: Data(draft.utf8)).validated()
    }

    private func reconcile(_ current: TunnelValue) throws {
        let mine = try sourceValue()
        do {
            guard let merged = try TunnelValue.merge(base, mine, current) else { throw TunnelProblem.changed }
            prepared = try merged.validated()
            if merged != mine { draft = render(merged) }
            base = current
        } catch let error as TunnelProblem where error == .changed {
            latest = current
            preview = false
        }
    }

    private func prepare() async throws {
        changes = []
        prepared = nil
        switch action {
        case .create, .rename:
            name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw TunnelProblem("Enter a tunnel name.") }
        case .connect:
            connectorToken = connectorToken.trimmingCharacters(in: .whitespacesAndNewlines)
            name = try ConnectorSetup.tunnelID(for: connectorToken)
        case .quick:
            _ = try QuickAccess.arguments(origin: origin, access: access, audience: audience)
        case .file:
            guard let file = localFile else { throw TunnelProblem.invalid }
            let current = try TunnelFile.read(file.url)
            guard current.tunnel == file.tunnel else { throw TunnelProblem.changed }
            localFile = current
            try reconcile(TunnelYAML.decode(current.source))
            guard latest == nil, let prepared else { return }
            guard prepared["tunnel"]?.text == current.tunnel else { throw TunnelProblem.invalid }
            if !prepared.routes.isEmpty { try await ConnectorRunner.shared.validate(draft) }
            if canEditDNS && dns, let account, base.hosts != prepared.hosts {
                let reader = try await auth.tunnelAPI(account.id, requiring: ["zone.read", "dns.read", "argotunnel.read"])
                let row = try await reader.tunnel(file.tunnel)
                guard !row.remote else { throw TunnelProblem("Use Cloudflare Configuration for this tunnel’s public routes.") }
                changes = try await reader.dnsPlan(id: file.tunnel, from: base.hosts, to: prepared.hosts)
            }
        case let .config(row), let .delete(row):
            guard let api else { throw TunnelProblem.invalid }
            if deleting != nil {
                connectors = try await api.connectors(row.id)
            } else {
                try reconcile(await api.config(row.id))
                guard latest == nil else { return }
            }
            if dns, deleting != nil {
                let reader = try await auth.tunnelAPI(api.account, requiring: ["zone.read", "dns.read"])
                changes = try await reader.linkedDNS(row.id)
            } else if dns {
                let hosts = prepared?.hosts ?? []
                if base.hosts != hosts {
                    let reader = try await auth.tunnelAPI(api.account, requiring: ["zone.read", "dns.read"])
                    changes = try await reader.dnsPlan(id: row.id, from: base.hosts, to: hosts)
                }
            }
        case .routes:
            guard !target.isEmpty, !target.contains(where: \.isWhitespace),
                  !network || (target.contains("/") && (virtualNetwork.isEmpty || UUID(uuidString: virtualNetwork) != nil))
            else { throw TunnelProblem("Check the route and virtual network.") }
        default: break
        }
        preview = latest == nil
    }

    private func save() async throws {
        let runner = ConnectorRunner.shared
        switch action {
        case .connect:
            guard try ConnectorSetup.tunnelID(for: connectorToken) == name else { throw TunnelProblem.changed }
            guard try runner.token(name) == nil else {
                throw TunnelProblem("This tunnel already has a saved token. Start it from This Mac.")
            }
            try runner.start(id: name, name: name, credential: connectorToken)
            connectorToken = ""
        case .quick:
            let args = try QuickAccess.arguments(origin: origin, access: access, audience: audience)
            try runner.start(id: "quick-" + UUID().uuidString, name: origin, quick: args)
        case .file:
            guard let file = localFile else { throw TunnelProblem.invalid }
            let writer: TunnelAPI?
            if !changes.isEmpty, let account, canEditDNS {
                writer = try await auth.tunnelAPI(account.id, requiring: ["zone.read", "dns.read", "dns.write"])
            } else {
                guard changes.isEmpty else { throw TunnelProblem.changed }
                writer = nil
            }
            if !committed, try TunnelFile.read(file.url) != file {
                preview = false
                try await prepare()
                return
            }
            if !committed {
                guard prepared != nil else { throw TunnelProblem.invalid }
                try file.save(draft)
                committed = true
            }
            if let writer { try await applyDNS(writer) }
        case let .boot(row):
            instructions = try ConnectorSetup.exportBoot(row)
            return
        case let .remove(row):
            guard row.files.count <= 1 else { throw TunnelProblem("Select a single local configuration.") }
            guard !runner.sessions.contains(where: { $0.id == row.id }) else { throw TunnelProblem.changed }
            try await runner.setLogin(row.id, name: nil, file: nil)
            for file in row.files { try file.remove() }
            try runner.forget(row.id)
        default:
            guard let account else { throw TunnelProblem.invalid }
            var scopes: Set<String> = ["argotunnel.read", "argotunnel.write"]
            if !changes.isEmpty { scopes.formUnion(["dns.read", "dns.write", "zone.read"]) }
            let writer = try await auth.tunnelAPI(account.id, requiring: scopes)
            if !committed {
                guard try await saveCloud(writer) else { return }
                committed = true
            }
            try await applyDNS(writer)
        }
        dismiss()
    }

    private func applyDNS(_ writer: TunnelAPI) async throws {
        while let first = changes.first {
            if deleting == nil {
                let current: TunnelValue
                if case let .config(row) = action { current = try await writer.config(row.id) }
                else if let file = localFile { current = try TunnelYAML.decode(TunnelFile.read(file.url).source) }
                else { throw TunnelProblem.changed }
                guard current.hosts.contains(first.id) != first.removing else { throw TunnelProblem.changed }
            }
            try await writer.apply(first)
            changes.removeFirst()
        }
    }

    private func saveCloud(_ writer: TunnelAPI) async throws -> Bool {
        switch action {
        case .create:
            if local { _ = try await ConnectorSetup.createLocal(name, api: writer) }
            else { _ = try await writer.create(name) }
        case let .rename(row): try await writer.rename(row, to: name)
        case let .config(row):
            let current = try await writer.config(row.id)
            guard current == base, let prepared else {
                preview = false
                try await prepare()
                return false
            }
            try await writer.save(prepared, for: row.id)
        case let .delete(row):
            if dns, try await writer.linkedDNS(row.id) != changes {
                preview = false
                confirmation = ""
                throw TunnelProblem.changed
            }
            try await writer.delete(row, confirmation: confirmation, connectors: connectors,
                                    routes: routes, config: row.remote ? base : nil)
        case let .routes(row):
            let route = PrivateRoute(id: selection, tunnel_id: row.id, hostname: network ? nil : target,
                                     network: network ? target : nil,
                                     virtual_network_id: network && !virtualNetwork.isEmpty ? virtualNetwork : nil,
                                     comment: comment)
            try await writer.write(route, replacing: oldRoute, remove: removing)
        default: throw TunnelProblem.invalid
        }
        return true
    }
}
