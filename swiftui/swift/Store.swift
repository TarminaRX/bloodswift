import Foundation
import Observation

/// What passes between Swift and Blood in a turn, as Blood reads and writes it from within.
@MainActor enum Mail {
    static var incoming = Data()
    static var outgoing = Data()
}

/// Mirrors `frame` in `diff.blood`: the whole tree, or what changed in it.
struct Frame: Decodable {
    /// Counts the frames. A patch fits only the tree of the frame before it.
    let rev: UInt64
    /// How many nodes the tree has afterwards.
    let count: Int
    let root: Node?
    let patch: Patch?
}

/// The changes to one node, child `i` of its parent.
struct Patch: Decodable {
    let i: Int
    /// Its new fields, without children.
    let set: Node?
    /// How many children it had, and what its new ones are made of.
    let was: Int?
    let kids: [Piece]?
    let sub: [Patch]?
    /// The same for what `.With` added: one patch, in a list since a struct can't hold itself.
    let more: [Patch]?
}

/// Old children to keep, or a new one.
struct Piece: Decodable {
    let from: Int?
    let count: Int?
    let node: Node?
}

extension Node {
    /// Stamps and measures a subtree that has just arrived.
    mutating func seal(_ stamps: inout UInt64) {
        for i in children.indices { children[i].seal(&stamps) }
        for i in extras.indices { extras[i].seal(&stamps) }
        measure()
        stamps += 1
        stamp = stamps
    }

    /// False if the patch doesn't fit, which leaves the tree partly changed. Every node it touches gets a
    /// new stamp, and so does every one above it: views with an unchanged stamp aren't drawn again.
    mutating func apply(_ patch: Patch, _ stamps: inout UInt64) -> Bool {
        if var next = patch.set {
            next.children = children
            next.extras = extras
            self = next
        }
        guard Node.apply(patch, to: &children, &stamps) else { return false }
        for change in patch.more ?? [] {
            guard Node.apply(change, to: &extras, &stamps) else { return false }
        }
        measure()
        stamps += 1
        stamp = stamps
        return true
    }

    /// The part of a patch about a list of nodes: which to keep, and what changed in them.
    private static func apply(_ patch: Patch, to list: inout [Node], _ stamps: inout UInt64) -> Bool {
        if let pieces = patch.kids {
            guard patch.was == list.count else { return false }
            var next: [Node] = []
            next.reserveCapacity(list.count + 1)
            for piece in pieces {
                if var node = piece.node {
                    node.seal(&stamps)
                    next.append(node)
                } else if let from = piece.from, let count = piece.count, from >= 0, count >= 0, count <= list.count - from {
                    next += list[from..<from + count]
                } else {
                    return false
                }
            }
            list = next
        }
        for change in patch.sub ?? [] {
            guard list.indices.contains(change.i), list[change.i].apply(change, &stamps) else { return false }
        }
        return true
    }

    mutating func measure() {
        size = extras.reduce(children.reduce(1) { $0 + $1.size }) { $0 + $1.size }
    }
}

extension Node {
    /// Without what may differ between two trees that show the same: only a list's children have keys of
    /// their own, and the others' stand for the id they arrived with.
    var plain: Node {
        var node = self
        node.id = 0
        node.stamp = 0
        node.size = 1
        node.children = children.map {
            var child = $0.plain
            if kind != "list" { child.key = 0 }
            return child
        }
        node.extras = extras.map {
            var extra = $0.plain
            extra.key = 0
            return extra
        }
        return node
    }
}

/// Holds the last view Blood described, and keeps it current. All app state stays in Blood.
@MainActor @Observable
final class Store {
    private(set) var root: Node!
    @ObservationIgnored private let turns: Turns
    @ObservationIgnored private var inbox: [(Op, Data)] = []
    @ObservationIgnored private var busy = false
    @ObservationIgnored let commands = Commands()

    @ObservationIgnored private var rev: UInt64 = 0
    @ObservationIgnored private var stamps: UInt64 = 0
    /// Blood may have something the screen doesn't show yet.
    @ObservationIgnored private var stale = false
    /// A draw is booked for the next frame.
    @ObservationIgnored private var booked = false
    @ObservationIgnored private var drawn = ContinuousClock.now
    /// How often what Blood sent didn't fit, and the whole tree was asked for.
    @ObservationIgnored private(set) var repairs = 0
    private static let frame = Duration.seconds(1) / 60

