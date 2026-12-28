import Foundation
import Observation
import Synchronization
import Testing
import SportlyCore
@testable import SportlyPersistence

@MainActor @Suite struct PersonalStoreTests {
    @Test func unchangedReloadDoesNotInvalidateTheLineup() throws {
        let store = PersonalStore(inMemory: true)
        let emptyRevision = store.revision
        #expect(!store.reload())
        #expect(store.revision == emptyRevision)
        try store.set("favorite.one", true)
        let savedRevision = store.revision
        #expect(savedRevision > emptyRevision)
        #expect(!store.reload())
        #expect(store.revision == savedRevision)
        #expect(store.value("favorite.one", default: false))
    }

    @Test func committedFieldsAndTombstonesSurviveReload() throws {
        let store = PersonalStore(inMemory: true)
        try #require(store.storageError == nil)
        try store.set("favorite.one", true)
        try store.set("category.one", "News")
        store.reload()
        #expect(store.value("favorite.one", default: false))
        #expect(store.value("category.one", default: "") == "News")
        let savedVersion = store.version("favorite.one")
        try store.remove("favorite.one")
        store.reload()
        #expect(!store.has("favorite.one"))
        #expect(store.version("favorite.one") != savedVersion)
        #expect(store.ledger["favorite.one"]?.payload == nil)
    }

    @Test func manualConfirmationGetsANewVersionEvenWhenPayloadMatches() throws {
        let store = PersonalStore(inMemory: true)
        let payload = try JSONEncoder().encode("Sports")
        try store.write(["category.one": payload], mutationID: "ai-apply")
        try store.set("category.one", "Sports")
        store.reload()
        #expect(store.raw("category.one") == payload)
        #expect(store.version("category.one") != "ai-apply")
    }

    @Test func optionalSyncChoiceIsLocalAndTakesEffectOnNextOpen() {
        let suite = "mySportly.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = PersonalStore(inMemory: true, defaults: defaults)
        first.requestCloudSync(false)
        #expect(first.syncChangeNeedsRelaunch)
        let reopened = PersonalStore(inMemory: true, defaults: defaults)
        #expect(!reopened.cloudRequested)
        #expect(!reopened.syncChangeNeedsRelaunch)
        #expect(!reopened.cloudConfigured)
    }
}

extension PersonalStoreTests {
    @Test func changingFavoritesOnlyInvalidatesFavoriteMembership() throws {
        let store = PersonalStore(inMemory: true)
        let catalog = store.catalogRevision, favorite = store.favoriteRevision
        try store.set("channel.local.1.favorite", true)
        try store.remove("channel.local.1.favorite")
        #expect(store.favoriteRevision == favorite + 2)
        #expect(store.catalogRevision == catalog)
        try store.set("channel.local.1.hidden", true)
        #expect(store.catalogRevision == catalog + 1)
    }
}

extension PersonalStoreTests {
    @Test func unrelatedWritesDoNotInvalidateLiveRowsAndWatchShelves() throws {
        let store = PersonalStore(inMemory: true)
        let rows = Mutex(0), shelves = Mutex(0)
        withObservationTracking {
            _ = store.value("channel.10.hidden", default: false)
            _ = store.value("channel.10.favorite", default: false)
        } onChange: { rows.withLock { $0 += 1 } }
        withObservationTracking {
            _ = store.keys(prefix: "vod.progress.")
        } onChange: { shelves.withLock { $0 += 1 } }
        try store.set("history.10", Date.now)
        try store.set("sports.feed.game", "10")
        try store.set("preferences.audioLanguage", "en")
        #expect(rows.withLock { $0 } == 0)
        #expect(shelves.withLock { $0 } == 0)
        try store.set("vod.progress.a", 100)
        #expect(shelves.withLock { $0 } == 1)
        #expect(rows.withLock { $0 } == 0)
        try store.set("channel.10.favorite", true)
        #expect(rows.withLock { $0 } == 1)
    }
}

extension PersonalStoreTests {
    @Test func backgroundSaveAndReadKeepNewerEditsAndTombstones() async throws {
        let store = PersonalStore(inMemory: true)
        let payload = try JSONEncoder().encode("Automatic")
        var rows: [String: Data?] = [:]
        for i in 0..<300 { rows["taxonomy.placement.group\(i)"] = payload }
        let batch = rows
        let started = AsyncStream<Void>.makeStream()
        let write = Task { @MainActor in
            started.continuation.yield()
            try await store.writeBatch(batch, mutationID: "batch")
        }
        for await _ in started.stream { break }
        started.continuation.finish()
        try store.set("taxonomy.placement.group1", "Manual")
        try store.remove("taxonomy.placement.group2")
        try await write.value
        #expect(store.value("taxonomy.placement.group1", default: "") == "Manual")
        #expect(!store.has("taxonomy.placement.group2"))
        #expect(store.value("taxonomy.placement.group299", default: "") == "Automatic")
        let refreshed = await store.reloadInBackground()
        #expect(!refreshed)
        #expect(store.value("taxonomy.placement.group1", default: "") == "Manual")
        #expect(!store.has("taxonomy.placement.group2"))
        #expect(store.keys(prefix: "taxonomy.placement.").count == 299)
    }

    @Test func interruptedReloadDoesNotPublishAnUncommittedSnapshot() async throws {
        let store = PersonalStore(inMemory: true)
        try store.set("channel.test.favorite", true)
        let revision = store.revision
        let refresh = Task { await store.reloadInBackground() }
        refresh.cancel()
        let changed = await refresh.value
        #expect(!changed)
        #expect(store.revision == revision)
        #expect(store.value("channel.test.favorite", default: false))
    }
}
