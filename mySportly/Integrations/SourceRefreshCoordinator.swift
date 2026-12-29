import Foundation
#if os(macOS)
/// A single reschedulable wake-up while the Mac app is running. Launch and
/// reactivation also check for missed work after sleep or quitting.
@MainActor final class SourceRefreshCoordinator {
    private weak var store: AppStore?
    private var scheduled: Task<Void, Never>?
    var registered: Bool { store != nil }

    func register(store: AppStore) { self.store = store }

    func schedule(at date: Date?) {
        scheduled?.cancel()
        scheduled = nil
        guard let date, let store else { return }
        scheduled = Task { [weak self, weak store] in
            do {
                try await Task.sleep(for: .seconds(max(60, date.timeIntervalSinceNow)), tolerance: .seconds(15))
            } catch { return }
            guard !Task.isCancelled, let self, let store else { return }
            self.scheduled = nil
            await store.refreshDueSources()
        }
    }
}
#else
import BackgroundTasks

@MainActor final class SourceRefreshCoordinator {
    nonisolated static let identifier = "app.iska.mysportly.source-refresh"
    private(set) var registered = false
    private var scheduling: Task<Void, Never>?
    private var requestedDate: Date?
    private var revision = 0

    func register(store: AppStore) {
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: .main) { [weak store] task in
            MainActor.assumeIsolated {
                guard let store else { task.setTaskCompleted(success: false); return }
                let work = Task { @MainActor in
                    await store.load()
                    while !store.catalogReady && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
                    let success = await store.refreshDueSources()
                    task.setTaskCompleted(success: success && !Task.isCancelled)
                }
                task.expirationHandler = { work.cancel() }
            }
        }
    }

    func schedule(at date: Date?) {
        guard registered else { return }
        requestedDate = date; revision += 1
        guard scheduling == nil else { return }
        scheduling = Task {
            defer { scheduling = nil }
            repeat {
                let current = revision, date = requestedDate
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
                if let date {
                    let request = BGProcessingTaskRequest(identifier: Self.identifier)
                    request.requiresNetworkConnectivity = true
                    request.requiresExternalPower = false
                    request.earliestBeginDate = max(date, .now.addingTimeInterval(60))
                    try? await BGTaskScheduler.shared.submitTaskRequest(request)
                }
                if current == revision { return }
            } while !Task.isCancelled
        }
    }
}
#endif
