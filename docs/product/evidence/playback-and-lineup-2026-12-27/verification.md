# Playback and lineup verification

## Verified TestFlight build

On December 28, 2026, App Store Connect listed **mySportly 1.0 (2026122801)** first, above build 2026112302. It showed **Testing** for the existing Internal group with 90 days remaining. Open [TestFlight](https://testflight.apple.com/) on the iPhone or iPad and tap **Update** next to mySportly, or **Open** if it has already updated.

This replaces December 27’s build 1 as the latest update. All 124 app and project inputs matched that archive, and only the build number changed in the app’s Info.plist. The new archive passed signature and crash symbol checks. The [archive script](../../../../scripts/archive_testflight.py) generates the next number at build time. The checks below cover the unchanged app code.

## What the measurements cover

These are wall times for local work in a release build on the Mac. The fixture has 57,033 channels and 220,500 guide listings. The full preparation test builds the directory, guide mappings, search data and channel alternatives. The test uses generated data and excludes provider downloads, video decoding, iCloud and SwiftUI. The three later runs use the same catalog fixture as changes were integrated. The Mac’s load also varied between runs. These times cannot predict the wait for a real channel on an iPhone or iPad.

| Task | Before | Later run 1 | Later run 2 | Final run |
| --- | ---: | ---: | ---: | ---: |
| Prepare full catalog | 16.26 s | 8.68 s | 5.98 s | 6.96 s |
| Prepare with saved metadata and mappings | 16.99 s | 4.76 s | 4.36 s | 5.02 s |
| Build group index separately | 4.42 s | 1.38 s | 2.37 s | 1.35 s |
| Build search index separately | 3.01 s | 1.38 s | 0.86 s | 0.76 s |
| Refresh guide with an unchanged lineup | — | 1.11 s | 1.81 s | 1.77 s |
| Update five favorites in the prepared indexes | — | 7.2 ms | 4.7 ms | 14.1 ms |
| Search for a second stream | — | 92 ms | 81 ms | 239 ms |

Each row measures its own operation. A dash means that the old benchmark had no separate measurement. The favorite test excludes saving to disk and rendering the result.

Run the release suite from the project root with a single worker.

```sh
SPORTLY_BENCHMARK=1 swift test --jobs 1 -c release --no-parallel
```

## Offline coverage

The final release run passed all 283 tests across the core and persistence suites. The pre-change run passed 245 tests.

- Importing mixed Xtream rows preserves separately selectable quality variants, skips unusable rows and rejects an empty replacement lineup.
- Schedule and guide fixtures cover duplicate games, doubleheaders, regional feeds, channel renames, time windows and multiple streams for one event.
- A channel with several qualities and an alternate numbered event slot keeps both sets of choices when opening it directly. Manually separated copies stay separate.
- Temporary playback errors have a finite reconnect schedule. Permanent errors stop. First-frame time is tracked separately from the player and stream states.
- Artwork and network fixtures exercise request sharing, cancellation, response size limits and bad responses.
- Persistence tests exercise manual edits and deletions during a batch of 300 automatic category updates.

## iOS build checks

Xcode compiled the app, the app tests and UI tests for a generic iOS device with one build job. This covers the new live-card stream selector, rapid favorite changes, stale address lookups, retry and a rejected stream. No simulator or device was started. These iOS tests are separate from the 283 tests that ran on the Mac.

The signed release archive passed strict code signature verification. It targets iPhone and iPad on iOS 27 or later, contains the sports reference and playback resources, and has a matching arm64 crash symbol file. No test bundles were present. Xcode reported a successful internal-only upload. The app inputs were unchanged from the start of archiving through upload.

## On-device checks for TestFlight

1. Reopen the app with a saved source. Change tabs and search while the guide refreshes. Tap a few favorite hearts quickly. Verify the last choices persist after reopening.
2. Open one live matchup on Home and on a team page. Check that a game appears only once per list and that real doubleheaders remain distinct. Use the antenna on a live card with several feeds. Look for each known broadcast, including separately labeled picture qualities. Check **Outside Your Lineup** if a regional feed is missing.
3. Pick a feed, minimize and reopen the player, then change feeds in **Streams**. Confirm the chosen feed stays selected through a temporary failure. Use **Try Again** on a failed feed. Check the same controls in landscape. Only try **Watch Two** when the provider allows two connections.
4. If a stream feels slow, open **Settings → Performance → Share Timings** before retrying or choosing another stream. Times are measured from the same selection and can overlap. A dash means that stage was not recorded. The first video frame requires a visible player. The report omits channel names, links, credentials and raw errors.
5. Check movie and series shelves, search, resume and Watch Later with the saved provider. If an OpenAI key is already set, confirm local browsing and playback stay usable while suggestions arrive. The optional full-lineup review can consume API credits.

No live Xtream credentials or paid AI calls were used for the offline checks. Device performance, actual channel availability, video, audio, Picture in Picture, external players and cross-device iCloud sync need a physical device.
