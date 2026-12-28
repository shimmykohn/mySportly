import Foundation
import UIKit

/// The catalog jobs that use the user's OpenAI key, run quietly and side by
/// side in one queue of requests: games in the guide (Decisions API), the
/// channel pass with GPT-6 Luna (names, categories, copies, numbered sets)
/// and the title pass (titles, genres, copies). Only unanswered items are
/// sent, a bounded number per run. Continue only when a queue was actually
/// truncated. Runs start at launch, when the catalog,
/// movies, regions, languages or categories change, and on return to the
/// app at most every half hour, never for personal edits like favorites.
/// Tokens are added up into an estimated cost.
extension AppStore {
    static let aiLimits = (listings: 1_000, rows: 6_000)
    /// Coming back to the app looks again at most this often, unless the
    /// catalog changed or a run was paused.
    static let aiForegroundInterval: TimeInterval = 30 * 60
    /// Limit consecutive batches of a large catalog, stopping if a batch
    /// makes no progress. Network failures wait for the next scheduled run.
    static let aiMaxContinuations = 10

    /// One request in a run's queue, and what it brought back.
    private enum AIWork: Sendable { case games([GameListing]), channels([PassRow]), titles([PassRow]) }
    private enum AIAnswer: Sendable {
        case games([String: DetectedGame])
        case channels([String: PassAnswer], changed: Set<String>)
        case titles([String: PassAnswer], changed: Set<String>)
    }

    /// What the jobs read. When it's unchanged a new run would find nothing
    /// to send, so favorites, hiding, follows and other personal edits don't
    /// start one; a refresh, new movies, other regions or languages, or new
    /// categories do.
    var aiInputs: Int {
        var hasher = Hasher()
        for (id, date) in catalog.refreshed.sorted(by: { $0.key.uuidString < $1.key.uuidString }) { hasher.combine(id); hasher.combine(date) }
        for (id, date) in catalog.guideRefreshed.sorted(by: { $0.key.uuidString < $1.key.uuidString }) { hasher.combine(id); hasher.combine(date) }
        hasher.combine(catalog.channels.count)
        hasher.combine(vod.catalogRevision)
        hasher.combine(vodLanguages)
        hasher.combine(reviewsFullCatalog)
        hasher.combine(languages); hasher.combine(regions)
        hasher.combine(personal.value("preferences.includeUnknownLanguage", default: true))
        hasher.combine(personal.has("preferences.organizationPaths") ? organizationPaths : [])
        return hasher.finalize()
    }

    /// Sorts, names and links the lineup with the user's OpenAI key, quietly:
    /// now, or right after the run that's going. Only the preferred audience
    /// is sent and answered items are never resent; placements are saved as
    /// `taxonomy.placement.*` and sync like other personal choices. `shown`:
    /// the user asked (Check Now, a new key), so it says so at once.
    func runAIJobs(shown: Bool = false) {
        guard catalogReady, !demo, openAI.configured, !openAI.blocked, queryIndex != nil else { return }
        if playback.channel != nil { aiPaused = true; return }
        if aiJobsTask != nil {
            if aiCoveredInputs != aiInputs || shown { aiRunAgain = true }
            return
        }
        // The source list can already have changed while the previous query
        // index is still on screen. Let the new catalog trigger the check.
        guard !preparingCatalog else { aiCoveredInputs = nil; return }
        aiContinuations = 0
        startAIRun(shown: shown)
    }

    func resetAIRun() {
        aiJobsTask?.cancel()
        aiCoveredInputs = nil; aiPaused = false; aiRunAgain = false
    }

    /// A scope change immediately stops scheduling work for the old audience.
    func restartAIForPreferences() {
        resetAIRun()
        runAIJobs()
    }

    /// After a rebuild: only when what the jobs read changed since the last run.
    func runAIJobsIfInputsChanged() {
        guard aiInputs != aiCoveredInputs else { return }
        runAIJobs()
    }

    /// Back in the app: a paused run, a changed catalog, or half an hour since
    /// the last run (new listings in the guide, requests that failed).
    func runAIJobsOnForeground() {
        let due = aiLastRunStarted.map { Date.now.timeIntervalSince($0) >= Self.aiForegroundInterval } ?? true
        if aiPaused || due || aiInputs != aiCoveredInputs { runAIJobs() }
    }

