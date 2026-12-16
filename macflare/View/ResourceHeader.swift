//
//  ResourceHeader.swift
//  macflare
//
//  Created by Peter C. Allport on 12/15/26.
//

import SwiftUI

struct ResourceHeader: ViewModifier {
    func body(content: Content) -> some View {
        content.navigationTitle("Resources")
    }
}
