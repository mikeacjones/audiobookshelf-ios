import Foundation
import Observation

@Observable
@MainActor
final class LibraryStore {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    enum Sort: String, CaseIterable, Identifiable {
        case title, addedAt, author, updatedAt
        var id: String { rawValue }
        var label: String {
            switch self {
            case .title: return "Title"
            case .addedAt: return "Date Added"
            case .author: return "Author"
            case .updatedAt: return "Last Updated"
            }
        }
        var apiKey: String {
            switch self {
            case .title: return "media.metadata.title"
            case .addedAt: return "addedAt"
            case .author: return "media.metadata.authorName"
            case .updatedAt: return "updatedAt"
            }
        }
    }

    private let service: LibraryService
    private let token: String?
    private let downloadStore: DownloadStore?
    private let progressStore: PlaybackProgressStore?
    private let pageSize = 60

    var state: LoadState = .idle
    var libraries: [Library] = []
    var selectedLibraryID: String?
    var shelves: [PersonalizedShelf] = []
    var allBooks: [LibraryItem] = []
    var collections: [AbsCollection] = []
    var series: [AbsSeries] = []
    var progressByItem: [String: MediaProgress] = [:]
    private(set) var isOfflineMode = false

    /// Items the user has explicitly removed from the Continue Listening
    /// shelf since the last load. Reconciled on refresh.
    private var locallyHiddenFromContinue: Set<String> = []
    /// Series the user has explicitly removed from Continue Series. We
    /// hide all of their books from the Continue Series shelf locally
    /// until the next refresh reflects server state.
    private var locallyHiddenSeries: Set<String> = []

    var sort: Sort = .addedAt
    var sortDescending: Bool = true
    var searchTerm: String = ""

    private(set) var currentPage: Int = 0
    private(set) var totalItems: Int = 0
    private(set) var isLoadingMore: Bool = false

    var hasMoreItems: Bool { allBooks.count < totalItems }

    init(
        service: LibraryService,
        token: String?,
        downloadStore: DownloadStore? = nil,
        progressStore: PlaybackProgressStore? = nil
    ) {
        self.service = service
        self.token = token
        self.downloadStore = downloadStore
        self.progressStore = progressStore
    }

    var selectedLibrary: Library? {
        libraries.first(where: { $0.id == selectedLibraryID }) ?? libraries.first
    }

    func coverURL(for item: LibraryItem) -> URL? {
        service.coverURL(itemId: item.id, token: token)
    }

    var bookShelves: [PersonalizedShelf] {
        shelves.filter { $0.isBookShelf && !($0.entities?.isEmpty ?? true) }
    }

    var filteredBooks: [LibraryItem] {
        let term = searchTerm.trimmingCharacters(in: .whitespaces).lowercased()
        guard !term.isEmpty else { return allBooks }
        return allBooks.filter {
            $0.title.lowercased().contains(term)
                || $0.authorName.lowercased().contains(term)
        }
    }

    /// Continue Listening shelf items — from the personalized API when available,
    /// otherwise derived locally from `progressByItem`. Items the user has
    /// explicitly removed via context menu are filtered out.
    var continueListening: [LibraryItem] {
        let raw: [LibraryItem]
        if let shelf = shelves.first(where: { $0.labelStringKey == "LabelContinueListening" || $0.label == "Continue Listening" }),
           let entities = shelf.entities {
            raw = entities
        } else {
            raw = allBooks
                .compactMap { item -> (LibraryItem, Int64)? in
                    guard let p = progressByItem[item.id], !p.isFinished, p.effectiveProgress > 0 else { return nil }
                    return (item, p.lastUpdate ?? 0)
                }
                .sorted { $0.1 > $1.1 }
                .map { $0.0 }
        }
        return raw.filter { !locallyHiddenFromContinue.contains($0.id) }
    }

