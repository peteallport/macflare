//
//  CloudflareOAuthConfig.swift
//  macflare
//
//  Created by Peter C. Allport on 6/3/26.
//
//  Configuration for Cloudflare's public OAuth client flow.
//

import Foundation

/// Keep individual operations narrow. Only sign-in and an explicit full upgrade select every feature.
struct CloudflareWriteAccess: Equatable {
    static let full = Self(tunnels: true, dns: true, tags: true)

    var tunnels = false
    var dns = false
    var tags = false

    var scopes: Set<String> {
        var result = Set<String>()
        if tunnels { result.formUnion(["argotunnel.read", "argotunnel.write"]) }
        if dns { result.formUnion(["zone.read", "dns.read", "dns.write"]) }
        if tags { result.formUnion(["tag.read", "tag.write"]) }
        return result
    }
}

enum CloudflareAccessRequest {
    case full
    case inventory
    case tags
    case tunnels(Set<String>)

    func scopes(registered: Set<String>) -> Set<String> {
        switch self {
        case .full: registered.union(CloudflareWriteAccess.full.scopes)
        case .inventory: registered
        case .tags: CloudflareWriteAccess(tags: true).scopes
        case let .tunnels(scopes): scopes.intersection(CloudflareWriteAccess(tunnels: true, dns: true).scopes)
        }
    }
}

/// Runtime configuration for the Cloudflare PKCE flow.
struct CloudflareOAuthConfig: Sendable {
    let clientID: String
    var authorizationEndpoint = URL(string: "https://dash.cloudflare.com/oauth2/auth")!
    var tokenEndpoint = URL(string: "https://dash.cloudflare.com/oauth2/token")!
    var revocationEndpoint = URL(string: "https://dash.cloudflare.com/oauth2/revoke")!
    var apiBaseURL = URL(string: "https://api.cloudflare.com/client/v4")!
    var redirectURI = "http://127.0.0.1:8976/oauth/callback"

    /// Self-managed clients use dot-delimited scopes; Wrangler's legacy colon scopes
    /// are not accepted. Add registered reads and selected writes to this baseline.
    static let baseScopes = ["account-settings.read", "offline_access"]
    var scopes = Self.baseScopes

    var isConfigured: Bool { !clientID.isEmpty && !clientID.hasPrefix("$(") }

    // Only request explicitly registered reads. Keep older valid grants available
    // to installations that already use them.
    static let resourceScopes = InventoryPermissions.reads.map(\.scope) + [
        "workers-scripts.read", "logs.read", "waiting-rooms.read", "ai.read", "challenge-widgets.read",
    ]

    mutating func includeRegisteredReads(_ setting: String) {
        let requested = Set(setting.split(whereSeparator: \.isWhitespace).map(String.init))
        scopes += Self.resourceScopes.filter { requested.contains($0) && !scopes.contains($0) }
    }

    private struct LocalRegistration: Decodable {
        let clientID: String
        let readScopes: [String]?
    }

    static let live: CloudflareOAuthConfig = {
        let environment = ProcessInfo.processInfo.environment
        guard environment["XCTestConfigurationFilePath"] == nil,
              environment["MACFLARE_UI_TESTING"] != "1" else { return runtime(environment: [:]) }
        let file = URL.applicationSupportDirectory.appending(path: "macflare/OAuth.local.json")
        return runtime(environment: environment, registrationFile: file)
    }()

    /// Resolve the registration at launch so the same bundle can be used with different clients.
    static func runtime(environment: [String: String], registrationFile: URL? = nil) -> CloudflareOAuthConfig {
        // Treat each registration and its scopes as a unit. An explicit scheme
        // override must never inherit the Dock client's scopes or session.
        if environment["CLOUDFLARE_CLIENT_ID"] == nil, let registrationFile,
           let data = try? Data(contentsOf: registrationFile),
           let local = try? JSONDecoder().decode(LocalRegistration.self, from: data) {
            return runtime(environment: [
                "CLOUDFLARE_CLIENT_ID": local.clientID,
                "CLOUDFLARE_RESOURCE_SCOPES": (local.readScopes ?? []).joined(separator: " "),
            ])
        }
        let value = environment["CLOUDFLARE_CLIENT_ID"] ?? ""
        var config = CloudflareOAuthConfig(clientID: value.trimmingCharacters(in: .whitespacesAndNewlines))
        config.includeRegisteredReads(environment["CLOUDFLARE_RESOURCE_SCOPES"] ?? "")
        return config
    }
}