    init(_ turns: @escaping Turns) {
        self.turns = turns
        commands.store = self
        draw()
        collect()
    }

    /// The tree as Blood has it now. Ask for it before sending an event: ids number the latest tree.
    var now: Node {
        if stale && !busy { draw() }
        return root
    }

    func send(_ e: Event) { post(.event, e) }

    /// Gives Blood an event or a finished command. One that arrives while Blood is busy, say from a
    /// dialog `update` opened, waits its turn: Blood traps on a second borrow of the app.
    /// `body` follows the JSON, after a newline. The JSON itself never holds one.
    ///
    /// What the user did shows at once. News from commands, which can come hundreds of times a second,
    /// is drawn once a frame.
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
            let (op, message) = inbox.removeFirst()
            Mail.incoming = message
            _ = turn(op)
            collect()
            stale = true
            if op == .event { draw() }
        }
        pace()
    }

    /// Runs `perform` for one job on a background thread, then hands back the id of its result.
    func work(id: UInt64, job: UInt64) {
        let turns = turns
        DispatchQueue.global(qos: .userInitiated).async {
            let result = turns(Op.work.rawValue, job)
            checkTrap()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.commands.finish(Delivery(id: id, job: result)) }
            }
        }
    }

    /// Drops the commands and any draw still to come, before the app is taken apart.
    func stop() {
        stale = false
        commands.stop()
    }

    /// Draws now if a frame has passed since the last draw, or else when it has.
    private func pace() {
        guard stale, !booked else { return }
        let wait = Self.frame - (ContinuousClock.now - drawn)
        if wait <= .zero { return draw() }
        booked = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait / .seconds(1)) {
            MainActor.assumeIsolated {
                self.booked = false
                // While Blood is busy, the loop in `post` will come back to it.
                if !self.busy { self.pace() }
            }
        }
    }

    private func draw() {
        stale = false
        drawn = .now
        if take(whole: false) { return }
        // Blood and Swift disagree about what is on screen, so start over.
        repairs += 1
        _ = take(whole: true)
    }

    /// False if what Blood sent doesn't fit what is here.
    private func take(whole: Bool) -> Bool {
        guard turn(.view, whole ? 1 : 0) else { return true }
        guard let frame = try? JSONDecoder().decode(Frame.self, from: Mail.outgoing) else {
            precondition(!whole, "Blood sent a view that can't be read")
            return false
        }
        var next: Node
        if let all = frame.root {
            next = all
            next.seal(&stamps)
        } else {
            guard let patch = frame.patch, frame.rev == rev + 1, root != nil else { return false }
            next = root
            guard next.apply(patch, &stamps), next.size == frame.count else { return false }
        }
        root = next
        rev = frame.rev
        return true
    }

    /// For tests: whether the screen's tree is what Blood sends whole, new fields and all, and every
    /// node in it is found under the id Blood gave it.
    func faithful() -> Bool {
        if stale { draw() }
        guard turn(.view, 1), let frame = try? JSONDecoder().decode(Frame.self, from: Mail.outgoing),
              let all = frame.root else { return false }
        rev = frame.rev
        return String(describing: all.plain) == String(describing: root.plain) && numbered(all, [])
    }

    private func numbered(_ node: Node, _ path: [Step]) -> Bool {
        root.at(path[...])?.id == node.id
            && node.children.enumerated().allSatisfy { i, child in
                numbered(child, path + [.child(node.kind == "list" ? child.key : UInt64(i))])
            }
            && node.extras.enumerated().allSatisfy { i, extra in numbered(extra, path + [.extra(i)]) }
    }

    /// For tests: spoils the tree here, by losing a node or by missing a frame.
    func spoil(losingNode: Bool) {
        guard losingNode else { return rev -= 1 }
        var next: Node = root
        next.children.removeLast()
        next.measure()
        root = next
    }

    private func collect() {
        if turn(.commands) { commands.start(try! JSONDecoder().decode([Request].self, from: Mail.outgoing)) }
    }

    /// True if Blood had something to say.
    private func turn(_ op: Op, _ arg: UInt64 = 0) -> Bool {
        let answered = turns(op.rawValue, arg) != 0
        checkTrap()
        return answered
    }
}
