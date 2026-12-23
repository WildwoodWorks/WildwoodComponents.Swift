#if os(iOS)
// An assistant message. Pipe tables become a grid that scrolls sideways; everything else is the plain
// text it always was. The table rules are WildwoodCore's `ChatMarkdown`.

import SwiftUI
import WildwoodCore

struct ChatMessageContent: View {
    let content: String

    var body: some View {
        let blocks = ChatMarkdown.blocks(in: content)
        if blocks.contains(where: { if case .table = $0 { true } else { false } }) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .text(let text): Text(text)
                    case .table(let table): ChatTableView(table: table)
                    }
                }
            }
        } else {
            Text(content)
        }
    }
}

private struct ChatTableView: View {
    let table: ChatTable

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    ForEach(table.header.indices, id: \.self) { column in
                        cell(table.header[column], column: column)
                            .fontWeight(.semibold)
                            .gridColumnAlignment(horizontalAlignment(column))
                    }
                }
                ForEach(table.rows.indices, id: \.self) { row in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        ForEach(table.rows[row].indices, id: \.self) { column in
                            cell(table.rows[row][column], column: column)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func cell(_ text: String, column: Int) -> some View {
        MaxWidthLayout(maxWidth: 220) {
            Text(text).multilineTextAlignment(textAlignment(column))
        }
    }

    private func horizontalAlignment(_ column: Int) -> HorizontalAlignment {
        switch table.alignments[column] {
        case .center: return .center
        case .right: return .trailing
        case .left, .unspecified: return .leading
        }
    }

    private func textAlignment(_ column: Int) -> TextAlignment {
        switch table.alignments[column] {
        case .center: return .center
        case .right: return .trailing
        case .left, .unspecified: return .leading
        }
    }
}

/// Its one subview at its own width, wrapped once that passes `maxWidth`. Inside a horizontal scroll
/// view nothing proposes a width, so a long cell would otherwise stay on a single line.
private struct MaxWidthLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let width = min(proposal.width ?? .infinity, maxWidth)
        return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
#endif
