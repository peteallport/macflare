//
//  CloudflareAuthManagerTests.swift
//  macflareTests
//
//  Created by Peter C. Allport on 10/16/26.
//

import Foundation
import os
import Testing
@testable import MacflareKit

/// This suite exercises actual URLSession request building and response handling
/// offline. Serialization isolates the URLProtocol registration; the credential
/// store and clock are per-test fakes.
@Suite(.serialized)
@MainActor
struct CloudflareAuthManagerTests {
    private static let instant = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func missingRuntimeClientSkipsSavedSessions() async {
        let store = OAuthMemoryStore(token: nil)
        let manager = CloudflareAuthManager(keychain: store, configuration: .runtime(environment: [:]))
        #expect(!manager.hasRegistration)
        await manager.restore()
        #expect(manager.state == .signedOut)
        #expect(store.loadCount == 0)
        await manager.signIn()
        #expect(manager.state == .failed(OAuthError.notConfigured.localizedDescription))
    }

    private func makeFixture(
        token: AuthToken? = nil,
        responses: [OAuthStubResponse] = [],
        registeredReads: [String] = [],
        useDefaultStore: Bool = false,
        authorizer: OAuthTestAuthorizer? = nil
    ) -> OAuthFixture {
        let authorizer = authorizer ?? OAuthTestAuthorizer()
        let server = OAuthTestServer(responses: responses)
        OAuthStubProtocol.server = server
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [OAuthStubProtocol.self]
        let session = URLSession(configuration: sessionConfiguration)
        let store = OAuthMemoryStore(token: token)
        let clock = OAuthTestClock(now: Self.instant)
        let configuration = CloudflareOAuthConfig(
            clientID: "test-client",
            authorizationEndpoint: URL(string: "https://oauth.example.test/auth")!,
            tokenEndpoint: URL(string: "https://oauth.example.test/token")!,
            revocationEndpoint: URL(string: "https://oauth.example.test/revoke")!,
            apiBaseURL: URL(string: "https://api.example.test/client/v4")!,
            redirectURI: "macflare://oauth-callback",
            scopes: CloudflareOAuthConfig.baseScopes + registeredReads
        )
        let manager = CloudflareAuthManager(
            authorizer: authorizer,
            keychain: useDefaultStore ? nil : store,
            urlSession: session,
            configuration: configuration,
            now: { clock.now }
        )
        return OAuthFixture(manager: manager, store: store, server: server,
                            authorizer: authorizer, clock: clock, session: session)
    }

    private func token(
        access: String = "old-access",
        refresh: String? = "old-refresh",
        expired: Bool = false
    ) -> AuthToken {
        AuthToken(accessToken: access, refreshToken: refresh, tokenType: "Bearer",
                  scope: "account-settings.read offline_access",
                  expiresAt: Self.instant.addingTimeInterval(expired ? -1 : 3_600))
    }

    @Test(.enabled(if: KeychainStore.signedApplicationID == nil, "Requires an ad hoc test host"))
    func adHocSignInLastsOnlyForThisSession() async throws {
        let fixture = makeFixture(responses: [.refreshed, .accounts], useDefaultStore: true)
        await fixture.manager.signIn()
        #expect(fixture.manager.state == .signedIn)
        #expect(try await fixture.manager.validAccessToken() == "new-access")
        #expect(fixture.manager.sessionNotice != nil)
        let reopened = makeFixture(useDefaultStore: true)
        await reopened.manager.restore()
        #expect(reopened.manager.state == .signedOut)
        #expect(await reopened.server.requests.isEmpty)
    }

    @Test func signInExchangesPKCECodeAndLoadsAccounts() async throws {
        let fixture = makeFixture(responses: [.refreshed, .accounts])
        await fixture.manager.signIn()

        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.manager.accounts.map(\.id) == ["account-one", "account-two"])
        #expect(fixture.store.token?.accessToken == "new-access")
        #expect(fixture.store.token?.expiresAt == Self.instant.addingTimeInterval(3_600))
        let requests = await fixture.server.requests
        #expect(requests.count == 2)
        let exchange = try #require(requests.first)
        #expect(exchange.httpMethod == "POST")
        #expect(exchange.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        let form = try decodeForm(exchange)
        #expect(form["grant_type"] == "authorization_code")
        #expect(form["code"] == "code+with&reserved=characters")
        #expect(form["client_id"] == "test-client")
        #expect(form["redirect_uri"] == "macflare://oauth-callback")
        #expect(form["client_secret"] == nil)

