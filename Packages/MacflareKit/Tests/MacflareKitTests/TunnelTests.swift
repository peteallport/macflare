//
//  TunnelTests.swift
//  MacflareKitTests
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI
import Testing
@testable import MacflareKit

struct TunnelTests {
    private let id = "00000000-0000-4000-8000-000000000001"
    private var yaml: String {
        """
        tunnel: \(id)
        credentials-file: /tmp/example.json
        ingress:
          - hostname: demo.example.test
            service: http://localhost:3000
            originRequest:
              http2Origin: true
              connectTimeout: 15s
          - service: http_status:404
        """
    }

    @MainActor @Test func signedOutTokenPreviewUsesOnlyTunnelIdentity() throws {
        let secret = Data(repeating: 1, count: 32).base64EncodedString()
        let token = try JSONEncoder().encode(["a": "fixture", "t": id, "s": secret]).base64EncodedString()
        #expect(try ConnectorSetup.tunnelID(for: token) == id)
        let missing = try JSONEncoder().encode(["a": "fixture", "t": id]).base64EncodedString()
        for invalid in ["", id, missing, token + "!", String(repeating: "a", count: 16384)] {
            #expect(throws: TunnelProblem.self) { try ConnectorSetup.tunnelID(for: invalid) }
        }
    }

