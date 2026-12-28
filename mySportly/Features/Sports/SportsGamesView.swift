import SwiftUI

struct SportsGamesSection: View {
    let games: [SportsGame]
    @State private var limit = 40
    var body: some View {
        if !games.isEmpty {
            Section {
                ForEach(games.prefix(limit)) { SportsGameRow(game: $0) }
                if games.count > limit { Button("Show More Games") { limit += 40 } }
            } header: { Text("Games") } footer: { Text("From your TV guide · broadcast times") }
        }
    }
}

struct SportsGameRow: View {
    @Environment(AppStore.self) private var store
    let game: SportsGame
    var showsTodayStatus = false
    var body: some View {
        let index = store.sportsData.index
        NavigationLink { SportsGameView(gameID: game.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SportsLogo(url: index.teams[game.awayID]?.logo, size: 28)
                    Text(index.teams[game.awayID]?.libraryItem.name ?? "Away team")
                }
                HStack {
                    SportsLogo(url: index.teams[game.homeID]?.logo, size: 28)
                    Text(index.teams[game.homeID]?.libraryItem.name ?? "Home team")
                }
                HStack {
                    Text(index.leagues[game.leagueID]?.name ?? "")
                    if showsTodayStatus {
                        if game.start <= store.clock { Text("On now · guide") }
                        else { Text(game.start, format: .dateTime.hour().minute()) }
                    } else { Text(game.start, format: .dateTime.weekday(.abbreviated).hour().minute()) }
                    Spacer()
                    let count = store.feedCount(for: game.id)
                    if count > 0 { Label("\(count)", systemImage: "play.tv").accessibilityLabel("\(count) matching streams") }
                }.font(.caption).foregroundStyle(.secondary)
            }
        }.accessibilityIdentifier("sports-game-\(game.id)")
    }
}

struct SportsGameView: View {
    @Environment(AppStore.self) private var store
    let gameID: String
    @State private var selectedFeed = ""
    var body: some View {
        let index = store.sportsData.index
        List {
            if let game = store.game(gameID) {
                Section {
                    if let away = index.teams[game.awayID] { NavigationLink { TeamPage(team: away.libraryItem) } label: { SportsItemLabel(item: away.libraryItem) } }
                    if let home = index.teams[game.homeID] { NavigationLink { TeamPage(team: home.libraryItem) } label: { SportsItemLabel(item: home.libraryItem) } }
                    if let league = index.leagues[game.leagueID] { NavigationLink(league.name) { LeaguePage(league: league.libraryItem) } }
                    LabeledContent(game.guideEnd == nil ? "Starts" : "Guide Time") { Text(game.start, format: .dateTime.weekday().month().day().hour().minute()) }
                    if game.status == .postponed { Label("Postponed", systemImage: "clock.badge.exclamationmark") }
                    if game.status == .cancelled { Text("Cancelled") }
                    if store.demo { Text("Sample game · plays Apple’s public test video").font(.caption).foregroundStyle(.secondary) }
                }
                let feeds = store.feeds(for: game.id, includeOtherLineups: true)
                let available = store.availableFeedIDs(for: game)
                let labels = store.streamLabels(feeds)
                let lineup = feeds.filter { store.isInLineup($0) }
                let others = feeds.dropFirst(lineup.count)
                let automatic = lineup.contains { available.contains($0.id) }
                Section {
                    Picker("Stream", selection: $selectedFeed) {
                        Text("Automatic").tag("")
                        ForEach(feeds) { channel in Text(labels[channel.id] ?? channel.name).tag(channel.id) }
                    }.pickerStyle(.menu).accessibilityIdentifier("game-stream-picker")
                    Button("Watch", systemImage: "play.fill") {
                        store.watchGame(game, feed: feeds.first { $0.id == selectedFeed })
                    }.disabled(selectedFeed.isEmpty ? !automatic : !available.contains(selectedFeed)).accessibilityIdentifier("watch-sports-game")
                    if store.matchingGames { ProgressView("Matching your streams…") }
                    else if feeds.isEmpty { Text("No matching stream in your lineup yet. Refresh your TV guide or check All Channels.").foregroundStyle(.secondary) }
                    else if available.isEmpty { Text(game.start > store.clock ? "Matching streams will be available at the guide time." : "The scheduled guide time has passed. This does not confirm that the game or stream has ended.").foregroundStyle(.secondary) }
                    else if !automatic && selectedFeed.isEmpty { Text("Choose a stream from outside your lineup below.").foregroundStyle(.secondary) }
                } header: { Text("Watch") } footer: { Text("Automatic uses your saved stream when available in your lineup. Once playing, the stream only changes when you choose another one.") }
                streamSection("Matching Streams", feeds: lineup, game: game, labels: labels, available: available)
                streamSection("Outside Your Lineup", feeds: Array(others), game: game, labels: labels, available: available)
            } else { ContentUnavailableView("Game Unavailable", systemImage: "calendar", description: Text("This game is no longer in the saved schedule.")) }
        }
        .navigationTitle("Game").navigationBarTitleDisplayMode(.inline)
    }
    @ViewBuilder private func streamSection(_ title: String, feeds: [Channel], game: SportsGame,
                                            labels: [String: String], available: Set<String>) -> some View {
        if !feeds.isEmpty {
            Section(title) {
                ForEach(feeds) { channel in
                    Button { selectedFeed = channel.id; store.watchGame(game, feed: channel) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(labels[channel.id] ?? channel.name).foregroundStyle(.primary)
                            let language = store.language(channel), region = store.region(channel)
                            let details = [Locale.current.localizedString(forLanguageCode: language) ?? language,
                                           Locale.current.localizedString(forRegionCode: region) ?? region]
                                .filter { !$0.isEmpty }.joined(separator: " · ")
                            if !details.isEmpty { Text(details).font(.caption).foregroundStyle(.secondary) }
                        }
                    }.disabled(!available.contains(channel.id))
                }
            }
        }
    }
}
