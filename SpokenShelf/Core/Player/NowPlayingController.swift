import Foundation
import MediaPlayer
import UIKit

/// What the lock screen, Control Center, CarPlay and remotes may do. Built
/// from the settings and the player lock.
struct RemoteControlPolicy: Equatable, Sendable {
    var scrubbing = false
    var buttons: SettingsStore.LockScreenButtons = .skip
    var headphonePresses: SettingsStore.HeadphonePresses = .skip
    /// The master switch, or the player lock: play/pause only.
    var playPauseOnly = false
    var skipBack: Double = 15
    var skipForward: Double = 30

    var allowsSkip: Bool { !playPauseOnly && buttons == .skip }
    /// Next/previous track commands. They carry headphone double and
    /// triple presses, and show on the lock screen when skip is off.
    var allowsTrackCommands: Bool { !playPauseOnly && buttons != .none }
    var allowsScrubbing: Bool { !playPauseOnly && scrubbing }
    /// What next/previous do: chapters on the lock screen in Chapters
    /// mode; otherwise what the headphone setting says.
    var trackCommandsMoveByChapter: Bool { buttons == .chapters || headphonePresses == .chapters }
}

/// Publishes the loaded book to the system's Now Playing surface and
/// routes remote commands back. Exactly one implementation is active in a
/// process: Apple documents that the iOS 27 NowPlaying framework must not
/// be mixed with MPNowPlayingInfoCenter and MPRemoteCommandCenter.
@MainActor
protocol NowPlayingPublishing: AnyObject {
    func bind(to player: PlayerEngine)
    func apply(_ policy: RemoteControlPolicy)
    func refreshMetadata()
    func refreshElapsed()
    func clear()
}

enum NowPlayingPublisherFactory {
    /// The NowPlaying framework on iOS 27 and later, MediaPlayer before.
    /// `nowplaying.forceMediaPlayer` in UserDefaults forces MediaPlayer, as
    /// an escape hatch while the new framework is young.
    @MainActor
    static func make(defaults: UserDefaults = .standard) -> NowPlayingPublishing {
        if #available(iOS 27, *), !defaults.bool(forKey: "nowplaying.forceMediaPlayer") {
            return NowPlayingFrameworkPublisher()
        }
        return MediaPlayerPublisher()
    }
}

/// Remote commands shared by both publishers, so they behave the same.
@MainActor
enum RemoteCommandActions {
    static func play(_ player: PlayerEngine?) { player?.play() }
    static func pause(_ player: PlayerEngine?) { player?.pause() }
    static func toggle(_ player: PlayerEngine?) { player?.togglePlay() }

    static func skipForward(_ player: PlayerEngine?, policy: RemoteControlPolicy) {
        guard policy.allowsSkip else { return }
        player?.skipForward(cause: .lockScreen)
    }

    static func skipBackward(_ player: PlayerEngine?, policy: RemoteControlPolicy) {
        guard policy.allowsSkip else { return }
        player?.skipBackward(cause: .lockScreen)
    }

    static func next(_ player: PlayerEngine?, policy: RemoteControlPolicy) {
        guard policy.allowsTrackCommands else { return }
        if policy.trackCommandsMoveByChapter { player?.nextChapter(cause: .headphones) }
        else { player?.skipForward(cause: .headphones) }
    }

    static func previous(_ player: PlayerEngine?, policy: RemoteControlPolicy) {
        guard policy.allowsTrackCommands else { return }
        if policy.trackCommandsMoveByChapter { player?.previousChapter(cause: .headphones) }
        else { player?.skipBackward(cause: .headphones) }
    }

    static func seek(_ player: PlayerEngine?, to position: Double, policy: RemoteControlPolicy) {
        guard policy.allowsScrubbing else { return }
        player?.seek(to: position, cause: .lockScreen)
    }
}

/// MediaPlayer-based publisher for iOS 26.
@MainActor
final class MediaPlayerPublisher: NowPlayingPublishing {
    private weak var player: PlayerEngine?
    private var policy = RemoteControlPolicy()
    private let artwork = NowPlayingArtworkLoader()

    init() {
        setupCommands()
        apply(policy)
    }

    func bind(to player: PlayerEngine) {
        self.player = player
    }

