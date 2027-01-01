import SwiftUI

extension Node {
    /// True if this view has something to put in a title bar.
    var wantsBar: Bool { extras.contains { ["title", "toolbar", "search"].contains($0.kind) } }
    var isContainer: Bool { ["split", "stack", "tabs"].contains(kind) }
    /// The margin around a whole page. What scrolls, and what holds pages, runs to the edges.
    var pageInset: CGFloat { isContainer || ["form", "list", "scroll"].contains(kind) ? 0 : 16 }
}

/// An iPhone shows titles, toolbars and search fields only inside a navigation stack. This adds one
/// where the view has some and isn't a stack itself.
struct Framed<Content: View>: View {
    let node: Node
    @ViewBuilder let content: Content

    var body: some View {
        #if os(iOS)
        if node.wantsBar, !node.isContainer { NavigationStack { content } } else { content }
        #else
        content
        #endif
    }
}

/// The whole window.
struct Root: View {
    let store: Store

    var body: some View {
        Framed(node: store.root) {
            // A split view runs to the window's edges: padding would push it under the toolbar.
            NodeView(node: store.root, store: store).padding(store.root.isContainer ? 0 : 16)
        }
    }
}

/// A part of the tree drawn from Blood's latest, for what SwiftUI builds on its own schedule: sheets and
/// pushed pages. Once Blood has dropped it, it keeps showing what it was while it animates away.
struct Subtree<Content: View>: View {
    let store: Store
    let path: [Step]
    @ViewBuilder let content: (NodeView) -> Content

    @State private var last: Node?

    var body: some View {
        if let node = store.root.at(path[...]) ?? last {
            content(NodeView(node: node, store: store, path: path))
                .environment(\.place, .page)
                .onChange(of: node.stamp, initial: true) { last = node }
        }
    }
}

/// A choice that SwiftUI changes by itself, such as the selected tab. It can do that in the middle of
/// redrawing, where telling Blood at once crashes, so `chosen` takes it first and Blood hears on the
/// next turn. If Blood doesn't take it, the choice goes back.
struct Mirrored<Value: Equatable, Content: View>: View {
    /// What Blood shows, as drawn here.
    let wanted: Value
    /// What Blood shows now, or nil if this is gone.
    let current: () -> Value?
    let report: (Value) -> Void
    @ViewBuilder let content: (Binding<Value>) -> Content

    @State private var chosen: Value

    init(
        _ wanted: Value, current: @escaping () -> Value?, report: @escaping (Value) -> Void,
        @ViewBuilder content: @escaping (Binding<Value>) -> Content
    ) {
        (self.wanted, self.current, self.report, self.content) = (wanted, current, report, content)
        _chosen = State(initialValue: wanted)
    }

    var body: some View {
        content($chosen)
            .onChange(of: wanted) { chosen = wanted }
            .onChange(of: chosen) {
                guard chosen != wanted else { return }
                DispatchQueue.main.async {
                    guard let now = current(), now != chosen else { return }
                    report(chosen)
                    if let after = current(), after != chosen { chosen = after }
                }
            }
    }
}

/// A navigation stack. Blood owns the path: the pages after the first are the ones pushed.
struct Pages: View {
    let node: Node
    let store: Store
    let path: [Step]

    private static func pushed(_ node: Node) -> [Int] { Array(1..<max(node.children.count, 1)) }

    var body: some View {
        // The back button and swipe change what is pushed before Blood knows.
        Mirrored(
            Self.pushed(node), current: { store.current(path, "stack").map(Self.pushed) },
            report: { store.fire(path, "stack", value: Double($0.count)) }
        ) { shown in
            NavigationStack(path: shown) {
                page(0).navigationDestination(for: Int.self) { page($0) }
            }
        }
    }

