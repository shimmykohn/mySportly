import Foundation

struct VODUpNext {
    let show: Series
    let episode: Episode
}

/// Movies and shows: loading, progress and what to play.
extension AppStore {
    func loadVOD(force: Bool = false) async {
        await vod.setLanguages(vodLanguages)
        await vod.apply(aiResults.vod)
        let previousCatalog = vod.catalogRevision
        backgroundTime.begin("vod")
        vodLeftScreen = false
        await vod.load(sources: sources, provider: provider, cache: cache, demo: demo, force: force)
        backgroundTime.end("vod")
        // Leaving the app mid-download dropped the connection: try once more on return.
        if vodLeftScreen, vod.refreshProblem != nil || vod.isFailed {
            vodLeftScreen = false
            await AppActivity.waitUntilActive()
            await vod.load(sources: sources, provider: provider, cache: cache, demo: demo, force: true)
        }
        vodLeftScreen = false
        // New titles get tidied without waiting for the next launch.
        if vod.hasContent && previousCatalog != vod.catalogRevision { runAIJobsIfInputsChanged() }
    }

    /// Saved progress by item, decoded once per change to personal data.
    private var savedProgress: [String: WatchProgress] {
        let revision = personal.watchRevision
        if savedProgressCache.revision == revision { return savedProgressCache.items }
        var all: [String: WatchProgress] = [:]
        for key in personal.keys(prefix: "vod.progress.") {
            guard let item: WatchProgress = personal.value(key, default: nil) else { continue }
            all[item.itemID] = item
        }
        savedProgressCache = (revision, all)
        return all
    }
    /// Saved progress with the playing title's live position.
    var watchProgress: [String: WatchProgress] {
        var all = savedProgress
        if let playing = nowPlayingVOD { all[playing.itemID] = playing }
        return all
    }
    /// One title's progress, without copying the whole set (posters ask per item).
    func progress(for itemID: String) -> WatchProgress? {
        if let playing = nowPlayingVOD, playing.itemID == itemID { return playing }
        return savedProgress[itemID]
    }
    var continueWatching: [WatchProgress] { ContinueWatching.items(Array(watchProgress.values)) }

    func progressItem(for movie: Movie) -> WatchProgress {
        progress(for: movie.id) ?? WatchProgress(itemID: movie.id, kind: .movie, sourceID: movie.sourceID, providerID: movie.providerID,
                                                 container: movie.container, title: movie.title, subtitle: movie.year.map(String.init) ?? "", artwork: movie.poster)
    }
    func progressItem(for episode: Episode, of show: Series) -> WatchProgress {
        progress(for: episode.id) ?? WatchProgress(itemID: episode.id, kind: .episode, sourceID: show.sourceID, providerID: episode.providerID,
                                                   container: episode.container, title: show.title, subtitle: "\(episode.code) · \(episode.title)",
                                                   artwork: show.poster, seriesID: show.id, duration: episode.duration ?? 0)
    }

    func play(_ movie: Movie, fromStart: Bool = false) {
        let item = progressItem(for: movie)
        playVOD(item, startAt: fromStart ? nil : item.resumePosition)
    }
    func play(_ episode: Episode, of show: Series, in detail: SeriesDetail?, fromStart: Bool = false) {
        let item = progressItem(for: episode, of: show)
        let next = detail.flatMap { ContinueWatching.nextEpisode(after: episode.id, in: $0) }.map { VODUpNext(show: show, episode: $0) }
        playVOD(item, startAt: fromStart ? nil : item.resumePosition, upNext: next)
    }
    /// From Continue Watching: picks up where it stopped; finds the next episode when the show is known.
    func resume(_ item: WatchProgress) {
        playVOD(item, startAt: item.resumePosition)
        guard let showID = item.seriesID, let show = vod.show(showID) else { return }
        Task {
            guard let detail = await vod.detail(for: show, provider: provider, demo: demo), nowPlayingVOD?.itemID == item.itemID,
                  let next = ContinueWatching.nextEpisode(after: item.itemID, in: detail) else { return }
            vodUpNext = VODUpNext(show: show, episode: next)
        }
    }
    /// From a show's poster: the episode in progress, else the next one.
    func playNext(of show: Series) {
        pendingEpisode?.cancel()
        pendingEpisode = Task {
            let found = await vod.detail(for: show, provider: provider, demo: demo)
            guard !Task.isCancelled else { return }
            guard let detail = found, let episode = ContinueWatching.upNext(in: detail, progress: watchProgress) else {
                inform("Nothing to play", "This show’s episodes aren’t available right now."); return
            }
            play(episode, of: show, in: detail)
        }
    }
    func playUpNext() {
        guard let next = vodUpNext else { return }
        pendingEpisode?.cancel()
        pendingEpisode = Task {
            let detail = await vod.detail(for: next.show, provider: provider, demo: demo)
            guard !Task.isCancelled, vodUpNext?.episode.id == next.episode.id else { return }
            play(next.episode, of: next.show, in: detail, fromStart: true)
        }
    }

