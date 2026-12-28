import Foundation
import Synchronization

/// Shared connection pool, isolated from credential, cookie and disk caches.
/// An individual delegate receives whole chunks and enforces the response
/// limit on the actual decoded body even if Content-Length is absent or wrong.
enum BoundedHTTP {
    static func makeSession(timeout: TimeInterval, resource: TimeInterval, connections: Int = 4) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = resource
        configuration.httpMaximumConnectionsPerHost = connections
        return URLSession(configuration: configuration)
    }

    static func data(for request: URLRequest, session: URLSession, limit: Int, requireImage: Bool = false,
                     progress: (@Sendable (Int64, Int64, Bool) -> Void)? = nil) async throws -> Data {
        guard limit >= 0 else { throw CatalogError.tooLarge }
        try Task.checkCancellation()
        let reader = ChunkReader(limit: limit, requireImage: requireImage, progress: progress)
        let data = try await reader.read(request, session: session)
        try Task.checkCancellation()
        return data
    }
}

private final class ChunkReader: NSObject, URLSessionDataDelegate {
    private struct State {
        var continuation: CheckedContinuation<Data, Error>?
        var task: URLSessionDataTask?
        var finished = false
        var expected: Int64?
        var bytes = Data()
    }
    private let state = Mutex(State())
    private let limit: Int
    private let requireImage: Bool
    private let progress: (@Sendable (Int64, Int64, Bool) -> Void)?

    init(limit: Int, requireImage: Bool, progress: (@Sendable (Int64, Int64, Bool) -> Void)?) {
        self.limit = limit
        self.requireImage = requireImage
        self.progress = progress
    }

    func read(_ request: URLRequest, session: URLSession) async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request)
                task.delegate = self
                let active = state.withLock { state in
                    guard !state.finished else { return false }
                    state.continuation = continuation
                    state.task = task
                    return true
                }
                if active { task.resume() }
                else { task.cancel(); continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            self.finish(CancellationError())
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              !requireImage || (http.statusCode == 200 && http.mimeType?.hasPrefix("image/") == true) else {
            finish(CatalogError.rejected)
            completionHandler(.cancel)
            return
        }
        let expected = response.expectedContentLength
        guard expected <= Int64(limit) else {
            finish(CatalogError.tooLarge)
            completionHandler(.cancel)
            return
        }
        let active = state.withLock { state in
            guard !state.finished else { return false }
            state.expected = expected
            // Do not let an untrusted length allocate the entire budget up front.
            if expected > 0 { state.bytes.reserveCapacity(min(Int(expected), 4 * 1024 * 1024)) }
            return true
        }
        if active { progress?(0, expected, true) }
        completionHandler(active ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let count = state.withLock { state -> (Int64, Int64)? in
            guard !state.finished, let expected = state.expected,
                  data.count <= limit - state.bytes.count else { return nil }
            state.bytes.append(data)
            return (Int64(state.bytes.count), expected)
        }
        guard let count else { finish(CatalogError.tooLarge); return }
        progress?(count.0, count.1, false)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(error)
    }

    private func finish(_ error: Error?) {
        let pending = state.withLock { state -> State? in
            guard !state.finished else { return nil }
            let pending = state
            state = State(finished: true)
            return pending
        }
        guard let pending else { return }
        if let error {
            pending.task?.cancel()
            pending.continuation?.resume(throwing: error)
        } else if let expected = pending.expected {
            progress?(Int64(pending.bytes.count), expected, true)
            pending.continuation?.resume(returning: pending.bytes)
        } else {
            pending.continuation?.resume(throwing: CatalogError.rejected)
        }
    }
}
