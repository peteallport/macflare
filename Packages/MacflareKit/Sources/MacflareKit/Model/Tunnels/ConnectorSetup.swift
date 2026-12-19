//
//  ConnectorSetup.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation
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
}
