# mySportly

A native SwiftUI live TV app for Mac, iPhone and iPad. Home brings together games, listings and live channels for the teams and leagues you follow.

<p align="center">
  <img src="docs/screenshots/home.png" alt="Home, with a followed team's live game as the hero" width="30%">
  &nbsp;
  <img src="docs/screenshots/my-stuff.png" alt="My Stuff, listing followed teams, leagues and favorite channels" width="30%">
  &nbsp;
  <img src="docs/screenshots/search.png" alt="Search, with browse buttons for sports and categories" width="30%">
</p>

<p align="center"><sub>Screenshots use the built-in sample catalog.</sub></p>

- **Follow teams, not channel numbers.** Home leads with your team's live game, then what's on later across your leagues and favorite channels.
- **Bring your own source.** Connect an Xtream Codes or M3U provider you already use. mySportly ships no channels, streams or accounts of its own.
- **Private by design.** Keychain protects provider logins and API keys. Catalogs are encrypted on each device. There is no mySportly server.
- **Native throughout.** SwiftUI, AVKit playback with AirPlay and Picture in Picture, iCloud sync, an adaptive iPad layout and a dedicated Mac player window.

Targets macOS, iOS and iPadOS 27.0+ and builds with Xcode 27.1 or later.

## Open and run

Open `mySportly.xcodeproj`, choose the **mySportly** scheme, and select **My Mac**, an iPhone or iPad, or an iOS simulator. To use the existing iCloud library, sign with the development team that owns the app and its iCloud container.

The first launch offers **Connect a Source** and **Explore Sample Catalog**. Enter provider credentials in the app. Sample channels and schedules are explicitly labeled; their player opens Apple’s public HLS test stream. Add the launch argument `--demo` for an isolated, in-memory sample profile during UI testing (`--demo-sports-api-check` adds a live sample game, `--demo-home-follows` follows the Knicks, adds the NBA and favorites a sample channel).

## On Mac

<p align="center">
  <img src="docs/screenshots/mac-home.png" alt="Mac Home with a sample live game and favorite channel in the sidebar" width="48%">
  &nbsp;
  <img src="docs/screenshots/mac-guide.png" alt="The Mac Guide showing five hours of sample programming" width="48%">
</p>

The sidebar includes Guide and up to eight favorite channels. The guide timeline fits two to six hours across the window. Use the arrows to browse later hours or switch to the list in the toolbar. Click a channel to watch, click a program for details, or right-click for more actions.

My Stuff shows synced Watch Later bookmarks immediately. Opening a bookmark loads the movie and TV catalog on demand. If a title has disappeared, you can refresh the catalog or remove the bookmark from its context menu.

The player opens in its own resizable window. Watch Two stacks the feeds in tall windows and puts them side by side in wide ones. Use **Mini Player** to keep watching in the library. Closing the player window stops playback.

| Keys | Action |
| --- | --- |
| ⌘1 / ⌘2 / ⌘3 / ⌘4 | Home / My Stuff / Watch / Guide |
| ⌘F | Search |
| ⌘, | Settings |
| ⌘R | Refresh movies and shows in Watch, or refresh sources elsewhere |
| ⌘P / ⇧⌘P | Pause or play / Show Player |
| ⇧⌘S / ⌘. | Switch the audible feed in Watch Two / Stop playback |

## The app

