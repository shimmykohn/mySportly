import SwiftUI
import UniformTypeIdentifiers

struct SetupView: View {
    @Environment(AppStore.self) private var store
    @State private var picking = false
    @State private var reading: String?
    @State private var found: ProviderFileImport?
    @State private var problem: String?
    var body: some View {
        NavigationStack {
            List {
                SourceImportProgressSection()
                Section {
                    Label("Live TV, your way", systemImage: "play.tv").font(.title3.bold())
                    Text("Connect your source, choose what matters to you, and turn a crowded catalog into your own lineup.")
                }
                #if os(macOS)
                if store.personal.cloudConfigured && store.personal.cloudRequested && !store.demo {
                    Section("Already use mySportly?") {
                        Text("Your settings and sources appear automatically when iCloud syncs. Saved provider logins come through iCloud Keychain.")
                        MacSyncStatus()
                    }
                }
                #endif
                Section("Make It Yours") {
                    NavigationLink { LocaleSettingsView() } label: { Label("Region and Language", systemImage: "globe") }
                    NavigationLink { InterestsView() } label: { Label("Interests", systemImage: "heart") }
                    Text("Suggested from this device. Change these any time; channels outside your preferences stay available.").font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Button { problem = nil; picking = true } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Import Provider Details")
                                Text("From the email, note, PDF or screenshot your provider sent").font(.footnote).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "doc.text.viewfinder") }
                    }
                    .disabled(reading != nil || store.importingSource != nil)
                    .accessibilityIdentifier("setup-import-details")
                    if let reading {
                        HStack(spacing: 10) { ProgressView(); Text(reading).foregroundStyle(.secondary) }
                            .accessibilityElement(children: .combine).accessibilityIdentifier("setup-import-reading")
                    }
                    if let problem { Text(problem).foregroundStyle(.red) }
                    NavigationLink { SourceForm() } label: { Label("Connect a Source", systemImage: "plus.circle") }
                    Button("Explore Sample Catalog", systemImage: "play.rectangle") { Task { await store.loadDemo(); store.showSetup = false } }
                } footer: { Text("Imported files are read on this device\(ProviderDetailsAI.isAvailable ? ", with Apple Intelligence when needed," : "") and never uploaded. No mySportly account. Your provider connection stays in Keychain. iCloud uses your existing Apple Account when available.") }
            }
            .navigationTitle("Welcome").toolbarTitleDisplayMode(.inline)
            .toolbar {
                if !store.sources.isEmpty || store.demo {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { store.set("setup.complete", true); store.showSetup = false }
                    }
                }
                #if os(macOS)
                if store.sources.isEmpty && !store.demo {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Not Now") { store.showSetup = false }
                    }
                }
                #endif
            }
            .navigationDestination(item: $found) { SourceForm(prefill: $0) }
            .fileImporter(isPresented: $picking, allowedContentTypes: ProviderFileImport.contentTypes) { result in
                switch result {
                case .success(let url):
                    Task {
                        defer { reading = nil }
                        do { found = try await ProviderFileImport.read(url) { reading = $0 } }
                        catch { problem = store.safeError(error) }
                    }
                case .failure(let error): problem = store.safeError(error)
                }
            }
        }
    }
}

