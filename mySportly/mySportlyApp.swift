import SwiftUI
import CoreData
import Combine

@main struct mySportlyApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(NotificationRouting.self) private var notificationRouting
    @State private var lastForegroundRefresh = Date.now
    #else
    @UIApplicationDelegateAdaptor(NotificationRouting.self) private var notificationRouting
    #endif
    /// Built once per process. `@State`'s initial value is evaluated on every
    /// `App` init, and a second store would open a second CloudKit-mirrored
    /// container, which CloudKit refuses to sync.
    @MainActor private static let sharedStore = AppStore(inMemory: AppStore.useDemoProfile, registerBackground: true)
    @State private var store = mySportlyApp.sharedStore
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        #if os(macOS)
        Window("mySportly", id: MacWindow.library) {
            library
                .frame(minWidth: 740, minHeight: 480)
                .formStyle(.grouped)
                .onAppear { notificationRouting.onTerminate = { Self.sharedStore.flushVODProgress() } }
        }
        .defaultSize(width: 1180, height: 780)
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: ["*"])
        .commands {
            SidebarCommands()
            MacCommands(store: store)
        }

        Window("Player", id: MacWindow.player) {
            MacPlayerWindow().environment(store)
        }
        .commandsRemoved()
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .defaultSize(width: 960, height: 640)
        .windowResizability(.contentMinSize)

        Settings {
            NavigationStack { SettingsView() }
                .formStyle(.grouped)
                .frame(width: 560, height: 540)
                .environment(store)
                .preferredColorScheme(colorScheme)
        }
        #else
        WindowGroup { library }
        #endif
    }

    private var library: some View {
        ContentView()
            .environment(store)
            .preferredColorScheme(colorScheme)
            .task { await store.load() }
            .onOpenURL { AppRouteInbox.queue($0); AppRouteInbox.consume(using: store) }
            .onChange(of: phase) { _, phase in
                if phase == .background {
                    #if os(iOS)
                    store.enteredBackground()
                    #endif
                    store.flushVODProgress()
                    store.scheduleSourceRefresh()
                }
                if phase == .active {
                    #if os(macOS)
                    // Switching apps gives the Mac focus frequently. Imports and
                    // scheduled refreshes already keep running while it is away.
                    AppRouteInbox.consume(using: store)
                    guard store.routingReady, !store.demo,
                          Date.now.timeIntervalSince(lastForegroundRefresh) >= 60 else { return }
                    lastForegroundRefresh = .now
                    #endif
                    store.clock = .now
                    Task {
                        guard store.catalogReady else { return }
                        store.matchSportsGames()
                        store.refreshSchedules()
                        store.openAI.foregrounded()
                        store.runAIJobsOnForeground()
                        await store.refreshPersonalChoices(checkAccount: true)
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
                #if os(macOS)
                // Another app can have keyboard focus while the guide is visible.
                if NSApp.occlusionState.contains(.visible) { store.advanceClock(to: date) }
                #else
                if phase == .active { store.advanceClock(to: date) }
                #endif
            }
            .onReceive(personalChanges) { _ in
                Task {
                    await store.refreshPersonalChoices()
                    await store.restoreMissingSources()
                }
            }
            #if os(macOS)
            .task(id: store.waitingForKeychain) {
                // Keychain sync can lag behind the source records. Retry the
                // local lookup without requiring another launch or refocus.
                guard !store.waitingForKeychain.isEmpty else { return }
                for interval in [5, 15, 40, 90] {
                    do { try await Task.sleep(for: .seconds(interval)) } catch { return }
                    guard !store.demo, store.personal.cloudRequested else { return }
                    await store.restoreMissingSources()
                }
            }
            #endif
            .onReceive(NotificationCenter.default.publisher(for: NSPersistentCloudKitContainer.eventChangedNotification).receive(on: DispatchQueue.main)) { notification in
                if let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event { store.personal.handleCloudEvent(event) }
            }
            .onReceive(NotificationCenter.default.publisher(for: AppRouteInbox.notification)) { _ in AppRouteInbox.consume(using: store) }
    }

    /// Import completion can arrive before or after a store-change notice.
    /// Coalesce them to avoid decoding the same event history for each batch.
    private var personalChanges: some Publisher<Notification, Never> {
        let center = NotificationCenter.default
        return center.publisher(for: .NSPersistentStoreRemoteChange)
            .merge(with: center.publisher(for: NSPersistentCloudKitContainer.eventChangedNotification).filter { note in
                guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event else { return false }
                return event.type == .import && event.succeeded && event.endDate != nil
            })
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
    }

    private var colorScheme: ColorScheme? {
        switch store.personal.value("preferences.appearance", default: "System") { case "Light": .light; case "Dark": .dark; default: nil }
    }
}
