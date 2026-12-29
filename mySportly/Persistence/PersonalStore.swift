import Foundation
import SwiftData
import CloudKit
import CoreData
import Observation
#if os(macOS)
import Security
#endif
#if SWIFT_PACKAGE
import SportlyCore
#endif

/// Immutable per-field events avoid whole-profile overwrites when two devices edit offline.
/// Tombstones remain in the private store so a late device cannot resurrect a deletion.
@Model final class PersonalEntry {
    var mutationID: String = UUID().uuidString
    var key: String = ""
    var payload: Data?
    var modifiedAt: Date = Date.now
    var deleted: Bool = false
    init(key: String, payload: Data?, deleted: Bool = false) {
        self.key = key; self.payload = payload; self.deleted = deleted
    }
}

@MainActor @Observable final class PersonalStore {
    private(set) var revision = 0
    private(set) var catalogRevision = 0
    private(set) var favoriteRevision = 0
    private(set) var sourceRevision = 0
    private(set) var historyRevision = 0
    private(set) var sportsRevision = 0
    private(set) var watchRevision = 0
    private(set) var preferenceRevision = 0
    @ObservationIgnored private var latestWrite = Date.distantPast
    private(set) var storageError: String?
    private(set) var cloudStatus = "Checking iCloud…"
    private(set) var cloudConfigured = false
    private(set) var isSyncing = false
    @ObservationIgnored private var cloudEvents = Set<UUID>()
    @ObservationIgnored private var cloudStatusChecks = 0
    private var cloudFailure: String?
    private var lastCloudActivity: Date?
    private(set) var cloudRequested: Bool
    private let launchedWithCloud: Bool
    private let defaults: UserDefaults
    private var container: ModelContainer?
    @ObservationIgnored private var values: [String: Data] = [:]
    private(set) var ledger: [String: LedgerValue] = [:]
    static let cloudIdentifier = "iCloud.app.iska.mysportly"

