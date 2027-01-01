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
                .onChange(of: node, initial: true) { last = node }
        }
    }
}

/// A navigation stack. Blood owns the path: the pages after the first are the ones pushed.
struct Pages: View {
    let node: Node
    let store: Store
    let path: [Step]

    /// What SwiftUI has pushed, which the back button and swipe change before Blood knows.
    @State private var shown: [Int]

    init(node: Node, store: Store, path: [Step]) {
        (self.node, self.store, self.path) = (node, store, path)
        _shown = State(initialValue: Self.pushed(node))
    }

    private static func pushed(_ node: Node) -> [Int] { Array(1..<max(node.children.count, 1)) }

    private var wanted: [Int] { Self.pushed(store.latest(path, "stack") ?? node) }

    var body: some View {
        NavigationStack(path: $shown) {
            page(0).navigationDestination(for: Int.self) { page($0) }
        }
        .onChange(of: node.children.count) { if shown != wanted { shown = wanted } }
        .onChange(of: shown) {
            guard shown.count < wanted.count else { return }
            store.fire(path, "stack", value: Double(shown.count))
            if shown != wanted { DispatchQueue.main.async { shown = wanted } }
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
        TabView(selection: Binding(
            get: { Int((store.latest(path, "tabs") ?? node).value) },
            set: {
                if let now = store.latest(path, "tabs"), $0 != Int(now.value) {
                    store.fire(path, "tabs", value: Double($0))
                }
            })) {
                ForEach(Array(node.options.enumerated()), id: \.offset) { i, title in
                    page(i)
                        .tabItem {
                            if node.icons[i].isEmpty { Text(title) } else { Label(title, systemImage: node.icons[i]) }
                        }
                        .tag(i)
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
    @Environment(\.horizontalSizeClass) private var width

    init(node: Node, store: Store, path: [Step]) {
        (self.node, self.store, self.path) = (node, store, path)
        _column = State(initialValue: node.value < 0 ? .sidebar : .detail)
    }

    private func select(_ i: Int) {
        if let now = store.latest(path, "split"), i != Int(now.value) {
            store.fire(path, "split", value: Double(i))
        }
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            List(selection: Binding<Int?>(
                get: { node.value < 0 ? nil : Int(node.value) },
                set: { select($0 ?? -1) })) {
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
        .onChange(of: node.value) { column = node.value < 0 ? .sidebar : .detail }
        // Going back from the detail on a narrow screen clears the selection.
        .onChange(of: column) { if width == .compact, column == .sidebar { select(-1) } }
    }
}

/// A list of rows.
struct Rows: View {
    let node: Node
    let store: Store
    let path: [Step]

    var body: some View {
        list
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .overlay {
                if node.children.isEmpty, let (i, empty) = node.extra("whenEmpty") {
                    VStack { Children(node: empty, store: store, path: path + [.extra(i)]) }
                }
            }
    }

    @ViewBuilder private var list: some View {
        if let (i, _) = node.extra("selection") {
            let here = path + [.extra(i)]
            let selected = Binding<UInt64?>(
                get: { UInt64((store.latest(here, "selection"))?.text ?? "") },
                set: {
                    let key = $0.map(String.init) ?? ""
                    if let now = store.latest(here, "selection"), now.text != key {
                        store.fire(here, "selection", text: key)
                    }
                })
            let list = List(selection: selected) { rows }
            #if os(macOS)
            list.onDeleteCommand { if let key = selected.wrappedValue { delete([key]) } }
            #else
            list
            #endif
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
