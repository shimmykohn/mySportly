#if os(macOS)
import AVKit
import SwiftUI
import XCTest
@testable import mySportly

@MainActor final class MacIntegrationTests: XCTestCase {
    func testMyStuffShowsBookmarksWithoutLoadingTheMovieCatalog() async throws {
        let store = AppStore(inMemory: true)
        await store.loadDemo()
        store.toggleWatchLater(WatchLaterItem(try XCTUnwrap(SampleVOD.catalog.movies.first)))
        store.toggleWatchLater(WatchLaterItem(try XCTUnwrap(SampleVOD.catalog.series.first)))
        let library = NavigationStack { MyStuffView() }.environment(store)
        let window = NSWindow(contentViewController: NSHostingController(rootView: library))
        window.isReleasedWhenClosed = false
        window.setContentSize(CGSize(width: 720, height: 600))
        window.orderFront(nil)
        defer { window.close() }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(store.watchLater.count, 2)
        XCTAssertEqual(store.vod.state, .idle)
        XCTAssertEqual(store.vod.catalogRevision, 0)
    }

    func testShelfArrowsAccountForSplitViewInsetsAndWindowResizing() {
        let scroll = ShelfScroll()
        func update(x: CGFloat, width: CGFloat = 970) {
            scroll.update(ScrollGeometry(contentOffset: CGPoint(x: x, y: 0),
                                         contentSize: CGSize(width: 1026, height: 187),
                                         contentInsets: EdgeInsets(top: 0, leading: 210, bottom: 0, trailing: 0),
                                         containerSize: CGSize(width: width, height: 187)))
        }
        update(x: -210)
        XCTAssertFalse(scroll.previous)
        XCTAssertTrue(scroll.next)
        XCTAssertEqual(scroll.target(1), 56)
        update(x: -154)
        XCTAssertTrue(scroll.previous)
        XCTAssertFalse(scroll.next)
        XCTAssertEqual(scroll.target(-1), 0)
        update(x: -210, width: 1100)
        XCTAssertFalse(scroll.previous || scroll.next)
    }

    func testGuideUsesAvailableWidthAndClipsProgramsAtWindowEdges() throws {
        let date = Date(timeIntervalSince1970: 0)
        let narrow = MacGuideLayout(width: 450, date: date, offset: 50)
        XCTAssertEqual(narrow.visibleHours, 2)
        XCTAssertEqual(narrow.firstHour, 4)
        XCTAssertEqual(narrow.end, date + 6 * 3600)
        XCTAssertNil(narrow.span(from: date, to: narrow.start))
        XCTAssertNil(narrow.span(from: narrow.end, to: narrow.end + 1))
        let clipped = try XCTUnwrap(narrow.span(from: date, to: narrow.start + 1800))
        XCTAssertEqual(clipped.lowerBound, 0)
        XCTAssertEqual(clipped.upperBound, narrow.hourWidth / 2)
        let wide = MacGuideLayout(width: 1280, date: date, offset: narrow.firstHour)
        XCTAssertEqual(wide.visibleHours, 6)
        XCTAssertEqual(wide.firstHour, 0)
        let span = try XCTUnwrap(wide.span(from: date - 1, to: date + 100_000))
        XCTAssertEqual(wide.channelWidth + span.upperBound, 1280, accuracy: 0.1)
    }

    func testKeychainRoundTripAndRemoval() throws {
        let account = "mac-test.\(UUID().uuidString)"
        defer { try? KeychainStore.remove(account) }
        for text in ["first", "updated"] {
            let data = Data(text.utf8)
            try KeychainStore.write(data, account: account, thisDeviceOnly: true)
            XCTAssertEqual(try KeychainStore.read(account), data)
        }
        try KeychainStore.remove(account)
        XCTAssertNil(try KeychainStore.read(account))
    }