    private func startAIRun(shown: Bool) {
        guard catalogReady, !demo, openAI.configured, !openAI.blocked, let query = queryIndex else { aiPaused = false; return }
        guard playback.channel == nil else { aiPaused = true; return }
        let channels = channels, reference = sportsData.reference, date = clock, start = aiResults
        let catalogCache = self.cache, titleInputs = vod.titleInputs, scope = vodLanguages
        let groups = directory?.nameGroups, directory = directory, audience = organizationAudience
        let expanded = reviewsFullCatalog
        let customPaths = personal.has("preferences.organizationPaths") ? organizationPaths : nil
        let version = openAI.generation, revision = guideRevision
        let limits = Self.aiLimits
        aiCoveredInputs = aiInputs; aiLastRunStarted = .now
        aiPaused = false; aiLeftScreen = UIApplication.shared.applicationState == .background
        aiRunning = true
        if shown { aiActivity = "Checking…" }
        backgroundTime.begin("ai")
        aiJobsTask = Task { [weak self] in
            var results = start
            results.startPass(CatalogPass.version)
            let before = (names: results.namesAsked.count, titles: results.vodNamesAsked?.count ?? 0, games: results.games.count)
            var tidied = 0, titlesTidied = 0, combined = 0, sorted = 0, usage = TokenUsage()
            var channelAnswers: [String: PassAnswer] = [:], titleRows: [PassRow] = [], titleAnswers: [String: PassAnswer] = [:]
            var candidates: [MergeCandidate] = [], failure: Error?
            var pending: [CatalogNameGroup] = [], categories: [[String]] = [], vodTitles = Set<String>()
            var gathered = false, requests = 0, networkFailures = 0, completed = 0
            var deferred = false, hasMore = false
            do {
                guard let key = await self?.openAI.activeKey() else { throw CancellationError() }
                let answers = results
                let plan = try await catalogWork({
                    let categories = CatalogPass.categoryPaths(customPaths.map { GroupTaxonomy(paths: $0) } ?? groups?.taxonomy ?? GroupTaxonomy())
                    let pending = (groups?.pending(in: audience) ?? []).filter { expanded || $0.localPath.isEmpty }
                    let ids = Set(pending.map(\.id))
                    let listings = try query.unresolvedGameListings(reference: reference, at: date,
                                                                  known: Set(answers.games.keys), audience: audience)
                    try Task.checkCancellation()
                    let found = FeedMerging.candidatePlan(channels, strict: FeedMerging.strictGroups(channels))
                    try Task.checkCancellation()
                    let hidden = directory?.hiddenIDs ?? []
                    func eligible(_ channel: Channel) -> Bool {
                        guard !hidden.contains(channel.id), let id = groups?.channelGroup[channel.id], let group = groups?.byID[id],
                              audience.includes(language: group.language, region: group.region) else { return false }
                        return CatalogPass.maySend(channel.name) && CatalogPass.maySend(channel.group)
                    }
                    let uncertain = Set(found.pairs.lazy.filter {
                        answers.merges[$0.key] == nil && eligible($0.anchor) && eligible($0.other)
                    }.flatMap { [$0.anchor.id, $0.other.id] })
                    let channelPlan = groups.map {
                        CatalogPass.channelPlan(channels, groups: $0, audience: audience, asked: answers.namesAsked,
                            pendingGroups: ids, limit: limits.rows, ambiguousFeeds: expanded ? nil : uncertain,
                            hidden: hidden, clusters: found.clusters)
                    } ?? (rows: [], hasMore: false)
                    try Task.checkCancellation()
                    var movies: [String] = [], shows: [String] = [], all = Set<String>()
                    for catalog in titleInputs.catalogs.values {
                        try Task.checkCancellation()
                        for movie in catalog.movies {
                            all.insert(movie.rawTitle)
                            if scope.includes(titleInputs.languages[movie.id] ?? "") { movies.append(movie.rawTitle) }
                        }
                        for show in catalog.series {
                            all.insert(show.rawTitle)
                            if scope.includes(titleInputs.languages[show.id] ?? "") { shows.append(show.rawTitle) }
                        }
                    }
                    let rows = CatalogPass.titleRows(movies: movies, shows: shows, asked: answers.vodNamesAsked ?? [],
                                                     limit: limits.rows + 1, assisted: !expanded)
                    let more = listings.count > limits.listings || channelPlan.hasMore || rows.count > limits.rows
                    return (listings: Array(listings.prefix(limits.listings)), channels: channelPlan.rows,
                            titles: Array(rows.prefix(limits.rows)), pairs: found.pairs,
                            pending: pending, categories: categories, allTitles: all, hasMore: more)
                }, priority: .utility)
                try Task.checkCancellation()
                let listings = plan.listings, channelRows = plan.channels, rows = plan.titles
                gathered = true
                hasMore = plan.hasMore
                pending = plan.pending; categories = plan.categories; vodTitles = plan.allTitles
                titleRows = rows; candidates = plan.pairs
                let paths = plan.categories
                // Unresolved sports listings have priority over catalog housekeeping.
                let work = listings.chunked(Decisions.maxQuestions / 2).map(AIWork.games)
                    + CatalogPass.chunks(channelRows).map(AIWork.channels) + CatalogPass.chunks(rows).map(AIWork.titles)
                requests = work.count
                let client = CatalogPassClient(key: key), decisions = DecisionsClient(key: key)
                var named = Set<String>(), done = 0
                if results.vodNames == nil { results.vodNames = [:] }
                if results.vodNamesAsked == nil { results.vodNamesAsked = [] }
                if results.vodGenres == nil { results.vodGenres = [:] }
                if results.families == nil { results.families = [:] }
                // Home's pill appears only when there's something to send.
                @MainActor func progress() {
                    guard !work.isEmpty else { return }
                    self?.aiActivity = "\(min(done + 1, work.count)) of \(work.count) requests"
                    self?.aiFraction = Double(done) / Double(work.count)
                }
                progress()
                networkFailures = try await Self.inParallel(work, shouldContinue: {
                    // Finish in-flight requests. A refresh or edit must not
                    // send the next batch from a superseded lineup.
                    guard let self else { return false }
                    if self.playback.channel != nil || self.preparingCatalog || self.guideRevision != revision {
                        deferred = true
                    }
                    return !deferred
                }, spent: { usage += $0 }) { (item: AIWork) async throws -> (AIAnswer, TokenUsage) in
                    switch item {
                    case .games(let batch):
                        let reply = try await decisions.answersAndUsage(input: GameDetection.input, questions: GameDetection.questions(batch, leagues: reference.leagues))
                        return (AIAnswer.games(GameDetection.resolve(reply.answers, listings: batch, teams: reference.teams)), reply.usage)
                    case .channels(let chunk):
                        let reply = try await client.answer(.channels, rows: chunk, categories: paths)
                        var changed = Set<String>()
                        for row in chunk {
                            if let name = reply.answers[row.key]?.name, name != NameCleaning.local(row.name) { changed.insert(row.key) }
                        }
                        return (AIAnswer.channels(reply.answers, changed: changed), reply.usage)
                    case .titles(let chunk):
                        let reply = try await client.answer(.titles, rows: chunk)
                        var answers = reply.answers, changed = Set<String>()
                        for row in chunk {
                            guard let name = answers[row.key]?.name else { continue }
                            let title = VODTitle.clean(name).title
                            if title != VODTitle.clean(row.name).title { changed.insert(row.key) }
                            answers[row.key]?.name = title
                        }
                        return (AIAnswer.titles(answers, changed: changed), reply.usage)
                    }
                } receive: { (index: Int, answer: AIAnswer) in
                    switch (work[index], answer) {
                    case (_, .games(let found)):
                        results.games.merge(found) { _, new in new }
                    case (.channels(let chunk), .channels(let answers, let changed)):
                        channelAnswers.merge(answers) { _, new in new }
                        for row in chunk {
                            guard let answer = answers[row.key] else { continue }
                            results.namesAsked.insert(row.name)
                            // A name in several folders keeps its first answer.
                            guard named.insert(row.name).inserted else { continue }
                            results.families?[row.name] = answer.family
                            if let name = answer.name {
                                if changed.contains(row.key), results.names[row.name] != name { tidied += 1 }
                                results.names[row.name] = name
                            }
                        }
                    case (.titles(let chunk), .titles(let answers, let changed)):
                        titleAnswers.merge(answers) { _, new in new }
                        for row in chunk {
                            guard let answer = answers[row.key] else { continue }
                            results.vodNamesAsked?.insert(row.name)
                            results.vodGenres?[row.name] = answer.genre
                            if let title = answer.name {
                                if changed.contains(row.key), results.vodNames?[row.name] != title { titlesTidied += 1 }
                                results.vodNames?[row.name] = title
                            }
                        }
                    default: break
                    }
                    done += 1
                    progress()
                    completed = done
                    if done.isMultiple(of: 12), done < work.count {
                        // A durable checkpoint, without rebuilding screens and shelves.
                        var checkpoint = results
                        checkpoint.usage = (start.usage ?? TokenUsage()) + usage
                        checkpoint.lastRunUsage = usage
                        try? await catalogCache.saveAIResults(checkpoint)
                    }
                }
            } catch { failure = error }
            // Finish completed answers even on cancellation, off the UI thread.
            let received = results, pairs = candidates, unsorted = pending, paths = categories
            let answers = channelAnswers, titles = titleAnswers, rows = titleRows, rawTitles = vodTitles
            let hasCatalog = gathered
            let final = await Task.detached(priority: .utility) {
                var output = received, joined = 0
                var placements: [GroupPlacement] = []
                if !answers.isEmpty {
                    for (key, answer) in CatalogPass.mergeAnswers(pairs, answers: answers) where output.merges[key] == nil {
                        output.merges[key] = answer
                        if answer.same { joined += 1 }
                    }
                    let byChannel = CatalogPass.channelCategories(channels, answers: answers)
                    placements = CatalogPass.placements(unsorted, categories: paths, channelCategory: byChannel)
                }
                if !titles.isEmpty {
                    var copies = output.vodCopies ?? [:]
                    for key in titles.keys { copies[key] = nil }
                    copies.merge(CatalogPass.titleCopies(rows, answers: titles)) { _, new in new }
                    output.vodCopies = copies
                }
                if hasCatalog { output.prune(at: .now, channels: channels, candidates: pairs) }
                output.pruneVOD(rawTitles: rawTitles)
                return (output, joined, placements)
            }.value
            results = final.0; combined = final.1
            sorted = await self?.savePlacements(final.2) ?? 0
            let progressed = results.namesAsked.count > before.names || (results.vodNamesAsked?.count ?? 0) > before.titles
                || results.games.count > before.games || sorted > 0
            if failure == nil, requests > 0, completed == 0, !deferred { failure = DecisionsFailure.unavailable }
            results.usage = (results.usage ?? TokenUsage()) + usage
            if usage.requests > 0 { results.lastRunUsage = usage }
            if failure == nil, !deferred { results.lastRun = Date.now.timeIntervalSince1970 }
            await self?.applyAIResults(results, cache: catalogCache, placementsChanged: sorted > 0)
            // Accepted group placements can themselves rebuild the lineup.
            // A continuation must see the published groups before planning.
            if self?.preparingCatalog == true { await self?.waitForCatalog() }
            guard let self else { return }
            if version == self.openAI.generation, !Task.isCancelled {
                if let failure { self.openAI.report(failure) } else if completed > 0 { self.openAI.succeeded() }
            }
            // Stopped by iOS, or its requests failed while the app was away:
            // it resumes when the app is back.
            let paused = self.aiPaused || deferred || (self.aiLeftScreen && networkFailures > 0)
            if !paused && !Task.isCancelled {
                let games = max(0, results.detectedGames.count - start.detectedGames.count)
                self.showAISummary(AppStore.aiSummaryText(names: tidied, titles: titlesTidied, feeds: combined, groups: sorted, games: games,
                                                          cost: usage.requests > 0 ? usage.dollars : nil))
            }
            self.aiJobsTask = nil; self.aiActivity = nil; self.aiFraction = nil; self.aiRunning = false
            self.backgroundTime.end("ai")
            if paused && self.openAI.configured {
                self.aiPaused = true
                if self.playback.channel == nil, UIApplication.shared.applicationState == .active { self.runAIJobs() }
            } else if self.aiRunAgain {
                self.aiRunAgain = false; self.aiContinuations = 0
                self.startAIRun(shown: false)
            } else if !Task.isCancelled, failure == nil, hasMore, completed == requests, progressed,
                      self.aiContinuations < Self.aiMaxContinuations {
                // A full batch finished and more eligible items were left over.
                self.aiContinuations += 1
                self.startAIRun(shown: false)
            }
        }
    }

