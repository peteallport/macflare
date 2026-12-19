//
//  CommunityScene.swift
//  macflare
//
//  Created by Peter C. Allport on 6/24/25.
//

import AppKit
import SwiftUI

@MainActor
public struct CommunityScene: Scene {
    public init() {}

    #if MACFLARE_SWAPIFY && !DEBUG
    #error("Swapify is restricted to Debug builds.")
    #elseif MACFLARE_SWAPIFY
    @State private var authManager = CloudflareAuthManager(configuration: .init(clientID: ""))
    #else
    @State private var authManager = CloudflareAuthManager()
    #endif

    #if DEBUG
    @State private var settings = DebugSettings()
    #endif

    nonisolated static var editionName: String {
        String(localized: "Community Edition", bundle: .module)
    }

    private func showAboutPanel() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let edition = NSAttributedString(string: Self.editionName, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: edition])
    }

    public var body: some Scene {
        // Keep AppKit’s frame autosave name stable across toolbar changes and rebuilds.
        WindowGroup(id: "resources") {
            #if DEBUG
            MacflareRootView(authManager: authManager, settings: settings)
            #else
            MacflareRootView(authManager: authManager)
            #endif
        }
        .defaultSize(width: 1100, height: 700)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Macflare", action: showAboutPanel)
            }
            SidebarCommands()
            MacflareCommands()
            #if DEBUG
            CommandMenu("Development") {
                if let build = DevelopmentBuild() {
                    Text("Branch: \(build.branch)")
                    Text("Commit: \(build.revision)")
                    Text("Worktree: \(build.worktree)")
                    Text("Built: \(build.builtAt)")
                    Divider()
                }
                SessionRefreshButton()
            }
            #endif
        }
        #if DEBUG
        Settings {
            DebugSettingsView(settings: settings)
                .disabled(authManager.state.isAuthenticating)
        }
        #endif
    }
}

#if DEBUG
/// The active window must be showing a live account. A signed-in sibling window
/// must never enable this command over a simulated workspace.
private struct ActiveLiveSessionKey: FocusedValueKey {
    typealias Value = CloudflareAuthManager
}

extension FocusedValues {
    var activeLiveSession: CloudflareAuthManager? {
        get { self[ActiveLiveSessionKey.self] }
        set { self[ActiveLiveSessionKey.self] = newValue }
    }
}

private struct SessionRefreshButton: View {
    @FocusedValue(\.activeLiveSession) private var session

    var body: some View {
        Button("Refresh Cloudflare Session") {
            guard let session, session.state.isSignedIn, !session.isLoadingAccounts else { return }
            Task { await session.loadAccounts(forceRefresh: true) }
        }
        .disabled(session?.state.isSignedIn != true || session?.isLoadingAccounts == true)
    }
}
#endif
