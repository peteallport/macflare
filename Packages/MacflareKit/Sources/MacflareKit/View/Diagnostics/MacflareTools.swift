//
//  MacflareTools.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

struct PaletteAction: Identifiable {
    let title: String
    let symbol: String
    let shortcut: String
    let run: @MainActor () -> Void

    var id: String { title }

    init(_ title: String, _ symbol: String, _ shortcut: String = "", run: @escaping @MainActor () -> Void) {
        self.title = title
        self.symbol = symbol
        self.shortcut = shortcut
        self.run = run
    }

    func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy {
            title.localizedCaseInsensitiveContains(String($0))
        }
    }
}

private enum ToolPanel: String, Identifiable {
    case palette, diagnostics
    #if DEBUG
    case catalog, replay
    #endif

    var id: Self { self }
}

private struct ToolPresenter: FocusedValueKey {
    typealias Value = @MainActor (ToolPanel, [PaletteAction]) -> Void
}

private extension FocusedValues {
    var presentTool: ToolPresenter.Value? {
        get { self[ToolPresenter.self] }
        set { self[ToolPresenter.self] = newValue }
    }
}

@MainActor
struct MacflareToolCommands: Commands {
    @FocusedValue(\.presentTool) private var present
    @FocusedValue(\.resourceActions) private var resources
    @FocusedValue(\.findResource) private var find

    /// Capture commands while the workspace still has focus. The sheet takes focus once it opens.
    private var actions: [PaletteAction] {
        var items = [PaletteAction]()
        if let find {
            items.append(PaletteAction("Find Resource", "magnifyingglass", "⌘F") { find() })
        }
        if let resources {
            let label = resources.inspector.wrappedValue ? "Hide Inspector" : "Show Inspector"
            items.append(PaletteAction(label, "sidebar.right", "⌥⌘I") { resources.inspector.wrappedValue.toggle() })
            if let copy = resources.copy {
                items.append(PaletteAction("Copy Rows", "doc.on.doc", "⇧⌘C") { copy() })
            }
            items.append(PaletteAction("Reset Table Layout", "tablecells") { resources.reset() })
        }
        return items
    }

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Command Palette…") { present?(.palette, actions) }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(present == nil)
        }
        CommandGroup(after: .help) {
            Button("Diagnostics…") { present?(.diagnostics, []) }.disabled(present == nil)
            #if DEBUG
            Button("UI Catalog…") { present?(.catalog, []) }.disabled(present == nil)
            Button("Replay Scenarios…") { present?(.replay, []) }.disabled(present == nil)
            #endif
        }
    }
}

@MainActor
struct MacflareTools: ViewModifier {
    @Environment(CloudflareAuthManager.self) private var auth
    @State private var panel: ToolPanel?
    @State private var actions = [PaletteAction]()
    @State private var afterDismiss: (@MainActor () -> Void)?
    @State private var report = DiagnosticsReport()

    func body(content: Content) -> some View {
        content
            .onChange(of: DiagnosticsReport.Status(auth), initial: true) { _, status in
                report.record(status)
            }
            .focusedSceneValue(\.presentTool, panel == nil ? open : nil)
            .sheet(item: $panel, onDismiss: finish) { destination in
                switch destination {
                case .palette:
                    CommandPalette(actions: actions, choose: choose)
                case .diagnostics:
                    #if DEBUG
                    DiagnosticsCenter(report: $report, requests: auth.requestHistory) {
                        afterDismiss = { panel = .catalog }
                        panel = nil
                    }
                    #else
                    DiagnosticsCenter(report: $report, requests: auth.requestHistory)
                    #endif
                #if DEBUG
                case .catalog, .replay:
                    DiagnosticsCatalog(startReplay: destination == .replay)
                #endif
                }
            }
    }

    private func open(_ destination: ToolPanel, _ context: [PaletteAction]) {
        guard panel == nil else { return }
        if destination == .palette {
            var items = context
            items.append(PaletteAction("Diagnostics", "stethoscope") { panel = .diagnostics })
            #if DEBUG
            items.append(PaletteAction("UI Catalog", "rectangle.grid.2x2") { panel = .catalog })
            items.append(PaletteAction("Replay Scenarios", "play.circle") { panel = .replay })
            #endif
            actions = items
        }
        panel = destination
    }

    private func choose(_ action: PaletteAction) {
        afterDismiss = action.run
        panel = nil
    }

    private func finish() {
        let run = afterDismiss
        afterDismiss = nil
        actions.removeAll()
        run?()
    }
}

private struct CommandPalette: View {
    let actions: [PaletteAction]
    let choose: (PaletteAction) -> Void
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private var results: [PaletteAction] { actions.filter { $0.matches(query) } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Commands", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit {
                        if results.indices.contains(selected) { choose(results[selected]) }
                    }
                    .onKeyPress(.downArrow) { move(by: 1) }
                    .onKeyPress(.upArrow) { move(by: -1) }
                    .onChange(of: query) { selected = 0 }
                Button("Close", systemImage: "xmark.circle.fill") { dismiss() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)
            Divider()
            if results.isEmpty {
                Text("No Matching Commands").foregroundStyle(.secondary).padding()
            } else {
                VStack(spacing: 2) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, action in
                        Button {
                            choose(action)
                        } label: {
                            HStack {
                                Image(systemName: action.symbol).frame(width: 22)
                                Text(action.title)
                                Spacer()
                                Text(action.shortcut).foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .contentShape(Rectangle())
                            .background(index == selected ? Color.accentColor.opacity(0.20) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(index == selected ? .isSelected : [])
                        .onHover { if $0 { selected = index } }
                    }
                }
                .padding(6)
            }
        }
        .frame(width: 450)
        .onAppear { focused = true }
        .accessibilityIdentifier("commandPalette")
    }

    private func move(by offset: Int) -> KeyPress.Result {
        let count = results.count
        if count > 0 { selected = (selected + count + offset) % count }
        return .handled
    }
}