    /// Continue Series shelf items, with any series the user locally
    /// removed (pending refresh) filtered out.
    var continueSeries: [LibraryItem] {
        let shelf = shelves.first(where: {
            $0.labelStringKey == "LabelContinueSeries" || $0.label == "Continue Series"
        })
        let entities = shelf?.entities ?? []
        guard !locallyHiddenSeries.isEmpty else { return entities }
        let hiddenBookIDs = Set(
            series
                .filter { locallyHiddenSeries.contains($0.id) }
                .flatMap { ($0.books ?? []).map(\.id) }
        )
        return entities.filter { !hiddenBookIDs.contains($0.id) }
    }

    /// Which series (if any) contains this library item. Used by the
    /// "Remove from Continue Series" action.
    func seriesID(containing itemID: String) -> String? {
        series.first(where: { ($0.books ?? []).contains(where: { $0.id == itemID }) })?.id
    }

    func load() async {
        state = .loading
        currentPage = 0
        do {
            async let me = service.me()
            async let libs = service.libraries()
            let (meResp, libraries) = try await (me, libs)

            progressStore?.merge(serverProgress: meResp.progressByItem)
            self.libraries = libraries
            self.progressByItem = mergedProgress(with: meResp.progressByItem)
            self.isOfflineMode = false

            guard let primary = libraries.first else {
                self.state = .loaded
                return
            }
            self.selectedLibraryID = primary.id

            async let shelvesTask = service.personalized(libraryId: primary.id)
            async let itemsTask = service.items(
                libraryId: primary.id,
                limit: pageSize,
                page: 0,
                sort: sort.apiKey,
                desc: sortDescending
            )
            async let collectionsTask = service.collections(libraryId: primary.id)
            async let seriesTask = service.series(libraryId: primary.id)

            let (shelves, paged, collections, series) = try await (shelvesTask, itemsTask, collectionsTask, seriesTask)
            downloadStore?.cacheMetadata(for: paged.results)
            self.shelves = shelves
            self.allBooks = paged.results
            self.totalItems = paged.total
            self.collections = collections
            self.series = series.sorted { lhs, rhs in
                (lhs.nameIgnorePrefix ?? lhs.name).localizedCaseInsensitiveCompare(rhs.nameIgnorePrefix ?? rhs.name) == .orderedAscending
            }
            self.state = .loaded
            // Server state is authoritative after a load — clear any
            // optimistic hides we were carrying.
            self.locallyHiddenFromContinue.removeAll()
            self.locallyHiddenSeries.removeAll()
            await backfillDownloadedMetadataIfNeeded()
        } catch {
            if loadOfflineDownloads() { return }
            self.state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    @discardableResult
    private func loadOfflineDownloads() -> Bool {
        guard let downloadStore else { return false }
        let records = downloadStore.completed.filter { downloadStore.localURL(for: $0.id) != nil }
        guard !records.isEmpty else { return false }

        let library = Library(
            id: "offline-downloads",
            name: "Downloaded Books",
            mediaType: "book",
            icon: "books",
            displayOrder: 0,
            settings: nil,
            createdAt: nil
        )
        self.libraries = [library]
        self.selectedLibraryID = library.id
        self.shelves = []
        self.allBooks = records.map(Self.offlineItem(from:))
        self.collections = []
        self.series = []
        self.progressByItem = offlineProgress(for: records)
        self.totalItems = allBooks.count
        self.currentPage = 0
        self.isOfflineMode = true
        self.locallyHiddenFromContinue.removeAll()
        self.locallyHiddenSeries.removeAll()
        self.state = .loaded
        return true
    }

    private static func offlineItem(from record: DownloadRecord) -> LibraryItem {
        if let cached = record.cachedItem {
            return cached
        }
        return LibraryItem(
            id: record.id,
            libraryId: "offline-downloads",
            mediaType: "book",
            addedAt: Int64(record.startedAt.timeIntervalSince1970 * 1000),
            updatedAt: record.completedAt.map { Int64($0.timeIntervalSince1970 * 1000) },
            media: Media(
                id: record.id,
                metadata: MediaMetadata(
                    title: record.title,
                    subtitle: nil,
                    authorName: record.author,
                    narratorName: nil,
                    seriesName: nil,
                    genres: nil,
                    publishedYear: nil,
                    description: nil,
                    isbn: nil,
                    asin: nil,
                    language: nil,
                    explicit: nil,
                    abridged: nil
                ),
                coverPath: nil,
                tags: nil,
                numTracks: 1,
                numAudioFiles: 1,
                numChapters: nil,
                duration: record.duration,
                size: record.totalBytes
            ),
            numFiles: 1,
            size: record.totalBytes
        )
    }

    private func mergedProgress(with serverProgress: [String: MediaProgress]) -> [String: MediaProgress] {
        guard let progressStore else { return serverProgress }
        var merged = serverProgress
        for local in progressStore.records.values {
            let serverUpdatedAt = serverProgress[local.itemId]?.lastUpdate ?? 0
            if local.pendingSync || local.updatedAt > serverUpdatedAt {
                merged[local.itemId] = local.mediaProgress
            }
        }
        return merged
    }

    private func offlineProgress(for records: [DownloadRecord]) -> [String: MediaProgress] {
        guard let progressStore else { return [:] }
        let downloadedIDs = Set(records.map(\.id))
        return Dictionary(
            uniqueKeysWithValues: progressStore.records.values
                .filter { downloadedIDs.contains($0.itemId) }
                .map { ($0.itemId, $0.mediaProgress) }
        )
    }

    /// Pull-to-refresh flow: re-fetch in the background and merge results
    /// into the store without flipping `state` to `.loading`, so the UI
    /// stays on-screen. SwiftUI's `.refreshable` already shows a
    /// progress indicator for the gesture.
    func refresh() async {
        guard let libraryID = selectedLibraryID else {
            await load()
            return
        }
        do {
            async let me = service.me()
            async let shelvesTask = service.personalized(libraryId: libraryID)
            async let itemsTask = service.items(
                libraryId: libraryID,
                limit: pageSize,
                page: 0,
                sort: sort.apiKey,
                desc: sortDescending
            )
            async let collectionsTask = service.collections(libraryId: libraryID)
            async let seriesTask = service.series(libraryId: libraryID)
            let (meResp, shelves, paged, collections, series) = try await (me, shelvesTask, itemsTask, collectionsTask, seriesTask)

            progressStore?.merge(serverProgress: meResp.progressByItem)
            downloadStore?.cacheMetadata(for: paged.results)
            self.progressByItem = mergedProgress(with: meResp.progressByItem)
            self.shelves = shelves
            self.allBooks = paged.results
            self.totalItems = paged.total
            self.currentPage = 0
            self.collections = collections
            self.series = series.sorted { lhs, rhs in
                (lhs.nameIgnorePrefix ?? lhs.name).localizedCaseInsensitiveCompare(rhs.nameIgnorePrefix ?? rhs.name) == .orderedAscending
            }
            self.isOfflineMode = false
            self.locallyHiddenFromContinue.removeAll()
            self.locallyHiddenSeries.removeAll()
            await backfillDownloadedMetadataIfNeeded()
        } catch {
            if loadOfflineDownloads() { return }
            #if DEBUG
            print("[LibraryStore] refresh failed: \(error)")
            #endif
        }
    }

    /// Hide a single item from the Continue Listening shelf.
    func hideFromContinueListening(_ item: LibraryItem) async {
        locallyHiddenFromContinue.insert(item.id)
        let update = MediaProgressUpdate(hideFromContinueListening: true)
        do {
            try await service.updateProgress(itemId: item.id, update: update)
        } catch {
            #if DEBUG
            print("[LibraryStore] hide from continue failed: \(error)")
            #endif
        }
    }

    /// Hide a whole series from the Continue Series shelf.
    func removeSeriesFromContinue(_ seriesID: String) async {
        locallyHiddenSeries.insert(seriesID)
        do {
            try await service.removeSeriesFromContinueListening(seriesId: seriesID)
        } catch {
            #if DEBUG
            print("[LibraryStore] remove series from continue failed: \(error)")
            #endif
        }
    }

    func loadMoreItems() async {
        guard !isOfflineMode else { return }
        guard !isLoadingMore, hasMoreItems, let libraryID = selectedLibraryID else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let nextPage = currentPage + 1
            let paged = try await service.items(
                libraryId: libraryID,
                limit: pageSize,
                page: nextPage,
                sort: sort.apiKey,
                desc: sortDescending
            )
            self.allBooks.append(contentsOf: paged.results)
            self.currentPage = nextPage
            self.totalItems = paged.total
        } catch {
            // Silent — the current list is still valid.
        }
    }

    /// Marks a library item as finished (or un-finished) on the server and
    /// updates the local progress cache so the UI reflects the change
    /// immediately. Ignores server errors — a later refresh reconciles.
    func setFinished(_ item: LibraryItem, _ finished: Bool) async {
        let update = MediaProgressUpdate(
            duration: item.duration > 0 ? item.duration : nil,
            currentTime: finished ? item.duration : 0,
            progress: finished ? 1.0 : 0.0,
            isFinished: finished
        )
        do {
            try await service.updateProgress(itemId: item.id, update: update)
        } catch {
            #if DEBUG
            print("[LibraryStore] setFinished sync failed: \(error)")
            #endif
        }

        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let existing = progressByItem[item.id]
        progressByItem[item.id] = MediaProgress(
            id: existing?.id ?? item.id,
            libraryItemId: item.id,
            episodeId: nil,
            duration: item.duration,
            progress: finished ? 1.0 : 0.0,
            currentTime: finished ? item.duration : 0,
            isFinished: finished,
            hideFromContinueListening: existing?.hideFromContinueListening,
            lastUpdate: now,
            startedAt: existing?.startedAt ?? now,
            finishedAt: finished ? now : nil
        )
    }

    func changeSort(to newSort: Sort, descending: Bool) async {
        sort = newSort
        sortDescending = descending
        if isOfflineMode {
            sortOfflineBooks()
            return
        }
        guard let libraryID = selectedLibraryID else { return }
        do {
            let paged = try await service.items(
                libraryId: libraryID,
                limit: pageSize,
                page: 0,
                sort: sort.apiKey,
                desc: descending
            )
            allBooks = paged.results
            totalItems = paged.total
            currentPage = 0
        } catch {
            // keep previous list
        }
    }

    private func sortOfflineBooks() {
        allBooks.sort { lhs, rhs in
            let comparison: ComparisonResult
            switch sort {
            case .title:
                comparison = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            case .addedAt:
                comparison = lhs.addedAt == rhs.addedAt ? .orderedSame : (lhs.addedAt < rhs.addedAt ? .orderedAscending : .orderedDescending)
            case .author:
                comparison = lhs.authorName.localizedCaseInsensitiveCompare(rhs.authorName)
            case .updatedAt:
                let lhsDate = lhs.updatedAt ?? lhs.addedAt
                let rhsDate = rhs.updatedAt ?? rhs.addedAt
                comparison = lhsDate == rhsDate ? .orderedSame : (lhsDate < rhsDate ? .orderedAscending : .orderedDescending)
            }
            if comparison == .orderedSame {
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            return sortDescending ? comparison == .orderedDescending : comparison == .orderedAscending
        }
    }

    private func backfillDownloadedMetadataIfNeeded() async {
        guard let downloadStore, !isOfflineMode else { return }
        let records = downloadStore.completed.filter { record in
            guard downloadStore.localURL(for: record.id) != nil else { return false }
            guard let cached = record.cachedItem else { return true }
            return cached.description?.isEmpty != false || cached.coverAvailable == false || (record.chapters?.isEmpty ?? true)
        }
        for record in records.prefix(20) {
            do {
                async let itemTask = service.item(id: record.id, expanded: true)
                async let chaptersTask = service.chapters(itemId: record.id)
                let (item, chapters) = try await (itemTask, chaptersTask)
                downloadStore.cacheMetadata(for: item, chapters: chapters)
                if let coverURL = coverURL(for: item) {
                    _ = await CoverImageCache.shared.load(coverURL)
                }
            } catch {
                #if DEBUG
                print("[LibraryStore] downloaded metadata backfill failed for \(record.id): \(error)")
                #endif
            }
        }
    }
}
