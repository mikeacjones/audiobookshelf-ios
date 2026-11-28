import Foundation
import ShelfCore

/// Search over the cached library, built once per cache reload. Every
/// field is folded (case, diacritics, apostrophes, punctuation) ahead of
/// time, so a query is a scan of short ASCII-ish strings: well under a
/// millisecond per thousand books.
struct SearchIndex: Sendable {
    struct Entry: Sendable {
        let id: String
        let title: [String]
        let author: [String]
        let narrator: [String]
        let series: [String]
        let subtitle: [String]
    }

    struct Results: Equatable, Sendable {
        var bookIDs: [String] = []
        var seriesNames: [String] = []
        var authorNames: [String] = []
        var narratorNames: [String] = []

        var isEmpty: Bool { bookIDs.isEmpty && seriesNames.isEmpty && authorNames.isEmpty && narratorNames.isEmpty }
    }

    private let entries: [Entry]
    private let seriesNames: [(display: String, tokens: [String])]
    private let authorNames: [(display: String, tokens: [String])]
    private let narratorNames: [(display: String, tokens: [String])]

    init(books: [LibraryItem]) {
        var series: [String: String] = [:]
        var authors: [String: String] = [:]
        var narrators: [String: String] = [:]
        entries = books.map { book in
            let seriesList = book.seriesMemberships.map(\.name)
            for s in seriesList { series[s.lowercased()] = s }
            for a in book.authorName.components(separatedBy: ", ") where !a.isEmpty { authors[a.lowercased()] = a }
            for n in (book.narratorName ?? "").components(separatedBy: ", ") where !n.isEmpty { narrators[n.lowercased()] = n }
            return Entry(
                id: book.id,
                title: Self.tokens(book.title),
                author: Self.tokens(book.authorName),
                narrator: Self.tokens(book.narratorName ?? ""),
                series: Self.tokens(seriesList.joined(separator: " ")),
                subtitle: Self.tokens(book.subtitle ?? "")
            )
        }
        func table(_ map: [String: String]) -> [(String, [String])] {
            map.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.map { ($0, Self.tokens($0)) }
        }
        seriesNames = table(series)
        authorNames = table(authors)
        narratorNames = table(narrators)
    }

    /// Every query token must prefix some token of the field (in any
    /// order), so "holmes sher" finds "The Adventures of Sherlock Holmes".
    /// Books matching on title rank first, then author, narrator, series.
    func search(_ query: String, limit: Int = 200) -> Results {
        let q = Self.tokens(query)
        guard !q.isEmpty else { return Results() }

        var ranked: [(rank: Int, index: Int)] = []
        for (index, entry) in entries.enumerated() {
            let rank: Int
            if Self.matches(q, entry.title) { rank = 0 }
            else if Self.matches(q, entry.author) { rank = 1 }
            else if Self.matches(q, entry.series) { rank = 2 }
            else if Self.matches(q, entry.narrator) { rank = 3 }
            else if Self.matches(q, entry.subtitle) { rank = 4 }
            else if Self.matches(q, entry.title + entry.author + entry.series + entry.narrator) { rank = 5 }
            else { continue }
            ranked.append((rank, index))
        }
        ranked.sort { $0.rank != $1.rank ? $0.rank < $1.rank : $0.index < $1.index }

        var results = Results()
        results.bookIDs = ranked.prefix(limit).map { entries[$0.index].id }
        results.seriesNames = seriesNames.filter { Self.matches(q, $0.tokens) }.map(\.display)
        results.authorNames = authorNames.filter { Self.matches(q, $0.tokens) }.map(\.display)
        results.narratorNames = narratorNames.filter { Self.matches(q, $0.tokens) }.map(\.display)
        return results
    }

    private static func matches(_ query: [String], _ field: [String]) -> Bool {
        guard !field.isEmpty else { return false }
        return query.allSatisfy { q in field.contains { $0.hasPrefix(q) } }
    }

    /// Folds case, diacritics and width, drops apostrophes (so "dont"
    /// finds "Don't"), and splits on everything that isn't a letter or
    /// digit.
    static func tokens(_ text: String) -> [String] {
        let folded = text
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
        return folded
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
}
