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
}

/// Mirrors `Header` in `cmds.blood`.
struct Header: Codable {
    let name: String
    let value: String
}

/// Mirrors `Delivery` in `cmds.blood`.
struct Delivery: Encodable {
    let id: UInt64
    var job: UInt64 = 0
    var status = 0
    var headers: [Header] = []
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
            case "fetch":
                tasks[r.id] = Task {
                    let (delivery, body) = await fetch(r, in: session)
                    if !Task.isCancelled { finish(delivery, body: body) }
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

    func finish(_ delivery: Delivery, body: Data? = nil) {
        tasks[delivery.id] = nil
        jobs.remove(delivery.id)
        store?.post(.deliver, delivery, body: body)
    }

    /// Drops what is left. A job still running finishes unheard.
    func stop() {
        store = nil
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
    }
}

/// Sends one request and waits for all of its reply, off the main thread.
private func fetch(_ r: Request, in session: URLSession) async -> (Delivery, Data?) {
    func failed(_ why: String) -> (Delivery, Data?) { (Delivery(id: r.id, error: why), nil) }

    let address = r.url ?? "", method = r.method ?? "GET", headers = r.headers ?? []
    guard let url = URL(string: address), url.scheme == "http" || url.scheme == "https" else {
        return failed("not an http or https address: \(address)")
    }
    // A line break would let text from a user add headers of its own, and URLSession garbles accents.
    let parts = [method] + headers.flatMap { [$0.name, $0.value] }
    guard parts.allSatisfy({ $0.utf8.allSatisfy { (32...126).contains($0) || $0 == 9 } }) else {
        return failed("a method or header can hold only plain ASCII text on one line")
    }
    if method == "GET", r.body != nil { return failed("a GET can't have a body") }

    var request = URLRequest(url: url, timeoutInterval: Double(r.ms) / 1000)
    request.httpMethod = method
    request.httpBody = r.body
    for h in headers { request.addValue(h.value, forHTTPHeaderField: h.name) }
    do {
        guard let path = r.save_to else {
            let (data, response) = try await session.data(for: request)
            return (delivery(r.id, response), data)
        }
        let (file, response) = try await session.download(for: request)
        let result = delivery(r.id, response)
        if !(200..<300).contains(result.status) {
            defer { try? FileManager.default.removeItem(at: file) }
            return (result, try Data(contentsOf: file))
        }
        try move(file, to: URL(fileURLWithPath: path))
        return (result, nil)
    } catch {
        return failed(error.localizedDescription)
    }
}

private func delivery(_ id: UInt64, _ response: URLResponse) -> Delivery {
    let http = response as? HTTPURLResponse
    let headers = (http?.allHeaderFields ?? [:]).map { Header(name: "\($0.key)", value: "\($0.value)") }
    return Delivery(id: id, status: http?.statusCode ?? 0, headers: headers)
}

/// Puts `file` at `target`, whole or not at all.
private func move(_ file: URL, to target: URL) throws {
    let files = FileManager.default
    try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    if files.fileExists(atPath: target.path) {
        _ = try files.replaceItemAt(target, withItemAt: file)
    } else {
        try files.moveItem(at: file, to: target)
    }
}
