import SwiftUI

struct HomeView: View {
    @Environment(AppStore.self) private var store
    @State private var choosingFollows = false
    /// Height of the status and navigation bars, which the hero's colors fill.
    @State private var topInset: CGFloat = 0
    #if os(macOS)
    @State private var teamCapacity = 0
    #endif

    var body: some View {
        @Bindable var store = store
        let content = store.homeContent
        let onNow = store.homeOnNow
        let isEmpty = content.hero.isEmpty && content.teamGames.isEmpty && content.leagueRows.isEmpty && content.channels.isEmpty
        let continuing = store.continueWatching.first
        #if os(macOS)
        let paired = !content.showsFollowPrompt && !content.teamGames.isEmpty && content.teamGames.count <= teamCapacity
            && content.leagueRows.isEmpty && !content.channels.isEmpty
        #endif
        let showsHero = (!content.hero.isEmpty || continuing != nil) && !(store.sources.isEmpty && !store.demo && !store.loading)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if let error = store.personal.storageError {
                    Label(error, systemImage: "exclamationmark.triangle").padding(.horizontal)
                }
                if store.sources.isEmpty && !store.demo && !store.loading {
                    ContentUnavailableView {
                        Label("Your TV starts here", systemImage: "play.tv")
                    } description: {
                        Text("Connect an Xtream or M3U source to build your personal lineup.")
                    } actions: {
                        Button("Connect a Source") { store.showSetup = true }.buttonStyle(.borderedProminent)
                    }
                } else {
                    if showsHero {
                        HomeHeroPager(items: content.hero, continuing: continuing, topInset: topInset).accessibilityIdentifier("home-hero")
                    }
                    #if os(macOS)
                    if paired {
                        // Short shelves can share a line, keeping On Now in view.
                        HStack(alignment: .top, spacing: 0) {
                            teamRow(content.teamGames).frame(width: CGFloat(content.teamGames.count) * 244 + 22)
                            channelRow(content.channels)
                        }
                    } else {
                        personalRows(content)
                    }
                    #else
                    personalRows(content)
                    #endif
                    if !onNow.isEmpty {
                        HomeRow(title: "On Now", identifier: "home-on-now", action: { store.openGuide() }) {
                            ForEach(onNow) { item in
                                if let channel = store.channelIndex[item.channelID] { HomeChannelCard(channel: channel, program: item.program) }
                            }
                        }
                    }
                }
            }
            .padding(.top, showsHero ? 0 : 8).padding(.bottom, 8)
        }
        #if os(macOS)
        .onGeometryChange(for: Int.self) { geometry in
            geometry.size.width >= 940 ? 2 : (geometry.size.width >= 640 ? 1 : 0)
        } action: { teamCapacity = $0 }
        #else
        // The hero runs under the status and navigation bars. Measured outside
        // the ignored edge, where the bars' height is still reported.
        .ignoresSafeArea(edges: showsHero ? .top : [])
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
        #endif
        .safeAreaInset(edge: .bottom) { HomeActivityPill() }
        .accessibilityIdentifier("home-root")
        // Verbatim: a localized key would format 1234 as "1,234".
        .accessibilityValue(Text(verbatim: "launch-ms=\(store.launchTimeline.milliseconds(to: .firstInteractive) ?? -1) ready=\(store.catalogReady ? 1 : 0)"))
        .navigationTitle("Home")
        // The hero is the header; the title stays for the back button and accessibility.
        #if os(iOS)
        .toolbar(removing: .title)
        #endif
        .toolbar {
            if !store.catalogReady && isEmpty && !store.sources.isEmpty {
                ToolbarItem(placement: .principal) { ProgressView() }
            }
            #if os(iOS)
            ToolbarItem(placement: .topBarTrailing) {
                Button("Guide", systemImage: "list.bullet.rectangle") { store.openGuide() }
                    .accessibilityIdentifier("home-guide")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "person.crop.circle") { store.showSettings = true }
                    .accessibilityIdentifier("home-profile")
            }
            #endif
        }
        .navigationDestination(item: $store.homeDestination) { destination in
            switch destination {
            case .guide: GuideView().toolbarTitleDisplayMode(.inline)
            case .program(let program, let channel): ProgramDetailView(program: program, channel: channel)
            case .game(let id): SportsGameView(gameID: id)
            }
        }
        .refreshable { Task { await store.refreshDueSources(force: true) } }
        .sheet(isPresented: $choosingFollows) {
            NavigationStack { FollowPicker() }.catalogSheet()
        }
    }

    @ViewBuilder private func personalRows(_ content: HomeContent) -> some View {
        if content.showsFollowPrompt {
            ContentUnavailableView {
                Label("Follow Your Teams", systemImage: "sportscourt")
            } actions: {
                Button("Choose Teams and Leagues") { choosingFollows = true }.buttonStyle(.bordered)
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("home-follow-prompt")
        } else {
            if !content.teamGames.isEmpty { teamRow(content.teamGames) }
            ForEach(content.leagueRows) { row in
                HomeRow(title: row.league.name, identifier: "home-league-\(row.league.id)") {
                    ForEach(row.games) { HomeGameCard(game: $0) }
                }
            }
        }
        if !content.channels.isEmpty { channelRow(content.channels) }
    }

    private func teamRow(_ games: [HomeGame]) -> some View {
        HomeRow(title: "Your Teams", identifier: "home-teams") {
            ForEach(games) { HomeGameCard(game: $0) }
        }
    }

    private func channelRow(_ channels: [HomeChannel]) -> some View {
        HomeRow(title: "Your Channels", identifier: "home-channels") {
            ForEach(channels) { item in
                if let channel = store.channelIndex[item.channelID] { HomeChannelCard(channel: channel, program: item.program) }
            }
        }
    }
}

/// A titled, horizontally scrolling shelf. With an action, the title opens more.
struct HomeRow<Content: View>: View {
    let title: String
    let identifier: String
    var action: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        CatalogShelf(title: title, spacing: 14) {
            if let action {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(title)
                        Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(identifier + "-more")
            } else { Text(title) }
        } content: { content }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}
