import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        Form {
            Section {
                NavigationLink { SourcesView() } label: { Label("Sources", systemImage: "antenna.radiowaves.left.and.right") }
                NavigationLink { LocaleSettingsView() } label: { Label("Region and Language", systemImage: "globe") }
                NavigationLink { DownloadsSettingsView() } label: { Label("Downloads", systemImage: "arrow.down.circle") }
                    .accessibilityIdentifier("downloads-settings")
                Picker("Appearance", selection: preference("preferences.appearance", fallback: "System")) { ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) } }
            }
            Section {
                Picker("Streaming Quality", selection: Binding(get: { store.playback.quality }, set: { store.set("preferences.streamQuality", $0.rawValue) })) {
                    ForEach(StreamQuality.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                NavigationLink { PerformanceView() } label: { Label("Performance", systemImage: "gauge.with.dots.needle.50percent") }
                    .accessibilityIdentifier("performance-settings")
            } header: { Text("Playback") } footer: {
                Text("Quality applies when an HLS stream offers multiple resolutions. Choosing a lower limit can help on a slower connection.")
            }
            Section("iCloud") {
                Toggle("Sync Personal Choices", isOn: Binding(get: { store.personal.cloudRequested }, set: { store.personal.requestCloudSync($0) }))
                if store.personal.syncChangeNeedsRelaunch { Label("Takes effect the next time you open the app.", systemImage: "info.circle").font(.footnote) }
                #if os(macOS)
                MacSyncStatus()
                #else
                Text(store.personal.cloudStatus).foregroundStyle(.secondary)
                #endif
            }
            Section {
                NavigationLink { OpenAIKeyView() } label: { Label("OpenAI", systemImage: "sparkles") }.accessibilityIdentifier("openai-settings")
                NavigationLink { TMDBKeyView() } label: { Label("TMDB", systemImage: "film") }.accessibilityIdentifier("tmdb-settings")
            }
            Section { NavigationLink { AcknowledgementsView() } label: { Label("Acknowledgements", systemImage: "doc.text") } }
        }
        .navigationTitle("Settings")
    }
    private func preference<T: Codable>(_ key: String, fallback: T) -> Binding<T> { Binding(get: { store.personal.value(key, default: fallback) }, set: { store.set(key, $0) }) }
}

#if os(macOS)
/// Show the local result of sync, separately from the account connection.
struct MacSyncStatus: View {
    @Environment(AppStore.self) private var store
    @State private var checking = false

