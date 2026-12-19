// Created by Peter C. Allport
import Testing
@testable import MacflareKit

@Test func explicitConfigurationUsesOnlyRegisteredReads() {
    let value = CloudflareOAuthConfig.runtime(environment: [
        "CLOUDFLARE_CLIENT_ID": "example", "CLOUDFLARE_RESOURCE_SCOPES": "dns.read unknown.write dns.read",
    ])
    #expect(value.scopes.filter { $0 == "dns.read" }.count == 1)
    #expect(!value.scopes.contains("unknown.write"))
    #expect(!CloudflareOAuthConfig.runtime(environment: [:]).isConfigured)
}
