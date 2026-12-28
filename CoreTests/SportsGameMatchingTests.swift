import Foundation
import Testing
@testable import SportlyCore

struct SportsGameMatchingTests {
    private let source = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func index(extra: [SportsGame] = []) throws -> SportsDataIndex {
        try SportsDataIndex(SportsCatalog(fetchedAt: start.timeIntervalSince1970,
            leagues: [.init(id: "nfl", name: "NFL"), .init(id: "mlb", name: "MLB")],
            teams: [.init(id: "dal", name: "Dallas Cowboys", leagueID: "nfl"), .init(id: "gb", name: "Green Bay Packers", leagueID: "nfl"),
                    .init(id: "nyg", name: "New York Giants", leagueID: "nfl"), .init(id: "az", name: "Arizona Cardinals", leagueID: "nfl")],
            games: [.init(id: "game", leagueID: "nfl", homeID: "gb", awayID: "dal", timestamp: start.timeIntervalSince1970),
                    .init(id: "ambiguous", leagueID: "nfl", homeID: "nyg", awayID: "az", timestamp: start.timeIntervalSince1970)] + extra))
    }
    @Test func requiresOpponentsAndTimeAndRejectsStudioShows() throws {
        let matcher = SportsGameMatcher(index: try index())
        #expect(matcher.match(title: "Cowboys at Packers", context: "NFL", start: start, end: start + 3 * 3600)?.id == "game")
        #expect(matcher.match(title: "Dallas Cowboys", context: "NFL", start: start, end: start + 3 * 3600) == nil)
        #expect(matcher.match(title: "Cowboys at Packers", context: "NFL", start: start - 86400, end: start - 80000) == nil)
        #expect(matcher.match(title: "Cowboys at Packers Highlights", context: "NFL", start: start, end: start + 3600) == nil)
        #expect(matcher.match(title: "Giants vs Cardinals", context: "MLB", start: start, end: start + 3 * 3600) == nil)
        #expect(matcher.match(title: "Giants vs Cardinals", context: "NFL", start: start, end: start + 3 * 3600)?.id == "ambiguous")
    }
    @Test func ambiguousDoubleheaderDoesNotGuess() throws {
        let other = SportsGame(id: "second", leagueID: "nfl", homeID: "gb", awayID: "dal", timestamp: start.timeIntervalSince1970 + 20 * 60)
        let matcher = SportsGameMatcher(index: try index(extra: [other]))
        #expect(matcher.match(title: "Cowboys at Packers", context: "NFL", start: start + 10 * 60, end: start + 3 * 3600) == nil)
    }
    @Test func nameOnlyNeedsFreshCatalogAndExactTime() throws {
        let matcher = SportsGameMatcher(index: try index())
        let zone = TimeZone(secondsFromGMT: 0)!
        let formatter = DateFormatter(); formatter.timeZone = zone; formatter.dateFormat = "HH:mm"
        let name = "NFL | Cowboys at Packers \(formatter.string(from: start))"
        #expect(matcher.matchChannel(name: name, group: "NFL", refreshed: start, at: start, timeZone: zone)?.id == "game")
        #expect(matcher.matchChannel(name: name, group: "NFL", refreshed: start - 7 * 3600, at: start, timeZone: zone) == nil)
        #expect(matcher.matchChannel(name: "Cowboys at Packers", group: "NFL", refreshed: start, at: start, timeZone: zone) == nil)
        #expect(matcher.matchChannel(name: name, group: "NFL", refreshed: start + 86400, at: start + 86400, timeZone: zone) == nil)
    }
    @Test func groupsQualityFeedsWithCorrectedGuideTimeAndExpiresLinks() throws {
        let channels = [Channel(id: "hd", sourceID: source, name: "NFL HD", guideID: "nfl"), Channel(id: "sd", sourceID: source, name: "NFL SD", guideID: "nfl")]
        let program = GuideProgram(id: "p", sourceID: source, guideID: "nfl", title: "Cowboys at Packers", start: start - 3 * 3600, end: start, categories: ["NFL"])
        let overrides = ["channel.hd.guideOffset": try JSONEncoder().encode(180), "channel.sd.guideOffset": try JSONEncoder().encode(180)]
        let query = try CatalogQueryIndex(channels: channels, programs: [program], overrides: overrides)
        let links = try query.gameFeeds(index: index(), refreshed: [source: start], at: start)
        #expect(Set(links["game", default: []].map(\.channelID)) == ["hd", "sd"])
        #expect(links["game"]?.first?.isValid(at: start + 600) == true)
        #expect(links["game"]?.first?.isValid(at: start + 4 * 3600) == false)
    }
    @Test func conflictingEPGWinsOverChannelName() throws {
        let zone = TimeZone(secondsFromGMT: 0)!
        let formatter = DateFormatter(); formatter.timeZone = zone; formatter.dateFormat = "HH:mm"
        let channel = Channel(id: "reused", sourceID: source, name: "Cowboys at Packers \(formatter.string(from: start))", group: "NFL", guideID: "slot")
        let program = GuideProgram(id: "p", sourceID: source, guideID: "slot", title: "Sports News", start: start - 600, end: start + 3600)
        let query = try CatalogQueryIndex(channels: [channel], programs: [program])
        #expect(try query.gameFeeds(index: index(), refreshed: [source: start], at: start, timeZone: zone).isEmpty)
    }
    @Test func libraryIDsSurviveProviderIdentityAndEmptySchedules() throws {
        let data = try index()
        let item = SportsLibraryItem(name: "Cowboys", kind: .team)
        #expect(data.teams["dal"]?.libraryItem.id == item.id)
        #expect(data.schedule(for: [item], at: start).map(\.id) == ["game"])
        #expect(data.schedule(for: [SportsLibraryItem(name: "MLB", kind: .league)], at: start).isEmpty)
        #expect(try SportsDataIndex().schedule(for: nil, at: start).isEmpty)
    }
    @Test func guideBuildGroupsFeedsWithoutNeedingAnExternalSchedule() throws {
        let channels = [Channel(id: "hd", sourceID: source, name: "NBC HD", guideID: "hd"), Channel(id: "sd", sourceID: source, name: "NBC SD", guideID: "sd")]
        let programs = [
            GuideProgram(id: "a", sourceID: source, guideID: "hd", title: "NFL Football", summary: "Dallas Cowboys at Green Bay Packers", start: start, end: start + 3 * 3600),
            GuideProgram(id: "b", sourceID: source, guideID: "sd", title: "Cowboys at Packers", start: start + 300, end: start + 3 * 3600, categories: ["NFL"])
        ]
        var reference = try index().catalog; reference.games = []
        let query = try CatalogQueryIndex(channels: channels, programs: programs)
        let result = try query.guideGames(reference: SportsDataIndex(reference), refreshed: [source: start], at: start)
        #expect(result.index.games.count == 1)
        let game = try #require(result.index.orderedGames.first)
        #expect(game.start == start)
        #expect(game.guideEnd == (start + 3 * 3600).timeIntervalSince1970)
        #expect(Set(result.links[game.id, default: []].map(\.channelID)) == ["hd", "sd"])
        #expect(result.index.schedule(for: [SportsLibraryItem(name: "Cowboys", kind: .team)], at: start).count == 1)
        #expect(!game.canWatch(at: start - 60))
        #expect(!game.canWatch(at: start + 3 * 3600))
    }
    @Test func guideRejectsReplaysAndAmbiguousMatchesAndKeepsDoubleheadersSeparate() throws {
        let channel = Channel(id: "sports", sourceID: source, name: "Sports", group: "NFL", guideID: "sports")
        let programs = [
            GuideProgram(id: "a", sourceID: source, guideID: "sports", title: "Cowboys at Packers", start: start, end: start + 3600),
            GuideProgram(id: "b", sourceID: source, guideID: "sports", title: "Cowboys at Packers", start: start + 4 * 3600, end: start + 7 * 3600),
            GuideProgram(id: "c", sourceID: source, guideID: "sports", title: "Cowboys at Packers Highlights", start: start, end: start + 3600),
            GuideProgram(id: "d", sourceID: source, guideID: "sports", title: "Cowboys vs Packers vs Giants", start: start, end: start + 3600)
        ]
        let query = try CatalogQueryIndex(channels: [channel], programs: programs)
        var unscheduled = try index().catalog; unscheduled.games = []
        let result = try query.guideGames(reference: SportsDataIndex(unscheduled), refreshed: [source: start], at: start)
        #expect(result.index.games.count == 2)
        #expect(Set(result.links.values.flatMap { $0.compactMap(\.programID) }) == [source.uuidString + "|a", source.uuidString + "|b"])
        let parser = GuideGameParser(reference: try index())
        #expect(parser.opponents(title: "Giants vs Cardinals", context: "MLB") == nil)
        #expect(parser.opponents(title: "Cowboys and Packers discuss the draft", context: "NFL") == nil)
    }
    @Test func scheduledGamesAdoptGuideFeedsAndGetNetworkChannels() throws {
        var scheduled = SportsGame(id: "espn.1", leagueID: "nfl", homeID: "gb", awayID: "dal", timestamp: start.timeIntervalSince1970)
        scheduled.networks = ["Fox"]
        var reference = try index().catalog; reference.games = [scheduled]
        let channels = [Channel(id: "sports", sourceID: source, name: "Sports", group: "NFL", guideID: "sports"),
                        Channel(id: "fox", sourceID: source, name: "US| FOX HD", group: "USA"),
                        Channel(id: "fox5", sourceID: source, name: "US| FOX 5 New York", group: "USA")]
        let programs = [GuideProgram(id: "a", sourceID: source, guideID: "sports", title: "Cowboys at Packers", start: start + 300, end: start + 3 * 3600, categories: ["NFL"])]
        let query = try CatalogQueryIndex(channels: channels, programs: programs)
        let result = try query.guideGames(reference: SportsDataIndex(reference), refreshed: [source: start], at: start)
        // The guide's game takes the schedule's identity instead of becoming a second one.
        #expect(result.index.games.keys.sorted() == ["espn.1"])
        #expect(result.index.games["espn.1"]?.guideEnd == (start + 3 * 3600).timeIntervalSince1970)
        let links = result.links["espn.1", default: []]
        #expect(Set(links.map(\.channelID)) == ["sports", "fox"])
        #expect(links.first { $0.channelID == "fox" }?.evidence == "TV network")
    }
    @Test func networkNamesMatchChannelNames() {
        #expect(SportsNetworks.key("US| ESPN 2 HD") == SportsNetworks.key("ESPN2"))
        #expect(SportsNetworks.key("USA Network") == SportsNetworks.key("USA Net"))
        #expect(SportsNetworks.key("CBS (East)") == SportsNetworks.key("CBS"))
        #expect(SportsNetworks.key("FOX 5 New York") != SportsNetworks.key("Fox"))
    }
    @Test func reusedChannelDateCannotOverrideToday() throws {
        let matcher = SportsGameMatcher(index: try index())
        let zone = TimeZone(secondsFromGMT: 0)!
        let formatter = DateFormatter(); formatter.timeZone = zone; formatter.dateFormat = "HH:mm"
        let name = "NFL 2022-01-01 Cowboys at Packers \(formatter.string(from: start))"
        #expect(matcher.matchChannel(name: name, group: "NFL", refreshed: start, at: start, timeZone: zone) == nil)
    }
    @Test func historicalSoccerMembershipDoesNotInventTodaysCompetition() throws {
        let catalog = SportsCatalog(leagues: [.init(id: "epl", name: "Premier League")], teams: [
            .init(id: "a", name: "Arsenal", leagueID: "epl"), .init(id: "b", name: "Liverpool", leagueID: "epl")])
        let parser = GuideGameParser(reference: try SportsDataIndex(catalog))
        #expect(parser.opponents(title: "Arsenal vs Liverpool", context: "FA Cup") == nil)
        #expect(parser.opponents(title: "Arsenal vs Liverpool", context: "Premier League")?.count == 2)
    }
    @Test func rejectsDuplicateAndDanglingRecords() throws {
        var catalog = try index().catalog
        catalog.games.append(catalog.games[0])
        #expect(throws: SportsDataError.self) { try SportsDataIndex(catalog) }
        catalog.games.removeLast(); catalog.teams.removeAll()
        #expect(throws: SportsDataError.self) { try SportsDataIndex(catalog) }
    }
}

