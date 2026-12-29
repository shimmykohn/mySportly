#if os(macOS)
import SwiftUI

/// A single resizable player window shares the library's playback session.
/// Returning to the mini player keeps the stream. Closing the window stops it.
struct MacPlayerWindow: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var choosingSecond = false

    var body: some View {
        Group {
            if store.playback.channel != nil {
                // Keep AVKit's primary view, first responder and video layer
                // mounted while adding a stream or resizing between layouts.
                GeometryReader { geometry in
                    let wide = geometry.size.width > geometry.size.height
                    let layout = wide ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))
                    layout {
                        VStack(spacing: 0) {
                            primaryVideo.overlay {
                                if store.watchingTwo { PlaybackIssue(controller: store.playback) }
                            }
                            if store.watchingTwo {
                                TileCaption(title: store.playerTitle, subtitle: store.playerSubtitle, hasSound: !store.soundOnSecond) {
                                    store.focusSound(onSecond: false)
                                }
                                .padding(12)
                            } else {
                                PlayerDetails().padding(16).background(.background)
                            }
                        }
                        if store.watchingTwo {
                            VStack(spacing: 0) {
                                SecondTile().frame(maxWidth: .infinity, maxHeight: .infinity)
                                TileCaption(title: store.secondTitle, subtitle: store.secondSubtitle, hasSound: store.soundOnSecond, onClose: store.stopSecond) {
                                    store.focusSound(onSecond: true)
                                }
                                .padding(12)
                            }
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                }
                .background(.black)
            } else {
                ContentUnavailableView("Nothing Playing", systemImage: "play.rectangle", description: Text("Choose a channel, movie or episode in mySportly."))
            }
        }
        .frame(minWidth: 480, minHeight: 340)
        .preferredColorScheme(.dark)
        .navigationTitle(store.playback.channel == nil ? "Player" : store.playerTitle)
        .toolbar {
            if store.playback.channel != nil {
                ToolbarItem(placement: .navigation) {
                    Button("Mini Player", systemImage: "rectangle.compress.vertical") {
                        openWindow(id: MacWindow.library)
                        store.showPlayer = false
                    }
                    .help("Return to the mini player in the library")
                    .accessibilityIdentifier("close-player")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if store.nowPlayingVOD == nil {
                        if store.watchingTwo {
                            StreamsMenu()
                            StreamsMenu(second: true)
                        }
                        Button(store.watchingTwo ? "Change Second" : "Watch Two", systemImage: "rectangle.split.2x1") {
                            choosingSecond = true
                        }
                        .help(store.watchingTwo ? "Choose another second stream" : "Watch two live streams")
                        .accessibilityIdentifier("add-second-stream")
                    }
                    Button("Stop", systemImage: "stop.fill") { store.stopPlayback() }
                        .help("Stop playback")
                        .accessibilityIdentifier("stop-player")
                }
            }
        }
        .onAppear {
            store.playback.setWatchingScreen(true)
            store.secondPlayback.setWatchingScreen(true)
        }
        .onChange(of: store.showPlayer) { _, show in
            if !show { dismissWindow(id: MacWindow.player) }
        }
        .onDisappear {
            store.playback.setWatchingScreen(false)
            store.secondPlayback.setWatchingScreen(false)
            store.playback.inPictureInPicture = false
            if store.showPlayer { store.stopPlayback() }
        }
        .sheet(isPresented: $choosingSecond) { SecondStreamPicker() }
    }

    private var primaryVideo: some View {
        NativePlayerView(player: store.playback.player, onDisplayChange: store.playback.videoDisplayChanged,
                         onPictureInPicture: { store.playback.inPictureInPicture = $0 })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
            .accessibilityLabel("Native video player")
            .accessibilityIdentifier("stream-preview")
            .accessibilityValue(store.playback.hasVideoFrame ? "Video ready" : "Waiting for video")
    }
}
#endif
