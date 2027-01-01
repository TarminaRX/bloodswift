import Foundation

/// Mirrors `Request` in `cmds.blood`.
struct Request: Decodable {
    let id: UInt64
    let kind: String
    let ms: UInt64
    let url: String
    let job: UInt64
}

/// Mirrors `Delivery` in `cmds.blood`.
struct Delivery: Encodable {
    let id: UInt64
    var job: UInt64 = 0
    var status = 0
    var body = ""
    var error = ""
}

/// Does what Blood's commands ask. It knows them only by id; their messages stay in Blood.
@MainActor
final class Commands {
    weak var store: Store?
    /// Timers and requests, which can be cancelled.
    private var tasks: [UInt64: Task<Void, Never>] = [:]
    /// Background jobs, which can't.
    private var jobs: Set<UInt64> = []

    // No cache: asking again should ask the server again.
    private let session = URLSession(configuration: .ephemeral)

    var count: Int { tasks.count + jobs.count }

    func start(_ requests: [Request]) {
        for r in requests {
            switch r.kind {
            case "after":
                tasks[r.id] = Task {
                    try? await Task.sleep(for: .milliseconds(r.ms))
                    if !Task.isCancelled { finish(Delivery(id: r.id)) }
                }
            case "get":
                tasks[r.id] = Task {
                    let delivery = await get(r.id, r.url)
                    if !Task.isCancelled { finish(delivery) }
                }
            case "run":
                jobs.insert(r.id)
                store?.work(id: r.id, job: r.job)
            case "cancel":
                tasks.removeValue(forKey: r.id)?.cancel()
            default:
                assertionFailure("unknown command: \(r.kind)")
            }
        }
    }

    func finish(_ delivery: Delivery) {
        tasks[delivery.id] = nil
        jobs.remove(delivery.id)
        store?.post(.deliver, delivery)
    }

    /// Drops what is left. A job still running finishes unheard.
    func stop() {
        store = nil
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
    }

    private func get(_ id: UInt64, _ address: String) async -> Delivery {
        guard let url = URL(string: address), url.scheme == "http" || url.scheme == "https" else {
            return Delivery(id: id, error: "not an http or https address: \(address)")
        }
        do {
            let (data, response) = try await session.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return Delivery(id: id, status: status, body: String(decoding: data, as: UTF8.self))
        } catch {
            return Delivery(id: id, error: error.localizedDescription)
        }
    }
}
