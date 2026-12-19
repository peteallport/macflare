//
//  DemoWorkspace.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

/// Each reset replaces both the simulated account and all presentation state.
struct DemoWorkspace: View {
    @Binding var section: Workspace
    @State private var demo: DemoEnvironment
    @State private var profile: DemoProfile
    let exit: () -> Void

    init(section: Binding<Workspace>, profile: DemoProfile = .personal, exit: @escaping () -> Void) {
        _section = section
        _profile = State(initialValue: profile)
        _demo = State(initialValue: DemoEnvironment(profile: profile))
        self.exit = exit
    }

    var body: some View {
        DemoSession(demo: demo, section: $section)
            .id(ObjectIdentifier(demo))
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    Label("Demo", systemImage: "play.circle.fill")
                        .fontWeight(.semibold).foregroundStyle(.tint)
                    Picker("Sample Account", selection: $profile) {
                        ForEach([DemoProfile.personal, .smallBusiness, .enterprise], id: \.self) { profile in
                            Text(profile.rawValue).tag(profile)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help("Switching accounts discards demo changes.")
                    Spacer()
                    Button("Reset Demo") { reset() }
                    Button("Exit Demo", action: exit)
                        .keyboardShortcut("d", modifiers: [.command, .shift])
                        .accessibilityIdentifier("exitDemo")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .onChange(of: profile) { reset() }
    }

    private func reset() {
        section = .resources
        demo = DemoEnvironment(profile: profile)
    }
}

private struct DemoSession: View {
    let demo: DemoEnvironment
    @Binding var section: Workspace
    @State private var store = ResourceStore()

    var body: some View {
        ResourceWorkspace(account: "demo", store: store, section: $section, demo: demo) { try await demo.load($0) }
    }
}
