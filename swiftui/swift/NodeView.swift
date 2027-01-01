import SwiftUI

/// Mirrors `Node` in `node.blood`.
struct Node {
    /// Right only for a node that [[Node.at]] returned: patches don't renumber the rest.
    var id: UInt64
    var key: UInt64
    let kind: String
    let text: String
    let prompt: String
    let on: Bool
    /// -1 when Blood sent none.
    let value: Double
    var children: [Node]
    var icon = ""
    var args: [Double] = []
    var options: [String] = []
    var icons: [String] = []
    var mods: [Mod] = []
    var extras: [Node] = []
    /// Set by the store: new whenever anything in the subtree is, and its number of nodes.
    var stamp: UInt64 = 0
    var size = 1
}

// In an extension, so the memberwise initializer stays.
extension Node: Decodable {
    private enum Key: CodingKey { case id, key, kind, text, prompt, on, value, children, icon, args, options, icons, mods, extras }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let id = try c.decode(UInt64.self, forKey: .id)
        var (key, on, value) = (id, false, -1.0)
        var (kind, text, prompt, icon) = ("", "", "", "")
        var (children, args, mods) = ([Node](), [Double](), [Mod]())
        var (options, icons, extras) = ([String](), [String](), [Node]())
        // Reading only the keys that are there is quicker than probing for every one on every node.
        for k in c.allKeys {
            switch k {
            case .id: break
            case .key: key = try c.decode(UInt64.self, forKey: k)
            case .kind: kind = try c.decode(String.self, forKey: k)
            case .text: text = try c.decode(String.self, forKey: k)
            case .prompt: prompt = try c.decode(String.self, forKey: k)
            case .on: on = try c.decode(Bool.self, forKey: k)
            case .value: value = try c.decode(Double.self, forKey: k)
            case .children: children = try c.decode([Node].self, forKey: k)
            case .icon: icon = try c.decode(String.self, forKey: k)
            case .args: args = try c.decode([Double].self, forKey: k)
            case .options: options = try c.decode([String].self, forKey: k)
            case .icons: icons = try c.decode([String].self, forKey: k)
            case .mods: mods = try c.decode([Mod].self, forKey: k)
            case .extras: extras = try c.decode([Node].self, forKey: k)
            }
        }
        self.init(id: id, key: key, kind: kind, text: text, prompt: prompt, on: on, value: value, children: children,
                  icon: icon, args: args, options: options, icons: icons, mods: mods, extras: extras)
    }
}

/// One step down the tree: to a child, or to what a `.With` added.
enum Step: Hashable { case child(UInt64), extra(Int) }

extension Node {
    /// The node reached from the root by `path`: a list's children by key, any other's by position. This
    /// is how SwiftUI tells views apart, and unlike `id` it holds when something earlier in the tree
    /// appears. Its `id` is its place in the depth-first walk, where what `.With` added comes after the
    /// children.
    func at(_ path: ArraySlice<Step>) -> Node? {
        var node = self
        var id = 0
        for step in path {
            switch step {
            case .child(let c):
                guard let i = node.kind == "list" ? node.children.firstIndex(where: { $0.key == c })
                    : c < node.children.count ? Int(c) : nil else { return nil }
                id += node.children[..<i].reduce(1) { $0 + $1.size }
                node = node.children[i]
            case .extra(let i):
                guard i < node.extras.count else { return nil }
                id += node.children.reduce(1) { $0 + $1.size } + node.extras[..<i].reduce(0) { $0 + $1.size }
                node = node.extras[i]
            }
        }
        node.id = UInt64(id)
        return node
    }

    func extra(_ kind: String) -> (Int, Node)? {
        extras.firstIndex { $0.kind == kind }.map { ($0, extras[$0]) }
    }
}

/// An event with more than one number. Blood reads it as it does `Event`.
private struct Touch: Encodable {
    let id: UInt64
    let text: String
    let value: Double
    let args: [Double]
}

extension Store {
    /// The node at `path` in the store's tree, if it is still the kind of thing that was drawn there. For
    /// drawing: before sending an event, ask [[current]].
    func latest(_ path: [Step], _ kind: String) -> Node? {
        root.at(path[...]).flatMap { $0.kind == kind ? $0 : nil }
    }

    /// The same in Blood's tree as it is now, with the id Blood knows it by.
    func current(_ path: [Step], _ kind: String) -> Node? {
        now.at(path[...]).flatMap { $0.kind == kind ? $0 : nil }
    }

    /// Tells Blood about the node at `path`, if it is still there.
    func fire(_ path: [Step], _ kind: String, text: String = "", value: Double = 0, args: [Double] = []) {
        guard let node = current(path, kind) else { return }
        post(.event, Touch(id: node.id, text: text, value: value, args: args))
    }
}

/// Where a control sits, which changes how it draws.
enum Place { case page, menu, toolbar, swipe }

extension EnvironmentValues {
    @Entry var place = Place.page
}

/// SwiftUI doesn't draw a view again if it is equal, so a change costs what it touches. Don't wrap it in
/// `.equatable()`: a `Spacer` inside that forgets which way its stack runs.
struct NodeView: View, Equatable {
    let node: Node
    let store: Store
    /// The way here from the root, for [[Node.at]].
    var path: [Step] = []

    @Environment(\.place) private var place

    nonisolated static func == (a: Self, b: Self) -> Bool { a.node.stamp == b.node.stamp && a.path == b.path }

