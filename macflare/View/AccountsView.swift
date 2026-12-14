//
//  AccountsView.swift
//  macflare
//
//  Created by Peter C. Allport on 10/16/26.
//

import SwiftUI

struct AccountsView: View {
    @Environment(CloudflareAuthManager.self) private var auth
    @State private var selected: String?
    @State private var store = ResourceStore()

    var body: some View {
        VStack(spacing: 0) {
            if let notice = auth.sessionNotice { Text(notice).padding() }
            if let error = auth.accountError { Text(error).foregroundStyle(.secondary).padding() }
            if let account = auth.accounts.first(where: { $0.id == selected }) ?? auth.accounts.first {
                ResourceWorkspace(account: account.id, store: store) { id in
                    try await auth.makeAPIClient().inventory(account: id, name: account.name, preview: store.preview(for: id))
                }
                .id(account.id)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Picker("Account", selection: Binding(get: { account.id }, set: { selected = $0 })) {
                            ForEach(auth.accounts) { item in
                                Text(item.name).tag(item.id)
                            }
                        }
                        .labelsHidden()
                        .help(account.name)
                    }
                }
            } else if auth.isLoadingAccounts {
                ProgressView("Loading accounts…")
            } else {
                ContentUnavailableView("No Accounts Available", systemImage: "cloud",
                                       description: Text("Check your Cloudflare access and refresh accounts."))
            }
        }
        .onChange(of: auth.accounts, initial: true) {
            let ids = Set(auth.accounts.map(\.id))
            store.retain(accounts: ids)
            if !ids.contains(selected ?? "") { selected = auth.accounts.first?.id }
        }
        .toolbar {
            ToolbarItem {
                Menu("Account Options", systemImage: "person.crop.circle") {
                    Button("Refresh Accounts") { Task { await auth.loadAccounts() } }
                        .disabled(auth.isLoadingAccounts)
                    Button("Sign Out") { Task { await auth.signOut() } }
                }
            }
        }
    }
}
