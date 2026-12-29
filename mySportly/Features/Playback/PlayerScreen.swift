import SwiftUI
import AVKit

/// The mini player in the tab bar accessory or Mac library.
struct CompactPlayer: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        if let channel = store.playback.channel {
            HStack(spacing: 12) {
                Button { store.playerSourceID = nil; store.showPlayer = true } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            ChannelLogo(url: channel.logo).frame(width: 34, height: 34)
                            #if os(macOS)
                            // The full window can close before AVKit draws its first frame.
                            VideoLayerView(player: store.playback.player, onDisplayChange: store.playback.videoDisplayChanged)
                                .allowsHitTesting(false)
                            #else
                            if store.playback.hasVideoFrame {
                                VideoLayerView(player: store.playback.player).background(.black)
                            }
                            #endif
                        }
                        .frame(width: 60, height: 34)
                        .clipShape(.rect(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(store.playerTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(store.playback.isLoading ? "Connecting…" : store.watchingTwo ? "\(store.name(channel)) + \(store.secondTitle)" : store.name(channel)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .playerSource("player.accessory")
                .accessibilityLabel("Open player for \(store.name(channel))")
                Button(store.playback.canPause ? "Pause" : "Play", systemImage: store.playback.canPause ? "pause.fill" : "play.fill") { store.playback.toggle() }
                    .labelStyle(.iconOnly)
                Button("Stop", systemImage: "xmark") { store.stopPlayback() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.primary)
            }
            .padding(.horizontal)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("compact-player")
        }
    }
}

#if os(iOS)
/// Full-screen player: the system video player (its own transport controls,
/// per the HIG) with the title and live progress below. Swipe down to
/// minimize; landscape on iPhone shows only the video. A second stream can
/// play under the first (side by side in landscape), one sound at a time.
struct PlayerScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var choosingSecond = false
    @State private var streamsReveal = OverlayReveal()