struct SourceForm: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var source: TVSource?
    /// Details read from a provider's file on the Welcome screen.
    var prefill: ProviderFileImport?
    @State private var name = ""
    @State private var kind: SourceKind = .xtream
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var guide = ""
    @State private var output = "m3u8"
    @State private var limit = 1
    @State private var filePicker = false
    /// The picker is for a provider's details rather than an M3U file.
    @State private var pickingDetails = false
    @State private var readingFile = false
    @State private var readingDetails: String?
    @State private var detailsMessage: (text: String, problem: Bool)?
    @State private var playlist: String?
    @State private var importedFilename: String?
    @State private var isFile = false
    @State private var error: String?
    @State private var loaded = false
    var body: some View {
        Form {
            Section {
                Button("Fill In from a File", systemImage: "doc.text.viewfinder") { pickingDetails = true; filePicker = true }
                    .disabled(readingDetails != nil || readingFile)
                    .accessibilityIdentifier("source-fill-from-file")
                if let readingDetails {
                    HStack(spacing: 10) { ProgressView(); Text(readingDetails).foregroundStyle(.secondary) }
                        .accessibilityElement(children: .combine)
                }
            } footer: {
                if let detailsMessage {
                    Text(detailsMessage.text).foregroundStyle(detailsMessage.problem ? .red : .secondary)
                        .accessibilityIdentifier("source-fill-result")
                } else {
                    Text("Pick the email, note, PDF or screenshot your provider sent. It’s read on this device\(ProviderDetailsAI.isAvailable ? ", with Apple Intelligence when needed," : "") and never uploaded.")
                }
            }
            Section("Source") {
                TextField("Name", text: $name)
                Picker("Connection", selection: $kind) { Text("Xtream Codes").tag(SourceKind.xtream); Text("M3U Playlist").tag(SourceKind.m3u) }.disabled(source != nil)
                if !isFile { TextField(kind == .xtream ? "Server URL" : "Playlist URL", text: $address).textContentType(.URL).verbatimInput(url: true) }
                if kind == .xtream {
                    TextField("Username", text: $username).textContentType(.username).verbatimInput()
                    SecureField("Password", text: $password).textContentType(.password)
                    Picker("Stream Format", selection: $output) { Text("HLS (.m3u8)").tag("m3u8"); Text("MPEG-TS (.ts)").tag("ts") }
                } else {
                    Button(importedFilename ?? "Import M3U File", systemImage: "doc") { pickingDetails = false; filePicker = true }.disabled(readingFile)
                    if readingFile { ProgressView("Reading playlist…") }
                    if isFile { Button("Use URL Instead") { isFile = false; playlist = nil; importedFilename = nil } }
                }
            }
            Section {
                TextField("Optional XMLTV URL", text: $guide).verbatimInput(url: true)
            } header: { Text("TV Guide") } footer: {
                Text(kind == .xtream ? "Leave blank to use your Xtream provider’s guide automatically. Enter a URL only to replace that guide." : "Leave blank to use the guide linked in your playlist, if supplied. Otherwise add an XMLTV URL.")
            }
            Section { Stepper("Allowed connections: \(limit)", value: $limit, in: 1...8) } footer: { Text("Use the limit in your provider subscription. Xtream may supply it automatically. Watch Two uses an additional connection.") }
            if let error { Section { Text(error).foregroundStyle(.red) } }
            Section { Button(source == nil ? "Connect and Import" : "Save and Refresh", systemImage: "arrow.down.circle") { connect() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || store.importingSource != nil || readingFile || readingDetails != nil) } footer: { Text("Connection details and token-bearing URLs are stored securely. Playback depends on the formats your provider supplies.") }
        }
        .navigationTitle(source == nil ? "Add Source" : source!.name)
        .task { load() }
        .fileImporter(isPresented: $filePicker, allowedContentTypes: pickingDetails ? ProviderFileImport.contentTypes : [UTType(filenameExtension: "m3u") ?? .plainText, UTType(filenameExtension: "m3u8") ?? .plainText, .plainText]) { result in
            if pickingDetails { readDetails(result); return }
            do {
                let url = try result.get()
                readingFile = true
                Task {
                    defer { readingFile = false }
                    do {
                        let text = try await Task.detached(priority: .userInitiated) {
                            let granted = url.startAccessingSecurityScopedResource(); defer { if granted { url.stopAccessingSecurityScopedResource() } }
                            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                            guard size <= 64 * 1024 * 1024 else { throw CatalogError.tooLarge }
                            return try String(contentsOf: url, encoding: .utf8)
                        }.value
                        playlist = text; importedFilename = url.lastPathComponent; isFile = true
                        if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
                    } catch { self.error = store.safeError(error) }
                }
            } catch { self.error = store.safeError(error) }
        }
    }
    private func load() {
        guard !loaded else { return }; loaded = true
        if let prefill { apply(prefill) }
        guard let source else { return }
        name = source.name; kind = source.kind; limit = source.connectionLimit
        do { if let secrets = try KeychainStore.credentials(source.id) { address = secrets.address; username = secrets.username; password = secrets.password; guide = secrets.guideAddress; output = secrets.output; isFile = secrets.isFile; if isFile { importedFilename = "Saved playlist file" } } }
        catch { self.error = error.localizedDescription }
    }
    private func readDetails(_ result: Result<URL, Error>) {
        detailsMessage = nil
        switch result {
        case .success(let url):
            Task {
                defer { readingDetails = nil }
                do { apply(try await ProviderFileImport.read(url) { readingDetails = $0 }) }
                catch { detailsMessage = (store.safeError(error), true) }
            }
        case .failure(let error): detailsMessage = (store.safeError(error), true)
        }
    }
    /// Puts what the file said into the fields, for the user to check.
    private func apply(_ found: ProviderFileImport) {
        let details = found.details
        var filled: [String] = []
        let blankName = name.trimmingCharacters(in: .whitespaces).isEmpty
        if blankName, let suggested = details.name { name = suggested; filled.append("name") }
        if details.hasXtreamField, source == nil || kind == .xtream {
            if source == nil { kind = .xtream; isFile = false; playlist = nil; importedFilename = nil }
            if let server = details.server { address = server; filled.append("server") }
            if let user = details.username { username = user; filled.append("username") }
            if let pass = details.password { password = pass; filled.append("password") }
        } else if let text = found.playlist, source == nil || kind == .m3u {
            kind = .m3u; playlist = text; importedFilename = found.filename; isFile = true; filled.append("playlist")
        } else if let url = details.playlistURL, source == nil || kind == .m3u {
            kind = .m3u; isFile = false; playlist = nil; importedFilename = nil; address = url; filled.append("playlist address")
        } else if source != nil {
            detailsMessage = ("\(found.filename) has \(kind == .xtream ? "an M3U playlist" : "an Xtream login"), but this source connects with \(kind == .xtream ? "Xtream Codes" : "an M3U playlist").", true)
            return
        }
        if let guideURL = details.guideURL { guide = guideURL; filled.append("TV guide") }
        if let connections = details.connections { limit = min(8, connections); filled.append("connections") }
        error = nil
        var message = filled.isEmpty ? "Nothing new was found in \(found.filename)."
            : "Filled in the \(ListFormatter.localizedString(byJoining: filled)) from \(found.filename)\(found.usedAppleIntelligence ? " with Apple Intelligence" : ""). Check them, then connect."
        let missing = kind == .xtream ? details.missingLogin : []
        if !missing.isEmpty {
            message += " Couldn’t find the \(ListFormatter.localizedString(byJoining: missing))."
            if let note = found.note { message += " " + note }
        }
        detailsMessage = (message, filled.isEmpty)
    }
    private func connect() {
        do {
            if !isFile { _ = try HTTPClient.url(address) }
            if !guide.isEmpty { _ = try HTTPClient.url(guide) }
            if kind == .xtream && (username.isEmpty || password.isEmpty) { error = "Enter the provider username and password."; return }
            var source = source ?? TVSource(name: name, kind: kind)
            source.name = name.trimmingCharacters(in: .whitespaces); source.connectionLimit = limit; source.host = URL(string: address)?.host ?? "Imported file"
            store.connect(source, secrets: SourceSecrets(address: address, username: username, password: password, guideAddress: guide, output: output, isFile: isFile), playlist: playlist)
            dismiss()
        } catch { self.error = store.safeError(error) }
    }
}