extension SportsGameMatchingTests {
    private func listing(_ id: String, from offset: TimeInterval, duration: TimeInterval = 3 * 3600) -> GuideProgram {
        GuideProgram(id: id, sourceID: source, guideID: id, title: "Cowboys at Packers", start: start + offset,
                     end: start + offset + duration, categories: ["NFL"])
    }
    private func matches(_ programs: [GuideProgram], scheduled: [SportsGame]) throws -> GuideGameMatches {
        var reference = try index().catalog
        reference.games = scheduled
        let channels = programs.map { Channel(id: $0.id, sourceID: source, name: "Sports \($0.id)", guideID: $0.guideID) }
        return try CatalogQueryIndex(channels: channels, programs: programs).guideGames(reference: SportsDataIndex(reference), refreshed: [source: start], at: start - 3600)
    }

    @Test func staggeredNetworksContributeToOneScheduledGameInEitherOrder() throws {
        let game = try #require(index().games["game"])
        let programs = [listing("hd", from: -1800), listing("uhd", from: 0), listing("local", from: 1200)]
        for order in [programs, programs.reversed().map { $0 }] {
            let result = try matches(order, scheduled: [game])
            #expect(result.index.orderedGames.map(\.id) == ["game"])
            let links = result.links["game", default: []]
            #expect(links.map(\.channelID) == ["hd", "local", "uhd"])
            #expect(links.filter { $0.isValid(at: start) }.map(\.channelID) == ["hd", "uhd"])
            #expect(result.index.games["game"]?.guideEnd == programs[2].end.timeIntervalSince1970)
        }
    }