    var body: some View {
        let reveal = streamsReveal
        let video = NativePlayerView(player: store.playback.player, onDisplayChange: store.playback.videoDisplayChanged,
                                     onPictureInPicture: { store.playback.inPictureInPicture = $0 },
                                     onTap: { reveal.reveal() },
                                     fullScreenAccessory: AnyView(RevealedStreams(reveal: reveal).environment(store)))
            .accessibilityLabel("Native video player")
            .accessibilityIdentifier("stream-preview")
            .accessibilityValue(store.playback.hasVideoFrame ? "Video ready" : "Waiting for video")
            .overlay {
                if verticalSizeClass == .compact || store.watchingTwo {
                    PlaybackIssue(controller: store.playback)
                }
            }
        Group {
            if verticalSizeClass == .compact {
                if store.watchingTwo {
                    HStack(spacing: 2) {
                        video.aspectRatio(16 / 9, contentMode: .fit)
                        SecondTile().aspectRatio(16 / 9, contentMode: .fit)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea().background(.black)
                } else {
                    video.ignoresSafeArea().background(.black)
                        // The native controls can't hold our menu on iPhone, so a
                        // Streams button shows on tap and fades with them.
                        .overlay(alignment: .top) {
                            if store.playback.errorMessage == nil, !store.playback.videoUnavailable {
                                RevealedStreams(reveal: reveal).padding(.top, 8)
                            }
                        }
                        .onAppear { reveal.reveal() }
                }
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Button("Minimize", systemImage: "chevron.down") { dismiss() }
                            .labelStyle(.iconOnly).font(.title3.weight(.semibold))
                            .buttonStyle(.glass)
                            .accessibilityIdentifier("close-player")
                        Spacer()
                        if store.nowPlayingVOD == nil {
                            Button(store.watchingTwo ? "Change Second" : "Watch Two", systemImage: "rectangle.split.1x2") { choosingSecond = true }
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(.glass)
                                .accessibilityIdentifier("add-second-stream")
                        }
                    }
                    .padding(.horizontal).padding(.bottom, 10)
                    video
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .background(.black)
                    if store.watchingTwo {
                        TileCaption(title: store.playerTitle, subtitle: store.playerSubtitle, hasSound: !store.soundOnSecond) { store.focusSound(onSecond: false) }
                            .padding(.horizontal, 20).padding(.vertical, 10)
                        SecondTile()
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .frame(maxWidth: .infinity)
                        TileCaption(title: store.secondTitle, subtitle: store.secondSubtitle, hasSound: store.soundOnSecond, onClose: store.stopSecond) { store.focusSound(onSecond: true) }
                            .padding(.horizontal, 20).padding(.vertical, 10)
                    } else {
                        PlayerDetails().padding(.horizontal, 20).padding(.top, 22)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .onAppear {
            store.playback.setWatchingScreen(true)
            store.secondPlayback.setWatchingScreen(true)
        }
        .onDisappear {
            store.playback.setWatchingScreen(false)
            store.secondPlayback.setWatchingScreen(false)
        }
        .sheet(isPresented: $choosingSecond) { SecondStreamPicker() }
    }
}

#endif

/// The second stream: video only, with its state over it.
struct SecondTile: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let second = store.secondPlayback
        NativePlayerView(player: second.player, controls: false, pictureInPicture: false, onDisplayChange: second.videoDisplayChanged)
            .background(.black)
            .overlay {
                if second.errorMessage != nil || second.videoUnavailable {
                    PlaybackIssue(controller: second, second: true)
                } else if second.isLoading {
                    ProgressView().tint(.white)
                }
            }
            .overlay(alignment: .topLeading) {
                Button(store.soundOnSecond ? "Sound On" : "Sound Off", systemImage: store.soundOnSecond ? "speaker.wave.2.fill" : "speaker.slash.fill") {
                    store.focusSound(onSecond: !store.soundOnSecond)
                }
                .labelStyle(.iconOnly).font(.footnote.weight(.semibold))
                .buttonStyle(.glass).padding(8)
                .accessibilityIdentifier("second-sound")
            }
            .contentShape(.rect)
            .onTapGesture { store.focusSound(onSecond: true) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Second video")
            .accessibilityIdentifier("second-stream")
            .accessibilityValue(second.hasVideoFrame ? "Video ready" : "Waiting for video")
    }
}

/// Title row under each video in two-up viewing. Tap the speaker to hear that one.
struct TileCaption: View {
    let title: String
    let subtitle: String
    let hasSound: Bool
    var onClose: (() -> Void)?
    let selectSound: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            Button(hasSound ? "Playing Sound" : "Play Sound", systemImage: hasSound ? "speaker.wave.2.fill" : "speaker.slash") { selectSound() }
                .labelStyle(.iconOnly).font(.body).tint(hasSound ? .accentColor : .secondary)
                .accessibilityValue(hasSound ? "On" : "Off")
            if let onClose {
                Button("Close Second", systemImage: "xmark.circle.fill") { onClose() }
                    .labelStyle(.iconOnly).font(.title3).foregroundStyle(.secondary)
                    .accessibilityIdentifier("close-second-stream")
            }
        }
        .buttonStyle(.plain)
    }
}

