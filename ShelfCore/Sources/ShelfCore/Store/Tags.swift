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

    /// A typed tag as it is to be added: trimmed, nil if blank, and in a
    /// known tag's spelling when one matches ignoring case (the first in
    /// `names`), so "kids" adds the library's "Kids" rather than a
    /// second tag.
    public func spelling(for typed: String) -> String? {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return names.first { $0.caseInsensitiveCompare(trimmed) == .orderedSame } ?? trimmed
    }

    /// A book's tags as they are shown and matched: in the server's
    /// order, without blanks or repeats.
    public static func shown(_ raw: [String]?) -> [String] {
        var seen = Set<String>()
        return (raw ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0).inserted }
    }
}

/// Changes made to one book's tags, kept as additions and removals so
/// that they can be put onto the tags the book has when they are sent:
/// the server replaces the whole list, and the library's copy of it can
/// be hours old.
public struct TagEdit: Equatable, Sendable {
    public private(set) var added: [String] = []
    public private(set) var removed: Set<String> = []

    public init() {}

    public var isEmpty: Bool { added.isEmpty && removed.isEmpty }

    /// The book's tags with these changes: `current` (its shown tags)
    /// less the removals, then the additions in the order made.
    public func chosen(from current: [String]) -> [String] {
        current.filter { !removed.contains($0) } + added
    }

    /// Puts a tag on the book: takes back its removal, or adds it if
    /// the book does not have it.
    public mutating func add(_ tag: String, to current: [String]) {
        if removed.remove(tag) != nil || current.contains(tag) || added.contains(tag) { return }
        added.append(tag)
    }

    /// Takes a tag off the book: an addition is dropped, a tag the book
    /// had is removed.
    public mutating func remove(_ tag: String) {
        if let index = added.firstIndex(of: tag) { added.remove(at: index) } else { removed.insert(tag) }
    }

    /// `fresh` with every exact copy of a removed tag dropped and the
    /// additions appended unless already there; everything else is kept
    /// as it was, blanks and repeats included.
    public func merged(onto fresh: [String]) -> [String] {
        var result = fresh.filter { !removed.contains($0) }
        for tag in added where !result.contains(tag) { result.append(tag) }
        return result
    }
}

extension LibraryItem {
    /// The book's tags, by `TagIndex.shown(_:)`. A book has a tag when
    /// this contains its exact name.
    public var shownTags: [String] { TagIndex.shown(media.tags) }
}