    var body: some View {
        var view = AnyView(content)
        for mod in node.mods where mod.name != "offset" && mod.name != "animated" {
            view = mod.apply(to: view, alignment: node.alignment)
        }
        // A tap or drag counts anywhere on the view, not only on its text. Set before the offset, so the
        // place a drag is measured from stays put while the app moves the view under the pointer.
        if node.extras.contains(where: { ["onTap", "onDoubleTap", "onLongPress", "onDrag", "onHover"].contains($0.kind) }) {
            view = AnyView(view.contentShape(Rectangle()))
        }
        if let offset = node.mod("offset") {
            view = AnyView(view.offset(x: offset.args[0], y: offset.args[1]))
        }
        view = attach(to: view)
        if node.mod("animated") != nil {
            view = AnyView(view.animation(.default, value: node.stamp))
        }
        return view
    }

    @ViewBuilder private var content: some View {
        switch node.kind {
        case "text": Text(node.text)
        case "symbol": Image(systemName: node.icon)
        case "image": FileImage(path: node.text).equatable()
        case "button": Button(node.text, role: node.role) { press() }
        case "iconButton": iconButton
        case "toggle":
            Toggle(node.text, isOn: Binding(get: { node.on }, set: { _ in press() }))
        case "field": TextField(node.prompt, text: text)
        case "secure": SecureField(node.prompt, text: text)
        case "editor":
            TextEditor(text: text)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: node.mod("height") == nil ? 80 : nil)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
        case "slider": slider
        case "stepper":
            Stepper(node.text, value: number, in: range, step: node.args[2] > 0 ? node.args[2] : 1)
        case "picker":
            Picker(node.text, selection: Binding(
                get: { Int(node.value) },
                set: { if $0 != Int(node.value) { send(value: Double($0)) } })) {
                    ForEach(Array(node.options.enumerated()), id: \.offset) { Text($1).tag($0) }
                }
        case "progress":
            if node.value < 0 { ProgressView() } else { ProgressView(value: min(node.value, 1)) }
        case "empty":
            ContentUnavailableView(
                node.text, systemImage: node.icon, description: node.prompt.isEmpty ? nil : Text(node.prompt))
        case "menu": menu
        case "spacer": Spacer()
        case "divider": Divider()
        case "row": HStack(alignment: node.alignment.vertical, spacing: node.spacing) { positional }
        case "column": VStack(alignment: node.stackAlignment, spacing: node.spacing ?? 12) { positional }
        case "list": Rows(node: node, store: store, path: path)
        case "scroll":
            ScrollView { positional.frame(maxWidth: .infinity, alignment: .leading) }
        case "form": Form { positional }.formStyle(.grouped)
        case "section":
            if node.text.isEmpty { Section { positional } } else { Section(node.text) { positional } }
        case "split": Split(node: node, store: store, path: path)
        case "stack": Pages(node: node, store: store, path: path)
        case "tabs": Tabs(node: node, store: store, path: path)
        default: Text("unknown view: \(node.kind)")
        }
    }

    private var positional: some View {
        Children(node: node, store: store, path: path)
    }

    /// A press of this button or switch. Blood can change the screen by itself, so the control may have
    /// moved, gone, or become another since it was drawn. Only the one the user saw is pressed.
    private func press() {
        guard let now = store.current(path, node.kind), now.text == node.text else { return }
        store.send(Event(id: now.id))
    }

    /// A new value for this control. Its label may have changed meanwhile, as a stepper's often does.
    private func send(value: Double) {
        guard let now = store.current(path, node.kind) else { return }
        store.send(Event(id: now.id, value: value))
    }

    /// This view's node in the store's tree, which is newer than `node` until SwiftUI rebuilds the view.
    private var latest: Node { store.latest(path, node.kind) ?? node }

    /// Reads `latest`: a text editor reads its text back before this view is rebuilt, and the old value
    /// would replace what was typed and move the cursor.
    private var text: Binding<String> {
        Binding(
            get: { latest.text },
            set: {
                if $0 != latest.text, let now = store.current(path, node.kind) {
                    store.send(Event(id: now.id, text: $0))
                }
            })
    }

    private var number: Binding<Double> {
        Binding(get: { node.value }, set: { send(value: $0) })
    }

    /// SwiftUI traps on an empty range, so an empty one is widened.
    private var range: ClosedRange<Double> {
        node.args[0]...(node.args[1] > node.args[0] ? node.args[1] : node.args[0] + 1)
    }

    @ViewBuilder private var slider: some View {
        // It also traps on a step wider than the range.
        if node.args[2] > 0, node.args[2] <= range.upperBound - range.lowerBound {
            Slider(value: number, in: range, step: node.args[2])
        } else {
            Slider(value: number, in: range)
        }
    }

    /// An icon button is the icon alone on a page or a toolbar, and icon and title in a menu or swipe.
    @ViewBuilder private var iconButton: some View {
        let button = Button(role: node.role) { press() } label: {
            Label(node.text, systemImage: node.icon)
        }
        .help(node.text)
        switch place {
        case .menu, .swipe: button
        case .toolbar: button.labelStyle(.iconOnly)
        case .page:
            if node.mod("prominent") == nil {
                button.labelStyle(.iconOnly).buttonStyle(.borderless)
            } else {
                button.labelStyle(.iconOnly)
            }
        }
    }

    private var menu: some View {
        Menu {
            positional.environment(\.place, .menu)
        } label: {
            if node.icon.isEmpty {
                Text(node.text)
            } else {
                Label(node.text, systemImage: node.icon).labelStyle(.iconOnly)
            }
        }
        .fixedSize()
    }
}

/// A node's children, in order.
struct Children: View {
    let node: Node
    let store: Store
    let path: [Step]

    var body: some View {
        ForEach(Array(node.children.enumerated()), id: \.offset) {
            NodeView(node: $1, store: store, path: path + [.child(UInt64($0))])
        }
    }
}
