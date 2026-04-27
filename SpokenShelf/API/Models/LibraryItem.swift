import Foundation

struct LibraryItem: Decodable, Identifiable, Hashable {
    let id: String
    let libraryId: String
    let mediaType: String
    let addedAt: Int64
    let updatedAt: Int64?
    let media: Media
    let numFiles: Int?
    let size: Int64?

    var title: String { media.metadata.title ?? "Untitled" }
    var authorName: String { media.metadata.authorName ?? "" }
    var narratorName: String? { media.metadata.narratorName?.isEmpty == false ? media.metadata.narratorName : nil }
    var duration: Double { media.duration ?? 0 }
    var numChapters: Int { media.numChapters ?? 0 }
    var seriesName: String? { media.metadata.seriesName?.isEmpty == false ? media.metadata.seriesName : nil }
    var publishedYear: String? { media.metadata.publishedYear }
    var description: String? { media.metadata.description }
    var coverAvailable: Bool { media.coverPath?.isEmpty == false }
}

struct Media: Decodable, Hashable {
    let id: String
    let metadata: MediaMetadata
    let coverPath: String?
    let tags: [String]?
    let numTracks: Int?
    let numAudioFiles: Int?
    let numChapters: Int?
    let duration: Double?
    let size: Int64?
}

struct MediaMetadata: Decodable, Hashable {
    let title: String?
    let subtitle: String?
    let authorName: String?
    let narratorName: String?
    let seriesName: String?
    let genres: [String]?
    let publishedYear: String?
    let description: String?
    let isbn: String?
    let asin: String?
    let language: String?
    let explicit: Bool?
    let abridged: Bool?
}

/// `/api/libraries/:id/items` response envelope.
struct PagedLibraryItemsResponse: Decodable {
    let results: [LibraryItem]
    let total: Int
    let limit: Int
    let page: Int
}
