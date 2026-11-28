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

    /// `playMethod` value for files served as-is (not transcoded).
    static let directPlay = 0
}

struct BookChapter: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let start: Double
    let end: Double
    let title: String

    var duration: Double { end - start }
}

struct AudioTrack: Codable, Hashable, Sendable {
    let index: Int
    let ino: String?
    let duration: Double
    let contentUrl: String
    let mimeType: String?
    let title: String?
    let startOffset: Double?
    let metadata: FileMetadata?

    struct FileMetadata: Codable, Hashable, Sendable {
        let filename: String?
        let ext: String?
        /// File size in bytes, used to verify downloads.
        var size: Int64? = nil
    }

    /// File extension to save a download under. AVFoundation picks the
    /// decoder for a local file from its extension, so an MP3 saved as
    /// `.m4b` won't play.
    var fileExtension: String {
        // The extension comes from the server and ends up in a file name.
        if let ext = FileNameSanitizer.fileExtension(metadata?.ext) {
            return ext
        }
        switch mimeType?.lowercased() {
        case "audio/mpeg": return "mp3"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/aac": return "aac"
        case "audio/ogg": return "ogg"
        case "audio/opus": return "opus"
        case "audio/wav", "audio/x-wav": return "wav"
        case "audio/x-m4a": return "m4a"
        default: return "m4b"
        }
    }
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

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    }

    static func ios(deviceId: String, version: String = StartSessionRequest.appVersion, model: String = "iPhone") -> StartSessionRequest {
        StartSessionRequest(
            deviceInfo: .init(
                deviceId: deviceId,
                clientName: "SpokenShelf",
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
