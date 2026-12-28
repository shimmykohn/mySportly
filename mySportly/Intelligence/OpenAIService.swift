import Foundation
import Observation

/// The user's OpenAI key (Keychain, this device only) and AI status. Without a
/// key every feature works with local rules.
@MainActor @Observable final class OpenAIService {
    static let account = "openai-api-key"
    private(set) var configured = false
    private(set) var generation = 0
    @ObservationIgnored var onKeyChanged: (() -> Void)?
    private(set) var lastProblem: String?
    /// Set after an authentication or quota failure; cleared by a new key or the next foreground.
    private(set) var blocked = false

    func refresh() async {
        let version = generation, account = Self.account
        let available = try? await catalogWork { try KeychainStore.read(account)?.isEmpty == false }
        guard !Task.isCancelled, version == generation else { return }
        configured = available == true
    }

    func save(_ value: String) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-"), key.count >= 20, key.count < 512, !key.contains(where: \.isWhitespace) else { throw KeyError.format }
        try KeychainStore.write(Data(key.utf8), account: Self.account)
        lastProblem = nil; blocked = false
        configured = true
        generation += 1
        onKeyChanged?()
    }

    func remove() throws {
        try KeychainStore.remove(Self.account)
        lastProblem = nil; blocked = false
        configured = false
        generation += 1
        onKeyChanged?()
    }

    /// The key for a background job, unless a credential or quota failure paused AI.
    func activeKey() async -> String? {
        guard configured, !blocked else { return nil }
        let version = generation, account = Self.account
        let data = try? await catalogWork { try KeychainStore.read(account) }
        guard !Task.isCancelled, configured, !blocked, version == generation, let data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Interprets a search the local matcher couldn't. Nil on any failure or timeout.
    func interpret(_ query: String, teams: [String], leagues: [String], languages: [String]) async -> SearchIntent? {
        guard CatalogPass.maySend(query), let key = await activeKey() else { return nil }
        let version = generation
        guard let questions = try? await catalogWork({
            SearchFallback.questions(query: String(query.prefix(200)), teams: teams, leagues: leagues, languages: languages)
        }), !Task.isCancelled, generation == version else { return nil }
        do {
            let answers = try await DecisionsClient(key: key).answers(input: SearchFallback.input, questions: questions, timeout: 4)
            guard generation == version, !Task.isCancelled else { return nil }
            return SearchFallback.intent(from: answers)
        } catch {
            if generation == version, !Task.isCancelled { report(error) }
            return nil
        }
    }

    func report(_ error: Error) {
        if error is CancellationError { return }
        lastProblem = (error as? LocalizedError)?.errorDescription ?? "OpenAI couldn’t finish. It will try again later."
        switch error {
        case DecisionsFailure.credentials, DecisionsFailure.quota: blocked = true
        default: break
        }
    }
    func succeeded() { lastProblem = nil }
    func foregrounded() { if lastProblem != nil, configured { blocked = false } }

    enum KeyError: LocalizedError {
        case format
        var errorDescription: String? { "That doesn’t look like an OpenAI API key. Keys start with “sk-”." }
    }
}
