import Foundation
import MediaPlayer
import UIKit

/// Bridges `PlayerEngine` into `MPNowPlayingInfoCenter` and the
/// `MPRemoteCommandCenter`. Commands are enabled/disabled based on the
/// current lock-screen settings.
@MainActor
final class NowPlayingController {
    private weak var player: PlayerEngine?
    private var coverImage: UIImage?
    private var coverImageURL: URL?
    private var coverLoadTask: Task<Void, Never>?

    var allowScrubbing: Bool = true {
        didSet { updateCommandAvailability() }
    }
    var allowSkip: Bool = true {
        didSet { updateCommandAvailability() }
    }

    /// Seconds the lock-screen skip buttons move by.
    var skipInterval: Double = 30 {
        didSet { applySkipInterval() }
    }

    init() {
        setupCommands()
    }

    private func applySkipInterval() {
        let center = MPRemoteCommandCenter.shared()
        let interval = [NSNumber(value: skipInterval)]
        center.skipForwardCommand.preferredIntervals = interval
        center.skipBackwardCommand.preferredIntervals = interval
    }

    func bind(to player: PlayerEngine) {
        self.player = player
        skipInterval = player.skipInterval
        updateCommandAvailability()
    }

    /// Remote command handlers are `@Sendable` and hop to the main actor
    /// themselves. The system does not promise to call them on the main
    /// thread, and a handler that merely inherited this class's isolation
    /// would trap in Swift 6 when called from another queue.
    private func setupCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.player?.play() }
            return .success
        }
        center.pauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.player?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.player?.togglePlay() }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [30]
        center.skipForwardCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.player?.skipForward() }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [30]
        center.skipBackwardCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.player?.skipBackward() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                return .commandFailed
            }
            Task { @MainActor in self?.player?.seek(to: position) }
            return .success
        }
    }

    private func updateCommandAvailability() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = allowSkip
        center.skipBackwardCommand.isEnabled = allowSkip
        center.changePlaybackPositionCommand.isEnabled = allowScrubbing
    }

    func refreshMetadata() {
        guard let player else { return }
        let currentCoverURL = player.coverURL
        if coverImageURL != currentCoverURL {
            coverLoadTask?.cancel()
            coverImage = nil
            coverImageURL = currentCoverURL
            if let currentCoverURL {
                loadCoverImage(from: currentCoverURL)
            }
        } else if coverImage == nil, coverLoadTask == nil, let currentCoverURL {
            loadCoverImage(from: currentCoverURL)
        }

        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = player.loadedItem?.title ?? player.session?.displayTitle ?? ""
        info[MPMediaItemPropertyArtist] = player.loadedItem?.authorName ?? player.session?.displayAuthor ?? ""
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        info[MPMediaItemPropertyPlaybackDuration] = player.duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = player.isPlaying ? Double(player.rate) : 0.0
        if let cover = coverImage {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: cover.size) { @Sendable _ in cover }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = player.isPlaying ? .playing : .paused
    }

    func refreshElapsed() {
        guard let player else { return }
        guard MPNowPlayingInfoCenter.default().nowPlayingInfo != nil else {
            refreshMetadata()
            return
        }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        if info[MPMediaItemPropertyTitle] == nil || info[MPMediaItemPropertyPlaybackDuration] == nil {
            refreshMetadata()
            return
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = player.isPlaying ? Double(player.rate) : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = player.isPlaying ? .playing : .paused
    }

    private func loadCoverImage(from url: URL) {
        coverLoadTask?.cancel()
        coverLoadTask = Task { [weak self] in
            let image: UIImage?
            if let (data, _) = try? await URLSession.shared.data(from: url), !Task.isCancelled {
                image = UIImage(data: data)
            } else {
                image = nil
            }
            await MainActor.run {
                guard let self, self.coverImageURL == url else { return }
                self.coverLoadTask = nil
                guard let image else { return }
                self.coverImage = image
                self.refreshMetadata()
            }
        }
    }

    func clear() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        coverImage = nil
        coverImageURL = nil
        coverLoadTask?.cancel()
    }
}
