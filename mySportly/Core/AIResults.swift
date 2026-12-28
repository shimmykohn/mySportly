import Foundation

/// Answers from the AI jobs. Derived from the provider catalog, so they stay on
/// this device (sealed with the catalog cache) and never sync.
public struct MergeAnswer: Codable, Hashable, Sendable {
    public var same: Bool
    public var ids: [String]
    public init(same: Bool, ids: [String]) { self.same = same; self.ids = ids }
}

public struct AIResults: Codable, Equatable, Sendable {
    public var version = 1
    /// Pair key → the model's answer about two feeds.
    public var merges: [String: MergeAnswer] = [:]
    /// Listing key → teams (empty: not a game).
    public var games: [String: DetectedGame] = [:]
    /// Raw name → model-cleaned name.
    public var names: [String: String] = [:]
    /// Raw names the model already saw (kept or rejected), so they aren't resent.
    public var namesAsked: Set<String> = []
    /// Movie and show titles: raw → model-cleaned, and those already sent.
    /// Optional so files saved before movies and shows still decode.
    public var vodNames: [String: String]?
    /// Raw channel name → the numbered set it belongs to ("NFL" for "NFL 07").
    public var families: [String: String]?
    /// Raw movie or show title → its genre, and → the title that stands for
    /// its copies (other qualities and languages).
    public var vodGenres: [String: String]?
    public var vodCopies: [String: String]?
    /// The `CatalogPass.titleVersion` titles were last asked with.
    public var titlePassVersion: Int?
    /// Tokens and estimated cost on this device: all runs, and the last one.
    public var usage: TokenUsage?
    public var lastRunUsage: TokenUsage?
    public var vodNamesAsked: Set<String>?
    /// When the last run finished (seconds since 1970). Nil before the first run.
    public var lastRun: Double?
    /// The `CatalogPass.version` the names were last asked with. Nil: an
    /// earlier model, so everything is asked again once.
    public var passVersion: Int?
    public init() {}

    /// Forgets which names were asked under an older pass, keeping its
    /// answers on screen until the new ones arrive.
    public mutating func startPass(_ version: Int, titles titleVersion: Int = CatalogPass.titleVersion) {
        if passVersion != version { namesAsked = []; passVersion = version }
        if titlePassVersion != titleVersion { vodNamesAsked = []; titlePassVersion = titleVersion }
    }

    /// What the AI decided for movies and shows, for the Watch catalog.
    public var vod: VODDecisions { VODDecisions(titles: vodNames ?? [:], genres: vodGenres ?? [:], copies: vodCopies ?? [:]) }

    /// What the jobs found, for Settings → OpenAI.
    public var summary: AIActivitySummary {
        AIActivitySummary(gamesFound: games.values.count { !$0.teams.isEmpty }, listingsChecked: games.count,
                          feedsCombined: merges.values.count { $0.same }, pairsChecked: merges.count,
                          namesTidied: names.filter { $0.key != $0.value }.count + (vodNames ?? [:]).count,
                          namesChecked: namesAsked.count + (vodNamesAsked ?? []).count,
                          lastRun: lastRun.map(Date.init(timeIntervalSince1970:)))
    }

    public var detectedGames: [String: [String]] { games.filter { !$0.value.teams.isEmpty }.mapValues(\.teams) }
    public var mergedPairs: [[String]] { merges.values.filter(\.same).map(\.ids).sorted { $0.joined() < $1.joined() } }

    /// Drops games that ended and answers about channels no longer in the catalog.
    public mutating func prune(at date: Date, channels: [Channel], candidates: [MergeCandidate]) {
        games = games.filter { $0.value.expires > date.timeIntervalSince1970 }
        let pairs = Set(candidates.map(\.key))
        merges = merges.filter { pairs.contains($0.key) }
        let raw = Set(channels.map(\.name))
        names = names.filter { raw.contains($0.key) }
        families = families?.filter { raw.contains($0.key) }
        namesAsked = namesAsked.intersection(raw)
    }

    /// Keeps title answers only for movies and shows still offered. Skipped
    /// while the catalog isn't loaded, so answers survive launches.
    public mutating func pruneVOD(rawTitles: Set<String>) {
        guard !rawTitles.isEmpty else { return }
        vodNames = vodNames?.filter { rawTitles.contains($0.key) }
        vodGenres = vodGenres?.filter { rawTitles.contains($0.key) }
        vodCopies = vodCopies?.filter { rawTitles.contains($0.key) && rawTitles.contains($0.value) }
        vodNamesAsked = vodNamesAsked?.intersection(rawTitles)
    }

    /// Names the model changed beyond what local rules do, as (provider
    /// name, shown name), for Settings to show what AI did.
    public func examples(limit: Int = 6) -> [(before: String, after: String)] {
        guard limit > 0 else { return [] }
        var examples: [(before: String, after: String)] = []
        for raw in names.keys.sorted() {
            guard let after = names[raw], raw != after, after != NameCleaning.local(raw) else { continue }
            examples.append((raw, after))
            if examples.count == limit { return examples }
        }
        for raw in (vodNames ?? [:]).keys.sorted() {
            guard let after = vodNames?[raw], names[raw] == nil, after != VODTitle.clean(raw).title else { continue }
            examples.append((raw, after))
            if examples.count == limit { break }
        }
        return examples
    }

    /// The display name: the model's answer, else local rules.
    public func displayName(_ raw: String) -> String { names[raw] ?? NameCleaning.local(raw) }

    /// `channel.<id>.variants` values for `PreparedCatalog`. Callers merge the
    /// user's own overrides on top, so a manual split always wins.
    public static func variantOverrides(_ groups: [[String]]) -> [String: Data] {
        let encoder = JSONEncoder()
        var result: [String: Data] = [:]
        for group in groups {
            guard let data = try? encoder.encode(group) else { continue }
            for id in group { result["channel.\(id).variants"] = data }
        }
        return result
    }
}

public struct AIActivitySummary: Equatable, Sendable {
    public var gamesFound: Int, listingsChecked: Int
    public var feedsCombined: Int, pairsChecked: Int
    public var namesTidied: Int, namesChecked: Int
    public var lastRun: Date?
}

/// Titles, genres and copies for movies and shows, keyed by raw title.
public struct VODDecisions: Equatable, Sendable {
    public var titles: [String: String] = [:]
    public var genres: [String: String] = [:]
    public var copies: [String: String] = [:]
    public init(titles: [String: String] = [:], genres: [String: String] = [:], copies: [String: String] = [:]) {
        self.titles = titles; self.genres = genres; self.copies = copies
    }
}
