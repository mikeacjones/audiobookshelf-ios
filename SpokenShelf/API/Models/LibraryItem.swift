import Foundation

struct LibraryItem: Codable, Identifiable, Hashable {
    let id: String
    let libraryId: String
    let mediaType: String
    let addedAt: Int64
    let updatedAt: Int64?
    let media: Media
    let numFiles: Int?
    let size: Int64?

    var title: String { media.metadata.title ?? "Untitled" }
    var authorName: String {
        if let name = media.metadata.authorName, !name.isEmpty { return name }
        return media.metadata.authors?.map(\.name).joined(separator: ", ") ?? ""
    }
    var narratorName: String? {
        if let name = media.metadata.narratorName, !name.isEmpty { return name }
        let joined = media.metadata.narrators?.joined(separator: ", ")
        return joined?.isEmpty == false ? joined : nil
    }
    var duration: Double { media.duration ?? 0 }
    var numChapters: Int { media.numChapters ?? 0 }
    var seriesName: String? {
        if let name = media.metadata.seriesName, !name.isEmpty { return name }
        let joined = media.metadata.series?.items.map { s in s.sequence.map { "\(s.name) #\($0)" } ?? s.name }.joined(separator: ", ")
        return joined?.isEmpty == false ? joined : nil
    }
    var publishedYear: String? { media.metadata.publishedYear }
    var description: String? { media.metadata.description }
    var coverAvailable: Bool { media.coverPath?.isEmpty == false }
    var subtitle: String? { media.metadata.subtitle?.isEmpty == false ? media.metadata.subtitle : nil }

    /// Each series the book belongs to with its position, parsed from the
    /// listing's `seriesName` ("Name #1, Other Series #2.5").
    var seriesMemberships: [(name: String, sequence: String?)] {
        if let series = media.metadata.series?.items, !series.isEmpty {
            return series.map { ($0.name, $0.sequence) }
        }
        return SeriesNameParser.parse(media.metadata.seriesName ?? "")
    }
}

enum SeriesNameParser {
    /// Parses "Series A #1, Series B #2.5, Series C" into names and
    /// sequences. Series names can themselves contain ", ", so a piece
    /// without a "#" is only split off when it is followed by a piece that
    /// carries a sequence of its own.
    static func parse(_ raw: String) -> [(name: String, sequence: String?)] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var result: [(String, String?)] = []
        for piece in trimmed.components(separatedBy: ", ") {
            let part = piece.trimmingCharacters(in: .whitespaces)
            guard !part.isEmpty else { continue }
            if let hash = part.range(of: " #", options: .backwards) {
                let name = String(part[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces)
                let sequence = String(part[hash.upperBound...]).trimmingCharacters(in: .whitespaces)
                result.append((name, sequence.isEmpty ? nil : sequence))
            } else {
                result.append((part, nil))
            }
        }
        return result
    }

    /// Orders series sequences numerically where they are numbers ("1.5"
    /// sorts between "1" and "2"), and textually otherwise; books without a
    /// sequence go last.
    static func precedes(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return false
        case (nil, _): return false
        case (_, nil): return true
        case let (l?, r?):
            if let a = Double(l), let b = Double(r), a != b { return a < b }
            return l.localizedStandardCompare(r) == .orderedAscending
        }
    }
}

struct Media: Codable, Hashable {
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

struct MediaMetadata: Codable, Hashable {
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
    /// Sort keys the server computes ("Hobbit, The", "Tolkien, J. R. R.").
    /// Present on library item listings; absent on older payloads.
    var titleIgnorePrefix: String? = nil
    var authorNameLF: String? = nil
    var publisher: String? = nil
    /// Expanded payloads (`?expanded=1`, search) carry these structured
    /// lists instead of the joined name strings.
    var authors: [NamedRef]? = nil
    var narrators: [String]? = nil
    var series: SeriesRefList? = nil

    struct NamedRef: Codable, Hashable, Sendable {
        let id: String
        let name: String
    }

    struct SeriesRef: Codable, Hashable, Sendable {
        let id: String
        let name: String
        let sequence: String?
    }

    /// Expanded items send a list; series shelf entries send one object.
    struct SeriesRefList: Codable, Hashable, Sendable {
        var items: [SeriesRef]

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let list = try? container.decode([SeriesRef].self) { items = list }
            else if let one = try? container.decode(SeriesRef.self) { items = [one] }
            else { items = [] }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(items)
        }
    }
}

/// `/api/libraries/:id/items` response envelope.
struct PagedLibraryItemsResponse: Decodable {
    let results: [LibraryItem]
    let total: Int
    let limit: Int
    let page: Int
}
