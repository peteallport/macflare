//
//  MacflareRootView.swift
//  macflare
//
//  Created by Peter C. Allport on 6/24/25.
//

import SwiftUI

/// The owning app selects its registration before constructing the session.
@MainActor
public struct MacflareRootView: View {
    private var retryRegistration: (() -> Void)?
    private var onLiveWorkspace: (() -> Void)?
    @State private var authManager: CloudflareAuthManager
    #if DEBUG
    @State private var settings = DebugSettings()
    #endif

    /// Use nil for local configuration and an empty string for an unconfigured host.
    public init(registration: String? = nil, readScopes: [String] = [], retryRegistration: (() -> Void)? = nil, onLiveWorkspace: (() -> Void)? = nil) {
        self.onLiveWorkspace = onLiveWorkspace
        self.retryRegistration = retryRegistration
        var config = registration.map { CloudflareOAuthConfig(clientID: $0) } ?? .live
        if registration != nil { config.includeRegisteredReads(readScopes.joined(separator: " ")) }
        _authManager = State(initialValue: CloudflareAuthManager(configuration: config))
    }

    #if DEBUG
    init(authManager: CloudflareAuthManager, settings: DebugSettings) {
        _authManager = State(initialValue: authManager)
        _settings = State(initialValue: settings)
    }
    #else
    init(authManager: CloudflareAuthManager) {
        _authManager = State(initialValue: authManager)
    }
    #endif

    public var body: some View {
        RootView(retryRegistration: retryRegistration, onLiveWorkspace: onLiveWorkspace)
            .modifier(MacflareTools())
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
}

public struct MacflareCommands: Commands {
    public init() {}

    public var body: some Commands {
        ResourceCommands()
        MacflareToolCommands()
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
