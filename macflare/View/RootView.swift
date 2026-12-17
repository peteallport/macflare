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

enum Workspace: String, CaseIterable {
    case resources = "Resources"
    case tunnels = "Tunnels"
    case map = "Resource Map"
}

struct RootView: View {
    @Environment(CloudflareAuthManager.self) private var authManager

    #if DEBUG
    @Environment(DebugSettings.self) private var settings
    #endif

    @State private var section = Workspace.resources

    var body: some View {
        workspace.toolbar {
            ToolbarItem(id: "workspace", placement: .principal) {
                Picker("Workspace", selection: $section) {
                    ForEach(Workspace.allCases, id: \.self) { Text($0.rawValue).tag($0) }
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
        case .fixture, .snapshot:
            let snapshot = settings.source == .snapshot ? settings.snapshot : nil
            if section == .tunnels {
                TunnelsView(account: nil, fixture: true)
            } else if settings.source == .snapshot && snapshot == nil {
                ContentUnavailableView("Snapshot Unavailable", systemImage: "doc.text")
            } else if section == .map {
                ResourceMapView(snapshot: snapshot, fixture: settings.source == .fixture)
            } else {
                ResourceFixture(snapshot: snapshot)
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
            AccountsView(section: section)
        } else {
            Group {
                if section != .resources { TunnelsView(account: nil, mapOnly: section == .map).id(section) }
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
