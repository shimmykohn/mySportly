import Foundation
import Observation
import SwiftUI
import os

enum AppTab: String, CaseIterable, Codable, Hashable {
    case home = "Home", myStuff = "My Stuff", watch = "Watch"
    #if os(macOS)
    case guide = "Guide"
    #endif
    case search = "Search"
}
/// A page pushed on Home's stack: the Guide, or one a context menu opens.
enum HomeDestination: Hashable {
    case guide
    case program(GuideProgram, Channel)
    case game(String)
}
struct ChannelGroup: Codable, Identifiable, Hashable { var id = UUID(); var name: String; var channelIDs: [String] }
struct AppNotice: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var suggestedPlayer: ExternalPlayer?
}

@MainActor @Observable final class AppStore {
    #if DEBUG
    /// Device diagnostics reuse the live store to avoid registering a second
    /// CloudKit mirroring handler for the same persistent database.
    static weak var runningForDeviceChecks: AppStore?
    #endif
    let personal: PersonalStore
    let playback = PlaybackController()
    /// The second game in two-up viewing; muted unless the user moves the sound to it.
    let secondPlayback = PlaybackController(secondary: true)
    private(set) var secondGameID: String?
    /// Movies and shows (the Watch tab).
    let vod = VODLibrary()
    /// The movie or episode playing, with its live position.
    private(set) var nowPlayingVOD: WatchProgress?
    /// The episode after the one playing, when known.
    var vodUpNext: VODUpNext?
    @ObservationIgnored private var vodPersisted = Date.distantPast
    /// Saved progress decoded once per personal-data revision.
    @ObservationIgnored var savedProgressCache: (revision: Int, items: [String: WatchProgress]) = (-1, [:])
    /// Watch Later, decoded once per personal-data revision.
    @ObservationIgnored var savedWatchLaterCache: (revision: Int, items: [String: WatchLaterItem]) = (-1, [:])
    let openAI = OpenAIService()
    /// Artwork and details for movies and shows, with the user's token.
    let tmdb = TMDBService()
    let sportsData = SportsDataStore()
    private(set) var gameLinks: [String: [SportsFeedLink]] = [:]
    /// Home's games; restored from the launch snapshot, replaced by guide matching.
    private(set) var homeSports = HomeSportsData() { didSet { cachedHome = nil } }
    @ObservationIgnored private var cachedHome: (key: HomeKey, value: HomeContent, onNow: [HomeChannel])?
    private struct HomeKey: Equatable {
        let clock: Date
        let query: Int
        let catalog: Int
        let preferences: Int
        let follows: Int
        let teams: Int
        let catalogReady: Bool
        let sports: Int
    }
    private(set) var matchedSportsPrograms = Set<String>()
    private(set) var sportsLinkRevision = 0
    private(set) var matchingGames = false
    private(set) var activeSportsGameID: String?
    @ObservationIgnored private var rememberGameFeed = false
    @ObservationIgnored var pendingEpisode: Task<Void, Never>?
    @ObservationIgnored private var sportsMatchTask: Task<Void, Never>?
    @ObservationIgnored private var lastMatch: (catalog: UUID, sports: Int, date: Date)?
    @ObservationIgnored private var matchingID = UUID()
    let cache = CatalogCache()
    private(set) var launchTimeline = LaunchTimeline()
    @ObservationIgnored private let launchSignposter = OSSignposter(subsystem: "app.iska.mysportly", category: "Launch")
    let provider = ProviderClient()
    private(set) var catalog = CatalogSnapshot()
    private(set) var channels: [Channel] = []
    private(set) var channelIndex: [String: Channel] = [:]
    private(set) var lineup: [Channel] = []
    private(set) var favorites: [Channel] = []
    private(set) var categories: [String] = []
    private(set) var sourceChannelCounts: [UUID: Int] = [:]
    private(set) var queryIndex: CatalogQueryIndex?
    private(set) var queryRevision = 0
    private(set) var guideRevision = 0
    private(set) var directory: ChannelDirectory?
    private(set) var preparingCatalog = false
    @ObservationIgnored private var requestedPersonalRevision = -1
    @ObservationIgnored private var requestedFavoriteRevision = -1
    @ObservationIgnored private var favoriteTask: Task<Void, Never>?
    @ObservationIgnored private var preparationID = UUID()
    @ObservationIgnored private var queryIndexTask: Task<Void, Never>?
    @ObservationIgnored private var launchSnapshotTask: Task<Void, Never>?
    @ObservationIgnored private var preparedStages: PreparedStages?
    @ObservationIgnored private var reusableLineup: PreparedCatalog.Lineup?
    @ObservationIgnored private var stagesSaveTask: Task<Void, Never>?
    @ObservationIgnored private let catalogLifetime = CatalogSnapshotLifetime()
    @ObservationIgnored private var sportsLibraryRevision = -1
    @ObservationIgnored private var savedSports: [SportsLibraryItem] = []
    @ObservationIgnored private var sportsMembershipRevision = -1
    @ObservationIgnored private var sportsMembershipMetadataRevision = -1
    @ObservationIgnored private var cachedSportsMembership = SportsLibraryMembership()
    private var guideIndex: [String: [GuideProgram]] = [:]
    private var sourceGuideIDs: [UUID: [String]] = [:]
    private(set) var guideMatches: [String: GuideMatch] = [:]
    private(set) var playbackAlternatives: [String: [String]] = [:]
    var selectedTab: AppTab = .home
    var showPlayer = false
    /// The tapped item the player zooms out of; nil uses the mini player.
    var playerSourceID: String?
    var showSettings = false
    var showSetup = false
    var notice: AppNotice?
    var loading = true
    /// True once the full saved catalog has been prepared at least once.
    // Settable by tests; the app sets it only after the full catalog is prepared.
    var catalogReady = false
    private(set) var routingReady = false
    var clock = Date.now
    private(set) var importProgress: SourceImportProgress?
    var importingSource: UUID?
    var suggestions: [ChannelSuggestion] = []
    private(set) var suggestionRevision = 0
    private(set) var variantGroups: [[String]] = []
    private(set) var preparingOrganization = false
    @ObservationIgnored private var organizationPreparation: Task<Void, Never>?
    @ObservationIgnored private var organizationRevision = -1
    @ObservationIgnored private var organizationUsesCachedAI = true
    private var importTask: Task<Bool, Never>?
    /// Keeps imports, AI runs and movie loads going for a little while after
    /// the user leaves the app; see `BackgroundTime`.
    let backgroundTime = BackgroundTime()
    /// In-memory tests and demos must not overwrite pending imports or launch caches.
    private let usesPersistentStorage: Bool
    /// iOS ended the running import's background time.
    @ObservationIgnored private var importPaused = false
    /// The app left the screen while the running import was working.
    @ObservationIgnored private var importLeftScreen = false
    /// The user (or a removed source) cancelled the running import.
    @ObservationIgnored private var importCancelled = false
    /// The last import was paused, to be resumed rather than reported.
    @ObservationIgnored private(set) var lastImportPaused = false
    /// The movie catalog was loading when the app left the screen.
    @ObservationIgnored var vodLeftScreen = false
    /// Feed merges, detected games and clean names (see `AIJobs.swift`).
    var aiResults = AIResults() { didSet { aiResultsRevision += 1 } }
    private(set) var aiResultsRevision = 0
    var reviewsFullCatalog: Bool { personal.value("preferences.aiFullCatalog", default: false) }
    /// What the AI jobs are doing right now, for Settings → OpenAI. Nil when idle.
    var aiActivity: String?
    /// How far the current AI step is, 0...1, for Home's progress pill.
    var aiFraction: Double?
    /// What the last AI run changed, shown briefly on Home.
    var aiSummary: String?
    @ObservationIgnored var aiJobsTask: Task<Void, Never>?
    /// True while a run is going (including its quiet first look at the catalog).
    var aiRunning = false
    /// What the last run started with (`aiInputs`); a rebuild only starts
    /// another run when this changes. See `AIJobs.swift`.
    @ObservationIgnored var aiCoveredInputs: Int?
    @ObservationIgnored var aiLastRunStarted: Date?
    /// Asked for while a run was going; starts when it ends.
    @ObservationIgnored var aiRunAgain = false
    /// iOS stopped the run in the background; it resumes on return.
    @ObservationIgnored var aiPaused = false
    @ObservationIgnored var aiLeftScreen = false
    /// Runs in a row that picked up where the last stopped.
    @ObservationIgnored var aiContinuations = 0
    @ObservationIgnored private var displayNames: [String: String] = [:]
    @ObservationIgnored private var derivedVariants: [String: [String]] = [:]
    private var importRequiresExistingSource = false
    private(set) var refreshingSource = false
    private var loaded = false
    let backgroundRefresh = SourceRefreshCoordinator()
    private(set) var refreshBatchRunning = false
    private(set) var refreshMessage: String?
    var searchRequest: String?
    #if os(macOS)
    private(set) var navigationRevision = 0

    /// An explicit Go command or deep link should return to the section root,
    /// even when the user has a movie or program detail open in that section.
    func openSection(_ tab: AppTab) {
        if selectedTab == tab { navigationRevision += 1 }
        if tab == .home { homeDestination = nil }
        selectedTab = tab
    }
    #endif
    var homeDestination: HomeDestination?
    var demo = false
    private var attemptedRestores = Set<UUID>()
    private(set) var waitingForKeychain = Set<UUID>()

