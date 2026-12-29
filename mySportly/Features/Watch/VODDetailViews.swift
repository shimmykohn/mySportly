import SwiftUI

/// A movie: artwork, Play or Resume, then the details. With a TMDB token,
/// also TMDB's backdrops, logo, rating, trailer, cast and related titles.
struct MovieDetailView: View {
    @Environment(AppStore.self) private var store
    let movie: Movie
    @State private var detail: MovieDetail?
    @State private var tmdb: TMDBTitle?
    /// TMDB's recommendations and the collection's other parts, from the library.
    @State private var similar: [Movie] = []
    @State private var collection: LibraryShelf<Movie>?
    /// The copy chosen in the language menu; nil is the one the shelf shows.
    @State private var versionID: String?
    /// Another movie of the series, chosen in the series menu.
    @State private var openMovie: Movie?

    var body: some View {
        let options = [movie] + store.vod.versions(of: movie)
        // Prequels and sequels: TMDB's collection when there is one, else the titles.
        let franchise = collection.map { ([movie] + $0.items).sorted { ($0.year ?? Int.max, $0.title) < ($1.year ?? Int.max, $1.title) } }
            ?? store.vod.franchise(of: movie)
        let current = options.first { $0.id == versionID } ?? movie
        let progress = store.progressItem(for: current)
        let duration = detail?.duration ?? (progress.duration > 0 ? progress.duration : nil)
        ScrollView {
            VODHero(artwork: movie.poster, backdrop: detail?.backdrop, tmdb: tmdb, title: movie.title,
                    facts: [(movie.year ?? detail?.year).map(String.init), duration?.watchDuration, detail?.genre.nonEmpty, tmdb?.certification,
                            tmdb?.ratingText ?? movie.rating.map { "★ \($0.formatted(.number.precision(.fractionLength(1))))" }])
            VStack(alignment: .leading, spacing: 20) {
                PlayRow(progress: progress, watchLater: WatchLaterItem(movie)) { store.play(current) } fromStart: { store.play(current, fromStart: true) }
                SecondaryRow(trailer: tmdb?.trailerURL, options: options, selection: $versionID,
                             franchise: franchise, currentMovieID: movie.id) { openMovie = $0 }
                if let plot = detail?.plot.nonEmpty ?? tmdb?.overview.nonEmpty { Text(plot).font(.body) }
                if let director = detail?.director.nonEmpty { LabeledContent("Director", value: director).font(.subheadline) }
                // TMDB's cast row takes the place of the provider's list.
                if tmdb?.cast.isEmpty != false, let cast = detail?.cast.nonEmpty {
                    LabeledContent("Cast") { Text(cast).multilineTextAlignment(.trailing) }.font(.subheadline)
                }
            }
            .padding()
            if let tmdb {
                TMDBRows(cast: tmdb.cast) {
                    if let collection {
                        HomeRow(title: collection.title, identifier: "vod-collection") { ForEach(collection.items) { MovieLink(movie: $0) } }
                    }
                    if !similar.isEmpty {
                        HomeRow(title: "More Like This", identifier: "vod-more-like-this") { ForEach(similar) { MovieLink(movie: $0) } }
                    }
                }
            }
        }
        #if os(iOS)
        .ignoresSafeArea(edges: .top)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        #endif
        .navigationDestination(item: $openMovie) { MovieDetailView(movie: $0) }
        .task(id: store.tmdbEnabled) { await load() }
    }

    /// The provider's details, then TMDB's; a saved TMDB copy shows meanwhile.
    private func load() async {
        if tmdb == nil, let saved = await store.savedTMDBTitle(movie.id, kind: .movie), !Task.isCancelled { tmdb = saved }
        let loaded = await store.vod.detail(for: movie, provider: store.provider, demo: store.demo)
        guard !Task.isCancelled else { return }
        detail = loaded
        let found = await store.tmdbTitle(for: .movie(movie, detail: loaded))
        guard !Task.isCancelled else { return }
        tmdb = found
        guard let found else { similar = []; collection = nil; return }
        var parts: LibraryShelf<Movie>?
        if let part = found.collection, let full = await store.tmdb.collection(part.id) {
            let items = await store.libraryMovies(full.parts, besides: movie, tmdbID: found.id)
            if !items.isEmpty { parts = LibraryShelf(title: full.name.nonEmpty ?? part.title, items: items) }
        }
        let inCollection = Set(parts?.items.map(\.id) ?? [])
        let related = await store.libraryMovies(found.recommendations, besides: movie, tmdbID: found.id).filter { !inCollection.contains($0.id) }
        guard !Task.isCancelled else { return }
        collection = parts; similar = related
    }
}

