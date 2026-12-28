import Foundation

public struct SportsLeague: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var logo: URL?
    public init(id: String, name: String, logo: URL? = nil) { self.id = id; self.name = name; self.logo = logo }
    public var libraryItem: SportsLibraryItem { SportsLibraryItem(name: name, kind: .league) }
}

public struct SportsTeam: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var leagueID: String
    public var logo: URL?
    /// Other names guide listings use ("Man United"), from the schedule source.
    public var aliases: [String]?
    public init(id: String, name: String, leagueID: String, logo: URL? = nil) {
        self.id = id; self.name = name; self.leagueID = leagueID; self.logo = logo
    }
    public var libraryItem: SportsLibraryItem { SportsLibraryItem(name: name, kind: .team) }
}

public enum SportsGameStatus: String, Codable, Sendable { case scheduled, live, finished, postponed, cancelled, unknown }

public struct SportsGame: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var leagueID: String
    public var homeID: String
    public var awayID: String
    /// Unix seconds, shared with the server; never inferred from the device's calendar year.
    public var timestamp: Double
    public var status: SportsGameStatus
    public var guideEnd: Double?
    /// TV networks carrying it, from the schedule ("CBS", "ESPN2").
    public var networks: [String]?
    public init(id: String, leagueID: String, homeID: String, awayID: String, timestamp: Double, status: SportsGameStatus = .scheduled, guideEnd: Double? = nil) {
        self.id = id; self.leagueID = leagueID; self.homeID = homeID; self.awayID = awayID; self.timestamp = timestamp; self.status = status
        self.guideEnd = guideEnd
    }
    public var start: Date { Date(timeIntervalSince1970: timestamp) }
    public func canWatch(at date: Date) -> Bool {
        (status == .scheduled || status == .live) && date >= start - (guideEnd == nil ? 30 * 60 : 0) && date < min(start + 8 * 3600, guideEnd.map(Date.init(timeIntervalSince1970:)) ?? .distantFuture)
    }
}

public struct SportsCatalog: Codable, Sendable {
    public var version: Int = 1
    public var fetchedAt: Double
    public var leagues: [SportsLeague]
    public var teams: [SportsTeam]
    public var games: [SportsGame]
    public var issues: [String: String]
    public init(fetchedAt: Double = 0, leagues: [SportsLeague] = [], teams: [SportsTeam] = [], games: [SportsGame] = [], issues: [String: String] = [:]) {
        self.fetchedAt = fetchedAt; self.leagues = leagues; self.teams = teams; self.games = games; self.issues = issues
    }
    public func validate() throws {
        guard version == 1, fetchedAt.isFinite, leagues.count <= 100, teams.count <= 10_000, games.count <= 20_000,
              Set(leagues.map(\.id)).count == leagues.count, Set(teams.map(\.id)).count == teams.count,
              Set(games.map(\.id)).count == games.count else { throw SportsDataError.invalidData }
        let leagueIDs = Set(leagues.map(\.id)), teamIDs = Set(teams.map(\.id))
        guard leagues.allSatisfy({ !$0.id.isEmpty && !$0.name.isEmpty }),
              games.allSatisfy({ $0.timestamp.isFinite && ($0.guideEnd == nil || ($0.guideEnd!.isFinite && $0.guideEnd! > $0.timestamp)) && leagueIDs.contains($0.leagueID) && teamIDs.contains($0.homeID) && teamIDs.contains($0.awayID) && $0.homeID != $0.awayID }),
              teams.allSatisfy({ !$0.id.isEmpty && leagueIDs.contains($0.leagueID) && !$0.name.isEmpty }) else { throw SportsDataError.invalidData }
    }
}

public enum SportsDataError: Error, Sendable { case invalidData, unavailable, notConfigured, quota }

