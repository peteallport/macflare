//
//  DebugSettings.swift
//  macflare
//
//  Created by Peter C. Allport on 12/13/26.
//

#if DEBUG
import SwiftUI

struct DevelopmentBuild {
    let branch: String
    let revision: String
    let worktree: String
    let builtAt: String

    init?(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        guard let branch = info["MacflareBranch"] as? String, !branch.isEmpty,
              let revision = info["MacflareRevision"] as? String,
              let worktree = info["MacflareWorktree"] as? String,
              let builtAt = info["MacflareBuiltAt"] as? String else { return nil }
        self.branch = branch
        self.revision = revision
        self.worktree = worktree
        self.builtAt = builtAt
    }
}

enum DebugSource: String, CaseIterable, Identifiable {
    case fixture = "Fixture"
    case snapshot = "Snapshot"
    case live = "Live"

    var id: Self { self }
}

@MainActor
@Observable
final class DebugSettings {
    var source: DebugSource
    let snapshot: InventorySnapshot?
    let testing: Bool

    init() {
        #if MACFLARE_SWAPIFY
        testing = true
        snapshot = nil
        source = .fixture
        #else
        let process = ProcessInfo.processInfo
        testing = process.environment["MACFLARE_UI_TESTING"] == "1" ||
            process.environment["XCTestConfigurationFilePath"] != nil
        if !testing && process.arguments.contains("-ResourceSnapshot") {
            // Read a single local export. Never persist it or fall back to live credentials.
            snapshot = try? Self.decode(FileHandle.standardInput.read(upToCount: 8_388_608) ?? Data())
            source = snapshot != nil && process.arguments.contains("-StartLive") ? .live : .snapshot
        } else {
            snapshot = nil
            source = process.arguments.contains("-ResourceFixture") ? .fixture : .live
        }
        #endif
    }

    private struct Export: Decodable {
        struct Row: Decodable {
            let type: String
            let id: String
            let name: String
            let zone: String?
            let tags: [String: String]?
            let tagOnly: Bool
        }

        let captured: Date
        let rows: [Row]
    }

    static func decode(_ data: Data) throws -> InventorySnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let contents = try decoder.decode(Export.self, from: data)
        var unique = [Resource.ID: Resource]()
        for row in contents.rows {
            let id = Resource.ID(type: row.type, raw: row.id)
            unique[id] = Resource(id: id, name: row.name, zone: row.zone, tags: row.tags, tagOnly: row.tagOnly)
        }
        let resources = unique.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return InventorySnapshot(resources: resources, issues: [], updated: contents.captured)
    }
}

struct DebugSettingsView: View {
    @Bindable var settings: DebugSettings
    @AppStorage("debug.showTagStatus") private var showStatus = true
    @AppStorage("debug.showTagKeys") private var showKeys = true

    var body: some View {
        Form {
            Section("Data Source") {
                #if MACFLARE_SWAPIFY
                LabeledContent("Swapify", value: "Fixture")
                Text("Live accounts are available in the signed app.")
                #else
                Picker("Data Source", selection: $settings.source) {
                    ForEach(DebugSource.allCases) { source in
                        if source != .snapshot || settings.snapshot != nil {
                            Text(source.rawValue).tag(source)
                        }
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .disabled(settings.testing)
                switch settings.source {
                case .fixture:
                    Text("Uses sample resources without contacting Cloudflare.")
                case .snapshot:
                    if let snapshot = settings.snapshot {
                        Text("Captured \(snapshot.updated.formatted()). This copy stays in memory until quit.")
                    } else {
                        Text("The snapshot couldn’t be opened.")
                    }
                case .live:
                    Text("Uses your Cloudflare session. Switching sources keeps you signed in.")
                }
                #endif
            }
            Section("Sidebar Sections") {
                Toggle("Tag Status", isOn: $showStatus)
                Toggle("Tag Keys", isOn: $showKeys)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(width: 440, height: 320)
        .workspaceMaterial()
    }
}
#endif
