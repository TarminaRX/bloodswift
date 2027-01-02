import SwiftUI

/// What `.With` adds to a view. Mirrors `Extra` in `extra.blood`.
extension NodeView {
    func attach(to view: AnyView) -> AnyView {
        var view = view
        // A double tap has to be asked about before a single one, or it never happens.
        let order = node.extras.indices.sorted { a, _ in node.extras[a].kind == "onDoubleTap" }
        for i in order {
            view = attach(node.extras[i], at: path + [.extra(i)], to: view)
        }
        return view
    }

    private func attach(_ extra: Node, at here: [Step], to view: AnyView) -> AnyView {
        let store = store
        let items = Children(node: extra, store: store, path: here)
        return switch extra.kind {
        case "sheet", "popover", "alert", "confirm":
            AnyView(view.modifier(Presented(node: extra, store: store, path: here)))
        case "title": AnyView(view.navigationTitle(extra.text))
        case "toolbar": AnyView(view.toolbar { Bar(node: extra, store: store, path: here) })
        case "contextMenu": AnyView(view.contextMenu { items.environment(\.place, .menu) })
        case "swipe": AnyView(view.swipeActions { items.environment(\.place, .swipe) })
        case "onRefresh": AnyView(view.refreshable { await refresh(here) })
        case "search":
            AnyView(view.searchable(text: Binding(
                get: { store.latest(here, "search")?.text ?? extra.text },
                set: { if $0 != store.latest(here, "search")?.text { store.fire(here, "search", text: $0) } })))
        case "onTap":
            AnyView(view.onTapGesture { store.fire(here, "onTap") }.accessibilityAction { store.fire(here, "onTap") })
        case "onDoubleTap": AnyView(view.onTapGesture(count: 2) { store.fire(here, "onDoubleTap") })
        case "onLongPress": AnyView(view.onLongPressGesture { store.fire(here, "onLongPress") })
        case "onDrag":
            AnyView(view.gesture(DragGesture(minimumDistance: 1)
                .onChanged { drag(here, $0, ended: false) }
                .onEnded { drag(here, $0, ended: true) }))
        case "onHover": AnyView(view.onHover { store.fire(here, "onHover", value: $0 ? 1 : 0) })
        case "onSubmit": AnyView(view.onSubmit { store.fire(here, "onSubmit") })
        case "focused": AnyView(view.modifier(Focus(wanted: extra.on, store: store, path: here)))
        case "onDarkMode": AnyView(view.modifier(Scheme(store: store, path: here)))
        // "commands" and "menuBar" are read by the menu bar, "onOpen" by the app's delegate, and the rest by the list or table itself.
        default: view
        }
    }

    private func drag(_ here: [Step], _ g: DragGesture.Value, ended: Bool) {
        store.fire(here, "onDrag", value: ended ? 1 : 0, args: [
            g.location.x, g.location.y, g.translation.width, g.translation.height,
        ])
    }

    /// Keeps the spinner up for as long as Blood says it is loading.
    private func refresh(_ here: [Step]) async {
        store.fire(here, "onRefresh")
        while store.latest(here, "onRefresh")?.on == true, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}

/// A sheet, popover, alert or confirmation: on screen while Blood describes it. SwiftUI closes these by
/// itself, so `open` is what SwiftUI shows and the node is what Blood shows. When the user closes one,
/// Blood hears of it; if Blood still shows it after that, it comes back.
struct Presented: ViewModifier {
    let node: Node
    let store: Store
    let path: [Step]

    @State private var open = false
    /// What was last shown, to draw while it animates away.
    @State private var last: Node?

    private static func shows(_ node: Node?) -> Bool {
        guard let node else { return false }
        return node.kind == "sheet" || node.kind == "popover" ? !node.children.isEmpty : node.on
    }

    func body(content: Content) -> some View {
        shown(over: content)
            .onChange(of: node.stamp, initial: true) {
                if Self.shows(node) { last = node }
                if open != Self.shows(node) { open = Self.shows(node) }
            }
            .onChange(of: open) { if !open { closed() } }
    }

    private func closed() {
        // A button in a dialog closes it too, and its message has to reach Blood first.
        DispatchQueue.main.async {
            guard Self.shows(store.current(path, node.kind)) else { return }
            store.fire(path, node.kind)
            if Self.shows(store.current(path, node.kind)) { open = true }
        }
    }

