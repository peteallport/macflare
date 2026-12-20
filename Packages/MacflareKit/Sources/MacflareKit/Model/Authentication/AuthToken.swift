//
//  AuthToken.swift
//  macflare
//
//  Created by Peter C. Allport on 6/3/26.
//
//  OAuth token set returned by Cloudflare's token endpoint.
//

import Foundation

/// An OAuth token set returned by Cloudflare's token endpoint.
///
/// Conforms to `Codable` so it can be parsed from the token response and
/// persisted to the Keychain, and to `Hashable` per project model conventions.
struct AuthToken: Codable, Hashable, Sendable {
    let accessToken: String
    let refreshToken: String?
    let tokenType: String
    let scope: String?
    /// Absolute expiry time, derived from `expires_in` at decode time.
    let expiresAt: Date?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case tokenType = "token_type"
        case scope
        case expiresIn = "expires_in"
        case expiresAt
    }

    init(
        accessToken: String,
        refreshToken: String?,
        tokenType: String,
        scope: String?,
        expiresAt: Date?
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.scope = scope
        self.expiresAt = expiresAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken)
        tokenType = try container.decodeIfPresent(String.self, forKey: .tokenType) ?? "Bearer"
        scope = try container.decodeIfPresent(String.self, forKey: .scope)

        // Prefer a precomputed absolute expiry (when re-decoding from the
        // Keychain), otherwise derive it from the relative `expires_in` seconds
        // returned by the token endpoint.
        if let absolute = try container.decodeIfPresent(Date.self, forKey: .expiresAt) {
            expiresAt = absolute
        } else if let expiresIn = try container.decodeIfPresent(Double.self, forKey: .expiresIn) {
            let referenceDate = decoder.userInfo[.authTokenReferenceDate] as? Date ?? Date()
            expiresAt = referenceDate.addingTimeInterval(expiresIn)
        } else {
            expiresAt = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(accessToken, forKey: .accessToken)
        try container.encodeIfPresent(refreshToken, forKey: .refreshToken)
        try container.encode(tokenType, forKey: .tokenType)
        try container.encodeIfPresent(scope, forKey: .scope)
        try container.encodeIfPresent(expiresAt, forKey: .expiresAt)
    }

    var grantedScopes: Set<String>? {
        scope.map { Set($0.split(whereSeparator: \.isWhitespace).map(String.init)) }
    }

    /// These Cloudflare listing endpoints explicitly accept either permission.
    /// Keep the original scope string intact for storage and subsequent consent.
    var effectiveScopes: Set<String> {
        var result = grantedScopes ?? []
        if result.contains("argotunnel.write") { result.insert("argotunnel.read") }
        if result.contains("dns.write") { result.insert("dns.read") }
        return result
    }

    /// Whether the access token is expired (or about to expire within `leeway`).
    func isExpired(now: Date = Date(), leeway: TimeInterval = 60) -> Bool {
        guard !accessToken.isEmpty, let expiresAt else { return true }
        return now.addingTimeInterval(leeway) >= expiresAt
    }
}

/// Makes relative token expiration deterministic in networking tests.
extension CodingUserInfoKey {
    static let authTokenReferenceDate = CodingUserInfoKey(rawValue: "authTokenReferenceDate")!
}