/// A show: Play the next episode, then seasons and episodes. With a TMDB
/// token, also TMDB's backdrops, logo, rating, trailer, cast and related shows.
struct SeriesDetailView: View {
    @Environment(AppStore.self) private var store
    let show: Series
    @State private var detail: SeriesDetail?
    @State private var loading = true
    @State private var season = 0
    @State private var tmdb: TMDBTitle?
    /// TMDB's recommendations, from the library.
    @State private var similar: [Series] = []
    /// The copy chosen in the language menu; nil is the one the shelf shows.
    @State private var versionID: String?
    /// The copy `detail` belongs to.
    @State private var detailFor: String?

    var body: some View {
        let options = [self.show] + store.vod.versions(of: self.show)
        let show = options.first { $0.id == versionID } ?? self.show
        let progress = store.watchProgress
        let upNext = detail.flatMap { ContinueWatching.upNext(in: $0, progress: progress) }
        ScrollView {
            VODHero(artwork: show.poster, backdrop: detail?.backdrop, tmdb: tmdb, title: show.title,
                    facts: [show.year.map(String.init), detail.map { "\($0.seasons.count) \($0.seasons.count == 1 ? "Season" : "Seasons")" }, show.genre.nonEmpty,
                            tmdb?.certification, tmdb?.ratingText])
            VStack(alignment: .leading, spacing: 20) {
                if let upNext, let detail {
                    let item = store.progressItem(for: upNext, of: show)
                    PlayRow(progress: item, label: upNext.code, watchLater: WatchLaterItem(self.show)) { store.play(upNext, of: show, in: detail) } fromStart: {
                        store.play(upNext, of: show, in: detail, fromStart: true)
                    }
                } else {
                    WatchLaterButton(item: WatchLaterItem(self.show))
                }
                SecondaryRow(trailer: tmdb?.trailerURL, options: options, selection: $versionID)
                if let plot = show.plot.nonEmpty ?? tmdb?.overview.nonEmpty { Text(plot).font(.body) }
                if let detail, !detail.seasons.isEmpty {
                    let current = detail.seasons.first { $0.number == season } ?? detail.seasons[0]
                    Picker("Season", selection: Binding(get: { current.number }, set: { season = $0 })) {
                        ForEach(detail.seasons) { Text($0.name).tag($0.number) }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    .accessibilityIdentifier("season-picker")
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(current.episodes) { episode in
                            EpisodeRow(episode: episode, show: show, detail: detail)
                            if episode.id != current.episodes.last?.id { Divider() }
                        }
                    }
                } else if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("Episodes aren’t available right now.").foregroundStyle(.secondary)
                }
            }
            .padding()
            if let tmdb {
                TMDBRows(cast: tmdb.cast) {
                    if !similar.isEmpty {
                        HomeRow(title: "More Like This", identifier: "vod-more-like-this") { ForEach(similar) { ShowLink(show: $0) } }
                    }
                }
            }
        }
        #if os(iOS)
        .ignoresSafeArea(edges: .top)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        #endif
        .task(id: "\(store.tmdbEnabled)|\(versionID ?? "")") {
            // Another language's copy has its own seasons and episodes.
            let show = ([self.show] + store.vod.versions(of: self.show)).first { $0.id == versionID } ?? self.show
            if detailFor != nil, detailFor != show.id { detail = nil; tmdb = nil; loading = true; season = 0 }
            if tmdb == nil, let saved = await store.savedTMDBTitle(show.id, kind: .tv), !Task.isCancelled { tmdb = saved }
            let loaded = await store.vod.detail(for: show, provider: store.provider, demo: store.demo)
            guard !Task.isCancelled else { return }
            detail = loaded; detailFor = show.id
            loading = false
            if let loaded, season == 0 {
                season = ContinueWatching.upNext(in: loaded, progress: store.watchProgress)?.season ?? loaded.seasons.first?.number ?? 0
            }
            let found = await store.tmdbTitle(for: .show(show, detail: loaded))
            guard !Task.isCancelled else { return }
            tmdb = found
            var related: [Series] = []
            if let found { related = await store.libraryShows(found.recommendations, besides: show, tmdbID: found.id) }
            guard !Task.isCancelled else { return }
            similar = related
        }
    }
}

