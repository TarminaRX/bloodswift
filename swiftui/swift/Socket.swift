import Foundation
import Network
import os
#if os(macOS)
import AppKit
#else
import UIKit
#endif

typealias SocketMessage = URLSessionWebSocketTask.Message

/// A WebSocket command: one connection, or with `reconnect` one after another.
@MainActor
final class Socket {
    private let reconnect: Bool
    private let make: () -> Connection
    private var connection: Connection
    private var opened = false
    /// Sent before the first opening. Kept here, as the first connection may fail.
    private var early: [SocketMessage] = []
    private var ended = false
    private var pause: Task<Void, Never>?

    init(reconnect: Bool, make: @escaping () -> Connection) {
        self.reconnect = reconnect
        self.make = make
        connection = make()
    }

    func send(_ message: SocketMessage) {
        if opened { connection.send(message) } else { early.append(message) }
    }

    /// Closes the socket once what was sent has arrived.
    func hangUp() {
        ended = true
        pause?.cancel()
        // Waiting for the first opening, with something to say: `run` hangs up after that.
        if opened || early.isEmpty { connection.hangUp() }
    }

    func drop() {
        ended = true
        pause?.cancel()
        connection.task.cancel(with: .goingAway, reason: nil)
    }

    /// Hands over events until the socket ends, and returns the last. `mayRetry` is for this class.
    func run(_ tell: @escaping (Delivery, Data?) -> Void) async -> (Delivery, mayRetry: Bool) {
        let watcher = reconnect ? Task { for await _ in Wakeups.all() { wake() } } : nil
        defer { watcher?.cancel() }
        var wait = 1.0
        while true {
            let began = ContinuousClock.now
            let end = await talk(tell)
            if ended || !reconnect || !end.mayRetry { return end }
            // A connection that held was a good one. One dropped at once shouldn't be hammered.
            if opened, ContinuousClock.now - began > .seconds(10) { wait = 1 }
            // Random, so that a server's clients don't all come back at the same moment.
            let pause = wait * .random(in: 0.5...1)
            wait = min(wait * 2, 30)
            let why = end.0.error.isEmpty ? "the server closed the connection" : end.0.error
            tell(Delivery(kind: "lost", error: why, retry_ms: Int64(pause * 1000)), nil)
            self.pause = Task { try? await Task.sleep(for: .seconds(pause)) }
            await self.pause?.value
            self.pause = nil
            if ended { return end }
            connection = make()
        }
    }

    /// The network came, went or changed, or the device woke up: don't sit out the pause, and don't trust
    /// an open connection. It can be dead without the system saying so, as in airplane mode.
    private func wake() {
        pause?.cancel()
        let connection = connection
        Task { if !(await connection.answers(within: .seconds(5))) { connection.giveUp() } }
    }

    /// One connection, from opening to its end.
    private func talk(_ tell: (Delivery, Data?) -> Void) async -> (Delivery, mayRetry: Bool) {
        let connection = connection
        connection.task.resume()
        let pings = Task {
            // Also keeps routers from dropping a quiet connection.
            while true {
                try? await Task.sleep(for: .seconds(20))
                if Task.isCancelled { return }
                if !(await connection.answers(within: .seconds(20))) { return connection.giveUp() }
            }
        }
        defer { pings.cancel() }
        for await _ in connection.opened {
            opened = true
            early.forEach(connection.send)
            early = []
            if ended { connection.hangUp() } else { tell(Delivery(kind: "open"), nil) }
        }
        do {
            while true {
                switch try await connection.task.receive() {
                case .string(let text): tell(Delivery(kind: "text"), Data(text.utf8))
                case .data(let data): tell(Delivery(kind: "bytes"), data)
                @unknown default: break
                }
            }
        } catch {
            return connection.ending(error)
        }
    }
}

/// One connection to a server.
final class Connection: NSObject, URLSessionWebSocketDelegate {
    private struct State {
        var used = false
        /// Messages not yet handed to the network.
        var sending = 0
        var silent = false
    }