    private func page(_ i: Int) -> some View {
        Subtree(store: store, path: path + [.child(UInt64(i))]) { view in
            view.padding(view.node.pageInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// A tab bar. Only the chosen tab's view is sent, so the others are empty.
struct Tabs: View {
    let node: Node
    let store: Store
    let path: [Step]

    var body: some View {
        Mirrored(
            Int(node.value), current: { store.current(path, "tabs").map { Int($0.value) } },
            report: { store.fire(path, "tabs", value: Double($0)) }
        ) { chosen in
            TabView(selection: chosen) {
                ForEach(Array(node.options.enumerated()), id: \.offset) { i, title in
                    page(i)
                        .tabItem {
                            if node.icons[i].isEmpty { Text(title) } else { Label(title, systemImage: node.icons[i]) }
                        }
                        .tag(i)
                }
            }
        }
    }

    @ViewBuilder private func page(_ i: Int) -> some View {
        if i == Int(node.value), let page = node.children.first {
            Framed(node: page) {
                NodeView(node: page, store: store, path: path + [.child(0)])
                    .padding(page.pageInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } else {
            Color.clear
        }
    }
}

/// A sidebar and a detail view. A narrow screen shows one of them at a time.
struct Split: View {
    let node: Node
    let store: Store
    let path: [Step]

    @State private var column: NavigationSplitViewColumn

    init(node: Node, store: Store, path: [Step]) {
        (self.node, self.store, self.path) = (node, store, path)
        _column = State(initialValue: node.value < 0 ? .sidebar : .detail)
    }

    var body: some View {
        // Going back from the detail on a narrow screen clears the selection.
        Mirrored<Int?, _>(
            node.value < 0 ? nil : Int(node.value),
            current: { store.current(path, "split").map { $0.value < 0 ? nil : Int($0.value) } },
            report: { store.fire(path, "split", value: Double($0 ?? -1)) }
        ) { chosen in
            NavigationSplitView(preferredCompactColumn: $column) {
                List(selection: chosen) {
                    ForEach(Array(node.options.enumerated()), id: \.offset) { i, title in
                        if node.icons[i].isEmpty {
                            Text(title).tag(i)
                        } else {
                            Label(title, systemImage: node.icons[i]).tag(i)
                        }
                    }
                }
            } detail: {
                // A new page starts afresh: no focus or scroll position carried over from the last one.
                Children(node: node, store: store, path: path)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .id(node.value)
            }
        }
        .onChange(of: node.value) { column = node.value < 0 ? .sidebar : .detail }
    }
}

/// A list of rows.
struct Rows: View {
    let node: Node
    let store: Store
    let path: [Step]

    /// SwiftUI's own list can be swiped, reordered, selected and pulled down, but on the Mac a change to
    /// 10,000 rows costs it several times what a lazy stack takes. So only a list that asks gets one.
    private var native: Bool {
        node.extras.contains { ["onDelete", "onMove", "selection", "onRefresh"].contains($0.kind) }
            || node.children.contains { $0.extra("swipe") != nil }
    }

    var body: some View {
        container
            .overlay {
                if node.children.isEmpty, let (i, empty) = node.extra("whenEmpty") {
                    VStack { Children(node: empty, store: store, path: path + [.extra(i)]) }
                }
            }
    }

    @ViewBuilder private var container: some View {
        if native {
            list
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
        } else {
            ScrollView {
                // Only the rows in sight are made, however many there are.
                LazyVStack(alignment: node.stackAlignment, spacing: node.spacing) {
                    ForEach(node.children, id: \.key) {
                        NodeView(node: $0, store: store, path: path + [.child($0.key)])
                    }
                }
            }
        }
    }

    @ViewBuilder private var list: some View {
        if let (i, selection) = node.extra("selection") {
            let here = path + [.extra(i)]
            Mirrored(
                UInt64(selection.text), current: { store.current(here, "selection").map { UInt64($0.text) } },
                report: { store.fire(here, "selection", text: $0.map(String.init) ?? "") }
            ) { selected in
                let list = List(selection: selected) { rows }
                #if os(macOS)
                list.onDeleteCommand { if let key = selected.wrappedValue { delete([key]) } }
                #else
                list
                #endif
            }
        } else {
            List { rows }
        }
    }

    private var rows: some View {
        ForEach(node.children, id: \.key) { child in
            NodeView(node: child, store: store, path: path + [.child(child.key)])
                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: node.stackAlignment, vertical: .center))
                #if os(iOS)
                // Otherwise a tap anywhere on a row presses every button in it.
                .buttonStyle(.borderless)
                #endif
        }
        .onDelete(perform: node.extra("onDelete") == nil ? nil : { offsets in
            let now = store.latest(path, "list") ?? node
            delete(offsets.compactMap { $0 < now.children.count ? now.children[$0].key : nil })
        })
        .onMove(perform: node.extra("onMove") == nil ? nil : { from, to in
            guard let (i, _) = node.extra("onMove"), let first = from.first else { return }
            // SwiftUI counts the place before the row is taken out, Blood after.
            let place = to > first ? to - 1 : to
            if place != first { store.fire(path + [.extra(i)], "onMove", args: [Double(first), Double(place)]) }
        })
    }

    private func delete(_ keys: [UInt64]) {
        guard let (i, _) = node.extra("onDelete") else { return }
        for key in keys { store.fire(path + [.extra(i)], "onDelete", text: String(key)) }
    }
}
