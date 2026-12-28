import Foundation
import Synchronization
import Testing
@testable import SportlyCore

private final class CatalogResponse: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let path = url.lastPathComponent
        let size = path == "huge" ? "999999" : path == "unknown" ? nil : "6"
        let response = HTTPURLResponse(url: url, statusCode: path == "denied" ? 403 : 200,
                                       httpVersion: nil, headerFields: size.map { ["Content-Length": $0] })!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("abc".utf8))
        if path == "stall" { return }
        client?.urlProtocol(self, didLoad: Data("def".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct BoundedHTTPTests {
    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogResponse.self]
        config.timeoutIntervalForResource = 5
        return URLSession(configuration: config)
    }
    private func request(_ path: String) -> URLRequest { URLRequest(url: URL(string: "https://example.invalid/\(path)")!) }

    @Test func readsChunksAndReportsInitialAndFinalByteCounts() async throws {
        let session = session()
        defer { session.invalidateAndCancel() }
        let counts = Mutex<[Int64]>([])
        let data = try await BoundedHTTP.data(for: request("small"), session: session, limit: 6) { count, _, force in
            if force { counts.withLock { $0.append(count) } }
        }
        #expect(String(decoding: data, as: UTF8.self) == "abcdef")
        #expect(counts.withLock { $0 } == [0, 6])
    }

    @Test func rejectsBadStatusesAndEnforcesBothDeclaredAndActualLimits() async throws {
        let session = session()
        defer { session.invalidateAndCancel() }
        await #expect(throws: CatalogError.rejected) {
            _ = try await BoundedHTTP.data(for: request("denied"), session: session, limit: 6)
        }
        for path in ["huge", "unknown"] {
            await #expect(throws: CatalogError.tooLarge) {
                _ = try await BoundedHTTP.data(for: request(path), session: session, limit: 5)
            }
        }
        let data = try await BoundedHTTP.data(for: request("unknown"), session: session, limit: 6)
        #expect(data.count == 6)
    }

    @Test func cancellationFinishesAStalledDownload() async {
        let session = session()
        defer { session.invalidateAndCancel() }
        let request = request("stall")
        let task = Task { try await BoundedHTTP.data(for: request, session: session, limit: 10) }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
