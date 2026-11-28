import Foundation

public struct LibrariesResponse: Decodable, Sendable {
    public let libraries: [Library]
}

public struct Library: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let mediaType: String
    public let icon: String?
    public let displayOrder: Int?
    public let settings: LibrarySettings?
    public let createdAt: Int64?

    public init(
        id: String,
        name: String,
        mediaType: String,
        icon: String?,
        displayOrder: Int?,
        settings: LibrarySettings?,
        createdAt: Int64?
    ) {
        self.id = id
        self.name = name
        self.mediaType = mediaType
        self.icon = icon
        self.displayOrder = displayOrder
        self.settings = settings
        self.createdAt = createdAt
    }

    public var isPodcast: Bool { mediaType == "podcast" }
}

public struct LibrarySettings: Decodable, Hashable, Sendable {
    public let coverAspectRatio: Double?
    public let audiobooksOnly: Bool?
    public let hideSingleBookSeries: Bool?
}
