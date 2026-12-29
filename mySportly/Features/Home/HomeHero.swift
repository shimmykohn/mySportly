import SwiftUI

extension EnvironmentValues {
    /// Space the hero's art runs under at the top (status and navigation bars).
    @Entry var heroTopInset: CGFloat = 0
    /// A wide Mac window has room for artwork beside the headline.
    @Entry var heroWidth: CGFloat = 0
}

/// Edge to edge, as in the TV app: each page's colors run up under the bars
/// and fade into the page below.
struct HomeHeroPager: View {
    let items: [HomeHero]
    /// The most recent unfinished movie or episode, as the first page.
    var continuing: WatchProgress?
    var topInset: CGFloat = 0
    #if os(macOS)
    @State private var selection = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #else
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        let pages = items.count + (continuing == nil ? 0 : 1)
        #if os(macOS)
        let current = min(selection, max(0, pages - 1))
        GeometryReader { geometry in
            ZStack {
                if let continuing, current == 0 {
                    HeroContinuePage(item: continuing)
                } else if !items.isEmpty {
                    page(items[current - (continuing == nil ? 0 : 1)])
                }
            }
            .environment(\.heroWidth, geometry.size.width >= 680 ? geometry.size.width : 0)
        }
        .frame(height: 312)
        .overlay(alignment: .bottomTrailing) {
            if pages > 1 {
                HStack(spacing: 10) {
                    Button("Previous", systemImage: "chevron.left") { selection = (current + pages - 1) % pages }
                        .accessibilityIdentifier("hero-previous")
                    Text("\(current + 1) / \(pages)").monospacedDigit().font(.callout.weight(.medium))
                    Button("Next", systemImage: "chevron.right") { selection = (current + 1) % pages }
                        .accessibilityIdentifier("hero-next")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .foregroundStyle(.white)
                .padding(.trailing, 20).padding(.bottom, 66)
            }
        }
        .accessibilityElement(children: .contain)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: current)
        .onChange(of: pages) { _, _ in selection = current }
        #else
        TabView {
            if let continuing { HeroContinuePage(item: continuing).playerSource("hero.continue") }
            ForEach(items) { item in page(item).playerSource("hero.\(item.id)") }
        }
        .tabViewStyle(.page(indexDisplayMode: pages > 1 ? .always : .never))
        .environment(\.heroTopInset, topInset)
        .frame(height: (sizeClass == .regular ? 460 : 380) + topInset)
        #endif
    }

    @ViewBuilder private func page(_ item: HomeHero) -> some View {
        switch item {
        case .game(let game): HeroGamePage(game: game)
        case .channel(let channel): HeroChannelPage(item: channel)
        }
    }
}

/// Team colors and both logos on Liquid Glass.
struct HeroGameArt: View {
    let away: SportsTeam?
    let home: SportsTeam?
    @Environment(\.heroTopInset) private var topInset
    @Environment(\.heroWidth) private var width
    @State private var awayColor: Color?
    @State private var homeColor: Color?

