//
//  SidebarTags.swift
//  macflare
//
//  Created by Peter C. Allport on 12/15/26.
//

import SwiftUI

private extension SearchToken {
    var filtersTags: Bool {
        if case .type = self { return false }
        return true
    }
}

/// An empty tag filter shows every resource with or without an explicit All Tags selection.
struct SidebarTagSelection {
    private(set) var all = false

    mutating func toggleAll(in tokens: inout [SearchToken]) {
        tokens.removeAll(where: \.filtersTags)
        all.toggle()
    }

    mutating func update(for tokens: [SearchToken]) {
        if tokens.contains(where: \.filtersTags) { all = false }
    }
}

struct SidebarTags: View {
    let rows: [Resource]
    @Binding var tokens: [SearchToken]
    @State private var selection = SidebarTagSelection()

    var body: some View {
        let selected = ResourceQuery("", tokens: tokens)
        let values = Set(rows.flatMap(\.tagValues)).union(selected.values)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        TagFlow {
            chip("All Tags", selected: selection.all) {
                selection.toggleAll(in: &tokens)
            }
            ForEach(values, id: \.self) { value in
                chip("#" + value, selected: selected.values.contains(value)) {
                    if selected.values.contains(value) {
                        tokens.removeAll { $0 == .value(value) }
                    } else {
                        tokens.append(.value(value))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .onChange(of: tokens) { selection.update(for: tokens) }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.body.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : Color.primary)
                .background(selected ? Color(nsColor: .selectedContentBackgroundColor) : Color.primary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Pack tags at their natural widths, limiting long values to one sidebar row.
private struct TagFlow: Layout {
    private let spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width, origin: nil)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = arrange(subviews, width: bounds.width, origin: bounds.origin)
    }

    private func arrange(_ subviews: Subviews, width: CGFloat?, origin: CGPoint?) -> CGSize {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var height: CGFloat = 0
        var used: CGFloat = 0
        let limit = width ?? .infinity
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            let itemWidth = min(size.width, limit)
            if x > 0, x + itemWidth > limit {
                x = 0
                y += height + spacing
                height = 0
            }
            if let origin {
                view.place(at: CGPoint(x: origin.x + x, y: origin.y + y),
                           anchor: .topLeading, proposal: ProposedViewSize(width: itemWidth, height: size.height))
            }
            used = max(used, x + itemWidth)
            x += itemWidth + spacing
            height = max(height, size.height)
        }
        return CGSize(width: used, height: y + height)
    }
}
