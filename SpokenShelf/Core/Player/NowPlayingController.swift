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

    private func setupCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            guard let self, let player = self.player else { return .commandFailed }
            player.play()
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            guard let self, let player = self.player else { return .commandFailed }
            player.pause()
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self, let player = self.player else { return .commandFailed }
            player.togglePlay()
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [30]
        center.skipForwardCommand.addTarget { [weak self] _ in
            guard let self, let player = self.player else { return .commandFailed }
            player.skipForward()
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [30]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            guard let self, let player = self.player else { return .commandFailed }
            player.skipBackward()
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self,
                  let player = self.player,
                  let posEvent = event as? MPChangePlaybackPositionCommandEvent
            else { return .commandFailed }
            player.seek(to: posEvent.positionTime)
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
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: cover.size) { _ in cover }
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
