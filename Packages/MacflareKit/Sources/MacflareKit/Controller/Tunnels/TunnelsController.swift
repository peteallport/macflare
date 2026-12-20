// Created by Peter C. Allport on 12/18/26.

import Foundation
import Observation

@MainActor
extension CloudflareAuthManager {
    /// Operations may refresh a session, but only an explicit access action may open a browser.
    func tunnelAPI(_ account: String, requiring scopes: Set<String>) async throws -> TunnelAPI {
        _ = try await validAccessToken()
        guard state.isSignedIn, accounts.contains(where: { $0.id == account }),
              scopes.isSubset(of: effectiveScopes) else {
            throw TunnelProblem("Choose Update Access to grant the missing Cloudflare permissions.")
        }
        return TunnelAPI(client: makeAPIClient(), account: account)
    }
}

/// Browsing state can be replayed without copying live sessions, connector handles, or credentials.
struct TunnelBrowserState: Equatable {
    var filter = TunnelFilter.all
    var search = ""
    var selected: String?
    var showingMap = false
}

/// One workspace per account. A sample workspace has no authentication or connector dependency.
@MainActor
@Observable
final class TunnelsController {
    let account: CloudflareAccount?
    let auth: CloudflareAuthManager?
    private var named = [NamedTunnel]()
    private var files = [TunnelFile]()
    private var diagnostics = [ConnectorObservation]()
    private var sessions = [ConnectorSession]()
    private var saved = [String: String]()
    private var extraPorts = Set<Int>()
    private var partial = false
    private var accountPartial = false
    private var accountDenied = false
    private(set) var busy = false
    private(set) var revision = UUID()
    var browser = TunnelBrowserState()
    var message: String?

    init(account: CloudflareAccount?, auth: CloudflareAuthManager) {
        self.account = account
        self.auth = auth
    }

    init(sample: [NamedTunnel], observations: [ConnectorObservation]) {
        self.account = nil
        self.auth = nil
        self.named = sample
        self.diagnostics = observations
    }

    var isDemo: Bool { auth == nil }
    var available: Bool { !isDemo && ConnectorRunner.shared.available }
    var partialCoverage: Bool { partial || accountPartial }
    var needsTunnelAccess: Bool {
        accountDenied && auth?.effectiveScopes.contains("argotunnel.read") == false
    }
    var api: TunnelAPI? {
        guard let auth, let account else { return nil }
        return TunnelAPI(client: auth.makeAPIClient(), account: account.id)
    }

    func rows(filter: TunnelFilter, search: String) -> [TunnelRow] {
        TunnelRow.combine(named: named, files: files, observations: diagnostics,
                          running: sessions, saved: saved, filter: filter).filter {
            search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.id.contains(search)
        }
    }

    func checkPort(_ port: Int) {
        guard !isDemo, (1 ... 65535).contains(port) else { return }
        extraPorts.insert(port)
        refresh()
    }

    func refresh() { revision = UUID() }

    func grant(_ url: URL) {
        run { try TunnelFolders.shared.grant(url) }
    }

    func updateAccess() {
        guard let account, let auth else { return }
        run { await auth.updateAccess(account: account.id, request: .tunnels(["argotunnel.read"])) }
    }

    func start(_ row: TunnelRow, file: TunnelFile?) {
        guard let auth else { return }
        run { [account] in
            let runner = ConnectorRunner.shared
            var token: String?
            if file == nil, try runner.token(row.id) == nil, let account, row.named?.remote == true {
                let api = try await auth.tunnelAPI(account.id, requiring: CloudflareWriteAccess(tunnels: true).scopes)
                token = try await api.token(row.id)
            }
            try runner.start(id: row.id, name: row.title, file: file, credential: token)
        }
    }

    func stop(_ row: TunnelRow) {
        run { for session in row.running { try ConnectorRunner.shared.stop(session) } }
    }

    func startsAtLogin(_ row: TunnelRow) -> Bool {
        !isDemo && ConnectorRunner.shared.loginItems[row.id] != nil
    }

    func setLogin(_ row: TunnelRow, enabled: Bool) {
        run { try await ConnectorRunner.shared.setLogin(row.id, name: enabled ? row.title : nil, file: row.files.first) }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !isDemo, !busy else { return }
        busy = true
        message = nil
        Task {
            do { try await work() }
            catch { message = (error as? TunnelProblem)?.errorDescription ?? "Couldn’t complete this operation. Check access and refresh." }
            refresh()
        }
    }

    private static let accountFailure = "Couldn’t refresh account tunnels. Check Cloudflare access and retry."

    func load() async {
        guard !isDemo, !Task.isCancelled else { return }
        let request = revision
        busy = true
        let scan = TunnelFolders.shared.scan()
        files = scan.files
        partial = scan.partial
        let runner = ConnectorRunner.shared
        saved = runner.savedNames
        sessions = runner.sessions
        accountPartial = false
        accountDenied = false
        if let api {
            do {
                let incoming = try await api.tunnels()
                guard request == revision, !Task.isCancelled else { return }
                named = incoming
                if message == Self.accountFailure { message = nil }
            } catch {
                guard request == revision, !Task.isCancelled else { return }
                accountPartial = true
                accountDenied = error as? CloudflareAPIError == .forbidden
                message = Self.accountFailure
            }
        }
        while request == revision, !Task.isCancelled {
            let active = runner.sessions
            let results = await ConnectorDiscovery.scan(extra: Set(active.map(\.port)).union(extraPorts))
            guard request == revision, !Task.isCancelled else { return }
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
