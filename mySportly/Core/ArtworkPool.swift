import Foundation
import ImageIO

/// Small, memory-only thumbnails for scrolling lists. A request belongs to
/// its visible consumers. Leaving a screen cancels work no one else needs.
actor ArtworkPool {
    private struct Key: Hashable, Sendable {
        let url: URL
        let pixels: Int
        var cacheKey: NSString { "\(pixels)|\(url.absoluteString)" as NSString }
    }
    private struct Request {
        let token = UUID()
        var waiters: [UUID: CheckedContinuation<CGImage?, Never>] = [:]
        var worker: Task<Void, Never>?
    }

    private let session: URLSession
    private let folder: URL?
    private let cache = NSCache<NSString, CGImage>()
    private var requests: [Key: Request] = [:]
    private var queue: [Key] = []
    private var misses: [URL: Date] = [:]
    private var running = 0
    private let parallelism: Int

    init(session: URLSession = BoundedHTTP.makeSession(timeout: 12, resource: 20), folder: URL? = nil, parallelism: Int = 4) {
        self.session = session
        self.folder = folder
        self.parallelism = max(1, parallelism)
        cache.totalCostLimit = 28 * 1024 * 1024
        cache.countLimit = 180
    }

    func image(_ url: URL, pixels: Int) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = Key(url: url, pixels: min(1_600, max(32, pixels)))
        if let image = cache.object(forKey: key.cacheKey) { return image }
        if let missed = misses[url], Date.now.timeIntervalSince(missed) < 45 { return nil }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if requests[key] == nil {
                    requests[key] = Request()
                    queue.append(key)
                }
                requests[key]?.waiters[id] = continuation
                startAvailable()
            }
        } onCancel: {
            Task { await self.cancel(key, id: id) }
        }
    }

    private func cancel(_ key: Key, id: UUID) {
        guard let waiter = requests[key]?.waiters.removeValue(forKey: id) else { return }
        waiter.resume(returning: nil)
        if requests[key]?.waiters.isEmpty == true {
            let request = requests.removeValue(forKey: key)
            if let worker = request?.worker { worker.cancel() }
            else { queue.removeAll { $0 == key } }
        }
    }

    private func startAvailable() {
        while running < parallelism, !queue.isEmpty {
            let key = queue.removeFirst()
            guard let token = requests[key]?.token else { continue }
            running += 1
            let session = session, folder = folder
            requests[key]?.worker = Task.detached(priority: .utility) {
                let image = await Self.load(key, session: session, folder: folder)
                await self.finish(key, token: token, image: image)
            }
        }
    }

    private func finish(_ key: Key, token: UUID, image: CGImage?) {
        running -= 1
        defer { startAvailable() }
        guard requests[key]?.token == token, let request = requests.removeValue(forKey: key) else { return }
        if let image {
            cache.setObject(image, forKey: key.cacheKey, cost: image.bytesPerRow * image.height)
            misses[key.url] = nil
        } else if !key.url.isFileURL {
            if misses.count >= 256 { misses.removeAll(keepingCapacity: true) }
            misses[key.url] = .now
        }
        for waiter in request.waiters.values { waiter.resume(returning: image) }
    }

    private static func load(_ key: Key, session: URLSession, folder: URL?) async -> CGImage? {
        let url = key.url, limit = 8 * 1024 * 1024
        let data: Data
        do {
            try Task.checkCancellation()
            if url.isFileURL {
                guard let folder, url.pathExtension == "art",
                      url.resolvingSymlinksInPath().deletingLastPathComponent().path == folder.resolvingSymlinksInPath().path,
                      let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else { return nil }
                data = try Data(contentsOf: url, options: .mappedIfSafe)
            } else {
                guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme) else { return nil }
                data = try await BoundedHTTP.data(for: URLRequest(url: url, timeoutInterval: 12), session: session, limit: limit)
            }
            try Task.checkCancellation()
        } catch { return nil }
        guard data.count <= limit,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 64_000_000 / height else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: key.pixels
        ] as CFDictionary)
    }
}
