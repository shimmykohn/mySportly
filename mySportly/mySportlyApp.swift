import SwiftUI
import CoreData
import Combine

@main struct mySportlyApp: App {
    @UIApplicationDelegateAdaptor(NotificationRouting.self) private var notificationRouting
    /// Built once per process. `@State`'s initial value is evaluated on every
    /// `App` init, and a second store would open a second CloudKit-mirrored
    /// container, which CloudKit refuses to sync.
    @MainActor private static let sharedStore = AppStore(inMemory: ProcessInfo.processInfo.arguments.contains("--demo"), registerBackground: true)
    @State private var store = mySportlyApp.sharedStore
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .preferredColorScheme(colorScheme)
                .task { await store.load() }
                .onOpenURL { AppRouteInbox.queue($0); AppRouteInbox.consume(using: store) }
                .onChange(of: phase) { _, phase in
                    if phase == .background {
                        store.enteredBackground()
                        store.flushVODProgress()
                        store.scheduleSourceRefresh()
                    }
                    if phase == .active {
                        store.clock = .now
                        Task {
                            guard store.catalogReady else { return }
                            store.matchSportsGames()
                            store.refreshSchedules()
                            store.openAI.foregrounded()
                            store.runAIJobsOnForeground()
                            let revision = store.personal.revision
                            await store.personal.refreshCloudStatus()
                            if store.personal.revision != revision { store.rebuild() }
                            await store.resumeInterruptedImport()
                            await store.restoreMissingSources()
                            AppRouteInbox.consume(using: store)
                            await store.refreshDueSources()
                        }
                    }
                }
                .onChange(of: store.refreshSchedule) { _, _ in store.scheduleSourceRefresh() }
                .onChange(of: store.sources) { _, sources in
                    store.scheduleSourceRefresh()
                    // Discard removed providers even if the change arrived from iCloud.
                    if store.vod.state != .idle && store.vod.needsLoad(sources: sources, demo: store.demo) {
                        Task { await store.loadVOD() }
                    }
                }
                .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { date in
                    if phase == .active { store.advanceClock(to: date) }
                }
                .onReceive(NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange)
                    .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)) { _ in
                    Task {
                        if await store.personal.reloadInBackground(), store.catalogReady {
                            store.rebuild()
                            await store.restoreMissingSources()
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSPersistentCloudKitContainer.eventChangedNotification).receive(on: DispatchQueue.main)) { notification in
                    if let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event { store.personal.handleCloudEvent(event) }
                }
                .onReceive(NotificationCenter.default.publisher(for: AppRouteInbox.notification)) { _ in AppRouteInbox.consume(using: store) }
        }
    }
    private var colorScheme: ColorScheme? {
        switch store.personal.value("preferences.appearance", default: "System") { case "Light": .light; case "Dark": .dark; default: nil }
    }
}
