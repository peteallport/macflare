// Created by Peter C. Allport on 12/18/26.

import Foundation
import Observation

enum TunnelAction: Identifiable {
    case quick, connect, create, rename(NamedTunnel), config(NamedTunnel), file(TunnelFile)
    case routes(NamedTunnel), delete(NamedTunnel), remove(TunnelRow), boot(TunnelRow)

    var id: String {
        switch self {
        case .quick: String(localized: "New Quick Tunnel", bundle: .module)
        case .connect: String(localized: "Connect With Token", bundle: .module)
        case .create: String(localized: "New Named Tunnel", bundle: .module)
        case .rename: String(localized: "Rename Tunnel", bundle: .module)
        case .config: String(localized: "Cloudflare Configuration", bundle: .module)
        case .file: String(localized: "Local Configuration", bundle: .module)
        case .routes: String(localized: "Private Routes", bundle: .module)
        case .delete: String(localized: "Delete From Cloudflare", bundle: .module)
        case .remove: String(localized: "Remove From This Mac", bundle: .module)
        case .boot: String(localized: "Start at Boot", bundle: .module)
        }
    }
}

/// One draft per sheet. Only a reviewed change can reach the save path.
@MainActor
@Observable
final class TunnelSheetController {
    let action: TunnelAction
    private let account: CloudflareAccount?
    private let auth: CloudflareAuthManager
    var draft = ""
    var name = ""
    var connectorToken = ""
    var local = false
    var access: QuickAccess?
    var audience = ""
    var origin = "http://localhost:3000"
    private(set) var routes = [PrivateRoute]()
    private(set) var connectors = [TunnelConnector]()
    var selection: String?
    var target = ""
    var network = false
    var virtualNetwork = ""
    var comment = ""
    var removing = false
    private(set) var base = TunnelValue.emptyConfig
    private(set) var latest: TunnelValue?
    private(set) var localFile: TunnelFile?
    private var prepared: TunnelValue?
    var dns = true
    private(set) var changes = [DNSChange]()
    var preview = false
    private(set) var committed = false
    var confirmation = ""
    private(set) var busy = false
    private var previewReads = Set<String>()
    private(set) var loaded = false
    private(set) var message: String?
    private(set) var instructions: String?

    init(action: TunnelAction, account: CloudflareAccount?, auth: CloudflareAuthManager) {
        self.action = action
        self.account = account
        self.auth = auth
    }

    private var api: TunnelAPI? {
        guard let account else { return nil }
        return TunnelAPI(client: auth.makeAPIClient(), account: account.id)
    }

    var deleting: NamedTunnel? {
        if case let .delete(row) = action { return row }
        return nil
    }

    var canEditDNS: Bool {
        guard let file = localFile else { return true }
        guard let account else { return false }
        return file.accountID == account.id && UUID(uuidString: file.tunnel) != nil
    }

    var oldRoute: PrivateRoute? { routes.first { $0.id == selection } }

    private var saveScopes: Set<String> {
        switch action {
        case .create, .rename, .config, .routes, .delete:
            return CloudflareWriteAccess(tunnels: !committed, dns: !changes.isEmpty).scopes
        case .file:
            return CloudflareWriteAccess(dns: !changes.isEmpty).scopes
        case .quick, .connect, .boot, .remove:
            return []
        }
    }

    var blockedByConnectors: Bool {
        preview && !committed && deleting != nil && !connectors.isEmpty
    }

    /// Ask only for writes in the reviewed plan. Looking up aliases does not require DNS Write.
    var missingScopes: Set<String> {
        guard account != nil, !blockedByConnectors else { return [] }
        let granted = auth.grantedScopes ?? []
        if preview { return saveScopes.subtracting(granted) }
        if !loaded { return previewReads.subtracting(granted) }
        return dns && canEditDNS ? previewReads.subtracting(granted) : []
    }

    func updateAccess() async {
        let scopes = missingScopes
        guard let account, !scopes.isEmpty else { return }
        await execute {
            await auth.updateAccess(account: account.id, tunnelScopes: scopes)
            try Task.checkCancellation()
            guard scopes.isSubset(of: auth.grantedScopes ?? []) else {
                message = auth.accountError ?? "Access was not updated. Your draft has been kept."
                return
            }
            // A permission change must never resume a write on the user's behalf.
            if !loaded { try await loadDraft() }
        }
    }

    func render(_ value: TunnelValue) -> String {
        localFile == nil ? value.json : TunnelYAML.encode(value) + "\n"
    }

    func resolve(_ value: TunnelValue) {
        base = value
        latest = nil
        preview = false
    }

    func load() async {
        await execute(loadDraft)
    }