    /// Runs requests `CatalogPass.parallel` at a time and hands each answer
    /// back as it arrives, with the tokens every request used. A request
    /// whose answer stays unusable is skipped, so its items wait for the next
    /// run; key and quota failures stop the run. Returns how many requests
    /// the network dropped.
    private static func inParallel<Input: Sendable, Output: Sendable>(
        _ inputs: [Input], width: Int = CatalogPass.parallel, shouldContinue: () -> Bool, spent: (TokenUsage) -> Void,
        _ work: @escaping @Sendable (Input) async throws -> (Output, TokenUsage),
        receive: (Int, Output) async -> Void
    ) async throws -> Int {
        try await withThrowingTaskGroup(of: (Int, Output?, TokenUsage, Bool).self) { group in
            var next = 0, dropped = 0
            func start() {
                let index = next, input = inputs[index]
                next += 1
                group.addTask {
                    do { let (output, usage) = try await work(input); return (index, output, usage, false) }
                    catch let failure as PassFailure { return (index, nil, failure.usage, false) }
                    // One slow or failed request leaves its items for the next run;
                    // only key and quota problems stop the others.
                    catch DecisionsFailure.invalidResponse { return (index, nil, TokenUsage(requests: 1), false) }
                    catch DecisionsFailure.unavailable { return (index, nil, TokenUsage(), false) }
                    catch is URLError { return (index, nil, TokenUsage(), true) }
                }
            }
            try Task.checkCancellation()
            while next < min(width, inputs.count), shouldContinue() { start() }
            while let (index, output, usage, network) = try await group.next() {
                try Task.checkCancellation()
                spent(usage)
                if network { dropped += 1 }
                if let output { await receive(index, output) }
                if next < inputs.count, !Task.isCancelled, shouldContinue() { start() }
            }
            return dropped
        }
    }