- **On iPhone and iPad**, the four tabs are Home, My Stuff, Watch and Search, with an adaptive iPad sidebar. The Guide opens from Home using the toolbar button or the **On Now** header. Settings opens from the profile button on Home.
- **Home** is Apple TV–inspired: a hero of up to three pages (a followed team's live game, then its game later today, then the biggest live or upcoming game in an added league by matching streams, then a live program on a favorite channel), **Your Teams**, one row per added league (live and next 24 hours, without repeating Your Teams), **Your Channels**, and **On Now** (up to twelve live programs from the head of your lineup beyond your favorites; its header opens the Guide). Long-pressing a game, channel or listing offers Watch, Follow, Favorite, Hide Channel and details. Game art uses colors taken from both team logos, with the logos on Liquid Glass. Rows with nothing to show are hidden; with nothing followed, Home shows one prompt to follow teams and leagues. Home is built by `HomeContent.build` from the launch snapshot first and updates when guide matching finishes; it makes no data request or model call.
- **Player** opens when you pick a feed. On a live game card with multiple streams, the antenna opens the list before playback. The app resolves its address in the background, then prepares the stream and audio together. Portrait shows native AVKit controls, AirPlay, Picture in Picture, the program and a favorite heart. Swipe down or tap the chevron to minimize. Temporary failures get up to three reconnects on the same feed. A rejected or silent connection frees its player item. Try Again reopens your selection. Use Streams to choose a different feed, including in landscape or Watch Two. If audio plays without video, you can keep listening or choose another feed.
- **Performance** in Settings shows device-local launch and playback timings, including time to the first video frame, stalls and reconnects. Share Timings contains measurements and counts only, without channel names, media addresses or login details.
- **Watch (movies and TV shows):** Xtream sources' movies and series in poster shelves by category (Recently Added first), a Movies | TV Shows switch, Continue Watching and Watch Later. Shelves merge across folders: every folder named after a streaming service ("EN - NETFLIX MOVIES", "|FR| NETFLIX 4K", "NETFLIX SERIES") is one Netflix shelf, likewise Prime Video, Disney+, Apple TV+, HBO Max, Hulu, Paramount+ and others (`VODService`), and "EN - Action Movies" and "FR - ACTION" are one Action shelf. Each title's language comes from its own tag or its folder's ("EN - ", "|FR|", "[DE]", "ARABIC MOVIES"; `VODLanguage`); by default the shelves show your languages (Settings → Region and Language) plus titles nothing tags, and the Filter menu's Language picker switches to All Languages or one language. Among copies of a title, the one in your language leads. **Watch Later:** a movie or show page's Watch Later button (or the long-press menu) saves it to a Watch Later shelf on Watch and a section in My Stuff; it syncs with iCloud, and a watched movie leaves it. Movie pages offer Play or Resume (with time left), Play from Beginning, Mark as Watched, Download and the Watch Later bookmark on one line; show pages pick the next episode, list seasons and episodes with progress and watched marks. The catalog loads the first time Watch (or a search) needs it, is sealed on the device (`vod.<source>.sealed`, never synced) and refetched after a day or on pull to refresh; details are fetched when a page opens. Progress and watched marks are personal data and sync with iCloud, written on pause, stop, end and every five minutes. Home shows the most recent unfinished title as a card at the top; Search has a Movies & TV button and Movies / TV Shows results. Movies and episodes play in the same player (resume, seek, Next Episode); Watch Two stays live-only. **Downloads:** a movie page's download button (or Download in any movie or episode's long-press menu) saves the provider's file on the device through a background URL session that keeps going when the app is closed, one at a time since providers count it as a connection; Watch shows a Downloads row, saved titles play from the device (offline too, with their poster), and long-press removes them. Downloads stay on the device and are excluded from backups; Settings → Downloads shows the space used, removes single downloads by swipe, and removes all of them. M3U sources stay live-only. See `docs/superpowers/specs/2026-11-16-movies-tv-design.md`.
- **TMDB (optional):** with your TMDB API Read Access Token (Settings → TMDB, kept only in this device's Keychain and sent as a header), movie and show pages cross-fade through TMDB's backdrops behind the title logo and add the US rating, TMDB's rating, a Cast row, the official trailer, More Like This and a movie's collection (only titles in your library); Home's Continue Watching hero takes the backdrop and logo. The provider's TMDB id is used when it sends one, else a title-and-year search; only titles, years and ids are sent, and answers are cached on the device (`Caches/TMDB`). This product uses the TMDB API but is not endorsed or certified by TMDB.
- **Watch Two:** a second live stream under the first in portrait (side by side in landscape), one sound at a time; the mini player shows the live video. A Streams button beside what's playing switches feeds, and appears on tap in landscape and over the system full-screen player.
- **Sports schedules (ESPN):** each device fetches ESPN's public site feeds directly (no key, no shared server): every supported league's teams and logos weekly (logos load only from ESPN's and API-Sports' image hosts, `SportsArtwork`) (NFL, NBA, WNBA, MLB, NHL, MLS, Premier League, Champions League, La Liga, Bundesliga, Serie A, Ligue 1, Liga MX, college football and men's college basketball), followed teams' full seasons daily, and the next three days of followed leagues (today every 30 minutes), up to four requests at a time, saved on the device. ESPN's teams replace the bundled 2024 directory under the names the app already used, so follows carry over. Broadcasts for the same opponents use the nearest unambiguous scheduled start. Overlapping guide coverage stays together and distinct doubleheaders stay separate. A network can supply feeds without a guide match, while an explicit listing for a different game takes precedence. A fresh Xtream event name with both teams and a matching clock can fill a guide gap. A collapsed channel can still provide separate quality choices on the game page. You can explicitly select matches from Outside Your Lineup. Hidden channels stay hidden. Team pages show the season with networks and Watch. Feeds are ranked: favorites, guide evidence, your language, picture quality, backups last. ESPN's feeds are undocumented and its terms don't cover app use: fine for personal and TestFlight builds, not an App Store release. See `ESPN` in `mySportly/Core/ESPN.swift`.
- **Follow model:** **Follow** a team, **Add** a league, **Favorite** a channel. My Stuff lists Teams, Leagues and Channels with swipe to remove; team and league pages show upcoming games on your lineup. Followed teams can notify you when a game starts (off by default, per team). A one-time, non-destructive migration turned older saves into follows and favorites. "Hide Channel" stays in channel context menus.
- **Titles:** every screen uses the standard (inline) navigation title; shelf headers use the Headline text style.
- **Search:** recent searches and short Liquid Glass browse buttons (Sports, News, Movies, Kids, your leagues, common sports) before typing; instant local results grouped as **Teams**, **Live Now** and **Channels** while typing. With an OpenAI key, submitting a multiword query after local channel, sports and title searches find nothing can ask the Decisions API to interpret it. Typing alone stays local to search and the provider catalog.
- **Guide** opens from `mysportly://guide` and supports Now, Tonight or a chosen date. Mac and iPad offer a timeline alongside the list. Xtream imports its own EPG when the optional XMLTV field is blank. Local matching can recover missing guide mappings.
- **Sources** supports Xtream Codes, M3U URLs and files, and XMLTV guides. The app schedules daily playlist and six-hour guide updates with retry backoff. Mac checks for due updates while running and on relaunch. iOS and iPadOS use system background processing. A guide-only refresh can reuse the current channel directory. A favorite change updates membership and ranking without rebuilding the guide.
- **Instant launch:** reopening shows the first screen from a small sealed launch snapshot (favorites, recents, the feeds of Home's games, the head of the lineup and their next 24 hours of listings, plus Home's games). The full catalog then decodes and prepares in the background, reusing saved metadata and guide-match stages when their input fingerprints match. Saved listings keep only now through +3 days. Debug builds print a `[Launch]` timeline measured from the kernel's process start. Measurements are in `docs/product/evidence/instant-launch-2026-11/baseline.md`.
- **Optional OpenAI assistance** uses a key stored in this device’s Keychain. Local rules handle straightforward names, strict duplicates and clear matchups. Uncertain sports listings come first. When a key is set, the app can ask about unresolved channel categories, possible copies and unclear channel or movie titles in your selected regions and languages. Check Now starts a review. Review Entire Lineup expands the work to other eligible items and may cost more. The app schedules up to three requests together, stops starting new batches during playback and saves progress between runs.
- **How answers are used** follows the existing GPT-6 Luna integration. Choice questions for games and searches use the [Decisions API](https://developers.openai.com/api/reference/resources/decisions/methods/create). Names, categories and title copies use the [Responses API](https://developers.openai.com/api/docs/models/gpt-6-luna) with a strict schema. The app checks names against the original labels and matches answers to local rows. Manual names, splits and corrections take priority. Name, duplicate and game answers stay in the encrypted local cache. Category placements sync with personal choices. Settings shows estimated token costs. The player works without an OpenAI key.
- Removed in the redesign: Live, Sports and Library tabs; recording, catch-up, reminders, spoiler settings, description translation, App Intents/Shortcuts, widgets, the Organizer and its diagnostics, Jev and Apple Intelligence.

## Integration setup

Sign in to the same iCloud account on each device. **Settings → Sync Personal Choices** uses the private production CloudKit container `iCloud.app.iska.mysportly` for source records, favorites, teams and leagues, Watch Later, viewing progress, saved history and preferences such as region, language, appearance and streaming quality. Changes to the sync switch take effect after quitting and reopening the app. Existing personal data stays local if iCloud is unavailable.

On Mac, **Settings → Check iCloud** checks account availability, reloads changes that have arrived and looks for connections in Keychain. CloudKit controls when new records arrive. Provider credentials can follow through iCloud Keychain. If they arrive later than the source records, the app retries automatically. Use **Sources** to enter missing details. Each device rebuilds its own encrypted catalog. Downloaded video, imported playlist files, the OpenAI key and the TMDB token stay on the device.

## Internal TestFlight builds

Run `python3 scripts/archive_testflight.py` to create a signed release archive. The script starts each day at `YYYYMMDD01` and increments past the highest local mySportly archive. If other Macs also publish builds, supply the highest existing number in App Store Connect with `--highest-build`. Check the **Builds** list because the newest upload can have a lower number. Add `--print-number` to preview the result without building.

When distributing the archive, select **TestFlight Internal Only** and turn off **Manage Version and Build Number** to keep the generated number. Verify the new build is first under its version and shows **Testing** for the Internal group.

## Verification

See the [catalog measurements and TestFlight checklist](docs/product/evidence/playback-and-lineup-2026-12-27/verification.md).

```sh
swift test --scratch-path /private/tmp/mysportly-core-build --disable-sandbox
```

UI and app tests run from the **mySportly** scheme on the iOS Simulator or a device, with `-parallel-testing-enabled NO`. Simulator launch timings include accessibility automation that XCUITest enables, so launch budgets are judged on devices.

On a signed Mac build, run the integration suite with the command below. The tests use temporary Keychain data and public sample media. The CloudKit test checks read access to the signed-in account's private container. To exercise the native windows and keyboard commands with the sample catalog, select `mySportlyUITests/MacWorkspaceTests` in Xcode on a Mac with UI automation enabled.

```sh
xcodebuild -project mySportly.xcodeproj -scheme mySportly -destination 'platform=macOS' \
  -parallel-testing-enabled NO -only-testing:mySportlyTests/MacIntegrationTests \
  -only-testing:mySportlyTests/DeviceIntegrationTests test
```

The opt-in provider tests read a one-use `mySportly-provider-check.json` from the test host's temporary directory and delete that input afterward. Never put real credentials or API keys in source, launch arguments, or test fixtures; AI tests use recorded responses shaped like the documented API.
