import Foundation
import AVFoundation
import Observation
import UIKit

@Observable
@MainActor
final class PlayerEngine {
    enum State: Equatable {
        case idle
        case loading
        case ready
        case playing
        case paused
        case failed(String)
    }

    // MARK: - Observable state

    private(set) var state: State = .idle
    private(set) var loadedItem: LibraryItem?
    private(set) var session: PlaybackSession?
    private(set) var chapters: [BookChapter] = []
    private(set) var duration: Double = 0
    private(set) var currentTime: Double = 0
    private(set) var rate: Float = 1.0
    private(set) var coverURL: URL?
    private(set) var lastError: String?

    /// When set, the player auto-pauses at this instant. Nil = no timer.
    private(set) var sleepTimerDeadline: Date?
    private(set) var sleepTimerChapterEnd: Double?
    private var sleepTimerTask: Task<Void, Never>?

    var isPlaying: Bool { state == .playing }
    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }

    var currentChapter: BookChapter? {
        Self.chapter(at: currentTime, in: chapters)
    }

    var currentChapterIndex: Int? {
        guard let current = currentChapter else { return nil }
        return chapters.firstIndex(of: current)
    }

    static func chapter(at time: Double, in chapters: [BookChapter]) -> BookChapter? {
        if let hit = chapters.first(where: { time >= $0.start && time < $0.end }) {
            return hit
        }
        if let last = chapters.last, time >= last.start {
            return last
        }
        return nil
    }

    // MARK: - Dependencies

    private let service: () -> LibraryService
    private let tokenProvider: () -> String?
    private let deviceID: String
    var downloadStore: DownloadStore?
    var progressStore = PlaybackProgressStore()
    private(set) weak var nowPlaying: NowPlayingController?

    // MARK: - AVFoundation

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var mediaServicesResetObserver: NSObjectProtocol?
    private var becameActiveObserver: NSObjectProtocol?
    private var progressSyncTask: Task<Void, Never>?

    init(
        service: @escaping () -> LibraryService,
        tokenProvider: @escaping () -> String?,
        deviceID: String
    ) {
        self.service = service
        self.tokenProvider = tokenProvider
        self.deviceID = deviceID
        observeInterruptions()
        observePlaybackRecovery()
    }

    /// Keep our state in sync with AVAudioSession interruptions (phone
    /// calls, other apps taking the session). Without this, after a
    /// declined call the system has already paused AVPlayer but our
    /// state still says .playing, so the button shows "Pause" while no
    /// audio is actually playing.
    private func observeInterruptions() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                self?.handleInterruption(note)
            }
        }
    }

    private func observePlaybackRecovery() {
        mediaServicesResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.recoverPlaybackPresentation(reactivateSession: true)
            }
        }

        becameActiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.recoverPlaybackPresentation(reactivateSession: false)
            }
        }
    }

    private func recoverPlaybackPresentation(reactivateSession: Bool) {
        guard loadedItem != nil else { return }
        if reactivateSession || isPlaying {
            AudioSession.configureForPlayback()
        }
        nowPlaying?.refreshMetadata()
    }

    private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        switch type {
        case .began:
            // System paused us. Reflect that in our state + Now Playing
            // so the UI isn't lying about being in a "playing" state.
            if state == .playing {
                state = .paused
                stopProgressSync()
                nowPlaying?.refreshElapsed()
            }
        case .ended:
            let rawOpts = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let opts = AVAudioSession.InterruptionOptions(rawValue: rawOpts)
            if opts.contains(.shouldResume), loadedItem != nil {
                // Reactivate the session — the system deactivated it
                // during the interruption — then kick playback back on.
                AudioSession.configureForPlayback()
                play()
            }
        @unknown default:
            break
        }
    }

    func attach(nowPlaying: NowPlayingController) {
        self.nowPlaying = nowPlaying
        nowPlaying.bind(to: self)
    }

    // MARK: - Loading

    func load(item: LibraryItem) async {
        if loadedItem?.id == item.id {
            switch state {
            case .idle, .failed:
                break
            default:
                return
            }
        }
        state = .loading
        loadedItem = item
        lastError = nil
        chapters = []
        session = nil
        duration = item.duration
        currentTime = progressStore.record(for: item.id)?.currentTime ?? 0
        coverURL = service().coverURL(itemId: item.id, token: tokenProvider())
        nowPlaying?.refreshMetadata()
        do {
            AudioSession.configureForPlayback()
            let hadPendingLocalProgress = progressStore.record(for: item.id)?.pendingSync == true
            await syncPendingProgress()
            let svc = service()
            async let chaptersCall = svc.chapters(itemId: item.id)
            async let sessionCall = svc.startPlaybackSession(itemId: item.id, deviceId: deviceID)
            let (chs, sess) = try await (chaptersCall, sessionCall)
            self.session = sess
            self.chapters = chs.isEmpty ? (sess.chapters ?? []) : chs
            self.duration = sess.duration > 0 ? sess.duration : item.duration
            self.currentTime = startTime(
                serverTime: sess.currentTime,
                local: progressStore.record(for: item.id),
                preferLocal: hadPendingLocalProgress
            )
            self.coverURL = svc.coverURL(itemId: item.id, token: tokenProvider())

            try configurePlayer(session: sess, service: svc, startTime: currentTime)
            state = .ready
            nowPlaying?.refreshMetadata()
        } catch {
            if let local = downloadStore?.localURL(for: item.id) {
                do {
                    let startTime = progressStore.record(for: item.id)?.currentTime
                    self.currentTime = startTime ?? 0
                    try configureLocalPlayer(url: local, startTime: startTime)
                    state = .ready
                    nowPlaying?.refreshMetadata()
                    return
                } catch {
                    state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
                    lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    return
                }
            }
            state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func startTime(serverTime: Double?, local: PlaybackProgressRecord?, preferLocal: Bool) -> Double {
        guard let local else { return serverTime ?? 0 }
        return (preferLocal || local.pendingSync) ? local.currentTime : (serverTime ?? local.currentTime)
    }

    private func configurePlayer(session: PlaybackSession, service: LibraryService, startTime: Double?) throws {
        guard let track = session.audioTracks.first else {
            throw PlayerError.noAudioTracks
        }

        let asset: AVURLAsset
        if let itemID = loadedItem?.id, let local = downloadStore?.localURL(for: itemID) {
            asset = AVURLAsset(url: local)
        } else {
            let baseURL = service.client.baseURL
            let rel = track.contentUrl.hasPrefix("/") ? track.contentUrl : "/" + track.contentUrl
            guard let url = URL(string: rel, relativeTo: baseURL)?.absoluteURL else {
                throw PlayerError.invalidTrackURL
            }
            var headers: [String: String] = [:]
            if let token = tokenProvider(), !token.isEmpty {
                headers["Authorization"] = "Bearer \(token)"
            }
            asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        }
        configurePlayer(asset: asset, startTime: startTime)
    }

    private func configureLocalPlayer(url: URL, startTime: Double?) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PlayerError.localFileMissing
        }
        configurePlayer(asset: AVURLAsset(url: url), startTime: startTime)
    }

    private func configurePlayer(asset: AVURLAsset, startTime: Double?) {
        let playerItem = AVPlayerItem(asset: asset)
        let newPlayer = AVPlayer(playerItem: playerItem)
        newPlayer.automaticallyWaitsToMinimizeStalling = true

        cleanUpPlayer()
        self.player = newPlayer

        if let start = startTime, start > 0 {
            newPlayer.seek(to: CMTime(seconds: start, preferredTimescale: 600))
        }

        observeTime(on: newPlayer)
        observeEnd(on: playerItem)
    }

    private func observeTime(on player: AVPlayer) {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            Task { @MainActor in
                self.currentTime = time.seconds.isFinite ? time.seconds : self.currentTime
                self.pauseIfChapterSleepTimerReached()
                self.nowPlaying?.refreshElapsed()
            }
        }
    }

    private func pauseIfChapterSleepTimerReached() {
        guard let end = sleepTimerChapterEnd, currentTime >= max(end - 0.25, 0) else { return }
        pause()
        sleepTimerChapterEnd = nil
    }

    private func observeEnd(on item: AVPlayerItem) {
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.state = .paused
                self.currentTime = self.duration
                self.stopProgressSync()
                self.nowPlaying?.refreshElapsed()
                await self.syncProgress(finished: true)
            }
        }
    }

    private func cleanUpPlayer() {
        if let observer = timeObserver, let player {
            player.removeTimeObserver(observer)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player?.pause()
        player = nil
    }

    // MARK: - Transport

    func play() {
        guard let player else { return }
        AudioSession.configureForPlayback()
        player.rate = rate
        state = .playing
        startProgressSync()
        Task { await syncPendingProgress() }
        nowPlaying?.refreshMetadata()
    }

    func pause() {
        player?.pause()
        if state == .playing { state = .paused }
        stopProgressSync()
        Task { await syncProgress(finished: false) }
        nowPlaying?.refreshElapsed()
    }

    func togglePlay() { isPlaying ? pause() : play() }

    func seek(to seconds: Double) {
        let clamped = min(max(seconds, 0), max(duration, 0))
        currentTime = clamped
        player?.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        Task { await syncProgress(finished: false) }
    }

    func skipForward(seconds: Double = 30) { seek(to: currentTime + seconds) }
    func skipBackward(seconds: Double = 30) { seek(to: currentTime - seconds) }

    func seekToChapter(_ chapter: BookChapter) { seek(to: chapter.start) }

    static let rateOptions: [Float] = [0.75, 1.0, 1.2, 1.5, 2.0]

    func cycleRate() {
        let ordered = Self.rateOptions
        let idx = ordered.firstIndex(where: { abs($0 - rate) < 0.001 }) ?? 1
        let next = ordered[(idx + 1) % ordered.count]
        setRate(next)
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        if isPlaying { player?.rate = newRate }
        nowPlaying?.refreshElapsed()
    }

    // MARK: - Progress sync

    private func startProgressSync() {
        progressSyncTask?.cancel()
        progressSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30 * 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                await self.syncProgress(finished: false)
            }
        }
    }

    private func stopProgressSync() {
        progressSyncTask?.cancel()
        progressSyncTask = nil
    }

    private func syncProgress(finished: Bool) async {
        guard let item = loadedItem, duration > 0 else { return }
        let record = progressStore.save(
            itemId: item.id,
            duration: duration,
            currentTime: currentTime,
            isFinished: finished,
            pendingSync: true
        )
        do {
            try await service().updateProgress(itemId: item.id, update: record.update)
            progressStore.markSynced(itemId: item.id)
        } catch {
            #if DEBUG
            print("[PlayerEngine] progress sync failed: \(error)")
            #endif
        }
    }

    func syncPendingProgress() async {
        let pending = progressStore.pendingRecords
        guard !pending.isEmpty else { return }

        let serverProgress: [String: MediaProgress]
        do {
            serverProgress = (try await service().me()).progressByItem
        } catch {
            #if DEBUG
            print("[PlayerEngine] pending progress lookup failed: \(error)")
            #endif
            return
        }

        for record in pending {
            if let server = serverProgress[record.itemId],
               let serverUpdatedAt = server.lastUpdate,
               serverUpdatedAt > record.updatedAt {
                progressStore.save(serverProgress: server)
                continue
            }
            do {
                try await service().updateProgress(itemId: record.itemId, update: record.update)
                progressStore.markSynced(itemId: record.itemId)
            } catch {
                #if DEBUG
                print("[PlayerEngine] pending progress sync failed: \(error)")
                #endif
                return
            }
        }
    }

    // MARK: - Sleep timer

    /// Start (or replace) a sleep timer that will pause playback after
    /// `minutes` minutes. Passing a non-positive value cancels the timer.
    func startSleepTimer(minutes: Int) {
        cancelSleepTimer()
        guard minutes > 0 else { return }
        let deadline = Date().addingTimeInterval(Double(minutes) * 60)
        sleepTimerDeadline = deadline
        sleepTimerTask = Task { [weak self] in
            let interval = UInt64(minutes) * 60 * 1_000_000_000
            try? await Task.sleep(nanoseconds: interval)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.pause()
                self.sleepTimerDeadline = nil
                self.sleepTimerTask = nil
            }
        }
    }

    func startSleepTimerAtEndOfChapter() {
        cancelSleepTimer()
        guard let chapter = currentChapter else { return }
        sleepTimerChapterEnd = chapter.end
    }

    func cancelSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerDeadline = nil
        sleepTimerChapterEnd = nil
    }

    func teardown() {
        stopProgressSync()
        cancelSleepTimer()
        cleanUpPlayer()
        nowPlaying?.clear()
        AudioSession.deactivate()
        state = .idle
        loadedItem = nil
        session = nil
        chapters = []
        currentTime = 0
        duration = 0
    }
}

enum PlayerError: LocalizedError {
    case noAudioTracks
    case invalidTrackURL
    case localFileMissing

    var errorDescription: String? {
        switch self {
        case .noAudioTracks: return "No audio tracks in playback session"
        case .invalidTrackURL: return "Audio track URL is invalid"
        case .localFileMissing: return "Downloaded audio file is missing"
        }
    }
}
