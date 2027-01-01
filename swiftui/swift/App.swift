import SwiftUI
#if os(macOS)
import AppKit
#endif

// Blood passes these two functions in. Both run on the main thread.
typealias EventFn = @Sendable @convention(c) (UInt64, UnsafePointer<UInt8>?, Int) -> UInt64
typealias ViewFn = @Sendable @convention(c) (UInt64, UnsafeMutablePointer<UInt8>?, Int) -> UInt64

/// A Blood trap aborts the Mac app, but on iOS the call only returns zero. Stop there too.
func checkTrap() {
    #if os(iOS)
    if blood_last_trap_code() != 0 { fatalError("Blood trapped: " + String(cString: blood_last_trap_msg())) }
    #endif
}

/// Mirrors `Event` in `view.blood`.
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
        checkTrap()
        refresh()
    }

    private func refresh() {
        var length = fill()
        if length > buffer.count {
            buffer = [UInt8](repeating: 0, count: length * 2)
            length = fill()
        }
        checkTrap()
        root = try! JSONDecoder().decode(Node.self, from: Data(buffer[..<length]))
    }

    private func fill() -> Int {
        buffer.withUnsafeMutableBufferPointer { Int(view(app, $0.baseAddress, $0.count)) }
    }
}

@MainActor private var title = ""
@MainActor private var store: Store!

struct BloodApp: App {
    var body: some Scene {
        #if os(macOS)
        Window(title, id: "main") { root.frame(minWidth: 420, minHeight: 320) }
        #else
        WindowGroup { root }
        #endif
    }

    private var root: some View { NodeView(node: store.root, store: store).padding() }
}

@_cdecl("bloodswift_ui_run")
func run(_ name: UnsafePointer<UInt8>?, _ nameLength: Int, _ app: UInt64, _ event: EventFn, _ view: ViewFn) {
    let name = String(decoding: UnsafeBufferPointer(start: name, count: nameLength), as: UTF8.self)
    MainActor.assumeIsolated {
        title = name
        store = Store(app: app, event: event, view: view)
        #if os(macOS)
        NSApplication.shared.setActivationPolicy(.regular)
        #endif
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
