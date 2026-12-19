//
//  macflareApp.swift
//  macflare
//
//  Created by Peter C. Allport on 6/24/25.
//

import MacflareKit
import SwiftUI

@main
enum MacflareEntry {
    @MainActor static func main() async {
        if CommandLine.arguments.dropFirst() == ["--tunnel-login"] {
            await CommunityScene.runTunnelsAtLogin()
        } else {
            MacflareApp.main()
        }
    }
}

struct MacflareApp: App {
    var body: some Scene { CommunityScene() }
}
