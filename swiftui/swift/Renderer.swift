import AppKit
import SwiftUI

// Blood passes these two functions in. Both run on the main thread.
typealias EventFn = @Sendable @convention(c) (UInt64, UnsafePointer<UInt8>?, Int) -> UInt64
typealias ViewFn = @Sendable @convention(c) (UInt64, UnsafeMutablePointer<UInt8>?, Int) -> UInt64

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

struct Event: Encodable {
    let id: UInt64
    var text = ""
    var value = 0.0
}

/// Holds the last view Blood described. All app state stays in Blood.
@MainActor @Observable
final class Store {
    private(set) var root: Node
    @ObservationIgnored private let app: UInt64
    @ObservationIgnored private let event: EventFn
    @ObservationIgnored private let view: ViewFn
    @ObservationIgnored private var buffer = [UInt8](repeating: 0, count: 4096)

    init(app: UInt64, event: EventFn, view: ViewFn) {
        self.app = app
        self.event = event
        self.view = view
        root = Node(id: 0, key: 0, kind: "text", text: "", prompt: "", on: false, value: 0, children: [])
        refresh()
    }

    func send(_ e: Event) {
        let json = try! JSONEncoder().encode(e)
        _ = json.withUnsafeBytes { event(app, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        refresh()
    }

    private func refresh() {
        var length = fill()
        if length > buffer.count {
            buffer = [UInt8](repeating: 0, count: length * 2)
            length = fill()
        }
        root = try! JSONDecoder().decode(Node.self, from: Data(buffer[..<length]))
    }

    private func fill() -> Int {
        buffer.withUnsafeMutableBufferPointer { Int(view(app, $0.baseAddress, $0.count)) }
    }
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

@MainActor private var title = ""
@MainActor private var store: Store!

struct BloodApp: App {
    var body: some Scene {
        Window(title, id: "main") {
            NodeView(node: store.root, store: store).padding().frame(minWidth: 420, minHeight: 320)
        }
    }
}

@_cdecl("bloodswift_ui_run")
func run(_ name: UnsafePointer<UInt8>?, _ nameLength: Int, _ app: UInt64, _ event: EventFn, _ view: ViewFn) {
    let name = String(decoding: UnsafeBufferPointer(start: name, count: nameLength), as: UTF8.self)
    MainActor.assumeIsolated {
        title = name
        store = Store(app: app, event: event, view: view)
        NSApplication.shared.setActivationPolicy(.regular)
        BloodApp.main()
    }
}

/// Test hook: sends `count` slider events through the full event, view and decode path.
/// Returns the average nanoseconds per round trip.
@_cdecl("bloodswift_ui_bench")
func bench(_ app: UInt64, _ event: EventFn, _ view: ViewFn, _ node: UInt64, _ count: UInt64) -> UInt64 {
    MainActor.assumeIsolated {
        let store = Store(app: app, event: event, view: view)
        let began = ContinuousClock.now
        for i in 0..<count { store.send(Event(id: node, value: Double(10 + i % 20))) }
        let spent = ContinuousClock.now - began
        return UInt64(spent / .nanoseconds(1)) / count
    }
}
