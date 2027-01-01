import Foundation

/// Mirrors `Request` in `cmds.blood`.
struct Request: Decodable {
    let id: UInt64
    let kind: String
    let ms: UInt64
    let job: UInt64
    let url: String?
    let method: String?
    let headers: [Header]?
    let body: Data?
    let save_to: String?
    let text: String?
    let progress: Bool?
    let stream: Bool?
}

/// Mirrors `Header` in `cmds.blood`.
struct Header: Codable {
    let name: String
    let value: String
}

/// Mirrors `Delivery` in `cmds.blood`.
struct Delivery: Encodable {
    let id: UInt64
    var kind = ""
    var job: UInt64 = 0
    var status = 0
    var headers: [Header] = []
    var error = ""
    var sent: Int64 = 0
    var received: Int64 = 0
    var total: Int64?
}

/// Does what Blood's commands ask. It knows them only by id; their messages stay in Blood.
@MainActor
final class Commands {
    weak var store: Store?
    /// Timers, requests and open sockets, which can be cancelled.
    private var tasks: [UInt64: Task<Void, Never>] = [:]
    private var sockets: [UInt64: Line] = [:]
    /// Cancelled sockets that are still saying goodbye.
    private var closing = 0
    /// Background jobs, which can't.
    private var jobs: Set<UInt64> = []

    // No cache: asking again should ask the server again.
    private let session = URLSession(configuration: .ephemeral)

    var count: Int { tasks.count + jobs.count + closing }

    func start(_ requests: [Request]) {
        for r in requests {
            switch r.kind {
            case "after":
                tasks[r.id] = Task {
                    try? await Task.sleep(for: .milliseconds(r.ms))
                    if !Task.isCancelled { finish(Delivery(id: r.id)) }
                }
            case "fetch":
                tasks[r.id] = Task {
                    let (delivery, body) = await run(r)
                    if !Task.isCancelled { finish(delivery, body: body) }
                }
            case "connect":
                connect(r)
            case "send":
                sockets[r.id]?.send(.string(r.text ?? ""))
            case "sendBytes":
                sockets[r.id]?.send(.data(r.body ?? Data()))
            case "run":
                jobs.insert(r.id)
                store?.work(id: r.id, job: r.job)
            case "cancel":
                let task = tasks.removeValue(forKey: r.id)
                if let line = sockets.removeValue(forKey: r.id) {
                    // Its task then ends by itself: cancelling that would cut the connection first.
                    closing += 1
                    line.hangUp()
                } else {
                    task?.cancel()
                }
            default:
                assertionFailure("unknown command: \(r.kind)")
            }
        }
    }

    func finish(_ delivery: Delivery, body: Data? = nil) {
        tasks[delivery.id] = nil
        sockets[delivery.id] = nil
        jobs.remove(delivery.id)
        store?.post(.deliver, delivery, body: body)
    }

    /// Drops what is left. A job still running finishes unheard.
    func stop() {
        store = nil
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
        sockets.values.forEach { $0.socket.cancel(with: .goingAway, reason: nil) }
        sockets = [:]
        closing = 0
    }

    /// Hands over news of a command that isn't finished, unless it was cancelled.
    private func tell(_ delivery: Delivery, body: Data? = nil) {
        if tasks[delivery.id] != nil { store?.post(.deliver, delivery, body: body) }
    }

    private func run(_ r: Request) async -> (Delivery, Data?) {
        let watch = Watch()
        let ticker = r.progress != true ? nil : Task {
            var last: Delivery?
            while true {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                guard let now = watch.progress(id: r.id) else { continue }
                if now.sent != last?.sent || now.received != last?.received { tell(now) }
                last = now
            }
        }
        defer { ticker?.cancel() }
        do {
            let request = try urlRequest(r, schemes: ["http", "https"])
            if r.stream != true { return try await fetch(r, request, in: session, watch: watch) }
            if r.save_to != nil { throw Refusal("a reply can be streamed or saved, not both") }
            return try await stream(r, request, watch: watch)
        } catch {
            return (Delivery(id: r.id, error: error.localizedDescription), nil)
        }
    }

    /// Hands over the body as it arrives. What comes while the app is busy waits, and goes as one part.
    private func stream(_ r: Request, _ request: URLRequest, watch: Watch) async throws -> (Delivery, Data?) {
        let incoming = Incoming()
        let task = session.dataTask(with: request)
        task.delegate = incoming
        watch.task = task
        return try await withTaskCancellationHandler {
            task.resume()
            var refused = Data()
            for await _ in incoming.news {
                let now = incoming.take()
                let ok = now.response.map { (200..<300).contains(delivery(r.id, $0).status) } ?? false
                if !now.data.isEmpty {
                    if ok { tell(Delivery(id: r.id, kind: "part"), body: now.data) } else { refused += now.data }
                }
                if let error = now.error { throw error }
                if now.done, let response = now.response { return (delivery(r.id, response), refused) }
            }
            throw CancellationError()
        } onCancel: {
            task.cancel()
        }
    }

    private func connect(_ r: Request) {
        do {
            let socket = session.webSocketTask(with: try urlRequest(r, schemes: ["ws", "wss"]))
            // The default of 1 MB would end the connection on a larger message.
            socket.maximumMessageSize = 64 << 20
            // Kept from the start, for messages sent along with the `connect`.
            let line = Line(socket)
            sockets[r.id] = line
            tasks[r.id] = Task {
                let delivery = await listen(r.id, line)
                if sockets[r.id] != nil { finish(delivery) } else { closing -= 1 }
            }
        } catch {
            let refused = Delivery(id: r.id, error: error.localizedDescription)
            tasks[r.id] = Task { if !Task.isCancelled { finish(refused) } }
        }
    }

    /// Opens a socket and hands over its messages until it ends.
    private func listen(_ id: UInt64, _ line: Line) async -> Delivery {
        let socket = line.socket
        socket.resume()
        var silent = false
        let pings = Task {
            // Also keeps routers from dropping a quiet connection.
            while true {
                try? await Task.sleep(for: .seconds(20))
                if Task.isCancelled { return }
                if !line.ping() {
                    silent = true
                    return socket.cancel()
                }
            }
        }
        defer { pings.cancel() }
        for await _ in line.opened { tell(Delivery(id: id, kind: "open")) }
        do {
            while true {
                switch try await socket.receive() {
                case .string(let text): tell(Delivery(id: id, kind: "text"), body: Data(text.utf8))
                case .data(let data): tell(Delivery(id: id, kind: "bytes"), body: data)
                @unknown default: break
                }
            }
        } catch {
            if silent { return Delivery(id: id, error: "the server stopped answering") }
            if socket.closeCode != .invalid {
                let reason = socket.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? ""
                return Delivery(id: id, kind: "closed", status: socket.closeCode.rawValue, error: reason)
            }
            if let http = socket.response as? HTTPURLResponse, http.statusCode != 101 {
                return Delivery(id: id, error: "the server answered HTTP \(http.statusCode), not a WebSocket")
            }
            return Delivery(id: id, error: error.localizedDescription)
        }
    }
}
