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

    private let service: LibraryService
    private let token: String?

    var state: LoadState = .idle
    var libraries: [Library] = []
    var selectedLibraryID: String?
    var shelves: [PersonalizedShelf] = []
    var allBooks: [LibraryItem] = []
    var collections: [AbsCollection] = []
    var progressByItem: [String: MediaProgress] = [:]

    init(service: LibraryService, token: String?) {
        self.service = service
        self.token = token
    }

    var selectedLibrary: Library? {
        libraries.first(where: { $0.id == selectedLibraryID }) ?? libraries.first
    }

    func coverURL(for item: LibraryItem) -> URL? {
        service.coverURL(itemId: item.id, token: token)
    }

    /// Continue Listening shelf items — from the personalized API when available,
    /// otherwise derived locally from `progressByItem`.
    var continueListening: [LibraryItem] {
        if let shelf = shelves.first(where: { $0.labelStringKey == "LabelContinueListening" || $0.label == "Continue Listening" }),
           let entities = shelf.entities {
            return entities
        }
        return allBooks
            .compactMap { item -> (LibraryItem, Int64)? in
                guard let p = progressByItem[item.id], !p.isFinished, p.progress > 0 else { return nil }
                return (item, p.lastUpdate ?? 0)
            }
            .sorted { $0.1 > $1.1 }
            .map { $0.0 }
    }

    func load() async {
        state = .loading
        do {
            async let me = service.me()
            async let libs = service.libraries()
            let (meResp, libraries) = try await (me, libs)

            self.libraries = libraries
            self.progressByItem = meResp.progressByItem

            guard let primary = libraries.first else {
                self.state = .loaded
                return
            }
            self.selectedLibraryID = primary.id

            async let shelvesTask = service.personalized(libraryId: primary.id)
            async let itemsTask = service.items(libraryId: primary.id, limit: 100, sort: "media.metadata.title")
            async let collectionsTask = service.collections(libraryId: primary.id)

            let (shelves, paged, collections) = try await (shelvesTask, itemsTask, collectionsTask)
            self.shelves = shelves
            self.allBooks = paged.results
            self.collections = collections
            self.state = .loaded
        } catch {
            self.state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    func refresh() async { await load() }
}