    @Test func overlappingGuideOnlyCoverageMergesButLaterGamesStaySeparate() throws {
        let result = try matches([listing("one", from: -1800), listing("two", from: 600), listing("late", from: 4 * 3600)], scheduled: [])
        #expect(result.index.games.count == 2)
        let first = try #require(result.index.orderedGames.first)
        #expect(result.links[first.id]?.map(\.channelID) == ["one", "two"])
        let second = try #require(result.index.orderedGames.last)
        #expect(result.links[second.id]?.map(\.channelID) == ["late"])
    }

    @Test func nearestScheduledStartWinsEvenWhenASecondGameIsListedFirst() throws {
        let first = try #require(index().games["game"])
        var second = first
        second.id = "second"; second.timestamp += 2 * 3600
        let result = try matches([listing("early", from: 0), listing("late", from: 7200)], scheduled: [second, first])
        #expect(result.index.games.count == 2)
        #expect(result.links["game"]?.map(\.channelID) == ["early"])
        #expect(result.links["second"]?.map(\.channelID) == ["late"])
    }

    @Test func aListingEndingBeforeKickoffCannotBreakAllMatching() throws {
        let game = try #require(index().games["game"])
        let result = try matches([listing("preview", from: -3600, duration: 1200), listing("live", from: 0)], scheduled: [game])
        #expect(result.links["game"]?.map(\.channelID) == ["live"])
    }

