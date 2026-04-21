import Foundation

/// Shelves in `/api/libraries/:id/personalized`. The `type` field describes the
/// `entities` payload (`book`, `series`, `authors`, etc.). We decode entities as
/// `LibraryItem`s when the shelf is a book shelf; other shelf types expose their
/// raw entity count via `total` and are rendered as empty in the UI for now.
struct PersonalizedShelf: Decodable, Identifiable {
    let id: String
    let label: String
    let labelStringKey: String?
    let type: String
    let category: String?
    let total: Int?
    let entities: [LibraryItem]?

    var isBookShelf: Bool { type == "book" }

    private enum CodingKeys: String, CodingKey {
        case id, label, labelStringKey, type, category, total, entities
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.label = try c.decode(String.self, forKey: .label)
        self.labelStringKey = try c.decodeIfPresent(String.self, forKey: .labelStringKey)
        self.type = try c.decode(String.self, forKey: .type)
        self.category = try c.decodeIfPresent(String.self, forKey: .category)
        self.total = try c.decodeIfPresent(Int.self, forKey: .total)
        if self.type == "book" {
            self.entities = try c.decodeIfPresent([LibraryItem].self, forKey: .entities)
        } else {
            self.entities = nil
        }
    }
}
