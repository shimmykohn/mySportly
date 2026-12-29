#if os(macOS)
import SwiftUI

enum MacWindow {
    static let library = "library"
    static let player = "player"
}

private extension AppTab {
    var symbol: String {
        switch self {
        case .home: "house"
        case .myStuff: "square.stack"
        case .watch: "play.rectangle.on.rectangle"
        case .guide: "list.bullet.rectangle"
        case .search: "magnifyingglass"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .home: "1"
        case .myStuff: "2"
        case .watch: "3"
        case .guide: "4"
        case .search: "f"
        }
    }
}

struct MacWorkspace: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var searchText = ""

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<AppTab?>(get: { store.selectedTab }, set: { tab in
                if let tab, tab != store.selectedTab { store.openSection(tab) }
            })) {
                ForEach(AppTab.allCases, id: \.self) { tab in
                    Label(tab.rawValue, systemImage: tab.symbol)
                        .tag(tab)
                        .accessibilityIdentifier("sidebar-\(tab.rawValue)")
                }
                if !store.favorites.isEmpty {
                    Section("Favorite Channels") {
                        ForEach(store.favorites.prefix(8)) { channel in
                            Button { store.play(channel) } label: {
                                Label {
                                    Text(store.name(channel)).lineLimit(1)
                                } icon: {
                                    Image(systemName: store.playback.channel?.id == channel.id ? "waveform" : "tv")
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { ChannelActions(channel: channel) }
                            .help(store.now(on: channel)?.title ?? store.name(channel))
                            .accessibilityIdentifier("sidebar-channel-\(channel.id)")
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 165, ideal: 210, max: 310)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .accessibilityIdentifier("sidebar-settings")
            }
        } detail: {
            NavigationStack {
                switch store.selectedTab {
                case .home: HomeView()
                case .myStuff: MyStuffView()
                case .watch: WatchView()
                case .guide: GuideView()
                case .search: SearchScreen(query: $searchText)
                }
            }
            .id(store.selectedTab)
            .toolbar {
                if store.showPlayer {
                    Button("Show Player", systemImage: "play.rectangle") { openWindow(id: MacWindow.player) }
                        .help("Bring the player to the front")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !store.showPlayer, store.playback.channel != nil {
                    CompactPlayer().padding(.vertical, 10).background(.bar)
                }
            }
        }
        // A split view owns the displayed detail path on macOS. Repeating a
        // Go command must also reset that path, not just the detail's content.
        .id(store.navigationRevision)
        .onChange(of: store.showPlayer ? store.playback.channel?.id : nil, initial: true) { _, channel in
            if channel != nil { openWindow(id: MacWindow.player) }
        }
        .onDisappear {
            // Closing the library with only the mini player running must release the stream.
            if !store.showPlayer, store.playback.channel != nil { store.stopPlayback() }
        }
    }
}

struct MacCommands: Commands {
    let store: AppStore
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Go") {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Button(tab.rawValue, systemImage: tab.symbol) {
                    openWindow(id: MacWindow.library)
                    store.openSection(tab)
                }
                .keyboardShortcut(tab.shortcut)
                .disabled(store.showSetup)
            }
            Divider()
            Button(store.selectedTab == .watch ? "Refresh Movies and TV Shows" : "Refresh Sources", systemImage: "arrow.clockwise") {
                Task {
                    if store.selectedTab == .watch { await store.loadVOD(force: true) }
                    else { await store.refreshDueSources(force: true) }
                }
            }
            .keyboardShortcut("r")
            .disabled(!store.catalogReady || store.demo || store.sources.isEmpty || store.refreshBatchRunning ||
                      store.importingSource != nil || store.vod.refreshing)
        }
        CommandMenu("Playback") {
            Button("Show Player", systemImage: "play.rectangle") {
                store.showPlayer = true
                openWindow(id: MacWindow.player)
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(store.playback.channel == nil)
            Button(store.playback.canPause ? "Pause" : "Play", systemImage: store.playback.canPause ? "pause" : "play") {
                store.playback.toggle()
            }
            .keyboardShortcut("p")
            .disabled(store.playback.channel == nil)
            Button("Switch Sound", systemImage: "speaker.wave.2") { store.focusSound(onSecond: !store.soundOnSecond) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!store.watchingTwo)
            Button("Stop Playback", systemImage: "stop") { store.stopPlayback() }
                .keyboardShortcut(".")
                .disabled(store.playback.channel == nil)
        }
    }
}

#Preview("Mac library") {
    @Previewable @State var store = AppStore(inMemory: true)
    MacWorkspace()
        .environment(store)
        .frame(width: 1100, height: 720)
        .task { await store.loadDemo() }
}
#endif
