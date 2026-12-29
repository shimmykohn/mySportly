#if os(iOS)
import XCTest

/// Physical-device check with the normal app and its saved catalog. The app
/// makes no provider request before its first frame, so no source is touched.
@MainActor final class LaunchBudgetUITests: XCTestCase {
    func testSavedCatalogHomeIsInteractiveWithinBudget() throws {
        #if targetEnvironment(simulator)
        // XCUITest turns on accessibility automation, which inflates simulator launches by seconds.
        throw XCTSkip("The launch budget is judged on a physical device.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        // The first launch after an update writes the launch snapshot; the
        // second one is the measured, everyday launch.
        app.launch()
        app.waitForSavedCatalog()
        sleep(3)
        app.terminate()
        app.launch()
        let home = app.descendants(matching: .any)["home-root"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        let value = try XCTUnwrap(home.value as? String)
        print("[LaunchBudget] home-root value: \(value)")
        let match = try XCTUnwrap(value.firstMatch(of: /launch-ms=(-?\d+)/), "Unexpected home-root value: \(value)")
        let ms = try XCTUnwrap(Int(match.1))
        print("[LaunchBudget] first_interactive_ms=\(ms)")
        XCTAssertGreaterThan(ms, 0)
        XCTAssertLessThanOrEqual(ms, 1500)
        #endif
    }
}
#endif
