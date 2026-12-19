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
    for key in ["Explore Demo", "Manage Tags", "Resource ID", "Retry Sign-In", "Exit Demo"] {
        #expect(english.localizedString(forKey: key, value: "Missing", table: nil) == key)
    }
}
