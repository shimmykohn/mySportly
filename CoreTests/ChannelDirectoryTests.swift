import Foundation
import Testing
@testable import SportlyCore

struct ChannelDirectoryTests {
    @Test func browsingKeepsEveryFeedButCollapsesOnlyExplicitVariants() throws {
        let source = UUID()
        let channels = [
            Channel(id: "a", sourceID: source, name: "Café News HD", group: "News", language: "en", region: "US"),
            Channel(id: "b", sourceID: source, name: "Café News SD", group: "News", language: "en", region: "US"),
            Channel(id: "c", sourceID: source, name: "Other", group: "Sports", language: "es", region: "ES")
        ]
        let encoder = JSONEncoder()
        let directory = try ChannelDirectory(channels: channels, overrides: [
            "channel.a.variants": try encoder.encode(["a", "b"]), "channel.b.variants": try encoder.encode(["a", "b"]),
            "channel.c.hidden": try encoder.encode(true)
        ])
        var request = ChannelBrowseRequest(); request.query = "cafe"
        #expect(try directory.browse(request).map(\.id) == ["a", "b"])
        request.collapseVariants = true
        #expect(try directory.browse(request).map(\.id) == ["a"])
        request.collapseVariants = false; request.query = ""; request.includeHidden = true
        #expect(try directory.browse(request).count == 3)
        #expect(directory.visibleCategories == ["News"])
        #expect(directory.categories == ["News", "Sports"])
        #expect(directory.sourceCounts[source] == 3)
    }

    @Test func guideRankingUsesOverridesAndKeepsUnknownLanguages() throws {
        let source = UUID(), encoder = JSONEncoder()
        let channels = [Channel(id: "a", sourceID: source, name: "Alpha", language: "es"),
                        Channel(id: "b", sourceID: source, name: "Beta"),
                        Channel(id: "c", sourceID: source, name: "Gamma", language: "en", region: "US")]
        let directory = try ChannelDirectory(channels: channels, overrides: ["channel.a.favorite": try encoder.encode(true)])
        var request = ChannelBrowseRequest(); request.ranked = true; request.collapseVariants = true
        let preferences = RecommendationPreferences(languages: ["en"], regions: ["US"], interests: [], following: [], watched: [])
        #expect(try directory.browse(request, preferences: preferences).map(\.id) == ["a", "c", "b"])
        request.preferredLanguagesOnly = true
        #expect(try directory.browse(request, preferences: preferences).count == 3)
    }

    @Test func sourceRemovalDoesNotLeaveGuideRowsOrSearchResults() throws {
        let removed = UUID(), kept = UUID(), date = Date.now
        let snapshot = try PreparedCatalog(channels: [Channel(id: "gone", sourceID: removed, name: "Gone"), Channel(id: "kept", sourceID: kept, name: "Kept")],
            programs: [GuideProgram(id: "gone-guide", sourceID: removed, guideID: "x", title: "Gone", start: date, end: date + 600)], activeSources: [kept], overrides: [:])
        #expect(snapshot.directory.channels.map(\.id) == ["kept"])
        #expect(snapshot.guide.isEmpty)
        #expect(snapshot.guideIDs[removed] == nil)
        #expect(snapshot.query.channelCount == 1)
    }
}

extension ChannelDirectoryTests {
    @Test func favoriteChangesKeepTheDirectoryAndSearchInSyncWithoutReplacingTheirEntries() throws {
        let source = UUID(), date = Date.now
        let channels = ["a", "b.hd", "c"].map { Channel(id: $0, sourceID: source, name: $0, guideID: "news") }
        let prepared = try PreparedCatalog(channels: channels, programs: [], activeSources: [source],
            overrides: ["channel.a.favorite": Data("true".utf8), "channel.c.hidden": Data("true".utf8)])
        let ids = PersonalLedger.favoriteIDs(in: ["channel.a.favorite": Data("false".utf8),
            "channel.b.hd.favorite": Data("true".utf8), "channel.c.favorite": Data("true".utf8), "sports.favorite.c": Data("true".utf8)])
        let directory = prepared.directory.withFavorites(ids)
        let query = prepared.query.withFavorites(ids)
        var request = ChannelBrowseRequest(); request.favoritesOnly = true
        #expect(try directory.browse(request).map(\.id) == ["b.hd"])
        #expect(directory.favorites.map(\.id) == ["b.hd"])
        #expect(try query.search(.init(keywords: [], start: date, end: date + 1, favoritesOnly: true)).map(\.id) == ["b.hd"])
        #expect(prepared.directory.favorites.map(\.id) == ["a"])
        #expect(try prepared.query.search(.init(keywords: [], start: date, end: date + 1, favoritesOnly: true)).map(\.id) == ["a"])
    }
}

extension ChannelDirectoryTests {
    @Test func secondStreamSearchIsBoundedAndOmitsHiddenAndPlayingChannels() throws {
        let source = UUID()
        let channels = (0..<80).map { Channel(id: String($0), sourceID: source, name: "Café \($0)") }
        let directory = try ChannelDirectory(channels: channels, overrides: [
            "channel.0.hidden": Data("true".utf8), "channel.2.name": try JSONEncoder().encode("Arena")])
        let result = try directory.matchingChannels(" CAFÉ ", excluding: ["1"])
        #expect(result.count == 50)
        #expect(result.allSatisfy { !["0", "1"].contains($0.id) })
        #expect(try directory.matchingChannels("arena", excluding: []).map(\.id) == ["2"])
        #expect(try directory.matchingChannels("home", excluding: [], names: ["Café 3": "Home TV"]).map(\.id) == ["3"])
        #expect(try directory.matchingChannels("cafe 2", excluding: []).contains { $0.id == "2" })
        #expect(try directory.matchingChannels("  ", excluding: []).isEmpty)
        #expect(try directory.matchingChannels("cafe", excluding: [], limit: 0).isEmpty)
    }
}

extension ChannelDirectoryTests {
    @Test func guideOnlyRefreshKeepsTheLineupAndPicksUpNewProgramsAndFavorites() throws {
        let source = UUID(), now = Date.now
        let channels = [Channel(id: "a", sourceID: source, name: "One", guideID: "a"),
                        Channel(id: "b", sourceID: source, name: "Two", guideID: "b"),
                        Channel(id: "c", sourceID: source, name: "Hidden", guideID: "c")]
        var overrides = ["channel.c.hidden": try JSONEncoder().encode(true)]
        let original = try PreparedCatalog(channels: channels, programs: [], activeSources: [source], overrides: overrides)
        overrides["channel.b.favorite"] = try JSONEncoder().encode(true)
        let program = GuideProgram(id: "fresh", sourceID: source, guideID: "b", title: "Fresh news", start: now, end: now + 3600)
        let updated = try PreparedCatalog(refreshingGuideFor: original.lineup, programs: [program], overrides: overrides, stages: original.freshStages)
        let full = try PreparedCatalog(channels: channels, programs: [program], activeSources: [source], overrides: overrides)
        #expect(updated.directory.lineup == full.directory.lineup)
        #expect(updated.directory.favorites.map(\.id) == ["b"])
        #expect(updated.guideIDs == full.guideIDs)
        #expect(updated.guideMappings.matches == full.guideMappings.matches)
        #expect(updated.playbackAlternatives == full.playbackAlternatives)
        let request = CatalogSearchRequest(keywords: ["fresh"], start: now, end: now + 60, favoritesOnly: true)
        #expect(try updated.query.search(request).map(\.id) == ["b"])
        #expect(try original.query.search(request).isEmpty)
    }
}