    init(inMemory: Bool = false, registerBackground: Bool = false) {
        let created = ContinuousClock.now, createdWall = Date()
        personal = PersonalStore(inMemory: inMemory)
        usesPersistentStorage = !inMemory
        let processStart = LaunchTimeline.processStartDate().map { LaunchTimeline.instant(for: $0, now: created, wallNow: createdWall) } ?? created
        launchTimeline.mark(.processStart, at: processStart)
        launchTimeline.mark(.storeCreated, at: created)
        applyPlaybackPreferences()
        playback.onStarted = { [weak self] channel in self?.playbackStarted(channel) }
        playback.onVideoStarted = { [weak self] channel in
            guard let self, self.rememberGameFeed, let gameID = self.activeSportsGameID else { return }
            // A feed with sound but no picture must not replace a working choice.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, self.activeSportsGameID == gameID, self.playback.channel?.id == channel.id,
                      self.rememberGameFeed, self.playback.errorMessage == nil else { return }
                self.rememberGameFeed = false
                do { try self.personal.set("sports.feed.\(gameID)", channel.id) }
                catch { self.inform("Changes weren’t saved", error.localizedDescription) }
            }
        }
        playback.onProgress = { [weak self] position, duration, final in self?.vodProgressed(position, duration, final: final) }
        openAI.onKeyChanged = { [weak self] in self?.resetAIRun() }
        sportsData.onUpdate = { [weak self] in self?.matchSportsGames() }
        backgroundTime.onExpiration = { [weak self] in self?.backgroundTimeExpired() }
        if !inMemory && registerBackground {
            backgroundRefresh.register(store: self)
            #if DEBUG
            Self.runningForDeviceChecks = self
            #endif
        }
    }

    @ObservationIgnored private var sourceCache: (revision: Int, sources: [TVSource]) = (-1, [])
    @ObservationIgnored private var historyCache: (revision: Int, ids: [String]) = (-1, [])
    var sources: [TVSource] {
        if demo { return [SampleCatalog.source] }
        let revision = personal.sourceRevision
        if sourceCache.revision != revision {
            let list: [TVSource] = personal.keys(prefix: "source.").compactMap { personal.value($0, default: Optional<TVSource>.none) }
            sourceCache = (revision, list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
        return sourceCache.sources
    }
    var groups: [ChannelGroup] { personal.keys(prefix: "group.").compactMap { personal.value($0, default: Optional<ChannelGroup>.none) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    var recent: [Channel] {
        let revision = personal.historyRevision
        if historyCache.revision != revision {
            let ids = personal.keys(prefix: "history.").map { ($0, personal.value($0, default: Date.distantPast)) }
                .sorted { $0.1 > $1.1 }.prefix(12).map { String($0.0.dropFirst("history.".count)) }
            historyCache = (revision, ids)
        }
        return historyCache.ids.compactMap { channelIndex[$0] }.filter { !flag($0, "hidden") }
    }
    var languages: [String] { personal.value("preferences.languages", default: LocalePreferences.suggestedLanguages) }
    var regions: [String] { personal.value("preferences.regions", default: [Locale.current.region?.identifier ?? "US"]) }
    var lineupScope: LineupScope { LineupScope(rawValue: personal.value("preferences.lineupScope", default: LineupScope.preferred.rawValue)) ?? .preferred }
    var audience: ChannelAudience { ChannelAudience(scope: lineupScope, languages: languages, regions: regions, includeUnknownLanguage: personal.value("preferences.includeUnknownLanguage", default: true)) }
    // Browsing All Channels never authorizes sending other regions to OpenAI.
    var organizationAudience: ChannelAudience { ChannelAudience(scope: .preferred, languages: languages, regions: regions, includeUnknownLanguage: personal.value("preferences.includeUnknownLanguage", default: true)) }
    var organizationPaths: [[String]] {
        // Existing organizers retain their starting choices. New profiles choose
        // their own list before the first run, optionally using suggestions.
        personal.value("preferences.organizationPaths", default: demo || !personal.keys(prefix: "taxonomy.placement.").isEmpty ? GroupTaxonomy.seedPaths : [])
    }
    var interests: [String] { personal.value("preferences.interests", default: [String]()) }
    var teams: [String] { sportsLibrary.filter { $0.kind == .team }.map(\.name) }
    var leagues: [String] { sportsLibrary.filter { $0.kind == .league }.map(\.name) }
    private var explicitSportsLibrary: [SportsLibraryItem] {
        let revision = personal.sportsRevision
        if sportsLibraryRevision == revision { return savedSports }
        var items: [String: SportsLibraryItem] = [:]
        // Legacy preferences.teams/leagues lists became explicit entries in
        // FollowMigration; only explicit entries count from here on.
        for key in personal.keys(prefix: "sports.library.") {
            guard let entry: SportsLibraryEntry = personal.value(key, default: Optional<SportsLibraryEntry>.none) else { continue }
            if entry.saved { items[entry.item.id] = entry.item }
            else { items.removeValue(forKey: entry.item.id) }
        }
        savedSports = items.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        sportsLibraryRevision = revision
        return savedSports
    }
    var sportsMembership: SportsLibraryMembership {
        let revision = personal.sportsRevision, metadata = sportsData.metadataRevision
        if sportsMembershipRevision != revision || sportsMembershipMetadataRevision != metadata {
            cachedSportsMembership = SportsLibraryMembership(saved: explicitSportsLibrary, choices: sportsData.index.choices)
            sportsMembershipRevision = revision; sportsMembershipMetadataRevision = metadata
        }
        return cachedSportsMembership
    }
    var sportsLibrary: [SportsLibraryItem] { sportsMembership.directItems }
    var sportsFollowing: [SportsLibraryItem] { sportsMembership.following }
    var favoriteSports: [SportsLibraryItem] { sportsLibrary.filter { isSportsFavorite($0) } }
    func hasSportsItem(_ item: SportsLibraryItem) -> Bool { sportsLibrary.contains { $0.id == item.id } }
    func sportsLeagueIncluding(_ item: SportsLibraryItem) -> SportsLibraryItem? { hasSportsItem(item) ? nil : sportsMembership.leagueIncluding(item) }
    func isSportsFavorite(_ item: SportsLibraryItem) -> Bool { personal.value("sports.favorite.\(item.id)", default: false) }
    func saveSportsItem(_ item: SportsLibraryItem) {
        guard item.name.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains), !hasSportsItem(item) else { return }
        set("sports.library.\(item.id)", SportsLibraryEntry(item: item, saved: true))
    }
    func removeSportsItem(_ item: SportsLibraryItem) {
        do {
            try personal.write(["sports.library.\(item.id)": try JSONEncoder().encode(SportsLibraryEntry(item: item, saved: false)),
                                "sports.favorite.\(item.id)": nil, "sports.notify.\(item.id)": nil])
        } catch { inform("Changes weren’t saved", error.localizedDescription) }
    }
    func setSportsFavorite(_ item: SportsLibraryItem, _ favorite: Bool) {
        guard hasSportsItem(item) else { return }
        do {
            var updates: [String: Data?] = ["sports.favorite.\(item.id)": try JSONEncoder().encode(favorite)]
            // Favoriting an inherited team is an explicit choice to keep it,
            // even if its league is removed later. Save both atomically.
            if favorite { updates["sports.library.\(item.id)"] = try JSONEncoder().encode(SportsLibraryEntry(item: item, saved: true)) }
            try personal.write(updates)
        } catch { inform("Changes weren’t saved", error.localizedDescription) }
    }
    var usesHistory: Bool { personal.value("preferences.history", default: true) }
    var canUndo: Bool { personal.has("organizer.undo") }

    static var useDemoProfile: Bool {
        #if os(macOS) && DEBUG
        // A hosted test must not restore live source credentials or begin
        // syncing a real profile just because Xcode started the application.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return true }
        #endif
        return ProcessInfo.processInfo.arguments.contains("--demo")
    }

    func load() async {
        guard !loaded else { return }; loaded = true
        launchTimeline.mark(.loadStarted)
        if Self.useDemoProfile {
            await loadDemo()
            loading = false; catalogReady = true; routingReady = true
            launchTimeline.mark(.firstInteractive)
            launchTimeline.mark(.catalogPrepared)
            AppRouteInbox.consume(using: self)
            return
        }
        #if DEBUG
        if SyntheticCatalogSeed.requested, !personal.has("source.\(SyntheticCatalogSeed.sourceID)") {
            let seed = SyntheticCatalogSeed.snapshot()
            try? await cache.save(seed)
            try? personal.set("source.\(SyntheticCatalogSeed.sourceID)", SyntheticCatalogSeed.source)
            try? personal.set("setup.complete", true)
            for index in [0, 3, 6, 9, 12] { try? personal.set("channel.seed.\(index).favorite", true) }
            print("[Launch] seeded synthetic catalog")
        }
        #endif
        Task {
            await openAI.refresh()
            if catalogReady { runAIJobsIfInputsChanged() }
        }
        Task { await tmdb.refresh() }
        Task { await sportsData.load(); refreshSchedules() }
        // First frame: the small launch snapshot. The full catalog, cloud
        // status and network work all follow once Home is interactive.
        let snapshotRead = launchSignposter.beginInterval("snapshot")
        let snapshot = await cache.loadLaunchSnapshot()?.active(sources: Set(sources.map(\.id)), now: .now)
        launchSignposter.endInterval("snapshot", snapshotRead)
        #if DEBUG
        print("[Launch] snapshotReadDone=\(launchTimeline.milliseconds(at: .now)) channels=\(snapshot?.channels.count ?? -1)")
        #endif
        if let snapshot, !snapshot.channels.isEmpty {
            apply(snapshot)
            launchTimeline.mark(.snapshotLoaded)
            showFirstFrame()
        }
        let catalogLoad = launchSignposter.beginInterval("catalogLoad")
        do { catalog = try await cache.loadCurrent() }
        catch { inform("Saved catalog unavailable", "Your personal choices are safe. Refresh your sources to restore the local catalog.") }
        launchSignposter.endInterval("catalogLoad", catalogLoad)
        launchTimeline.mark(.catalogDecoded)
        let prepare = launchSignposter.beginInterval("prepare")
        preparedStages = await cache.loadPreparedStages()
        aiResults = await cache.loadAIResults() ?? AIResults()
        resetDisplayNames()
        rebuild(force: true)
        await waitForCatalog()
        launchSignposter.endInterval("prepare", prepare)
        catalogReady = true
        // iCloud may have finished while the first directory was being built.
        rebuild()
        showFirstFrame()
        let restoreState = launchSignposter.beginInterval("restoreState")
        await refreshPersonalChoices(checkAccount: true)
        launchSignposter.endInterval("restoreState", restoreState)
        runFollowMigration()
        runAIJobsIfInputsChanged()
        await resumeInterruptedImport()
        await restoreMissingSources()
        routingReady = true
        AppRouteInbox.consume(using: self)
        if backgroundRefresh.registered && AppActivity.canRun {
            Task { await self.refreshDueSources() }
        }
    }

    private func showFirstFrame() {
        guard loading else { return }
        loading = false
        showSetup = sources.isEmpty && !personal.value("setup.complete", default: false)
        launchTimeline.mark(.firstInteractive)
    }

    /// An iCloud import can finish after the first frame. Apply the values to
    /// both active players as well as to views that read the personal store.
    private func applyPlaybackPreferences() {
        let quality = StreamQuality(rawValue: personal.value("preferences.streamQuality", default: "Auto")) ?? .automatic
        if playback.quality != quality { playback.quality = quality }
        if secondPlayback.quality != quality { secondPlayback.quality = quality }
    }

    func refreshPersonalChoices(checkAccount: Bool = false) async {
        guard !demo else { return }
        let before = personal.revision, sports = personal.sportsRevision
        if checkAccount { await personal.refreshCloudStatus() }
        else { await personal.reloadInBackground() }
        guard !demo, catalogReady, personal.revision != before else { return }
        rebuild()
        if sports != personal.sportsRevision { refreshSchedules() }
    }

    func checkCloudAndRestore() async {
        await refreshPersonalChoices(checkAccount: true)
        await restoreMissingSources()
    }

    /// Fills the published lineup from the launch snapshot until the full
    /// prepared catalog replaces it.
    private func apply(_ snapshot: LaunchSnapshot) {
        let byID = Dictionary(snapshot.channels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        channels = snapshot.channels
        channelIndex = byID
        lineup = snapshot.lineupIDs.compactMap { byID[$0] }
        favorites = snapshot.favoriteIDs.compactMap { byID[$0] }
        guideIndex = snapshot.guide
        guideMatches = snapshot.guideMatches
        homeSports = snapshot.sports ?? HomeSportsData()
        gameLinks = homeSports.links
    }

    var homeFollows: HomeFollows {
        let items = sportsLibrary
        return HomeFollows(teamIDs: Set(items.filter { $0.kind == .team }.map(\.id)), leagueIDs: Set(items.filter { $0.kind == .league }.map(\.id)))
    }

    var homeContent: HomeContent {
        // Home needs counts, not a sort by quality and name for every game in the guide.
        let key = HomeKey(clock: clock, query: queryRevision, catalog: personal.catalogRevision,
                          preferences: personal.preferenceRevision, follows: personal.sportsRevision,
                          teams: sportsData.metadataRevision, catalogReady: catalogReady, sports: sportsLinkRevision)
        // Keep observing the snapshot itself on a cache hit during startup.
        let data = homeSports
        if let cachedHome, cachedHome.key == key { return cachedHome.value }
        let follows = homeFollows, scope = catalogReady ? audience : nil
        let sports = data.relevant(to: follows, at: clock)
        let counts = sports.links.mapValues { links in
            links.count { visibleFeed($0, scope: scope) != nil }
        }
        let content = HomeContent.build(sports: sports, follows: follows, feedCounts: counts,
                                        favorites: favorites.map { HomeChannel(channelID: $0.id, program: now(on: $0)) }, at: clock)
        cachedHome = (key, content, makeOnNow())
        return content
    }

    /// Home's On Now shelf: live programs from the head of the lineup, beyond
    /// the favorites Your Channels already shows. Bounded so Home stays cheap.
    var homeOnNow: [HomeChannel] {
        _ = homeContent
        return cachedHome?.onNow ?? []
    }

    private func makeOnNow() -> [HomeChannel] {
        var seen = Set(favorites.map(\.id)), programs = Set<String>(), result: [HomeChannel] = []
        for channel in lineup.prefix(100) where result.count < 12 && seen.insert(channel.id).inserted {
            guard let program = now(on: channel), !ListingAvailability.isPlaceholderProgram(program.title),
                  programs.insert(program.id).inserted else { continue }
            result.append(HomeChannel(channelID: channel.id, program: program))
        }
        return result
    }

    func isFollowing(_ team: SportsTeam) -> Bool { homeFollows.teamIDs.contains(team.libraryItem.id) }
    /// Fetches what's due from ESPN for the current follows.
    func refreshSchedules() { sportsData.refresh(follows: homeFollows) }

    func toggleFollow(_ team: SportsTeam) {
        if isFollowing(team) { unfollow(team.libraryItem) } else { follow(team.libraryItem) }
    }

    /// Search before the full index exists: snapshot channels whose display
    /// name contains every keyword, in lineup order.
    func snapshotMatches(_ keywords: [String]) -> [CatalogMatch] {
        guard !keywords.isEmpty else { return [] }
        return channels.compactMap { channel in
            let display = name(channel)
            let hit = keywords.allSatisfy { display.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            return hit ? CatalogMatch(channel: channel, name: display, program: now(on: channel)) : nil
        }
    }

    func loadDemo() async {
        demo = true; catalog = SampleCatalog.snapshot()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--demo-empty-favorites") {
            let item = SportsLibraryItem(name: "Dallas Cowboys", kind: .team)
            try? personal.set("sports.library.\(item.id)", SportsLibraryEntry(item: item, saved: true))
            try? personal.set("sports.favorite.\(item.id)", true)
        }
        if ProcessInfo.processInfo.arguments.contains("--demo-refresh-check") {
            refreshingSource = true
            importProgress = SourceImportProgress(sourceName: "Sample source")
        }
        if ProcessInfo.processInfo.arguments.contains("--demo-sports-api-check") {
            let now = Date.now
            catalog.programs.removeAll { $0.guideID == "sports" }
            catalog.programs.append(GuideProgram(id: "sample.game.program", sourceID: SampleCatalog.sourceID, guideID: "sports", title: "New York Knicks vs Boston Celtics", start: now - 15 * 60, end: now + 2 * 3600, categories: ["NBA"]))
            var alternate = catalog.channels[2]; alternate.id = "sample.sports.alternate"; alternate.name = "Sample Sports Alternate HD"
            catalog.channels.append(alternate)
            try? sportsData.useSample(SportsCatalog(fetchedAt: now.timeIntervalSince1970,
                leagues: [SportsLeague(id: "sample.nba", name: "NBA")],
                teams: [SportsTeam(id: "sample.knicks", name: "New York Knicks", leagueID: "sample.nba", logo: URL(string: "https://media.api-sports.io/basketball/teams/151.png")), SportsTeam(id: "sample.celtics", name: "Boston Celtics", leagueID: "sample.nba", logo: URL(string: "https://media.api-sports.io/basketball/teams/133.png"))],
                games: [SportsGame(id: "sample.game", leagueID: "sample.nba", homeID: "sample.knicks", awayID: "sample.celtics", timestamp: (now - 15 * 60).timeIntervalSince1970, status: .live)]))
        }
        if ProcessInfo.processInfo.arguments.contains("--demo-home-follows") {
            saveSportsItem(SportsLibraryItem(name: "New York Knicks", kind: .team))
            saveSportsItem(SportsLibraryItem(name: "NBA", kind: .league))
            try? personal.set("channel.sample.0.favorite", true)
        }
        if !usesPersistentStorage, ProcessInfo.processInfo.arguments.contains("--demo-saved-titles") {
            if let movie = SampleVOD.catalog.movies.first { toggleWatchLater(WatchLaterItem(movie)) }
            if let show = SampleVOD.catalog.series.first { toggleWatchLater(WatchLaterItem(show)) }
            toggleWatchLater(WatchLaterItem(itemID: "removed", kind: .movie, sourceID: SampleVOD.sourceID, title: "Removed Sample"))
        }
        if ProcessInfo.processInfo.arguments.contains("--demo-sports-check") {
            for index in catalog.programs.indices where catalog.programs[index].guideID == "sports" {
                catalog.programs[index].title = "Sample NBA Basketball · Knicks vs Celtics"
            }
            catalog.channels.append(Channel(id: "sample.unscheduled", sourceID: SampleCatalog.sourceID, name: "Sample NFL · Cowboys at Packers", group: "NFL", language: "en", region: "US"))
        }
        if ProcessInfo.processInfo.arguments.contains("--demo-home-check") {
            try? personal.set("history.sample.0", Date.now)
            try? personal.set("history.sample.2", Date.now - 60)
            catalog.channels.append(Channel(id: "sample.idle", sourceID: SampleCatalog.sourceID, name: "- NO EVENT STREAMING - | US: Sample PPV 7", group: "Sports", language: "en", region: "US"))
        }
        if ProcessInfo.processInfo.arguments.contains("--demo-sport-groups") {
            try? personal.set("preferences.interests", ProcessInfo.processInfo.arguments.contains("--demo-no-sports-interest") ? ["News"] : ["Sports"])
            for (sport, count) in [("Golf", 10), ("Tennis", 12)] {
                for number in 1...count {
                    catalog.channels.append(Channel(id: "sample.\(sport.lowercased()).\(number)", sourceID: SampleCatalog.sourceID,
                        name: ":\(sport) \(String(format: "%02d", number))", group: "US", language: "en", region: "US"))
                }
            }
            for prefix in ["NFL", "NCAAF", "NEWLEAGUE"] {
                for number in 1...2 {
                    catalog.channels.append(Channel(id: "sample.\(prefix.lowercased()).\(number)", sourceID: SampleCatalog.sourceID,
                        name: "\(prefix) \(number)", group: "US | American Football", language: "en", region: "US"))
                }
            }
        }
        #endif
        rebuild(force: true)
        await waitForCatalog()
    }

    // UI mutations only enqueue work. The immutable snapshot is built away from
    // the main actor and published together, so no view sees half an index.
    func rebuild(force: Bool = false, guideOnly: Bool = false) {
        let active = Set(sources.map(\.id))
        applyPlaybackPreferences()
        if !demo, showSetup, !active.isEmpty { showSetup = false }
        if !waitingForKeychain.isEmpty { waitingForKeychain.formIntersection(active) }
        if importRequiresExistingSource, let importingSource, !active.contains(importingSource) { cancelImport() }
        if let source = secondPlayback.channel?.sourceID, !active.contains(source) { stopSecond() }
        if let source = playback.channel?.sourceID, !active.contains(source) { stopPlayback() }
        guard force || requestedPersonalRevision != personal.catalogRevision else {
            refreshFavoritesIfNeeded()
            return
        }
        let reuse = guideOnly && !preparingCatalog && requestedPersonalRevision == personal.catalogRevision ? reusableLineup : nil
        let oldVariants = reuse == nil ? [:] : derivedVariants
        reusableLineup = nil
        requestedPersonalRevision = personal.catalogRevision
        requestedFavoriteRevision = personal.favoriteRevision
        favoriteTask?.cancel()
        queryIndexTask?.cancel()
        organizationPreparation?.cancel()
        organizationRevision = -1
        let id = UUID(); preparationID = id
        sportsMatchTask?.cancel()
        lastMatch = nil
        preparingCatalog = true
        let channels = catalog.channels, programs = catalog.programs, overrides = personal.snapshotValues(), guideChannels = catalog.guideChannels, stages = preparedStages
        let answers = aiResults
        queryIndexTask = Task { [weak self] in
            do {
                let (prepared, derived) = try await catalogWork {
                    if let reuse {
                        return (try PreparedCatalog(refreshingGuideFor: reuse, programs: programs, overrides: overrides,
                                                    guideChannels: guideChannels, stages: stages), oldVariants)
                    }
                    // Duplicate feeds: exact local groups plus confirmed AI pairs.
                    // The user's own overrides (a manual split) win.
                    let present = Set(channels.lazy.filter { active.contains($0.sourceID) }.map(\.id))
                    let groups = FeedMerging.groups(strict: FeedMerging.strictGroups(channels.filter { active.contains($0.sourceID) }), pairs: answers.mergedPairs, present: present)
                    try Task.checkCancellation()
                    var derived: [String: [String]] = [:]
                    for group in groups { for member in group { derived[member] = group } }
                    return (try PreparedCatalog(channels: channels, programs: programs, activeSources: active, overrides: overrides,
                                                guideChannels: guideChannels, stages: stages, derivedVariants: derived), derived)
                }
                guard !Task.isCancelled, let self, self.preparationID == id else { return }
                self.reusableLineup = prepared.lineup
                if reuse == nil {
                    self.derivedVariants = derived
                    self.channels = prepared.directory.channels
                    self.channelIndex = prepared.channelsByID
                    self.lineup = prepared.directory.lineup
                    self.categories = prepared.directory.visibleCategories
                    self.sourceChannelCounts = prepared.directory.sourceCounts
                    self.playbackAlternatives = prepared.playbackAlternatives
                }
                self.directory = prepared.directory
                self.favorites = prepared.directory.favorites
                self.guideIndex = prepared.guide
                self.sourceGuideIDs = prepared.guideIDs
                self.guideMatches = prepared.guideMappings.matches
                self.queryIndex = prepared.query
                self.queryRevision += 1; self.guideRevision += 1
                self.preparingCatalog = false
                self.refreshFavoritesIfNeeded()
                if self.launchTimeline.milliseconds(to: .catalogPrepared) == nil {
                    self.launchTimeline.mark(.catalogPrepared)
                    #if DEBUG
                    print("[Launch] " + self.launchTimeline.summary + " channels=\(channels.count) listings=\(programs.count)")
                    #endif
                }
                self.matchSportsGames()
                self.saveLaunchSnapshot()
                if let fresh = prepared.freshStages { self.savePreparedStages(fresh) }
                self.runAIJobsIfInputsChanged()
                await self.catalogLifetime.retain(prepared, revision: self.queryRevision)
            } catch {
                guard let self, self.preparationID == id else { return }
                self.preparingCatalog = false
            }
        }
    }

    /// A tap on a heart only changes ranking and membership. If the lineup is
    /// still building, apply the latest favorites as soon as it is published.
    private func refreshFavoritesIfNeeded() {
        guard !preparingCatalog, let directory, let query = queryIndex,
              requestedFavoriteRevision != personal.favoriteRevision else { return }
        let revision = personal.favoriteRevision, overrides = personal.snapshotValues()
        requestedFavoriteRevision = revision
        favoriteTask?.cancel()
        favoriteTask = Task { [weak self] in
            guard let (updated, search) = try? await catalogWork({
                let ids = PersonalLedger.favoriteIDs(in: overrides)
                return (directory.withFavorites(ids), query.withFavorites(ids))
            }), !Task.isCancelled, let self, self.personal.favoriteRevision == revision else { return }
            self.directory = updated
            self.favorites = updated.favorites
            self.queryIndex = search
            self.queryRevision += 1
            self.saveLaunchSnapshot()
        }
    }

    /// Debounced so a burst of personal edits or a rebuild followed by game
    /// matching writes the snapshot once. Built from published state.
    private func saveLaunchSnapshot() {
        guard usesPersistentStorage, !demo else { return }
        launchSnapshotTask?.cancel()
        let cache = cache
        guard !sources.isEmpty else { launchSnapshotTask = Task { await cache.removeLaunchSnapshot() }; return }
        let overrides = personal.snapshotValues(), follows = homeFollows, home = homeSports
        let scope = audience, directory = directory
        let favorites = favorites, lineup = lineup, channels = channelIndex, guide = guideIndex, matches = guideMatches
        launchSnapshotTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let snapshot = try? await catalogWork({
                let decoder = JSONDecoder()
                var history: [(String, Date)] = [], manual: [String: String] = [:]
                for (key, value) in overrides {
                    if key.hasPrefix("history."), let date = try? decoder.decode(Date.self, from: value) {
                        history.append((String(key.dropFirst("history.".count)), date))
                    } else if key.hasPrefix("channel."), key.hasSuffix(".guideID"), let id = try? decoder.decode(String.self, from: value) {
                        manual[String(key.dropFirst("channel.".count).dropLast(".guideID".count))] = id
                    }
                }
                let recentIDs = history.sorted { $0.1 > $1.1 }.prefix(12).map(\.0)
                var sports = home.relevant(to: follows, at: .now)
                sports.links = sports.links.compactMapValues { links in
                    let accepted = links.filter { link in
                        guard let channel = channels[link.channelID] else { return false }
                        if let data = overrides["channel.\(link.channelID).hidden"], (try? decoder.decode(Bool.self, from: data)) == true { return false }
                        let metadata = directory?.metadata[channel.id]
                        return scope.includes(language: metadata?.language ?? channel.language, region: metadata?.region ?? channel.region)
                    }
                    return accepted.isEmpty ? nil : accepted
                }
                try Task.checkCancellation()
                return LaunchSnapshot(favorites: favorites, recentIDs: recentIDs, lineup: lineup, channelsByID: channels, guide: guide,
                                      guideMatches: matches, manualGuideIDs: manual, sports: sports, now: .now)
            }, priority: .utility), !Task.isCancelled else { return }
            try? await cache.saveLaunchSnapshot(snapshot)
        }
    }

    /// Reused by later rebuilds at once; written to disk for the next launch.
    private func savePreparedStages(_ stages: PreparedStages) {
        guard !demo else { return }
        preparedStages = stages
        guard usesPersistentStorage else { return }
        stagesSaveTask?.cancel()
        let cache = cache
        guard !sources.isEmpty else { stagesSaveTask = Task { await cache.removePreparedStages() }; return }
        stagesSaveTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            try? await cache.savePreparedStages(stages)
        }
    }

    func waitForCatalog() async {
        repeat {
            let id = preparationID
            await queryIndexTask?.value
            let revision = requestedFavoriteRevision
            await favoriteTask?.value
            if id == preparationID, revision == requestedFavoriteRevision { return }
        } while !Task.isCancelled
    }

    func key(_ channel: Channel, _ field: String) -> String { "channel.\(channel.id).\(field)" }
    func name(_ channel: Channel) -> String {
        let custom: String = personal.value(key(channel, "name"), default: "")
        return custom.isEmpty ? displayName(channel.name) : custom
    }
    /// The provider name tidied by local rules or the AI job, memoized.
    func displayName(_ raw: String) -> String {
        // Usage counters and movie answers don't require refreshing channel rows.
        _ = displayNameRevision
        if let cached = displayNames[raw] { return cached }
        let value = aiResults.displayName(raw)
        displayNames[raw] = value
        return value
    }
    private(set) var displayNameRevision = 0
    func resetDisplayNames() { displayNames = [:]; displayNameRevision += 1 }
    func flag(_ channel: Channel, _ field: String) -> Bool { personal.value(key(channel, field), default: false) }
    func language(_ channel: Channel) -> String { personal.value(key(channel, "language"), default: directory?.metadata[channel.id]?.language ?? channel.language) }
    func region(_ channel: Channel) -> String { personal.value(key(channel, "region"), default: directory?.metadata[channel.id]?.region ?? channel.region) }
    func category(_ channel: Channel) -> String { personal.value(key(channel, "category"), default: directory?.metadata[channel.id]?.category ?? "Unsorted") }
    func set<T: Encodable>(_ key: String, _ value: T) {
        do {
            try personal.write([key: try JSONEncoder().encode(value)]); rebuild()
            if ["preferences.languages", "preferences.regions", "preferences.includeUnknownLanguage",
                "preferences.organizationPaths", "preferences.vodLanguage", "preferences.aiFullCatalog"].contains(key) {
                restartAIForPreferences()
            }
        } catch { inform("Changes weren’t saved", error.localizedDescription) }
    }
    func remove(_ key: String) { do { try personal.remove(key); rebuild() } catch { inform("Changes weren’t saved", error.localizedDescription) } }
    func toggle(_ channel: Channel, _ field: String) { set(key(channel, field), !flag(channel, field)) }
    func edit(_ channel: Channel, field: String, value: String) {
        edit(channel, fields: [field: value])
    }
    func edit(_ channel: Channel, fields: [String: String]) {
        do {
            var updates: [String: Data?] = [:]
            for (field, value) in fields {
                updates[key(channel, field)] = try JSONEncoder().encode(value)
                updates[key(channel, "manual.\(field)")] = try JSONEncoder().encode(true)
            }
            try personal.write(updates)
            rebuild()
        } catch { inform("Changes weren’t saved", error.localizedDescription) }
    }
    func saveGuideMapping(_ channel: Channel, guideID: String?, offset: Int?) {
        do {
            try personal.write([key(channel, "guideID"): try guideID.map { try JSONEncoder().encode($0) },
                                key(channel, "guideOffset"): try offset.map { try JSONEncoder().encode($0) }])
            rebuild()
        } catch { inform("Mapping wasn’t saved", error.localizedDescription) }
    }
    func reorder(_ channels: [Channel]) {
        do { try personal.write(Dictionary(uniqueKeysWithValues: try channels.enumerated().map { (key($0.element, "order"), Optional(try JSONEncoder().encode($0.offset))) })); rebuild() }
        catch { inform("Order wasn’t saved", error.localizedDescription) }
    }

    func programs(for channel: Channel) -> [GuideProgram] {
        let guideID = guideID(for: channel)
        let offset: Int = personal.value(key(channel, "guideOffset"), default: 0)
        let programs = guideIndex[channel.sourceID.uuidString + "|" + guideID] ?? []
        guard offset != 0 else { return programs }
        return programs.map { var item = $0; item.start += Double(offset) * 60; item.end += Double(offset) * 60; return item }
    }
    /// A single row only needs one listing. Shift the lookup date instead of
    /// copying and shifting a whole week of programs while the user scrolls.
    private func listing(_ channel: Channel, at date: Date, next: Bool) -> GuideProgram? {
        let guide = guideIndex[channel.sourceID.uuidString + "|" + guideID(for: channel)] ?? []
        let minutes: Int = personal.value(key(channel, "guideOffset"), default: 0)
        let offset = Double(minutes) * 60, time = date - offset
        guard var item = guide.first(where: { next ? $0.start > time : $0.isLive(at: time) }) else { return nil }
        if minutes != 0 { item.start += offset; item.end += offset }
        return item
    }
    func now(on channel: Channel, at date: Date? = nil) -> GuideProgram? { listing(channel, at: date ?? clock, next: false) }
    func next(on channel: Channel, at date: Date? = nil) -> GuideProgram? { listing(channel, at: date ?? clock, next: true) }
    func guideIDs(for sourceID: UUID) -> [String] { sourceGuideIDs[sourceID] ?? [] }
    func guideID(for channel: Channel) -> String { personal.value(key(channel, "guideID"), default: automaticGuideID(for: channel)) }
    func automaticGuideID(for channel: Channel) -> String { guideMatches[channel.id]?.guideID ?? channel.guideID }
    func relevance(_ channel: Channel) -> [String] {
        var reasons: [String] = []
        if flag(channel, "favorite") { reasons.append("One of your favorites") }
        if languages.contains(language(channel)) { reasons.append("Preferred language") }
        if regions.contains(region(channel)) { reasons.append("Preferred region") }
        if interests.contains(where: { category(channel).localizedCaseInsensitiveContains($0) }) { reasons.append("Matches your interests") }
        if let program = now(on: channel), (teams + leagues).contains(where: { program.title.localizedCaseInsensitiveContains($0) }) { reasons.append("A team or league you follow") }
        if usesHistory && personal.has("history.\(channel.id)") { reasons.append("Recently watched") }
        return reasons
    }
    var recommendationPreferences: RecommendationPreferences {
        RecommendationPreferences(languages: languages, regions: regions, interests: interests, following: sportsFollowing.map(\.name),
            watched: usesHistory ? Set(personal.keys(prefix: "history.").map { String($0.dropFirst(8)) }) : [])
    }

    /// Imports a source. If iOS pauses it in the background, or the app is
    /// closed before it ends, it starts again by itself (`PendingImport`);
    /// `attempt` counts those starts.
    func connect(_ source: TVSource, secrets: SourceSecrets, playlist: String? = nil, persistConfiguration: Bool = true, kind: SourceRefreshKind = .playlist, quiet: Bool = false, attempt: Int = 1) {
        guard importTask == nil else { return }
        if !persistConfiguration {
            UserDefaults.standard.set(Date.now, forKey: attemptKey(source, kind))
            if kind == .playlist { UserDefaults.standard.set(Date.now, forKey: attemptKey(source, .guide)) }
        }
        let sourceKey = "source.\(source.id)"
        let expectedVersion = personal.version(sourceKey)
        importRequiresExistingSource = personal.has(sourceKey)
        refreshingSource = !persistConfiguration
        let progress = SourceImportProgress(sourceName: source.name)
        importingSource = source.id; importProgress = progress
        if usesPersistentStorage {
            PendingImport(source: source, secrets: persistConfiguration ? secrets : nil, existing: importRequiresExistingSource, kind: kind,
                          persistConfiguration: persistConfiguration, quiet: quiet, attempt: attempt).save()
        }
        importPaused = false; importCancelled = false; lastImportPaused = false
        importLeftScreen = AppActivity.isBackgrounded
        backgroundTime.begin("import")
        let (updates, continuation) = AsyncStream<ImportUpdate>.makeStream(bufferingPolicy: .bufferingNewest(1))
        importTask = Task { () -> Bool in
            let observeProgress = Task { for await update in updates { progress.receive(update) } }
            var paused = false
            defer {
                continuation.finish(); observeProgress.cancel()
                importTask = nil; importingSource = nil; importProgress = nil; importRequiresExistingSource = false; refreshingSource = false
                lastImportPaused = paused
                backgroundTime.end("import")
                // Already back on screen: pick up where it stopped.
                if paused, AppActivity.canRun { Task { await self.resumeInterruptedImport() } }
            }
            do {
                // A picked playlist is kept first, so a resumed import can read it again.
                if let playlist { try await cache.savePlaylist(playlist, sourceID: source.id) }
                let sourcePlaylist = secrets.isFile && playlist == nil ? try await cache.playlist(source.id) : playlist
                let result: ProviderImport
                if kind == .guide {
                    let guide = try await provider.refreshGuide(source, secrets: secrets, savedURL: catalog.guideURLs[source.id], channelCount: sourceChannelCounts[source.id] ?? 0) { continuation.yield($0) }
                    result = ProviderImport(channels: [], programs: guide.programs, guideChannels: guide.channels)
                } else {
                    result = try await provider.importSource(source, secrets: secrets, playlist: sourcePlaylist) { continuation.yield($0) }
                }
                try Task.checkCancellation()
                progress.beginSaving(result)
                await personal.reloadInBackground()
                try Task.checkCancellation()
                guard ImportPolicy.canCommit(expectedVersion: expectedVersion, currentVersion: personal.version(sourceKey)) else { throw CancellationError() }
                var updated = source; updated.refreshedAt = .now
                if let limit = result.connectionLimit, limit > 0 { updated.connectionLimit = limit }
                let previous = demo ? ((try? await cache.load()) ?? CatalogSnapshot()) : catalog
                let next = try await catalogWork {
                    try Task.checkCancellation()
                    var next = previous
                    if kind == .guide {
                        next.replaceGuide(sourceID: source.id, guide: TVGuide(channels: result.guideChannels, programs: result.programs ?? []))
                    } else {
                        next.replace(sourceID: source.id, channels: result.channels, programs: result.programs, guideChannels: result.guideChannels)
                        next.guideURLs[source.id] = result.guideURL
                    }
                    next.pruneGuide(now: .now)
                    return next
                }
                try await cache.save(next)
                try Task.checkCancellation()
                await personal.reloadInBackground()
                try Task.checkCancellation()
                guard ImportPolicy.canCommit(expectedVersion: expectedVersion, currentVersion: personal.version(sourceKey)) else { throw CancellationError() }
                // A catalog refresh never writes a new cloud source event. A removal on another
                // device must remain authoritative even when its tombstone has not arrived yet.
                if persistConfiguration {
                    try KeychainStore.save(secrets, sourceID: source.id, sync: personal.cloudRequested)
                    try personal.set(sourceKey, updated)
                }
                demo = false; catalog = next
                waitingForKeychain.remove(source.id)
                // Saved: from here a pause or a closed app loses nothing, so the
                // rest finishes rather than being cancelled.
                if usesPersistentStorage { PendingImport.clear() }
                if !personal.value("setup.complete", default: false) { try? personal.set("setup.complete", true) }
                rebuild(force: true, guideOnly: kind == .guide && !persistConfiguration)
                await waitForCatalog()
                if let warning = result.guideWarning { refreshMessage = warning; if !quiet { inform("Guide refresh", warning) } }
                showSetup = false
                return result.guideWarning == nil
            } catch {
                // Stopped by iOS in the background, or a connection the trip away
                // dropped: try again on return, a few times at most.
                let interrupted = !importCancelled && (importPaused || (importLeftScreen && Self.isTransient(error)))
                if interrupted, usesPersistentStorage, attempt < PendingImport.maxAttempts { paused = true; return false }
                if interrupted {
                    refreshMessage = "\(source.name) couldn’t finish updating in the background."
                    if !quiet { inform("Import didn’t finish", "\(source.name) kept stopping while mySportly was in the background. Keep the app open and try again.") }
                } else if !(error is CancellationError), !Task.isCancelled {
                    refreshMessage = safeError(error); if !quiet { inform("Couldn’t connect", safeError(error)) }
                }
                if usesPersistentStorage { PendingImport.clear() }
                // A new source that never finished leaves no playlist behind.
                if playlist != nil, !personal.has(sourceKey) { try? await cache.removePlaylist(source.id) }
            }
            return false
        }
    }
    func cancelImport() { importCancelled = importTask != nil; importPaused = false; importTask?.cancel() }

    /// Starts again the import iOS paused in the background, or the one still
    /// running when the app was closed.
    func resumeInterruptedImport() async {
        guard usesPersistentStorage, catalogReady, importTask == nil, let pending = PendingImport.load() else { return }
        let saved = sources.contains { $0.id == pending.source.id }
        // An edit or refresh of a source removed meanwhile isn't brought back.
        guard saved || !pending.existing,
              let secrets = pending.secrets ?? (try? KeychainStore.credentials(pending.source.id)) ?? nil else { PendingImport.clear(); return }
        guard pending.attempt < PendingImport.maxAttempts else {
            PendingImport.clear()
            if !pending.quiet { inform("Import didn’t finish", "mySportly closed before \(pending.source.name) finished importing. Connect it again to try once more.") }
            return
        }
        connect(pending.source, secrets: secrets, persistConfiguration: pending.persistConfiguration, kind: pending.kind, quiet: pending.quiet, attempt: pending.attempt + 1)
        _ = await importTask?.value
    }

    /// The app left the screen: work that's running may be paused by iOS.
    func enteredBackground() {
        if importTask != nil { importLeftScreen = true }
        if aiJobsTask != nil { aiLeftScreen = true }
        if vod.refreshing || vod.state == .loading { vodLeftScreen = true }
    }

    /// iOS is about to suspend the app: stop cleanly so the work resumes on return.
    private func backgroundTimeExpired() {
        if importTask != nil { importPaused = true; importTask?.cancel() }
        if aiJobsTask != nil { aiPaused = true; aiJobsTask?.cancel() }
    }

    /// Network failures that leaving the app causes, not ones to report.
    nonisolated static func isTransient(_ error: Error) -> Bool {
        if let error = error as? URLError {
            return [.networkConnectionLost, .notConnectedToInternet, .timedOut, .dataNotAllowed,
                    .backgroundSessionWasDisconnected, .cannotConnectToHost, .callIsActive].contains(error.code)
        }
        let error = error as NSError
        // ECONNABORTED, ECONNRESET, ENOTCONN, ETIMEDOUT: a socket closed while suspended.
        return error.domain == NSPOSIXErrorDomain && [53, 54, 57, 60].contains(error.code)
    }
    func refresh(_ source: TVSource, kind: SourceRefreshKind = .playlist) {
        do {
            guard let secrets = try KeychainStore.credentials(source.id) else { inform("Connection details needed", "Open this source and enter its connection details. iCloud Keychain may still be syncing."); return }
            connect(source, secrets: secrets, persistConfiguration: false, kind: kind)
        } catch { inform("Keychain unavailable", error.localizedDescription) }
    }
    func restoreMissingSources() async {
        // Scene activation can arrive while load() is still decrypting the cache.
        // Empty in-memory channels at that point do not mean a source is missing.
        guard catalogReady, !demo else { return }
        await waitForCatalog()
        for source in sources where sourceChannelCounts[source.id, default: 0] == 0 && !attemptedRestores.contains(source.id) {
            guard importTask == nil, !Task.isCancelled else { return }
            let secrets = try? await catalogWork { try KeychainStore.credentials(source.id) }
            guard !Task.isCancelled, !demo, importTask == nil, sources.contains(source),
                  sourceChannelCounts[source.id, default: 0] == 0, !attemptedRestores.contains(source.id) else { continue }
            guard let secrets else {
                if personal.cloudConfigured { waitingForKeychain.insert(source.id) }
                continue
            }
            waitingForKeychain.remove(source.id)
            attemptedRestores.insert(source.id)
            connect(source, secrets: secrets, persistConfiguration: false)
            _ = await importTask?.value
        }
    }
    func removeSource(_ source: TVSource) async {
        if importingSource == source.id { cancelImport(); _ = await importTask?.value }
        if secondPlayback.channel?.sourceID == source.id { stopSecond() }
        if playback.channel?.sourceID == source.id { stopPlayback() }
        do {
            try personal.remove("source.\(source.id)")
            rebuild()
            await vod.forget(source.id, cache: cache)
            try KeychainStore.remove("source.\(source.id)")
            try KeychainStore.remove("source.\(source.id)", sync: true)
            catalog.channels.removeAll { $0.sourceID == source.id }; catalog.programs.removeAll { $0.sourceID == source.id }
            catalog.guideChannels.removeAll { $0.sourceID == source.id }
            catalog.refreshed.removeValue(forKey: source.id)
            catalog.guideRefreshed.removeValue(forKey: source.id)
            catalog.guideURLs.removeValue(forKey: source.id)
            catalog.pruneGuide(now: .now)
            try await cache.save(catalog); try await cache.removePlaylist(source.id); rebuild(force: true)
            await waitForCatalog()
        } catch { inform("Source removal", safeError(error)) }
    }

    func play(_ channel: Channel, gameID: String? = nil, explicitFeed: Bool = false, source zoomSource: String? = nil,
              rememberFeed: Bool = false) {
        let preferred: String = personal.value(key(channel, "preferredVariant"), default: channel.id)
        let chosen = !explicitFeed ? (channelIndex[preferred] ?? channel) : channel
        guard sources.contains(where: { $0.id == chosen.sourceID }), !flag(chosen, "hidden") else {
            inform("Playback unavailable", "This channel is no longer available in your lineup.")
            return
        }
        pendingEpisode?.cancel()
        if secondPlayback.channel?.id == chosen.id { stopSecond() }
        activeSportsGameID = gameID
        rememberGameFeed = rememberFeed
        openLive(chosen, in: playback)
        nowPlayingVOD = nil; vodUpNext = nil
        if !showPlayer { playerSourceID = zoomSource }
        showPlayer = true
    }

    private func openLive(_ channel: Channel, in controller: PlaybackController) {
        let audio = personal.value("preferences.audioLanguage", default: languages.first ?? "en")
        let provider = provider
        controller.play(channel, title: now(on: channel)?.title, preferredLanguage: audio) {
            if let direct = channel.streamURL { return direct }
            guard let secrets = try KeychainStore.credentials(channel.sourceID) else { throw CatalogError.rejected }
            return try provider.playbackURL(channel, secrets: secrets)
        }
    }

    /// Record only streams that started, after the opening animation. A failed
    /// feed never displaces a working one in history or in the game's preference.
    private func playbackStarted(_ channel: Channel) {
        let started = Date.now
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.playback.channel?.id == channel.id, self.playback.errorMessage == nil else { return }
            if !self.playback.isLive {
                if let item = self.nowPlayingVOD { self.persistVOD(item) }
                return
            }
            guard self.usesHistory else { return }
            do { try self.personal.set("history.\(channel.id)", started) }
            catch { self.inform("Changes weren’t saved", error.localizedDescription) }
        }
    }

    // MARK: Two-up viewing

    func playSecond(_ channel: Channel, gameID: String? = nil) {
        guard playback.channel != nil, playback.isLive else { return }
        guard channel.id != playback.channel?.id else { inform("Already playing", "Choose a different game or channel."); return }
        guard sources.contains(where: { $0.id == channel.sourceID }), !flag(channel, "hidden") else {
            inform("Playback unavailable", "This channel is no longer available in your lineup.")
            return
        }
        secondGameID = gameID
        openLive(channel, in: secondPlayback)
        focusSound(onSecond: false)
    }
    func watchSecondGame(_ game: SportsGame) {
        let saved: String = personal.value("sports.feed.\(game.id)", default: "")
        let available = feeds(for: game.id, playableOnly: true).filter { $0.id != playback.channel?.id }
        guard let chosen = available.first(where: { $0.id == saved }) ?? available.first else {
            inform("No stream available now", "This game has no other matching feed in your lineup."); return
        }
        playSecond(chosen, gameID: game.id)
    }
    var watchingTwo: Bool { secondPlayback.channel != nil }
    var soundOnSecond: Bool { watchingTwo && !secondPlayback.muted }
    /// Two-up viewing plays one sound at a time.
    func focusSound(onSecond: Bool) {
        let second = onSecond && watchingTwo
        playback.setMuted(second); secondPlayback.setMuted(!second)
    }
    func stopSecond() { secondPlayback.stop(); secondGameID = nil; playback.setMuted(false) }
    func stopPlayback() {
        pendingEpisode?.cancel()
        stopSecond(); playback.stop()
        activeSportsGameID = nil; rememberGameFeed = false
        nowPlayingVOD = nil; vodUpNext = nil
        showPlayer = false
        if aiPaused && aiJobsTask == nil { runAIJobs() }
    }

    // MARK: Movies and episodes

    /// Plays a movie or episode from `startAt` (nil: the beginning).
    func playVOD(_ item: WatchProgress, startAt: Double?, upNext: VODUpNext? = nil) {
        let saved = Downloads.shared.file(for: item.itemID)
        guard saved != nil || demo || sources.contains(where: { $0.id == item.sourceID }) else {
            inform("Playback unavailable", "This title’s source isn’t available on this device.")
            return
        }
        pendingEpisode?.cancel()
        if watchingTwo { stopSecond() }
        let provider = provider, demo = demo
        let channel = Channel(id: item.itemID, sourceID: item.sourceID, name: item.title, logo: item.artwork)
        playback.play(channel, title: item.title, preferredLanguage: personal.value("preferences.audioLanguage", default: languages.first ?? "en"),
                      live: false, startAt: startAt) {
            if let saved { return saved }
            if demo { return SampleVOD.streamURL }
            guard let secrets = try KeychainStore.credentials(item.sourceID) else { throw CatalogError.rejected }
            return try provider.vodURL(kind: item.kind, providerID: item.providerID, container: VODFormat.requested(item.container), secrets: secrets)
        }
        var started = item
        started.updated = .now; started.watched = false; started.position = startAt ?? 0
        activeSportsGameID = nil; rememberGameFeed = false
        nowPlayingVOD = started; vodUpNext = upNext
        vodPersisted = .now
        if !showPlayer { playerSourceID = nil }
        showPlayer = true
    }

    private func vodProgressed(_ position: Double, _ duration: Double, final: Bool) {
        guard var item = nowPlayingVOD, playback.channel?.id == item.itemID else { return }
        item.position = position; item.duration = duration; item.updated = .now
        if playback.reachedEnd { item.watched = true }
        nowPlayingVOD = item
        // Personal data syncs; write on pause, stop and end, else every five minutes.
        if final || Date.now.timeIntervalSince(vodPersisted) >= 300 { persistVOD(item) }
    }
    func flushVODProgress() {
        playback.reportProgress()
    }
    private func persistVOD(_ item: WatchProgress) {
        vodPersisted = .now
        try? personal.set(WatchProgress.key(item.itemID), item)
    }
    /// Live games to add as the second stream, excluding what's already playing.
    var secondGameChoices: [HomeGame] {
        let content = homeContent
        let live = (content.teamGames + content.leagueRows.flatMap(\.games)).filter { $0.state == .live && $0.id != activeSportsGameID }
        var seen = Set<String>()
        return live.filter { seen.insert($0.id).inserted }
    }

    /// The player's title: the game, else the current program, else the channel.
    var playerTitle: String { nowPlayingVOD?.title ?? watchTitle(playback.channel, gameID: activeSportsGameID) }
    /// "Channel · League" for games, else the channel name when the title is a program.
    var playerSubtitle: String { nowPlayingVOD.map(\.subtitle) ?? watchSubtitle(playback.channel, gameID: activeSportsGameID) }
    var secondTitle: String { watchTitle(secondPlayback.channel, gameID: secondGameID) }
    var secondSubtitle: String { watchSubtitle(secondPlayback.channel, gameID: secondGameID) }

    func watchTitle(_ channel: Channel?, gameID: String?) -> String {
        guard let channel else { return "" }
        if let gameID, let game = game(gameID), let title = gameTitle(game) { return title }
        return now(on: channel)?.title ?? name(channel)
    }
    func watchSubtitle(_ channel: Channel?, gameID: String?) -> String {
        guard let channel else { return "" }
        let league = gameID.flatMap { game($0) }.flatMap { sportsData.index.leagues[$0.leagueID] ?? homeSports.leagues[$0.leagueID] }?.name
        let title = watchTitle(channel, gameID: gameID)
        return [title == name(channel) ? nil : name(channel), league].compactMap { $0 }.joined(separator: " · ")
    }
    /// "Away at Home", when both teams are known.
    func gameTitle(_ game: SportsGame) -> String? {
        let teams = sportsData.index.teams.isEmpty ? homeSports.teams : sportsData.index.teams
        guard let away = teams[game.awayID] ?? homeSports.teams[game.awayID], let home = teams[game.homeID] ?? homeSports.teams[game.homeID] else { return nil }
        return "\(away.libraryItem.name) at \(home.libraryItem.name)"
    }
    func previousChannel() { if let previous = playback.previous, let channel = channelIndex[previous.id] { play(channel) } }
    func variants(of channel: Channel) -> [Channel] {
        let group = PlaybackAlternatives.choices(for: channel.id, events: playbackAlternatives) { id in
            personal.value("channel.\(id).variants", default: derivedVariants[id] ?? [id])
        } separated: { id in
            personal.value("channel.\(id).manual.variants", default: false)
        }
        return group.compactMap { channelIndex[$0] }.filter { !flag($0, "hidden") }
    }
    func advanceClock(to date: Date) {
        clock = date
        guard catalogReady, !demo, !preparingCatalog, !matchingGames, playback.channel == nil,
              let lastMatch, date.timeIntervalSince(lastMatch.date) >= 900 else { return }
        matchSportsGames()
        refreshSchedules()
    }

    func matchSportsGames(force: Bool = false) {
        // A metadata refresh can finish while the next lineup is being built.
        // Only the published index can claim that lineup's matching revision.
        guard !preparingCatalog else { return }
        if !force, let lastMatch, lastMatch.catalog == preparationID, lastMatch.sports == sportsData.metadataRevision,
           (0..<900).contains(clock.timeIntervalSince(lastMatch.date)) { return }
        sportsMatchTask?.cancel()
        let token = UUID()
        matchingID = token
        // Still preparing: keep the games and links the launch snapshot restored.
        guard let query = queryIndex else { matchingGames = false; return }
        guard !sportsData.reference.teams.isEmpty else {
            gameLinks = [:]; matchedSportsPrograms = []; matchingGames = false; sportsLinkRevision += 1; return
        }
        let index = sportsData.reference, refreshed = catalog.refreshed, date = clock
        let preparation = preparationID, sportsRevision = sportsData.metadataRevision
        matchingGames = true
        lastMatch = (preparation, sportsRevision, date)
        let answers = aiResults
        sportsMatchTask = Task { [weak self] in
            defer {
                if let self, self.matchingID == token {
                    self.matchingGames = false
                    if Task.isCancelled { self.lastMatch = nil }
                }
            }
            do {
                let result = try await catalogWork({ try query.guideGames(reference: index, refreshed: refreshed, at: date, detected: answers.detectedGames) }, priority: .utility)
                guard !Task.isCancelled, let self, self.preparationID == preparation, self.sportsData.metadataRevision == sportsRevision else { return }
                let links = result.links
                self.sportsData.showGuideGames(result.index)
                self.gameLinks = links
                var home = HomeSportsData()
                home.games = result.index.orderedGames; home.teams = result.index.teams; home.leagues = result.index.leagues; home.links = links
                self.homeSports = home
                self.saveLaunchSnapshot()
                self.scheduleGameAlerts()
                self.matchedSportsPrograms = Set(links.values.flatMap { $0.compactMap(\.programID) })
                self.sportsLinkRevision += 1
            } catch { if self?.matchingID == token { self?.lastMatch = nil } }
        }
    }
    func waitForSportsMatching() async { await sportsMatchTask?.value }
    /// Snapshot links were already filtered when saved. Once the full directory
    /// is ready, apply the current language and region settings to each link.
    private func visibleFeed(_ link: SportsFeedLink, scope: ChannelAudience?) -> Channel? {
        guard let channel = channelIndex[link.channelID], !flag(channel, "hidden"),
              scope?.includes(language: language(channel), region: region(channel)) != false else { return nil }
        return channel
    }
    func feedCount(for gameID: String, includeOtherLineups: Bool = false) -> Int {
        let scope = catalogReady && !includeOtherLineups ? audience : nil
        return (gameLinks[gameID] ?? []).count { visibleFeed($0, scope: scope) != nil }
    }
    /// The game page already has the ranked list. Derive availability directly
    /// from link windows without sorting or resolving labels a second time.
    func availableFeedIDs(for game: SportsGame) -> Set<String> {
        guard game.canWatch(at: clock) else { return [] }
        let date = clock
        return Set((gameLinks[game.id] ?? []).compactMap { link in
            link.isValid(at: date) ? visibleFeed(link, scope: nil)?.id : nil
        })
    }

    func canPlayGame(_ game: SportsGame) -> Bool {
        guard game.canWatch(at: clock) else { return false }
        let scope = catalogReady ? audience : nil
        return gameLinks[game.id]?.contains { $0.isValid(at: clock) && visibleFeed($0, scope: scope) != nil } == true
    }
    func isInLineup(_ channel: Channel) -> Bool {
        !catalogReady || audience.includes(language: language(channel), region: region(channel))
    }
    func feeds(for gameID: String, playableOnly: Bool = false, includeOtherLineups: Bool = false) -> [Channel] {
        let date = clock
        if playableOnly, game(gameID)?.canWatch(at: date) != true { return [] }
        let scope = catalogReady ? audience : nil, preferred = languages.first
        var seen = Set<String>()
        let ranked = (gameLinks[gameID] ?? []).compactMap { link -> (channel: Channel, score: Int, label: String)? in
            guard !playableOnly || link.isValid(at: date), let channel = visibleFeed(link, scope: nil) else { return nil }
            let inLineup = scope?.includes(language: language(channel), region: region(channel)) != false
            guard (includeOtherLineups || inLineup), seen.insert(channel.id).inserted else { return nil }
            return (channel, feedScore(channel, evidence: link.evidence, preferred: preferred) + (inLineup ? 1000 : 0), name(channel))
        }
        // Best first, so Watch plays it: favorites, guide evidence, your
        // language, then picture quality; backups last.
        return ranked.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            let order = $0.label.localizedStandardCompare($1.label)
            return order == .orderedSame ? $0.channel.id < $1.channel.id : order == .orderedAscending
        }.map(\.channel)
    }

    private func feedScore(_ channel: Channel, evidence: String, preferred: String?) -> Int {
        var score = flag(channel, "favorite") ? 100 : 0
        score += evidence == "TV guide" ? 40 : evidence == "TV network" ? 20 : 30
        if let preferred, language(channel) == preferred { score += 15 }
        let text = (channel.quality + " " + channel.name).uppercased()
        if text.contains("4K") || text.contains("UHD") { score += 12 } else if text.contains("FHD") || text.contains("1080") { score += 10 }
        else if text.contains("HD") { score += 8 } else if text.contains("SD") { score -= 5 }
        if text.contains("BACKUP") || text.contains("(B)") { score -= 10 }
        return score
    }
    /// A matched game, or one restored from the launch snapshot.
    func game(_ id: String) -> SportsGame? { sportsData.index.games[id] ?? homeSports.games.first { $0.id == id } }
    func watchGame(_ game: SportsGame, feed: Channel? = nil, source: String? = nil) {
        if let feed {
            // A direct selection needs one validity check before opening the player.
            guard let current = self.game(game.id), current.canWatch(at: clock),
                  let link = gameLinks[game.id]?.first(where: { $0.channelID == feed.id && $0.isValid(at: clock) }),
                  let chosen = visibleFeed(link, scope: nil) else {
                inform("Stream unavailable", "This stream is no longer matched to this game. Choose another stream.")
                return
            }
            play(chosen, gameID: game.id, explicitFeed: true, source: source, rememberFeed: true)
            return
        }
        let available = feeds(for: game.id, playableOnly: true)
        let saved: String = personal.value("sports.feed.\(game.id)", default: "")
        guard let chosen = available.first(where: { $0.id == saved }) ?? available.first else {
            inform("No stream available now", "This game has no current matching feed in your lineup."); return
        }
        play(chosen, gameID: game.id, explicitFeed: true, source: source)
    }
    func playerFeeds(second: Bool = false) -> [Channel] {
        let controller = second ? secondPlayback : playback
        let gameID = second ? secondGameID : activeSportsGameID
        let otherID = second ? playback.channel?.id : secondPlayback.channel?.id
        guard controller.isLive, let channel = controller.channel else { return [] }
        let available = (gameID.map { feeds(for: $0, playableOnly: true, includeOtherLineups: true) } ?? variants(of: channel))
            .filter { $0.id != otherID }
        return available.contains(where: { $0.id == channel.id }) ? available : [channel] + available
    }

    func selectPlayerFeed(_ id: String, second: Bool = false) {
        guard let feed = playerFeeds(second: second).first(where: { $0.id == id }) else { return }
        if second {
            guard feed.id != secondPlayback.channel?.id else { return }
            let keepSound = soundOnSecond
            playSecond(feed, gameID: secondGameID)
            focusSound(onSecond: keepSound)
        } else if feed.id != playback.channel?.id {
            if let gameID = activeSportsGameID, let game = game(gameID) { watchGame(game, feed: feed) }
            else { play(feed, explicitFeed: true) }
        }
    }

    /// Resolve source and display names only once per option, including variants
    /// whose cleaned names are identical.
    func streamLabels(_ feeds: [Channel]) -> [String: String] {
        let providers = Dictionary(sources.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let showProvider = Set(feeds.map(\.sourceID)).count > 1
        let showLanguage = Set(feeds.map { language($0) }).count > 1
        let options = feeds.map { channel in
            let quality = channel.quality.isEmpty || channel.quality == "Auto" ? ChannelOrganizer.quality(channel.name) : channel.quality
            let language = showLanguage ? self.language(channel) : ""
            let label = [name(channel), quality == "Auto" ? "" : quality,
                         language.isEmpty ? "" : language.uppercased(), showProvider ? providers[channel.sourceID] ?? "" : ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            return (channel.id, label)
        }
        let counts = Dictionary(options.map { ($0.1, 1) }, uniquingKeysWith: +)
        var labels = [String: String](), positions = [String: Int]()
        for (id, label) in options {
            positions[label, default: 0] += 1
            labels[id] = counts[label, default: 0] > 1 ? "\(label) · Feed \(positions[label, default: 1])" : label
        }
        return labels
    }

    func splitVariants(of channel: Channel) {
        do {
            var updates: [String: Data?] = [:]
            // Separating duplicate copies must not separate independent event slots.
            let copies = personal.value(key(channel, "variants"), default: derivedVariants[channel.id] ?? [channel.id])
            for variant in copies.compactMap({ channelIndex[$0] }) {
                updates[key(variant, "variants")] = try JSONEncoder().encode([variant.id])
                updates[key(variant, "manual.variants")] = try JSONEncoder().encode(true)
                updates.updateValue(nil, forKey: key(variant, "preferredVariant"))
            }
            try personal.write(updates); rebuild()
        } catch { inform("Variants weren’t separated", error.localizedDescription) }
    }
    func prepareOrganization(useCachedAI: Bool = true) {
        guard organizationRevision != queryRevision || organizationUsesCachedAI != useCachedAI else { return }
        organizationPreparation?.cancel()
        organizationRevision = queryRevision
        organizationUsesCachedAI = useCachedAI
        let revision = queryRevision, channels = channels, decisions = catalog.decisions
        preparingOrganization = true
        organizationPreparation = Task { [weak self] in
            do {
                let result = try await catalogWork {
                    let suggestions = ChannelOrganizer.metadataSuggestions(channels).map { suggestion in
                        guard useCachedAI, let cached = decisions[suggestion.channelID], cached.fingerprint == suggestion.fingerprint else { return suggestion }
                        return cached
                    }
                    try Task.checkCancellation()
                    return (suggestions, ChannelOrganizer.variantGroups(channels))
                }
                guard !Task.isCancelled, let self, self.queryRevision == revision else { return }
                self.suggestions = result.0
                self.suggestionRevision += 1
                self.variantGroups = result.1
                self.preparingOrganization = false
            } catch {
                guard let self, self.queryRevision == revision else { return }
                self.preparingOrganization = false
            }
        }
    }
    func waitForOrganization() async { await organizationPreparation?.value }
    func setGroupPath(_ group: CatalogNameGroup, path: [String]) {
        guard !path.isEmpty, path.count <= 4, path.allSatisfy(GroupNames.validLabel) else {
            inform("Check the category name", "Use up to four short category names, separated by /. Each name can contain letters, numbers, spaces, an apostrophe, an ampersand, or a hyphen."); return
        }
        let canonical = directory?.nameGroups.taxonomy.canonical(path) ?? path
        do {
            var updates: [String: Data?] = ["taxonomy.placement.\(group.id)": try JSONEncoder().encode(GroupPlacement(group: group, path: canonical, confidence: 1, status: .classified, origin: "Your correction", manual: true))]
            if personal.has("preferences.organizationPaths"), !organizationPaths.contains(canonical) {
                updates["preferences.organizationPaths"] = try JSONEncoder().encode(organizationPaths + [canonical])
            }
            try personal.write(updates); rebuild()
        } catch { inform("Correction could not be saved", safeError(error)) }
    }
    func retryGroup(_ group: CatalogNameGroup) { remove("taxonomy.placement.\(group.id)"); runAIJobs() }
    func applySuggestions(_ selected: [ChannelSuggestion], includeVariants: Bool) {
        do {
            var changes: [String: Data?] = [:]
            for suggestion in ChannelOrganizer.validate(selected, channels: channels) {
                guard let channel = channelIndex[suggestion.channelID] else { continue }
                let fields = [("category", suggestion.category == .unknown ? "" : suggestion.category.rawValue), ("language", suggestion.language), ("region", suggestion.region)]
                for (field, value) in fields where !value.isEmpty && !flag(channel, "manual.\(field)") {
                    changes[key(channel, field)] = try JSONEncoder().encode(value)
                }
            }
            if includeVariants {
                for candidates in variantGroups {
                    let group = candidates.filter { !personal.value("channel.\($0).manual.variants", default: false) }
                    guard group.count > 1 else { continue }
                    for id in group { changes["channel.\(id).variants"] = try JSONEncoder().encode(group) }
                }
            }
            let mutationID = UUID().uuidString
            let undo = changes.map { UndoChange(key: $0.key, before: personal.raw($0.key), applied: $0.value, appliedMutationID: mutationID) }
            changes["organizer.undo"] = try JSONEncoder().encode(undo)
            try personal.write(changes, mutationID: mutationID); rebuild()
            inform("Lineup updated", "Applied \(undo.count) organization changes. Your manual corrections were preserved. Undo is available in Organizer.")
        } catch { inform("Organization wasn’t saved", error.localizedDescription) }
    }
    func undoOrganization() {
        let changes: [UndoChange] = personal.value("organizer.undo", default: [])
        do {
            personal.reload()
            var updates = PersonalLedger.undo(changes, current: personal.ledger)
            updates.updateValue(nil, forKey: "organizer.undo")
            try personal.write(updates); rebuild()
        } catch { inform("Undo unavailable", error.localizedDescription) }
    }
    func clearHistory() {
        do { try personal.write(Dictionary(uniqueKeysWithValues: personal.keys(prefix: "history.").map { ($0, Optional<Data>.none) })); rebuild() }
        catch { inform("History wasn’t cleared", error.localizedDescription) }
    }
    func removeFromHistory(_ channel: Channel) {
        remove("history.\(channel.id)")
    }
    func inform(_ title: String, _ message: String) { notice = AppNotice(title: title, message: message) }
    func safeError(_ error: Error) -> String {
        if let error = error as? URLError, error.code == .appTransportSecurityRequiresSecureConnection {
            return "This build blocked the provider’s HTTP connection before the login could be checked. Update mySportly, then try again."
        }
        if error is URLError { return "The network request failed. Check your connection and the source address, then try again." }
        if error is DecodingError { return "The source returned data in an unexpected format. Check your provider details." }
        return (error as? LocalizedError)?.errorDescription ?? "The operation couldn’t be completed. Your saved choices were retained."
    }
    func openGuide() {
        #if os(macOS)
        openSection(.guide)
        #else
        selectedTab = .home
        homeDestination = .guide
        #endif
    }

    func route(_ url: URL) {
        guard url.scheme == "mysportly" else { return }
        let values = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let id = values.first { $0.name == "id" }?.value
        switch url.host {
        case "guide": openGuide()
        case "search":
            searchRequest = values.first { $0.name == "query" }?.value ?? ""
            #if os(macOS)
            openSection(.search)
            #else
            selectedTab = .search
            #endif
        case "refresh": selectedTab = .home; Task { await refreshDueSources(force: true) }
        default: break
        }
        if url.host == "play", let id {
            if let channel = channelIndex[id] { play(channel) }
            else { inform("Channel unavailable", "This channel is no longer in the current lineup. Refresh its source or choose another channel.") }
        }
    }
    var refreshSchedule: RefreshSchedule {
        RefreshSchedule(playlist: RefreshFrequency(rawValue: personal.value("preferences.playlistRefresh", default: RefreshFrequency.daily.rawValue)) ?? .daily,
                        guide: RefreshFrequency(rawValue: personal.value("preferences.guideRefresh", default: RefreshFrequency.sixHours.rawValue)) ?? .sixHours)
    }
    func lastRefresh(_ source: TVSource, kind: SourceRefreshKind) -> Date? {
        kind == .playlist ? catalog.refreshed[source.id] : catalog.guideRefreshed[source.id]
    }
    private func attemptKey(_ source: TVSource, _ kind: SourceRefreshKind) -> String { "refreshAttempt.\(source.id).\(kind.rawValue)" }
    private func lastAttempt(_ source: TVSource, _ kind: SourceRefreshKind) -> Date? { UserDefaults.standard.object(forKey: attemptKey(source, kind)) as? Date }
    private func supportsGuide(_ source: TVSource) -> Bool {
        source.kind == .xtream || catalog.guideURLs[source.id] != nil || ((try? KeychainStore.credentials(source.id))?.guideAddress.isEmpty == false)
    }
    func scheduleSourceRefresh() {
        guard !demo else { return }
        let dates = sources.flatMap { source -> [Date] in
            let playlist = refreshSchedule.next(kind: .playlist, success: catalog.refreshed[source.id], attempt: lastAttempt(source, .playlist))
            let guide = supportsGuide(source) ? refreshSchedule.next(kind: .guide, success: catalog.guideRefreshed[source.id], attempt: lastAttempt(source, .guide)) : nil
            return [playlist, guide].compactMap { $0 }
        }
        backgroundRefresh.schedule(at: dates.min())
    }
    @discardableResult func refreshDueSources(force: Bool = false) async -> Bool {
        guard catalogReady, !demo, !refreshBatchRunning, importTask == nil, !Task.isCancelled else { return false }
        refreshBatchRunning = true
        refreshMessage = nil
        defer { refreshBatchRunning = false; scheduleSourceRefresh() }
        var success = true
        for source in sources {
            guard !Task.isCancelled else { return false }
            let due = force ? SourceRefreshKind.playlist : refreshSchedule.due(
                playlistSuccess: catalog.refreshed[source.id], guideSuccess: catalog.guideRefreshed[source.id],
                playlistAttempt: lastAttempt(source, .playlist), guideAttempt: lastAttempt(source, .guide),
                supportsGuide: supportsGuide(source), at: .now)
            guard let kind = due else { continue }
            UserDefaults.standard.set(Date.now, forKey: attemptKey(source, kind))
            if kind == .playlist { UserDefaults.standard.set(Date.now, forKey: attemptKey(source, .guide)) }
            guard importTask == nil, let secrets = try? await catalogWork({ try KeychainStore.credentials(source.id) }, priority: .utility) else {
                if Task.isCancelled { return false }
                refreshMessage = "Connection details are unavailable for one of your sources."; success = false; continue
            }
            guard !Task.isCancelled, importTask == nil else { return false }
            guard sources.contains(source) else { continue }
            connect(source, secrets: secrets, persistConfiguration: false, kind: kind, quiet: !force)
            let result = await withTaskCancellationHandler {
                await importTask?.value ?? false
            } onCancel: {
                Task { @MainActor in self.cancelImport() }
            }
            // Paused in the background: it resumes on return, and the rest follow then.
            if lastImportPaused { return false }
            success = result && success
        }
        if success && !Task.isCancelled { refreshMessage = "Your sources are up to date." }
        return success && !Task.isCancelled
    }

}