struct PlayerDetails: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let playback = store.playback
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.playerTitle).font(.headline).lineLimit(2)
                        .accessibilityIdentifier("player-title")
                        .accessibilityValue(Text(verbatim: playback.channel?.id ?? ""))
                }
                Spacer()
                if let channel = playback.channel, store.nowPlayingVOD == nil {
                    let favorite = store.flag(channel, "favorite")
                    Button(favorite ? "Remove Favorite" : "Favorite", systemImage: favorite ? "heart.fill" : "heart") { store.toggle(channel, "favorite") }
                        .labelStyle(.iconOnly).font(.title3).tint(favorite ? .pink : .secondary)
                        .accessibilityIdentifier("player-favorite")
                }
            }
            // What's playing, with the other streams one tap away.
            HStack(spacing: 10) {
                Text(store.playerSubtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                StreamsMenu()
            }
            if let next = store.vodUpNext {
                let button = Button { store.playUpNext() } label: {
                    Label("Next: \(next.episode.code) · \(next.episode.title)", systemImage: "forward.end.fill").lineLimit(1)
                }
                .accessibilityIdentifier("player-next-episode")
                // Stands out once the episode ends.
                if playback.reachedEnd { button.buttonStyle(.glassProminent) } else { button.buttonStyle(.glass) }
            }
            if let error = playback.errorMessage {
                HStack {
                    Text(error).font(.subheadline).foregroundStyle(.secondary)
                    Button("Try Again") { playback.retry() }
                }
                if let item = store.nowPlayingVOD, !VODFormat.isNative(item.container) { OpenElsewhere(item: item) }
            } else if playback.isLoading {
                Text(playback.hasVideoFrame ? "Buffering…" : "Connecting…").font(.subheadline).foregroundStyle(.secondary)
            } else if let notice = playback.playbackNotice {
                Text(notice).font(.subheadline).foregroundStyle(.secondary)
            }
            if let channel = playback.channel, let program = store.now(on: channel) {
                VStack(spacing: 4) {
                    ProgressView(value: min(1, max(0, store.clock.timeIntervalSince(program.start) / program.end.timeIntervalSince(program.start))))
                    HStack {
                        Text(program.start, format: .dateTime.hour().minute())
                        Spacer()
                        Text(program.end, format: .dateTime.hour().minute())
                    }
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Retry and alternatives remain reachable even with the native controls hidden.
struct PlaybackIssue: View {
    let controller: PlaybackController
    var second = false

    var body: some View {
        if let message = controller.errorMessage ?? (controller.videoUnavailable ? controller.playbackNotice : nil) {
            VStack(spacing: 8) {
                Text(message).font(.footnote).multilineTextAlignment(.center).lineLimit(4)
                HStack {
                    Button("Try Again") { controller.retry() }.buttonStyle(.glass)
                    StreamsMenu(second: second)
                }
            }
            .foregroundStyle(.white).padding(10)
            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

/// Always keep the selected stream. Only choosing an item changes the feed.
struct StreamsMenu: View {
    @Environment(AppStore.self) private var store
    var second = false

    var body: some View {
        let feeds = store.playerFeeds(second: second)
        if feeds.count > 1, let current = (second ? store.secondPlayback : store.playback).channel {
            let labels = store.streamLabels(feeds)
            Menu {
                Picker("Streams", selection: Binding(get: { current.id }, set: { store.selectPlayerFeed($0, second: second) })) {
                    ForEach(feeds) { feed in
                        let label = labels[feed.id] ?? feed.name
                        Text(store.isInLineup(feed) ? label : "\(label) · Outside lineup").tag(feed.id)
                    }
                }
            } label: {
                Label("Streams", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.glass)
            .accessibilityValue(labels[current.id] ?? current.name)
            .accessibilityIdentifier(second ? "second-stream-picker" : "player-stream-picker")
        }
    }
}

#if os(iOS)
/// Shows the Streams button for a few seconds after each tap on the video.
@MainActor @Observable final class OverlayReveal {
    private(set) var visible = false
    @ObservationIgnored private var hide: Task<Void, Never>?
    func reveal() {
        withAnimation(.easeOut(duration: 0.2)) { visible = true }
        hide?.cancel()
        hide = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.3)) { self?.visible = false }
        }
    }
    /// Keeps it up while its menu is open, until the next tap on the video.
    func hold() { hide?.cancel() }
}

private struct RevealedStreams: View {
    let reveal: OverlayReveal
    var body: some View {
        if reveal.visible {
            StreamsMenu().simultaneousGesture(TapGesture().onEnded { reveal.hold() }).transition(.opacity)
        }
    }
}
#endif
