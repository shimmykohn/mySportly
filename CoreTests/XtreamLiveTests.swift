import Foundation
import Testing
@testable import SportlyCore

struct XtreamLiveTests {
    @Test func malformedOptionalValuesDoNotRemoveOtherFeedsAndQualityVariantsStayDistinct() throws {
        let source = UUID()
        let categories = Data(#"[{"category_id":"12","category_name":"NFL"},null,{"category_id":12,"category_name":"Duplicate"}]"#.utf8)
        let streams = Data(#"""
            [null, false, {}, {"stream_id":true,"name":"Invalid"},
             {"stream_id":"47","name":"US| FOX 1080p","category_id":12,"epg_channel_id":"FOX","country":"US","language":"en","stream_icon":false,"tv_archive":"1","tv_archive_duration":3},
             {"stream_id":47,"name":"Duplicate"},
             {"stream_id":"48","name":"US| FOX 4K","category_id":"12","epg_channel_id":77,"stream_icon":"https://example.invalid/logo.png"},
             {"stream_id":49,"name":"  "},
             {"stream_id":50,"name":"NFL | West","category_id":null,"epg_channel_id":{"name":"wrong type"},"stream_icon":"file:///private/other"}]
            """#.utf8)
        let channels = try XtreamLive.channels(streams, categories: categories, sourceID: source)
        #expect(channels.map(\.providerID) == ["47", "48", "50"])
        #expect(channels[0].id == StableID.channel(source: source, provider: "47"))
        #expect(channels[0].language == "en")
        #expect(channels[0].region == "US")
        #expect(channels[0].archiveDays == 3)
        #expect(channels[0].logo == nil)
        #expect(channels[1].logo?.host == "example.invalid")
        #expect(channels[2].logo == nil)
        #expect(channels.map(\.group) == ["NFL", "NFL", ""])
        #expect(channels.map(\.guideID) == ["FOX", "77", ""])
        #expect(channels.map(\.quality) == ["FHD", "4K", "Auto"])
        #expect(channels.allSatisfy { $0.streamURL == nil })
    }

    @Test func emptyAndUnreadableListsCannotReplaceASavedLineup() {
        #expect(throws: CatalogError.noChannels) {
            try XtreamLive.channels(Data(#"[{},null,{"name":"No ID"}]"#.utf8), categories: nil, sourceID: UUID())
        }
        #expect(throws: DecodingError.self) {
            try XtreamLive.channels(Data("not an array".utf8), categories: nil, sourceID: UUID())
        }
    }

    @Test func guideAndChannelResultsAgreeForFoldedXtreamFeeds() throws {
        let source = UUID(), now = Date.now
        let streams = Data(#"[{"stream_id":1,"name":"FOX HD","epg_channel_id":"fox"},{"stream_id":2,"name":"FOX 4K","epg_channel_id":"fox"}]"#.utf8)
        let channels = try XtreamLive.channels(streams, categories: nil, sourceID: source)
        let groups = FeedMerging.strictGroups(channels)
        let programs = [GuideProgram(id: "p", sourceID: source, guideID: "fox", title: "Cowboys at Packers", start: now, end: now + 10_800, categories: ["NFL"])]
        let prepared = try PreparedCatalog(channels: channels, programs: programs, activeSources: [source], overrides: [:],
                                           derivedVariants: Dictionary(uniqueKeysWithValues: channels.map { ($0.id, groups.first ?? []) }))
        let catalog = SportsCatalog(fetchedAt: now.timeIntervalSince1970, leagues: [.init(id: "nfl", name: "NFL")],
                                    teams: [.init(id: "dal", name: "Dallas Cowboys", leagueID: "nfl"), .init(id: "gb", name: "Green Bay Packers", leagueID: "nfl")],
                                    games: [.init(id: "game", leagueID: "nfl", homeID: "gb", awayID: "dal", timestamp: now.timeIntervalSince1970)])
        let matches = try prepared.query.guideGames(reference: SportsDataIndex(catalog), refreshed: [source: now], at: now)
        #expect(prepared.directory.lineup.count == 1)
        #expect(matches.index.orderedGames.map(\.id) == ["game"])
        #expect(Set(matches.links["game", default: []].map(\.channelID)) == Set(channels.map(\.id)))
    }
}