    /// "AI tidied 1,240 names · combined 85 feeds", or nil when nothing changed.
    static func aiSummaryText(names: Int, titles: Int, feeds: Int, groups: Int, games: Int, cost: Double? = nil) -> String? {
        let parts = [(groups, "sorted %@ groups"), (names, "tidied %@ channel names"), (feeds, "combined %@ duplicate feeds"),
                     (titles, "tidied %@ titles"), (games, "found %@ games")]
            .filter { $0.0 > 0 }.map { String(format: $0.1, $0.0.formatted()) }
        guard !parts.isEmpty else { return nil }
        return (parts + [cost.map { "cost about \($0.dollarText)" }].compactMap { $0 }).joined(separator: " · ")
    }

    /// Shows what a run changed on Home for a few seconds.
    func showAISummary(_ text: String?) {
        guard let text else { return }
        aiSummary = text
        Task {
            try? await Task.sleep(for: .seconds(6))
            if aiSummary == text { aiSummary = nil }
        }
    }

    /// Saves new group placements and returns how many. A group that changed
    /// meanwhile, or a manual correction or current decision, wins.
    private func savePlacements(_ placements: [GroupPlacement]) async -> Int {
        guard !placements.isEmpty, let groups = directory?.nameGroups else { return 0 }
        let existingValues = personal.snapshotValues()
        let candidates = await Task.detached(priority: .utility) {
            let decoder = JSONDecoder(), encoder = JSONEncoder()
            var updates: [String: Data] = [:]
            for placement in placements {
                guard let current = groups.byID[placement.id], current.fingerprint == placement.fingerprint else { continue }
                let key = "taxonomy.placement.\(placement.id)"
                if let saved = existingValues[key], let previous = try? decoder.decode(GroupPlacement.self, from: saved),
                   previous.isReusable(for: current) { continue }
                updates[key] = try? encoder.encode(placement)
            }
            return updates
        }.value
        // A manual action during encoding has priority over an older reply.
        var updates: [String: Data?] = [:]
        for placement in placements {
            let key = "taxonomy.placement.\(placement.id)"
            guard let data = candidates[key], personal.raw(key) == existingValues[key],
                  directory?.nameGroups.byID[placement.id]?.fingerprint == placement.fingerprint else { continue }
            updates[key] = data
        }
        guard !updates.isEmpty else { return 0 }
        do { try await personal.writeBatch(updates); return updates.count }
        catch { openAI.report(error); return 0 }
    }

    /// Saves new answers and refreshes only what they change.
    func applyAIResults(_ results: AIResults, cache: CatalogCache, placementsChanged: Bool = false) async {
        let previous = aiResults
        let changed = await Task.detached(priority: .utility) {
            (any: results != previous, names: results.names != previous.names, vod: results.vod != previous.vod,
             merges: results.merges != previous.merges && results.mergedPairs != previous.mergedPairs,
             games: results.games != previous.games && results.detectedGames != previous.detectedGames)
        }.value
        if changed.any {
            aiResults = results
            if changed.names { resetDisplayNames() }
            try? await cache.saveAIResults(results)
        }
        if changed.merges || placementsChanged { rebuild(force: true) }
        else if changed.games { matchSportsGames(force: true) }
        if changed.vod { await vod.apply(results.vod) }
    }
}

extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
