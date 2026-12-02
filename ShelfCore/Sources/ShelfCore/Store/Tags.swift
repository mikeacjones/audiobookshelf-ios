import Foundation

/// Tags as values. A tag is its exact text, as the server stores it:
/// "Kids", "kids" and " Kids " are three tags. An entry that is blank
/// after trimming, or a repeat of one before it, is not a tag; the server
/// keeps both as they were sent.
public struct TagIndex: Sendable {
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
