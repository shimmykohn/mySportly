import SwiftUI

struct SearchScreen: View {
    @Environment(AppStore.self) private var store
    @State private var searchPresented = false
    #if os(macOS)
    @Binding var query: String
    @FocusState private var searchFocused: Bool
    #else
    @State private var query = ""
    #endif
    @State private var groups = SearchGroups()
    @State private var searched = ""
    @State private var limit = 50
    @State private var searchTask: Task<Void, Never>?
    @State private var destination: BrowseDestination?
    @State private var movies: [Movie] = []
    @State private var shows: [Series] = []

    private var text: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        List {
            if text.isEmpty {
                if !store.recentSearches.isEmpty {
                    Section {
                        ForEach(store.recentSearches, id: \.self) { recent in
                            Button { query = recent } label: { Label(recent, systemImage: "clock.arrow.circlepath").foregroundStyle(.primary) }
                                .accessibilityIdentifier("search-recent-\(recent)")
                        }
                    } header: {
                        HStack {
                            Text("Recent")
                            Spacer()
                            Button("Clear") { store.clearRecentSearches() }.font(.subheadline).textCase(nil)
                        }
                    }
                }
                Section {
                    BrowseTiles(query: $query, destination: $destination)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } else if groups.isEmpty && movies.isEmpty && shows.isEmpty && searched != text {
                ProgressView("Searching…")
            } else if groups.isEmpty && searched == text && movies.isEmpty && shows.isEmpty {
                ContentUnavailableView.search(text: text).accessibilityIdentifier("search-empty")
            } else {
                if !groups.teams.isEmpty {
                    Section("Teams") {
                        ForEach(groups.teams) { team in
                            NavigationLink { TeamPage(team: team) } label: { SportsItemLabel(item: team) }
                        }
                    }
                    .accessibilityIdentifier("search-teams")
                }
                if !groups.liveNow.isEmpty {
                    Section("Live Now") { ForEach(groups.liveNow.prefix(limit)) { SearchResultRow(match: $0) } }
                        .accessibilityIdentifier("search-live")
                }
                if !groups.channels.isEmpty {
                    Section("Channels") {
                        ForEach(store.collapseFamilies(Array(groups.channels.prefix(limit))) { $0.channel }) { entry in
                            switch entry {
                            case .single(let match): SearchResultRow(match: match)
                            case .family(let name, let matches): ChannelFamilyRow(name: name, channels: matches.map(\.channel))
                            }
                        }
                        if groups.channels.count > limit { Button("Show More") { limit += 50 } }
                    }
                    .accessibilityIdentifier("search-channels")
                }
                if !movies.isEmpty {
                    Section("Movies") {
                        ForEach(movies) { movie in
                            NavigationLink { MovieDetailView(movie: movie) } label: {
                                VODResultRow(title: movie.title, detail: movie.year.map(String.init) ?? "Movie", artwork: movie.poster)
                            }
                            .contextMenu { MovieMenu(movie: movie) }
                        }
                    }
                    .accessibilityIdentifier("search-movies")
                }
                if !shows.isEmpty {
                    Section("TV Shows") {
                        ForEach(shows) { show in
                            NavigationLink { SeriesDetailView(show: show) } label: {
                                VODResultRow(title: show.title, detail: show.year.map(String.init) ?? "TV Show", artwork: show.poster)
                            }
                            .contextMenu { Button("Play", systemImage: "play.fill") { store.playNext(of: show) } }
                        }
                    }
                    .accessibilityIdentifier("search-shows")
                }
            }
        }
        .navigationTitle("Search")
        .navigationDestination(item: $destination) { destination in
            switch destination {
            case .category(let category): BrowseCategoryView(category: category)
            case .league(let league): LeaguePage(league: league)
            }
        }
        .searchable(text: $query, isPresented: $searchPresented, placement: .catalogSearch, prompt: "Teams, channels and shows")
        #if os(macOS)
        .searchFocused($searchFocused)
        .onAppear { searchFocused = true }
        #endif
        .onChange(of: query) { _, _ in search() }
        .onSubmit(of: .search) { store.addRecentSearch(text); search(askAI: true) }
        .onChange(of: store.queryRevision) { _, _ in if !text.isEmpty { search() } }
        .onChange(of: store.sportsLinkRevision) { _, _ in if !text.isEmpty { search() } }
        .onChange(of: store.personal.sourceRevision) { _, _ in if !text.isEmpty { search() } }
        .onChange(of: store.vod.revision) { _, _ in
            if !text.isEmpty && searched == text { search() }
        }
        .onChange(of: store.audience) { _, _ in if !text.isEmpty { search() } }
        .onAppear {
            receiveRoute()
            if !text.isEmpty { search() }
        }
        .onChange(of: store.searchRequest) { _, _ in receiveRoute() }
        .onDisappear { searchTask?.cancel() }
    }

    private func receiveRoute() {
        guard let request = store.searchRequest else { return }
        query = request; store.searchRequest = nil
    }

