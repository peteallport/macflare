//
//  ConnectorRunner.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation
import ServiceManagement

enum QuickAccess: CaseIterable, Hashable, Identifiable {
    case anyone, addresses, domains
    var id: Self { self }

    func flags(_ audience: String) throws -> [String] {
        if self == .anyone { return [] }
        let invalid = TunnelProblem("Enter valid addresses or domains separated by commas.")
        return try audience.components(separatedBy: ",").flatMap { raw -> [String] in
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let labels = (value.components(separatedBy: "@").last ?? "").components(separatedBy: ".")
            guard labels.count > 1, labels.allSatisfy({ label in
                !label.isEmpty && label.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
                    && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            }) else { throw invalid }
            if self == .domains {
                guard !value.contains("@") else { throw invalid }
                return ["--allowed-mail", "*@" + value]
            }
            guard value.range(of: #"^[A-Za-z0-9._+%-]+@[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil,
                  !value.hasPrefix("-") else { throw invalid }
            return ["--allowed-mail", value]
        }
    }

    static func arguments(origin: String, access: Self?, audience: String) throws -> [String] {
        guard let access, let url = URLComponents(string: origin), ["http", "https"].contains(url.scheme),
              ["localhost", "127.0.0.1", "[::1]"].contains(url.host), url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, url.path.isEmpty || url.path == "/",
              (1 ... 65535).contains(url.port ?? 80) else {
            throw TunnelProblem("Choose access and enter a local HTTP or HTTPS origin, such as http://localhost:3000.")
        }
        return try ["--url", origin] + access.flags(audience)
    }
}

/// Persist process identity, never the command line, connector credential, or email list.
struct ConnectorSession: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let port: Int
    let pid: Int32
    let started: UInt64

