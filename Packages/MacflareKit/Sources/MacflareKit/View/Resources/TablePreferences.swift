//
//  TablePreferences.swift
//  macflare
//
//  Created by Peter C. Allport on 12/15/26.
//

import CryptoKit
import Security
import SwiftUI

/// Keep resource names, tag keys, and Cloudflare identifiers out of preference stores.
struct SavedRows: Codable, Equatable {
    var grouping: String?
    var resources: Set<String> = []
    var occurrences: Set<String> = []

    static func key(_ account: String) -> String { "rows." + digest([account]) }

    private static func digest(_ parts: [String?]) -> String {
        var hash = SHA256()
        for part in parts {
            hash.update(data: Data("\(part?.utf8.count ?? -1):".utf8))
            if let part { hash.update(data: Data(part.utf8)) }
        }
        return Data(hash.finalize()).base64EncodedString()
    }

    private static func token(_ id: Resource.ID, _ account: String) -> String {
        digest([account, id.type, id.parent, id.raw])
    }

    mutating func setGrouping(_ value: ResourceGrouping, account: String) {
        switch value {
        case .none: grouping = nil
        case .tagKey: grouping = "keys"
        case .values(let key): grouping = Self.digest([account, key])
        }
        occurrences.removeAll()
    }

    func resolvedGrouping(keys: [String], account: String) -> ResourceGrouping {
        guard let grouping else { return .none }
        if grouping == "keys" { return .tagKey }
        let key = (["environment"] + keys).first { Self.digest([account, $0]) == grouping }
        return key.map(ResourceGrouping.values) ?? .none
    }

    mutating func select(_ selection: Set<ResourceSelection>, account: String) {
        resources = []
        occurrences = []
        for entry in selection {
            let token = Self.token(entry.id, account)
            resources.insert(token)
            if case .key(let key) = entry.section { occurrences.insert(Self.digest([token, key])) }
        }
    }

    func restore(_ rows: [Resource], by grouping: ResourceGrouping, account: String) -> Set<ResourceSelection> {
        guard !resources.isEmpty else { return [] }
        var result = Set<ResourceSelection>()
        for row in rows {
            let token = Self.token(row.id, account)
            guard resources.contains(token) else { continue }
            let sections = ResourceGroup.sections([row], by: grouping).map(\.id)
            let matches = sections.filter { section in
                guard case .key(let key) = section else { return false }
                return occurrences.contains(Self.digest([token, key]))
            }
            for section in matches.isEmpty ? Array(sections.prefix(1)) : matches {
                result.insert(ResourceSelection(id: row.id, section: section))
            }
        }
        return result
    }
}

@MainActor
protocol TableCloudStore {
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
}

extension NSUbiquitousKeyValueStore: TableCloudStore {}

@MainActor
enum TablePreferences {
    /// Read configuration without constructing or synchronizing the live preference store.
    static let cloudConfigured: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.developer.ubiquity-kvstore-identifier" as CFString, nil) != nil
    }()

    static let cloud: NSUbiquitousKeyValueStore? = {
        guard cloudConfigured else { return nil }
        let store = NSUbiquitousKeyValueStore.default
        store.synchronize()
        return store
    }()
}

/// Split views consult their ideal widths during initial layout, before onAppear.
struct WorkspacePanel {
    static let sidebar = WorkspacePanel(key: "table.sidebarWidth", initial: 194, limits: 155 ... 360)
    static let inspector = WorkspacePanel(key: "table.width", initial: 270, limits: 230 ... 440)

    let key: String
    let initial: Double
    let limits: ClosedRange<Double>

    func preferredWidth(defaults: UserDefaults = .standard) -> Double {
        guard let data = defaults.data(forKey: key),
              let width = try? JSONDecoder().decode(Double.self, from: data),
              limits.contains(width) else { return initial }
        return width
    }

    /// Observe changes after the first layout so a temporary launch size
    /// cannot overwrite the width chosen with the divider.
    @MainActor
    func trackWidth(_ preference: Binding<Double>) -> some View {
        GeometryReader { geometry in
            Color.clear.onChange(of: geometry.size.width) { _, width in
                guard limits.contains(width), NSApp.keyWindow?.inLiveResize != true else { return }
                preference.wrappedValue = width
            }
        }
        .allowsHitTesting(false)
    }
}

/// Mirror only explicitly bound preferences. Local restoration also works in ad hoc builds.
struct TablePreference<Value: Codable & Equatable>: ViewModifier {
    let key: String
    @Binding var value: Value
    let enabled: Bool
    let cloud: (any TableCloudStore)?

    init(key: String, value: Binding<Value>, enabled: Bool,
         cloud: @autoclosure () -> (any TableCloudStore)? = TablePreferences.cloud) {
        self.key = key
        _value = value
        self.enabled = enabled
        self.cloud = enabled ? cloud() : nil
    }

    @State private var lastValue: Value?
    @State private var pending: Data?

    private func publish() {
        guard let pending, let cloud else { return }
        if pending.count <= 64 * 1024 {
            cloud.set(pending, forKey: key)
        } else {
            cloud.removeObject(forKey: key)
        }
        self.pending = nil
    }

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard enabled else { return }
                if let remote = cloud?.data(forKey: key), restore(remote) { return }
                if let local = UserDefaults.standard.data(forKey: key), restore(local), cloud != nil {
                    pending = local
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification)) { note in
                guard enabled, let cloud,
                      let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int,
                      reason != NSUbiquitousKeyValueStoreQuotaViolationChange else { return }
                let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
                if keys?.contains(key) == true || reason == NSUbiquitousKeyValueStoreAccountChange {
                    _ = restore(cloud.data(forKey: key))
                }
            }
            .onChange(of: value) {
                guard enabled, value != lastValue, let data = try? JSONEncoder().encode(value) else { return }
                lastValue = value
                UserDefaults.standard.set(data, forKey: key)
                if cloud != nil { pending = data }
            }
            .task(id: pending) {
                guard pending != nil else { return }
                do { try await Task.sleep(for: .milliseconds(350)) }
                catch { return }
                publish()
            }
            .onDisappear { publish() }
    }

    private func restore(_ data: Data?) -> Bool {
        guard let data, let decoded = try? JSONDecoder().decode(Value.self, from: data) else { return false }
        pending = nil
        lastValue = decoded
        UserDefaults.standard.set(data, forKey: key)
        if value != decoded { value = decoded }
        return true
    }
}
