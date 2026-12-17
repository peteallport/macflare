//
//  DiagnosticsCenter.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

/// The report only accepts known states. Never store a service response, an error message, or user input.
struct DiagnosticsReport {
    enum Session: String {
        case signedOut = "Signed Out"
        case restoring = "Restoring"
        case authenticating = "Signing In"
        case signedIn = "Signed In"
        case expired = "Expired"
        case failed = "Sign-In Failed"

        init(_ state: AuthState) {
            switch state {
            case .signedOut: self = .signedOut
            case .restoring: self = .restoring
            case .authenticating: self = .authenticating
            case .signedIn: self = .signedIn
            case .expired: self = .expired
            case .failed: self = .failed
            }
        }
    }

    enum Accounts: String {
        case idle = "Idle"
        case loading = "Loading"
        case ready = "Loaded"
        case failed = "Load Failed"
        case empty = "No Accounts"
    }

    struct Status: Equatable {
        let configured: Bool
        let session: Session
        let accounts: Accounts

        @MainActor init(_ manager: CloudflareAuthManager) {
            self.init(configured: manager.hasRegistration, state: manager.state,
                      loading: manager.isLoadingAccounts, hasError: manager.accountError != nil,
                      hasAccounts: !manager.accounts.isEmpty)
        }

        init(configured: Bool, state: AuthState, loading: Bool, hasError: Bool, hasAccounts: Bool) {
            self.configured = configured
            session = Session(state)
            if loading {
                accounts = .loading
            } else if hasError {
                accounts = .failed
            } else if !state.isSignedIn {
                accounts = .idle
            } else {
                accounts = hasAccounts ? .ready : .empty
            }
        }
    }

    private(set) var history: [Status] = []
    private let version: String
    private let build: String
    private let system: OperatingSystemVersion

    init(bundle: Bundle = .main, system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) {
        version = Self.numericVersion(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        build = Self.numericVersion(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        self.system = system
    }

    static func numericVersion(_ value: String?) -> String {
        guard let value, !value.isEmpty, value.count <= 24,
              value.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                  !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber }
              }) else { return "Unavailable" }
        return value
    }

    mutating func record(_ status: Status) {
        guard history.last != status else { return }
        history.append(status)
        if history.count > 20 { history.removeFirst() }
    }

    mutating func clear() {
        history = Array(history.suffix(1))
    }

    var summary: [(label: String, value: String)] {
        var fields = [
            ("Macflare", "\(version) (\(build))"),
            ("macOS", "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"),
        ]
        if let status = history.last {
            fields.append(("OAuth Registration", status.configured ? "Available" : "Unavailable"))
            fields.append(("Session", status.session.rawValue))
            fields.append(("Accounts", status.accounts.rawValue))
        }
        return fields
    }

    var events: [String] {
        history.map { "\($0.session.rawValue) · Accounts: \($0.accounts.rawValue)" }
    }

    var text: String {
        let lines = summary.map { "\($0.label): \($0.value)" }
        return (lines + ["", "Recent Activity (Oldest First)"] + events).joined(separator: "\n")
    }

    /// User-selected files are read-only in the sandbox. Reveal a local copy without broadening access.
    func export(in directory: URL) throws -> URL {
        let folder = directory.appending(path: "Diagnostics", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "Macflare Diagnostics \(UUID().uuidString.prefix(8)).txt")
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
        return url
    }
}

struct DiagnosticsCenter: View {
    @Binding var report: DiagnosticsReport
    #if DEBUG
    let catalog: () -> Void
    #endif
    @Environment(\.dismiss) private var dismiss
    @State private var copyConfirmed = false
    @State private var exportFailed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Diagnostics").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding()
            Divider()
            Form {
                Section("System and Session") {
                    ForEach(report.summary, id: \.label) { field in
                        LabeledContent(field.label, value: field.value)
                    }
                }
                Section {
                    ForEach(Array(report.events.enumerated().reversed()), id: \.offset) { index, event in
                        LabeledContent("Event \(index + 1)", value: event)
                    }
                } header: {
                    HStack {
                        Text("Recent Activity")
                        Spacer()
                        Button("Clear History") { report.clear() }.disabled(report.history.count < 2)
                    }
                } footer: {
                    Text("Reports include the status and activity shown here. Nothing is sent automatically.")
                }
            }
            .formStyle(.grouped)
            .textSelection(.enabled)
            Divider()
            HStack {
                #if DEBUG
                Button("UI Catalog", systemImage: "rectangle.grid.2x2", action: catalog)
                #endif
                Spacer()
                Button(copyConfirmed ? "Copied" : "Copy Report", systemImage: "doc.on.doc") {
                    ResourceClipboard.copy(report.text)
                    copyConfirmed = true
                }
                .onChange(of: report.text) { copyConfirmed = false }
                Button("Export Report…", systemImage: "square.and.arrow.up") {
                    do {
                        let file = try report.export(in: .applicationSupportDirectory)
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    } catch {
                        exportFailed = true
                    }
                }
                .help("Save a local text file and show it in Finder")
                .alert("Couldn’t Save Report", isPresented: $exportFailed) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("Use Copy Report to save the text manually.")
                }
            }
            .padding()
        }
        .frame(width: 510, height: 495)
        .accessibilityIdentifier("diagnosticsCenter")
    }
}
