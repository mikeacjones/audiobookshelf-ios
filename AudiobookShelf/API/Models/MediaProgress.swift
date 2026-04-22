import Foundation

struct MediaProgress: Decodable, Hashable, Identifiable {
    let id: String
    let libraryItemId: String
    let episodeId: String?
    let duration: Double
    let progress: Double
    let currentTime: Double
    let isFinished: Bool
    let hideFromContinueListening: Bool?
    let lastUpdate: Int64?
    let startedAt: Int64?
    let finishedAt: Int64?
}

/// Payload to PATCH /api/me/progress/:libraryItemId
struct MediaProgressUpdate: Encodable {
    var duration: Double?
    var currentTime: Double?
    var progress: Double?
    var isFinished: Bool?
    var hideFromContinueListening: Bool?
}
