#if os(macOS)
import XCTest

/// Uses only an in-memory catalog. Capture a single app window rather than
/// the desktop, which may contain unrelated windows.
@MainActor final class MacWorkspaceTests: XCTestCase {
    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-home-follows", "--demo-sports-api-check", "--demo-home-check"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["home-hero-watch"].firstMatch.waitForExistence(timeout: 15))
        return app
    }

    func testFollowTeamFromPickerAndOpenTeamPage() {
        let app = launch()
        app.typeKey("2", modifierFlags: .command)
        let library = app.windows["library"].firstMatch
        let add = library.buttons["my-stuff-add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        let picker = app.sheets.firstMatch
        let follow = picker.buttons["follow-Boston Celtics"].firstMatch
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        follow.click()
        XCTAssertTrue(follow.wait(for: \.label, toEqual: "Following Boston Celtics", timeout: 5))
        picker.buttons["Done"].firstMatch.click()
        let team = library.descendants(matching: .any)["my-stuff-team-Boston Celtics"].firstMatch
        XCTAssertTrue(team.waitForExistence(timeout: 5))
        team.click()
        let current = library.buttons["follow-Boston Celtics"].firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        XCTAssertEqual(current.label, "Following Boston Celtics")
        current.click()
        XCTAssertTrue(current.wait(for: \.label, toEqual: "Follow Boston Celtics", timeout: 5))
    }

    func testSavedTitlesOpenOnDemandAndMissingTitlesHaveARecoveryAction() {
        let app = launch(["--demo-saved-titles"])
        let library = app.windows["library"].firstMatch
        func openBookmark(_ name: String, _ id: String) {
            app.typeKey("2", modifierFlags: .command)
            let row = library.descendants(matching: .any).matching(
                NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@ OR title BEGINSWITH %@ OR value BEGINSWITH %@",
                            "my-stuff-later-\(id)", name, name, name)
            ).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.click()
        }
        openBookmark("Sample Final Whistle", "sample.movie.1")
        XCTAssertTrue(library.buttons["vod-play"].firstMatch.waitForExistence(timeout: 8))
        openBookmark("Sample Clubhouse", "sample.series.1")
        XCTAssertTrue(library.descendants(matching: .any)["season-picker"].firstMatch.waitForExistence(timeout: 5))
        openBookmark("Removed Sample", "removed")
        XCTAssertTrue(library.buttons["Refresh Catalog"].firstMatch.waitForExistence(timeout: 5))
    }

    func testSidebarCommandsSearchAndSettings() {
        let app = launch()
        let library = app.windows["library"].firstMatch
        XCTAssertTrue(library.exists)
        capture(library, "Mac Home")

        app.typeKey("4", modifierFlags: .command)
        XCTAssertTrue(library.searchFields.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(library.descendants(matching: .any)["guide-layout"].firstMatch.waitForExistence(timeout: 5))
        capture(library, "Mac Guide")

        app.typeKey("f", modifierFlags: .command)
        let field = library.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeText("Sample Sports")
        XCTAssertEqual(field.value as? String, "Sample Sports")
        let live = library.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'search-live' OR label == 'Live Now' OR title == 'Live Now' OR value == 'Live Now'")
        ).firstMatch
        XCTAssertTrue(live.waitForExistence(timeout: 5))

        app.typeKey("3", modifierFlags: .command)
        XCTAssertTrue(library.descendants(matching: .any)["watch-root"].firstMatch.waitForExistence(timeout: 8))
        let recent = library.descendants(matching: .any)["watch-recent"].firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        // Wide windows can show the entire sample row without paging.
        let next = library.buttons["next-Recently Added"].firstMatch
        if next.exists {
            let previous = library.buttons["previous-Recently Added"].firstMatch
            XCTAssertFalse(previous.isEnabled)
            next.click()
            XCTAssertTrue(previous.wait(for: \.isEnabled, toEqual: true, timeout: 3))
            previous.click()
            XCTAssertTrue(previous.wait(for: \.isEnabled, toEqual: false, timeout: 3))
        }
        capture(library, "Mac Watch")
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(library.buttons["my-stuff-add"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        capture(settings, "Mac Settings")
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(library.buttons["home-hero-watch"].firstMatch.waitForExistence(timeout: 5))
    }

    func testPlayerWindowWatchTwoMiniPlayerAndStop() {
        let app = launch()
        let library = app.windows["library"].firstMatch
        library.buttons["home-hero-watch"].firstMatch.click()
        let player = app.windows["player"].firstMatch
        let add = player.buttons["add-second-stream"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        XCTAssertTrue(library.exists)
        add.click()
        let picker = app.sheets.firstMatch
        let field = picker.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click()
        field.typeText("Movies")
        let movies = picker.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'second-channel-sample.3' OR label BEGINSWITH 'Sample Movies' OR title BEGINSWITH 'Sample Movies' OR value BEGINSWITH 'Sample Movies'")
        ).firstMatch
        XCTAssertTrue(movies.waitForExistence(timeout: 8))
        movies.click()
        let second = player.buttons["close-second-stream"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        let sound = player.buttons["second-sound"].firstMatch
        XCTAssertEqual(sound.label, "Sound Off")
        app.typeKey("s", modifierFlags: [.command, .shift])
        XCTAssertTrue(sound.wait(for: \.label, toEqual: "Sound On", timeout: 5))
        app.typeKey("s", modifierFlags: [.command, .shift])
        XCTAssertTrue(sound.wait(for: \.label, toEqual: "Sound Off", timeout: 5))
        capture(player, "Watch Two on Mac")
        second.click()
        XCTAssertTrue(second.waitForNonExistence(timeout: 5))
        player.buttons["close-player"].firstMatch.click()
        XCTAssertTrue(player.waitForNonExistence(timeout: 5))
        let mini = library.descendants(matching: .any)["compact-player"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        app.typeKey("p", modifierFlags: [.command, .shift])
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        // XCTest consumes Command-period during event synthesis on Mac.
        // Invoke the same command from the app's menu bar.
        let playback = app.menuBars.menuBarItems["Playback"].firstMatch
        playback.click()
        playback.menuItems["Stop Playback"].firstMatch.click()
        XCTAssertTrue(player.waitForNonExistence(timeout: 5))
        XCTAssertFalse(mini.exists)
    }

    private func capture(_ window: XCUIElement, _ name: String) {
        let image = XCTAttachment(screenshot: window.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
#endif
