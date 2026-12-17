//
//  OAuthTests.swift
//  macflareTests
//
//  Created by Peter C. Allport on 6/3/26.
//
//  Tests for the Cloudflare OAuth (public client + PKCE) building blocks.
//

import Foundation
import Security
import Testing
@testable import MacflareKit

@MainActor
struct OAuthTests {
    @Test func dockRegistrationIsLocalAndIsolatedFromSchemeOverrides() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        func load(_ environment: [String: String] = [:]) -> CloudflareOAuthConfig {
            CloudflareOAuthConfig.runtime(environment: environment, registrationFile: file)
        }
        #expect(!load().isConfigured)
        try Data("invalid".utf8).write(to: file)
        #expect(!load().isConfigured)
        try Data(#"{"clientID":" test-dock ","readScopes":["dns.read","dns.write","dns.read"]}"#.utf8).write(to: file)
        #expect(load().clientID == "test-dock")
        #expect(load().scopes == ["account-settings.read", "offline_access", "dns.read"])
        #expect(load(["CLOUDFLARE_RESOURCE_SCOPES": "tag.read"]).scopes == load().scopes)
        let override = load(["CLOUDFLARE_CLIENT_ID": "another"])
        #expect(override.clientID == "another")
        #expect(override.scopes == ["account-settings.read", "offline_access"])
        #expect(!load(["CLOUDFLARE_CLIENT_ID": ""]).isConfigured)
    }