    @Test func yamlRoundTrip() throws {
        let doc = try TunnelYAML.decode(yaml).validated()
        #expect(doc.routes.count == 2)
        #expect(doc.routes.first?["originRequest"]?["http2Origin"] == .bool(true))
        #expect(doc.routes.first?["originRequest"]?["connectTimeout"] == .string("15s"))
        #expect(doc.hosts == ["demo.example.test"])
        #expect(try TunnelYAML.decode(TunnelYAML.encode(doc)) == doc)
        #expect(try TunnelYAML.decode(doc.json) == doc)
        #expect(try TunnelYAML.decode("ingress:\n- service: http_status:404\nother: 3")["other"] == .number(3))
        #expect(throws: TunnelProblem.self) { try TunnelYAML.decode("tunnel: a\ntunnel: b") }
        #expect(throws: TunnelProblem.self) { try TunnelYAML.decode("value: &reference 1") }
        #expect(throws: TunnelProblem.self) {
            try TunnelYAML.decode("ingress:\n- hostname: app.example.test\n  service: http://localhost").validated()
        }
    }

    @MainActor @Test func remoteTimeoutsReadWriteAndClearIntegerSeconds() throws {
        var source = #"{"ingress":[{"service":"http_status:404","originRequest":{"connectTimeout":10,"keepAliveTimeout":90}}]}"#
        let editor = TunnelEditor(source: Binding(get: { source }, set: { source = $0 }), local: false)
        for (key, initial) in [("connectTimeout", 10), ("keepAliveTimeout", 90)] {
            let binding = editor.timeoutSeconds(try TunnelYAML.decode(source), 0, key)
            #expect(binding.wrappedValue == initial)
            binding.wrappedValue = 15
            let saved = try JSONDecoder().decode(TunnelValue.self, from: Data(source.utf8))
            #expect(saved.routes[0]["originRequest"]?[key] == .number(15))
            binding.wrappedValue = nil
            #expect(try TunnelYAML.decode(source).routes[0]["originRequest"]?[key] == nil)
        }
    }

    @Test func independentRoutesMergeAndOverlapsFailClosed() throws {
        let base = try TunnelYAML.decode(yaml)
        var draft = base
        draft.routes[0]["service"] = .string("http://localhost:4000")
        var latest = base
        latest.routes.insert(.object(["hostname": .string("two.example.test"), "service": .string("http://localhost:8080")]), at: 1)
        latest["future"] = .string("preserve")
        let merged = try #require(try TunnelValue.merge(base, draft, latest))
        #expect(merged.routes.count == 3)
        #expect(merged.routes.first == draft.routes.first)
        #expect(merged.routes.last == latest.routes.last)
        #expect(merged["future"] == latest["future"])
        latest.routes[0]["service"] = .string("http://localhost:5000")
        #expect(throws: TunnelProblem.changed) { try TunnelValue.merge(base, draft, latest) }
        latest.routes.removeFirst()
        #expect(throws: TunnelProblem.changed) { try TunnelValue.merge(base, draft, latest) }
    }

    @Test func externalFileChangeBlocksStaleSave() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".yml")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(yaml.utf8).write(to: url)
        let file = try TunnelFile.read(url)
        try file.save(yaml + "\nloglevel: warn")
        #expect(throws: TunnelProblem.changed) { try file.save(yaml) }
        #expect(try TunnelFile.read(url).source.hasSuffix("warn"))
    }

    @Test func connectorUsesOnlyTheSelectedTunnelAndGrantedCredentials() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let configs = root.appending(path: "configs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: configs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let credential = LocalCredential(AccountTag: "fixture", TunnelID: id, TunnelSecret: Data(repeating: 1, count: 32).base64EncodedString())
        let adjacent = configs.appending(path: id + ".json")
        try JSONEncoder().encode(credential).write(to: adjacent)
        let url = configs.appending(path: "config.yml")
        func file(_ path: String?) throws -> TunnelFile {
            let source = yaml.replacingOccurrences(of: "credentials-file: /tmp/example.json",
                                                   with: path.map { "credentials-file: " + $0 } ?? "")
            try Data(source.utf8).write(to: url)
            return try TunnelFile.read(url)
        }
        for path in [nil, adjacent.lastPathComponent, adjacent.path] {
            let external = try file(path)
            let input = try external.connectorConfiguration(grants: [])
            let config = try JSONDecoder().decode(TunnelValue.self, from: input)
            #expect(config["credentials-file"] == nil)
            #expect(config["tunnel"]?.text == id)
            #expect(config.hosts == ["demo.example.test"])
            let contents = try #require(config["credentials-contents"]?.text)
            let embedded = try JSONDecoder().decode(LocalCredential.self, from: Data(contents.utf8))
            #expect(embedded.TunnelID == id)
            #expect(embedded.TunnelSecret == credential.TunnelSecret)
            #expect(try TunnelFile.read(url) == external)
        }
        let outside = root.appending(path: "outside.json")
        try FileManager.default.moveItem(at: adjacent, to: outside)
        let separate = try file(outside.path)
        #expect(throws: TunnelProblem.self) { try separate.connectorConfiguration(grants: []) }
        _ = try separate.connectorConfiguration(grants: [root])
        try FileManager.default.createSymbolicLink(at: adjacent, withDestinationURL: outside)
        let linked = try file(adjacent.path)
        #expect(throws: TunnelProblem.self) { try linked.connectorConfiguration(grants: []) }
        let other = LocalCredential(AccountTag: "fixture", TunnelID: UUID().uuidString, TunnelSecret: credential.TunnelSecret)
        try JSONEncoder().encode(other).write(to: outside)
        #expect(throws: TunnelProblem.self) { try separate.connectorConfiguration(grants: [root]) }
    }

    @Test func discoveryUsesIdentityAndSeparatesHealth() throws {
        let a = NamedTunnel(id: id, name: "Demo", status: "healthy")
        let b = NamedTunnel(id: UUID().uuidString, name: "Demo")
        let file = TunnelFile(url: URL(filePath: "/tmp/config.yml"), tunnel: id, source: yaml)
        let other = TunnelFile(url: URL(filePath: "/tmp/other.yml"), tunnel: "Demo", source: "")
        let quick = ConnectorObservation(port: 20241, tunnel: nil, connector: nil,
                                         quick: ConnectorObservation.quickURL("sample.trycloudflare.com"), ready: true)
        func table(_ filter: TunnelFilter) -> [TunnelRow] {
            TunnelRow.combine(named: [a, b], files: [file, other], observations: [quick], running: [], filter: filter)
        }
        #expect(table(.all).count == 4)
        #expect(table(.mac).count == 3)
        #expect(table(.account).count == 2)
        let match = try #require(table(.mac).first { $0.id == id })
        #expect(match.named == a)
        #expect(match.state == "Configured")
        #expect(ConnectorObservation.quickURL("bad.trycloudflare.com.evil.test") == nil)
        #expect(ConnectorObservation.quickURL("user@bad.trycloudflare.com") == nil)
    }

    @Test func explicitAudienceCannotSilentlyBroaden() throws {
        let origin = "http://localhost:8080"
        #expect(throws: TunnelProblem.self) { try QuickAccess.arguments(origin: origin, access: nil, audience: "") }
        #expect(try QuickAccess.arguments(origin: origin, access: .anyone, audience: "") == ["--url", origin])
        #expect(try QuickAccess.domains.flags("example.test") == ["--allowed-mail", "*@example.test"])
        #expect(try QuickAccess.addresses.flags("one@example.test, two@example.test").count == 4)
        for invalid in ["", "*@example.test", "name@domain", "a@example.test,", "-flag@example.test"] {
            #expect(throws: TunnelProblem.self) { try QuickAccess.addresses.flags(invalid) }
        }
        #expect(throws: TunnelProblem.self) { try QuickAccess.domains.flags("*@example.test") }
        #expect(throws: TunnelProblem.self) { try QuickAccess.arguments(origin: "http://localhost@external.test", access: .anyone, audience: "") }
    }

    @MainActor @Test func dnsReusesMatchesAndProtectsOtherRecords() throws {
        let name = "example.test"
        let create = try #require(try TunnelAPI.dnsChange(zone: "zone", host: name, id: id, adding: true, records: []))
        var match = create.record
        match.id = "record"
        #expect(try TunnelAPI.dnsChange(zone: "zone", host: name, id: id, adding: true, records: [match]) == nil)
        #expect(try TunnelAPI.dnsChange(zone: "zone", host: name, id: id, adding: false, records: [match])?.removing == true)
        #expect(try TunnelAPI.dnsChange(zone: "zone", host: name, id: "other", adding: false, records: [match]) == nil)
        #expect(throws: TunnelProblem.self) {
            try TunnelAPI.dnsChange(zone: "zone", host: name, id: "other", adding: true, records: [match])
        }
    }

    @MainActor @Test func bootDefinitionUsesNonRootIdentity() throws {
        let file = TunnelFile(url: URL(filePath: "/tmp/test file.yml"), tunnel: id, source: yaml)
        let tool = URL(filePath: "/tmp/cloudflared")
        let data = try ConnectorSetup.bootDefinition(file, tool: tool, user: "example")
        let plist = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["UserName"] as? String == "example")
        #expect((plist["ProgramArguments"] as? [String])?.contains(file.url.path) == true)
        #expect(throws: TunnelProblem.self) { try ConnectorSetup.bootDefinition(file, tool: tool, user: "root") }
    }

    @MainActor @Test func demoCanRefreshSearchAndFilterWithoutAClientOrConnector() async throws {
        let demo = TunnelFixture.controller()
        #expect(demo.isDemo)
        #expect(demo.auth == nil)
        #expect(demo.api == nil)
        #expect(!demo.available)
        let revision = demo.revision
        demo.refresh()
        await demo.load()
        #expect(demo.revision != revision)
        #expect(!demo.busy)
        #expect(!demo.partialCoverage)
        #expect(demo.rows(filter: .all, search: "").count == 5)
        #expect(demo.rows(filter: .account, search: "").count == 4)
        #expect(demo.rows(filter: .mac, search: "").count == 2)
        #expect(demo.rows(filter: .mac, search: "trycloudflare").first?.quick != nil)
        let row = try #require(demo.rows(filter: .account, search: "development").first)
        #expect(row.id == TunnelFixture.development.id)
        #expect(TunnelFixture.map(for: row).outputs.count == 3)
        #expect(TunnelFixture.controller() !== demo)
    }

    @MainActor @Test func quickTunnelNeedsAccessAndPreviewBeforeStart() async {
        let auth = CloudflareAuthManager(configuration: .init(clientID: ""))
        let draft = TunnelSheetController(action: .quick, account: nil, auth: auth)
        await draft.load()
        #expect(draft.loaded)
        #expect(!(await draft.advance(saving: true)))
        #expect(!(await draft.advance(saving: false)))
        #expect(!draft.preview)
        #expect(draft.message != nil)
        draft.access = .anyone
        #expect(!(await draft.advance(saving: false)))
        #expect(draft.preview)
        #expect(draft.message == nil)
        #expect(!(await draft.advance(saving: false)))
        #expect(draft.preview)
    }
}
