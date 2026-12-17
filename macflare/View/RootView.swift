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

    @State private var tunnels = false

    var body: some View {
        workspace.toolbar {
            ToolbarItem(id: "workspace", placement: .principal) {
                Picker("Workspace", selection: $tunnels) {
                    Text("Resources").tag(false)
                    Text("Tunnels").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("workspacePicker")
            }
        }
    }

    @ViewBuilder private var workspace: some View {
        #if DEBUG
        switch settings.source {
        case .fixture:
            if tunnels { TunnelsView(account: nil, fixture: true) } else { ResourceFixture() }
        case .snapshot:
            if tunnels { TunnelsView(account: nil, fixture: true) } else if let snapshot = settings.snapshot {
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
            AccountsView(tunnels: $tunnels)
        } else {
            Group {
                if tunnels { TunnelsView(account: nil) }
                else { WelcomeView() }
            }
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