    @ViewBuilder private func shown(over content: Content) -> some View {
        switch node.kind {
        case "sheet":
            content.sheet(isPresented: $open) { panel }
        case "popover":
            content.popover(isPresented: $open) { panel }
        case "alert":
            content.alert(last?.text ?? "", isPresented: $open) { buttons } message: { message }
        default:
            content.confirmationDialog(last?.text ?? "", isPresented: $open, titleVisibility: .visible) {
                buttons
            } message: { message }
        }
    }

    @ViewBuilder private var message: some View {
        if let text = last?.prompt, !text.isEmpty { Text(text) }
    }

    @ViewBuilder private var buttons: some View {
        if let last { Children(node: last, store: store, path: path).environment(\.place, .menu) }
    }

    /// What is inside a sheet or popover, with a bar for its title and buttons.
    private var panel: some View {
        Subtree(store: store, path: path + [.child(0)]) { view in
            #if os(macOS)
            // A form or list has no size of its own.
            let scrolls = view.node.isContainer || ["form", "list", "table", "scroll"].contains(view.node.kind)
            view.padding(view.node.pageInset)
                .frame(
                    minWidth: node.kind == "sheet" || scrolls ? 340 : nil, minHeight: scrolls ? 320 : nil)
                // A sheet doesn't close on Escape by itself. Asking Blood first means it never blinks
                // when Blood keeps it.
                .onExitCommand { store.fire(path, node.kind) }
            #else
            Framed(node: view.node) { view.padding(view.node.pageInset) }
                .presentationCompactAdaptation(.sheet)
            #endif
        }
    }
}

/// A toolbar. Where a button goes follows from its style.
private struct Bar: ToolbarContent {
    let node: Node
    let store: Store
    let path: [Step]

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .cancellationAction) { items { $0.mod("cancel") != nil } }
        ToolbarItemGroup(placement: .confirmationAction) { items { $0.mod("prominent") != nil } }
        ToolbarItemGroup(placement: .primaryAction) { items { $0.mod("cancel") == nil && $0.mod("prominent") == nil } }
    }

    private func items(_ wanted: (Node) -> Bool) -> some View {
        ForEach(node.children.enumerated().filter { wanted($0.element) }, id: \.offset) {
            NodeView(node: $0.element, store: store, path: path + [.child(UInt64($0.offset))])
                .environment(\.place, .toolbar)
        }
    }
}

/// Moves the keyboard focus where Blood puts it, and tells Blood where the user puts it.
private struct Focus: ViewModifier {
    let wanted: Bool
    let store: Store
    let path: [Step]

    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            // A view that has only just appeared can't take the focus yet.
            .task { if wanted { focused = true } }
            .onChange(of: wanted) { focused = wanted }
            .onChange(of: focused) {
                // SwiftUI can move the focus while it redraws, when Blood must not be asked to redraw.
                DispatchQueue.main.async {
                    if let now = store.current(path, "focused"), now.on != focused {
                        store.fire(path, "focused", value: focused ? 1 : 0)
                    }
                }
            }
    }
}

/// Tells Blood whether the view is drawn dark, at first and on every change.
private struct Scheme: ViewModifier {
    let store: Store
    let path: [Step]

    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.onChange(of: scheme, initial: true) {
            let dark = scheme == .dark
            DispatchQueue.main.async { store.fire(path, "onDarkMode", value: dark ? 1 : 0) }
        }
    }
}

extension Node {
    /// The icon this root view wants in the Mac's menu bar, if it has something to open.
    var menuBar: (Int, Node)? { extra("menuBar").flatMap { $0.1.children.isEmpty ? nil : $0 } }
}

/// The menus the app adds to the Mac's menu bar. They come from the root view's `.Commands`.
struct MenuBar: SwiftUI.Commands {
    let store: Store

    var body: some SwiftUI.Commands {
        // A command builder can't loop, so there is a fixed number of places.
        menu(0)
        menu(1)
        menu(2)
        menu(3)
        menu(4)
        menu(5)
    }

    @CommandsBuilder private func menu(_ n: Int) -> some SwiftUI.Commands {
        let menus = store.root.extras.enumerated().filter { $0.element.kind == "commands" }
        if n < menus.count {
            CommandMenu(menus[n].element.text) {
                Children(node: menus[n].element, store: store, path: [.extra(menus[n].offset)])
                    .environment(\.place, .menu)
            }
        }
    }
}
