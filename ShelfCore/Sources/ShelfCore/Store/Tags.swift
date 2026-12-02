import Foundation

/// Tags as values. A tag is its exact text, as the server stores it:
/// "Kids", "kids" and " Kids " are three tags. An entry that is blank
/// after trimming, or a repeat of one before it, is not a tag; the server
/// keeps both as they were sent.
///
/// The index holds the tags of a set of books: a library's, for the
/// Library's tag filter and the cache's list.
public struct TagIndex: Equatable, Sendable {
    /// Each shown tag of the books once, in `localizedStandardCompare`
    /// order; names that differ only by case stay apart.
    public let names: [String]
    private let known: Set<String>

    public init(books: [LibraryItem]) {
        known = Set(books.flatMap(\.shownTags))
        names = known.sorted {
            let order = $0.localizedStandardCompare($1)
            return order == .orderedSame ? $0 < $1 : order == .orderedAscending
        }
    }

    /// Whether a book carries a tag of exactly this name.
    public func contains(_ name: String) -> Bool { known.contains(name) }

    /// A book's tags as they are shown and matched: in the server's
    /// order, without blanks or repeats.
    public static func shown(_ raw: [String]?) -> [String] {
        var seen = Set<String>()
        return (raw ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0).inserted }
    }
}

extension LibraryItem {
    /// The book's tags, by `TagIndex.shown(_:)`. A book has a tag when
    /// this contains its exact name.
    public var shownTags: [String] { TagIndex.shown(media.tags) }
}
