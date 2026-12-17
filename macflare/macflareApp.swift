//
//  macflareApp.swift
//  macflare
//
//  Created by Peter C. Allport on 6/24/25.
//

import SwiftUI

@main
enum MacflareEntry {
    @MainActor static func main() async {
        if CommandLine.arguments.dropFirst() == ["--tunnel-login"] {
            await ConnectorRunner.shared.runAtLogin()
        } else {
            MacflareApp.main()
        }
    }
}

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
        // Keep AppKit’s frame autosave name stable across toolbar changes and rebuilds.
        WindowGroup(id: "resources") {
            RootView()
                .environment(authManager)
                #if DEBUG
                .environment(settings)
                #endif
                .toolbar(id: "resources") {
                    ToolbarItem(id: "copy-rows") { CopyRowsButton() }
                        .defaultCustomization(.hidden)
                    #if DEBUG
                    ToolbarItem(id: "data-source") {
                        SettingsLink {
                            Label(settings.source.rawValue, systemImage: "gearshape")
                                .labelStyle(.titleAndIcon)
                                .toolbarTextLabel()
                        }
                        .help("Data Source and Sidebar Sections")
                        .disabled(authManager.state.isAuthenticating)
                    }
                    .toolbarControlMargins()
                    #endif
                }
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

struct ResourceActions {
    let copy: (() -> Void)?
    let grouping: Binding<ResourceGrouping>
    let keys: [String]
    let inspector: Binding<Bool>
    let reset: () -> Void
}

private struct ActionsKey: FocusedValueKey {
    typealias Value = ResourceActions
}

private struct FindResourceKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var resourceActions: ResourceActions? {
        get { self[ActionsKey.self] }
        set { self[ActionsKey.self] = newValue }
    }

    var findResource: (() -> Void)? {
        get { self[FindResourceKey.self] }
        set { self[FindResourceKey.self] = newValue }
    }
}

private struct CopyRowsButton: View {
    @FocusedValue(\.resourceActions) private var actions

    var body: some View {
        Button("Copy Rows", systemImage: "doc.on.doc") { actions?.copy?() }
            .disabled(actions?.copy == nil)
    }
}

private struct ResourceCommands: Commands {
    @FocusedValue(\.resourceActions) private var actions
    @FocusedValue(\.findResource) private var find

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Toggle("Show Inspector", isOn: actions?.inspector ?? .constant(false))
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(actions == nil)
            ResourceGroupingPicker(grouping: actions?.grouping ?? .constant(.none), keys: actions?.keys ?? [])
                .disabled(actions == nil)
            Button("Reset Table Layout") { actions?.reset() }.disabled(actions == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("Copy Rows") { actions?.copy?() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(actions?.copy == nil)
            Button("Find Resource") { find?() }
                .keyboardShortcut("f")
                .disabled(find == nil)
        }
    }
}
