import Foundation
#if os(iOS)
import UIKit
#endif

/// Switching to another app on the Mac leaves the player and imports running.
@MainActor enum AppActivity {
    #if os(macOS)
    static let canRun = true
    static let isBackgrounded = false
    #else
    static var canRun: Bool { UIApplication.shared.applicationState == .active }
    static var isBackgrounded: Bool { UIApplication.shared.applicationState == .background }
    #endif

    static func waitUntilActive() async {
        #if os(iOS)
        guard !canRun else { return }
        for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) { return }
        #endif
    }
}

/// Keeps mySportly running for the short time iOS allows after the user
/// leaves the app, while a source import, an AI run or a movie catalog is
/// still working, so a quick trip to another app doesn't stop it. If that
/// time runs out first, `onExpiration` pauses the work; it starts again
/// when the app is back on screen.
@MainActor final class BackgroundTime {
    #if os(macOS)
    private var activity: NSObjectProtocol?
    #else
    private var task: UIBackgroundTaskIdentifier = .invalid
    #endif
    private var holders: [String: Int] = [:]
    var onExpiration: (() -> Void)?

    func begin(_ holder: String) {
        holders[holder, default: 0] += 1
        #if os(macOS)
        guard activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Updating mySportly catalog")
        #else
        guard task == .invalid else { return }
        task = UIApplication.shared.beginBackgroundTask(withName: "mySportly work") { [weak self] in self?.expire() }
        #endif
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
        #if os(macOS)
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        #else
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
        #endif
    }
}
