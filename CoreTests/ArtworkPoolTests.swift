import Foundation
import CoreGraphics
import ImageIO
import Synchronization
import Testing
@testable import SportlyCore

private final class TestArtwork: URLProtocol, @unchecked Sendable {
    static let loads = Mutex<[String: Int]>([:])
    static func encodedImage() -> Data {
        let context = CGContext(data: nil, width: 640, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return output as Data
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        Self.loads.withLock { $0[url.lastPathComponent, default: 0] += 1 }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!, cacheStoragePolicy: .notAllowed)
        if url.lastPathComponent == "waiting" { return }
        let data = url.lastPathComponent == "invalid" ? Data("Not an image".utf8) : Self.encodedImage()
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct ArtworkPoolTests {
    private func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TestArtwork.self]
        configuration.timeoutIntervalForResource = 3
        return URLSession(configuration: configuration)
    }

    @Test func sameThumbnailSharesOneDownloadAndPreservesAspectRatio() async throws {
        let session = session()
        defer { session.invalidateAndCancel() }
        let pool = ArtworkPool(session: session)
        let url = URL(string: "https://example.invalid/logo")!
        async let first = pool.image(url, pixels: 160)
        async let second = pool.image(url, pixels: 160)
        let (image, twin) = await (first, second)
        #expect(image?.width == 160)
        #expect(image?.height == 80)
        #expect(twin === image)
        let cached = await pool.image(url, pixels: 160)
        #expect(cached === image)
        #expect(TestArtwork.loads.withLock { $0["logo"] } == 1)
    }

    @Test func scrollingAwayReleasesTheOnlySlotAndRejectsBrokenImages() async throws {
        let session = session()
        defer { session.invalidateAndCancel() }
        let pool = ArtworkPool(session: session, parallelism: 1)
        let slow = Task { await pool.image(URL(string: "https://example.invalid/waiting")!, pixels: 80) }
        try await Task.sleep(for: .milliseconds(80))
        let next = Task { await pool.image(URL(string: "https://example.invalid/next")!, pixels: 80) }
        slow.cancel()
        #expect(await slow.value == nil)
        #expect(await next.value?.width == 80)
        let bad = URL(string: "https://example.invalid/invalid")!
        #expect(await pool.image(bad, pixels: 80) == nil)
        #expect(await pool.image(bad, pixels: 80) == nil)
        #expect(TestArtwork.loads.withLock { $0["invalid"] } == 1)
    }

    @Test func offlineArtIsRestrictedToDownloads() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "cover.art")
        try TestArtwork.encodedImage().write(to: file)
        let offline = ArtworkPool(folder: folder)
        #expect(await offline.image(file, pixels: 120)?.width == 120)
        #expect(await ArtworkPool().image(file, pixels: 120) == nil)
    }
}
