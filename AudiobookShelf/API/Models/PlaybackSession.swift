import Foundation

/// Response from POST /api/items/:id/play
struct PlaybackSession: Decodable {
    let id: String
    let userId: String?
    let libraryId: String?
    let libraryItemId: String
    let bookId: String?
    let mediaType: String?
    let displayTitle: String
    let displayAuthor: String?
    let coverPath: String?
    let duration: Double
    let playMethod: Int
    let chapters: [BookChapter]?
    let audioTracks: [AudioTrack]
    let currentTime: Double?
    let startTime: Double?
    let startedAt: Int64?
    let serverVersion: String?
}

struct BookChapter: Decodable, Identifiable, Hashable {
    let id: Int
    let start: Double
    let end: Double
    let title: String

    var duration: Double { end - start }
}

struct AudioTrack: Decodable, Hashable {
    let index: Int
    let ino: String?
    let duration: Double
    let contentUrl: String
    let mimeType: String?
    let title: String?
    let startOffset: Double?
}

struct StartSessionRequest: Encodable {
    let deviceInfo: DeviceInfo
    let supportedMimeTypes: [String]
    let mediaPlayer: String
    let forceTranscode: Bool?
    let forceDirectPlay: Bool?

    struct DeviceInfo: Encodable {
        let deviceId: String
        let clientName: String
        let clientVersion: String
        let manufacturer: String
        let model: String
    }

    static func ios(deviceId: String, version: String = "0.1.0", model: String = "iPhone") -> StartSessionRequest {
        StartSessionRequest(
            deviceInfo: .init(
                deviceId: deviceId,
                clientName: "AudiobookShelf iOS",
                clientVersion: version,
                manufacturer: "Apple",
                model: model
            ),
            supportedMimeTypes: ["audio/mp4", "audio/mpeg", "audio/x-m4a", "audio/aac"],
            mediaPlayer: "avfoundation",
            forceTranscode: false,
            forceDirectPlay: false
        )
    }
}
