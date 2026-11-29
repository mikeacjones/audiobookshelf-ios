import XCTest
@testable import SpokenShelf
@testable import ShelfCore

@MainActor
final class AccountEnvironmentTests: XCTestCase {
    private var made: [AccountEnvironment] = []

    override func tearDown() async throws {
        for environment in made { environment.eraseEverything() }
        made = []
    }

    private func account() -> AccountEnvironment {
        let environment = AccountEnvironment.live(id: "test-" + UUID().uuidString.lowercased())
        made.append(environment)
        return environment
    }

    func test_thePrimaryAccountKeepsTheLocationsTheAppAlwaysUsed() {
        let primary = AccountEnvironment.live()
        XCTAssertEqual(primary.id, AccountEnvironment.primaryID)
        XCTAssertEqual(primary.keychain.service, Keychain().service, "an existing sign-in is found where it was left")
        XCTAssertEqual(primary.databaseURL, LibraryDatabase.defaultURL())
        XCTAssertEqual(primary.progressDirectory, PlaybackProgressStore.defaultDirectory())
        XCTAssertEqual(primary.downloadsDirectory, DownloadStore.defaultDirectory())
        XCTAssertEqual(primary.downloadSessionIdentifier, DownloadManager.sessionIdentifier, "downloads in flight still report to the app")
        XCTAssertTrue(primary.defaults === UserDefaults.standard)
    }

    func test_anotherAccountSharesNothingWithThePrimaryOrWithAThird() {
        let primary = AccountEnvironment.live()
        let a = account(), b = account()
        for other in [a, b] {
            XCTAssertNotEqual(other.keychain.service, primary.keychain.service)
            XCTAssertNotEqual(other.databaseURL, primary.databaseURL)
            XCTAssertNotEqual(other.progressDirectory, primary.progressDirectory)
            XCTAssertNotEqual(other.downloadsDirectory, primary.downloadsDirectory)
            XCTAssertNotEqual(other.downloadSessionIdentifier, primary.downloadSessionIdentifier)
            XCTAssertFalse(other.defaults === primary.defaults)
            XCTAssertTrue(other.settingsDefaults === UserDefaults.standard, "settings are the listener's, not the account's")
        }
        XCTAssertNotEqual(a.keychain.service, b.keychain.service)
        XCTAssertNotEqual(a.databaseURL, b.databaseURL)
        XCTAssertNotEqual(a.downloadsDirectory, b.downloadsDirectory)
    }

    func test_twoAccountsKeepTheirSecretsAndLibrariesApart() throws {
        let a = account(), b = account()
        try a.keychain.set("token-a", for: Keychain.Key.accessToken)
        try b.keychain.set("token-b", for: Keychain.Key.accessToken)
        XCTAssertEqual(a.keychain.get(Keychain.Key.accessToken), "token-a")
        XCTAssertEqual(b.keychain.get(Keychain.Key.accessToken), "token-b")

        // The same book id on both, as two users of one server have.
        let modelA = AppModel(environment: a), modelB = AppModel(environment: b)
        Task { _ = await modelA.bookmarks.add(itemID: "same-book", time: 10, title: "from a") }
        let added = expectation(description: "bookmark stored")
        Task {
            _ = await modelA.bookmarks.add(itemID: "same-book", time: 20, title: "also a")
            added.fulfill()
        }
        wait(for: [added], timeout: 5)
        XCTAssertEqual(modelA.bookmarks.bookmarks(for: "same-book").count, 2)
        XCTAssertTrue(modelB.bookmarks.bookmarks(for: "same-book").isEmpty, "the other account sees none of it")
        modelA.defaults.set("lib-a", forKey: "library.selectedID")
        XCTAssertNil(modelB.defaults.string(forKey: "library.selectedID"))
        modelA.player.teardown()
        modelB.player.teardown()
    }

    func test_erasingAnAccountLeavesNothingOfItAndNothingElseIsTouched() throws {
        let doomed = account(), kept = account()
        for environment in [doomed, kept] {
            try environment.keychain.set("secret", for: Keychain.Key.password)
            try environment.keychain.set("https://example.com", for: Keychain.Key.serverURL)
            _ = try LibraryDatabase(url: environment.databaseURL)
            try FileManager.default.createDirectory(at: environment.downloadsDirectory, withIntermediateDirectories: true)
            try Data("audio".utf8).write(to: environment.downloadsDirectory.appendingPathComponent("book.m4b"))
            try FileManager.default.createDirectory(at: environment.progressDirectory, withIntermediateDirectories: true)
            environment.defaults.set("lib", forKey: "library.selectedID")
        }
        UserDefaults.standard.set(77, forKey: "account-test.untouched")
        defer { UserDefaults.standard.removeObject(forKey: "account-test.untouched") }

        doomed.eraseEverything()
        XCTAssertNil(doomed.keychain.get(Keychain.Key.password))
        XCTAssertNil(doomed.keychain.get(Keychain.Key.serverURL))
        XCTAssertFalse(FileManager.default.fileExists(atPath: doomed.databaseURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: doomed.downloadsDirectory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: doomed.progressDirectory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: doomed.databaseURL.deletingLastPathComponent().path), "its folder is gone")
        XCTAssertNil(AccountEnvironment.live(id: doomed.id).defaults.string(forKey: "library.selectedID"))

        XCTAssertEqual(kept.keychain.get(Keychain.Key.password), "secret")
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.downloadsDirectory.appendingPathComponent("book.m4b").path))
        XCTAssertEqual(kept.defaults.string(forKey: "library.selectedID"), "lib")
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "account-test.untouched"), 77)
    }

    func test_theDemoIsAnAccountOfItsOwn() {
        let demo = AccountEnvironment.demo
        XCTAssertTrue(demo.isDemo)
        XCTAssertNotEqual(demo.keychain.service, Keychain().service)
        XCTAssertNotEqual(demo.databaseURL, LibraryDatabase.defaultURL())
        XCTAssertFalse(demo.settingsDefaults === UserDefaults.standard, "the demo never changes a real listener's settings")
        XCTAssertNotNil(demo.localMedia)
    }
}