private struct EpisodeRow: View {
    @Environment(AppStore.self) private var store
    let episode: Episode
    let show: Series
    let detail: SeriesDetail

    var body: some View {
        let progress = store.progressItem(for: episode, of: show)
        Button { store.play(episode, of: show, in: detail) } label: {
            HStack(alignment: .top, spacing: 12) {
                Poster(url: episode.still ?? show.poster, title: "", ratio: 16 / 9)
                    .frame(width: 128)
                    .overlay(alignment: .bottom) {
                        if progress.resumePosition != nil { ProgressView(value: progress.fraction).tint(.white).padding(6) }
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Episode \(episode.number)").font(.caption).foregroundStyle(.secondary)
                    Text(episode.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    if !episode.plot.isEmpty { Text(episode.plot).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    if let duration = episode.duration { Text(duration.watchDuration).font(.caption2).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    if progress.isFinished {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).accessibilityLabel("Watched")
                    }
                    DownloadBadge(itemID: episode.id)
                }
            }
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if progress.resumePosition != nil {
                Button("Play from Beginning", systemImage: "arrow.counterclockwise") { store.play(episode, of: show, in: detail, fromStart: true) }
            }
            Button(progress.isFinished ? "Mark as Unwatched" : "Mark as Watched", systemImage: progress.isFinished ? "circle" : "checkmark.circle") {
                store.setWatched(progress, !progress.isFinished)
            }
            DownloadMenuItems(item: progress)
            ExternalPlayItems(item: progress)
        }
        .accessibilityIdentifier("episode-\(episode.id)")
    }
}

/// Artwork across the top, under the navigation bar and status bar, fading
/// into the page with the title over it, as in the TV app. With TMDB, its
/// backdrops cross-fade behind the title logo.
private struct VODHero: View {
    let artwork: URL?
    let backdrop: URL?
    let tmdb: TMDBTitle?
    let title: String
    let facts: [String?]
    /// The backdrops hold still once the hero is scrolled away.
    @State private var onScreen = true

    var body: some View {
        Color.clear
            #if os(macOS)
            .containerRelativeFrame(.vertical) { height, _ in min(390, max(240, height * 0.45)) }
            #else
            .frame(height: 480)
            #endif
            .overlay { BackdropCarousel(urls: tmdb?.backdropURLs ?? [], fallback: backdrop ?? artwork, rotating: onScreen) }
            .clipped()
            .backgroundExtensionEffect()
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.85), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    TitleLogo(url: tmdb?.logoURL, title: title, maxWidth: 300, maxHeight: 120) {
                        Text(title).font(.largeTitle.bold()).lineLimit(3).minimumScaleFactor(0.7)
                    }
                    .accessibilityAddTraits(.isHeader)
                    let line = facts.compactMap { $0 }.joined(separator: " · ")
                    if !line.isEmpty { Text(line).font(.subheadline.weight(.medium)).opacity(0.85) }
                }
                .foregroundStyle(.white)
                .padding()
            }
            .accessibilityElement(children: .combine)
            .onScrollVisibilityChange(threshold: 0.5) { onScreen = $0 }
    }
}

/// TMDB's rows under a page's details: the cast, then titles in the library.
private struct TMDBRows<Rows: View>: View {
    let cast: [TMDBCastMember]
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            if !cast.isEmpty { CastRow(cast: cast) }
            rows
        }
        .padding(.bottom)
    }
}

/// Library titles under a heading, such as a collection's other parts.
private struct LibraryShelf<Item> {
    let title: String
    let items: [Item]
}