    var body: some View {
        let profile = store.personal
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if checking || profile.isSyncing { ProgressView().controlSize(.small) }
                Text(profile.cloudStatus).foregroundStyle(.secondary)
                if profile.cloudConfigured && profile.cloudRequested && !store.demo {
                    Spacer()
                    Button("Check iCloud") {
                        checking = true
                        Task {
                            defer { checking = false }
                            await store.checkCloudAndRestore()
                        }
                    }
                    .disabled(checking || !store.catalogReady || store.importingSource != nil)
                    .help("Check the iCloud account, reload personal choices and look for saved connections in Keychain")
                    .accessibilityIdentifier("check-icloud")
                }
            }
            if profile.cloudConfigured && !store.demo {
                if !store.sources.isEmpty || !store.sportsLibrary.isEmpty || profile.preferenceRevision > 0 {
                    Text("On this Mac · ^[\(store.sources.count) source](inflect: true) · ^[\(store.favorites.count) favorite](inflect: true) · \(store.sportsLibrary.count) teams and leagues")
                        .font(.callout)
                        .accessibilityIdentifier("mac-profile-summary")
                }
                if !store.waitingForKeychain.isEmpty {
                    Label("Waiting for iCloud Keychain. You can also enter connection details in Sources.", systemImage: "key")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}
#endif

struct LocaleSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var addLanguage = false
    @State private var addRegion = false
    var body: some View {
        List {
            Section {
                LineupScopeControl()
                Toggle("Include Unknown Languages", isOn: Binding(get: { store.audience.includeUnknownLanguage }, set: { store.set("preferences.includeUnknownLanguage", $0) }))
            } header: { Text("Your Everyday Lineup") } footer: {
                Text("My Lineup filters Live, Guide, Sports, and Search by your selected regions and languages. A known different language is excluded. Unknown languages can be included when the region matches; an unknown region stays in Unclassified. Choose All Channels in the filter menu to browse everything. Your saved Library remains available.")
            }
            Section {
                ForEach(store.languages, id: \.self) { code in
                    let name = Locale.current.localizedString(forLanguageCode: code) ?? code
                    HStack {
                        Text(name)
                        #if os(macOS)
                        Spacer()
                        Button("Move Up", systemImage: "chevron.up") { moveLanguage(code, by: -1) }
                            .disabled(code == store.languages.first).help("Move \(name) up")
                        Button("Move Down", systemImage: "chevron.down") { moveLanguage(code, by: 1) }
                            .disabled(code == store.languages.last).help("Move \(name) down")
                        Button("Remove", systemImage: "minus.circle") {
                            store.set("preferences.languages", store.languages.filter { $0 != code })
                        }
                        .help("Remove \(name)")
                        #endif
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
                    .onMove { from, to in var values = store.languages; values.move(fromOffsets: from, toOffset: to); store.set("preferences.languages", values) }
                    .onDelete { indices in var values = store.languages; values.remove(atOffsets: indices); store.set("preferences.languages", values) }
                Button("Add Language") { addLanguage = true }
            } header: { Text("Preferred Channel Languages") } footer: { Text("Order languages by preference. This does not prove which audio tracks a stream supplies.") }
            Section("Preferred Regions") {
                ForEach(store.regions, id: \.self) { code in
                    let name = Locale.current.localizedString(forRegionCode: code) ?? code
                    HStack {
                        Text(name)
                        #if os(macOS)
                        Spacer()
                        Button("Remove", systemImage: "minus.circle") {
                            store.set("preferences.regions", store.regions.filter { $0 != code })
                        }
                        .help("Remove \(name)").labelStyle(.iconOnly).buttonStyle(.borderless)
                        #endif
                    }
                }
                    .onDelete { indices in var values = store.regions; values.remove(atOffsets: indices); store.set("preferences.regions", values) }
                Button("Add Region") { addRegion = true }
                Text("Regions describe channel editions, not your GPS location. English alone does not mean United States.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Playback") {
                Picker("Preferred Audio", selection: Binding(get: { store.personal.value("preferences.audioLanguage", default: store.languages.first ?? "en") }, set: { store.set("preferences.audioLanguage", $0) })) {
                    ForEach(Array(Set(store.languages + ["en"])).sorted(), id: \.self) { Text(Locale.current.localizedString(forLanguageCode: $0) ?? $0).tag($0) }
                }
            }
        }
        .navigationTitle("Region and Language")
        #if os(iOS)
        .toolbar { EditButton() }
        #endif
        .sheet(isPresented: $addLanguage) { CodePicker(title: "Add Language", codes: Locale.LanguageCode.isoLanguageCodes.map(\.identifier), label: { Locale.current.localizedString(forLanguageCode: $0) ?? $0 }) { code in if !store.languages.contains(code) { store.set("preferences.languages", store.languages + [code]) } } }
        .sheet(isPresented: $addRegion) { CodePicker(title: "Add Region", codes: Locale.Region.isoRegions.map(\.identifier), label: { Locale.current.localizedString(forRegionCode: $0) ?? $0 }) { code in if !store.regions.contains(code) { store.set("preferences.regions", store.regions + [code]) } } }
    }

    #if os(macOS)
    private func moveLanguage(_ code: String, by distance: Int) {
        var values = store.languages
        guard let index = values.firstIndex(of: code), values.indices.contains(index + distance) else { return }
        values.swapAt(index, index + distance)
        store.set("preferences.languages", values)
    }
    #endif
}

struct CodePicker: View {
    @Environment(\.dismiss) private var dismiss
    let title: String; let codes: [String]; let label: (String) -> String; let choose: (String) -> Void
    @State private var search = ""
    var body: some View {
        NavigationStack {
            List(codes.filter { search.isEmpty || label($0).localizedCaseInsensitiveContains(search) || $0.localizedCaseInsensitiveContains(search) }.sorted { label($0) < label($1) }, id: \.self) { code in
                Button(label(code)) { choose(code); dismiss() }.foregroundStyle(.primary)
            }
            .searchable(text: $search, placement: .catalogSearch).navigationTitle(title).toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .catalogSheet()
    }
}

struct InterestsView: View {
    @Environment(AppStore.self) private var store
    private var categories: [String] {
        Array(Set(ChannelCategory.allCases.filter { $0 != .unknown }.map(\.rawValue) + store.categories.filter { $0 != "Unsorted" })).sorted()
    }
    var body: some View {
        Form {
            Section { NavigationLink("Teams and Leagues") { FollowPicker() } }
            Section("Interests") {
                ForEach(categories, id: \.self) { category in
                    Toggle(category, isOn: Binding(get: { store.interests.contains(category) }, set: { include in
                        store.set("preferences.interests", include ? Array(Set(store.interests + [category])).sorted() : store.interests.filter { $0 != category })
                    })).accessibilityIdentifier("interest-\(category)")
                }
            }
        }.navigationTitle("Interests and Sports")
    }
}


/// A short, shareable report kept in memory. Build each row from an explicit
/// allowlist so neither provider credentials nor viewing history can leak.
private struct PerformanceView: View {
    @Environment(AppStore.self) private var store

    private struct Reading: Identifiable {
        let label: String
        let value: String
        var id: String { label }
        init(_ label: String, _ value: String) { self.label = label; self.value = value }
        init(_ label: String, ms: Int?) { self.init(label, ms.map { "\($0) ms" } ?? "—") }
    }

    private func readings(_ timing: PlaybackTiming?) -> [Reading] {
        guard let timing else { return [] }
        return [
            Reading("Type", timing.live ? "Live" : "On demand"),
            Reading("Player shown", ms: timing.presentationMilliseconds),
            Reading("Address ready", ms: timing.addressMilliseconds),
            Reading("Stream ready", ms: timing.readyMilliseconds),
            Reading("Playing", ms: timing.playingMilliseconds),
            Reading("First video frame", ms: timing.frameMilliseconds),
            Reading("Stalls", "\(timing.stalls)"),
            Reading("Reconnects", "\(timing.reconnects)")
        ]
    }

    private func rows(_ values: [Reading]) -> some View {
        ForEach(values) { value in LabeledContent(value.label, value: value.value).monospacedDigit() }
    }

    var body: some View {
        let launch = [
            Reading("Build", Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"),
            Reading("First interaction ready", ms: store.launchTimeline.milliseconds(to: .firstInteractive)),
            Reading("Catalog ready", ms: store.launchTimeline.milliseconds(to: .catalogPrepared)),
            Reading("Channels", "\(store.channels.count)"),
            Reading("Guide listings", "\(store.catalog.programs.count)")
        ]
        let primary = readings(store.playback.timing)
        let secondary = readings(store.secondPlayback.timing)
        List {
            Section("App Launch") { rows(launch) }
            Section {
                if primary.isEmpty { Text("Open a stream to see its timings here.").foregroundStyle(.secondary) }
                else { rows(primary) }
            } header: { Text("Last Playback") } footer: {
                Text("Times start when you select or retry a stream. Opening the player and preparing the address can overlap. A dash means the app hasn’t measured that step. The first frame requires a visible video view.")
            }
            if !secondary.isEmpty { Section("Last Second Stream") { rows(secondary) } }
            Section {
                ShareLink(item: report(launch, primary, secondary)) {
                    Label("Share Timings", systemImage: "square.and.arrow.up")
                }
            } footer: { Text("These numbers stay on this device until you share them. The report leaves out titles, channel names, addresses and sign-in details.") }
        }.navigationTitle("Performance").toolbarTitleDisplayMode(.inline)
    }

    private func report(_ launch: [Reading], _ primary: [Reading], _ secondary: [Reading]) -> String {
        [("mySportly", launch), ("Playback", primary), ("Second stream", secondary)]
            .filter { !$0.1.isEmpty }
            .map { title, values in ([title] + values.map { "\($0.label) \($0.value)" }).joined(separator: "\n") }
            .joined(separator: "\n\n")
    }
}
