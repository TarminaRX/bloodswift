import SwiftUI

extension Node {
    /// What stands in column `i` of a table's row, and the step to it from the row. A row that isn't a
    /// `.Row` is its own first cell.
    fileprivate func cell(_ i: Int) -> (Node, [Step])? {
        if kind != "row" { return i == 0 ? (self, []) : nil }
        return i < children.count ? (children[i], [.child(UInt64(i))]) : nil
    }
}

/// One cell of a table, or nothing if the row is too short.
private struct Cell: View {
    let row: Node
    let column: Int
    let store: Store
    let path: [Step]

    var body: some View {
        if let (cell, step) = row.cell(column) { NodeView(node: cell, store: store, path: path + step) }
    }
}

#if os(macOS)
/// A table in columns. Blood sorts the rows; a click on a title only tells it how.
struct Grid: View {
    let node: Node
    let store: Store
    let path: [Step]

    fileprivate struct Line: Identifiable {
        let id: UInt64
        let node: Node
    }

    /// Which column the arrow is on. It compares nothing.
    fileprivate struct Order: SortComparator {
        let column: Int
        var order = SortOrder.forward

        func compare(_ a: Line, _ b: Line) -> ComparisonResult { .orderedSame }
    }

    var body: some View {
        let selected = selection(of: node, store, path) ?? .constant(nil)
        if let (i, sorted) = node.extra("sortedBy") {
            Table(of: Line.self, selection: selected, sortOrder: order(sorted, path + [.extra(i)])) {
                TableColumnForEach(node.options.indices, id: \.self) { i in
                    TableColumn(node.options[i], sortUsing: Order(column: i)) { cell($0, i) }
                        .width(ideal: width(i)).alignment(alignment(i))
                }
            } rows: { rows }
        } else {
            Table(of: Line.self, selection: selected) {
                TableColumnForEach(node.options.indices, id: \.self) { i in
                    TableColumn(node.options[i]) { cell($0, i) }.width(ideal: width(i)).alignment(alignment(i))
                }
            } rows: { rows }
        }
    }

    private var rows: some TableRowContent<Line> {
        ForEach(node.children.map { Line(id: $0.key, node: $0) }) { line in
            if let (i, menu) = line.node.extra("contextMenu") {
                TableRow(line).contextMenu {
                    Children(node: menu, store: store, path: path + [.child(line.id), .extra(i)])
                        .environment(\.place, .menu)
                }
            } else {
                TableRow(line)
            }
        }
    }

    private func cell(_ line: Line, _ i: Int) -> some View {
        Cell(row: line.node, column: i, store: store, path: path + [.child(line.id)])
    }

    private func width(_ i: Int) -> CGFloat? { node.args[2 * i] > 0 ? node.args[2 * i] : nil }

    private func alignment(_ i: Int) -> TableColumnAlignment {
        switch node.args[2 * i + 1] {
        case 1: .center
        case 2: .trailing
        default: .leading
        }
    }

    private func order(_ drawn: Node, _ here: [Step]) -> Binding<[Order]> {
        choice({
            let now = store.latest(here, "sortedBy") ?? drawn
            return now.value < 0 ? [] : [Order(column: Int(now.value), order: now.on ? .reverse : .forward)]
        }, report: {
            guard let first = $0.first else { return }
            store.fire(here, "sortedBy", args: [Double(first.column), first.order == .reverse ? 1 : 0])
        })
    }
}
#else
/// A table's row on a screen too narrow for columns: its first cell, with the others under it by title.
struct Stacked: View {
    let table: Node
    let row: Node
    let store: Store
    let path: [Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(table.options.indices, id: \.self) { i in
                if i == 0 {
                    Cell(row: row, column: 0, store: store, path: path).font(.headline)
                } else if row.cell(i) != nil {
                    LabeledContent(table.options[i]) { Cell(row: row, column: i, store: store, path: path) }
                        .font(.subheadline)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            if let (i, menu) = row.extra("contextMenu") {
                Children(node: menu, store: store, path: path + [.extra(i)]).environment(\.place, .menu)
            }
        }
    }
}
#endif