/// Small immutable dictionaries keep logos and schedules out of SwiftUI's expensive work.
public struct SportsDataIndex: Sendable {
    public let catalog: SportsCatalog
    public let teams: [String: SportsTeam]
    public let leagues: [String: SportsLeague]
    public let games: [String: SportsGame]
    public let orderedGames: [SportsGame]
    public let choices: [SportsFollowChoice]
    private let logos: [String: URL]
    private let teamLeagues: [String: String]
    private let membership: [String: Set<String>]
    private let leagueTeams: [String: [SportsLibraryItem]]
    public init(_ catalog: SportsCatalog = SportsCatalog()) throws {
        try catalog.validate()
        self.catalog = catalog
        teams = Dictionary(uniqueKeysWithValues: catalog.teams.map { ($0.id, $0) })
        leagues = Dictionary(uniqueKeysWithValues: catalog.leagues.map { ($0.id, $0) })
        games = Dictionary(uniqueKeysWithValues: catalog.games.map { ($0.id, $0) })
        orderedGames = catalog.games.sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        var logos: [String: URL] = [:], membership: [String: Set<String>] = [:], teamLeagues: [String: String] = [:]
        var teamItems: [String: SportsLibraryItem] = [:], leagueItems: [String: SportsLibraryItem] = [:]
        var choices = Dictionary(uniqueKeysWithValues: (SportsFollowCatalog.teams + SportsFollowCatalog.leagues).map { ($0.name, $0) })
        for league in catalog.leagues {
            let item = league.libraryItem
            leagueItems[league.id] = item
            if let logo = league.logo { logos[item.id] = logo }
            choices[item.name] = SportsFollowChoice(name: item.name, kind: .league, league: league.name, aliases: [])
        }
        for team in catalog.teams {
            let item = team.libraryItem
            teamItems[team.id] = item
            teamLeagues[item.id] = leagues[team.leagueID]?.name
            if let logo = team.logo { logos[item.id] = logo }
            let existing = SportsFollowCatalog.choice(named: team.name)
            choices[item.name] = SportsFollowChoice(name: item.name, kind: .team, league: leagues[team.leagueID]?.name ?? "", aliases: existing?.aliases ?? [])
        }
        for game in orderedGames {
            if let home = teamItems[game.homeID] { membership[home.id, default: []].insert(game.id) }
            if let away = teamItems[game.awayID] { membership[away.id, default: []].insert(game.id) }
            if let league = leagueItems[game.leagueID] { membership[league.id, default: []].insert(game.id) }
        }
        self.logos = logos; self.membership = membership; self.teamLeagues = teamLeagues
        self.choices = choices.values.sorted { $0.name < $1.name }
        var leagueTeams: [String: [SportsLibraryItem]] = [:]
        for choice in self.choices where choice.kind == .team && !choice.league.isEmpty {
            let league = SportsLibraryItem(name: choice.league, kind: .league)
            leagueTeams[league.id, default: []].append(SportsLibraryItem(name: choice.name, kind: .team))
        }
        self.leagueTeams = leagueTeams
    }
    public func gameIDs(for item: SportsLibraryItem) -> Set<String> { membership[item.id] ?? [] }
    public func logo(for item: SportsLibraryItem) -> URL? { logos[item.id] }
    public func leagueName(for item: SportsLibraryItem) -> String { teamLeagues[item.id] ?? item.league }
    public func teams(in league: SportsLibraryItem) -> [SportsLibraryItem] { leagueTeams[league.id] ?? [] }
    public func gamesToday(for items: [SportsLibraryItem], at date: Date, calendar: Calendar = .current) -> [SportsGame] {
        guard let day = calendar.dateInterval(of: .day, for: date) else { return [] }
        return schedule(for: items, at: date).filter { game in
            guard game.status == .scheduled || game.status == .live, game.start < day.end else { return false }
            // A guide interval may cross midnight. A past scheduled start alone
            // is not evidence that an event is still live.
            return game.start >= date || (game.canWatch(at: date) && (game.guideEnd != nil || game.status == .live))
        }
    }
    public func schedule(for items: [SportsLibraryItem]?, at date: Date) -> [SportsGame] {
        let ids = items.map { Set($0.flatMap { membership[$0.id] ?? [] }) }
        return orderedGames.filter { game in
            (ids == nil || ids!.contains(game.id)) && game.start >= date - 8 * 3600 && game.start < date + 7 * 86400 && (game.guideEnd ?? .greatestFiniteMagnitude) > date.timeIntervalSince1970 && game.status != .finished && game.status != .cancelled
        }
    }
}

public struct SportsFeedLink: Codable, Hashable, Sendable {
    public var gameID: String
    public var channelID: String
    public var programID: String?
    public var validFrom: Date
    public var validUntil: Date
    public var evidence: String
    public func isValid(at date: Date) -> Bool { date >= validFrom && date < validUntil }
}

