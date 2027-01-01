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
    /// Set by the store: new whenever anything in the subtree is, and its number of nodes.
    var stamp: UInt64 = 0
    var size = 1
}

// In an extension, so the memberwise initializer stays.
extension Node: Decodable {
    private enum Key: CodingKey { case id, key, kind, text, prompt, on, value, children, icon, args, options, icons, mods }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let id = try c.decode(UInt64.self, forKey: .id)
        var (key, on, value) = (id, false, -1.0)
        var (kind, text, prompt, icon) = ("", "", "", "")
        var (children, args, mods) = ([Node](), [Double](), [Mod]())
        var (options, icons) = ([String](), [String]())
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
            }
        }
        self.init(id: id, key: key, kind: kind, text: text, prompt: prompt, on: on, value: value, children: children,
                  icon: icon, args: args, options: options, icons: icons, mods: mods)
    }
}

extension Node {
    /// The node reached from the root by `path`: a list's children by key, any other's by position. This
    /// is how SwiftUI tells views apart, and unlike `id` it holds when something earlier in the tree
    /// appears. Its `id` is its place in the depth-first walk.
    func at(_ path: ArraySlice<UInt64>) -> Node? {
        var node = self
        var id = 0
        for step in path {
            guard let i = node.kind == "list" ? node.children.firstIndex(where: { $0.key == step })
                : step < node.children.count ? Int(step) : nil else { return nil }
            id += node.children[..<i].reduce(1) { $0 + $1.size }
            node = node.children[i]
        }
        node.id = UInt64(id)
        return node
    }
}

/// SwiftUI doesn't draw a view again if it is equal, so a change costs what it touches. Don't wrap it in
/// `.equatable()`: a `Spacer` inside that forgets which way its stack runs.
struct NodeView: View, Equatable {
    let node: Node
    let store: Store
    /// The way here from the root, for [[Node.at]].
    var path: [UInt64] = []

    nonisolated static func == (a: Self, b: Self) -> Bool { a.node.stamp == b.node.stamp && a.path == b.path }

    var body: some View {
        node.mods.reduce(AnyView(content)) { $1.apply(to: $0, alignment: node.alignment) }
    }

    @ViewBuilder private var content: some View {
        switch node.kind {
        case "text": Text(node.text)
        case "symbol": Image(systemName: node.icon)
        case "image": FileImage(path: node.text).equatable()
        case "button": Button(node.text) { press() }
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
        case "spacer": Spacer()
        case "divider": Divider()
        case "row": HStack(alignment: node.alignment.vertical, spacing: node.spacing) { positional }
        case "column": VStack(alignment: node.stackAlignment, spacing: node.spacing ?? 12) { positional }
        case "list":
            ScrollView {
                // Only the rows in sight are made, however many there are.
                LazyVStack(alignment: node.stackAlignment, spacing: node.spacing) {
                    ForEach(node.children, id: \.key) { NodeView(node: $0, store: store, path: path + [$0.key]) }
                }
            }
        case "scroll":
            ScrollView { positional.frame(maxWidth: .infinity, alignment: .leading) }
        case "form": Form { positional }.formStyle(.grouped)
        case "section":
            if node.text.isEmpty { Section { positional } } else { Section(node.text) { positional } }
        case "split": split
        default: Text("unknown view: \(node.kind)")
        }
    }

    private var positional: some View {
        ForEach(Array(node.children.enumerated()), id: \.offset) {
            NodeView(node: $1, store: store, path: path + [UInt64($0)])
        }
    }

    /// A press of this button or switch. Blood can change the screen by itself, so the control may have
    /// moved, gone, or become another since it was drawn. Only the one the user saw is pressed.
    private func press() {
        guard let now = store.now.at(path[...]), now.kind == node.kind, now.text == node.text else { return }
        store.send(Event(id: now.id))
    }

    /// A new value for this control. Its label may have changed meanwhile, as a stepper's often does.
    private func send(value: Double) {
        guard let now = store.now.at(path[...]), now.kind == node.kind else { return }
        store.send(Event(id: now.id, value: value))
    }

    /// This view's node in the store's tree, which is newer than `node` until SwiftUI rebuilds the view.
    private var latest: Node {
        store.root.at(path[...]).flatMap { $0.kind == node.kind ? $0 : nil } ?? node
    }

    /// Reads `latest`: a text editor reads its text back before this view is rebuilt, and the old value
    /// would replace what was typed and move the cursor.
    private var text: Binding<String> {
        Binding(
            get: { latest.text },
            set: {
                if $0 != latest.text, let now = store.now.at(path[...]), now.kind == node.kind {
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

    @ViewBuilder private var iconButton: some View {
        let button = Button { press() } label: {
            Label(node.text, systemImage: node.icon).labelStyle(.iconOnly)
        }
        .help(node.text)
        if node.mod("prominent") == nil { button.buttonStyle(.borderless) } else { button }
    }

    private var split: some View {
        NavigationSplitView {
            List(selection: Binding<Int?>(
                get: { node.value < 0 ? nil : Int(node.value) },
                set: { if $0 ?? -1 != Int(node.value) { send(value: Double($0 ?? -1)) } })) {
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
            positional
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .id(node.value)
        }
    }
}
