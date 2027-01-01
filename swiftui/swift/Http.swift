import Foundation
import os

/// Why a request was never sent.
struct Refusal: LocalizedError {
    let errorDescription: String?
    init(_ why: String) { errorDescription = why }
}

func urlRequest(_ r: Request, schemes: [String]) throws -> URLRequest {
    let address = r.url ?? "", method = r.method ?? "GET", headers = r.headers ?? []
    guard let url = URL(string: address), let scheme = url.scheme, schemes.contains(scheme) else {
        throw Refusal("not \(schemes[0] == "ws" ? "a" : "an") \(schemes.joined(separator: " or ")) address: \(address)")
    }
    // A line break would let text from a user add headers of its own, and URLSession garbles accents.
    let parts = [method] + headers.flatMap { [$0.name, $0.value] }
    guard parts.allSatisfy({ $0.utf8.allSatisfy { (32...126).contains($0) || $0 == 9 } }) else {
        throw Refusal("a method or header can hold only plain ASCII text on one line")
    }
    if method == "GET", r.body != nil { throw Refusal("a GET can't have a body") }

    var request = URLRequest(url: url)
    if r.ms > 0 { request.timeoutInterval = Double(r.ms) / 1000 }
    request.httpMethod = method
    request.httpBody = r.body
    for h in headers { request.addValue(h.value, forHTTPHeaderField: h.name) }
    return request
}

/// Sends one request and waits for all of its reply, off the main thread.
func fetch(_ r: Request, _ request: URLRequest, in session: URLSession, watch: Watch) async throws -> (Delivery, Data?) {
    guard let path = r.save_to else {
        let (data, response) = try await session.data(for: request, delegate: watch)
        return (delivery(r.id, response), data)
    }
    let (file, response) = try await session.download(for: request, delegate: watch)
    let result = delivery(r.id, response)
    if !(200..<300).contains(result.status) {
        defer { try? FileManager.default.removeItem(at: file) }
        return (result, try Data(contentsOf: file))
    }
    try move(file, to: URL(fileURLWithPath: path))
    return (result, nil)
}

func delivery(_ id: UInt64, _ response: URLResponse) -> Delivery {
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

/// Holds the task URLSession makes for a request, whose counters say how far it is.
final class Watch: NSObject, URLSessionTaskDelegate {
    private let held = OSAllocatedUnfairLock<URLSessionTask?>(initialState: nil)

    var task: URLSessionTask? {
        get { held.withLock { $0 } }
        set { held.withLock { $0 = newValue } }
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { self.task = task }

    func progress(id: UInt64) -> Delivery? {
        guard let task else { return nil }
        let total = task.response == nil ? -1 : task.countOfBytesExpectedToReceive
        return Delivery(id: id, kind: "progress", sent: task.countOfBytesSent, received: task.countOfBytesReceived,
                        total: total > 0 ? total : nil)
    }
}

/// Collects a streamed reply on URLSession's thread until the app takes it.
final class Incoming: NSObject, URLSessionDataDelegate {
    struct State: Sendable {
        var data = Data()
        var response: URLResponse?
        var done = false
        var error: (any Error)?
    }

    /// Says there is something to `take`. One is enough however much arrived.
    let news: AsyncStream<Void>
    private let tell: AsyncStream<Void>.Continuation
    private let state = OSAllocatedUnfairLock(initialState: State())

    override init() {
        (news, tell) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func take() -> State {
        state.withLock { now in
            defer { now.data = Data() }
            return now
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        state.withLock { $0.response = response }
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        state.withLock { $0.data.append(data) }
        tell.yield()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        state.withLock { ($0.done, $0.error) = (true, error) }
        tell.yield()
    }
}