    /// Local matching as you type, against the prepared index or, before it
    /// exists, the launch snapshot. OpenAI is asked only on Search, never
    /// while typing.
    private func search(askAI: Bool = false) {
        searchTask?.cancel()
        let request = text
        limit = 50
        if request != searched || request.isEmpty {
            groups = SearchGroups(); movies = []; shows = []; searched = ""
        }
        guard !request.isEmpty else { return }
        let ignored: Set<String> = ["find", "watch", "show", "me", "the", "a", "now", "tonight", "please", "on", "channel", "channels"]
        let keywords = request.lowercased().split(separator: " ").map(String.init).filter { !ignored.contains($0) }
        let tonight = request.localizedCaseInsensitiveContains("tonight")
        let start = tonight ? max(store.clock, Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: store.clock) ?? store.clock) : store.clock
        let end = tonight ? (Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: store.clock) ?? start + 21_600) : start + 1
        let choices = store.sportsData.index.choices, followed = Set(store.followedTeams.map(\.id)), date = store.clock
        let index = store.queryIndex, audience = store.audience
        let input = CatalogSearchRequest(keywords: keywords.isEmpty ? [request] : keywords, start: start, end: end, audience: audience)
        searchTask = Task {
            do {
                if !askAI { try await Task.sleep(for: .milliseconds(150)) }
                try Task.checkCancellation()
                let snapshot = index == nil ? store.snapshotMatches(keywords.isEmpty ? [request] : keywords) : []
                async let titles = searchVOD(request)
                let found = try await catalogWork {
                    let matches = try index?.search(input) ?? snapshot
                    try Task.checkCancellation()
                    return SearchGrouping.group(query: request, matches: matches, choices: choices, followedIDs: followed, at: date)
                }
                try Task.checkCancellation()
                guard request == text else { return }
                groups = found
                // Keep channel results usable while the saved movie catalog opens.
                let local = try await titles
                try Task.checkCancellation()
                guard request == text else { return }
                (movies, shows) = local
                if askAI, let index, found.isEmpty, local.0.isEmpty, local.1.isEmpty,
                   request.split(separator: " ").count >= 2, store.openAI.configured, !store.demo {
                    searched = ""
                    let options = try await catalogWork {
                        (choices.filter { $0.kind == .team }.map(\.name), choices.filter { $0.kind == .league }.map(\.name))
                    }
                    try Task.checkCancellation()
                    if let intent = await store.openAI.interpret(request, teams: options.0, leagues: options.1, languages: store.languages) {
                        try Task.checkCancellation()
                        let window = Self.window(intent.time, now: date)
                        let interpreted = CatalogSearchRequest(keywords: intent.keywords.flatMap { $0.lowercased().split(separator: " ").map(String.init) },
                                                               start: window.start, end: window.end, language: intent.language ?? "", audience: audience)
                        let assisted = try await catalogWork {
                            let matches = try index.search(interpreted)
                            return SearchGrouping.group(query: intent.keywords.first ?? request, matches: matches, choices: choices, followedIDs: followed, at: date)
                        }
                        try Task.checkCancellation()
                        guard request == text else { return }
                        groups = assisted
                    }
                }
                if !Task.isCancelled && request == text { searched = request }
            } catch {
                if !Task.isCancelled && request == text { searched = request }
            }
        }
    }
}

extension SearchScreen {
    /// Resolve the same query across channels and titles before sending a
    /// fallback search. Once loaded, keystrokes need only the local snapshot.
    private func searchVOD(_ request: String) async throws -> ([Movie], [Series]) {
        guard request.count >= 2 else { return ([], []) }
        if store.vod.needsLoad(sources: store.sources, demo: store.demo) { await store.loadVOD() }
        try Task.checkCancellation()
        let allMovies = store.vod.movies, allShows = store.vod.series
        return try await catalogWork {
            let movies = VODShelf.search(request, in: allMovies, limit: 20)
            try Task.checkCancellation()
            return (movies, VODShelf.search(request, in: allShows, limit: 20))
        }
    }

    static func window(_ time: String, now: Date) -> (start: Date, end: Date) {
        let calendar = Calendar.current
        switch time {
        case "tonight":
            let start = max(now, calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now)
            return (start, calendar.date(bySettingHour: 23, minute: 59, second: 0, of: now) ?? start + 21_600)
        case "tomorrow":
            let day = calendar.startOfDay(for: now) + 86_400
            return (day, day + 86_400)
        case "weekend":
            let weekend = calendar.isDateInWeekend(now) ? now : (calendar.nextWeekend(startingAfter: now)?.start ?? now)
            return (weekend, weekend + 172_800)
        case "any": return (now, now + 604_800)
        default: return (now, now + 1)
        }
    }
}

private struct SearchResultRow: View {
    @Environment(AppStore.self) private var store
    let match: CatalogMatch
    var body: some View {
        if let program = match.program {
            NavigationLink { ProgramDetailView(program: program, channel: match.channel) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    ProgramRow(program: program)
                    Text(match.name).font(.caption).foregroundStyle(.secondary)
                }
            }
            .contextMenu {
                Button("Watch Channel", systemImage: "play.fill") { store.play(match.channel) }
                let favorite = store.flag(match.channel, "favorite")
                Button(favorite ? "Remove Favorite" : "Favorite Channel", systemImage: favorite ? "heart.slash" : "heart") { store.toggle(match.channel, "favorite") }
            }
        } else {
            PlayableChannelRow(channel: match.channel)
        }
    }
}

private struct VODResultRow: View {
    let title: String
    let detail: String
    let artwork: URL?
    var body: some View {
        HStack(spacing: 12) {
            Poster(url: artwork, title: "").frame(width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
