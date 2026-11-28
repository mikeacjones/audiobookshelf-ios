import AppIntents
import Foundation
import UIKit
import WidgetKit

/// A book from the local cache, so Shortcuts and Siri can find books by
/// title or author offline.
struct BookEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Audiobook")
    static let defaultQuery = BookQuery()

    let id: String
    let title: String
    let author: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(author)")
    }
}

struct BookQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [BookEntity] {
        guard let cache = AppModel.current?.cache else { return [] }
        return identifiers.compactMap { cache.book(id: $0) }.map(BookEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [BookEntity] {
        guard let cache = AppModel.current?.cache else { return [] }
        return cache.searchIndex.search(string, limit: 20).bookIDs.compactMap { cache.book(id: $0) }.map(BookEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [BookEntity] {
        guard let model = AppModel.current else { return [] }
        let sections = HomeSections(cache: model.cache, downloads: model.downloads, queue: model.queue, loadedID: model.player.loadedItem?.id)
        return ([sections.now].compactMap { $0 } + sections.continueListening + sections.recentlyAdded).prefix(10).map(BookEntity.init)
    }
}

extension BookEntity {
    init(_ item: LibraryItem) {
        self.init(id: item.id, title: item.title, author: item.authorName)
    }
}

struct PlayBookIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Book"
    static let description = IntentDescription("Plays an audiobook from your library.")

    @Parameter(title: "Book")
    var book: BookEntity

    init() {}

    init(book: BookEntity) { self.book = book }

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$book)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let model = AppModel.current else { throw PlaybackIntentError.unavailable }
        await model.launchIfNeeded()
        guard let item = model.cache.book(id: book.id) else { throw PlaybackIntentError.unavailable }
        guard model.isPlayable(item) else { throw PlaybackIntentError.notDownloaded }
        model.play(item)
        return .result()
    }
}

struct SpokenShelfShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ResumeListeningIntent(),
            phrases: ["Resume listening in \(.applicationName)", "Resume my audiobook in \(.applicationName)",
                      "Continue my book in \(.applicationName)"],
            shortTitle: "Resume Listening",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: PlayBookIntent(),
            phrases: ["Play \(\.$book) in \(.applicationName)", "Listen to \(\.$book) in \(.applicationName)"],
            shortTitle: "Play Book",
            systemImageName: "book"
        )
        AppShortcut(
            intent: SetSleepTimerIntent(),
            phrases: ["Set a sleep timer in \(.applicationName)"],
            shortTitle: "Sleep Timer",
            systemImageName: "moon.zzz"
        )
        AppShortcut(
            intent: PauseListeningIntent(),
            phrases: ["Pause \(.applicationName)"],
            shortTitle: "Pause",
            systemImageName: "pause.fill"
        )
    }
}

extension AppModel: PlaybackIntentHandling {
    func intentResume() async throws {
        await launchIfNeeded()
        guard let item = player.loadedItem else { throw PlaybackIntentError.nothingToResume }
        guard isPlayable(item) else { throw PlaybackIntentError.notDownloaded }
        if !player.isPlaying { play(item) }
    }

    func intentPause() async {
        player.pause()
    }

    func intentTogglePlayback() async throws {
        if player.isPlaying { player.pause() } else { try await intentResume() }
    }

    func intentSkip(forward: Bool) async {
        await launchIfNeeded()
        guard !isPlayerLocked, !settings.limitLockScreenControls else { return }
        forward ? player.skipForward() : player.skipBackward()
    }

    func intentStartSleepTimer(minutes: Int?) async {
        sleepTimer.start(minutes: minutes ?? settings.sleepTimerMinutes)
    }

    /// Keeps the widget's snapshot current: on load, play/pause and each
    /// position save. Timelines reload at most every 15 seconds, and on
    /// every play-state change.
    func publishWidgetSnapshot(force: Bool = false) {
        let item = player.loadedItem
        let snapshot = WidgetSnapshot(
            itemID: item?.id, title: item?.title ?? "", author: item?.authorName ?? "",
            progress: player.progress, timeLeft: player.timeLeftInBook, isPlaying: player.isPlaying, updatedAt: Date()
        )
        let previous = WidgetSnapshot.load()
        snapshot.save()
        if let item, previous.itemID != item.id, let url = LibraryService.coverURL(for: item),
           let image = CoverImageCache.shared.cached(url, maxPixel: 300), let data = image.jpegData(compressionQuality: 0.8),
           let coverURL = WidgetSnapshot.coverURL {
            try? data.write(to: coverURL, options: .atomic)
        }
        let changed = previous.itemID != snapshot.itemID || previous.isPlaying != snapshot.isPlaying
        if force || changed || snapshot.updatedAt.timeIntervalSince(previous.updatedAt) > 15 {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.widgetKind)
        }
        if changed {
            ControlCenter.shared.reloadAllControls()
        }
    }
}