    /// Commands that aren't allowed are disabled *and* lose their target,
    /// so the lock screen and Control Center draw no control for them; a
    /// position command without a target makes the progress bar read-only.
    func apply(_ policy: RemoteControlPolicy) {
        self.policy = policy
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: policy.skipForward)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: policy.skipBack)]
        configure(center.skipForwardCommand, enabled: policy.allowsSkip) { [weak self] _ in
            guard let self else { return }
            RemoteCommandActions.skipForward(self.player, policy: self.policy)
        }
        configure(center.skipBackwardCommand, enabled: policy.allowsSkip) { [weak self] _ in
            guard let self else { return }
            RemoteCommandActions.skipBackward(self.player, policy: self.policy)
        }
        configure(center.nextTrackCommand, enabled: policy.allowsTrackCommands) { [weak self] _ in
            guard let self else { return }
            RemoteCommandActions.next(self.player, policy: self.policy)
        }
        configure(center.previousTrackCommand, enabled: policy.allowsTrackCommands) { [weak self] _ in
            guard let self else { return }
            RemoteCommandActions.previous(self.player, policy: self.policy)
        }
        configure(center.changePlaybackPositionCommand, enabled: policy.allowsScrubbing) { [weak self] event in
            guard let self, let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return }
            RemoteCommandActions.seek(self.player, to: position, policy: self.policy)
        }
        // Seek-forward/backward (press and hold) would move the position
        // with no undo; never offered.
        center.seekForwardCommand.isEnabled = false
        center.seekBackwardCommand.isEnabled = false
        center.changePlaybackRateCommand.isEnabled = false
        refreshMetadata()
    }

    /// Replaces a command's target. The handler is `@Sendable` and hops to
    /// the main actor itself: the system doesn't promise to call it on the
    /// main thread, and an inherited-isolation closure would trap in
    /// Swift 6 when called from another queue.
    private func configure(
        _ command: MPRemoteCommand,
        enabled: Bool,
        action: @escaping @MainActor (MPRemoteCommandEvent) -> Void
    ) {
        command.removeTarget(nil)
        command.isEnabled = enabled
        guard enabled else { return }
        command.addTarget { @Sendable event in
            nonisolated(unsafe) let event = event
            Task { @MainActor in action(event) }
            return .success
        }
    }

    private func setupCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in RemoteCommandActions.play(self?.player) }
            return .success
        }
        center.pauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in RemoteCommandActions.pause(self?.player) }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in RemoteCommandActions.toggle(self?.player) }
            return .success
        }
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
    }

    func refreshMetadata() {
        guard let player, let item = player.loadedItem else { return }
        artwork.load(url: player.coverURL) { [weak self] in self?.refreshMetadata() }

        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = item.title
        info[MPMediaItemPropertyArtist] = item.authorName
        info[MPMediaItemPropertyAlbumTitle] = item.seriesName ?? item.title
        if let narrator = item.narratorName { info[MPMediaItemPropertyComposer] = narrator }
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        info[MPMediaItemPropertyMediaType] = MPMediaType.audioBook.rawValue
        info[MPNowPlayingInfoPropertyExternalContentIdentifier] = item.id
        info[MPMediaItemPropertyPlaybackDuration] = player.duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = player.isPlaying ? Double(player.rate) : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = Double(player.rate)
        if let index = player.currentChapterIndex {
            info[MPNowPlayingInfoPropertyChapterNumber] = index
            info[MPNowPlayingInfoPropertyChapterCount] = player.chapters.count
        }
        if let image = artwork.image {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = player.isPlaying ? .playing : .paused
    }

    func refreshElapsed() {
        guard let player else { return }
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo, info[MPMediaItemPropertyTitle] != nil else {
            return refreshMetadata()
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = player.isPlaying ? Double(player.rate) : 0.0
        if let index = player.currentChapterIndex {
            info[MPNowPlayingInfoPropertyChapterNumber] = index
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = player.isPlaying ? .playing : .paused
    }

    func clear() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        artwork.reset()
    }
}

/// Loads cover art once per book for the Now Playing surfaces, from the
/// cover cache when it is there (offline included).
@MainActor
final class NowPlayingArtworkLoader {
    private(set) var image: UIImage?
    private var url: URL?
    private var task: Task<Void, Never>?

    func load(url newURL: URL?, onLoad: @escaping @MainActor () -> Void) {
        guard newURL != url else { return }
        task?.cancel()
        url = newURL
        image = nil
        guard let newURL else { return }
        if let hit = CoverImageCache.shared.cached(newURL) {
            image = hit
            return
        }
        task = Task { [weak self] in
            let loaded = await CoverImageCache.shared.load(newURL)
            guard let self, !Task.isCancelled, self.url == newURL, let loaded else { return }
            self.image = loaded
            onLoad()
        }
    }

    func reset() {
        task?.cancel()
        url = nil
        image = nil
    }
}
