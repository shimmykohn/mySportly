import SwiftUI

struct ContentView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Namespace private var playerNamespace
    var body: some View {
        @Bindable var store = store
        Group {
            #if os(macOS)
            MacWorkspace()
            #else
            TabView(selection: $store.selectedTab) {
                Tab("Home", systemImage: "house", value: AppTab.home) { NavigationStack { HomeView().toolbarTitleDisplayMode(.inline) } }
                Tab("My Stuff", systemImage: "square.stack", value: AppTab.myStuff) { NavigationStack { MyStuffView().toolbarTitleDisplayMode(.inline) } }
                Tab("Watch", systemImage: "play.rectangle.on.rectangle", value: AppTab.watch) { NavigationStack { WatchView().toolbarTitleDisplayMode(.inline) } }
                Tab("Search", systemImage: "magnifyingglass", value: AppTab.search) { NavigationStack { SearchScreen().toolbarTitleDisplayMode(.inline) } }
            }
            .tabViewStyle(.sidebarAdaptable)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .tabViewBottomAccessory(isEnabled: store.playback.channel != nil) { CompactPlayer() }
            .environment(\.playerNamespace, playerNamespace)
            .sheet(isPresented: $store.showSettings) { NavigationStack { SettingsView().toolbarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { store.showSettings = false } } } }.scrollEdgeEffectStyle(.soft, for: .top) }
            .fullScreenCover(isPresented: $store.showPlayer) {
                PlayerScreen().navigationTransition(.zoom(sourceID: store.playerSourceID ?? "player.accessory", in: playerNamespace))
            }
            #endif
        }
        .sheet(isPresented: $store.showSetup) {
            SetupView().scrollEdgeEffectStyle(.soft, for: .top)
                .catalogSheet(width: 580, height: 560)
                #if os(iOS)
                .interactiveDismissDisabled(store.sources.isEmpty && !store.demo)
                #endif
        }
        .alert(store.notice?.title ?? "mySportly", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } }), presenting: store.notice) { notice in
            if let player = notice.suggestedPlayer {
                Button("Get \(player.name)") { openURL(player.appStore) }
            }
            Button(notice.suggestedPlayer == nil ? "OK" : "Cancel", role: .cancel) { store.notice = nil }
        } message: { Text($0.message) }
        .overlay { if store.loading && store.selectedTab != .home { ProgressView("Opening your saved lineup…").padding().background(.background, in: .rect(cornerRadius: 12)).accessibilityIdentifier("catalog-loading") } }
    }
}

struct ChannelRow: View {
    @Environment(AppStore.self) private var store
    let channel: Channel
    var showProgram = true
    var body: some View {
        HStack(spacing: 12) {
            ArtworkImage(url: channel.logo, pixels: 160) { phase in
                if let image = phase.image { image.resizable().scaledToFit() }
                else { Image(systemName: "tv").foregroundStyle(.secondary) }
            }
                .frame(width: 40, height: 40).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(store.name(channel)).font(.headline).foregroundStyle(.primary)
                if showProgram { Text(store.now(on: channel)?.title ?? "No guide information").font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                else { Text([store.category(channel), channel.quality].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 4)
            if store.flag(channel, "favorite") { Image(systemName: "heart.fill").foregroundStyle(.pink).accessibilityLabel("Favorite") }
        }
        .accessibilityElement(children: .combine)
    }
}

struct PlayableChannelRow: View {
    @Environment(AppStore.self) private var store
    let channel: Channel
    var body: some View {
        Button { store.play(channel, source: "channel.\(channel.id)") } label: { ChannelRow(channel: channel).contentShape(.rect) }
            .playerSource("channel.\(channel.id)")
            .buttonStyle(.plain)
            .accessibilityIdentifier("play-channel-\(channel.id)")
            .accessibilityHint("Plays this channel")
            .contextMenu { ChannelActions(channel: channel) }
            .swipeActions(edge: .leading) { Button("Favorite", systemImage: "heart") { store.toggle(channel, "favorite") }.tint(.pink) }
    }
}

/// The long-press actions every channel offers.
struct ChannelActions: View {
    @Environment(AppStore.self) private var store
    let channel: Channel
    var body: some View {
        let favorite = store.flag(channel, "favorite")
        Button("Watch", systemImage: "play") { store.play(channel) }
        Button(favorite ? "Remove Favorite" : "Favorite", systemImage: favorite ? "heart.slash" : "heart") { store.toggle(channel, "favorite") }
        Button("Hide Channel", systemImage: "eye.slash") { store.toggle(channel, "hidden") }
    }
}