struct SourcesView: View {
    @Environment(AppStore.self) private var store
    @State private var remove: TVSource?
    var body: some View {
        List {
            SourceImportProgressSection()
            ForEach(store.sources) { source in
                NavigationLink { SourceForm(source: source) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.name).font(.headline)
                        Text("\(store.sourceChannelCounts[source.id, default: 0]) channels · \(source.host)").font(.subheadline).foregroundStyle(.secondary)
                        if store.waitingForKeychain.contains(source.id) {
                            Label("Waiting for iCloud Keychain", systemImage: "key").font(.caption).foregroundStyle(.secondary)
                        }
                        if let date = store.catalog.refreshed[source.id] {
                            Text("Updated \(date.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                                .accessibilityIdentifier("source-refresh-date")
                                .accessibilityValue(date.formatted(.iso8601))
                        }
                    }
                }
                .swipeActions {
                    Button("Remove", role: .destructive) { remove = source }
                    Button("Refresh", systemImage: "arrow.clockwise") { store.refresh(source) }
                }
                .contextMenu {
                    Button("Refresh", systemImage: "arrow.clockwise") { store.refresh(source) }
                        .disabled(store.importingSource != nil)
                    Button("Remove Source", systemImage: "trash", role: .destructive) { remove = source }
                }
            }
            NavigationLink { SourceForm() } label: { Label("Add Source", systemImage: "plus") }
        }
        .navigationTitle("Sources")
        .confirmationDialog("Remove this source?", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }), titleVisibility: .visible) {
            if let source = remove { Button("Remove \(source.name)", role: .destructive) { Task { await store.removeSource(source); remove = nil } } }
        } message: { Text("This removes the catalog and connection details.") }
    }
}