/// Play (or Resume, with the time left), the watched mark, Download and the
/// Watch Later bookmark on one line. Once watched, Play shrinks to its icon and the mark reads "Watched".
/// Long-press Play to start over or play in Infuse or VLC.
private struct PlayRow: View {
    @Environment(AppStore.self) private var store
    let progress: WatchProgress
    var label: String?
    /// The bookmark at the end of the row.
    var watchLater: WatchLaterItem?
    let play: () -> Void
    let fromStart: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if progress.isFinished {
                Button("Play", systemImage: "play.fill", action: play)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glassProminent).buttonBorderShape(.circle)
                    .contextMenu { menu }
                    .accessibilityIdentifier("vod-play")
                Button { store.setWatched(progress, false) } label: {
                    Label("Watched", systemImage: "checkmark.circle.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .accessibilityHint("Marks it as unwatched")
                .accessibilityIdentifier("vod-watched")
                DownloadButton(item: progress)
                if let watchLater { WatchLaterButton(item: watchLater) }
            } else {
                let resuming = progress.resumePosition != nil
                Button(action: play) {
                    VStack(spacing: 6) {
                        Label([resuming ? "Resume" : "Play", label].compactMap { $0 }.joined(separator: " "), systemImage: "play.fill")
                        if resuming {
                            HStack(spacing: 8) {
                                ProgressView(value: progress.fraction).frame(width: 80)
                                Text("\(progress.remaining.watchDuration) left").font(.caption)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .contextMenu { menu }
                .accessibilityIdentifier("vod-play")
                Button("Mark as Watched", systemImage: "checkmark") { store.setWatched(progress, true) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass).buttonBorderShape(.circle)
                    .accessibilityIdentifier("vod-watched")
                DownloadButton(item: progress)
                if let watchLater { WatchLaterButton(item: watchLater) }
            }
        }
        .font(.headline)
        .controlSize(.large)
    }

    @ViewBuilder private var menu: some View {
        if progress.resumePosition != nil || progress.isFinished {
            Button("Play from Beginning", systemImage: "arrow.counterclockwise", action: fromStart)
        }
        ExternalPlayItems(item: progress)
    }
}

/// The second line under Play: the trailer; when the title comes in more
/// than one language or quality, a menu to choose which copy plays; and for
/// a movie with prequels or sequels, a menu to open another one.
private struct SecondaryRow<Item: VODItem & RawTitled>: View {
    @Environment(AppStore.self) private var store
    let trailer: URL?
    let options: [Item]
    @Binding var selection: String?
    var franchise: [Movie] = []
    var currentMovieID: String?
    var open: (Movie) -> Void = { _ in }

    var body: some View {
        if trailer != nil || options.count > 1 || franchise.count > 1 {
            HStack(spacing: 10) {
                if let trailer { TrailerButton(url: trailer) }
                if franchise.count > 1, let index = franchise.firstIndex(where: { $0.id == currentMovieID }) {
                    Menu {
                        Picker("Series", selection: Binding(get: { franchise[index].id }, set: { id in
                            if let movie = franchise.first(where: { $0.id == id }), id != currentMovieID { open(movie) }
                        })) {
                            ForEach(franchise) { movie in
                                Text([movie.title, movie.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")).tag(movie.id)
                            }
                        }
                    } label: {
                        Label("\(index + 1) of \(franchise.count)", systemImage: "film.stack").lineLimit(1)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .font(.headline)
                    .accessibilityLabel("Series, part \(index + 1) of \(franchise.count)")
                    .accessibilityHint("Opens another movie in this series")
                    .accessibilityIdentifier("vod-series")
                }
                if options.count > 1 {
                    let current = options.first { $0.id == selection } ?? options[0]
                    Menu {
                        Picker("Language", selection: Binding(get: { current.id }, set: { selection = $0 == options[0].id ? nil : $0 })) {
                            ForEach(options) { Text(name($0)).tag($0.id) }
                        }
                    } label: {
                        Label(name(current), systemImage: "globe").lineLimit(1)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .font(.headline)
                    .accessibilityLabel("Language, \(name(current))")
                    .accessibilityIdentifier("vod-language")
                }
            }
        }
    }

    /// "French"; with two copies in one language, the provider's title tells them apart.
    private func name(_ item: Item) -> String {
        let code = store.vod.language(of: item.id)
        guard !code.isEmpty else { return item.rawTitle }
        let language = VODLanguage.name(code)
        let shared = options.filter { store.vod.language(of: $0.id) == code }.count > 1
        return shared ? "\(language) · \(item.rawTitle)" : language
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