    func testPlaylistFileImportStaysLocal() async throws {
        let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).m3u")
        defer { try? FileManager.default.removeItem(at: file) }
        let playlist = "#EXTM3U\n#EXTINF:-1,Sample\nhttps://example.invalid/news.m3u8\n"
        try playlist.write(to: file, atomically: true, encoding: .utf8)
        let imported = try await ProviderFileImport.read(file) { _ in }
        XCTAssertEqual(imported.playlist, playlist)
        XCTAssertFalse(imported.usedAppleIntelligence)
        XCTAssertFalse(imported.details.hasLogin)
    }

    func testPlayerDisplaysVideoThroughAppKitAndReleasesItem() async throws {
        try await checkVideo(mini: false)
    }

    func testMiniPlayerCanDrawTheFirstFrameWithoutTheFullWindow() async throws {
        try await checkVideo(mini: true)
    }

    private func checkVideo(mini: Bool) async throws {
        let controller = PlaybackController(secondary: true)
        let channel = try XCTUnwrap(SampleCatalog.snapshot().channels.first)
        let view = Group {
            if mini {
                VideoLayerView(player: controller.player, onDisplayChange: controller.videoDisplayChanged)
            } else {
                NativePlayerView(player: controller.player, onDisplayChange: controller.videoDisplayChanged)
            }
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.setContentSize(mini ? CGSize(width: 60, height: 34) : CGSize(width: 640, height: 360))
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.close(); controller.stop() }
        controller.setMuted(true)
        controller.play(channel, url: try XCTUnwrap(channel.streamURL), title: nil, preferredLanguage: "en")
        controller.setWatchingScreen(!mini)
        let deadline = ContinuousClock.now + .seconds(30)
        while !controller.hasVideoFrame, controller.errorMessage == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(controller.errorMessage)
        XCTAssertTrue(controller.hasVideoFrame)
        XCTAssertNotNil(controller.timing?.frameMilliseconds)
        controller.stop()
        XCTAssertNil(controller.player.currentItem)
        XCTAssertFalse(controller.hasVideoFrame)
    }

    func testWatchTwoKeepsTheActivePlayerViewWhileChangingLayout() async throws {
        let store = AppStore(inMemory: true)
        await store.loadDemo()
        let first = try XCTUnwrap(store.channels.first)
        let second = try XCTUnwrap(store.channels.first { $0.id != first.id })
        store.play(first)
        store.playback.player.volume = 0
        store.secondPlayback.player.volume = 0
        let window = NSWindow(contentViewController: NSHostingController(rootView: MacPlayerWindow().environment(store)))
        window.isReleasedWhenClosed = false
        window.setContentSize(CGSize(width: 900, height: 520))
        window.makeKeyAndOrderFront(nil)
        defer { window.close(); store.stopPlayback() }
        let deadline = ContinuousClock.now + .seconds(30)
        while !store.playback.hasVideoFrame, store.playback.errorMessage == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(store.playback.hasVideoFrame)
        let item = try XCTUnwrap(store.playback.player.currentItem)
        let content = try XCTUnwrap(window.contentView)
        let primary = try XCTUnwrap(playerViews(in: content).first)
        store.playback.pause()
        store.playSecond(second)
        try await waitForViewCount(2, in: content)
        XCTAssertTrue(playerViews(in: content).contains { $0 === primary })
        XCTAssertTrue(store.secondPlayback.muted)
        store.focusSound(onSecond: true)
        XCTAssertTrue(store.playback.muted && !store.secondPlayback.muted)
        window.setContentSize(CGSize(width: 500, height: 720))
        window.layoutIfNeeded()
        store.stopSecond()
        try await waitForViewCount(1, in: content)
        XCTAssertTrue(playerViews(in: content).first === primary)
        XCTAssertTrue(primary.player?.currentItem === item)
        XCTAssertFalse(store.playback.muted)
        XCTAssertNil(store.secondPlayback.player.currentItem)
    }

    private func playerViews(in view: NSView) -> [AVPlayerView] {
        if let player = view as? AVPlayerView { return [player] }
        return view.subviews.flatMap { playerViews(in: $0) }
    }

    private func waitForViewCount(_ count: Int, in content: NSView) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while playerViews(in: content).count != count, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(playerViews(in: content).count, count)
    }
}
#endif
