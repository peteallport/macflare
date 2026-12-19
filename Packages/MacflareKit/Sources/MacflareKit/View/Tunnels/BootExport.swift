// Created by Peter C. Allport on 12/18/26.

import AppKit

extension ConnectorSetup {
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
