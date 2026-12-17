//
//  InspectorHeader.swift
//  macflare
//
//  Created by Peter C. Allport on 12/17/26.
//

import SwiftUI

/// The two labels remain separate rows when placed inside a grouped form.
struct InspectorHeader: View {
    let title: String
    let symbol: String
    let subtitle: String

    var body: some View {
        Label(title, systemImage: symbol).font(.headline)
        Text(subtitle).foregroundStyle(.secondary)
    }
}
