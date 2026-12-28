import Foundation

/// The import in progress, kept in this device's Keychain until it ends, so
/// one that iOS paused in the background, or that was still running when
/// the app was closed, starts again by itself instead of being lost. For a
/// new or edited source it holds the entered details, which are saved for
/// good only once the import succeeds. Imports run one at a time.
struct PendingImport: Codable {
    var source: TVSource
    /// The entered details; nil for a refresh, which uses the saved ones.
    var secrets: SourceSecrets?
    /// The source was already saved when the import began (an edit or refresh).
    var existing: Bool
    var kind: SourceRefreshKind
    var persistConfiguration: Bool
    var quiet: Bool
    /// Which start this is; it gives up after a few.
    var attempt: Int

    static let maxAttempts = 3
    private static let account = "pending-import"

    static func load() -> PendingImport? {
        guard let data = try? KeychainStore.read(account) else { return nil }
        return try? JSONDecoder().decode(PendingImport.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? KeychainStore.write(data, account: Self.account, thisDeviceOnly: true)
    }

    static func clear() { try? KeychainStore.remove(account) }
}
