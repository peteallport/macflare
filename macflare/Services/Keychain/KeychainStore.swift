//
//  KeychainStore.swift
//  macflare
//
//  Created by Peter C. Allport on 6/3/26.
//
//  Secure persistence for the OAuth token using the macOS Keychain.
//

import CryptoKit
import Foundation
import Security

/// Injectable storage keeps lifecycle tests away from the user's Keychain.
@MainActor
protocol AuthTokenStoring {
    func save(_ token: AuthToken) throws
    func load() throws -> AuthToken?
    func delete() throws
}

/// Minimal, secure persistence for the OAuth token using the macOS Keychain.
///
/// Tokens are sensitive, so they are never written to `UserDefaults` or logs. A
/// single generic-password item holds the JSON-encoded ``AuthToken``.
struct KeychainStore: AuthTokenStoring {
    enum KeychainError: Error, LocalizedError, Equatable {
        case unexpectedStatus(OSStatus)
        case invalidStoredData

        var errorDescription: String? {
            switch self {
            case .unexpectedStatus(let status):
                return "The saved Cloudflare session could not be accessed in Keychain (status \(status))."
            case .invalidStoredData:
                return "The saved Cloudflare session in Keychain is unreadable. Sign out to remove it, then sign in again."
            }
        }
    }

    /// Only the app's signed identifier may select a persistent access group.
    /// An ad hoc build has no such entitlement and keeps the session in memory.
    nonisolated static var signedApplicationID: String? {
        guard let task = SecTaskCreateFromSelf(nil) else { return nil }
        return SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil) as? String
    }

    let baseQuery: [String: Any]

    init?(
        clientID: String,
        bundleID: String? = Bundle.main.bundleIdentifier,
        applicationID: String? = KeychainStore.signedApplicationID
    ) {
        guard !clientID.isEmpty, !clientID.hasPrefix("$("),
              let bundleID, !bundleID.isEmpty,
              let applicationID, let separator = applicationID.firstIndex(of: "."),
              separator != applicationID.startIndex,
              applicationID[applicationID.index(after: separator)...] == bundleID else { return nil }

        // Keep registration IDs out of searchable Keychain metadata. Never
        // adopt legacy items or search other groups on read, update or delete.
        let account = Data(SHA256.hash(data: Data(clientID.utf8))).base64EncodedString()
        baseQuery = [
            kSecClass as String: kSecClassGenericPassword,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrAccessGroup as String: applicationID,
            kSecAttrService as String: bundleID + ".session",
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }

    /// Store only on this Mac, accessible while unlocked.
    func save(_ token: AuthToken) throws {
        let data = try JSONEncoder().encode(token)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        let status = SecItemCopyMatching(baseQuery as CFDictionary, nil)
        switch status {
        case errSecSuccess:
            let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw KeychainError.unexpectedStatus(updateStatus)
            }
        case errSecItemNotFound:
            var addQuery = baseQuery
            addQuery.merge(attributes) { _, new in new }
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.unexpectedStatus(addStatus)
            }
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Loads the persisted token, or `nil` if none is stored.
    func load() throws -> AuthToken? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { throw KeychainError.invalidStoredData }
            do {
                return try JSONDecoder().decode(AuthToken.self, from: data)
            } catch {
                throw KeychainError.invalidStoredData
            }
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Removes the persisted token (used on sign-out).
    func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}
