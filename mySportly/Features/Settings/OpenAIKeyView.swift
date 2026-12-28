import SwiftUI

/// Settings → OpenAI: paste, replace or remove the key, and see its status.
struct OpenAIKeyView: View {
    @Environment(AppStore.self) private var store
    @State private var key = ""
    @State private var error: String?

    var body: some View {
        let openAI = store.openAI
        Form {
            Section {
                LabeledContent("Status", value: openAI.configured ? (openAI.lastProblem == nil ? "Connected" : "Needs attention") : "Not set")
                    .accessibilityIdentifier("openai-status")
                if let problem = openAI.lastProblem { Text(problem).foregroundStyle(.secondary) }
            }
            if openAI.configured {
                Section {
                    Toggle("Review Entire Lineup", isOn: Binding(get: { store.reviewsFullCatalog }, set: {
                        store.set("preferences.aiFullCatalog", $0)
                    }))
                } footer: {
                    Text("By default, local rules handle clear names and categories. AI helps with uncertain game listings, duplicate feeds and unclear labels. A full review also sends remaining eligible channels and titles for sorting and genres. It can use more paid requests.")
                }
                AIActivitySection()
            }
            Section {
                SecureField(openAI.configured ? "Replace Key" : "API Key", text: $key)
                    .textContentType(.password).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .accessibilityIdentifier("openai-key-field")
                Button("Save") {
                    do { try openAI.save(key); key = ""; error = nil; store.runAIJobs(shown: true) }
                    catch { self.error = (error as? LocalizedError)?.errorDescription ?? "The key couldn’t be saved." }
                }
                .disabled(key.isEmpty)
                if let error { Text(error).foregroundStyle(.red) }
            } footer: {
                Text("Your key stays in this device’s Keychain. The app can send channel and folder names in your preferred regions and languages, guide text, movie and show titles in your Watch languages, and submitted searches without local matches. It does not send stream addresses or provider sign-in details.")
            }
            if openAI.configured {
                Section { Button("Remove Key", role: .destructive) { try? openAI.remove() } }
            }
        }
        .navigationTitle("OpenAI")
    }
}

/// What the background AI jobs found, and what they're doing now.
private struct AIActivitySection: View {
    @Environment(AppStore.self) private var store

    @State private var summary = AIResults().summary
    @State private var examples: [(before: String, after: String)] = []

    var body: some View {
        Section {
            if let activity = store.aiActivity {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(activity).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ai-activity")
            } else {
                LabeledContent("Last Run") {
                    if let date = summary.lastRun { Text(date, format: .relative(presentation: .named)) } else { Text("Not yet") }
                }
                .accessibilityIdentifier("ai-last-run")
            }
            row("Games Found", summary.gamesFound, checked: summary.listingsChecked, noun: "listings")
            row("Feeds Combined", summary.feedsCombined, checked: summary.pairsChecked, noun: "pairs")
            row("Names Tidied", summary.namesTidied, checked: summary.namesChecked, noun: "names")
            if let usage = store.aiResults.usage, usage.requests > 0 {
                LabeledContent("Estimated Cost") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(usage.dollars.dollarText).monospacedDigit()
                        if let last = store.aiResults.lastRunUsage {
                            Text("Last run \(last.dollars.dollarText) · \(last.requests.formatted()) requests").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ai-cost")
            }
            if !examples.isEmpty {
                DisclosureGroup("What AI Changed") {
                    ForEach(examples, id: \.before) { example in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(example.before).font(.caption).foregroundStyle(.secondary).strikethrough()
                            Text(example.after).font(.subheadline)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .accessibilityIdentifier("ai-examples")
            }
            if store.playback.channel != nil {
                Text("Catalog checks resume after you stop playback.").font(.footnote).foregroundStyle(.secondary)
            } else if store.preparingCatalog {
                Text("Waiting for your updated lineup.").font(.footnote).foregroundStyle(.secondary)
            }
            Button("Check Now") { store.runAIJobs(shown: true) }
                .disabled(store.aiRunning || !store.catalogReady || store.preparingCatalog || store.demo || store.playback.channel != nil)
                .accessibilityIdentifier("ai-run-now")
        } header: {
            Text("Activity")
        } footer: {
            Text("New items are checked after refreshes and on return to the app. Completed work is saved. Favorites do not start a new check. Costs are estimates from token usage. Check your OpenAI account for billed amounts.")
        }
        .task(id: store.aiResultsRevision) {
            let results = store.aiResults
            if let values = try? await catalogWork({ (results.summary, results.examples()) }, priority: .utility), !Task.isCancelled {
                (summary, examples) = values
            }
        }
    }

    private func row(_ title: String, _ value: Int, checked: Int, noun: String) -> some View {
        LabeledContent(title) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(value, format: .number).monospacedDigit()
                if checked > 0 { Text("of \(checked.formatted()) \(noun)").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
