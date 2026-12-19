//
//  ResourceReplay.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

#if DEBUG
import SwiftUI

/// A recording contains synthetic inventory, committed edits, queries, selections, and simulated responses.
/// Opening a checkpoint creates a fresh workspace so work from an earlier branch cannot publish into it.
@MainActor
@Observable
final class ResourceReplay {
    struct Checkpoint: Identifiable {
        let id = UUID()
        let label: String
        var snapshot: InventorySnapshot
        var search = ""
        var selection = Set<Resource.ID>()
        var failure = DemoFailure.none
        var delay = 0
        var workspace = DemoEnvironment.WorkspaceState()

        func copying(_ label: String) -> Self {
            Self(label: label, snapshot: snapshot, search: search, selection: selection,
                 failure: failure, delay: delay, workspace: workspace)
        }
    }

    enum Scenario: String, CaseIterable {
        case inspect = "Inspect a Worker"
        case map = "Inspect a Resource Map"
        case tunnels = "Browse Tunnels"
        case pending = "Review a Tag Change"
        case rejected = "Retry a Read-Only Save"
        case recovery = "Recover From Rate Limiting"
        case coverage = "Partial Coverage"
    }

    private(set) var history: [Checkpoint]
    private(set) var position = 0
    private(set) var profile: DemoProfile
    private(set) var generation = UUID()
    private(set) var branches = 0

    var current: Checkpoint { history[position] }

    init(profile: DemoProfile = .personal) {
        self.profile = profile
        history = [Self.start(profile)]
    }

    private static func start(_ profile: DemoProfile) -> Checkpoint {
        Checkpoint(label: profile.rawValue, snapshot: DemoEnvironment.sample(profile: profile))
    }

    func reset(to profile: DemoProfile) {
        self.profile = profile
        branches = 0
        history = [Self.start(profile)]
        seek(0)
    }

    func load(_ scenario: Scenario) {
        reset(to: scenario == .rejected ? .restricted : .personal)
        switch scenario {
        case .inspect, .map:
            guard let worker = current.snapshot.resources.first(where: { $0.id.type == "worker" }) else { break }
            if scenario == .map {
                var state = current.workspace
                state.showMap = false
                record(state, from: generation)
            }
            record(search: worker.name, selection: [], from: generation)
            record(search: worker.name, selection: [worker.id], from: generation)
            if scenario == .map {
                var state = current.workspace
                state.showMap = true
                record(state, from: generation)
            }
        case .tunnels:
            var state = current.workspace
            state.section = .tunnels
            record(state, from: generation)
            state.tunnels.selected = TunnelFixture.development.id
            record(state, from: generation)
            state.tunnels.showingMap = true
            record(state, from: generation)
        case .pending, .rejected:
            guard let row = current.snapshot.resources.first(where: { $0.canPreviewTags }) else { return }
            record(search: "", selection: [row.id], from: generation)
            var updated = row
            updated.tags?["review"] = "sample"
            var state = current.workspace
            state.proposals[row.id] = ResourcePreview(original: row, updated: updated)
            record(state, from: generation)
            if scenario == .rejected {
                state.notice = "This sample account has read-only access."
                record(state, from: generation)
            }
        case .recovery:
            simulate(.rateLimited, delay: 0)
            simulate(.none, delay: 500)
        case .coverage:
            simulate(.partial, delay: 0)
        }
        seek(scenario == .recovery ? 1 : history.count - 1)
    }

    func seek(_ index: Int) {
        guard history.indices.contains(index) else { return }
        position = index
        generation = UUID()
    }

    func bookmark() {
        append(current.copying("Checkpoint"))
    }

    func simulate(_ failure: DemoFailure, delay: Int) {
        guard current.delay != delay || current.failure != failure else { return }
        var next = current.copying(failure == .none ? "Load · \(delay) ms" : failure.rawValue)
        next.failure = failure
        next.delay = delay
        if failure != .none { next.selection = [] }
        append(next)
        seek(position)
    }

    func record(search: String, selection: Set<Resource.ID>, from source: UUID) {
        guard generation == source else { return }
        guard search != current.search || selection != current.selection else { return }
        var next = current.copying(search != current.search ? "Search" : "Selection")
        next.search = search
        next.selection = selection
        append(next)
    }

    func record(_ state: DemoEnvironment.WorkspaceState, from source: UUID) {
        guard generation == source, current.workspace != state else { return }
        let label: String
        if current.workspace.section != state.section {
            label = state.section == .tunnels ? String(localized: "Open Tunnels", bundle: .module)
                : String(localized: "Open Resources", bundle: .module)
        } else if current.workspace.tunnels.showingMap != state.tunnels.showingMap {
            label = state.tunnels.showingMap ? String(localized: "Show Tunnel Map", bundle: .module)
                : String(localized: "Hide Tunnel Map", bundle: .module)
        } else if current.workspace.tunnels.search != state.tunnels.search {
            label = String(localized: "Find Tunnels", bundle: .module)
        } else if current.workspace.tunnels.filter != state.tunnels.filter {
            label = String(localized: "Filter Tunnels", bundle: .module)
        } else if current.workspace.tunnels.selected != state.tunnels.selected {
            label = String(localized: "Selection", bundle: .module)
        } else if current.workspace.showMap != state.showMap {
            label = state.showMap ? String(localized: "Show Resource Map", bundle: .module)
                : String(localized: "Hide Resource Map", bundle: .module)
        } else if current.workspace.notice != state.notice {
            label = state.notice == nil ? "Dismiss Notice" : "Save Failed"
        } else if current.workspace.proposals != state.proposals {
            label = state.proposals.isEmpty ? "Discard Changes" : "Preview Changes"
        } else if current.workspace.inspector != state.inspector {
            label = state.inspector ? "Show Inspector" : "Hide Inspector"
        } else {
            label = "Filter"
        }
        var next = current.copying(label)
        next.workspace = state
        append(next)
    }