        let authURL = try #require(fixture.authorizer.authorizationURL)
        let query = try #require(URLComponents(url: authURL, resolvingAgainstBaseURL: false)?.queryItems)
        let verifier = try #require(form["code_verifier"])
        #expect(query.first { $0.name == "code_challenge" }?.value == PKCE.makeChallenge(for: verifier))
        #expect(query.first { $0.name == "code_challenge_method" }?.value == "S256")
        #expect(query.first { $0.name == "response_type" }?.value == "code")
        let scopes = try #require(query.first { $0.name == "scope" }?.value)
        #expect(scopes == "account-settings.read offline_access argotunnel.read argotunnel.write dns.read dns.write tag.read tag.write zone.read")
        #expect(fixture.authorizer.callbackScheme == "macflare")
        #expect(requests.last?.url?.path == "/client/v4/accounts")
        #expect(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer new-access")
    }

    @Test(arguments: [OAuthTestAuthorizer.Callback.wrongState, .wrongRedirect, .missingCode, .duplicateState])
    private func rejectsInvalidCallbackBeforeTokenExchange(callback: OAuthTestAuthorizer.Callback) async {
        let authorizer = OAuthTestAuthorizer()
        authorizer.callback = callback
        let fixture = makeFixture(authorizer: authorizer)
        await fixture.manager.signIn()

        #expect(!fixture.manager.state.isSignedIn)
        #expect(fixture.manager.state.failureMessage != nil)
        #expect(fixture.store.token == nil)
        #expect(await fixture.server.requests.isEmpty)
    }

    @Test func updatingAccessValidatesTheSelectedAccountBeforeReplacingCredentials() async throws {
        let different = OAuthStubResponse.accountsPage(ids: ["other"], resultInfo: #"{"total_count":1}"#)
        let fixture = makeFixture(token: token(), responses: [.accounts, .fullGrant, different, .fullGrant, .accounts])
        await fixture.manager.restore()
        await fixture.manager.updateAccess(account: "account-one", request: .full)
        #expect(fixture.manager.accessRevision == 0)
        #expect(fixture.manager.accountError?.contains("selected account") == true)
        #expect(fixture.store.token == token())
        await fixture.manager.updateAccess(account: "account-one", request: .full)
        #expect(fixture.manager.accessRevision == 1)
        #expect(fixture.store.token?.accessToken == "new-access")
        #expect(fixture.manager.state == .signedIn)
    }

    @Test func cancellingAccessUpdatePreservesSession() async throws {
        let authorizer = OAuthTestAuthorizer()
        authorizer.callback = .cancelled
        let fixture = makeFixture(token: token(), responses: [.accounts], authorizer: authorizer)
        await fixture.manager.restore()
        await fixture.manager.updateAccess(account: "account-one", request: .full)
        #expect(fixture.store.token == token())
        #expect(fixture.manager.accounts.count == 2)
        #expect(fixture.manager.state == .signedIn)
        #expect(!fixture.manager.updatingAccess)
    }

    @Test func cancellingSignInLeavesNoSession() async {
        let authorizer = OAuthTestAuthorizer()
        authorizer.callback = .cancelled
        let fixture = makeFixture(authorizer: authorizer)
        await fixture.manager.signIn()
        #expect(fixture.manager.state == .signedOut)
        #expect(fixture.store.token == nil)
        #expect(await fixture.server.requests.isEmpty)
    }

    @Test func restoresValidSessionAndLoadsAccountsWithoutRefresh() async {
        let fixture = makeFixture(token: token(), responses: [.accounts])
        await fixture.manager.restore()
        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.manager.accounts.count == 2)
        #expect(fixture.store.saveCount == 0)
        let requests = await fixture.server.requests
        #expect(requests.count == 1)
        #expect(requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer old-access")
    }

    @Test func automaticRestoreReadsSavedSessionOnlyOncePerAppLifetime() async {
        let fixture = makeFixture()
        await fixture.manager.restore()
        await fixture.manager.restore()
        #expect(fixture.manager.state == .signedOut)
        #expect(fixture.store.loadCount == 1)
        #expect(await fixture.server.requests.isEmpty)
    }

    @Test func expiredRestoreRefreshesBeforeLoadingAccounts() async throws {
        let fixture = makeFixture(token: token(expired: true), responses: [.refreshed, .accounts])
        await fixture.manager.restore()
        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.store.token?.refreshToken == "new-refresh")
        #expect(fixture.manager.accounts.count == 2)
        let requests = await fixture.server.requests
        #expect(requests.count == 2)
        let form = try decodeForm(try #require(requests.first))
        #expect(form["grant_type"] == "refresh_token")
        #expect(form["refresh_token"] == "old-refresh")
        #expect(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer new-access")
    }

    @Test func explicitRefreshActionRotatesUsableTokenAndReloadsAccounts() async throws {
        let fixture = makeFixture(token: token(), responses: [.accounts, .refreshed, .accounts])
        await fixture.manager.restore()
        await fixture.manager.loadAccounts(forceRefresh: true)

        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.manager.accounts.count == 2)
        #expect(!fixture.manager.isLoadingAccounts)
        #expect(fixture.manager.accountError == nil)
        #expect(fixture.store.token?.refreshToken == "new-refresh")
        let requests = await fixture.server.requests
        #expect(requests.count == 3)
        let refreshRequest = try #require(requests.first { $0.url?.path == "/token" })
        let form = try decodeForm(refreshRequest)
        #expect(form["grant_type"] == "refresh_token")
        #expect(form["refresh_token"] == "old-refresh")
        #expect(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer new-access")
    }

    @Test func refreshRetainsPreviousRefreshTokenWhenResponseOmitsRotation() async {
        let response = OAuthStubResponse(status: 200, body: #"{"access_token":"new-access","expires_in":3600}"#)
        let fixture = makeFixture(token: token(expired: true), responses: [response, .accounts])
        await fixture.manager.restore()
        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.store.token?.refreshToken == "old-refresh")
    }

    @Test func expiredTokenWithoutRefreshCannotReachAccounts() async {
        let fixture = makeFixture(token: token(refresh: nil, expired: true))
        await fixture.manager.restore()
        #expect(fixture.manager.state == .expired(OAuthError.sessionExpired.localizedDescription))
        #expect(!fixture.manager.canRetrySession)
        #expect(fixture.store.token == nil)
        #expect(fixture.manager.accounts.isEmpty)
        #expect(await fixture.server.requests.isEmpty)
    }

    @Test func invalidGrantExpiresAndDeletesStoredSession() async {
        let fixture = makeFixture(token: token(expired: true), responses: [.invalidGrant])
        await fixture.manager.restore()
        #expect(fixture.manager.state == .expired(OAuthError.sessionExpired.localizedDescription))
        #expect(!fixture.manager.canRetrySession)
        #expect(fixture.store.token == nil)
        #expect(fixture.store.deleteCount == 1)
        #expect(fixture.manager.accounts.isEmpty)
        #expect(await fixture.server.requests.count == 1)
    }

    @Test func transientRefreshFailurePreservesCredentialsAndAllowsRetry() async {
        let offline = OAuthStubResponse(status: 0, body: "", error: URLError(.notConnectedToInternet))
        let original = token(expired: true)
        let fixture = makeFixture(token: original, responses: [offline, .refreshed, .accounts])
        await fixture.manager.restore()
        #expect(!fixture.manager.state.isSignedIn)
        #expect(fixture.manager.canRetrySession)
        #expect(fixture.store.token == original)
        #expect(fixture.store.deleteCount == 0)

        await fixture.manager.retry()
        #expect(fixture.manager.state == .signedIn)
        #expect(!fixture.manager.canRetrySession)
        #expect(fixture.manager.accounts.count == 2)
        #expect(fixture.store.token?.accessToken == "new-access")
        #expect(await fixture.server.requests.count == 3)
    }

    @Test func concurrentExpiredRequestsShareOneRefresh() async throws {
        let gate = OAuthTestGate()
        var refresh = OAuthStubResponse.refreshed
        refresh.gate = gate
        let fixture = makeFixture(token: token(), responses: [.accounts, refresh])
        await fixture.manager.restore()
        fixture.clock.now = Self.instant.addingTimeInterval(4_000)

        let first = Task { try await fixture.manager.validAccessToken() }
        await gate.waitUntilEntered()
        // Start the second caller in a main-actor task. It runs through the
        // manager's first suspension before this continuation can resume.
        var second: Task<String, Error>?
        await withCheckedContinuation { started in
            second = Task { @MainActor in
                started.resume()
                return try await fixture.manager.validAccessToken()
            }
        }
        await gate.open()

        #expect(try await first.value == "new-access")
        let secondTask = try #require(second)
        #expect(try await secondTask.value == "new-access")
        let requests = await fixture.server.requests
        #expect(requests.filter { $0.url?.path == "/token" }.count == 1)
        #expect(fixture.store.saveCount == 1)
    }

    @Test func unauthorizedAccountsRefreshOnceAndRetryWithNewBearer() async {
        let fixture = makeFixture(token: token(), responses: [.unauthorized, .refreshed, .accounts])
        await fixture.manager.restore()
        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.manager.accounts.count == 2)
        let requests = await fixture.server.requests
        #expect(requests.count == 3)
        #expect(requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer old-access")
        #expect(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer new-access")
    }

    @Test func cloudflareInvalidToken403RefreshesOnceAndRetries() async {
        let fixture = makeFixture(token: token(), responses: [.invalidBearer, .refreshed, .accounts])
        await fixture.manager.restore()
        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.manager.accounts.count == 2)
        let requests = await fixture.server.requests
        #expect(requests.count == 3)
        #expect(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer new-access")
    }

    @Test func repeatedCloudflareInvalidToken403ExpiresSession() async {
        let fixture = makeFixture(token: token(), responses: [.invalidBearer, .refreshed, .invalidBearer])
        await fixture.manager.restore()
        #expect(fixture.manager.state == .expired(OAuthError.sessionExpired.localizedDescription))
        #expect(fixture.store.token == nil)
        #expect(await fixture.server.requests.count == 3)
    }

    @Test func secondUnauthorizedResponseExpiresSessionWithoutRefreshLoop() async {
        let fixture = makeFixture(token: token(), responses: [.unauthorized, .refreshed, .unauthorized])
        await fixture.manager.restore()
        #expect(fixture.manager.state == .expired(OAuthError.sessionExpired.localizedDescription))
        #expect(fixture.manager.accounts.isEmpty)
        #expect(fixture.store.token == nil)
        #expect(await fixture.server.requests.count == 3)
    }

    @Test func forbiddenAccountsPreservesSessionAndDoesNotRefresh() async {
        let forbidden = OAuthStubResponse(status: 403, body: #"{"success":false,"errors":[{"code":1001,"message":"Missing account permission"}]}"#)
        let original = token()
        let fixture = makeFixture(token: original, responses: [forbidden])
        await fixture.manager.restore()
        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.manager.accountError?.contains("Account Settings Read (account-settings.read)") == true)
        #expect(fixture.store.token == original)
        #expect(fixture.store.deleteCount == 0)
        #expect(fixture.store.saveCount == 0)
        #expect(await fixture.server.requests.count == 1)
    }

    @Test func cloudflare9109ResourcePermissionErrorPreservesSession() async {
        let forbidden = OAuthStubResponse(status: 403, body: #"{"success":false,"errors":[{"code":9109,"message":"Unauthorized to access requested resource"}]}"#)
        let original = token()
        let fixture = makeFixture(token: original, responses: [forbidden])
        await fixture.manager.restore()
        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.manager.accountError != nil)
        #expect(fixture.store.token == original)
        #expect(fixture.store.saveCount == 0)
        #expect(fixture.store.deleteCount == 0)
        #expect(await fixture.server.requests.count == 1)
    }

    @Test func cancelledInitialRestoreLeavesRetryableState() async {
        let cancelled = OAuthStubResponse(status: 0, body: "", error: URLError(.cancelled))
        let original = token()
        let fixture = makeFixture(token: original, responses: [cancelled, .accounts])
        await fixture.manager.restore()
        #expect(!fixture.manager.state.isAuthenticating)
        #expect(fixture.manager.canRetrySession)
        #expect(fixture.store.token == original)
        await fixture.manager.retry()
        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.manager.accounts.count == 2)
    }

    @Test func failedAccountEnvelopeCannotAppearAsLoadedAccounts() async {
        let failed = OAuthStubResponse(status: 200, body: #"{"success":false,"result":[],"errors":[{"code":10000,"message":"Account lookup failed"}]}"#)
        let fixture = makeFixture(token: token(), responses: [failed])
        await fixture.manager.restore()
        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.manager.accountError != nil)
        #expect(fixture.manager.accounts.isEmpty)
    }

    @Test(arguments: [0, 1, 50, 51, 100])
    private func accountLoadingIncludesEveryPage(accountCount: Int) async {
        let responses = stride(from: 0, to: max(accountCount, 1), by: 50).map { offset in
            let ids = (offset ..< min(offset + 50, accountCount)).map { "account-\($0)" }
            return OAuthStubResponse.accountsPage(
                ids: ids,
                resultInfo: #"{"count":\#(ids.count),"page":\#(offset / 50 + 1),"per_page":50,"total_count":\#(accountCount)}"#
            )
        }
        let fixture = makeFixture(token: token(), responses: responses)
        await fixture.manager.restore()
        #expect(fixture.manager.accounts.map(\.id) == (0 ..< accountCount).map { "account-\($0)" })
        #expect(fixture.manager.accountError == nil)
        let requests = await fixture.server.requests
        let pages = requests.map {
            URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "page" }?.value
        }
        #expect(pages == (1 ... responses.count).map(String.init))
    }

    @Test(arguments: [nil, #"{"count":1,"per_page":50}"#] as [String?])
    private func missingPaginationTotalContinuesUntilEmptyPage(resultInfo: String?) async {
        let first = OAuthStubResponse.accountsPage(ids: ["first"], resultInfo: resultInfo)
        let second = OAuthStubResponse.accountsPage(ids: ["second"], resultInfo: resultInfo)
        let empty = OAuthStubResponse.accountsPage(ids: [])
        let fixture = makeFixture(token: token(), responses: [first, second, empty])
        await fixture.manager.restore()
        #expect(fixture.manager.accounts.map(\.id) == ["first", "second"])
        #expect(fixture.manager.accountError == nil)
        let requests = await fixture.server.requests
        let pages = requests.map {
            URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "page" }?.value
        }
        #expect(pages == ["1", "2", "3"])
    }

    @Test(arguments: [
        #"{"page":1,"total_count":2}"#,
        #"{"page":2,"total_count":-1}"#,
    ])
    private func malformedPaginationDoesNotPublishPartialAccounts(resultInfo: String) async {
        let first = OAuthStubResponse.accountsPage(ids: ["first"], resultInfo: #"{"page":1,"total_count":2}"#)
        let second = OAuthStubResponse.accountsPage(ids: ["second"], resultInfo: resultInfo)
        let original = token()
        let fixture = makeFixture(token: original, responses: [first, second])
        await fixture.manager.restore()
        #expect(fixture.manager.accounts.isEmpty)
        #expect(fixture.manager.accountError == CloudflareAPIError.invalidResponse.localizedDescription)
        #expect(fixture.store.token == original)
        #expect(await fixture.server.requests.count == 2)
    }

    @Test func emptyPageBeforeTotalDoesNotPublishPartialAccounts() async {
        let first = OAuthStubResponse.accountsPage(ids: ["first"], resultInfo: #"{"page":1,"total_count":2}"#)
        let empty = OAuthStubResponse.accountsPage(ids: [], resultInfo: #"{"page":2,"total_count":2}"#)
        let fixture = makeFixture(token: token(), responses: [first, empty])
        await fixture.manager.restore()
        #expect(fixture.manager.accounts.isEmpty)
        #expect(fixture.manager.accountError == CloudflareAPIError.invalidResponse.localizedDescription)
        #expect(await fixture.server.requests.count == 2)
    }

    @Test(arguments: [false, true])
    private func missingLaterTotalPreservesAdvertisedAccountCount(emptyLastPage: Bool) async {
        let firstIDs = (0 ..< 50).map { "account-\($0)" }
        let first = OAuthStubResponse.accountsPage(
            ids: firstIDs, resultInfo: #"{"count":50,"page":1,"per_page":50,"total_count":51}"#
        )
        let lastIDs = emptyLastPage ? [] : ["account-50"]
        let second = OAuthStubResponse.accountsPage(ids: lastIDs, resultInfo: #"{"page":2}"#)
        let fixture = makeFixture(token: token(), responses: [first, second])
        await fixture.manager.restore()
        if emptyLastPage {
            #expect(fixture.manager.accounts.isEmpty)
            #expect(fixture.manager.accountError == CloudflareAPIError.invalidResponse.localizedDescription)
        } else {
            #expect(fixture.manager.accounts.map(\.id) == firstIDs + lastIDs)
            #expect(fixture.manager.accountError == nil)
        }
        #expect(await fixture.server.requests.count == 2)
    }

    @Test func laterPageFailurePreservesPreviouslyLoadedAccounts() async {
        let first = OAuthStubResponse.accountsPage(ids: ["new-first"], resultInfo: #"{"page":1,"total_count":2}"#)
        let unavailable = OAuthStubResponse(status: 503, body: "")
        let fixture = makeFixture(token: token(), responses: [.accounts, first, unavailable])
        await fixture.manager.restore()
        await fixture.manager.loadAccounts()
        #expect(fixture.manager.accounts.map(\.id) == ["account-one", "account-two"])
        #expect(fixture.manager.accountError == CloudflareAPIError.httpStatus(503).localizedDescription)
        #expect(fixture.manager.state == .signedIn)
        #expect(await fixture.server.requests.count == 3)
    }

    @Test func productDenialAfterSignInKeepsSessionAndContinuesInventory() async throws {
        let denied = OAuthStubResponse(status: 403, body: #"{"success":false,"errors":[]}"#)
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[]}"#)
        let workers = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"w","name":"router"}]}"#)
        let fixture = makeFixture(responses: [
            .refreshed, .accounts, denied, empty, workers, .unauthorized, .accounts, empty, empty, empty,
        ])
        await fixture.manager.signIn()
        let result = try await fixture.manager.makeAPIClient().inventory(account: "account-one")
        #expect(result.issues == ["Tags: access denied", "D1 Database: access denied"])
        #expect(result.resources.map(\.name) == ["router"])
        #expect(result.resources.first?.tags == nil)
        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.store.token != nil)
        #expect(fixture.store.deleteCount == 0)
        let requests = await fixture.server.requests
        #expect(requests.filter { $0.url?.path == "/token" }.count == 1)
        #expect(requests.filter { $0.url?.path == "/client/v4/accounts" }.count == 2)
        #expect(requests.last?.url?.path.hasSuffix("/access/service_tokens") == true)
    }

    @Test func inventoryExpiresOnlyAfterAccountRejectionSurvivesRefresh() async {
        let fixture = makeFixture(token: token(), responses: [
            .accounts, .unauthorized, .unauthorized, .refreshed, .unauthorized, .unauthorized,
        ])
        await fixture.manager.restore()
        await #expect(throws: CloudflareAPIError.unauthorized) {
            try await fixture.manager.makeAPIClient().inventory(account: "account-one")
        }
        #expect(fixture.manager.state == .expired(OAuthError.sessionExpired.localizedDescription))
        #expect(fixture.store.deleteCount == 1)
        #expect(await fixture.server.requests.count == 6)
    }

    @Test func inventoryRefreshesRejectedBearerAndKeepsDeniedTagsUnknown() async throws {
        let denied = OAuthStubResponse(status: 403, body: #"{"success":false,"errors":[]}"#)
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[]}"#)
        let workers = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"w","name":"router"}]}"#)
        let fixture = makeFixture(token: token(), responses: [
            .accounts, .unauthorized, .unauthorized, .refreshed, denied, empty, workers, empty, empty, empty, empty,
        ])
        await fixture.manager.restore()
        let client = fixture.manager.makeAPIClient()
        let result = try await client.inventory(account: "account-one")
        #expect(result.issues == ["Tags: access denied"])
        #expect(result.resources.count == 1)
        #expect(result.resources.first?.tags == nil)
        let requests = await fixture.server.requests
        let tags = requests.filter { $0.url?.path == "/client/v4/accounts/account-one/tags/resources" }
        #expect(tags.count == 2)
        #expect(tags.last?.value(forHTTPHeaderField: "Authorization") == "Bearer new-access")
        #expect(requests.filter { $0.url?.host == "api.example.test" }.allSatisfy { $0.httpMethod == "GET" })
        #expect(fixture.manager.state == .signedIn)
    }

    @Test func signOutClearsAccountsAndRevokesRefreshToken() async throws {
        let fixture = makeFixture(token: token(), responses: [.accounts, .init(status: 200, body: "")])
        await fixture.manager.restore()
        await fixture.manager.signOut()
        #expect(fixture.manager.state == .signedOut)
        #expect(fixture.manager.accounts.isEmpty)
        #expect(fixture.store.token == nil)
        let requests = await fixture.server.requests
        let revocation = try #require(requests.last)
        #expect(revocation.httpMethod == "POST")
        #expect(revocation.url?.path == "/revoke")
        let form = try decodeForm(revocation)
        #expect(form["token"] == "old-refresh")
        #expect(form["token_type_hint"] == "refresh_token")
        #expect(form["client_id"] == "test-client")
        await #expect(throws: (any Error).self) { try await fixture.manager.validAccessToken() }
    }

    @Test func revocationFailureLeavesSessionSignedOutWithNotice() async {
        let fixture = makeFixture(token: token(), responses: [.accounts, .init(status: 503, body: "")])
        await fixture.manager.restore()
        await fixture.manager.signOut()
        #expect(fixture.manager.state == .signedOut)
        #expect(fixture.manager.accounts.isEmpty)
        #expect(fixture.store.token == nil)
        #expect(fixture.manager.sessionNotice != nil)
    }

    @Test func signOutWhileBrowserIsOpenCannotResurrectSession() async {
        let gate = OAuthTestGate()
        let authorizer = OAuthTestAuthorizer()
        authorizer.gate = gate
        let fixture = makeFixture(authorizer: authorizer)
        let signIn = Task { await fixture.manager.signIn() }
        await gate.waitUntilEntered()
        #expect(fixture.manager.state.isAuthenticating)
        await fixture.manager.signOut()
        await gate.open()
        await signIn.value
        #expect(fixture.manager.state == .signedOut)
        #expect(fixture.store.token == nil)
        #expect(fixture.store.saveCount == 0)
        #expect(await fixture.server.requests.isEmpty)
    }

    @Test func signOutWhileAccountsLoadCannotRestoreOldAccounts() async {
        let gate = OAuthTestGate()
        var response = OAuthStubResponse.accounts
        response.gate = gate
        let fixture = makeFixture(token: token(refresh: nil), responses: [response])
        let restore = Task { await fixture.manager.restore() }
        await gate.waitUntilEntered()
        await fixture.manager.signOut()
        await gate.open()
        await restore.value
        #expect(fixture.manager.state == .signedOut)
        #expect(fixture.manager.accounts.isEmpty)
        #expect(!fixture.manager.isLoadingAccounts)
        #expect(fixture.store.token == nil)
    }

    @Test func storageReadFailureIsVisibleAndRetryable() async {
        let fixture = makeFixture(token: token(), responses: [.accounts])
        fixture.store.loadError = OAuthTestError.storageUnavailable
        await fixture.manager.restore()
        #expect(!fixture.manager.state.isSignedIn)
        #expect(fixture.manager.state.failureMessage != nil)
        #expect(fixture.manager.canRetrySession)
        #expect(await fixture.server.requests.isEmpty)

        fixture.store.loadError = nil
        await fixture.manager.retry()
        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.manager.accounts.count == 2)
    }

    @Test func storageWriteFailureDoesNotPublishSignedInSession() async {
        let fixture = makeFixture(responses: [.refreshed])
        fixture.store.saveError = OAuthTestError.storageUnavailable
        await fixture.manager.signIn()
        #expect(!fixture.manager.state.isSignedIn)
        #expect(fixture.manager.state.failureMessage != nil)
        #expect(fixture.store.token == nil)
        #expect(fixture.manager.accounts.isEmpty)
        #expect(await fixture.server.requests.count == 1)
    }

    @Test func refreshedCredentialsSurviveWriteFailureAndPersistOnRetry() async {
        let original = token(expired: true)
        let fixture = makeFixture(token: original, responses: [.refreshed, .accounts, .accounts])
        fixture.store.saveError = OAuthTestError.storageUnavailable
        await fixture.manager.restore()
        #expect(fixture.manager.state == .signedIn)
        #expect(fixture.manager.sessionNotice != nil)
        #expect(fixture.store.token == original)

        fixture.store.saveError = nil
        await fixture.manager.retry()
        #expect(fixture.store.token?.accessToken == "new-access")
        #expect(fixture.store.token?.refreshToken == "new-refresh")
        #expect(fixture.manager.sessionNotice == nil)
        let requests = await fixture.server.requests
        #expect(requests.filter { $0.url?.path == "/token" }.count == 1)
        #expect(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer new-access")
    }

    @Test func storageDeleteFailureStillSignsOutAndReportsPersistenceProblem() async {
        let fixture = makeFixture(token: token(refresh: nil), responses: [.accounts])
        await fixture.manager.restore()
        fixture.store.deleteError = OAuthTestError.storageUnavailable
        await fixture.manager.signOut()
        #expect(fixture.manager.state == .signedOut)
        #expect(fixture.manager.accounts.isEmpty)
        #expect(fixture.manager.sessionNotice != nil)
        #expect(fixture.manager.canRetrySignOut)
        await #expect(throws: (any Error).self) { try await fixture.manager.validAccessToken() }

        // A view's .task may run again after navigation. It must not undo the
        // user's explicit sign-out by restoring a token that failed deletion.
        await fixture.manager.restore()
        #expect(fixture.manager.state == .signedOut)
        #expect(fixture.store.loadCount == 1)

        fixture.store.deleteError = nil
        await fixture.manager.signOut()
        #expect(fixture.manager.state == .signedOut)
        #expect(fixture.store.token == nil)
        #expect(!fixture.manager.canRetrySignOut)
        #expect(fixture.manager.sessionNotice == nil)
        #expect(fixture.store.deleteCount == 2)
    }

    @Test func tunnelReadIsPaginatedAndScoped() async throws {
        let first = UUID().uuidString
        let second = UUID().uuidString
        let pages = [first, second].enumerated().map { offset, id in
            OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"\#(id)","name":"Demo","config_src":"cloudflare"}],"result_info":{"page":\#(offset + 1),"total_pages":2}}"#)
        }
        let fixture = makeFixture(token: token(), responses: [.accounts] + pages)
        await fixture.manager.restore()
        let api = TunnelAPI(client: fixture.manager.makeAPIClient(), account: "account-one")
        let rows = try await api.tunnels()
        #expect(rows.map(\.id) == [first, second])
        #expect(rows.allSatisfy { $0.remote })
        let last = await fixture.server.requests.last?.url
        #expect(last?.path.hasSuffix("/accounts/account-one/cfd_tunnel") == true)
        #expect(last?.query?.contains("is_deleted=false") == true)
        #expect(last?.query?.contains("page=2") == true)
    }

    @Test func tunnelListIgnoresDeletedTunnelsInAccountTotals() async throws {
        let id = UUID().uuidString
        let partial = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"\#(id)","name":"Demo"}],"result_info":{"page":1,"per_page":50,"total_count":100}}"#)
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[],"result_info":{"page":1,"per_page":50,"total_count":100}}"#)
        let fixture = makeFixture(token: token(), responses: [.accounts, partial, empty])
        await fixture.manager.restore()
        let api = TunnelAPI(client: fixture.manager.makeAPIClient(), account: "account-one")
        #expect(try await api.tunnels().map(\.id) == [id])
        #expect(try await api.tunnels().isEmpty)
        let urls = await fixture.server.requests.dropFirst().compactMap(\.url)
        #expect(urls.count == 2)
        #expect(urls.allSatisfy { $0.query?.contains("is_deleted=false") == true && $0.query?.contains("page=1") == true })
    }

    @Test func filteredRoutesStopAtShortAndEmptyPagesDespiteAccountTotals() async throws {
        let id = UUID().uuidString
        let ip = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"ip","tunnel_id":"\#(id)","network":"192.0.2.0/24"}],"result_info":{"page":1,"per_page":50,"total_count":100}}"#)
        let host = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"host","tunnel_id":"\#(id)","hostname":"internal.example.test"}],"result_info":{"page":1,"per_page":1,"total_count":100}}"#)
        let end = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[],"result_info":{"page":2,"per_page":1,"total_count":100}}"#)
        let fixture = makeFixture(token: token(), responses: [.accounts, ip, host, end])
        await fixture.manager.restore()
        let api = TunnelAPI(client: fixture.manager.makeAPIClient(), account: "account-one")
        let rows = try await api.routes(id)
        #expect(rows.map(\.target) == ["192.0.2.0/24", "internal.example.test"])
        let urls = await fixture.server.requests.dropFirst().compactMap(\.url)
        #expect(urls.map(\.lastPathComponent) == ["routes", "hostname", "hostname"])
        #expect(urls.allSatisfy { $0.query?.contains("tunnel_id=" + id) == true })
        #expect(urls.last?.query?.contains("page=2") == true)
    }

    @Test func defaultFullAccessSurvivesRefreshAndRestoreWithoutAnotherBrowser() async throws {
        let issued = OAuthStubResponse(status: 200, body: #"{"access_token":"initial","refresh_token":"refresh","expires_in":3600}"#)
        let rotated = OAuthStubResponse(status: 200, body: #"{"access_token":"rotated","expires_in":3600}"#)
        let fixture = makeFixture(responses: [issued, .accounts, rotated], registeredReads: ["dns.read", "d1.read"])
        let selection = CloudflareWriteAccess(tunnels: true, dns: true, tags: true)
        #expect(fixture.manager.signInAccess == selection)
        await fixture.manager.signIn()
        let url = try #require(fixture.authorizer.authorizationURL)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        let sent = try #require(query?.first { $0.name == "scope" }?.value)
        let expected = selection.scopes.union(["offline_access", "account-settings.read", "d1.read"])
        #expect(Set(sent.split(separator: " ").map(String.init)) == expected)
        #expect(sent.split(separator: " ").count == expected.count)
        #expect(try await fixture.manager.validAccessToken(forceRefresh: true) == "rotated")
        _ = try await fixture.manager.tunnelAPI("account-one", requiring: selection.scopes)
        #expect(fixture.authorizer.attempts == 1)
        let stored = try #require(fixture.store.token)
        let reopened = makeFixture(token: stored, responses: [.accounts])
        await reopened.manager.restore()
        _ = try await reopened.manager.tunnelAPI("account-one", requiring: selection.scopes)
        #expect(reopened.manager.canWriteTags)
        #expect(reopened.authorizer.attempts == 0)
    }

    @Test func accountUpgradeCoversAllFeaturesAndSkipsRedundantConsent() async throws {
        let fixture = makeFixture(token: token(), responses: [.accounts, .fullGrant, .lostConnection, .accounts],
                                  registeredReads: ["d1.read", "argotunnel.read"])
        await fixture.manager.restore()
        #expect(fixture.manager.needsFullAccess)
        #expect(fixture.authorizer.attempts == 0)
        await fixture.manager.updateAccess(account: "account-one", request: .full)
        #expect(!fixture.manager.needsFullAccess)
        #expect(fixture.manager.canWriteTags)
        #expect(fixture.manager.grantedScopes?.contains("d1.read") == true)
        _ = try await fixture.manager.tunnelAPI("account-one", requiring: CloudflareWriteAccess(tunnels: true, dns: true).scopes)
        await fixture.manager.updateAccess(account: "account-one", request: .full)
        await fixture.manager.updateAccess(account: "account-one", request: .inventory)
        await fixture.manager.updateAccess(account: "account-one", request: .tags)
        await fixture.manager.updateAccess(account: "account-one", request: .tunnels(["argotunnel.write"]))
        #expect(fixture.manager.accessRevision == 1)
        #expect(fixture.authorizer.attempts == 1)
        #expect(await fixture.server.requests.map(\.httpMethod) == ["GET", "POST", "GET", "GET"])
    }

    @Test func defaultSignInReachesDeleteConfirmationWithoutAnotherBrowser() async throws {
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[]}"#)
        let fixture = makeFixture(responses: [.fullGrant, .accounts, empty, empty, empty, empty])
        await fixture.manager.signIn()
        let account = try #require(fixture.manager.accounts.first)
        let row = NamedTunnel(id: UUID().uuidString, name: "Demo", status: "inactive")
        let form = TunnelSheetController(action: .delete(row), account: account, auth: fixture.manager)
        await form.load()
        _ = await form.advance(saving: false)
        #expect(form.preview && !form.committed)
        #expect(form.missingScopes.isEmpty)
        #expect(form.confirmation.isEmpty)
        await form.updateAccess()
        #expect(fixture.authorizer.attempts == 1)
        #expect(await fixture.server.requests.dropFirst().allSatisfy { $0.httpMethod == "GET" })
    }

    @Test func inventoryUpdateKeepsCustomWritesWithoutRequestingAdditionalWrites() async {
        let fixture = makeFixture(responses: [.fullGrant, .accounts], registeredReads: ["d1.read"])
        fixture.manager.signInAccess = CloudflareWriteAccess(tags: true)
        await fixture.manager.signIn()
        let selection = fixture.manager.grantedScopes
        #expect(selection == ["account-settings.read", "offline_access", "d1.read", "tag.read", "tag.write"])
        let restored = makeFixture(token: fixture.store.token, responses: [.accounts, .fullGrant, .accounts],
                                   registeredReads: ["d1.read", "queues.read"])
        await restored.manager.restore()
        await restored.manager.updateAccess(account: "account-one", request: .inventory)
        #expect(restored.manager.grantedScopes == selection?.union(["queues.read"]))
        #expect(restored.authorizer.attempts == 1)
    }

    @Test func explicitRefreshNarrowingTakesPrecedenceOverFullSignIn() async throws {
        let fixture = makeFixture(responses: [.fullGrant, .accounts, .refreshed])
        await fixture.manager.signIn()
        #expect(fixture.manager.canWriteTags)
        _ = try await fixture.manager.validAccessToken(forceRefresh: true)
        #expect(!fixture.manager.canWriteTags)
        #expect(fixture.manager.needsFullAccess)
        #expect(fixture.manager.effectiveScopes == ["account-settings.read", "offline_access"])
        #expect(fixture.authorizer.attempts == 1)
    }

    @Test func lostExchangeDoesNotReplayTheCodeOrReplaceTheSession() async {
        let fixture = makeFixture(token: token(), responses: [.accounts, .lostConnection])
        await fixture.manager.restore()
        await fixture.manager.updateAccess(account: "account-one", request: .full)
        #expect(fixture.store.token == token())
        #expect(fixture.manager.accountError != nil)
        #expect(fixture.authorizer.attempts == 1)
        #expect(await fixture.server.requests.count == 2)
    }

    @Test func readOnlySignInAddsOnlyTheRequestedFeatureAndKeepsEarlierGrants() async throws {
        let fixture = makeFixture(responses: [.fullGrant, .accounts, .fullGrant, .accounts, .fullGrant, .accounts],
                                  registeredReads: ["d1.read", "argotunnel.read"])
        fixture.manager.signInAccess = CloudflareWriteAccess()
        await fixture.manager.signIn()
        let reads: Set<String> = ["account-settings.read", "offline_access", "argotunnel.read", "d1.read"]
        #expect(fixture.manager.grantedScopes == reads)
        await fixture.manager.updateAccess(account: "account-one", request: .tunnels(["argotunnel.write", "tag.write"]))
        let tunnels = reads.union(["argotunnel.write"])
        #expect(fixture.manager.grantedScopes == tunnels)
        await fixture.manager.updateAccess(account: "account-one", request: .tags)
        #expect(fixture.manager.grantedScopes == tunnels.union(["tag.read", "tag.write"]))
        #expect(fixture.authorizer.attempts == 3)
        #expect(fixture.manager.needsFullAccess)
    }

    @Test func targetedAccessDoesNotRequestDeclinedInventoryReads() async throws {
        let fixture = makeFixture(responses: [.refreshed, .accounts, .fullGrant, .accounts],
                                  registeredReads: ["d1.read", "dns.read"])
        await fixture.manager.signIn()
        await fixture.manager.updateAccess(account: "account-one", request: .tags)
        #expect(fixture.manager.grantedScopes == ["account-settings.read", "offline_access", "tag.read", "tag.write"])
        #expect(fixture.authorizer.attempts == 2)
    }

    @Test func writesThatAlsoAuthorizeListingDoNotRequireSeparateReadConsent() async throws {
        let grant = OAuthStubResponse(status: 200, body: #"{"access_token":"new","scope":"account-settings.read argotunnel.write dns.write zone.read","expires_in":3600}"#)
        let fixture = makeFixture(responses: [grant, .accounts])
        await fixture.manager.signIn()
        let required = CloudflareWriteAccess(tunnels: true, dns: true).scopes
        _ = try await fixture.manager.tunnelAPI("account-one", requiring: required)
        await fixture.manager.updateAccess(account: "account-one", request: .tunnels(required))
        #expect(fixture.authorizer.attempts == 1)
        #expect(fixture.manager.grantedScopes?.contains("dns.read") == false)
        #expect(!fixture.manager.canWriteTags)
    }

    @Test func declinedWriteNeverPromptsAgainOnAnOperation() async throws {
        let fixture = makeFixture(responses: [.refreshed, .accounts])
        fixture.manager.signInAccess = CloudflareWriteAccess(tunnels: true, dns: true)
        await fixture.manager.signIn()
        for _ in 0 ..< 2 {
            await #expect(throws: TunnelProblem.self) {
                try await fixture.manager.tunnelAPI("account-one", requiring: ["argotunnel.write"])
            }
        }
        #expect(fixture.authorizer.attempts == 1)
        #expect(fixture.manager.grantedScopes == ["account-settings.read", "offline_access"])
        #expect(await fixture.server.requests.count == 2)
    }

    @Test(arguments: [false, true])
    func deleteFromCloudflareSeparatesConsentFromConfirmation(hasWrite: Bool) async throws {
        let id = UUID().uuidString
        let row = NamedTunnel(id: id, name: "Demo", status: "inactive")
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[],"result_info":{"total_count":30,"total_pages":1}}"#)
        let zones = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"zone","name":"example.test"}],"result_info":{"total_count":25,"total_pages":1}}"#)
        let lookup = OAuthStubResponse(status: 200, body: #"{"success":true,"result":{"id":"\#(id)","name":"Demo","status":"inactive"}}"#)
        let grant = OAuthStubResponse(status: 200, body: #"{"access_token":"updated","scope":"account-settings.read argotunnel.read argotunnel.write zone.read dns.read","expires_in":3600}"#)
        let token = AuthToken(accessToken: "old", refreshToken: nil, tokenType: "Bearer",
                              scope: "account-settings.read argotunnel.read zone.read dns.read" + (hasWrite ? " argotunnel.write" : ""),
                              expiresAt: Self.instant.addingTimeInterval(3600))
        let access: [OAuthStubResponse] = hasWrite ? [] : [grant, .accounts]
        let fixture = makeFixture(token: token, responses: [.accounts, empty, empty, empty, zones, empty]
            + access + [zones, empty, lookup, empty, empty, empty, lookup])
        await fixture.manager.restore()
        let account = try #require(fixture.manager.accounts.first)
        let form = TunnelSheetController(action: .delete(row), account: account, auth: fixture.manager)
        await form.load()
        _ = await form.advance(saving: false)
        #expect(form.preview)
        #expect(form.missingScopes == (hasWrite ? [] : ["argotunnel.write"]))
        #expect(fixture.authorizer.attempts == 0)
        if !hasWrite {
            fixture.authorizer.callback = .cancelled
            await form.updateAccess()
            #expect(form.preview && form.message != nil)
            #expect(fixture.store.token == token)
            fixture.authorizer.callback = .valid
            await form.updateAccess()
        }
        #expect(form.missingScopes.isEmpty)
        #expect(form.preview && !form.committed)
        #expect(await fixture.server.requests.allSatisfy { $0.httpMethod != "DELETE" })
        form.confirmation = "Demo"
        #expect(await form.advance(saving: true))
        #expect(await fixture.server.requests.filter { $0.httpMethod == "DELETE" }.count == 1)
        #expect(fixture.authorizer.attempts == (hasWrite ? 0 : 2))
    }

    @Test func deletionWithAliasesCombinesBothWritesInOneExplicitRequest() async throws {
        let id = UUID().uuidString.lowercased()
        let row = NamedTunnel(id: id, name: "Demo", status: "inactive")
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[]}"#)
        let zones = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"zone","name":"example.test"}]}"#)
        let aliases = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"record","type":"CNAME","name":"alias.example.test","content":"\#(id).cfargotunnel.com"}],"result_info":{"total_count":50,"total_pages":1}}"#)
        let grant = OAuthStubResponse(status: 200, body: #"{"access_token":"granted","expires_in":3600}"#)
        let existing = AuthToken(accessToken: "old", refreshToken: nil, tokenType: "Bearer",
                                 scope: "account-settings.read argotunnel.read zone.read dns.read",
                                 expiresAt: Self.instant.addingTimeInterval(3600))
        let fixture = makeFixture(token: existing, responses: [.accounts, empty, empty, empty, zones, aliases, grant, .accounts])
        await fixture.manager.restore()
        let form = TunnelSheetController(action: .delete(row), account: fixture.manager.accounts.first, auth: fixture.manager)
        await form.load()
        _ = await form.advance(saving: false)
        #expect(form.missingScopes == ["argotunnel.write", "dns.write"])
        #expect(fixture.authorizer.attempts == 0)
        await form.updateAccess()
        #expect(fixture.authorizer.attempts == 1)
        #expect(form.missingScopes.isEmpty)
        #expect(form.preview && !form.committed)
        #expect(form.changes.map(\.id) == ["alias.example.test"])
        #expect(await fixture.server.requests.allSatisfy { $0.httpMethod != "DELETE" })
    }

    @Test func activeConnectorBlocksDeletionBeforeAnyAuthorization() async throws {
        let row = NamedTunnel(id: UUID().uuidString, name: "Demo", status: "healthy")
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[]}"#)
        let active = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"connector"}]}"#)
        let fixture = makeFixture(token: token(), responses: [.accounts, empty, empty, active])
        await fixture.manager.restore()
        let form = TunnelSheetController(action: .delete(row), account: fixture.manager.accounts.first, auth: fixture.manager)
        await form.load()
        _ = await form.advance(saving: false)
        #expect(form.blockedByConnectors)
        form.confirmation = row.name
        #expect(!(await form.advance(saving: true)))
        #expect(fixture.authorizer.attempts == 0)
        #expect(await fixture.server.requests.allSatisfy { $0.httpMethod == "GET" })
    }

    @Test func tunnelConsentDoesNotDropPreviousAccess() async throws {
        let grant = OAuthStubResponse(status: 200, body: #"{"access_token":"test-replacement","token_type":"Bearer","scope":"argotunnel.read argotunnel.write account-settings.read","expires_in":3600}"#)
        let fixture = makeFixture(token: token(), responses: [.accounts, grant, .accounts, .refreshed])
        await fixture.manager.restore()
        await fixture.manager.updateAccess(account: "account-one", request: .tunnels(["argotunnel.read", "argotunnel.write"]))
        #expect(fixture.manager.grantedScopes?.contains("argotunnel.write") == true)
        await fixture.manager.updateAccess(account: "account-one", request: .tunnels(["dns.write"]))
        #expect(fixture.manager.grantedScopes?.contains("argotunnel.write") == true)
        #expect(fixture.manager.grantedScopes?.contains("dns.write") == false)
        #expect(fixture.manager.accessRevision == 1)
    }

    @Test func deletionPreviewFindsAliasesAndProtectsConcurrentDNSChanges() async throws {
        let id = UUID().uuidString.lowercased()
        let zones = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"zone","name":"example.test"}],"result_info":{"total_count":1}}"#)
        func record(_ date: String) -> OAuthStubResponse {
            OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"record","type":"CNAME","name":"alias.example.test","content":"\#(id).cfargotunnel.com","modified_on":"\#(date)"}],"result_info":{"total_count":1}}"#)
        }
        let fixture = makeFixture(token: token(), responses: [.accounts, zones, record("before"), record("after")])
        await fixture.manager.restore()
        let api = TunnelAPI(client: fixture.manager.makeAPIClient(), account: "account-one")
        let changes = try await api.linkedDNS(id)
        let change = try #require(changes.first)
        #expect(change.id == "alias.example.test")
        await #expect(throws: TunnelProblem.changed) { try await api.apply(change) }
        let requests = await fixture.server.requests
        #expect(requests.allSatisfy { $0.httpMethod == "GET" })
    }

    private var tunnelDNSToken: AuthToken {
        AuthToken(accessToken: "test-access", refreshToken: nil, tokenType: "Bearer",
                  scope: "account-settings.read argotunnel.read argotunnel.write zone.read dns.read dns.write",
                  expiresAt: Self.instant.addingTimeInterval(3_600))
    }

    @Test(arguments: [false, true])
    func tunnelRetryAfterFailedVerificationRequiresReviewedConfiguration(diverged: Bool) async throws {
        let id = UUID().uuidString.lowercased()
        let row = NamedTunnel(id: id, name: "Demo", config_src: "cloudflare")
        var draft = TunnelValue.emptyConfig
        draft.routes.insert(.object(["hostname": .string("alias.example.test"), "service": .string("http://localhost:8080")]), at: 0)
        var current = draft
        if diverged { current.routes[0]["service"] = .string("http://localhost:9090") }
        func config(_ value: TunnelValue) -> OAuthStubResponse {
            OAuthStubResponse(status: 200, body: #"{"success":true,"result":{"config":\#(value.json)}}"#)
        }
        let initial = config(.emptyConfig)
        let zones = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"zone","name":"example.test"}],"result_info":{"total_count":1}}"#)
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[]}"#)
        let created = OAuthStubResponse(status: 200, body: #"{"success":true,"result":{"id":"record","type":"CNAME","name":"alias.example.test","content":"\#(id).cfargotunnel.com","proxied":true}}"#)
        let fixture = makeFixture(token: tunnelDNSToken, responses: [
            .accounts, initial, initial, zones, empty,
            initial, config(draft), .init(status: 503, body: "{}"),
            config(current), config(current), empty, created,
        ])
        await fixture.manager.restore()
        let account = try #require(fixture.manager.accounts.first)
        let form = TunnelSheetController(action: .config(row), account: account, auth: fixture.manager)
        await form.load()
        form.draft = draft.json
        _ = await form.advance(saving: false)
        let plan = try #require(form.changes.first)
        #expect(plan.id == "alias.example.test")
        #expect(!(await form.advance(saving: true)))
        #expect(form.message != nil)
        #expect(!form.committed)
        #expect(form.changes == [plan])

        let finished = await form.advance(saving: true)
        let writes = await fixture.server.requests.filter { $0.httpMethod != "GET" }
        #expect(form.message == nil)
        #expect(finished == !diverged)
        #expect(form.committed == !diverged)
        if diverged {
            #expect(form.latest == current)
            #expect(writes.compactMap(\.httpMethod) == ["PUT"])
        } else {
            #expect(form.changes.isEmpty)
            #expect(writes.compactMap(\.httpMethod) == ["PUT", "POST"])
            #expect(writes.last?.url?.path == "/client/v4/zones/zone/dns_records")
            let body = try #require(writes.last?.httpBody)
            #expect(try JSONDecoder().decode(TunnelRecord.self, from: body) == plan.record)
        }
    }

    @Test func localTunnelAlreadySavedStillAppliesReviewedDNS() async throws {
        let id = UUID().uuidString.lowercased()
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let credentials = dir.appending(path: id + ".json")
        let credential = LocalCredential(AccountTag: "account-one", TunnelID: id, TunnelSecret: "test")
        try JSONEncoder().encode(credential).write(to: credentials)
        let url = dir.appending(path: "config.yml")
        let draft = "tunnel: \(id)\ncredentials-file: \(credentials.path)\n"
        let original = draft + "ingress:\n  - hostname: alias.example.test\n    service: http://localhost:8080\n  - service: http_status:404\n"
        try Data(original.utf8).write(to: url)
        let row = OAuthStubResponse(status: 200, body: #"{"success":true,"result":{"id":"\#(id)","name":"Demo","config_src":"local"}}"#)
        let zones = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"zone","name":"example.test"}],"result_info":{"total_count":1}}"#)
        let records = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"record","type":"CNAME","name":"alias.example.test","content":"\#(id).cfargotunnel.com"}],"result_info":{"total_count":1}}"#)
        let fixture = makeFixture(token: tunnelDNSToken, responses: [
            .accounts, row, zones, records, records, .init(status: 200, body: #"{"success":true,"result":{"id":"record"}}"#),
        ])
        await fixture.manager.restore()
        let account = try #require(fixture.manager.accounts.first)
        let form = try TunnelSheetController(action: .file(TunnelFile.read(url)), account: account, auth: fixture.manager)
        await form.load()
        form.draft = draft
        _ = await form.advance(saving: false)
        #expect(form.changes.map(\.id) == ["alias.example.test"])
        // Simulate an atomic write that completed before the verification read failed.
        try Data(draft.utf8).write(to: url, options: .atomic)
        #expect(await form.advance(saving: true))
        #expect(form.changes.isEmpty)
        let writes = await fixture.server.requests.filter { $0.httpMethod != "GET" }
        #expect(writes.compactMap(\.httpMethod) == ["DELETE"])
        #expect(writes.last?.url?.path == "/client/v4/zones/zone/dns_records/record")
    }

    @Test func routeResetSendsAndVerifiesTheDefaultNetwork() async throws {
        let id = UUID().uuidString
        let original = UUID().uuidString.lowercased()
        let preferred = UUID().uuidString.lowercased()
        let old = PrivateRoute(id: "route", tunnel_id: id, network: "192.0.2.0/24", virtual_network_id: original)
        var edit = old
        edit.virtual_network_id = nil
        let listed = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"route","tunnel_id":"\#(id)","network":"192.0.2.0/24","virtual_network_id":"\#(original)"}]}"#)
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[]}"#)
        let networks = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"\#(preferred)","is_default_network":true}],"result_info":{"total_count":8}}"#)
        func saved(_ network: String) -> OAuthStubResponse {
            OAuthStubResponse(status: 200, body: #"{"success":true,"result":{"id":"route","tunnel_id":"\#(id)","network":"192.0.2.0/24","virtual_network_id":"\#(network)"}}"#)
        }
        let fixture = makeFixture(token: token(), responses: [
            .accounts, listed, empty, networks, saved(preferred),
            listed, empty, networks, saved(original), listed, empty, empty,
        ])
        await fixture.manager.restore()
        let api = TunnelAPI(client: fixture.manager.makeAPIClient(), account: "account-one")
        try await api.write(edit, replacing: old, remove: false)
        let requests = await fixture.server.requests
        let query = try #require(requests.first { $0.url?.lastPathComponent == "virtual_networks" }?.url?.query)
        #expect(query.contains("is_default_network=true"))
        #expect(query.contains("is_deleted=false"))
        let patch = try #require(requests.last)
        #expect(patch.httpMethod == "PATCH")
        let payload = try JSONDecoder().decode(PrivateRoute.self, from: #require(patch.httpBody))
        #expect(payload.virtual_network_id == preferred)
        await #expect(throws: TunnelProblem.unconfirmed) { try await api.write(edit, replacing: old, remove: false) }
        await #expect(throws: TunnelProblem.self) { try await api.write(edit, replacing: old, remove: false) }
        #expect(await fixture.server.requests.last?.httpMethod == "GET")
    }

    @Test func tunnelDeletionRechecksDedicatedConnectorList() async throws {
        let id = UUID().uuidString
        let row = NamedTunnel(id: id, name: "Demo", status: "inactive")
        let lookup = OAuthStubResponse(status: 200, body: #"{"success":true,"result":{"id":"\#(id)","name":"Demo","status":"inactive"}}"#)
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[]}"#)
        let connected = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"id":"one","conns":[{"colo_name":"SFO"},{"colo_name":"DFW"},{"colo_name":"SFO"}]},{"id":"two","conns":[]}]}"#)
        let fixture = makeFixture(token: token(), responses: [
            .accounts, connected, lookup, empty, empty, empty,
            lookup, empty, empty, connected,
            lookup, empty, empty, .init(status: 403, body: "{}"),
        ])
        await fixture.manager.restore()
        let api = TunnelAPI(client: fixture.manager.makeAPIClient(), account: "account-one")
        let preview = try await api.connectors(id)
        #expect(preview.map(\.id) == ["one", "two"])
        #expect(preview.first?.locations == ["DFW", "SFO"])
        await #expect(throws: TunnelProblem.changed) {
            try await api.delete(row, confirmation: "Demo", connectors: preview, routes: [], config: nil)
        }
        await #expect(throws: TunnelProblem("Stop active connectors before deleting this tunnel.")) {
            try await api.delete(row, confirmation: "Demo", connectors: preview, routes: [], config: nil)
        }
        await #expect(throws: CloudflareAPIError.forbidden) {
            try await api.delete(row, confirmation: "Demo", connectors: [], routes: [], config: nil)
        }
        let requests = await fixture.server.requests
        #expect(requests.filter { $0.url?.path.hasSuffix("/accounts/account-one/cfd_tunnel/\(id)/connections") == true }.count == 4)
        #expect(requests.allSatisfy { $0.httpMethod == "GET" })
    }

    @Test func tunnelDeleteRequiresMatchingNameAndAllowsJSONResponse() async throws {
        let id = UUID().uuidString
        let row = NamedTunnel(id: id, name: "Demo", status: "inactive")
        let lookup = OAuthStubResponse(status: 200, body: #"{"success":true,"result":{"id":"\#(id)","name":"Demo","status":"inactive"}}"#)
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[],"result_info":{"page":1,"total_count":8}}"#)
        let disconnected = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[]}"#)
        let fixture = makeFixture(token: token(), responses: [.accounts, lookup, empty, empty, disconnected, lookup])
        await fixture.manager.restore()
        let api = TunnelAPI(client: fixture.manager.makeAPIClient(), account: "account-one")
        await #expect(throws: TunnelProblem.invalid) {
            try await api.delete(row, confirmation: "demo", connectors: [], routes: [], config: nil)
        }
        #expect(await fixture.server.requests.count == 1)
        try await api.delete(row, confirmation: "Demo", connectors: [], routes: [], config: nil)
        #expect(await fixture.server.requests.last?.httpMethod == "DELETE")
    }

    @Test func tagSaveRequestsOnlyTagAccessAndPreservesSessionOnDenial() async throws {
        let fixture = makeFixture(token: token(), responses: [.accounts, .refreshed])
        await fixture.manager.restore()
        await fixture.manager.updateAccess(account: "account-one", request: .tags)
        let url = try #require(fixture.authorizer.authorizationURL)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        let scopes = query?.first { $0.name == "scope" }?.value
        #expect(scopes == "account-settings.read offline_access tag.read tag.write")
        #expect(!fixture.manager.canWriteTags)
        #expect(fixture.store.token == token())
        #expect(fixture.manager.accessRevision == 0)
    }

    @Test func tagSaveMergesUnrelatedChangesAndChecksVersion() async throws {
        let grant = OAuthStubResponse(status: 200, body: #"{"access_token":"new","token_type":"Bearer","scope":"tag.read tag.write account-settings.read","expires_in":3600}"#)
        let listing = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"type":"dns_record","id":"record","zone_id":"zone","name":"demo","etag":"v1:sample","tags":{"team":"blue","env":"dev"}}],"result_info":{"count":1}}"#)
        let result = OAuthStubResponse(status: 200, body: #"{"success":true,"result":{"type":"dns_record","id":"record","tags":{"team":"blue","env":"prod"}}}"#)
        let fixture = makeFixture(token: token(), responses: [.accounts, grant, .accounts, listing, result])
        await fixture.manager.restore()
        await fixture.manager.updateAccess(account: "account-one", request: .tags)
        #expect(fixture.manager.canWriteTags)
        let row = Resource(id: .init(type: "dns_record", raw: "record"), name: "demo", zone: "zone", tags: ["env": "dev"])
        let change = TagChange(original: row, tags: ["env": "prod"])
        let saved = try await fixture.manager.makeAPIClient().writeTags(change, account: "account-one")
        #expect(saved == ["team": "blue", "env": "prod"])
        let requests = await fixture.server.requests
        let put = try #require(requests.last)
        #expect(put.httpMethod == "PUT")
        #expect(put.url?.path == "/client/v4/zones/zone/tags")
        #expect(put.value(forHTTPHeaderField: "If-Match") == "\"v1:sample\"")
        #expect(put.value(forHTTPHeaderField: "Authorization") == "Bearer new")
        let body = try #require(put.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["tags"] as? [String: String] == saved)
        #expect(json["resource_id"] as? String == "record")
    }

    @Test func firstTagAndLastRemovalTargetOnlyTheTagsEndpoint() async throws {
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[],"result_info":{"count":0}}"#)
        let written = OAuthStubResponse(status: 200, body: #"{"success":true,"result":{"type":"worker_version","id":"ver","tags":{"flag":""}}}"#)
        let listing = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"type":"worker_version","id":"ver","name":"v","worker_id":"parent","etag":"v1:example","tags":{"flag":""}}],"result_info":{"count":1}}"#)
        let fixture = makeFixture(token: token(), responses: [.accounts, empty, written, listing, .init(status: 204, body: "")])
        await fixture.manager.restore()
        let client = fixture.manager.makeAPIClient()
        var row = Resource(id: .init(type: "worker_version", raw: "ver", parent: "parent"), name: "v", zone: nil, tags: [:])
        row.tags = try await client.writeTags(TagChange(original: row, tags: ["flag": ""]), account: "account-one")
        let removed = try await client.writeTags(TagChange(original: row, tags: [:]), account: "account-one")
        #expect(removed.isEmpty)
        let requests = await fixture.server.requests
        #expect(requests.map(\.httpMethod) == ["GET", "GET", "PUT", "GET", "DELETE"])
        let json = try JSONSerialization.jsonObject(with: #require(requests[2].httpBody)) as? [String: Any]
        #expect(json?["worker_id"] as? String == "parent")
        #expect(requests[2].value(forHTTPHeaderField: "If-None-Match") == "*")
        #expect(requests[4].url?.path == "/client/v4/accounts/account-one/tags")
        #expect(requests[4].url?.query?.contains("worker_id=parent") == true)
    }

    @Test func tagConflictStopsBatchWithoutLosingConfirmedChanges() async {
        let empty = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[],"result_info":{"count":0}}"#)
        let written = OAuthStubResponse(status: 200, body: #"{"success":true,"result":{"type":"worker","id":"one","tags":{"env":"new"}}}"#)
        let conflict = OAuthStubResponse(status: 200, body: #"{"success":true,"result":[{"type":"worker","id":"two","name":"two","etag":"v1:sample","tags":{"env":"other"}}],"result_info":{"count":1}}"#)
        let fixture = makeFixture(token: token(), responses: [.accounts, empty, written, conflict])
        await fixture.manager.restore()
        let changes = ["one", "two", "three"].map { id in
            TagChange(original: Resource(id: .init(type: "worker", raw: id), name: id, zone: nil, tags: [:]), tags: ["env": "new"])
        }
        let result = await TagSaveRequest(changes: changes).submit(using: fixture.manager.makeAPIClient(), account: "account-one")
        #expect(result.confirmed.count == 1)
        #expect(result.notice?.contains("two") == true)
        #expect(await fixture.server.requests.count == 4)
    }

    private func decodeForm(_ request: URLRequest) throws -> [String: String] {
        let body = try #require(request.httpBody)
        let text = try #require(String(data: body, encoding: .utf8))
        let components = try #require(URLComponents(string: "https://form.example.test/?\(text)"))
        let items = try #require(components.queryItems)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }
}

@MainActor
private struct OAuthFixture {
    let manager: CloudflareAuthManager
    let store: OAuthMemoryStore
    let server: OAuthTestServer
    let authorizer: OAuthTestAuthorizer
    let clock: OAuthTestClock
    let session: URLSession
}

@MainActor
private final class OAuthTestClock {
    var now: Date
    init(now: Date) { self.now = now }
}

@MainActor
private final class OAuthMemoryStore: AuthTokenStoring {
    var token: AuthToken?
    var loadError: Error?
    var saveError: Error?
    var deleteError: Error?
    private(set) var loadCount = 0
    private(set) var saveCount = 0
    private(set) var deleteCount = 0

    init(token: AuthToken?) { self.token = token }

    func load() throws -> AuthToken? {
        loadCount += 1
        if let loadError { throw loadError }
        return token
    }

    func save(_ token: AuthToken) throws {
        saveCount += 1
        if let saveError { throw saveError }
        self.token = token
    }

    func delete() throws {
        deleteCount += 1
        if let deleteError { throw deleteError }
        token = nil
    }
}

@MainActor
private final class OAuthTestAuthorizer: OAuthRedirectAuthorizing {
    enum Callback {
        case valid
        case wrongState
        case wrongRedirect
        case missingCode
        case duplicateState
        case cancelled
    }

    var callback: Callback = .valid
    private(set) var attempts = 0
    var gate: OAuthTestGate?
    private(set) var authorizationURL: URL?
    private(set) var callbackScheme: String?

    func authorize(url: URL, callbackScheme: String) async throws -> URL {
        attempts += 1
        authorizationURL = url
        self.callbackScheme = callbackScheme
        if let gate { await gate.wait() }
        if case .cancelled = callback { throw OAuthError.userCancelled }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        let state = query.first { $0.name == "state" }!.value!
        let redirect = query.first { $0.name == "redirect_uri" }!.value!
        var result = URLComponents(string: callback == .wrongRedirect
                                   ? "macflare://unexpected-host" : redirect)!
        result.queryItems = [
            URLQueryItem(name: "state", value: callback == .wrongState ? "attacker-state" : state),
        ]
        if callback != .missingCode {
            result.queryItems!.append(URLQueryItem(name: "code", value: "code+with&reserved=characters"))
        }
        if callback == .duplicateState {
            result.queryItems!.append(URLQueryItem(name: "state", value: state))
        }
        return result.url!
    }
}

private enum OAuthTestError: Error {
    case storageUnavailable
    case unexpectedRequest
}

private struct OAuthStubResponse: Sendable {
    let status: Int
    let body: String
    var gate: OAuthTestGate?
    var error: URLError?

    static let accounts = OAuthStubResponse(
        status: 200,
        body: #"{"success":true,"result":[{"id":"account-one","name":"Personal"},{"id":"account-two","name":"Work"}],"result_info":{"count":2,"page":1,"per_page":50,"total_count":2},"errors":[],"messages":[]}"#
    )

    static func accountsPage(ids: [String], resultInfo: String? = nil) -> OAuthStubResponse {
        let accounts = ids.map { #"{"id":"\#($0)","name":"Test account"}"# }.joined(separator: ",")
        let metadata = resultInfo.map { #", "result_info":\#($0)"# } ?? ""
        return OAuthStubResponse(status: 200, body: #"{"success":true,"result":[\#(accounts)]\#(metadata)}"#)
    }
    static let fullGrant = OAuthStubResponse(
        status: 200,
        body: #"{"access_token":"new-access","refresh_token":"new-refresh","expires_in":3600}"#
    )
    static let lostConnection = OAuthStubResponse(status: 0, body: "", error: URLError(.networkConnectionLost))
    static let refreshed = OAuthStubResponse(
        status: 200,
        body: #"{"access_token":"new-access","refresh_token":"new-refresh","token_type":"Bearer","scope":"account-settings.read offline_access","expires_in":3600}"#
    )
    static let invalidGrant = OAuthStubResponse(
        status: 400,
        body: #"{"error":"invalid_grant","error_description":"The refresh token has expired."}"#
    )
    static let unauthorized = OAuthStubResponse(status: 401, body: #"{"success":false,"errors":[{"code":10000,"message":"Authentication error"}]}"#)
    static let invalidBearer = OAuthStubResponse(status: 403, body: #"{"success":false,"errors":[{"code":9109,"message":"Invalid access token"}]}"#)
}

/// The gate deliberately ignores cancellation, so tests can deliver a stale
/// browser callback after sign-out and prove it cannot restore the session.
private actor OAuthTestGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var hasEntered = false

    func wait() async {
        hasEntered = true
        enteredWaiters.forEach { $0.resume() }
        enteredWaiters.removeAll()
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func waitUntilEntered() async {
        if hasEntered { return }
        await withCheckedContinuation { enteredWaiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

private actor OAuthTestServer {
    private var responses: [OAuthStubResponse]
    private(set) var requests: [URLRequest] = []

    init(responses: [OAuthStubResponse]) { self.responses = responses }

    func respond(to request: URLRequest) async throws -> OAuthStubResponse {
        var captured = request
        // URLSession may move a form body to a stream before URLProtocol sees it.
        if captured.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var body = Data()
            var buffer = [UInt8](repeating: 0, count: 1_024)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                body.append(contentsOf: buffer.prefix(count))
            }
            captured.httpBody = body
        }
        requests.append(captured)
        guard !responses.isEmpty else { throw OAuthTestError.unexpectedRequest }
        let response = responses.removeFirst()
        if let gate = response.gate { await gate.wait() }
        if let error = response.error { throw error }
        return response
    }
}

/// URLProtocol starts each instance once. Its request is captured before creating
/// the sole response task, which alone delivers callbacks to the Foundation client.
/// All mutable subclass state is lock-protected; the scripted server is an actor.
/// This invariant permits transferring the protocol instance to that response task.
private final class OAuthStubProtocol: URLProtocol, @unchecked Sendable {
    private struct LoadingState {
        var task: Task<Void, Never>?
        var stopped = false
    }

    private static let serverStorage = OSAllocatedUnfairLock<OAuthTestServer?>(initialState: nil)
    private let loadingState = OSAllocatedUnfairLock(initialState: LoadingState())

    static var server: OAuthTestServer? {
        get { serverStorage.withLock { $0 } }
        set { serverStorage.withLock { $0 = newValue } }
    }

    override static func canInit(with _: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = request
        let server = Self.server
        let responseTask = Task {
            do {
                guard let server else { throw OAuthTestError.unexpectedRequest }
                let stub = try await server.respond(to: request)
                guard !Task.isCancelled, !loadingState.withLock({ $0.stopped }) else { return }
                let response = HTTPURLResponse(url: request.url!, statusCode: stub.status,
                                               httpVersion: "HTTP/1.1",
                                               headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(stub.body.utf8))
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                guard !Task.isCancelled, !loadingState.withLock({ $0.stopped }) else { return }
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
        // stopLoading can run before the new task is installed. In that case
        // cancel it immediately instead of losing the cancellation request.
        let alreadyStopped = loadingState.withLock { state in
            guard !state.stopped else { return true }
            state.task = responseTask
            return false
        }
        if alreadyStopped { responseTask.cancel() }
    }

    override func stopLoading() {
        let task = loadingState.withLock { state in
            state.stopped = true
            let task = state.task
            state.task = nil
            return task
        }
        task?.cancel()
    }
}
