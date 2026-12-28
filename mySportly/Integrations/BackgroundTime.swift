import UIKit

/// Keeps mySportly running for the short time iOS allows after the user
/// leaves the app, while a source import, an AI run or a movie catalog is
/// still working, so a quick trip to another app doesn't stop it. If that
/// time runs out first, `onExpiration` pauses the work; it starts again
/// when the app is back on screen.
@MainActor final class BackgroundTime {
    private var task: UIBackgroundTaskIdentifier = .invalid
    private var holders: [String: Int] = [:]
    var onExpiration: (() -> Void)?

    func begin(_ holder: String) {
        holders[holder, default: 0] += 1
        guard task == .invalid else { return }
        task = UIApplication.shared.beginBackgroundTask(withName: "mySportly work") { [weak self] in self?.expire() }
    }

    func end(_ holder: String) {
        guard let count = holders[holder] else { return }
        holders[holder] = count > 1 ? count - 1 : nil
        if holders.isEmpty { finish() }
    }

    private func expire() {
        holders.removeAll()
        onExpiration?()
        finish()
    }

    private func finish() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