/// Index candidate games by team words, then require both participants and time
/// evidence. A network name or league name alone never becomes a game link.
public struct SportsGameMatcher: Sendable {
    private struct Candidate: Sendable {
        let game: SportsGame
        let home: SportsFollowMatcher
        let away: SportsFollowMatcher
    }
    private let candidates: [Candidate]
    private let tokens: [String: Set<Int>]
    private static let clockPattern = try! NSRegularExpression(pattern: #"(?i)\b(\d{1,2})(?::(\d{2})|(?=\s*[ap]m\b))\s*(am|pm)?\b(?:\s*\(?(E[DS]?T|C[DS]?T|M[DS]?T|P[DS]?T|UTC|GMT)\b\)?)?"#)
    private static let clockZones = ["E": "America/New_York", "C": "America/Chicago", "M": "America/Denver", "P": "America/Los_Angeles"]
    private static let datePattern = try! NSRegularExpression(pattern: #"\b(20\d{2})-(\d{1,2})-(\d{1,2})\b|\b(\d{1,2})/(\d{1,2})(?:/(\d{4}))?\b"#)
    public init(index: SportsDataIndex) {
        var candidates: [Candidate] = [], tokens: [String: Set<Int>] = [:]
        for game in index.orderedGames where game.status == .scheduled || game.status == .live {
            guard let home = index.teams[game.homeID], let away = index.teams[game.awayID] else { continue }
            let position = candidates.count
            candidates.append(Candidate(game: game, home: SportsFollowMatcher(team: home),
                                         away: SportsFollowMatcher(team: away)))
            for team in [home, away] {
                let aliases = [team.name] + (team.aliases ?? []) + (SportsFollowCatalog.choice(named: team.name)?.aliases ?? [])
                for word in aliases.flatMap({ SportsFollowMatcher.normalize($0).split(separator: " ").map(String.init) }) where word.count > 2 {
                    tokens[word, default: []].insert(position)
                }
            }
        }
        self.candidates = candidates; self.tokens = tokens
    }
    public func match(title: String, context: String, start: Date, end: Date) -> SportsGame? {
        guard end > start, !Self.isReplayOrStudio(title) else { return nil }
        let possible = matchingParticipants(title: title, context: context).filter {
            abs($0.start.timeIntervalSince(start)) <= 90 * 60 && end > $0.start + 10 * 60
        }.sorted { abs($0.start.timeIntervalSince(start)) < abs($1.start.timeIntervalSince(start)) }
        guard let first = possible.first else { return nil }
        if possible.count > 1, abs(abs(possible[1].start.timeIntervalSince(start)) - abs(first.start.timeIntervalSince(start))) < 30 * 60 { return nil }
        return first
    }
    public func matchChannel(name: String, group: String, refreshed: Date?, at date: Date, timeZone: TimeZone) -> SportsGame? {
        guard !candidates.isEmpty, let refreshed, date.timeIntervalSince(refreshed) >= -300, date.timeIntervalSince(refreshed) < 6 * 3600 else { return nil }
        guard name.contains(":") || name.localizedCaseInsensitiveContains("pm") || name.localizedCaseInsensitiveContains("am") else { return nil }
        let ns = name as NSString
        let clockMatches = Self.clockPattern.matches(in: name, range: NSRange(location: 0, length: ns.length))
        // Most catalogs use prefixes such as "US:". A colon alone is not a
        // clock; reject those before normalizing names or allocating calendars.
        guard !clockMatches.isEmpty, !ListingAvailability.isInactiveChannel(name), !Self.isReplayOrStudio(name) else { return nil }
        // Only explicit labels override the device time zone. A generic
        // provider slot without a clock still cannot identify a broadcast.
        let participants = matchingParticipants(title: name, context: group)
        guard !participants.isEmpty else { return nil }
        let clocks = clockMatches.compactMap { result -> (Int, Calendar)? in
            guard let rawHour = Int(ns.substring(with: result.range(at: 1))) else { return nil }
            let minute = result.range(at: 2).location == NSNotFound ? 0 : (Int(ns.substring(with: result.range(at: 2))) ?? 60)
            guard minute < 60 else { return nil }
            var hour = rawHour
            if result.range(at: 3).location != NSNotFound {
                guard (1...12).contains(hour) else { return nil }
                hour %= 12
                if ns.substring(with: result.range(at: 3)).lowercased() == "pm" { hour += 12 }
            }
            guard hour < 24 else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            if result.range(at: 4).location != NSNotFound {
                let label = ns.substring(with: result.range(at: 4)).uppercased()
                if let name = Self.clockZones[String(label.prefix(1))], let zone = TimeZone(identifier: name) {
                    calendar.timeZone = zone
                } else if let zone = TimeZone(secondsFromGMT: 0) { calendar.timeZone = zone }
            }
            return (hour * 60 + minute, calendar)
        }
        let matches = participants.filter { game in
            guard game.start > date - 8 * 3600 else { return false }
            return clocks.contains { minutes, calendar in
                guard calendar.isDate(game.start, inSameDayAs: date),
                      !Self.hasConflictingDate(name, date: game.start, calendar: calendar) else { return false }
                let components = calendar.dateComponents([.hour, .minute], from: game.start)
                let scheduled = (components.hour ?? 0) * 60 + (components.minute ?? 0)
                return abs(minutes - scheduled) <= 15
            }
        }
        return matches.count == 1 ? matches.first : nil
    }
    private func matchingParticipants(title: String, context: String) -> [SportsGame] {
        let normalized = SportsFollowMatcher.normalize(title)
        let words = normalized.split(separator: " ").map(String.init)
        let ids = Set(words.flatMap { tokens[$0] ?? [] })
        guard !ids.isEmpty else { return [] }
        let evidence = SportsFollowMatcher.normalize(title + " " + context)
        return ids.compactMap { position in
            let candidate = candidates[position]
            // Context is provider evidence only, never the candidate's guessed league.
            guard !candidate.home.matches(normalized: normalized, surroundings: evidence).isEmpty,
                  !candidate.away.matches(normalized: normalized, surroundings: evidence).isEmpty else { return nil }
            return candidate.game
        }
    }
    private static func hasConflictingDate(_ title: String, date: Date, calendar: Calendar) -> Bool {
        let expected = calendar.dateComponents([.year, .month, .day], from: date), ns = title as NSString
        for match in datePattern.matches(in: title, range: NSRange(location: 0, length: ns.length)) {
            func number(_ part: Int) -> Int? {
                let range = match.range(at: part)
                return range.location == NSNotFound ? nil : Int(ns.substring(with: range))
            }
            let iso = number(1) != nil
            if let year = number(iso ? 1 : 6), year != expected.year { return true }
            if number(iso ? 2 : 4) != expected.month || number(iso ? 3 : 5) != expected.day { return true }
        }
        return false
    }
    static func isReplayOrStudio(_ text: String) -> Bool {
        let value = SportsFollowMatcher.normalize(text)
        return [" replay ", " highlights ", " classic ", " pregame ", " pre game ", " postgame ", " post game ", " preview "].contains(where: value.contains)
    }
}

/// A schedule can have two games between the same teams on the same day.
/// Keep both, and attach each broadcast to its nearest unambiguous start.
struct SportsBroadcastSchedule {
    let games: [String: SportsGame]
    private let byPair: [String: [SportsGame]]

    init(_ scheduled: [SportsGame], at date: Date) {
        let nearby = scheduled.filter { $0.start > date - 8 * 3600 && $0.start < date + 7 * 86400 }
        games = Dictionary(uniqueKeysWithValues: nearby.map { ($0.id, $0) })
        byPair = Dictionary(grouping: nearby) { [$0.homeID, $0.awayID].sorted().joined(separator: "|") }
    }

    func match(pair: String, program: GuideProgram) -> SportsGame? {
        guard let games = byPair[pair] else { return nil }
        var best: SportsGame?, nearest = TimeInterval.infinity, second = TimeInterval.infinity
        for game in games {
            let delta = abs(game.start.timeIntervalSince(program.start))
            // A channel's early preview may have ended before kickoff. Attaching
            // that interval would invalidate the entire sports directory.
            guard delta <= 3 * 3600, program.end > game.start else { continue }
            if delta < nearest {
                second = nearest
                best = game
                nearest = delta
            } else { second = min(second, delta) }
        }
        guard let best, second - nearest >= 15 * 60 else { return nil }
        return best
    }
}

extension SportsGame {
    /// Without a schedule, staggered starts on different networks are one
    /// broadcast only if their windows substantially overlap. Compare against
    /// the first start, so a chain of reruns cannot swallow a doubleheader.
    func overlapsBroadcast(_ program: GuideProgram) -> Bool {
        guard let guideEnd else { return false }
        let end = Date(timeIntervalSince1970: guideEnd)
        let delta = program.start.timeIntervalSince(start)
        let overlap = min(end, program.end).timeIntervalSince(program.start)
        guard delta >= 0, delta <= 90 * 60, overlap > 0 else { return false }
        let shorter = min(end.timeIntervalSince(start), program.end.timeIntervalSince(program.start))
        return delta <= 15 * 60 || (overlap >= 30 * 60 && overlap >= shorter / 2)
    }
}
