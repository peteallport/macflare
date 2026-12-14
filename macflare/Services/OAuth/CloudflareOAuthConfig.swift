//
//  CloudflareOAuthConfig.swift
//  macflare
//
//  Created by Peter C. Allport on 6/3/26.
//
//  Configuration for Cloudflare's public OAuth client flow.
//

import Foundation

/// Runtime configuration for the Cloudflare PKCE flow.
struct CloudflareOAuthConfig: Sendable {
    let clientID: String
    var authorizationEndpoint = URL(string: "https://dash.cloudflare.com/oauth2/auth")!
    var tokenEndpoint = URL(string: "https://dash.cloudflare.com/oauth2/token")!
    var revocationEndpoint = URL(string: "https://dash.cloudflare.com/oauth2/revoke")!
    var apiBaseURL = URL(string: "https://api.cloudflare.com/client/v4")!
    var redirectURI = "http://127.0.0.1:8976/oauth/callback"

    /// Self-managed clients use dot-delimited scopes; Wrangler's legacy colon scopes
    /// are not accepted. Request only account listing and refresh-token access.
    var scopes = ["account-settings.read", "offline_access"]

    var scopeString: String { scopes.joined(separator: " ") }
    var isConfigured: Bool { !clientID.isEmpty && !clientID.hasPrefix("$(") }

    static let resourceScopes = [
        "tag.read", "zone.read", "dns.read", "workers-scripts.read",
        "d1.read", "access-app.read", "access-service-token.read",
        "workers-kv-storage.read", "workers-r2-storage.read", "workers-routes.read",
        "queues.read", "pages.read", "workers-ai.read", "vectorize.read",
        "cloudflare-images.read", "stream.read", "cloudflare-tunnel.read",
        "load-balancers.read", "zone-settings.read", "account-rulesets.read",
        "access-groups.read", "access-policies.read", "access-identity-providers.read",
        "logs.read", "turnstile.read", "waiting-rooms.read", "hyperdrive.read",
    ]

    mutating func includeRegisteredReads(_ setting: String) {
        let requested = Set(setting.split(whereSeparator: \.isWhitespace).map(String.init))
        scopes += Self.resourceScopes.filter { requested.contains($0) && !scopes.contains($0) }
    }

    static let live = runtime(environment: ProcessInfo.processInfo.environment)

    /// Resolve the registration at launch so the same bundle can be used with different clients.
    static func runtime(environment: [String: String]) -> CloudflareOAuthConfig {
        let value = environment["CLOUDFLARE_CLIENT_ID"] ?? ""
        var config = CloudflareOAuthConfig(clientID: value.trimmingCharacters(in: .whitespacesAndNewlines))
        config.includeRegisteredReads(environment["CLOUDFLARE_RESOURCE_SCOPES"] ?? "")
        return config
    }
}
