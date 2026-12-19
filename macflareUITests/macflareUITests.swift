//
//  macflareUITests.swift
//  macflareUITests
//
//  Created by Peter C. Allport on 6/24/25.
//

import XCTest

final class MacflareUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    #if DEBUG
    @MainActor
    func testResourceFixture() {
        let app = XCUIApplication()
        app.launchEnvironment["MACFLARE_UI_TESTING"] = "1"
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-ResourceFixture"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["Tunnels"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Fit to View"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.searchFields.count, 1)
        // SwiftUI may attach the identifier to the enclosing scroll view.
        // Check both records in the same native data view, excluding the sidebar.
        let lists = app.tables.allElementsBoundByIndex + app.outlines.allElementsBoundByIndex
        let resources = lists.first { $0.staticTexts["edge-router"].exists }
        XCTAssertNotNil(resources)
        XCTAssertTrue(resources?.staticTexts["example.test"].exists == true)
    }
    #endif

    @MainActor
    func testWelcomeScreenAndSignInButton() throws {
        #if DEBUG
        let app = XCUIApplication()
        app.launchEnvironment["MACFLARE_UI_TESTING"] = "1"
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        defer { app.terminate() }

        let title = app.staticTexts["welcomeTitle"]
        let subtitle = app.staticTexts["welcomeSubtitle"]
        let signInButton = app.buttons["cloudflareSignInButton"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Macflare")
        XCTAssertEqual(subtitle.value as? String, "Cloudflare for power users on macOS.")
        XCTAssertFalse(signInButton.isEnabled)
        XCTAssertTrue(app.staticTexts["missingRegistration"].exists)
        XCTAssertTrue(signInButton.isHittable)
        XCTAssertEqual(signInButton.label, "Sign in with Cloudflare")

        // Inspect the real action without opening a browser or changing a saved session.
        XCTAssertEqual(app.state, .runningForeground)
        #else
        throw XCTSkip("This smoke test requires the Debug-only isolated launch mode.")
        #endif
    }
}