    @Test func foldedCopiesRemainGameChoicesButHiddenChannelsAreExcluded() throws {
        let ids = ["hd", "uhd", "hidden"]
        let channels = ids.map { Channel(id: $0, sourceID: source, name: "Sports \($0)", guideID: $0) }
        var values = AIResults.variantOverrides([ids])
        values["channel.hidden.hidden"] = try JSONEncoder().encode(true)
        let prepared = try PreparedCatalog(channels: channels, programs: ids.map { listing($0, from: 0) }, activeSources: [source], overrides: values)
        #expect(prepared.directory.lineup.count == 1)
        #expect(prepared.query.channelCount == 1)
        #expect(try prepared.query.search(.init(keywords: ["sports"], start: start, end: start + 60)).count == 1)
        #expect(try prepared.query.coverage(at: start).channels == 1)
        let result = try prepared.query.guideGames(reference: index(), refreshed: [source: start], at: start)
        #expect(result.links["game"]?.map(\.channelID) == ["hd", "uhd"])
    }

    @Test func timedChannelWithNoGuideEndIsActuallyPlayable() throws {
        let zone = try #require(TimeZone(secondsFromGMT: 0))
        let formatter = DateFormatter(); formatter.timeZone = zone; formatter.dateFormat = "HH:mm"
        let name = "NFL | Cowboys at Packers \(formatter.string(from: start))"
        let query = try CatalogQueryIndex(channels: [Channel(id: "slot", sourceID: source, name: name)], programs: [])
        let result = try query.guideGames(reference: index(), refreshed: [source: start], at: start, timeZone: zone)
        let link = try #require(result.links["game"]?.first)
        #expect(link.isValid(at: start + 300))
        #expect(!link.isValid(at: start + 6 * 3600))
    }
}

