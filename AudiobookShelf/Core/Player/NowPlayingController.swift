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
    private var coverLoadTask: Task<Void, Never>?

    var allowScrubbing: Bool = true {
        didSet { updateCommandAvailability() }
    }
    var allowSkip: Bool = true {
        didSet { updateCommandAvailability() }
    }

    init() {
        setupCommands()
    }

    func bind(to player: PlayerEngine) {
        self.player = player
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
            player.skipForward(seconds: 30)
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [30]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            guard let self, let player = self.player else { return .commandFailed }
            player.skipBackward(seconds: 30)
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
        center.skipForwardCommand.isEnabled = allowSkip
        center.skipBackwardCommand.isEnabled = allowSkip
        center.changePlaybackPositionCommand.isEnabled = allowScrubbing
    }

    func refreshMetadata() {
        guard let player else { return }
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

        if coverImage == nil, let url = player.coverURL {
            loadCoverImage(from: url)
        }
    }

    func refreshElapsed() {
        guard let player else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = player.isPlaying ? Double(player.rate) : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadCoverImage(from url: URL) {
        coverLoadTask?.cancel()
        coverLoadTask = Task { [weak self] in
            guard let data = try? Data(contentsOf: url),
                  let image = UIImage(data: data) else { return }
            await MainActor.run {
                self?.coverImage = image
                self?.refreshMetadata()
            }
        }
    }

    func clear() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        coverImage = nil
        coverLoadTask?.cancel()
    }
}
