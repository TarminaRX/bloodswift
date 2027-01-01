import SwiftUI

/// Mirrors `Node` in `view.blood`.
struct Node: Decodable {
    let id: UInt64
    let key: UInt64
    let kind: String
    let text: String
    let prompt: String
    let on: Bool
    let value: Double
    let children: [Node]
}

struct NodeView: View {
    let node: Node
    let store: Store

    var body: some View {
        switch node.kind {
        case "text": Text(node.text)
        case "button": Button(node.text) { store.send(Event(id: node.id)) }
        case "toggle":
            Toggle(node.text, isOn: Binding(get: { node.on }, set: { _ in store.send(Event(id: node.id)) }))
        case "field":
            TextField(node.prompt, text: Binding(
                get: { node.text },
                set: { if $0 != node.text { store.send(Event(id: node.id, text: $0)) } }))
        case "slider":
            Slider(value: Binding(get: { node.value }, set: { store.send(Event(id: node.id, value: $0)) }), in: 10...30)
        case "row": HStack { positional }
        case "column": VStack(alignment: .leading, spacing: 12) { positional }
        case "list":
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(node.children, id: \.key) { NodeView(node: $0, store: store) }
                }
            }
        default: Text("unknown view: \(node.kind)")
        }
    }

    private var positional: some View {
        ForEach(Array(node.children.enumerated()), id: \.offset) { NodeView(node: $1, store: store) }
    }
}
