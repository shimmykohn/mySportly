import UserNotifications
#if os(macOS)
import AppKit
#else
import UIKit
#endif

final class NotificationRouting: NSObject, UNUserNotificationCenterDelegate {
    #if os(macOS)
    @MainActor var onTerminate: (() -> Void)?
    #endif
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let channelID = response.notification.request.content.userInfo["channelID"] as? String else {
            completionHandler(); return
        }
        Task { @MainActor in
            AppRouteInbox.queue(AppRouteInbox.playURL(channelID))
            completionHandler()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}

#if os(macOS)
extension NotificationRouting: NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) { onTerminate?() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        _ = Downloads.shared
    }
}
#else
extension NotificationRouting: UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Reconnects to downloads the system kept running while the app was away.
        _ = Downloads.shared
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == Downloads.sessionID else { completionHandler(); return }
        Downloads.shared.handleBackgroundEvents(completionHandler)
    }
}
#endif
