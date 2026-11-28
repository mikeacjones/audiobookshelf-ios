import AppIntents
import Foundation

/// What the playback intents ask of the app. The app registers its
/// handler at launch; in the widget extension there is none, and the
/// system runs `AudioPlaybackIntent`s in the app's process anyway.
@MainActor
protocol PlaybackIntentHandling: AnyObject {
    func intentResume() async throws
    func intentPause() async
    func intentTogglePlayback() async throws
    func intentSkip(forward: Bool) async
    func intentStartSleepTimer(minutes: Int?) async
}

@MainActor
enum PlaybackIntentRouter {
    static weak var handler: PlaybackIntentHandling?
}

enum PlaybackIntentError: Error, CustomLocalizedStringResourceConvertible {
    case nothingToResume
    case notDownloaded
    case unavailable

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .nothingToResume: "There's no book to resume."
        case .notDownloaded: "That book isn't downloaded, and the server can't be reached."
        case .unavailable: "SpokenShelf couldn't start playback."
        }
    }
}

struct ResumeListeningIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Resume Listening"
    static let description = IntentDescription("Resumes the book you were listening to.")

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PlaybackIntentRouter.handler?.intentResume()
        return .result()
    }
}

struct PauseListeningIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Pause"

    @MainActor
    func perform() async throws -> some IntentResult {
        await PlaybackIntentRouter.handler?.intentPause()
        return .result()
    }
}

struct TogglePlaybackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause"

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PlaybackIntentRouter.handler?.intentTogglePlayback()
        return .result()
    }
}

struct SkipBackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Skip Back"

    @MainActor
    func perform() async throws -> some IntentResult {
        await PlaybackIntentRouter.handler?.intentSkip(forward: false)
        return .result()
    }
}

struct SkipForwardIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Skip Forward"

    @MainActor
    func perform() async throws -> some IntentResult {
        await PlaybackIntentRouter.handler?.intentSkip(forward: true)
        return .result()
    }
}

struct SetSleepTimerIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Set Sleep Timer"

    @Parameter(title: "Minutes", inclusiveRange: (5, 120))
    var minutes: Int?

    init() {}

    init(minutes: Int?) { self.minutes = minutes }

    @MainActor
    func perform() async throws -> some IntentResult {
        await PlaybackIntentRouter.handler?.intentStartSleepTimer(minutes: minutes)
        return .result()
    }
}

/// "Resume and start sleep timer", for bedtime: a Control Center control
/// and the Action button.
struct ResumeWithSleepTimerIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Resume with Sleep Timer"

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PlaybackIntentRouter.handler?.intentResume()
        await PlaybackIntentRouter.handler?.intentStartSleepTimer(minutes: nil)
        return .result()
    }
}
