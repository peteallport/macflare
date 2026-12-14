//
//  RootView.swift
//  macflare
//
//  Created by Peter C. Allport on 6/3/26.
//
//  Switches between the welcome/login screen and the main content based on
//  authentication state.
//

import SwiftUI

struct RootView: View {
    @Environment(CloudflareAuthManager.self) private var authManager

    #if DEBUG
    @Environment(DebugSettings.self) private var settings
    #endif

    var body: some View {
        #if DEBUG
        switch settings.source {
        case .fixture:
            ResourceFixture()
        case .snapshot:
            if let snapshot = settings.snapshot {
                ResourceFixture(snapshot: snapshot)
            } else {
                ContentUnavailableView("Snapshot Unavailable", systemImage: "exclamationmark.triangle",
                                       description: Text("Choose another data source in Settings."))
            }
        case .live:
            session
        }
        #else
        session
        #endif
    }

    @ViewBuilder private var session: some View {
        if authManager.state.isSignedIn {
            AccountsView()
        } else {
            WelcomeView()
                .task {
                    #if DEBUG
                    guard !settings.testing else { return }
                    #endif
                    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
                          !Task.isCancelled else { return }
                    await authManager.restore()
                }
        }
    }
}

#if DEBUG
#Preview {
    RootView()
        .environment(CloudflareAuthManager())
        .environment(DebugSettings())
}
#endif
