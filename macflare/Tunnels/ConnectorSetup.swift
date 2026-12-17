//
//  ConnectorSetup.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import AppKit
import Security

struct LocalCredential: Codable {
    let AccountTag: String
    let TunnelID: String
    let TunnelSecret: String
}

@MainActor
enum ConnectorSetup {
    /// Check the identifier locally for preview. Only Cloudflare can authenticate the token.
    static func tunnelID(for token: String) throws -> String {
        struct Payload: Decodable {
            let a: String
            let t: UUID
            let s: Data
        }
        guard token.utf8.count < 16384, let data = Data(base64Encoded: token),
              let payload = try? JSONDecoder().decode(Payload.self, from: data),
              !payload.a.isEmpty, !payload.s.isEmpty else {
            throw TunnelProblem("Enter a connector token for a remotely managed tunnel.")
        }
        return payload.t.uuidString.lowercased()
    }

    static func createLocal(_ name: String, api: TunnelAPI) async throws -> NamedTunnel {
        let folder = TunnelFolders.managed
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw TunnelProblem.invalid }
        let secret = Data(bytes).base64EncodedString()
        let tunnel = try await api.create(name, secret: secret)
        let credential = LocalCredential(AccountTag: api.account, TunnelID: tunnel.id, TunnelSecret: secret)
        do {
            let file = folder.appending(path: tunnel.id + ".json")
            try JSONEncoder().encode(credential).write(to: file, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            var config = TunnelValue.emptyConfig
            config["credentials-file"] = .string(file.path)
            config["tunnel"] = .string(tunnel.id)
            let data = Data(TunnelYAML.encode(config).utf8)
            try data.write(to: folder.appending(path: tunnel.id + ".yml"), options: .withoutOverwriting)
        } catch {
            throw TunnelProblem("Cloudflare created the tunnel, but local setup failed. Refresh before retrying.")
        }
        return tunnel
    }

    /// The exported launch daemon runs as the original user. No credential or
    /// arbitrary shell command is included in the launchd property list.
    static func bootDefinition(_ file: TunnelFile, tool: URL, user: String, tokenFile: URL? = nil) throws -> Data {
        guard let uuid = UUID(uuidString: file.tunnel), user != "root", !user.isEmpty else { throw TunnelProblem.invalid }
        let label = "com.macflare.tunnel." + uuid.uuidString.lowercased()
        var arguments = [tool.path, "tunnel", "--no-autoupdate"]
        if let tokenFile {
            arguments += ["run", "--token-file", tokenFile.path]
        } else {
            arguments += ["--config", file.url.path, "run"]
        }
        let definition: [String: Any] = [
            "Label": label, "UserName": user, "RunAtLoad": true, "KeepAlive": true,
            "ThrottleInterval": 30,
            "ProgramArguments": arguments,
        ]
        return try PropertyListSerialization.data(fromPropertyList: definition, format: .xml, options: 0)
    }

    static func exportBoot(_ row: TunnelRow) throws -> String {
        guard UUID(uuidString: row.id) != nil else { throw TunnelProblem("Boot setup requires a tunnel UUID.") }
        let runner = ConnectorRunner.shared
        guard runner.loginItems[row.id] == nil, !runner.sessions.contains(where: { $0.id == row.id }) else {
            throw TunnelProblem("Select Manual and stop this Mac’s connector before configuring boot startup.")
        }
        let tokenURL: URL?
        let file: TunnelFile
        if let config = row.files.first {
            guard try TunnelFile.read(config.url) == config else { throw TunnelProblem.changed }
            file = config
            tokenURL = nil
        } else {
            let panel = NSOpenPanel()
            panel.message = "Select a private connector token file readable by your user before login. The login Keychain is unavailable at boot."
            panel.prompt = "Choose Token File"
            guard panel.runModal() == .OK, let url = panel.url else { throw CancellationError() }
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0,
                  (attributes[.size] as? Int ?? .max) < 16384,
                  let known = try runner.token(row.id), try String(contentsOf: url, encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines) == known else {
                throw TunnelProblem("Choose an owner-only token file that matches this tunnel.")
            }
            file = TunnelFile(url: url, tunnel: row.id, source: "")
            tokenURL = url
        }
        let choose = NSOpenPanel()
        choose.message = "Choose a standalone cloudflared executable for the system service."
        choose.prompt = "Choose cloudflared"
        guard choose.runModal() == .OK, let tool = choose.url, tool.lastPathComponent == "cloudflared",
              FileManager.default.isExecutableFile(atPath: tool.path) else { throw CancellationError() }
        let data = try bootDefinition(file, tool: tool, user: NSUserName(), tokenFile: tokenURL)
        let save = NSSavePanel()
        let label = "com.macflare.tunnel." + file.tunnel.lowercased()
        save.nameFieldStringValue = label + ".plist"
        guard save.runModal() == .OK, let url = save.url else { throw CancellationError() }
        try data.write(to: url, options: .atomic)
        let source = "'" + url.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let installed = "/Library/LaunchDaemons/\(label).plist"
        return """
        Review the exported file. To install a new service as an administrator, run:

        test ! -e \(installed) &&
        sudo install -o root -g wheel -m 644 \(source) \(installed) &&
        sudo launchctl bootstrap system \(installed)

        To stop it and disable automatic startup, unload it and then remove the installed plist:

        sudo launchctl bootout system/\(label) &&
        sudo mv \(installed) \(installed).disabled
        """
    }
}
