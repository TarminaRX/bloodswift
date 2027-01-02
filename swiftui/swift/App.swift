import SwiftUI
#if os(macOS)
import AppKit
#endif

/// One turn of the app, in Blood: an `Op` and its argument. All but `work` run on the main thread.
typealias Turns = @Sendable @convention(block) (UInt64, UInt64) -> UInt64

@_cdecl("bloodswift_ui_read")
func read(_ out: UnsafeMutablePointer<UInt8>?, _ room: Int) -> Int {
    nonisolated(unsafe) let out = out
    return MainActor.assumeIsolated {
        if let out, Mail.incoming.count <= room { Mail.incoming.copyBytes(to: out, count: Mail.incoming.count) }
        return Mail.incoming.count
    }
}

@_cdecl("bloodswift_ui_write")
func write(_ bytes: UnsafePointer<UInt8>?, _ count: Int) {
    let data = bytes.map { Data(bytes: $0, count: count) } ?? Data()
    MainActor.assumeIsolated { Mail.outgoing = data }
}

/// A Blood trap aborts the Mac app, but on iOS the call only returns zero. Stop there too.
/// Call it right after Blood returns, on the same thread.
func checkTrap() {
    #if os(iOS)
    if blood_last_trap_code() != 0 { fatalError("Blood trapped: " + String(cString: blood_last_trap_msg())) }
    #endif
}

/// Mirrors the cases of `App.turn` in `app.blood`.
enum Op: UInt64 { case view, event, commands, deliver, work }

/// Mirrors `Event` in `view.blood`.
struct Event: Encodable {
    let id: UInt64
    var text = ""
    var value = 0.0
}

@MainActor private var title = ""
@MainActor private var store: Store!

struct BloodApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some Scene {
        #if os(macOS)
        let _ = store.commands.openWindow = {
            openWindow(id: "main")
            NSApp.activate()
        }
        Window(title, id: "main") { Root(store: store).frame(minWidth: 420, minHeight: 320) }
            .commands { MenuBar(store: store) }
        MenuBarExtra(isInserted: Binding(get: { store.root.menuBar != nil }, set: { _ in })) {
            if let (i, icon) = store.root.menuBar {
                Children(node: icon, store: store, path: [.extra(i)]).environment(\.place, .menu)
            }
        } label: {
            if let (_, icon) = store.root.menuBar {
                // A `Label` here goes by the symbol's own name, whatever its title.
                if icon.icon.isEmpty { Text(icon.text) } else {
                    Image(systemName: icon.icon).accessibilityLabel(icon.text)
                }
            }
        }
        #else
        WindowGroup { Root(store: store) }
        #endif
    }
}

#if os(macOS)
/// An app with an icon in the menu bar stays when its window closes.
private final class Delegate: NSObject, NSApplicationDelegate {
    func application(_ app: NSApplication, open urls: [URL]) {
        guard let (i, _) = store.root.extra("onOpen") else { return }
        store.fire([.extra(i)], "onOpen", text: urls.filter(\.isFileURL).map { $0.path(percentEncoded: false) }.joined(separator: "\0"))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { store.root.menuBar == nil }
}
#endif

@_cdecl("bloodswift_ui_run")
func run(_ name: UnsafePointer<UInt8>?, _ nameLength: Int, _ turns: @escaping Turns) {
    let name = String(decoding: UnsafeBufferPointer(start: name, count: nameLength), as: UTF8.self)
    MainActor.assumeIsolated {
        title = name
        store = Store(turns)
        #if os(macOS)
        NSApplication.shared.setActivationPolicy(.regular)
        #endif
        BloodApp.main()
    }
}

/// Test hook: sends `count` slider events through the full event, view and decode path.
/// Returns the average nanoseconds per round trip.
@_cdecl("bloodswift_ui_bench")
func bench(_ turns: @escaping Turns, _ node: UInt64, _ count: UInt64) -> UInt64 {
    MainActor.assumeIsolated {
        let store = Store(turns)
        let began = ContinuousClock.now
        for i in 0..<count { store.send(Event(id: node, value: Double(10 + i % 20))) }
        let spent = ContinuousClock.now - began
        return UInt64(spent / .nanoseconds(1)) / count
    }
}

/// Test hook: runs the main loop, without a window, until no command is left or `limit`
/// milliseconds pass. Returns how many were left.
@_cdecl("bloodswift_ui_settle")
func settle(_ turns: @escaping Turns, _ limit: UInt64) -> UInt64 {
    MainActor.assumeIsolated {
        let store = Store(turns)
        let deadline = ContinuousClock.now + .milliseconds(limit)
        while store.commands.count > 0 && ContinuousClock.now < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        let left = store.commands.count
        store.stop()
        return UInt64(left)
    }
}

/// Test hook: presses node 1 `steps` times, checking the tree here against a whole one after each. Every
/// `spoil`th press first spoils it, by turns losing a node and missing a frame. Returns how many checks
/// failed in the high half, and how many times the tree was asked for again in the low.
@_cdecl("bloodswift_ui_mirror")
func mirror(_ turns: @escaping Turns, _ steps: UInt64, _ spoil: UInt64) -> UInt64 {
    MainActor.assumeIsolated {
        let store = Store(turns)
        var wrong: UInt64 = 0
        for step in 0..<steps {
            if spoil > 0 && step % spoil == 0 { store.spoil(losingNode: (step / spoil) % 2 == 0) }
            store.send(Event(id: 1))
            if !store.faithful() { wrong += 1 }
        }
        let repairs = UInt64(store.repairs)
        store.stop()
        return wrong << 32 | repairs
    }
}
