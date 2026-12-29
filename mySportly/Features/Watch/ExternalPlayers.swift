import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Apps to fall back on when an MKV or similar file won't play here. The link
/// carries the provider URL with its credentials to the app the user picks.
enum ExternalPlayer: String, CaseIterable, Identifiable {
    case infuse, vlc
    var id: Self { self }
    var name: String { self == .infuse ? "Infuse" : "VLC" }
    private var scheme: String { self == .infuse ? "infuse" : "vlc-x-callback" }
    var appStore: URL {
        #if os(macOS)
        if self == .vlc { return URL(string: "https://www.videolan.org/vlc/download-macosx.html")! }
        #endif
        return URL(string: self == .infuse ? "https://apps.apple.com/app/id1136220934" : "https://apps.apple.com/app/id650377962")!
    }
    func link(for media: URL) -> URL? {
        guard let encoded = media.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        let action = self == .infuse ? "play" : "stream"
        return URL(string: "\(scheme)://x-callback-url/\(action)?url=\(encoded)")
    }

    // Probing installed apps for every poster adds synchronous work to scrolling.
    // Only resolve the address and open the specific app the viewer requested.
    @MainActor func open(_ item: WatchProgress, store: AppStore) async {
        guard let media = await store.externalMediaURL(item), let link = link(for: media) else {
            store.inform("Couldn’t open", "This title’s address isn’t available right now.")
            return
        }
        #if os(macOS)
        // VLC on Mac opens the media itself. Never hand a provider address
        // to the default browser when VLC is missing.
        let opened: Bool
        if self == .vlc {
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.videolan.vlc") {
                opened = (try? await NSWorkspace.shared.open([media], withApplicationAt: app, configuration: .init())) != nil
            } else { opened = false }
        } else {
            opened = NSWorkspace.shared.open(link)
        }
        #else
        let opened = await UIApplication.shared.open(link, options: [:])
        #endif
        if !opened {
            store.notice = AppNotice(title: "Couldn’t open \(name)", message: "Check that \(name) is installed or choose another player.", suggestedPlayer: self)
        }
    }
}

struct OpenElsewhere: View {
    @Environment(AppStore.self) private var store
    let item: WatchProgress

    var body: some View {
        HStack(spacing: 10) {
            ForEach(ExternalPlayer.allCases) { app in
                Button("Open in \(app.name)", systemImage: "arrow.up.forward.app") {
                    Task { await app.open(item, store: store) }
                }
                .accessibilityIdentifier("open-in-\(app.rawValue)")
            }
        }
        .buttonStyle(.glass)
    }
}

struct ExternalPlayItems: View {
    @Environment(AppStore.self) private var store
    let item: WatchProgress

    var body: some View {
        ForEach(ExternalPlayer.allCases) { app in
            Button("Play in \(app.name)", systemImage: "arrow.up.forward.app") {
                Task { await app.open(item, store: store) }
            }
        }
    }
}