    func session(from source: UUID) -> DemoEnvironment {
        let demo = DemoEnvironment(snapshot: current.snapshot, latency: .milliseconds(current.delay),
                                   failure: current.failure, readOnly: profile == .restricted)
        demo.replaySeed = current.workspace
        demo.onReplayChange = { [weak self] state in self?.record(state, from: source) }
        demo.onCommit = { [weak self] snapshot in
            guard let self, generation == source else { return }
            var next = current.copying("Save Changes")
            next.snapshot = snapshot
            let rows = Dictionary(uniqueKeysWithValues: snapshot.resources.map { ($0.id, $0) })
            next.workspace.proposals = next.workspace.proposals.filter { rows[$0.key] == $0.value.original }
            next.workspace.notice = nil
            next.selection.formIntersection(snapshot.resources.map(\.id))
            append(next)
        }
        return demo
    }

    private func append(_ next: Checkpoint) {
        if position < history.count - 1 {
            branches += 1
            history.removeSubrange((position + 1)...)
        }
        history.append(next)
        // Bound retained snapshots, especially after repeated edits to large fixtures.
        if history.count > 100 { history.removeFirst() }
        position = history.count - 1
    }
}

struct ReplayWorkspace: View {
    @State private var replay = ResourceReplay()
    var start: ResourceReplay.Scenario?

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            ReplaySession(replay: replay, source: replay.generation)
                .id(replay.generation)
            Divider()
            timeline
        }
        .onAppear {
            if let start { replay.load(start) }
        }
    }

    private var controls: some View {
        HStack {
            Picker("Account", selection: Binding(get: { replay.profile }, set: { replay.reset(to: $0) })) {
                ForEach(DemoProfile.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Response", selection: Binding(get: { replay.current.failure }, set: {
                replay.simulate($0, delay: replay.current.delay)
            })) {
                ForEach(DemoFailure.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Delay", selection: Binding(get: { replay.current.delay }, set: {
                replay.simulate(replay.current.failure, delay: $0)
            })) {
                ForEach([0, 500, 2000], id: \.self) { Text("\($0) ms").tag($0) }
            }
            .fixedSize()
            Menu("Scenarios") {
                ForEach(ResourceReplay.Scenario.allCases, id: \.self) { item in
                    Button { replay.load(item) } label: { Text(LocalizedStringKey(item.rawValue), bundle: .module) }
                }
            }
            .fixedSize()
        }
        .padding(10)
    }

    private var timeline: some View {
        VStack(spacing: 6) {
            HStack {
                Button("Rewind", systemImage: "backward.end") { replay.seek(0) }
                    .disabled(replay.position == 0)
                Button("Previous", systemImage: "chevron.left") { replay.seek(replay.position - 1) }
                    .labelStyle(.iconOnly).disabled(replay.position == 0)
                Text("\(replay.position + 1) / \(replay.history.count)").monospacedDigit()
                Button("Next", systemImage: "chevron.right") { replay.seek(replay.position + 1) }
                    .labelStyle(.iconOnly).disabled(replay.position == replay.history.count - 1)
                if replay.branches > 0 {
                    Label("Branch \(replay.branches)", systemImage: "arrow.triangle.branch")
                }
                Spacer()
                if replay.position < replay.history.count - 1 {
                    Text("New input replaces later steps.").foregroundStyle(.secondary)
                }
                Button("Add Checkpoint", systemImage: "bookmark") { replay.bookmark() }
            }
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(replay.history.enumerated()), id: \.element.id) { index, checkpoint in
                            Button("\(index + 1) · \(checkpoint.label)") { replay.seek(index) }
                                .buttonStyle(.bordered)
                                .tint(index == replay.position ? Color.accentColor : .secondary)
                                .fontWeight(index == replay.position ? .semibold : .regular)
                                .id(checkpoint.id)
                        }
                    }
                    .padding(.vertical, 3)
                }
                .onChange(of: replay.current.id, initial: true) { _, value in
                    reader.scrollTo(value, anchor: .center)
                }
            }
        }
        .padding(10)
        .accessibilityIdentifier("replayTimeline")
    }
}

private struct ReplaySession: View {
    let replay: ResourceReplay
    let source: UUID
    @State private var demo: DemoEnvironment
    @State private var store = ResourceStore()
    @State private var section: Workspace

    init(replay: ResourceReplay, source: UUID) {
        self.replay = replay
        self.source = source
        let session = replay.session(from: source)
        _demo = State(initialValue: session)
        _section = State(initialValue: session.replaySeed?.section ?? .resources)
    }

    var body: some View {
        ResourceWorkspace(account: "demo", store: store, section: $section, demo: demo,
                          initialSearch: replay.current.search, initialSelection: replay.current.selection,
                          onDemoChange: { replay.record(search: $0, selection: $1, from: source) }) {
            try await demo.load($0)
        }
        .modifier(ResourceHeader(section: section))
    }
}
#endif
