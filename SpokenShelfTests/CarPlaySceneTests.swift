import CarPlay
import XCTest
@testable import SpokenShelf
@testable import ShelfCore

/// What CarPlay shows, built by the scene delegate from the demo library
/// with the server out of reach: the lists come from the local cache.
@MainActor
final class CarPlaySceneTests: XCTestCase {
    private let reach = DemoReach()
    private var model: AppModel!
    private var downloaded: ShelfCore.LibraryItem!
    private var delegate: CarPlaySceneDelegate!

    override func setUp() async throws {
        let demo = AccountEnvironment.demo
        model = AppModel(environment: AccountEnvironment(
            id: demo.id, kind: demo.kind, keychain: demo.keychain, defaults: demo.defaults, settingsDefaults: demo.settingsDefaults,
            databaseURL: demo.databaseURL, progressDirectory: demo.progressDirectory, downloadsDirectory: demo.downloadsDirectory,
            downloadSessionIdentifier: demo.downloadSessionIdentifier, clientFactory: reach.clientFactory, localMedia: demo.localMedia,
            coverSession: demo.coverSession))
        model.launch()
        await model.auth.signIn(url: DemoMode.baseURLString, username: DemoMode.username, password: DemoMode.password)
        await model.syncNow()
        downloaded = try XCTUnwrap(model.cache.books.first { model.cache.progress(for: $0.id) == nil })
        model.download(downloaded)
        let deadline = Date().addingTimeInterval(20)
        while !model.downloads.isComplete(downloaded.id), Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(model.downloads.isComplete(downloaded.id), "the book downloads")
        reach.isOffline = true
        await model.syncNow()
        XCTAssertTrue(model.cache.isOffline)
        delegate = CarPlaySceneDelegate()
    }

    override func tearDown() async throws {
        if let delegate { CPNowPlayingTemplate.shared.remove(delegate) }
        model.removeDownload(downloaded)
        model.player.teardown()
        model = nil
        DemoServer.reset()
    }

    private func rows(_ template: CPTemplate) -> [CPListItem] {
        (template as? CPListTemplate)?.sections.flatMap(\.items).compactMap { $0 as? CPListItem } ?? []
    }

    func test_offlineTheTabsShowTheCachedLibraryAndOnlyDownloadsPlay() throws {
        let tabs = delegate.makeRoot().templates
        XCTAssertEqual(tabs.compactMap { ($0 as? CPListTemplate)?.title }, ["Continue", "Downloaded", "Library"])

        let inProgress = model.homeSections().continueListening.map(\.title)
        let continuing = rows(tabs[0])
        XCTAssertFalse(continuing.isEmpty, "the demo has books in progress")
        XCTAssertEqual(continuing.compactMap(\.text), Array(inProgress.prefix(continuing.count)))
        XCTAssertTrue(continuing.allSatisfy { !$0.isEnabled && $0.detailText == "Not downloaded" })

        let downloads = rows(tabs[1])
        XCTAssertEqual(downloads.compactMap(\.text), [downloaded.title])
        XCTAssertEqual(downloads.map(\.isEnabled), [true])

        XCTAssertEqual(rows(tabs[2]).compactMap(\.text), ["Series", "Authors", "Lists"])
    }

    /// Skip forward and back are drawn by CarPlay from the remote
    /// commands (`RemoteControlTests`); the template adds the rest.
    func test_nowPlayingHasSpeedBookmarkAndChapters() {
        delegate.configureNowPlaying()
        let template = CPNowPlayingTemplate.shared
        XCTAssertTrue(template.nowPlayingButtons.contains { $0 is CPNowPlayingPlaybackRateButton })
        XCTAssertTrue(template.nowPlayingButtons.contains { $0 is CPNowPlayingImageButton }, "bookmark")
        XCTAssertTrue(template.isUpNextButtonEnabled)
        XCTAssertEqual(template.upNextTitle, "Chapters")
    }
}
