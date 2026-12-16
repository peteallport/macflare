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

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(authManager)
                #if DEBUG
                .environment(settings)
                .toolbar {
                    ToolbarItem {
                        SettingsLink {
                            Label(settings.source.rawValue, systemImage: "gearshape")
                                .labelStyle(.titleAndIcon)
                        }
                        .help("Data Source and Sidebar Sections")
                        .disabled(authManager.state.isAuthenticating)
                    }
                }
                #endif
                .workspaceMaterial()
                .frame(minWidth: 780, minHeight: 520)
        }
        .defaultSize(width: 1100, height: 700)
        .commands {
            SidebarCommands()
            ResourceCommands()
            #if DEBUG
            CommandMenu("Development") {
                if let build = DevelopmentBuild() {
                    Text("Branch: \(build.branch)")
                    Text("Commit: \(build.revision)")
                    Text("Worktree: \(build.worktree)")
                    Text("Built: \(build.builtAt)")
                    Divider()
                }
                Button("Refresh Cloudflare Session") {
                    Task { await authManager.loadAccounts(forceRefresh: true) }
                }
                .disabled(settings.source != .live || !authManager.state.isSignedIn || authManager.isLoadingAccounts)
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

extension View {
    @ViewBuilder func workspaceMaterial() -> some View {
        if #available(macOS 15, *) {
            containerBackground(.ultraThinMaterial, for: .window)
        } else {
            background(VisualEffectView().ignoresSafeArea())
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