    static func stamp(_ pid: Int32) -> UInt64? {
        guard pid > 1 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid() else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    var current: Bool {
        guard Self.stamp(pid) == started else { return false }
        var path = [CChar](repeating: 0, count: 4096)
        let count = proc_pidpath(pid, &path, UInt32(path.count))
        guard count > 0 else { return false }
        let binary = String(decoding: path.prefix(Int(count)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(filePath: binary).lastPathComponent == "cloudflared"
    }
}

@MainActor
final class ConnectorRunner {
    static let shared = ConnectorRunner()
    private let defaults = UserDefaults.standard
    private let key = "tunnels.processes"
    private var children: [Int32: Process] = [:]
    private var secrets: [String: String] = [:]
    private var transientNames: [String: String] = [:]
    private let login = SMAppService.agent(plistName: "com.macflare.tunnels.login.plist")
    private let loginKey = "tunnels.login"
    private var tool: URL { Bundle.main.bundleURL.appending(path: "Contents/Helpers/cloudflared") }

    var available: Bool { FileManager.default.isExecutableFile(atPath: tool.path) }

    var sessions: [ConnectorSession] {
        let rows = (try? JSONDecoder().decode([ConnectorSession].self, from: defaults.data(forKey: key) ?? Data())) ?? []
        return rows.filter { children[$0.pid]?.isRunning ?? $0.current }
    }

    var loginItems: [String: String] { defaults.dictionary(forKey: loginKey) as? [String: String] ?? [:] }

    /// Unlink before writing. The child inherits a seekable descriptor, with no secret
    /// in argv, the environment, or a named file left behind if the app quits.
    static func configurationInput(_ data: Data) throws -> FileHandle {
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).path
        let fd = open(path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw TunnelProblem("Couldn’t prepare the connector configuration.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard unlink(path) == 0 else { throw TunnelProblem("Couldn’t secure the connector configuration.") }
        try handle.write(contentsOf: data)
        try handle.seek(toOffset: 0)
        return handle
    }

    /// Validate the same text the user previewed with the packaged parser.
    /// Run the offline subcommand only, with no ambient Cloudflare credentials.
    func validate(_ source: String) async throws {
        guard available else { throw TunnelProblem("The packaged connector is required to validate ingress rules.") }
        let input = try Self.configurationInput(Data(source.utf8))
        defer { try? input.close() }
        let task = Process()
        task.executableURL = tool
        task.environment = ["HOME": FileManager.default.temporaryDirectory.path]
        task.arguments = ["tunnel", "--config", "/dev/fd/0", "ingress", "validate"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.standardInput = input
        try task.run()
        defer { if task.isRunning { task.terminate() } }
        for _ in 0 ..< 200 {
            if !task.isRunning {
                guard task.terminationStatus == 0 else { throw TunnelProblem.invalid }
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw TunnelProblem("Configuration validation timed out.")
    }

    func setLogin(_ id: String, name: String?, file: TunnelFile?) async throws {
        let previous = loginItems
        var items = previous
        if let name {
            guard available else { throw TunnelProblem("Install a build with cloudflared to enable startup.") }
            if file == nil, try token(id) == nil || KeychainStore.signedApplicationID == nil {
                throw TunnelProblem("Save a connector credential in a provisioned build before enabling login.")
            }
            items[id] = name
        } else { items[id] = nil }
        defaults.set(items, forKey: loginKey)
        do {
            if items.isEmpty, login.status == .enabled || login.status == .requiresApproval {
                try await login.unregister()
            } else if !items.isEmpty, login.status == .notRegistered {
                try login.register()
            }
        } catch {
            defaults.set(previous, forKey: loginKey)
            throw TunnelProblem("Couldn’t update the login service. Check Login Items in System Settings.")
        }
        if !items.isEmpty, login.status != .enabled {
            SMAppService.openSystemSettingsLoginItems()
            throw TunnelProblem("Approve the Macflare login item in System Settings.")
        }
    }

    func runAtLogin() async {
        let files = TunnelFolders.shared.scan().files
        for (id, name) in loginItems {
            let matches = files.filter { $0.tunnel.lowercased() == id || $0.url.path == id }
            guard matches.count <= 1 else { continue }
            let file = matches.first
            try? start(id: id, name: name, file: file)
        }
        while children.values.contains(where: \.isRunning) { try? await Task.sleep(for: .seconds(3)) }
    }

    private func store(_ id: String) -> KeychainStore? { KeychainStore(clientID: "tunnel:" + id) }

    func token(_ id: String) throws -> String? {
        if let secret = secrets[id] { return secret }
        return try store(id)?.load()?.accessToken
    }

    func forget(_ id: String) throws {
        try store(id)?.delete()
        secrets[id] = nil
        transientNames[id] = nil
        var saved = persistentNames
        saved[id] = nil
        defaults.set(saved, forKey: "tunnels.saved")
    }

    var savedNames: [String: String] { persistentNames.merging(transientNames) { _, new in new } }
    private var persistentNames: [String: String] { defaults.dictionary(forKey: "tunnels.saved") as? [String: String] ?? [:] }

    /// Ask the kernel for an available loopback port. cloudflared binds it on launch.
    private static func metricsPort() throws -> Int {
        let failure = TunnelProblem("No local metrics port is available.")
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw failure }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        var size = socklen_t(address.sin_len)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                bind(fd, socketAddress, size) == 0 && getsockname(fd, socketAddress, &size) == 0
            }
        }
        guard bound else { throw failure }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    func start(id: String, name: String, file: TunnelFile? = nil, credential: String? = nil,
               quick: [String]? = nil) throws {
        guard available else { throw TunnelProblem("Install a Macflare build that includes cloudflared.") }
        let active = sessions
        guard !active.contains(where: { $0.id == id }) else { throw TunnelProblem("This connector is already running.") }
        let port = try Self.metricsPort()
        let process = Process()
        process.executableURL = tool
        let folder = TunnelFolders.managed
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        process.currentDirectoryURL = folder
        var args = ["tunnel", "--no-autoupdate", "--metrics", "127.0.0.1:\(port)"]
        var environment = ["HOME": folder.path]
        var input: FileHandle?
        defer { try? input?.close() }
        if let quick {
            args += quick
        } else if let file {
            guard try TunnelFile.read(file.url) == file else { throw TunnelProblem.changed }
            if file.url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path {
                args += ["--config", file.url.path, "run"]
            } else {
                input = try Self.configurationInput(file.connectorConfiguration(grants: TunnelFolders.shared.grants))
                args += ["--config", "/dev/fd/0", "run"]
            }
        } else {
            guard let secret = try credential ?? token(id), !secret.isEmpty else {
                throw TunnelProblem("Connect this tunnel using a connector token or its Cloudflare account.")
            }
            guard try ConnectorSetup.tunnelID(for: secret) == id else { throw TunnelProblem.changed }
            environment["TUNNEL_TOKEN"] = secret
            args += ["run"]
        }
        process.arguments = args
        process.environment = environment
        process.standardInput = input ?? FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        let pid = process.processIdentifier
        guard let stamp = ConnectorSession.stamp(pid) else {
            if process.isRunning { process.terminate() }
            throw TunnelProblem("Couldn’t verify the connector process.")
        }
        do {
            if let credential {
                if let keychain = store(id) {
                    try keychain.save(AuthToken(accessToken: credential, refreshToken: nil, tokenType: "Tunnel", scope: nil, expiresAt: nil))
                    var saved = persistentNames
                    saved[id] = name
                    defaults.set(saved, forKey: "tunnels.saved")
                } else {
                    secrets[id] = credential
                    transientNames[id] = name
                }
            }
            let row = ConnectorSession(id: id, name: name, port: port, pid: pid, started: stamp)
            defaults.set(try JSONEncoder().encode(active + [row]), forKey: key)
            children[pid] = process
            process.terminationHandler = { [weak self] _ in
                Task { @MainActor in self?.children[pid] = nil }
            }
        } catch {
            if process.isRunning { process.terminate() }
            throw error
        }
    }

    func stop(_ session: ConnectorSession) throws {
        guard sessions.contains(session) else { throw TunnelProblem.changed }
        if let child = children[session.pid], child.isRunning { child.terminate() }
        else if !session.current || kill(session.pid, SIGTERM) != 0 {
            throw TunnelProblem("Unable to verify or stop this process. Stop it in the app that launched it.")
        }
    }
}