extension SportsGameMatchingTests {
    @Test func providerClockUsesItsOwnTimeZoneAndHandlesAnHourWithoutMinutes() throws {
        let kickoff = try Date("2026-12-28T01:00:00Z", strategy: .iso8601)
        var reference = try index().catalog
        reference.games[0].timestamp = kickoff.timeIntervalSince1970
        let matcher = SportsGameMatcher(index: try SportsDataIndex(reference))
        let zone = try #require(TimeZone(secondsFromGMT: 0))
        for clock in ["8 PM ET", "8:00pm EST", "20:00 (ET)", "5 PM PT", "01:00 UTC"] {
            let found = matcher.matchChannel(name: "Cowboys at Packers \(clock)", group: "NFL",
                                             refreshed: kickoff, at: kickoff, timeZone: zone)
            #expect(found?.id == "game", "\(clock) should point to the same kickoff")
        }
        #expect(matcher.matchChannel(name: "Cowboys at Packers 8 PM PT", group: "NFL",
                                     refreshed: kickoff, at: kickoff, timeZone: zone) == nil)
    }

    @Test func ambiguousShortAliasesStillRequireTheCorrectLeague() throws {
        var reference = try index().catalog
        reference.teams[2].aliases = ["Giants"]
        reference.teams[3].aliases = ["Cardinals"]
        let sports = try SportsDataIndex(reference)
        let parser = GuideGameParser(reference: sports)
        #expect(parser.opponents(title: "Giants vs Cardinals", context: "MLB") == nil)
        #expect(parser.opponents(title: "Giants vs Cardinals", context: "NFL")?.count == 2)
        let matcher = SportsGameMatcher(index: sports)
        #expect(matcher.match(title: "Giants vs Cardinals", context: "MLB", start: start, end: start + 3600) == nil)
    }
}

extension SportsGameMatchingTests {
    @Test func explicitRegionalListingOutranksAConflictingNetworkSchedule() throws {
        var reference = try index().catalog
        for offset in reference.games.indices { reference.games[offset].networks = ["FOX"] }
        let channels = [Channel(id: "local", sourceID: source, name: "US | FOX HD", guideID: "local"),
                        Channel(id: "national", sourceID: source, name: "FOX", guideID: "national")]
        let overrides = ["channel.national.name": try JSONEncoder().encode("My Sunday station")]
        let query = try CatalogQueryIndex(channels: channels, programs: [listing("local", from: 0)], overrides: overrides)
        let result = try query.guideGames(reference: SportsDataIndex(reference), refreshed: [:], at: start)
        #expect(result.links["game"]?.map(\.channelID) == ["local", "national"])
        #expect(result.links["ambiguous"]?.map(\.channelID) == ["national"])
    }

    @Test func aShorterDisplayLabelPreservesTheOriginalGameTimeButNeverRestoresInactiveSlots() throws {
        let zone = try #require(TimeZone(secondsFromGMT: 0))
        let formatter = DateFormatter(); formatter.timeZone = zone; formatter.dateFormat = "HH:mm"
        let label = "Cowboys at Packers \(formatter.string(from: start))"
        let channels = [Channel(id: "good", sourceID: source, name: label, group: "NFL"),
                        Channel(id: "empty", sourceID: source, name: "No event scheduled", group: "NFL")]
        let overrides = ["channel.good.name": try JSONEncoder().encode("NFL game"),
                         "channel.empty.name": try JSONEncoder().encode(label)]
        let query = try CatalogQueryIndex(channels: channels, programs: [], overrides: overrides)
        let result = try query.guideGames(reference: index(), refreshed: [source: start], at: start, timeZone: zone)
        #expect(result.links["game"]?.map(\.channelID) == ["good"])
    }
}
