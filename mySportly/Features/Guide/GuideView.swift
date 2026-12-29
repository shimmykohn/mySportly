import SwiftUI

struct GuideView: View {
    @Environment(AppStore.self) private var store
    #if os(macOS)
    @AppStorage("guideTimeline") private var timeline = true
    private let supportsTimeline = true
    #else
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var timeline = false
    private var supportsTimeline: Bool { sizeClass == .regular }
    #endif
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var chosenDate = Date.now
    @State private var followsNow = true
    @State private var filter = "For You"
    @State private var query = ""
    @State private var visibleChannelCount = 100
    @State private var browser = ChannelBrowser()
    @State private var sheet: GuideSheet?
    private enum GuideSheet: String, Identifiable { case filters, time; var id: String { rawValue } }
    private var date: Date { followsNow ? store.clock : chosenDate }
    private var withListingsOnly: Bool { store.personal.value("preferences.guideWithListings", default: true) }
    private struct RequestID: Equatable { let browse: BrowseTaskID; let history: Int; let date: Date? }
    @State private var coverage: (revision: Int, date: Date, ids: Set<String>)?
    private var request: ChannelBrowseRequest {
        var request = ChannelBrowseRequest()
        request.query = query; request.collapseVariants = true; request.excludeInactive = true
        request.audience = store.audience
        request.ranked = filter == "For You"; request.favoritesOnly = filter == "Favorites"
        request.sportsOnly = filter == "Sports"; request.preferredLanguagesOnly = filter == "Languages"
        return request
    }
    var body: some View {
        let matchingChannels = browser.channels
        let visibleChannels = Array(matchingChannels.prefix(visibleChannelCount))
        Group {
            if timeline && supportsTimeline && !typeSize.isAccessibilitySize && !visibleChannels.isEmpty {
                #if os(macOS)
                VStack(spacing: 0) {
                    guideSummary.padding()
                    MacGuideTimeline(channels: visibleChannels, date: date) {
                        moreChannels(total: matchingChannels.count)
                    }
                }
                #else
                ScrollView {
                    guideSummary.padding()
                    GuideTimeline(channels: visibleChannels, date: date)
                    moreChannels(total: matchingChannels.count).padding()
                }
                #endif
            } else {
                List {
                    if browser.loading || store.preparingCatalog { ProgressView("Preparing guide…") }
                    #if os(iOS)
                    if store.demo { Label("Sample guide", systemImage: "info.circle").font(.caption).foregroundStyle(.secondary) }
                    #endif
                    if !store.preparingCatalog && !store.loading && store.channels.isEmpty {
                        ContentUnavailableView("Connect a Source", systemImage: "list.bullet.rectangle", description: Text("Your provider’s guide appears here after import."))
                    } else if !browser.loading && !store.preparingCatalog && matchingChannels.isEmpty {
                        ContentUnavailableView {
                            Label("No Matching Listings", systemImage: "list.bullet.rectangle")
                        } description: { Text("Try another time or adjust your guide filters.") }
                        actions: { Button("Guide Filters") { sheet = .filters } }
                    }
                    Section {
                        // Numbered sets (NFL 01 … NFL 16) fold into one row.
                        ForEach(store.collapseFamilies(visibleChannels) { $0 }) { entry in
                            switch entry {
                            case .single(let channel): GuideChannelLink(channel: channel, date: date)
                            case .family(let name, let members):
                                NavigationLink { GuideFamilyView(name: name, channels: members, date: date) } label: {
                                    let live = members.filter { store.now(on: $0) != nil }.count
                                    VStack(alignment: .leading, spacing: 4) {
                                        Label(name, systemImage: "square.stack.3d.up.fill").font(.headline)
                                        Text(live > 0 ? "\(members.count) channels · \(live) on now" : "\(members.count) channels")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                                .accessibilityIdentifier("guide-family-\(name)")
                            }
                        }
                        moreChannels(total: matchingChannels.count)
                    } header: { guideSummary }
                }
            }
        }
        .navigationTitle("Guide")
        .searchable(text: $query, placement: .catalogSearch, prompt: "Search channels")
        .toolbar {
            #if os(macOS)
            ToolbarItem {
                Picker("Guide Layout", selection: $timeline) {
                    Label("List", systemImage: "list.bullet").tag(false)
                    Label("Timeline", systemImage: "rectangle.split.3x3").tag(true)
                }
                .pickerStyle(.segmented)
                .labelStyle(.iconOnly)
                .help("Switch between list and timeline")
                .accessibilityIdentifier("guide-layout")
            }
            #endif
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Now") { followsNow = true; store.clock = .now }
                    Button("Tonight") {
                        chosenDate = max(store.clock, Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: store.clock) ?? store.clock)
                        followsNow = false
                    }
                    Button("Choose Date and Time", systemImage: "calendar") { sheet = .time }
                } label: { Label(followsNow ? "Now" : date.formatted(date: .omitted, time: .shortened), systemImage: "calendar") }
                .accessibilityLabel("Guide Time")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Guide Filters", systemImage: filter == "For You" ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") { sheet = .filters }
            }
        }
        .sheet(item: $sheet) { selection in
            NavigationStack {
                Form {
                    if selection == .filters {
                        Section("Channels") {
                            LineupScopeControl()
                            Picker("Filter", selection: $filter) { ForEach(["For You", "All", "Favorites", "Sports", "Languages"], id: \.self) { Text($0) } }
                            Toggle("Only Channels with Listings", isOn: Binding(get: { withListingsOnly }, set: { store.set("preferences.guideWithListings", $0) }))
                        }
                        #if os(iOS)
                        if supportsTimeline { Section("Layout") { Toggle("Timeline", isOn: $timeline) } }
                        #endif
                    } else {
                        DatePicker("Guide Time", selection: Binding(get: { date }, set: { chosenDate = $0; followsNow = false }), displayedComponents: [.date, .hourAndMinute])
                        Button("Return to Now") { followsNow = true; store.clock = .now; sheet = nil }
                    }
                }
                .navigationTitle(selection == .filters ? "Guide Filters" : "Guide Time")
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Close", systemImage: "xmark") { sheet = nil }.labelStyle(.iconOnly).tint(.primary).accessibilityIdentifier("close-guide-options")
                    }
                }
            }
            .catalogSheet(width: 460, height: selection == .filters ? 320 : 200)
            .presentationDetents([.large])
        }
        .onChange(of: query) { _, _ in visibleChannelCount = 100 }
        .onChange(of: filter) { _, _ in visibleChannelCount = 100 }
        .task(id: RequestID(browse: BrowseTaskID(revision: store.queryRevision, request: request, preferences: store.personal.preferenceRevision),
                            history: request.ranked ? store.personal.historyRevision : 0, date: withListingsOnly ? date : nil)) {
            do {
                let request = request
                if !request.query.isEmpty { try await Task.sleep(for: .milliseconds(160)) }
                let date = date, index = store.queryIndex, revision = store.guideRevision
                let matching: Set<String>?
                if !withListingsOnly { matching = nil }
                else if let coverage, coverage.revision == revision && coverage.date == date { matching = coverage.ids }
                else {
                    let ids = try await catalogWork { try index?.channelsWithListings(from: date, to: date + 6 * 3600) ?? [] }
                    try Task.checkCancellation()
                    coverage = (revision, date, ids)
                    matching = ids
                }
                try Task.checkCancellation()
                await browser.update(directory: store.directory, request: request, preferences: store.recommendationPreferences,
                                     matchingIDs: matching, debounce: false)
            } catch { }
        }
    }
    private var guideSummary: some View {
        HStack {
            Text(followsNow ? "Now & Next" : date.formatted(date: .abbreviated, time: .shortened))
            #if os(macOS)
            if store.demo { Label("Sample guide", systemImage: "info.circle").font(.caption) }
            #endif
            Spacer()
            Text("\(browser.channels.count) Channels").accessibilityIdentifier("guide-channel-count").accessibilityValue(String(browser.channels.count))
        }.font(.subheadline).foregroundStyle(.secondary)
    }
    @ViewBuilder private func moreChannels(total: Int) -> some View {
        if total > visibleChannelCount { Button("Show More Channels", systemImage: "plus") { visibleChannelCount += 100 } }
    }
}

