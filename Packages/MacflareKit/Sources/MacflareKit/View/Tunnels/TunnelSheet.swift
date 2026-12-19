//
//  TunnelSheet.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

private extension QuickAccess {
    var label: String {
        switch self {
        case .anyone: String(localized: "Anyone With the Link", bundle: .module)
        case .addresses: String(localized: "Specific Email Addresses", bundle: .module)
        case .domains: String(localized: "Specific Email Domains", bundle: .module)
        }
    }
}

struct TunnelSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var form: TunnelSheetController
    @State private var authorization: Task<Void, Never>?

    init(form: TunnelSheetController) {
        _form = State(initialValue: form)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(form.action.id).font(.title2.bold())
            content.disabled(form.busy)
            Spacer(minLength: 0)
            if let message = form.message {
                Text(message).foregroundStyle(.red).textSelection(.enabled)
            }
            if form.blockedByConnectors {
                Text("Stop the active connectors, then preview deletion again.")
            } else if !form.missingScopes.isEmpty {
                Text("Requires \(permissionNames)").foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                if form.busy { ProgressView().controlSize(.small) }
                Spacer()
                if let authorization {
                    Button("Cancel") { authorization.cancel() }.keyboardShortcut(.cancelAction)
                } else {
                    actions.disabled(form.busy)
                }
            }
        }
        .interactiveDismissDisabled(form.busy)
        .padding(20)
        .frame(minWidth: 520, idealWidth: 640, minHeight: 370, idealHeight: 500)
        .task { if !form.loaded && !form.preview { await form.load() } }
        .onDisappear { authorization?.cancel() }
    }

    @ViewBuilder private var content: some View {
        Group {
            if let instructions = form.instructions {
                ScrollView { Text(instructions).font(.body.monospaced()).textSelection(.enabled) }
            } else if let latest = form.latest {
                Text("Changes overlap. Compare the latest version with your draft, then resolve the differences.")
                HStack {
                    VStack {
                        Text("Latest").bold()
                        ScrollView { Text(form.render(latest)).font(.body.monospaced()).textSelection(.enabled) }
                    }
                    VStack {
                        Text("Your Draft").bold()
                        TextEditor(text: $form.draft).font(.body.monospaced())
                    }
                }
                HStack {
                    Button("Use Latest") { form.draft = form.render(latest); form.resolve(latest) }
                    Button("Use Edited Draft") { form.resolve(latest) }
                }
            } else if form.preview {
                summary
            } else if form.loaded {
                editor
            } else if !form.busy && form.missingScopes.isEmpty {
                Button("Retry") { Task { await form.load() } }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        Button(form.instructions == nil && !form.committed ? "Cancel" : "Close") { dismiss() }
            .keyboardShortcut(.cancelAction)
        if form.latest == nil && form.instructions == nil {
            if form.preview && !form.committed { Button("Back") { form.preview = false; form.confirmation = "" } }
            if !form.missingScopes.isEmpty {
                Button("Update Access") {
                    authorization = Task {
                        await form.updateAccess()
                        authorization = nil
                    }
                }
            } else if form.loaded && !form.blockedByConnectors {
                Button(primary) {
                    let saving = form.preview
                    Task { if await form.advance(saving: saving) { dismiss() } }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(form.preview && form.deleting != nil && form.confirmation != form.deleting?.name && !form.committed)
            }
        }
    }

    private var permissionNames: String {
        form.missingScopes.sorted().map { scope in
            switch scope {
            case "argotunnel.read": String(localized: "Cloudflare Tunnel Read", bundle: .module)
            case "argotunnel.write": String(localized: "Cloudflare Tunnel Write", bundle: .module)
            case "dns.read": String(localized: "DNS Read", bundle: .module)
            case "dns.write": String(localized: "DNS Write", bundle: .module)
            case "zone.read": String(localized: "Zone Read", bundle: .module)
            default: scope
            }
        }.formatted(.list(type: .and))
    }

    private var primary: String {
        if form.committed { return String(localized: "Retry DNS", bundle: .module) }
        if !form.preview { return String(localized: "Preview", bundle: .module) }
        switch form.action {
        case .quick, .connect: return String(localized: "Start Tunnel", bundle: .module)
        case .delete: return String(localized: "Delete From Cloudflare", bundle: .module)
        case .remove: return String(localized: "Remove From This Mac", bundle: .module)
        case .file:
            return form.changes.isEmpty ? String(localized: "Save on This Mac", bundle: .module)
                : String(localized: "Save Configuration and DNS", bundle: .module)
        case .boot: return String(localized: "Export Service", bundle: .module)
        default: return String(localized: "Save", bundle: .module)
        }
    }

    @ViewBuilder private var editor: some View {
        switch form.action {
        case .quick:
            Form {
                TextField("Local Service", text: $form.origin)
                Picker("Access", selection: $form.access) {
                    Text("Choose Access").tag(nil as QuickAccess?)
                    ForEach(QuickAccess.allCases) { Text($0.label).tag(Optional($0)) }
                }
                if let access = form.access, access != .anyone {
                    TextField(access == .domains ? "Domains" : "Email Addresses", text: $form.audience,
                              prompt: Text(access == .domains ? "example.com" : "name@example.com"))
                }
            }.formStyle(.grouped)
        case .connect:
            SecureField("Tunnel Token", text: $form.connectorToken)
            Text("Only use a token you trust. The tunnel owner controls which services on this Mac become reachable.")
            Text(KeychainStore.signedApplicationID == nil
                ? "This build keeps the token in memory until you quit."
                : "Macflare saves the token in this Mac’s Keychain when you start the connector.")
            .foregroundStyle(.secondary)
        case .create:
            Form {
                TextField("Tunnel Name", text: $form.name)
                Picker("Configuration", selection: $form.local) {
                    Text("Cloudflare").tag(false)
                    Text("This Mac").tag(true)
                }
            }.formStyle(.grouped)
        case .rename:
            TextField("Tunnel Name", text: $form.name)
        case .config, .file:
            TunnelEditor(source: $form.draft, local: form.localFile != nil)
            if form.canEditDNS { Toggle("Include DNS Changes", isOn: $form.dns) }
            else { Text("Local settings only. Sign in to the matching account to manage DNS.").foregroundStyle(.secondary) }
        case .routes:
            PrivateRouteForm(routes: form.routes, selection: $form.selection, target: $form.target, network: $form.network,
                             virtualNetwork: $form.virtualNetwork, comment: $form.comment, removing: $form.removing)
        case let .delete(item):
            Text(item.name).bold()
            Text("Deleting this tunnel affects every connected machine. Stop its connectors first.")
            Toggle("Include DNS Changes", isOn: $form.dns)
        case let .remove(row):
            Text("Remove \(row.title)’s local configuration, saved connector access, and login registration. Cloudflare and other Macs are unaffected.")
        case let .boot(row):
            Text("Export a launch daemon for \(row.title). An administrator must install it with a standalone copy of cloudflared. The configuration and credentials must be readable before login.")
        }
    }

    @ViewBuilder private var summary: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if form.committed { Text("Tunnel change saved. Remaining DNS changes").bold() }
                else {
                    switch form.action {
                    case .quick:
                        Text(form.origin).bold()
                        Text(form.access?.label ?? "")
                        if form.access != .anyone { Text(form.audience) }
                        Text("Sharing continues after you quit Macflare. Stop the tunnel to expire its link.")
                    case .connect:
                        Text("Tunnel ID").bold()
                        Text(form.name).font(.body.monospaced())
                        Text("This connector will keep running after you quit Macflare.")
                    case .create:
                        Text("Create \(form.name) · \(form.local ? "This Mac" : "Cloudflare")")
                    case let .rename(row): Text("\(row.name) → \(form.name)")
                    case .config, .file:
                        HStack(alignment: .top) {
                            VStack(alignment: .leading) {
                                Text("Current").bold()
                                Text(form.localFile?.source ?? form.base.json).font(.caption.monospaced())
                            }
                            Divider()
                            VStack(alignment: .leading) {
                                Text("Proposed").bold()
                                Text(form.draft).font(.caption.monospaced())
                            }
                        }
                    case .routes:
                        Text(form.removing ? "Remove \(form.oldRoute?.target ?? "")" : "\(form.oldRoute?.target ?? "New Route") → \(form.target)")
                        if form.network { Text(form.virtualNetwork.isEmpty ? "Default Virtual Network" : form.virtualNetwork) }
                        Text(form.comment)
                    case let .delete(row):
                        Text("\(row.name) · \(row.status ?? "Unknown")").bold()
                        LabeledContent("Connectors", value: form.connectors.count.formatted())
                        ForEach(form.connectors) { connector in
                            Text(([connector.id] + connector.locations).joined(separator: " · "))
                        }
                        ForEach(form.base.hosts.sorted(), id: \.self) { Text($0) }
                        ForEach(form.routes) { Text($0.target) }
                        if !row.remote { Text("Deletion leaves local configuration files on each Mac.") }
                        if !form.dns { Text("DNS records will remain unchanged.") }
                        else if !form.blockedByConnectors { Text("DNS coverage is limited to zones available to this account.") }
                    case let .remove(row):
                        Text("Remove \(row.title) from this Mac only.")
                        ForEach(row.files) { Text($0.url.path) }
                    case let .boot(row): Text("Export a startup service for \(row.title).")
                    }
                }
                ForEach(form.changes) { change in
                    Text("\(change.removing ? "Remove" : "Create") CNAME · \(change.id) → \(change.record.content)")
                }
            }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }
        if let deleting = form.deleting, !form.committed, !form.blockedByConnectors, form.missingScopes.isEmpty {
            TextField("Type \(deleting.name) to confirm", text: $form.confirmation)
                .textFieldStyle(.roundedBorder)
        }
    }
}
