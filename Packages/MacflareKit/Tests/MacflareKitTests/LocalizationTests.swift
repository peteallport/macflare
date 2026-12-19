//
//  LocalizationTests.swift
//  macflareTests
//
//  Created by Peter C. Allport on 12/17/26.
//

import Foundation
import Testing
@testable import MacflareKit

@Test func englishCatalogResolvesWithoutKeyFallback() throws {
    let path = try #require(Bundle.module.path(forResource: "en", ofType: "lproj"))
    let english = try #require(Bundle(path: path))
    for key in ["Explore Demo", "Manage Tags", "Resource ID", "Retry Sign-In", "Exit Demo",
                "Resource Map", "Show Resource Map", "Tunnels", "Tunnel Map", "Selected Account", "This Mac",
                "Anyone With the Link", "Specific Email Addresses", "Specific Email Domains"] {
        #expect(english.localizedString(forKey: key, value: "Missing", table: nil) == key)
    }
}

@Test func mapCoverageUsesTheUnavailableServiceCount() {
    func message(_ count: Int) -> String {
        String(localized: "\(count) services unavailable", bundle: .module, locale: Locale(identifier: "en"))
    }
    #expect(message(1) == "1 service unavailable")
    #expect(message(2) == "2 services unavailable")
}
