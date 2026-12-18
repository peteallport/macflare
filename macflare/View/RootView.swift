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

enum Workspace {
    case resources, tunnels
}

struct RootView: View {
    @Environment(CloudflareAuthManager.self) private var authManager

    #if DEBUG
    @Environment(DebugSettings.self) private var settings
    #endif

    @State private var section = Workspace.resources

    var body: some View {
        workspace.modifier(ResourceHeader(section: section))
    }

    @ViewBuilder private var workspace: some View {
        #if DEBUG
        switch settings.source {
        case .fixture, .snapshot:
            let snapshot = settings.source == .snapshot ? settings.snapshot : nil
            if settings.source == .snapshot && snapshot == nil {
                WorkspaceNavigation(section: $section, fixture: true) {
                    ContentUnavailableView("Snapshot Unavailable", systemImage: "doc.text")
                }
            } else {
                ResourceFixture(section: $section, snapshot: snapshot)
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
            AccountsView(section: $section)
        } else {
            WorkspaceNavigation(section: $section) { WelcomeView() }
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

/// Keep local tunnels reachable during sign-in, account loading, and offline use.
struct WorkspaceNavigation<Resources: View>: View {
    @Binding var section: Workspace
    var account: CloudflareAccount?
    var fixture = false
    var rows: [Resource]?
    var tokens: Binding<[SearchToken]> = .constant([])
    @ViewBuilder let resources: () -> Resources
    @State private var sidebarWidth = WorkspacePanel.sidebar.preferredWidth()
    @AppStorage("debug.showTagKeys") private var showKeys = true
    @SceneStorage("keysExpanded") private var keysExpanded = true

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { Optional(section) }, set: { if let value = $0 { section = value } })) {
                Label("Resources", systemImage: "square.grid.2x2")
                    .badge(rows?.count ?? 0).tag(Workspace.resources)
                Label("Tunnels", systemImage: "network").tag(Workspace.tunnels)
                if section == .resources, showKeys, let rows {
                    Section("Tags", isExpanded: $keysExpanded) {
                        SidebarTags(rows: rows, tokens: tokens).selectionDisabled()
                    }
                }
            }
            .listStyle(.sidebar)
            .monospacedDigit()
            .navigationSplitViewColumnWidth(min: 155, ideal: sidebarWidth, max: 360)
            .background { WorkspacePanel.sidebar.trackWidth($sidebarWidth) }
        } detail: {
            switch section {
            case .resources: resources()
            case .tunnels: TunnelsView(account: account, fixture: fixture)
            }
        }
        .modifier(TablePreference(key: WorkspacePanel.sidebar.key, value: $sidebarWidth, enabled: account != nil))
    }
}

#if DEBUG
#Preview {
    RootView()
        .environment(CloudflareAuthManager())
        .environment(DebugSettings())
}
#endif