    let task: URLSessionWebSocketTask
    /// Yields once when the connection opens; ends then, or when it can't.
    let opened: AsyncStream<Void>
    private let tell: AsyncStream<Void>.Continuation
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(_ task: URLSessionWebSocketTask) {
        self.task = task
        (opened, tell) = AsyncStream.makeStream()
        super.init()
        // The default of 1 MB would end the connection on a larger message.
        task.maximumMessageSize = 64 << 20
        task.delegate = self
    }

    func send(_ message: SocketMessage) {
        state.withLock { ($0.used, $0.sending) = (true, $0.sending + 1) }
        task.send(message) { [state] _ in state.withLock { $0.sending -= 1 } }
    }

    /// False if the server lets a ping go unanswered. A message still going out can hold the answer up,
    /// so then it gets the benefit of the doubt. A ping that can't be sent says nothing either: the
    /// connection is ending by itself then.
    func answers(within limit: Duration) async -> Bool {
        let (answer, got) = AsyncStream<Bool>.makeStream()
        task.sendPing { _ in got.yield(true) }
        let timer = Task {
            try? await Task.sleep(for: limit)
            got.yield(false)
        }
        defer { timer.cancel() }
        for await ok in answer { return ok || state.withLock { $0.sending > 0 } }
        return true
    }

    /// Ends a connection whose server has stopped answering.
    func giveUp() {
        state.withLock { $0.silent = true }
        task.cancel()
    }

    /// Closes once what was sent has arrived. Closing straight away can cut a large message short; a
    /// server answers a ping only after reading all before it.
    func hangUp() {
        let close = { @Sendable [task] in task.cancel(with: .normalClosure, reason: nil) }
        if state.withLock({ $0.used }) { task.sendPing { _ in close() } } else { close() }
    }

    /// How the connection ended, and whether another might fare better.
    func ending(_ error: any Error) -> (Delivery, mayRetry: Bool) {
        if state.withLock({ $0.silent }) { return (Delivery(error: "the server stopped answering"), true) }
        let code = task.closeCode.rawValue
        if code != 0 {
            // URLSession reports codes it doesn't know, such as 1012, as 1005 with scraps for a reason.
            let reason = code == 1005 ? "" : task.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? ""
            // Going away, no code, cut off, server error, restarting, overloaded, bad gateway. The
            // others are a goodbye or a refusal, and those from 3000 up are the app's own.
            return (Delivery(kind: "closed", status: code, error: reason), [1001, 1005, 1006, 1011, 1012, 1013, 1014].contains(code))
        }
        if let http = task.response as? HTTPURLResponse, http.statusCode != 101 {
            let status = http.statusCode
            return (Delivery(error: "the server answered HTTP \(status), not a WebSocket"), status >= 500 || status == 408 || status == 429)
        }
        return (Delivery(error: error.localizedDescription), true)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        tell.yield()
        tell.finish()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        tell.finish()
    }
}

/// Moments when connections deserve a second look: the network changed, or the device woke up.
private enum Wakeups {
    @MainActor static func all() -> AsyncStream<Void> {
        let (moments, tell) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let monitor = NWPathMonitor()
        let first = OSAllocatedUnfairLock(initialState: true)
        monitor.pathUpdateHandler = { _ in
            // The first update only tells how things stand.
            let news = first.withLock { now in
                defer { now = false }
                return !now
            }
            if news { tell.yield() }
        }
        monitor.start(queue: .global())
        #if os(macOS)
        let (center, name) = (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)
        #else
        let (center, name) = (NotificationCenter.default, UIApplication.willEnterForegroundNotification)
        #endif
        let woke = Task { for await _ in center.notifications(named: name).map({ _ in }) { tell.yield() } }
        tell.onTermination = { _ in
            monitor.cancel()
            woke.cancel()
        }
        return moments
    }
}
