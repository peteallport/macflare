//
//  macflareApp.swift
//  macflare
//
//  Created by Peter C. Allport on 6/24/25.
//

import SwiftUI

@main
@MainActor
struct MacflareApp: App {
    @State private var authManager = CloudflareAuthManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(authManager)
                .background(Color.clear)
                .task {
                    // UI smoke tests inspect the signed-out screen without loading live credentials.
                    #if DEBUG
                    guard ProcessInfo.processInfo.environment["MACFLARE_UI_TESTING"] != "1" else { return }
                    #endif
                    // Hosted unit tests inject their own session dependencies.
                    // Never restore the user's real credentials in the test host.
                    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
                    await authManager.restore()
                }
                .frame(minWidth: 780, minHeight: 520)
        }
        .defaultSize(width: 1100, height: 700)
        .commands {
            SidebarCommands()
            ResourceCommands()
            #if DEBUG
            CommandMenu("Development") {
                Button("Refresh Cloudflare Session") {
                    Task { await authManager.loadAccounts(forceRefresh: true) }
                }
                .disabled(!authManager.state.isSignedIn || authManager.isLoadingAccounts)
            }
            #endif
        }
    }
}

private struct FindResourceKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var findResource: (() -> Void)? {
        get { self[FindResourceKey.self] }
        set { self[FindResourceKey.self] = newValue }
    }
}

private struct ResourceCommands: Commands {
    @FocusedValue(\.findResource) private var find

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Find Resource") { find?() }
                .keyboardShortcut("f")
                .disabled(find == nil)
        }
    }
}