private struct GuideChannelLink: View {
    let channel: Channel
    let date: Date
    var body: some View {
        NavigationLink { ChannelScheduleView(channel: channel, date: date) } label: {
            GuideChannelRow(channel: channel, date: date)
        }
        .accessibilityIdentifier("guide-channel-\(channel.id)")
        .contextMenu { ChannelActions(channel: channel) }
    }
}

/// A numbered set's channels, each with what's on.
private struct GuideFamilyView: View {
    let name: String
    let channels: [Channel]
    let date: Date
    var body: some View {
        List(channels) { GuideChannelLink(channel: $0, date: date) }
            .navigationTitle(name)
            .toolbarTitleDisplayMode(.inline)
    }
}

private struct GuideChannelRow: View {
    @Environment(AppStore.self) private var store
    let channel: Channel
    let date: Date
    var body: some View {
        let programs = store.programs(for: channel).filter { $0.end > date && $0.start < date + 6 * 3600 && !ListingAvailability.isPlaceholderProgram($0.title) }
        VStack(alignment: .leading, spacing: 4) {
            Text(store.name(channel)).font(.subheadline).foregroundStyle(.secondary)
            if let current = programs.first {
                Text(current.start > date ? "Later · \(current.title)" : current.title).font(.headline).lineLimit(2)
                Text("\(current.start.formatted(date: .omitted, time: .shortened)) – \(current.end.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                if let next = programs.dropFirst().first { Text("Next · \(next.title)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            } else { Text("No listings available").foregroundStyle(.secondary) }
        }.accessibilityElement(children: .combine)
    }
}

struct ChannelScheduleView: View {
    @Environment(AppStore.self) private var store
    let channel: Channel
    let date: Date
    var body: some View {
        let programs = store.programs(for: channel).filter { $0.end > date && $0.start < date + 24 * 3600 && !ListingAvailability.isPlaceholderProgram($0.title) }
        List {
            Section {
                Button("Watch Channel", systemImage: "play.fill") { store.play(channel) }
            }
            Section("Schedule") {
                ForEach(programs) { program in NavigationLink { ProgramDetailView(program: program, channel: channel) } label: { ProgramRow(program: program) }.contextMenu { ProgramActions(program: program, channel: channel) } }
                if programs.isEmpty { Text("No guide listings for this time.").foregroundStyle(.secondary) }
            }
            Section { NavigationLink("Guide Mapping") { GuideMappingView(channel: channel) } }
        }.navigationTitle(store.name(channel)).toolbarTitleDisplayMode(.inline)
    }
}

struct ProgramRow: View {
    @Environment(AppStore.self) private var store
    let program: GuideProgram
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(program.title).font(.headline)
            Text("\(program.start.formatted(date: .omitted, time: .shortened)) – \(program.end.formatted(date: .omitted, time: .shortened))").font(.subheadline).foregroundStyle(.secondary)
            if program.isLive(at: store.clock) {
                ProgressView(value: min(1, max(0, store.clock.timeIntervalSince(program.start) / program.end.timeIntervalSince(program.start))))
                    .accessibilityLabel("Program progress")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The long-press actions for a listing: watch it if it's on, or keep its channel.
struct ProgramActions: View {
    @Environment(AppStore.self) private var store
    let program: GuideProgram; let channel: Channel
    var body: some View {
        let favorite = store.flag(channel, "favorite")
        if program.isLive(at: store.clock) { Button("Watch Live", systemImage: "play") { store.play(channel) } }
        Button(favorite ? "Remove Favorite" : "Favorite Channel", systemImage: favorite ? "heart.slash" : "heart") { store.toggle(channel, "favorite") }
    }
}

struct GuideTimeline: View {
    @Environment(AppStore.self) private var store
    let channels: [Channel]; let date: Date
    var body: some View {
        ScrollView(.horizontal) {
            LazyVStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 0) {
                    Text("Channel").frame(width: 160, alignment: .leading)
                    ForEach(0..<6) { hour in Text(date.addingTimeInterval(Double(hour * 3600)), style: .time).frame(width: 120, alignment: .leading) }
                }.font(.caption).foregroundStyle(.secondary)
                ForEach(channels) { channel in
                    HStack(spacing: 0) {
                        Button(store.name(channel)) { store.play(channel) }.frame(width: 160, alignment: .leading).lineLimit(3)
                            .contextMenu { ChannelActions(channel: channel) }
                        ZStack(alignment: .leading) {
                            ForEach(store.programs(for: channel).filter { $0.end > date && $0.start < date.addingTimeInterval(21600) }) { program in
                                let start = max(0, program.start.timeIntervalSince(date) / 30)
                                let end = min(720, program.end.timeIntervalSince(date) / 30)
                                NavigationLink { ProgramDetailView(program: program, channel: channel) } label: {
                                    Text(program.title).font(.subheadline).lineLimit(3).frame(width: max(1, end - start - 4), height: 70, alignment: .leading)
                                        .background(.quaternary, in: .rect(cornerRadius: 6)).clipped()
                                }.buttonStyle(.plain).contextMenu { ProgramActions(program: program, channel: channel) }.offset(x: start)
                            }
                        }.frame(width: 720, height: 80, alignment: .leading)
                    }
                }
            }.padding()
        }
        .accessibilityLabel("Six-hour program timeline. Switch to the list for larger text.")
    }
}

struct GuideMappingView: View {
    @Environment(AppStore.self) private var store
    let channel: Channel
    @State private var guideID = ""
    @State private var offset = 0
    @State private var search = ""
    @State private var loaded = false
    var body: some View {
        Form {
            Section("Time Correction") {
                Stepper("Offset: \(offset) minutes", value: $offset, in: -1440...1440, step: 15)
                Text("Adjust only if this channel’s guide is shifted. Program times already use your device’s time zone.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Channel Mapping") {
                if store.personal.has(store.key(channel, "guideID")) {
                    Label("Your saved mapping", systemImage: "person.crop.circle")
                } else if let match = store.guideMatches[channel.id] {
                    Label("Matched on This Device", systemImage: "link")
                    Text(match.reason + ". No AI was used.").font(.footnote).foregroundStyle(.secondary)
                } else { Text("Using the provider’s guide ID").foregroundStyle(.secondary) }
                TextField("Guide Channel ID", text: $guideID).verbatimInput()
                TextField("Find a guide channel", text: $search)
                ForEach(store.guideIDs(for: channel.sourceID).filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }.prefix(100), id: \.self) { id in
                    Button { guideID = id } label: { HStack { Text(id); Spacer(); if id == guideID { Image(systemName: "checkmark") } } }
                }
            }
            Section {
                Button("Save Mapping") { store.saveGuideMapping(channel, guideID: guideID, offset: offset) }
                Button("Use Automatic Mapping") { store.saveGuideMapping(channel, guideID: nil, offset: nil); guideID = store.automaticGuideID(for: channel); offset = 0 }
                Button("Use Provider ID Only") { store.saveGuideMapping(channel, guideID: channel.guideID, offset: nil); guideID = channel.guideID; offset = 0 }
            }
        }
        .navigationTitle("Guide Mapping")
        .task { guard !loaded else { return }; loaded = true; guideID = store.guideID(for: channel); offset = store.personal.value(store.key(channel, "guideOffset"), default: 0) }
    }
}

struct ProgramDetailView: View {
    @Environment(AppStore.self) private var store
    let program: GuideProgram; let channel: Channel
    var body: some View {
        List {
            Section {
                if let image = program.image {
                    ArtworkImage(url: image, pixels: 800) { phase in
                        if let image = phase.image { image.resizable().scaledToFit() }
                        else { Image(systemName: "tv").foregroundStyle(.secondary) }
                    }.frame(maxHeight: 220).accessibilityHidden(true)
                }
                Text(program.title).font(.title3.bold())
                Text(store.name(channel)).foregroundStyle(.secondary)
                Text(program.start.formatted(date: .complete, time: .shortened))
                Text("Until \(program.end.formatted(date: .omitted, time: .shortened))").font(.subheadline).foregroundStyle(.secondary)
                if program.isLive(at: store.clock) { Button("Watch Live", systemImage: "play.fill") { store.play(channel) } }
            }
            if !program.summary.isEmpty { Section { Text(program.summary).textSelection(.enabled) } }
        }
        .navigationTitle("Program").toolbarTitleDisplayMode(.inline)
    }
}
