import Foundation

/// Response from GET /api/items/:id?expanded=1 — includes chapters and audio files.
/// Shape is a superset of LibraryItem; we only decode the extra pieces we need
/// here and ignore the common metadata.
struct ExpandedItemResponse: Decodable {
    let id: String
    let media: ExpandedMedia
}

struct ExpandedMedia: Decodable {
    let id: String
    let chapters: [BookChapter]?
    let duration: Double?
    /// One entry per audio file, in playback order.
    let tracks: [AudioTrack]?
}