    var body: some View {
        let large = width > 0
        let size: CGFloat = large ? min(width * 0.115, 104) : 56
        LinearGradient(colors: [awayColor ?? Color.secondary.opacity(0.35), homeColor ?? Color.secondary.opacity(0.2)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(alignment: large ? .trailing : .top) {
                HStack(spacing: 24) {
                    SportsLogo(url: away?.logo, size: size)
                    SportsLogo(url: home?.logo, size: size)
                }
                .padding(.horizontal, 22).padding(.vertical, large ? 18 : 12)
                .glassEffect(in: .rect(cornerRadius: 24))
                .padding(.top, large ? 0 : 18 + topInset)
                .padding(.trailing, large ? width * 0.07 : 0)
                .padding(.bottom, large ? 84 : 0)
            }
            .task(id: away?.logo) { awayColor = await color(away?.logo) }
            .task(id: home?.logo) { homeColor = await color(home?.logo) }
    }

    private func color(_ url: URL?) async -> Color? {
        guard let url, let rgb = await SportsLogoCache.shared.color(url: url) else { return nil }
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

struct HeroGamePage: View {
    @Environment(AppStore.self) private var store
    @Environment(\.heroWidth) private var width
    let game: HomeGame

    var body: some View {
        let teams = store.homeSports.teams
        let away = teams[game.game.awayID], home = teams[game.game.homeID]
        HeroCard {
            HeroGameArt(away: away, home: home)
        } details: {
            HomeGameBadge(game: game)
            Text("\(away?.libraryItem.name ?? "Away") at \(home?.libraryItem.name ?? "Home")")
                .font(width > 0 ? .largeTitle.bold() : .title3.bold()).lineLimit(2)
            if let league = store.homeSports.leagues[game.game.leagueID] { Text(league.name).font(.subheadline).opacity(0.85) }
        } actions: {
            let canPlay = game.state == .live && store.canPlayGame(game.game)
            if canPlay {
                Button("Watch", systemImage: "play.fill") { store.watchGame(game.game, source: "hero.\(game.id)") }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("home-hero-watch")
            }
            if !canPlay || store.feedCount(for: game.id, includeOtherLineups: true) > 1 {
                Button("Choose Stream", systemImage: "antenna.radiowaves.left.and.right") {
                    store.homeDestination = .game(game.id)
                }
                .labelStyle(.iconOnly).buttonStyle(.glass)
                .accessibilityIdentifier("home-hero-streams")
            }
            let playing = [away, home].compactMap { $0 }
            if !playing.isEmpty {
                Menu {
                    ForEach(playing) { team in
                        Button { store.toggleFollow(team) } label: {
                            Label(team.libraryItem.name, systemImage: store.isFollowing(team) ? "checkmark" : "plus")
                        }
                    }
                } label: {
                    if playing.contains(where: store.isFollowing) { Label("Following", systemImage: "checkmark") }
                    else { Label("Follow", systemImage: "plus") }
                }
                .buttonStyle(.glass)
            }
        }
    }
}

struct HeroChannelPage: View {
    @Environment(AppStore.self) private var store
    @Environment(\.heroTopInset) private var topInset
    @Environment(\.heroWidth) private var width
    let item: HomeChannel

    var body: some View {
        if let channel = store.channelIndex[item.channelID] {
            let favorite = store.flag(channel, "favorite")
            HeroCard {
                LinearGradient(colors: [Color.accentColor.opacity(0.55), Color.secondary.opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(alignment: width > 0 ? .trailing : .top) {
                        ChannelLogo(url: channel.logo).frame(width: width > 0 ? 184 : 130, height: width > 0 ? 110 : 76)
                            .glassEffect(in: .rect(cornerRadius: 22))
                            .padding(.top, width > 0 ? 0 : 18 + topInset)
                            .padding(.trailing, width * 0.11)
                            .padding(.bottom, width > 0 ? 84 : 0)
                    }
            } details: {
                Text(store.name(channel)).font(.subheadline).opacity(0.85)
                Text(item.program?.title ?? store.name(channel)).font(width > 0 ? .largeTitle.bold() : .title3.bold()).lineLimit(2)
            } actions: {
                Button("Watch", systemImage: "play.fill") { store.play(channel, source: "hero.channel.\(channel.id)") }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("home-hero-watch")
                Button(favorite ? "Favorited" : "Favorite", systemImage: favorite ? "heart.fill" : "heart") { store.toggle(channel, "favorite") }
                    .buttonStyle(.glass)
                Menu {
                    if let program = item.program { Button("Program Details", systemImage: "info.circle") { store.homeDestination = .program(program, channel) } }
                    Button("Hide Channel", systemImage: "eye.slash") { store.toggle(channel, "hidden") }
                } label: { Label("More", systemImage: "ellipsis") }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
            }
        }
    }
}

/// Full-bleed artwork with the title and actions over it. The art darkens
/// behind the text, then fades out into the page so the colors run on down.
struct HeroCard<Art: View, Details: View, Actions: View>: View {
    @Environment(\.heroWidth) private var width
    @ViewBuilder let art: Art
    @ViewBuilder let details: Details
    @ViewBuilder let actions: Actions
    static var fade: CGFloat { 72 }

    var body: some View {
        art
            .overlay {
                if width > 0 {
                    LinearGradient(colors: [.black.opacity(0.68), .black.opacity(0.42), .clear], startPoint: .leading, endPoint: .trailing)
                } else {
                    LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.55), location: 0.85)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                }
            }
            .overlay(alignment: width > 0 ? .leading : .bottomLeading) {
                VStack(alignment: .leading, spacing: width > 0 ? 10 : 6) {
                    details
                    HStack(spacing: 10) { actions }.padding(.top, 4)
                        #if os(macOS)
                        .controlSize(width > 0 ? .large : .regular)
                        #endif
                }
                .foregroundStyle(.white)
                .frame(maxWidth: width > 0 ? width * 0.52 : nil, alignment: .leading)
                .padding(.horizontal, width > 0 ? 32 : 20)
                .padding(.bottom, width > 0 ? 48 : Self.fade - 8)
            }
            .accessibilityElement(children: .contain)
    }
}

/// A movie or episode in progress: its artwork across the page, and Resume.
/// With TMDB, its best backdrop and title logo, held still.
struct HeroContinuePage: View {
    @Environment(AppStore.self) private var store
    @Environment(\.heroWidth) private var width
    let item: WatchProgress
    /// TMDB's details, for the item they were found for.
    @State private var art: (itemID: String, title: TMDBTitle?)?

    private struct ArtKey: Hashable { let itemID: String; let library: Int; let enabled: Bool }

    var body: some View {
        let tmdb = art?.itemID == item.itemID ? art?.title : nil
        HeroCard {
            // The artwork itself fills the page, up under the bars.
            Color.clear
                .overlay(alignment: .top) {
                    ArtworkImage(url: item.artwork, pixels: 1_280) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                        else { LinearGradient(colors: [.indigo.opacity(0.6), .secondary.opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing) }
                    }
                }
                .overlay(alignment: .top) {
                    if let backdrop = tmdb?.backdropURLs.first {
                        ArtworkImage(url: backdrop, pixels: 1_280, transaction: Transaction(animation: .easeOut(duration: 0.4))) { phase in
                            if let image = phase.image { image.resizable().scaledToFill().transition(.opacity) }
                        }
                    }
                }
                .clipped()
        } details: {
            Label("Continue Watching", systemImage: "play.circle.fill").font(.caption.weight(.semibold)).opacity(0.9)
            TitleLogo(url: tmdb?.logoURL, title: item.title, maxWidth: 220, maxHeight: 64) {
                Text(item.title).font(width > 0 ? .largeTitle.bold() : .title3.bold()).lineLimit(2)
            }
            if !item.subtitle.isEmpty { Text(item.subtitle).font(.subheadline).opacity(0.85).lineLimit(1) }
            HStack(spacing: 8) {
                ProgressView(value: item.fraction).tint(.white).frame(maxWidth: 140)
                Text("\(item.remaining.watchDuration) left").font(.caption).opacity(0.85)
            }
        } actions: {
            Button("Resume", systemImage: "play.fill") { store.resume(item) }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("home-resume")
            Menu {
                Button("Mark as Watched", systemImage: "checkmark.circle") { store.setWatched(item, true) }
                Button("Remove from Continue Watching", systemImage: "minus.circle", role: .destructive) { store.clearProgress(item) }
            } label: { Label("More", systemImage: "ellipsis") }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
        }
        .accessibilityIdentifier("home-continue")
        // Again once the library loads, which can match a title never opened with TMDB on.
        .task(id: ArtKey(itemID: item.itemID, library: store.vod.revision, enabled: store.tmdbEnabled)) {
            let found = await store.tmdbTitle(continuing: item)
            guard !Task.isCancelled else { return }
            art = (item.itemID, found)
        }
    }
}
