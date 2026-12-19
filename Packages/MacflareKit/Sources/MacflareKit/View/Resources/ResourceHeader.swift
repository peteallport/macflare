//
//  ResourceHeader.swift
//  macflare
//
//  Created by Peter C. Allport on 12/15/26.
//

import SwiftUI

struct ResourceHeader: ViewModifier {
    let section: Workspace

    func body(content: Content) -> some View {
        content.navigationTitle(section == .resources ? Text("Resources", bundle: .module) : Text("Tunnels", bundle: .module))
    }
}
