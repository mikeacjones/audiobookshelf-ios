import Foundation

struct LibrariesResponse: Decodable {
    let libraries: [Library]
}

struct Library: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let mediaType: String
    let icon: String?
    let displayOrder: Int?
    let settings: LibrarySettings?
    let createdAt: Int64?

    var isPodcast: Bool { mediaType == "podcast" }
}

struct LibrarySettings: Decodable, Hashable {
    let coverAspectRatio: Double?
    let audiobooksOnly: Bool?
    let hideSingleBookSeries: Bool?
}
