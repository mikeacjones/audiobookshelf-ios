import Foundation

/// Shelves in `/api/libraries/:id/personalized`. The `type` field describes the
/// `entities` payload:
///  - `book`  → `[LibraryItem]` in `bookEntities`
///  - `series` → `[AbsSeries]` in `seriesEntities`
///  - anything else (e.g. `authors`) → not decoded, rendered as empty
public struct PersonalizedShelf: Decodable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let labelStringKey: String?
    public let type: String
    public let category: String?
    public let total: Int?
    public let bookEntities: [LibraryItem]?
    public let seriesEntities: [AbsSeries]?

    public var isBookShelf: Bool { type == "book" }
    public var isSeriesShelf: Bool { type == "series" }

    /// Legacy accessor used by existing views that only care about book shelves.
    public var entities: [LibraryItem]? { bookEntities }

    private enum CodingKeys: String, CodingKey {
        case id, label, labelStringKey, type, category, total, entities
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.label = try c.decode(String.self, forKey: .label)
        self.labelStringKey = try c.decodeIfPresent(String.self, forKey: .labelStringKey)
        self.type = try c.decode(String.self, forKey: .type)
        self.category = try c.decodeIfPresent(String.self, forKey: .category)
        self.total = try c.decodeIfPresent(Int.self, forKey: .total)
        switch self.type {
        case "book":
            self.bookEntities = try c.decodeIfPresent([LibraryItem].self, forKey: .entities)
            self.seriesEntities = nil
        case "series":
            self.bookEntities = nil
            self.seriesEntities = try c.decodeIfPresent([AbsSeries].self, forKey: .entities)
        default:
            self.bookEntities = nil
            self.seriesEntities = nil
        }
    }
}
