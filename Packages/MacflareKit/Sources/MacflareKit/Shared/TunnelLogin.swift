//
//  TunnelLogin.swift
//  MacflareKit
//
//  Created by Peter C. Allport on 12/18/26.
//

extension CommunityScene {
    /// Run the registered login agent without creating windows or restoring a Cloudflare session.
    public static func runTunnelsAtLogin() async {
        #if !MACFLARE_SWAPIFY
        guard ConnectorRunner.shared.available else { return }
        await ConnectorRunner.shared.runAtLogin()
        #endif
    }
}
