import SwiftUI

enum ArtworkLoader {
    private static let pool = ArtworkPool(folder: Downloads.folder)
    static func image(_ url: URL, pixels: Int = 1_280) async -> CGImage? {
        await pool.image(url, pixels: pixels)
    }
}

/// The same placeholders as the system view, with bounded, downsampled images.
struct ArtworkImage<Content: View>: View {
    let url: URL?
    let pixels: Int
    var transaction = Transaction()
    @ViewBuilder var content: (AsyncImagePhase) -> Content
    private struct Key: Hashable { let url: URL?; let pixels: Int }
    @State private var loaded: (Key, Image)?

    var body: some View {
        let key = Key(url: url, pixels: pixels)
        let phase: AsyncImagePhase = loaded.flatMap { $0.0 == key ? .success($0.1) : nil } ?? .empty
        // Keep one lifecycle for the placeholder and the finished image.
        ZStack { content(phase) }
            .task(id: key) {
                guard !Task.isCancelled, loaded?.0 != key else { return }
                if loaded != nil { loaded = nil }
                guard let url else { return }
                guard let image = await ArtworkLoader.image(url, pixels: pixels), !Task.isCancelled else { return }
                withTransaction(transaction) { loaded = (key, Image(decorative: image, scale: 1)) }
            }
            // Lazy shelves can retain view state for rows far off screen.
            // Let the bounded cache own those images until a row returns.
            .onDisappear { if loaded != nil { loaded = nil } }
    }
}