    func advance(saving: Bool) async -> Bool {
        guard loaded, latest == nil, instructions == nil, saving == preview, !blockedByConnectors else { return false }
        var finished = false
        await execute {
            if preview { finished = try await save() }
            else { try await prepare() }
        }
        return finished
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

    private func loadDraft() async throws {
        previewReads = []
        switch action {
        case let .file(file):
            localFile = file
            draft = file.source
            base = try TunnelYAML.decode(draft)
        case let .rename(item): name = item.name
        case let .config(item):
            guard let api else { throw TunnelProblem.invalid }
            previewReads = ["argotunnel.read"]
            base = try await api.config(item.id)
            draft = base.json
        case let .routes(item), let .delete(item):
            guard let api else { throw TunnelProblem.invalid }
            previewReads = ["argotunnel.read"]
            routes = try await api.routes(item.id)
            if deleting != nil, item.remote { base = try await api.config(item.id) }
        default: break
        }
        previewReads = []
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
        previewReads = []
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
                previewReads = ["zone.read", "dns.read", "argotunnel.read"]
                let reader = try await auth.tunnelAPI(account.id, requiring: previewReads)
                let row = try await reader.tunnel(file.tunnel)
                guard !row.remote else { throw TunnelProblem("Use Cloudflare Configuration for this tunnel’s public routes.") }
                changes = try await reader.dnsPlan(id: file.tunnel, from: base.hosts, to: prepared.hosts)
            }
        case let .config(row), let .delete(row):
            guard let api else { throw TunnelProblem.invalid }
            if deleting != nil {
                connectors = try await api.connectors(row.id)
                if !connectors.isEmpty {
                    preview = true
                    return
                }
            } else {
                try reconcile(await api.config(row.id))
                guard latest == nil else { return }
            }
            let hosts = prepared?.hosts ?? []
            if dns && (deleting != nil || base.hosts != hosts) {
                previewReads = ["zone.read", "dns.read"]
                let reader = try await auth.tunnelAPI(api.account, requiring: previewReads)
                if deleting != nil {
                    changes = try await reader.linkedDNS(row.id)
                } else {
                    changes = try await reader.dnsPlan(id: row.id, from: base.hosts, to: hosts)
                }
            }
        case .routes:
            guard !target.isEmpty, !target.contains(where: \.isWhitespace),
                  !network || (target.contains("/") && (virtualNetwork.isEmpty || UUID(uuidString: virtualNetwork) != nil))
            else { throw TunnelProblem("Check the route and virtual network.") }
        default: break
        }
        previewReads = []
        preview = latest == nil
    }

    private func save() async throws -> Bool {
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
                writer = try await auth.tunnelAPI(account.id, requiring: saveScopes)
            } else {
                guard changes.isEmpty else { throw TunnelProblem.changed }
                writer = nil
            }
            if !committed {
                guard prepared != nil else { throw TunnelProblem.invalid }
                let current = try TunnelFile.read(file.url)
                guard current.tunnel == file.tunnel, current.accountID == file.accountID,
                      current.source == file.source || current.source == draft else {
                    preview = false
                    try await prepare()
                    return false
                }
                // The atomic write may have succeeded before its verification read failed.
                if current.source != draft { try file.save(draft) }
                committed = true
            }
            if let writer { try await applyDNS(writer) }
        case let .boot(row):
            instructions = try ConnectorSetup.exportBoot(row)
            return false
        case let .remove(row):
            guard row.files.count <= 1 else { throw TunnelProblem("Select a single local configuration.") }
            guard !runner.sessions.contains(where: { $0.id == row.id }) else { throw TunnelProblem.changed }
            try await runner.setLogin(row.id, name: nil, file: nil)
            for file in row.files { try file.remove() }
            try runner.forget(row.id)
        default:
            guard let account else { throw TunnelProblem.invalid }
            let writer = try await auth.tunnelAPI(account.id, requiring: saveScopes)
            if !committed {
                guard try await saveCloud(writer) else { return false }
                committed = true
            }
            try await applyDNS(writer)
        }
        return true
    }

    private func applyDNS(_ writer: TunnelAPI) async throws {
        while let first = changes.first {
            if deleting == nil {
                let current: TunnelValue
                if case let .config(row) = action { current = try await writer.config(row.id) }
                else if let file = localFile { current = try TunnelYAML.decode(TunnelFile.read(file.url).source) }
                else { throw TunnelProblem.changed }
                guard current == prepared, current.hosts.contains(first.id) != first.removing else { throw TunnelProblem.changed }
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
            guard let prepared else { throw TunnelProblem.invalid }
            let current = try await writer.config(row.id)
            // A retry can confirm the previous PUT. Replanning from that result would drop pending DNS.
            if current == prepared { return true }
            guard current == base else {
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