    @Test func clientConfigurationIsRuntimeOnly() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "CloudflareClientID") == nil)
        #expect(!CloudflareOAuthConfig.runtime(environment: [:]).isConfigured)
        #expect(!CloudflareOAuthConfig.runtime(environment: ["CLOUDFLARE_CLIENT_ID": "  "]).isConfigured)

        let config = CloudflareOAuthConfig.runtime(environment: [
            "CLOUDFLARE_CLIENT_ID": "  test-client  ",
            "CLOUDFLARE_RESOURCE_SCOPES": "dns.read dns.write dns.read queues.read invalid.read.write account-settings.read",
        ])
        #expect(config.clientID == "test-client")
        #expect(config.scopes == ["account-settings.read", "offline_access", "dns.read", "queues.read"])
    }

    @Test func selfManagedClientUsesCurrentScopesAndLoopbackRedirect() {
        let config = CloudflareOAuthConfig(clientID: "test-client")
        #expect(config.scopes == ["account-settings.read", "offline_access"])
        #expect(config.redirectURI == "http://127.0.0.1:8976/oauth/callback")
        #expect(config.isConfigured)
        #expect(!CloudflareOAuthConfig(clientID: "").isConfigured)
        #expect(!CloudflareOAuthConfig(clientID: "$(CLOUDFLARE_CLIENT_ID)").isConfigured)
    }

    @Test func loopbackCallbackAcceptsMatchingHostPathAndState() throws {
        let callback = try LoopbackOAuthCallback.parse(
            request: "GET /oauth/callback?code=test-code&state=expected HTTP/1.1\r\nHost: 127.0.0.1:8976\r\n\r\n",
            redirectURI: "http://127.0.0.1:8976/oauth/callback",
            expectedState: "expected"
        )
        #expect(callback.absoluteString == "http://127.0.0.1:8976/oauth/callback?code=test-code&state=expected")
    }

    @Test(arguments: [
        "GET /oauth/callback?code=test&state=wrong HTTP/1.1\r\nHost: 127.0.0.1:8976\r\n\r\n",
        "GET /oauth/callback?code=test&state=expected&state=expected HTTP/1.1\r\nHost: 127.0.0.1:8976\r\n\r\n",
        "GET /unexpected?code=test&state=expected HTTP/1.1\r\nHost: 127.0.0.1:8976\r\n\r\n",
        "GET /oauth/callback?code=test&state=expected HTTP/1.1\r\nHost: example.test\r\n\r\n",
        "GET /oauth/callback?code=test&state=expected HTTP/1.1\r\n\r\n",
        "GET /oauth/callback?code=test&state=expected HTTP/1.1\r\nHost: 127.0.0.1:8976\r\nHost: 127.0.0.1:8976\r\n\r\n",
        "POST /oauth/callback?code=test&state=expected HTTP/1.1\r\nHost: 127.0.0.1:8976\r\n\r\n",
        "GET http://example.test/oauth/callback?code=test&state=expected HTTP/1.1\r\nHost: 127.0.0.1:8976\r\n\r\n",
    ])
    func loopbackCallbackRejectsUnmatchedOrAmbiguousRequests(request: String) {
        #expect(throws: (any Error).self) {
            try LoopbackOAuthCallback.parse(
                request: request,
                redirectURI: "http://127.0.0.1:8976/oauth/callback",
                expectedState: "expected"
            )
        }
    }

    // MARK: - PKCE

    /// Known-answer test from RFC 7636 Appendix B.
    @Test func pkceChallengeMatchesRFC7636Vector() {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let challenge = PKCE.makeChallenge(for: verifier)
        #expect(challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func pkceGeneratesURLSafeChallenge() {
        let pkce = PKCE()
        #expect(!pkce.codeVerifier.isEmpty)
        #expect(pkce.method == "S256")
        #expect(!pkce.codeChallenge.contains("="))
        #expect(!pkce.codeChallenge.contains("+"))
        #expect(!pkce.codeChallenge.contains("/"))
        // The challenge must be reproducible from its verifier.
        #expect(PKCE.makeChallenge(for: pkce.codeVerifier) == pkce.codeChallenge)
    }

    @Test func pkceVerifiersAreUnique() {
        let first = PKCE()
        let second = PKCE()
        #expect(first.codeVerifier != second.codeVerifier)
    }

    // MARK: - AuthToken

    @Test func authTokenDecodesExpiresIntoAbsoluteDate() throws {
        let json = Data("""
        {"access_token":"abc","refresh_token":"def","token_type":"bearer","scope":"account-settings.read","expires_in":3600}
        """.utf8)
        let token = try JSONDecoder().decode(AuthToken.self, from: json)
        #expect(token.accessToken == "abc")
        #expect(token.refreshToken == "def")
        #expect(token.tokenType == "bearer")
        #expect(token.expiresAt != nil)
        #expect(!token.isExpired())
    }

    @Test func authTokenDefaultsTokenTypeWhenMissing() throws {
        let json = Data(#"{"access_token":"abc"}"#.utf8)
        let token = try JSONDecoder().decode(AuthToken.self, from: json)
        #expect(token.tokenType == "Bearer")
        #expect(token.refreshToken == nil)
        #expect(token.expiresAt == nil)
        // An OAuth token with unknown expiry must be refreshed before use.
        #expect(token.isExpired())
    }

    @Test func authTokenRoundTripsThroughCoding() throws {
        let original = AuthToken(
            accessToken: "a",
            refreshToken: "r",
            tokenType: "Bearer",
            scope: "account-settings.read",
            expiresAt: Date().addingTimeInterval(3600)
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AuthToken.self, from: data)
        #expect(decoded == original)
    }

    @Test func expiredTokenIsDetected() {
        let token = AuthToken(
            accessToken: "a",
            refreshToken: nil,
            tokenType: "Bearer",
            scope: nil,
            expiresAt: Date().addingTimeInterval(-10)
        )
        #expect(token.isExpired())
    }

    // MARK: - Keychain

    @Test func missingOrMismatchedIdentityDisablesPersistence() {
        let bundle = "org.example.community"
        let app = "TEST." + bundle
        #expect(KeychainStore(clientID: "client", bundleID: bundle, applicationID: nil) == nil)
        #expect(KeychainStore(clientID: "client", bundleID: nil, applicationID: app) == nil)
        #expect(KeychainStore(clientID: "client", bundleID: bundle, applicationID: "TEST.org.example.other") == nil)
        #expect(KeychainStore(clientID: "client", bundleID: bundle, applicationID: "." + bundle) == nil)
        #expect(KeychainStore(clientID: "", bundleID: bundle, applicationID: app) == nil)
        #expect(KeychainStore(clientID: "$(CLIENT_ID)", bundleID: bundle, applicationID: app) == nil)
    }

    @Test func keychainQueriesRequireBothAppAndRegistration() throws {
        func query(_ bundle: String, team: String = "TEST", client: String = "test-client") throws -> [String: Any] {
            let app = team + "." + bundle
            let store = try #require(KeychainStore(clientID: client, bundleID: bundle, applicationID: app))
            let query = store.baseQuery
            #expect(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
            #expect(query[kSecAttrSynchronizable as String] as? Bool == false)
            #expect(query[kSecAttrAccessGroup as String] as? String == app)
            #expect(query[kSecAttrService as String] as? String == bundle + ".session")
            let account = try #require(query[kSecAttrAccount as String] as? String)
            #expect(!account.isEmpty && !account.contains(client))
            return query
        }

        let bundle = "org.example.community"
        let first = try query(bundle)
        let otherBuild = try query("org.example.development")
        let otherTeam = try query(bundle, team: "OTHER")
        let otherClient = try query(bundle, client: "second-client")
        let repeated = try query(bundle)
        let account = kSecAttrAccount as String
        #expect(first[account] as? String == repeated[account] as? String)
        #expect(first[account] as? String != otherClient[account] as? String)
        #expect(first[kSecAttrService as String] as? String != otherBuild[kSecAttrService as String] as? String)
        #expect(first[kSecAttrAccessGroup as String] as? String != otherTeam[kSecAttrAccessGroup as String] as? String)
    }

    @Test(.enabled(if: KeychainStore.signedApplicationID != nil, "Requires a provisioned test host"))
    func signedKeychainIsolatesRegistrations() throws {
        let first = try #require(KeychainStore(clientID: UUID().uuidString))
        let second = try #require(KeychainStore(clientID: UUID().uuidString))
        defer {
            try? first.delete()
            try? second.delete()
        }
        func token(_ name: String) -> AuthToken {
            AuthToken(accessToken: name, refreshToken: nil, tokenType: "Bearer", scope: nil,
                      expiresAt: Date(timeIntervalSince1970: 2_000_000_000))
        }

        try first.save(token("first"))
        #expect(try second.load() == nil)
        try second.save(token("second"))
        try first.save(token("rotated"))
        #expect(try first.load() == token("rotated"))
        #expect(try second.load() == token("second"))
        try first.delete()
        #expect(try first.load() == nil)
        #expect(try second.load() == token("second"))
    }
}
