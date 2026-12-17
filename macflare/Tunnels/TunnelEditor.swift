//
//  TunnelEditor.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

struct TunnelEditor: View {
    @Binding var source: String
    let local: Bool
    @State private var raw = false
    @State private var error: String?

    var body: some View {
        VStack {
            Picker("Editor", selection: $raw) {
                Text("Settings").tag(false)
                Text(local ? "YAML" : "JSON").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
            if raw {
                TextEditor(text: $source)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .border(.quaternary)
            } else if let value = try? TunnelYAML.decode(source) {
                Form {
                    Section("Public Hostnames") {
                        ForEach(value.routes.indices, id: \.self) { i in
                            let fallback = i == value.routes.count - 1
                            VStack(alignment: .leading) {
                                if !fallback {
                                    TextField("Hostname", text: string(value, i, "hostname"))
                                    TextField("Path", text: string(value, i, "path"))
                                }
                                TextField(fallback ? "Catch-All Service" : "Service", text: string(value, i, "service"))
                                DisclosureGroup("Advanced") {
                                    TextField("Origin Server Name", text: string(value, i, "originServerName", advanced: true))
                                    Toggle("Skip TLS Verification", isOn: flag(value, i, "noTLSVerify"))
                                    TextField("HTTP Host Header", text: string(value, i, "httpHostHeader", advanced: true))
                                    Toggle("HTTP/2 to Origin", isOn: flag(value, i, "http2Origin"))
                                    timeout("Connect Timeout", value, i, "connectTimeout")
                                    timeout("Keep-Alive Timeout", value, i, "keepAliveTimeout")
                                    TextField("Proxy Type", text: string(value, i, "proxyType", advanced: true))
                                }
                                if !fallback {
                                    HStack {
                                        Button("Move Up", systemImage: "arrow.up") { change { $0.swapAt(i, i - 1) } }
                                            .disabled(i == 0)
                                        Button("Move Down", systemImage: "arrow.down") { change { $0.swapAt(i, i + 1) } }
                                            .disabled(i + 2 >= value.routes.count)
                                        Spacer()
                                        Button("Remove Route", systemImage: "minus.circle", role: .destructive) {
                                            change { $0.remove(at: i) }
                                        }
                                    }.labelStyle(.iconOnly)
                                }
                            }
                        }
                        Button("Add Public Hostname", systemImage: "plus") {
                            change {
                                if $0.isEmpty { $0 = TunnelValue.emptyConfig.routes }
                                $0.insert(.object(["hostname": .string(""), "service": .string("http://localhost:3000")]),
                                          at: $0.count - 1)
                            }
                        }
                    }
                }.formStyle(.grouped)
            } else {
                ContentUnavailableView("Check \(local ? "YAML" : "JSON") Syntax", systemImage: "doc.text")
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
    }

    private func change(_ transform: (inout [TunnelValue]) -> Void) {
        do {
            var doc = try TunnelYAML.decode(source)
            transform(&doc.routes)
            let updated = local ? TunnelYAML.encode(doc) + "\n" : doc.json
            guard try TunnelYAML.decode(updated) == doc else { throw TunnelYAML.unsupported }
            source = updated
            error = nil
        } catch { self.error = "Cannot update this document safely. Review the raw configuration." }
    }

    private func field(_ value: TunnelValue, _ i: Int, _ key: String, _ advanced: Bool) -> Binding<TunnelValue?> {
        Binding(get: {
            guard value.routes.indices.contains(i) else { return nil }
            let rule = value.routes[i]
            return advanced ? rule["originRequest"]?[key] : rule[key]
        }, set: { newValue in
            change { routes in
                guard routes.indices.contains(i) else { return }
                if advanced {
                    var options = routes[i]["originRequest"] ?? .object([:])
                    options[key] = newValue
                    routes[i]["originRequest"] = options
                } else {
                    routes[i][key] = newValue
                }
            }
        })
    }

    private func string(_ value: TunnelValue, _ i: Int, _ key: String, advanced: Bool = false) -> Binding<String> {
        let item = field(value, i, key, advanced)
        return Binding(get: { item.wrappedValue?.text ?? "" }, set: { item.wrappedValue = $0.isEmpty ? nil : .string($0) })
    }

    @ViewBuilder private func timeout(_ title: LocalizedStringKey, _ value: TunnelValue, _ i: Int, _ key: String) -> some View {
        if local {
            TextField(title, text: string(value, i, key, advanced: true))
        } else {
            TextField(title, value: timeoutSeconds(value, i, key), format: .number.grouping(.never))
        }
    }

    func timeoutSeconds(_ value: TunnelValue, _ i: Int, _ key: String) -> Binding<Int?> {
        let item = field(value, i, key, true)
        return Binding(get: {
            guard case let .number(seconds) = item.wrappedValue else { return nil }
            return Int(exactly: NSDecimalNumber(decimal: seconds))
        }, set: { seconds in
            item.wrappedValue = seconds.map { .number(Decimal($0)) }
        })
    }

    private func flag(_ value: TunnelValue, _ i: Int, _ key: String) -> Binding<Bool> {
        let item = field(value, i, key, true)
        return Binding(get: { item.wrappedValue == .bool(true) }, set: { item.wrappedValue = .bool($0) })
    }
}

struct PrivateRouteForm: View {
    let routes: [PrivateRoute]
    @Binding var selection: String?
    @Binding var target: String
    @Binding var network: Bool
    @Binding var virtualNetwork: String
    @Binding var comment: String
    @Binding var removing: Bool

    var body: some View {
        Form {
            Picker("Route", selection: $selection) {
                Text("Add Route").tag(nil as String?)
                ForEach(routes) { route in
                    Text([route.target, route.virtual_network_id].compactMap { $0 }.joined(separator: " · ")).tag(route.id)
                }
            }.onChange(of: selection) {
                let route = routes.first { $0.id == selection }
                network = route?.network != nil
                virtualNetwork = route?.virtual_network_id ?? ""
                comment = route?.comment ?? ""
                target = route?.target ?? ""
                removing = false
            }
            Picker("Type", selection: $network) {
                Text("Private Hostname").tag(false)
                Text("Private IP Range").tag(true)
            }.disabled(selection != nil)
            Group {
                TextField(network ? "IP Range (CIDR)" : "Private Hostname", text: $target)
                if network { TextField("Virtual Network ID", text: $virtualNetwork, prompt: Text("Default")) }
                TextField("Comment", text: $comment)
            }.disabled(removing)
            if selection != nil { Toggle("Remove Route", isOn: $removing) }
        }.formStyle(.grouped)
    }
}
