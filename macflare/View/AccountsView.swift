//
//  AccountsView.swift
//  macflare
//
//  Created by Peter C. Allport on 10/16/26.
//

import SwiftUI

extension CustomizableToolbarContent {
    @ToolbarContentBuilder func toolbarControlMargins() -> some CustomizableToolbarContent {
        #if compiler(>=6.4)
        if #available(macOS 27, *) {
            contentMarginsRemoved()
        } else {
            self
        }
        #else
        self
        #endif
    }
}

extension View {
    func toolbarTextLabel() -> some View {
        // Keep the added space inside the native control's pressed region.
        padding(.horizontal, 6).frame(minHeight: 36)
    }
}

struct ToolbarSelectionMenu<Content: View>: View {
    let title: Text
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu(content: content) {
            title.lineLimit(1).truncationMode(.middle).toolbarTextLabel()
        }
        .menuStyle(.button)
        .menuIndicator(.visible)
    }
}

struct AccountsView: View {
    @Environment(CloudflareAuthManager.self) private var auth
    let section: Workspace
    @State private var selected: String?
    @State private var store = ResourceStore()

    var body: some View {
        VStack(spacing: 0) {
            if let notice = auth.sessionNotice { Text(notice).padding() }
            if let error = auth.accountError { Text(error).foregroundStyle(.secondary).padding() }
            if let account = auth.accounts.first(where: { $0.id == selected }) ?? auth.accounts.first {
                Group {
                    switch section {
                    case .tunnels:
                        TunnelsView(account: account).id(account.id)
                    case .map:
                        ResourceMapView(account: account, store: store).id(account.id)
                    case .resources:
                        ResourceWorkspace(account: account.id, store: store, remember: true, access: auth) { id in
                            try await auth.makeAPIClient().inventory(account: id, name: account.name, preview: store.preview(for: id))
                        }
                        .id(account.id)
                    }
                }
                .toolbar {
                    ToolbarItem(id: "account", placement: .navigation) {
                        ToolbarSelectionMenu(title: Text(account.name)) {
                            Picker("Account", selection: Binding(get: { account.id }, set: { selected = $0 })) {
                                ForEach(auth.accounts) { item in Text(item.name).tag(item.id) }
                            }.pickerStyle(.inline)
                            Divider()
                            accountActions
                        }
                        .help(account.name)
                    }
                    .toolbarControlMargins()
                }
            } else if section != .resources {
                TunnelsView(account: nil, mapOnly: section == .map).id(section)
            } else if auth.isLoadingAccounts {
                ProgressView("Loading accounts")
            } else {
                ContentUnavailableView("No Accounts Available", systemImage: "cloud",
                                       description: Text("Check your Cloudflare access and refresh accounts."))
                HStack { accountActions }.padding()
            }
        }
        .onChange(of: auth.accounts, initial: true) {
            let ids = Set(auth.accounts.map(\.id))
            store.retain(accounts: ids)
            if !ids.contains(selected ?? "") { selected = auth.accounts.first?.id }
        }
    }

    @ViewBuilder private var accountActions: some View {
        Button("Refresh Accounts") { Task { await auth.loadAccounts() } }
            .disabled(auth.isLoadingAccounts)
        if let account = auth.accounts.first(where: { $0.id == selected }) ?? auth.accounts.first {
            Button("Update Access", systemImage: "key") { Task { await auth.updateAccess(account: account.id) } }
                .disabled(auth.updatingAccess || auth.isLoadingAccounts)
        }
        Button("Sign Out") { Task { await auth.signOut() } }
    }
}
