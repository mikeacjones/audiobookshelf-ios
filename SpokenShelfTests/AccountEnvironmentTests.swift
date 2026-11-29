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

@MainActor
final class AccountsTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "accounts-test-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    func test_aFreshInstallHasThePrimaryAccountAndItIsActive() {
        let accounts = Accounts(defaults: defaults)
        XCTAssertEqual(accounts.saved.map(\.id), [AccountEnvironment.primaryID])
        XCTAssertEqual(accounts.activeID, AccountEnvironment.primaryID)
        XCTAssertEqual(accounts.activeEnvironment.databaseURL, LibraryDatabase.defaultURL(), "an existing install's data is the primary account's")
        XCTAssertTrue(accounts.others.isEmpty)
    }

    func test_addedAccountsAndTheActiveOneSurviveARelaunch() {
        let accounts = Accounts(defaults: defaults)
        let second = accounts.add()
        accounts.setLabel("reader · books.example.com", for: second.id)
        accounts.activate(second.id)

        let relaunched = Accounts(defaults: defaults)
        XCTAssertEqual(relaunched.saved.map(\.id), [AccountEnvironment.primaryID, second.id])
        XCTAssertEqual(relaunched.activeID, second.id)
        XCTAssertEqual(relaunched.saved.last?.label, "reader · books.example.com")
        XCTAssertEqual(relaunched.others.map(\.id), [AccountEnvironment.primaryID])
        XCTAssertNotEqual(relaunched.activeEnvironment.databaseURL, LibraryDatabase.defaultURL())
        relaunched.remove(second.id)
    }

    func test_removingAnAccountErasesItAndMovesToAnother() throws {
        let accounts = Accounts(defaults: defaults)
        let second = accounts.add()
        let environment = AccountEnvironment.live(id: second.id)
        try environment.keychain.set("secret", for: Keychain.Key.password)
        _ = try LibraryDatabase(url: environment.databaseURL)
        accounts.activate(second.id)

        accounts.remove(second.id)
        XCTAssertEqual(accounts.saved.map(\.id), [AccountEnvironment.primaryID])
        XCTAssertEqual(accounts.activeID, AccountEnvironment.primaryID, "the one on screen was removed: another takes its place")
        XCTAssertNil(environment.keychain.get(Keychain.Key.password))
        XCTAssertFalse(FileManager.default.fileExists(atPath: environment.databaseURL.path))
        accounts.activate("no-such-account")
        XCTAssertEqual(accounts.activeID, AccountEnvironment.primaryID, "an unknown account cannot be activated")
    }

    func test_anAccountsNameFollowsItsSignIn() async throws {
        let model = AppModel(isDemo: true)
        XCTAssertNil(model.accountLabel, "signed out: nothing to call it")
        model.launch()
        await model.auth.signIn(url: DemoMode.baseURLString, username: DemoMode.username, password: DemoMode.password)
        XCTAssertEqual(model.accountLabel, "demo · \(DemoMode.host)")
        model.prepareToBeReplaced()
        XCTAssertFalse(model.liveUpdates.isRunning)
    }
}
