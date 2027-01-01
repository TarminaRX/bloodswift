import SwiftUI
#if os(macOS)
import AppKit
#endif

// Blood passes this one function in. Everything but `work` must run on the main thread.
typealias CallFn = @Sendable @convention(c) (UInt64, UInt64, UnsafeMutablePointer<UInt8>?, Int) -> UInt64

/// A Blood trap aborts the Mac app, but on iOS the call only returns zero. Stop there too.
/// Call it right after Blood returns, on the same thread.
func checkTrap() {
    #if os(iOS)
    if blood_last_trap_code() != 0 { fatalError("Blood trapped: " + String(cString: blood_last_trap_msg())) }
    #endif
}

/// Mirrors the `op` cases of `handle` in `app.blood`.
enum Op: UInt64 { case view, event, commands, deliver, work }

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
    @ObservationIgnored private let call: CallFn
    @ObservationIgnored private var buffer = [UInt8](repeating: 0, count: 4096)
    @ObservationIgnored private var inbox: [(Op, Data)] = []
    @ObservationIgnored private var busy = false
    @ObservationIgnored let commands = Commands()

    init(app: UInt64, call: CallFn) {
        self.app = app
        self.call = call
        root = Node(id: 0, key: 0, kind: "text", text: "", prompt: "", on: false, value: 0, children: [])
        commands.store = self
        refresh()
        collect()
    }

    func send(_ e: Event) { post(.event, e) }

    /// Gives Blood an event or a finished command. One that arrives while Blood is busy, say from a
    /// dialog `update` opened, waits its turn: Blood traps on a second borrow of the app.
    /// `body` follows the JSON, after a newline. The JSON itself never holds one.
    func post(_ op: Op, _ value: some Encodable, body: Data? = nil) {
        var message = try! JSONEncoder().encode(value)
        if let body {
            message.append(10)
            message.append(body)
        }
        inbox.append((op, message))
        if busy { return }
        busy = true
        defer { busy = false }
        while !inbox.isEmpty {
            var (op, json) = inbox.removeFirst()
            _ = json.withUnsafeMutableBytes { call(app, op.rawValue, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
            checkTrap()
            collect()
            refresh()
        }
    }

    /// Runs `perform` for one job on a background thread, then hands back the id of its result.
    func work(id: UInt64, job: UInt64) {
        let call = call
        DispatchQueue.global(qos: .userInitiated).async {
            let result = call(job, Op.work.rawValue, nil, 0)
            checkTrap()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.commands.finish(Delivery(id: id, job: result)) }
            }
        }
    }

    private func collect() {
        let length = fill(.commands)
        if length > 0 { commands.start(try! JSONDecoder().decode([Request].self, from: Data(buffer[..<length]))) }
    }

    private func refresh() {
        let length = fill(.view)
        root = try! JSONDecoder().decode(Node.self, from: Data(buffer[..<length]))
    }

    /// Reads from Blood into `buffer`, growing it until the answer fits.
    private func fill(_ op: Op) -> Int {
        while true {
            let length = buffer.withUnsafeMutableBufferPointer { Int(call(app, op.rawValue, $0.baseAddress, $0.count)) }
            checkTrap()
            if length <= buffer.count { return length }
            buffer = [UInt8](repeating: 0, count: length * 2)
        }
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

    /// A split view runs to the window's edges: padding would push it under the toolbar.
    private var root: some View {
        NodeView(node: store.root, store: store).padding(store.root.kind == "split" ? 0 : 16)
    }
}

@_cdecl("bloodswift_ui_run")
func run(_ name: UnsafePointer<UInt8>?, _ nameLength: Int, _ app: UInt64, _ call: CallFn) {
    let name = String(decoding: UnsafeBufferPointer(start: name, count: nameLength), as: UTF8.self)
    MainActor.assumeIsolated {
        title = name
        store = Store(app: app, call: call)
        #if os(macOS)
        NSApplication.shared.setActivationPolicy(.regular)
        #endif
        BloodApp.main()
    }
}

/// Test hook: sends `count` slider events through the full event, view and decode path.
/// Returns the average nanoseconds per round trip.
@_cdecl("bloodswift_ui_bench")
func bench(_ app: UInt64, _ call: CallFn, _ node: UInt64, _ count: UInt64) -> UInt64 {
    MainActor.assumeIsolated {
        let store = Store(app: app, call: call)
        let began = ContinuousClock.now
        for i in 0..<count { store.send(Event(id: node, value: Double(10 + i % 20))) }
        let spent = ContinuousClock.now - began
        return UInt64(spent / .nanoseconds(1)) / count
    }
}

/// Test hook: runs the main loop, without a window, until no command is left or `limit`
/// milliseconds pass. Returns how many were left.
@_cdecl("bloodswift_ui_settle")
func settle(_ app: UInt64, _ call: CallFn, _ limit: UInt64) -> UInt64 {
    MainActor.assumeIsolated {
        let store = Store(app: app, call: call)
        let deadline = ContinuousClock.now + .milliseconds(limit)
        while store.commands.count > 0 && ContinuousClock.now < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        let left = store.commands.count
        store.commands.stop()
        return UInt64(left)
    }
}
