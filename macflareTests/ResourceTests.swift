//
//  ResourceTests.swift
//  macflare
//
//  Created by Peter C. Allport on 12/13/26.
//

import Foundation
import Testing
@testable import MacflareKit

@MainActor
struct ResourceTests {
    private let first = Resource(id: .init(type: "worker", raw: "one"), name: "Router", zone: nil,
                                 tags: ["env": "prod", "team": "edge"])
    private let second = Resource(id: .init(type: "dns_record", raw: "one"), name: "example.test", zone: "site", tags: [:])

    @Test func earlierTagsRequireExplicitReviewAndCannotBeSavedLocally() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var edited = second
        edited.tags = ["env": "prod"]
        let changes = [ResourcePreview(original: second, updated: edited)]
        try JSONEncoder().encode(changes).write(to: file)
        var local = LocalResourceChanges()
        try local.reload(from: file)
        #expect(local.applying(to: [second]) == [second])
        #expect(local.earlierTags(in: [second]).first?.updated == edited)
        #expect(local.earlierTags(in: [edited]).isEmpty)
        #expect(throws: CocoaError.self) { try local.save(changes, source: [second], to: file) }
    }

    @Test func sidebarValuesMatchExactlyAndCombineWithOtherFilters() {
        let values = ResourceQuery("", tokens: [.value("dev"), .value("prod")])
        #expect(values.matches(first, domain: ""))
        #expect(!values.matches(second, domain: ""))
        #expect(!ResourceQuery("", tokens: [.value("pro")]).matches(first, domain: ""))
        #expect(!ResourceQuery("", tokens: [.value("prod"), .type("zone")]).matches(first, domain: ""))
        var keyOnly = second
        keyOnly.tags = ["dev": ""]
        #expect(values.matches(keyOnly, domain: ""))
    }

    @Test func coverageOnlyRecommendsConsentForMissingRequestedReads() {
        let issue = "Spectrum Application: access denied (16 listings)"
        let scopes: Set<String> = ["zone-settings.read"]
        #expect(CoverageSection.classify(issue, requested: scopes, granted: []) == .missing)
        #expect(CoverageSection.classify(issue, requested: scopes, granted: scopes) == .restricted)
        #expect(CoverageSection.classify(issue, requested: [], granted: []) == .restricted)
        #expect(CoverageSection.classify(issue, requested: scopes, granted: nil) == .restricted)
        #expect(CoverageSection.classify("Magic Site: feature not enabled", requested: scopes, granted: []) == .unavailable)
        #expect(CoverageSection.classify("Logpush Job: access denied", requested: scopes, granted: []) == .readOnly)
    }

    @Test func inventoryAccessUsesOnlyReadGrants() {
        let scopes = CloudflareOAuthConfig.resourceScopes
        #expect(scopes.allSatisfy { $0.hasSuffix(".read") || $0.hasSuffix(".metadata_read") })
        #expect(Set(scopes).count == scopes.count)
        #expect(InventoryPermissions.suggestedScope(for: "Durable Object Namespace: access denied") == "workers-scripts.metadata_read")
        #expect(InventoryPermissions.suggestedScope(for: "AI Gateway: access denied") == "aig.read")
        #expect(InventoryPermissions.suggestedScope(for: "Access Group: access denied (3 listings)") == "access-group.read")
        #expect(InventoryPermissions.suggestedScope(for: "Unknown: access denied") == nil)
    }

    @Test func combinedSearch() {
        #expect(ResourceQuery("router ENV=prod type:worker tag:team").matches(first, domain: ""))
        #expect(ResourceQuery("edge").matches(first, domain: ""))
        #expect(!ResourceQuery("env=pro").matches(first, domain: ""))
        #expect(!ResourceQuery("router team=platform").matches(first, domain: ""))
        #expect(ResourceQuery("domain:example.test").matches(second, domain: "example.test"))
        #expect(!ResourceQuery("domain:example.test").matches(first, domain: ""))
        #expect(ResourceQuery("", tokens: [.type("worker"), .type("dns_record"), .tag("team")]).matches(first, domain: ""))
        #expect(!ResourceQuery("", tokens: [.tag("env"), .tag("other")]).matches(first, domain: ""))
    }

    @Test func commonTagsAndTableIdentity() {
        var other = second
        other.tags = ["env": "prod", "team": "another"]
        #expect(Resource.commonTags([first, other]) == ["env": "prod"])
        other.tags = nil
        #expect(Resource.commonTags([first, other]).isEmpty)
        let left = InventoryRow(resource: first, section: .key("env"), domain: "")
        let right = InventoryRow(resource: first, section: .key("team"), domain: "")
        #expect(left.id != right.id)
        #expect(left.id.id == right.id.id)
        #expect(InventoryRow.defaults[visibility: "Tag Count"] == .hidden)
    }

    @Test func filtersCombineAndReset() {
        var filter = ResourceFilter(name: "out", tag: "ENV=Prod", type: "worker", scope: .key("team"))
        #expect(filter.matches(first))
        #expect(!filter.matches(second))
        filter.tag = "env=pro"
        #expect(!filter.matches(first))
        filter.tag = "edg"
        #expect(filter.matches(first))
        filter.domain = "site"
        #expect(!filter.matches(first))
        filter = ResourceFilter()
        #expect([first, second].filter(filter.matches).count == 2)
        filter.scope = .untagged
        #expect([first, second].filter(filter.matches) == [second])
    }

    @Test func groupByEnvironmentUsesValuesAndRetainsRowsWithoutTags() {
        var production = first
        production.tags = ["environment": "production", "project": "my-app"]
        var development = second
        development.tags = ["environment": "development"]
        var empty = first
        empty.tags = ["environment": ""]
        var unknown = second
        unknown.tags = nil
        let rows = [production, development, empty, second, unknown]
        let groups = ResourceGroup.sections(rows, by: .values("environment"))
        #expect(groups.map(\.title) == ["Key Only", "Development", "Production", "No Environment Tag", "Tags Unknown"])
        #expect(groups.flatMap(\.rows).count == rows.count)
        for group in groups {
            #expect(rows.filter(ResourceFilter(scope: group.id).matches) == group.rows)
        }
        #expect(ResourceGroup.sections(rows, by: .values("project")).first?.rows == [production])
        #expect(production.tagLabel(for: "environment") == "Production")
        #expect(production.tagLabel(for: "project") == "my-app")
        #expect(empty.tagLabel(for: "environment") == "environment")
        #expect(production.tagText.contains("environment=production"))
        #expect(ResourceQuery("environment=production").matches(production, domain: ""))
    }

    @Test func keyGroupsIncludeMultiKeyRowsOncePerKey() {
        var unknown = second
        unknown.tags = nil
        let groups = ResourceGroup.sections([first, second, unknown])
        #expect(groups.map(\.id) == [.key("env"), .key("team"), .untagged, .unknown])
        #expect(groups.map(\.rows) == [[first], [first], [second], [unknown]])
        #expect(!ResourceFilter(scope: .untagged).matches(unknown))
    }

    @Test func paginatesJoinsDeduplicatesAndPreservesUnlistedTypes() async throws {
        var paths: [String] = []
        let inventory = ResourceInventory { path, query in
            paths.append(path)
            let args = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
            switch path {
            case "accounts/a/tags/resources":
                if args["cursor"] == nil {
                    return Data(#"{"success":true,"result":[{"type":"d1_database","id":"same","name":"old","tags":{"team":"edge"}}],"result_info":{"cursor":"next+"}}"#.utf8)
                }
                #expect(args["cursor"] == "next+")
                return Data(#"{"success":true,"result":[{"type":"queue","id":"same","name":"jobs","tags":{"env":"prod"}},{"type":"dns_record","id":"r","name":"alias","zone_id":"z","tags":{"key":""}}],"result_info":{"count":2,"cursor":null}}"#.utf8)
            case "zones":
                #expect(args["account.id"] == "a")
                return Data(#"{"success":true,"result":[{"id":"z","name":"example.test"}]}"#.utf8)
            case "zones/z/dns_records":
                return Data(#"{"success":true,"result":[{"id":"r","name":"new-alias"}]}"#.utf8)
            case "accounts/a/d1/database":
                return Data(#"{"success":true,"result":[{"uuid":"same","name":"new"}]}"#.utf8)
            case "accounts/a/workers/workers":
                if args["page"] == "1" {
                    return Data(#"{"success":true,"result":[{"id":"same","name":"edge"}],"result_info":{"page":1,"total_count":3}}"#.utf8)
                }
                #expect(args["page"] == "2")
                return Data(#"{"success":true,"result":[{"id":"same","name":"edge"},{"id":"w","name":"next"}],"result_info":{"page":2}}"#.utf8)
            default: return Data(#"{"success":true,"result":[]}"#.utf8)
            }
        }
        let snapshot = try await inventory.load(account: "a")
        let rows = snapshot.resources
        #expect(rows.count == 6)
        #expect(rows.first { $0.name == "new" }?.tags == ["team": "edge"])
        #expect(rows.first { $0.name == "edge" }?.tags == [:])
        #expect(rows.first { $0.name == "new-alias" }?.tagText == "key")
        #expect(rows.filter(ResourceFilter(domain: "z").matches).count == 2)
        #expect(paths.filter { $0.hasSuffix("tags/resources") }.count == 2)
        #expect(snapshot.issues.isEmpty)
    }

    @Test func brokenCursorAndDeniedListingsArePartial() async throws {
        let inventory = ResourceInventory { path, _ in
            if path.hasSuffix("tags/resources") {
                return Data(#"{"success":true,"result":[],"result_info":{"cursor":"loop"}}"#.utf8)
            }
            if path.hasSuffix("workers/workers") {
                return Data(#"{"success":true,"result":[{"id":"worker","name":"main"}]}"#.utf8)
            }
            throw CloudflareAPIError.forbidden
        }
        let snapshot = try await inventory.load(account: "a")
        #expect(snapshot.resources.count == 1)
        #expect(snapshot.resources.first?.tags == nil)
        #expect(snapshot.issues.contains("Tags: invalid response"))
        #expect(snapshot.issues.contains("D1 Database: access denied"))
    }

    @Test func staleResponseCannotCrossAccountsOrOverwriteNewerRefresh() async {
        let store = ResourceStore()
        let old = InventorySnapshot(resources: [first], issues: [], updated: .distantPast)
        let new = InventorySnapshot(resources: [second], issues: [], updated: .now)
        store.select("a")
        await store.refresh { _ in old }
        await store.refresh { _ in
            store.select("b")
            #expect(store.snapshot == nil)
            await store.refresh { _ in new }
            return old
        }
        #expect(store.resources(for: "a").isEmpty)
        #expect(store.resources(for: "b") == [second])
        store.select("a")
        #expect(store.snapshot?.resources == [first])
        await store.refresh { _ in
            await store.refresh { _ in new }
            return old
        }
        #expect(store.snapshot?.resources == [second])
        store.retain(accounts: ["b"])
        store.select("a")
        #expect(store.snapshot == nil)
    }

    @Test func offlineBackoffCancellationAndRecovery() async {
        let store = ResourceStore()
        store.select("a")
        let good = InventorySnapshot(resources: [first], issues: [], updated: .distantPast)
        await store.refresh { _ in good }
        for _ in 0 ..< 6 {
            await store.refresh { _ in throw URLError(.notConnectedToInternet) }
        }
        #expect(store.retrySeconds == 3600)
        #expect(store.failure == "Offline")
        #expect(store.snapshot?.updated == .distantPast)
        await store.refresh { _ in throw CancellationError() }
        #expect(!store.refreshing)
        #expect(store.failure == "Offline")
        await store.refresh { _ in good }
        #expect(store.retrySeconds == 300)
        #expect(store.failure == nil)
        #expect(store.snapshot?.resources == [first])
    }

    @Test func scopeSettingAcceptsOnlyKnownReads() {
        var config = CloudflareOAuthConfig(clientID: "fixture")
        config.includeRegisteredReads("tag.read tag.write d1.read d1.read other.read")
        #expect(config.scopes == ["account-settings.read", "offline_access", "tag.read", "d1.read"])
    }
}

@MainActor
struct D1InventoryTests {
    enum Ending: Sendable {
        case terminal, forbidden, missingMetadata, truncated
    }

    private func inventory(_ ending: Ending) -> ResourceInventory {
        ResourceInventory { path, query in
            let args = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
            if path.hasSuffix("/tags/resources") {
                if path.hasPrefix("accounts/b/") {
                    return Data(#"{"success":true,"result":[],"result_info":{"count":0,"cursor":null}}"#.utf8)
                }
                #expect(path == "accounts/a/tags/resources")
                switch args["cursor"] {
                case nil:
                    return Data(#"{"success":true,"result":[{"type":"d1_database","id":"orphan","name":"shared","tags":{"owner":"ops"}}],"result_info":{"cursor":"empty"}}"#.utf8)
                case "empty":
                    return Data(#"{"success":true,"result":[],"result_info":{"count":0,"cursor":"last"}}"#.utf8)
                default:
                    #expect(args["cursor"] == "last")
                    switch ending {
                    case .forbidden: throw CloudflareAPIError.forbidden
                    case .missingMetadata: return Data(#"{"success":true,"result":[]}"#.utf8)
                    case .truncated: return Data(#"{"success":true,"result":[],"result_info":{"count":1,"cursor":null}}"#.utf8)
                    case .terminal:
                        return Data(#"{"success":true,"result":[{"type":"d1_database","id":"db2","name":"old","tags":{"env":"prod"}}],"result_info":{"count":1,"cursor":null}}"#.utf8)
                    }
                }
            }
            if path.hasSuffix("/d1/database") {
                #expect(args["fields"] == "uuid,name")
                if args["page"] == "1" {
                    return Data(#"{"success":true,"result":[{"uuid":"db1","name":"shared"}],"result_info":{"page":1,"total_count":2}}"#.utf8)
                }
                #expect(args["page"] == "2")
                return Data(#"{"success":true,"result":[{"uuid":"db2","name":"renamed"}],"result_info":{"page":2,"total_count":2}}"#.utf8)
            }
            return Data(#"{"success":true,"result":[]}"#.utf8)
        }
    }

    @Test func terminalReadJoinsByAccountAndUUIDAcrossEmptyPage() async throws {
        let source = inventory(.terminal)
        let store = ResourceStore()
        store.select("a")
        await store.refresh { try await source.load(account: $0) }
        let rows = store.resources(for: "a")
        #expect(rows.count == 3)
        let match = try #require(rows.first { $0.id.raw == "db2" })
        #expect(match.name == "renamed")
        #expect(match.tags == ["env": "prod"])
        #expect(!match.tagOnly)
        #expect(rows.first { $0.id.raw == "db1" }?.tags == [:])
        #expect(rows.filter(\.tagOnly).map(\.id.raw) == ["orphan"])
        store.select("b")
        await store.refresh { try await source.load(account: $0) }
        let other = store.resources(for: "b")
        #expect(other.count == 2)
        #expect(other.allSatisfy { $0.tags == [:] })
        store.select("a")
        #expect(store.snapshot?.resources == rows)
    }

    @Test(arguments: [Ending.forbidden, .missingMetadata, .truncated])
    func incompleteTagsNeverImplyUntagged(_ ending: Ending) async throws {
        let partial = try await inventory(ending).load(account: "a")
        #expect(!partial.issues.isEmpty)
        #expect(partial.resources.count == 2)
        #expect(partial.resources.allSatisfy { $0.tags == nil })
        #expect(partial.resources.filter(ResourceFilter(scope: .untagged).matches).isEmpty)
    }
}

@MainActor
struct ProductCatalogTests {
    @Test func searchInstancesKeepNamespaceIdentityAndTags() async throws {
        let inventory = ResourceInventory { path, _ in
            switch path {
            case "accounts/a/tags/resources":
                return Data(#"""
                {"success":true,"result":[
                    {"type":"ai_search_instance","id":"shared","namespace":"blue","name":"shared","tags":{"env":"blue"}},
                    {"type":"ai_search_instance","id":"shared","namespace":"red","name":"shared","tags":{"env":"red"}},
                    {"type":"ai_search_instance","id":"ambiguous","name":"ambiguous","tags":{"env":"unknown"}},
                    {"type":"ai_search_instance","id":"unique","name":"unique","tags":{"env":"only"}}
                ],"result_info":{"count":4}}
                """#.utf8)
            case "accounts/a/ai-search/namespaces":
                return Data(#"{"success":true,"result":[{"name":"blue"},{"name":"red"}]}"#.utf8)
            case "accounts/a/ai-search/namespaces/blue/instances", "accounts/a/ai-search/namespaces/red/instances":
                return Data(#"{"success":true,"result":[{"id":"shared"},{"id":"ambiguous"}]}"#.utf8)
            case "accounts/a/ai-search/instances":
                return Data(#"{"success":true,"result":[{"id":"shared"},{"id":"unique"}]}"#.utf8)
            default: return Data(#"{"success":true,"result":[]}"#.utf8)
            }
        }
        let result = try await inventory.expanded(account: "a", name: "Example")
        let rows = result.resources.filter { $0.id.type == "ai_search_instance" }
        #expect(rows.count == 6)
        #expect(rows.filter(\.tagOnly).isEmpty)
        let shared = rows.filter { $0.id.raw == "shared" }
        #expect(shared.count == 3)
        for namespace in ["red", "blue"] {
            #expect(shared.first { $0.id.parent == namespace }?.tags == ["env": namespace])
        }
        #expect(shared.first { $0.id.parent == "default" }?.tags == [:])
        #expect(rows.first { $0.id.raw == "unique" }?.tags == ["env": "only"])
        #expect(rows.filter { $0.id.raw == "ambiguous" }.allSatisfy { $0.tags == nil })
        #expect(result.issues == ["AI Search Instance: tag namespace unknown"])
    }

    @Test func multipleServicesJoinTagsWithoutConfusingUnsupportedAndUntagged() async throws {
        let inventory = ResourceInventory { path, query in
            let args = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
            switch path {
            case "accounts/a/tags/resources":
                return Data(#"{"success":true,"result":[{"type":"kv_namespace","id":"cache","name":"old","tags":{"key":"prod"}},{"type":"worker_version","id":"v","name":"old","worker_id":"w","tags":{"key":"test"}}],"result_info":{"count":2}}"#.utf8)
            case "accounts/a/storage/kv/namespaces":
                return Data(#"{"success":true,"result":[{"id":"cache","title":"new"}]}"#.utf8)
            case "accounts/a/queues":
                return Data(#"{"success":true,"result":[{"queue_id":"cache","queue_name":"Queue"}]}"#.utf8)
            case "accounts/a/workers/workers":
                return Data(#"{"success":true,"result":[{"id":"w","name":"worker"}]}"#.utf8)
            case "accounts/a/workers/workers/w/versions":
                return Data(#"{"success":true,"result":[{"id":"v"}]}"#.utf8)
            case "accounts/a/r2/buckets":
                if args["cursor"] == nil {
                    return Data(#"{"success":true,"result":{"buckets":[]},"result_info":{"cursor":"next"}}"#.utf8)
                }
                #expect(args["cursor"] == "next")
                return Data(#"{"success":true,"result":{"buckets":[{"name":"files"}]}}"#.utf8)
            case "accounts/a/workflows":
                return Data(#"{"success":true,"result":[{"name":"scheduled","id":22}]}"#.utf8)
            case "accounts/a/gateway/pacfiles":
                return Data(#"{"success":true,"result":null,"result_info":{"page":1,"count":0,"total_count":0}}"#.utf8)
            case "accounts/a/pages/projects":
                #expect(args["per_page"] == "10")
                throw CloudflareAPIError.planUnavailable
            default: return Data(#"{"success":true,"result":[]}"#.utf8)
            }
        }
        let result = try await inventory.expanded(account: "a", name: "Example")
        #expect(result.issues == ["Pages Project: unavailable on this plan"])
        #expect(result.resources.count == 7)
        #expect(result.resources.first { $0.name == "new" }?.tags == ["key": "prod"])
        #expect(result.resources.first { $0.id.type == "worker_version" }?.tags == ["key": "test"])
        #expect(result.resources.filter(\.tagOnly).isEmpty)
        #expect(result.resources.filter(ResourceFilter(scope: .unsupported).matches).map(\.name) == ["scheduled"])
        #expect(result.resources.filter(ResourceFilter(scope: .untagged).matches).count == 4)
    }

    @Test func incompleteOrLoopingProductReadsDoNotClaimEmptyResults() async {
        let source = ProductSource("image", "images/v2", .image)
        let request = ProductRequest(source: source, root: "accounts/a")
        let loop = ResourceInventory { _, _ in
            Data(#"{"success":true,"result":{"images":[],"continuation_token":"next"}}"#.utf8)
        }
        let ambiguous = ResourceInventory { _, _ in Data(#"{"success":true,"result":null}"#.utf8) }
        for inventory in [loop, ambiguous] {
            await #expect(throws: (any Error).self) {
                try await request.list(using: inventory, tagged: [])
            }
        }
    }

    @Test func firstResultsCannotCrossSessionsOrReplacePreviousInventory() async {
        let store = ResourceStore()
        let rows = InventorySnapshot(resources: [], issues: [], updated: .now)
        store.select("a")
        await store.refresh { account in
            let publish = store.preview(for: account)
            publish(rows)
            #expect(store.snapshot?.issues.isEmpty == false)
            store.select("b")
            publish(rows)
            #expect(store.snapshot == nil)
            return rows
        }
        #expect(store.snapshot == nil)
        await store.refresh { _ in rows }
        await store.refresh { account in
            store.preview(for: account)(rows)
            #expect(store.snapshot?.issues.isEmpty == true)
            throw URLError(.notConnectedToInternet)
        }
        #expect(store.snapshot?.updated == rows.updated)
        #expect(store.failure == "Offline")
    }

    @Test func tagPreviewPreservesUnrelatedKeysAndSkipsUnverifiedRows() throws {
        let worker = Resource(id: .init(type: "worker", raw: "a"), name: "edge", zone: nil, tags: ["team": "web", "env": "test"])
        let queue = Resource(id: .init(type: "queue", raw: "a"), name: "jobs", zone: nil, tags: [:])
        let unknown = Resource(id: .init(type: "zone", raw: "x"), name: "zone", zone: "x", tags: nil)
        let orphan = Resource(id: .init(type: "worker", raw: "y"), name: "deleted", zone: nil, tags: [:], tagOnly: true)
        let selection = [worker, queue, worker, unknown, orphan]
        let edits = TagOperation(key: "env", value: "prod").changes(for: selection)
        #expect(edits.map(\.tags) == [["team": "web", "env": "prod"], ["env": "prod"]])
        #expect(TagOperation(key: "env", removing: true).changes(for: selection).map(\.tags) == [["team": "web"]])
        #expect(TagOperation(key: "flag").changes(for: [queue]).first?.tags == ["flag": ""])
        #expect(TagOperation(key: " ").changes(for: selection).isEmpty)
        #expect(TagOperation(key: String(repeating: "x", count: 257)).validation != nil)
        #expect(TagOperation(key: "a", value: String(repeating: "x", count: 1025)).validation != nil)
        #expect(worker.tags?["env"] == "test")
    }
}
