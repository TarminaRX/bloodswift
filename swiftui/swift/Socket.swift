import Foundation
import os

/// An open WebSocket, or one on its way to opening.
final class Line: NSObject, URLSessionWebSocketDelegate {
    private struct State {
        var used = false
        /// Messages not yet handed to the network.
        var sending = 0
        var awaitingPong = false
    }

    let socket: URLSessionWebSocketTask
    /// Yields once when the socket opens; ends then, or when it can't.
    let opened: AsyncStream<Void>
    private let tell: AsyncStream<Void>.Continuation
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(_ socket: URLSessionWebSocketTask) {
        self.socket = socket
        (opened, tell) = AsyncStream.makeStream()
        super.init()
        socket.delegate = self
    }

    /// A socket that is still connecting keeps messages, in order, until it opens.
    func send(_ message: URLSessionWebSocketTask.Message) {
        state.withLock { ($0.used, $0.sending) = (true, $0.sending + 1) }
        socket.send(message) { [state] _ in state.withLock { $0.sending -= 1 } }
    }

    /// Asks the server for a sign of life. False if it never answered the last time, unless a message
    /// still going out could be what holds the answer up.
    func ping() -> Bool {
        let (silent, busy) = state.withLock { now in
            defer { now.awaitingPong = true }
            return (now.awaitingPong, now.sending > 0)
        }
        if silent { return busy }
        socket.sendPing { [state] _ in state.withLock { $0.awaitingPong = false } }
        return true
    }

    /// Closes the socket once what was sent has arrived. Closing straight away can cut a large message
    /// short; a server answers a ping only after reading all before it.
    func hangUp() {
        let close = { @Sendable [socket] in socket.cancel(with: .normalClosure, reason: nil) }
        if state.withLock({ $0.used }) { socket.sendPing { _ in close() } } else { close() }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        tell.yield()
        tell.finish()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        tell.finish()
    }
}