    /// Local Mac development builds may be signed without iCloud. Creating a
    /// CloudKit container without its entitlement can terminate the process.
    static let supportsCloud: Bool = {
        guard Bundle.main.object(forInfoDictionaryKey: "SportlyCloudEnabled") as? Bool == true else { return false }
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let containers = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil) as? [String]
        else { return false }
        return containers.contains(cloudIdentifier)
        #else
        return true
        #endif
    }()

    init(inMemory: Bool = false, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let requested = defaults.object(forKey: "personalCloudSync") as? Bool ?? true
        cloudRequested = requested; launchedWithCloud = requested
        let schema = Schema([PersonalEntry.self])
        let cloudEnabled = !inMemory && cloudRequested && Self.supportsCloud
        let configuration = ModelConfiguration("Personal", schema: schema, isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: cloudEnabled ? .private(Self.cloudIdentifier) : .none)
        do {
            container = try ModelContainer(for: schema, configurations: [configuration])
            cloudConfigured = cloudEnabled
        } catch {
            // Same store name keeps local personal data when a cloud capability cannot initialize.
            do {
                container = try ModelContainer(for: schema, configurations: [ModelConfiguration("Personal", schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none)])
                cloudStatus = "Using local storage. iCloud could not be initialized."
            } catch { storageError = "Personal storage could not be opened. Changes cannot be saved." }
        }
        reload()
        if !cloudEnabled { cloudStatus = cloudRequested ? "Local storage. iCloud is unavailable in this session." : "Personal choices are stored on this device." }
    }

    private struct Snapshot: Sendable {
        var ledger: [String: LedgerValue]
        var values: [String: Data]
        var changed: Set<String>
        var latest: Date
    }

    /// Each context stays on the executor that created it. Only values cross
    /// back to the UI, never SwiftData objects or an in-flight context.
    private nonisolated static func read(_ container: ModelContainer, previous: [String: LedgerValue]) throws -> Snapshot? {
        let context = ModelContext(container)
        let records = try context.fetch(FetchDescriptor<PersonalEntry>())
        let resolved = PersonalLedger.resolve(records.lazy.map { entry in
            LedgerRecord(key: entry.key, value: LedgerValue(payload: entry.deleted ? nil : entry.payload,
                                                           mutationID: entry.mutationID, modifiedAt: entry.modifiedAt))
        })
        guard resolved != previous else { return nil }
        let changed = Set(previous.keys).union(resolved.keys).filter { previous[$0] != resolved[$0] }
        return Snapshot(ledger: resolved, values: resolved.compactMapValues(\.payload), changed: changed,
                        latest: resolved.values.lazy.map(\.modifiedAt).max() ?? .distantPast)
    }

    private func accept(_ snapshot: Snapshot?) -> Bool {
        guard let snapshot else { return false }
        latestWrite = max(latestWrite, snapshot.latest)
        ledger = snapshot.ledger
        values = snapshot.values
        recordChanges(snapshot.changed)
        return true
    }

    @discardableResult func reload() -> Bool {
        guard let container else { return false }
        do { return accept(try Self.read(container, previous: ledger)) }
        catch { storageError = "Personal data could not be read. Your existing store has been retained."; return false }
    }

    /// Loading every event can take time after many imports or iCloud syncs.
    /// Retry if a local write or another refresh won the race while reading.
    @discardableResult func reloadInBackground() async -> Bool {
        guard let container else { return false }
        while !Task.isCancelled {
            let expected = revision, previous = ledger
            do {
                let next = try await catalogWork({ try Self.read(container, previous: previous) }, priority: .utility)
                guard !Task.isCancelled else { return false }
                if expected == revision { return accept(next) }
            } catch is CancellationError { return false }
            catch { storageError = "Personal data could not be read. Your existing store has been retained."; return false }
        }
        return false
    }

    func value<T: Decodable>(_ key: String, default fallback: T) -> T {
        observe(key)
        guard let data = values[key], let value = try? JSONDecoder().decode(T.self, from: data) else { return fallback }
        return value
    }
    func has(_ key: String) -> Bool { observe(key); return values[key] != nil }
    func keys(prefix: String) -> [String] { observe(prefix); return values.keys.filter { $0.hasPrefix(prefix) } }
    func raw(_ key: String) -> Data? { observe(key); return values[key] }
    func snapshotValues() -> [String: Data] { values }
    func version(_ key: String) -> String? { _ = revision; return ledger[key]?.mutationID }
    var syncChangeNeedsRelaunch: Bool { launchedWithCloud != cloudRequested }
    func requestCloudSync(_ enabled: Bool) {
        cloudRequested = enabled
        defaults.set(enabled, forKey: "personalCloudSync")
    }
    func set<T: Encodable>(_ key: String, _ value: T) throws { try write([key: try JSONEncoder().encode(value)]) }
    func remove(_ key: String) throws { try write([key: nil]) }
    func write(_ updates: [String: Data?], mutationID: String = UUID().uuidString) throws {
        guard let container else { throw StorageFailure.unavailable }
        guard !updates.isEmpty else { return }
        let timestamp = reserveTimestamp()
        try Self.persist(updates, in: container, mutationID: mutationID, timestamp: timestamp)
        publish(updates, mutationID: mutationID, timestamp: timestamp)
    }

    /// Bulk category decisions can involve thousands of records. Reserve their
    /// order before leaving the main actor so later manual changes always win.
    func writeBatch(_ updates: [String: Data?], mutationID: String = UUID().uuidString) async throws {
        guard let container else { throw StorageFailure.unavailable }
        guard !updates.isEmpty else { return }
        let timestamp = reserveTimestamp()
        try await Task.detached(priority: .utility) {
            try Self.persist(updates, in: container, mutationID: mutationID, timestamp: timestamp)
        }.value
        publish(updates, mutationID: mutationID, timestamp: timestamp)
    }

    private func reserveTimestamp() -> Date {
        latestWrite = max(Date.now, latestWrite.addingTimeInterval(0.000001))
        return latestWrite
    }

    private nonisolated static func persist(_ updates: [String: Data?], in container: ModelContainer,
                                            mutationID: String, timestamp: Date) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        for (key, payload) in updates {
            let entry = PersonalEntry(key: key, payload: payload, deleted: payload == nil)
            entry.mutationID = mutationID
            entry.modifiedAt = timestamp
            context.insert(entry)
        }
        try context.save()
    }

    private func publish(_ updates: [String: Data?], mutationID: String, timestamp: Date) {
        var changed: [String] = []
        for (key, payload) in updates {
            if let latest = ledger[key], latest.modifiedAt > timestamp ||
               (latest.modifiedAt == timestamp && latest.mutationID >= mutationID) { continue }
            ledger[key] = LedgerValue(payload: payload, mutationID: mutationID, modifiedAt: timestamp)
            if let payload { values[key] = payload } else { values.removeValue(forKey: key) }
            changed.append(key)
        }
        if !changed.isEmpty { recordChanges(changed) }
    }

    // Rows that read a channel override need not refresh when an unrelated
    // history entry, movie position, or source refresh timestamp is saved.
    private func observe(_ key: String) {
        if key.hasPrefix("source.") { _ = sourceRevision }
        else if key.hasPrefix("history.") { _ = historyRevision }
        else if key.hasPrefix("sports.") { _ = sportsRevision }
        else if key.hasPrefix("vod.") { _ = watchRevision }
        else if key.hasPrefix("preferences.") { _ = preferenceRevision }
        else if PersonalLedger.isChannelFavorite(key) { _ = favoriteRevision }
        else if key.hasPrefix("channel.") { _ = catalogRevision; _ = favoriteRevision }
        else if key.hasPrefix("taxonomy.") { _ = catalogRevision }
        else { _ = revision }
    }
    private func recordChanges(_ keys: some Collection<String>) {
        revision += 1
        if keys.contains(where: Self.affectsCatalog) { catalogRevision += 1 }
        if keys.contains(where: PersonalLedger.isChannelFavorite) { favoriteRevision += 1 }
        if keys.contains(where: { $0.hasPrefix("source.") }) { sourceRevision += 1 }
        if keys.contains(where: { $0.hasPrefix("history.") }) { historyRevision += 1 }
        if keys.contains(where: { $0.hasPrefix("sports.") }) { sportsRevision += 1 }
        if keys.contains(where: { $0.hasPrefix("vod.") }) { watchRevision += 1 }
        if keys.contains(where: { $0.hasPrefix("preferences.") }) { preferenceRevision += 1 }
    }
    private static func affectsCatalog(_ key: String) -> Bool {
        (key.hasPrefix("channel.") && !PersonalLedger.isChannelFavorite(key)) || key.hasPrefix("source.") || key.hasPrefix("taxonomy.")
    }
    func refreshCloudStatus() async {
        guard cloudConfigured else { return }
        cloudStatusChecks += 1; updateSyncActivity()
        defer { cloudStatusChecks -= 1; updateSyncActivity() }
        do {
            switch try await CKContainer(identifier: Self.cloudIdentifier).accountStatus() {
            case .available: cloudStatus = cloudFailure ?? lastCloudActivity.map { "Last iCloud activity: \($0.formatted(date: .abbreviated, time: .shortened))." } ?? "iCloud account available. Waiting for the first sync."
            case .noAccount: cloudStatus = "Sign in to iCloud in device Settings. Local changes are saved."
            case .restricted: cloudStatus = "iCloud is restricted on this device. Local changes are saved."
            case .temporarilyUnavailable: cloudStatus = "iCloud is temporarily unavailable. Local changes are saved."
            case .couldNotDetermine: cloudStatus = "iCloud status could not be determined."
            @unknown default: cloudStatus = "iCloud status is unavailable."
            }
        } catch { cloudStatus = "iCloud connection unavailable. Local changes are saved." }
        await reloadInBackground()
    }
    func handleCloudEvent(_ event: NSPersistentCloudKitContainer.Event) {
        guard cloudConfigured else { return }
        if event.endDate == nil { cloudEvents.insert(event.identifier) }
        else { cloudEvents.remove(event.identifier) }
        updateSyncActivity()
        guard event.endDate != nil else { return }
        if event.error != nil {
            cloudFailure = "iCloud could not finish syncing. Your changes are saved on this device."
            cloudStatus = cloudFailure!
        } else if event.succeeded {
            cloudFailure = nil
            if event.type == .import || event.type == .export {
                lastCloudActivity = event.endDate
                cloudStatus = "Last iCloud activity: \(event.endDate!.formatted(date: .abbreviated, time: .shortened))."
            } else { cloudStatus = "iCloud connection ready. Waiting for data to sync." }
        }
    }
    private func updateSyncActivity() { isSyncing = cloudStatusChecks > 0 || !cloudEvents.isEmpty }
    enum StorageFailure: Error, LocalizedError {
        case unavailable
        var errorDescription: String? { "Personal storage is unavailable. No changes were saved." }
    }
}