    func setWatched(_ item: WatchProgress, _ watched: Bool) {
        var updated = item
        updated.watched = watched; updated.updated = .now
        if !watched { updated.position = 0 }
        try? personal.set(WatchProgress.key(item.itemID), updated)
        // A watched movie leaves Watch Later.
        if watched, item.kind == .movie, isInWatchLater(item.itemID) { removeFromWatchLater(item.itemID) }
    }
    /// The provider's own file, for another app to play.
    func externalMediaURL(_ item: WatchProgress) async -> URL? {
        if demo { return SampleVOD.streamURL }
        guard sources.contains(where: { $0.id == item.sourceID }),
              let secrets = try? await catalogWork({ try KeychainStore.credentials(item.sourceID) }),
              sources.contains(where: { $0.id == item.sourceID }) else { return nil }
        return try? provider.vodURL(kind: item.kind, providerID: item.providerID, container: item.container, secrets: secrets)
    }

    /// Saves the provider's file on this device for offline viewing.
    func download(_ item: WatchProgress) {
        guard !demo else { inform("Downloads aren’t available in the demo", "Connect your own source to download movies and episodes."); return }
        guard !["m3u8", "ts"].contains(item.container.lowercased()) else {
            inform("This title can’t be downloaded", "Your provider sends it as a live stream rather than a file."); return
        }
        guard sources.contains(where: { $0.id == item.sourceID }), let secrets = try? KeychainStore.credentials(item.sourceID),
              let url = try? provider.vodURL(kind: item.kind, providerID: item.providerID, container: item.container, secrets: secrets) else {
            inform("Download unavailable", "This title’s source isn’t available on this iPhone."); return
        }
        Downloads.shared.start(item, url: url)
    }

    /// "Remove from Continue Watching".
    func clearProgress(_ item: WatchProgress) { try? personal.remove(WatchProgress.key(item.itemID)) }

    // MARK: Languages

    /// Which languages the Watch shelves show: the user's by default.
    var vodLanguages: VODLanguages {
        VODLanguages(choice: .init(saved: personal.value("preferences.vodLanguage", default: "")), preferred: languages)
    }
    func setVODLanguage(_ choice: VODLanguages.Choice) { set("preferences.vodLanguage", choice.saved) }

    // MARK: Watch Later

    private var savedWatchLater: [String: WatchLaterItem] {
        let revision = personal.watchRevision
        if savedWatchLaterCache.revision == revision { return savedWatchLaterCache.items }
        var all: [String: WatchLaterItem] = [:]
        for key in personal.keys(prefix: "vod.later.") {
            guard let item: WatchLaterItem = personal.value(key, default: nil) else { continue }
            all[item.itemID] = item
        }
        savedWatchLaterCache = (revision, all)
        return all
    }
    /// Saved movies and shows, newest first, without movies already watched.
    var watchLater: [WatchLaterItem] {
        let finished = Set(savedProgress.values.filter { $0.kind == .movie && $0.isFinished }.map(\.itemID))
        return WatchLaterItem.list(Array(savedWatchLater.values), finished: finished)
    }
    func isInWatchLater(_ itemID: String) -> Bool { savedWatchLater[itemID] != nil }
    func toggleWatchLater(_ item: WatchLaterItem) {
        if isInWatchLater(item.itemID) { removeFromWatchLater(item.itemID) }
        else { try? personal.set(WatchLaterItem.key(item.itemID), item) }
    }
    func removeFromWatchLater(_ itemID: String) { try? personal.remove(WatchLaterItem.key(itemID)) }
}
