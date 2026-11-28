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

    private let service: @MainActor () -> LibraryService
    private let tokenProvider: @MainActor () -> String?
    private let deviceID: String
    var downloadStore: DownloadStore?
    var progressStore = PlaybackProgressStore()

    /// Seconds the skip buttons and lock-screen skip commands move by.
    var skipInterval: Double = 30 {
        didSet { nowPlaying?.skipInterval = skipInterval }
    }

    /// Called after a book has been loaded for streaming (not from a
    /// download). The app uses it for auto-download.
    var onStreamingLoad: ((LibraryItem) -> Void)?
    private(set) weak var nowPlaying: NowPlayingController?

    // MARK: - AVFoundation

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?

    /// One audio file positioned on the book's timeline. `currentTime`,
    /// `duration`, chapters and seeking are all in book time; the player
    /// itself only ever holds one file.
    private struct Track {
        let url: URL
        let headers: [String: String]
        let startOffset: Double
        let duration: Double
    }

    private var tracks: [Track] = []
    private var trackIndex = 0
    /// True between swapping the player's file and the seek into it
    /// landing, so time-observer ticks from the old position are ignored.
    private var isSwitchingTrack = false
    /// Counts file swaps, so a seek completion from an earlier swap can't
    /// clear the flag for a later one.
    private var switchGeneration = 0

    /// Whether `session` is still open on the server and should receive
    /// sync and close calls.
    private var sessionIsOpen = false
    /// Playback time accumulated since the last successful session sync.
    private var listenedSinceSync: Double = 0
    private var lastTick: Date?
    private var lastRecoveryAttempt: Date?
    private var interruptionObserver: NSObjectProtocol?
    private var mediaServicesResetObserver: NSObjectProtocol?
    private var becameActiveObserver: NSObjectProtocol?
    private var progressSyncTask: Task<Void, Never>?
    /// The one sync allowed in flight, and whether another was asked for
    /// while it ran. See `requestSync`.
    private var syncTask: Task<Void, Never>?
    private var syncRequested = false
    private var closeTask: Task<Void, Never>?

    init(
        service: @escaping @MainActor () -> LibraryService,
        tokenProvider: @escaping @MainActor () -> String?,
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
        ) { @Sendable [weak self] note in
            // Read the payload here: `Notification` can't cross to the main actor.
            let info = note.userInfo
            let type = (info?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = AVAudioSession.InterruptionOptions(rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            Task { @MainActor in
                self?.handleInterruption(type: type, options: options)
            }
        }
    }

    private func observePlaybackRecovery() {
        mediaServicesResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { @Sendable [weak self] _ in
            Task { @MainActor in
                self?.recoverPlaybackPresentation(reactivateSession: true)
            }
        }

        becameActiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { @Sendable [weak self] _ in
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

    private func handleInterruption(type: AVAudioSession.InterruptionType?, options opts: AVAudioSession.InterruptionOptions) {
        guard let type else { return }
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
        closeSession()
        state = .loading
        loadedItem = item
        lastError = nil
        chapters = []
        session = nil
        duration = Self.sane(item.duration) ?? 0
        currentTime = Self.sane(progressStore.record(for: item.id)?.currentTime ?? 0) ?? 0
        coverURL = service().coverURL(itemId: item.id)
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
            self.sessionIsOpen = true
            self.listenedSinceSync = 0
            self.chapters = chs.isEmpty ? (sess.chapters ?? []) : chs
            self.duration = Self.sane(sess.duration).flatMap { $0 > 0 ? $0 : nil } ?? Self.sane(item.duration) ?? 0
            let resume = startTime(
                serverTime: sess.currentTime,
                local: progressStore.record(for: item.id),
                preferLocal: hadPendingLocalProgress
            )
            self.currentTime = min(Self.sane(resume) ?? 0, self.duration)
            self.coverURL = svc.coverURL(itemId: item.id)

            let streaming = try configurePlayer(session: sess, service: svc, startTime: currentTime)
            state = .ready
            nowPlaying?.refreshMetadata()
            if streaming { onStreamingLoad?(item) }
        } catch {
            if let local = downloadStore?.localTracks(for: item.id) {
                let startTime = progressStore.record(for: item.id)?.currentTime
                self.currentTime = startTime ?? 0
                if chapters.isEmpty { chapters = downloadStore?.chapters(for: item.id) ?? [] }
                configurePlayer(tracks: Self.tracks(from: local), startTime: startTime)
                state = .ready
                nowPlaying?.refreshMetadata()
                return
            }
            state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func startTime(serverTime: Double?, local: PlaybackProgressRecord?, preferLocal: Bool) -> Double {
        guard let local else { return serverTime ?? 0 }
        return (preferLocal || local.pendingSync) ? local.currentTime : (serverTime ?? local.currentTime)
    }

    /// Builds the track list for a session and starts the player on it.
    /// Returns true when the audio will be streamed rather than read from a
    /// download.
    @discardableResult
    private func configurePlayer(session: PlaybackSession, service: LibraryService, startTime: Double?) throws -> Bool {
        guard !session.audioTracks.isEmpty else {
            throw PlayerError.noAudioTracks
        }

        if let itemID = loadedItem?.id, let local = downloadStore?.localTracks(for: itemID) {
            configurePlayer(tracks: Self.tracks(from: local), startTime: startTime)
            return false
        }

        var built: [Track] = []
        var offset = 0.0
        for track in session.audioTracks.sorted(by: { $0.index < $1.index }) {
            let url: URL
            var headers: [String: String] = [:]
            if let publicURL = service.publicTrackURL(for: track, in: session) {
                // Tied to the open session, so it keeps working after the
                // access token expires mid-book.
                url = publicURL
            } else if let authed = service.contentURL(for: track) {
                url = authed
                if let token = tokenProvider(), !token.isEmpty {
                    headers["Authorization"] = "Bearer \(token)"
                }
            } else {
                throw PlayerError.invalidTrackURL
            }
            // Offsets and durations are server data: keep only values that
            // can sit on a timeline.
            let length = Self.sane(track.duration) ?? 0
            let start = track.startOffset.flatMap(Self.sane) ?? offset
            built.append(Track(url: url, headers: headers, startOffset: start, duration: length))
            offset = start + length
        }
        configurePlayer(tracks: built.sorted { $0.startOffset < $1.startOffset }, startTime: startTime)
        return true
    }

    private static func tracks(from local: [LocalTrack]) -> [Track] {
        local
            .map { Track(url: $0.url, headers: [:], startOffset: sane($0.startOffset) ?? 0, duration: sane($0.duration) ?? 0) }
            .sorted { $0.startOffset < $1.startOffset }
    }

    /// A time that is finite, non-negative and small enough for `CMTime`
    /// (about 485 million years at timescale 600), or nil.
    private static func sane(_ seconds: Double) -> Double? {
        seconds.isFinite && seconds >= 0 && seconds < 1e12 ? seconds : nil
    }

    private func configurePlayer(tracks newTracks: [Track], startTime: Double?) {
        cleanUpPlayer()
        tracks = newTracks
        let newPlayer = AVPlayer()
        newPlayer.automaticallyWaitsToMinimizeStalling = true
        player = newPlayer
        observeTime(on: newPlayer)
        loadTrack(containing: startTime ?? 0, autoplay: false)
    }

    /// Index of the file that holds book-time `time`.
    private func trackIndex(containing time: Double) -> Int {
        tracks.lastIndex(where: { time >= $0.startOffset }) ?? 0
    }

    /// Puts the file holding book-time `time` into the player and seeks to
    /// the matching position inside it.
    private func loadTrack(containing time: Double, autoplay: Bool) {
        guard let player, !tracks.isEmpty else { return }
        let time = Self.sane(time) ?? 0
        let index = trackIndex(containing: time)
        let track = tracks[index]
        trackIndex = index

        let options: [String: Any]? = track.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": track.headers]
        let playerItem = AVPlayerItem(asset: AVURLAsset(url: track.url, options: options))
        observe(playerItem)
        isSwitchingTrack = true
        switchGeneration += 1
        let generation = switchGeneration
        player.replaceCurrentItem(with: playerItem)

        let local = max(time - track.startOffset, 0)
        if local > 0 {
            player.seek(to: CMTime(seconds: local, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { @Sendable [weak self] _ in
                Task { @MainActor in
                    guard let self, self.switchGeneration == generation else { return }
                    self.isSwitchingTrack = false
                }
            }
        } else {
            isSwitchingTrack = false
        }
        if autoplay { player.rate = rate }
    }

    private func observeTime(on player: AVPlayer) {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { @Sendable [weak self] time in
            let seconds = time.seconds
            Task { @MainActor in
                self?.tick(itemTime: seconds)
            }
        }
    }

    private func tick(itemTime: Double) {
        accumulateListeningTime()
        guard !isSwitchingTrack, itemTime.isFinite, tracks.indices.contains(trackIndex) else { return }
        currentTime = tracks[trackIndex].startOffset + itemTime
        pauseIfChapterSleepTimerReached()
        nowPlaying?.refreshElapsed()
    }

    /// Adds the wall-clock time since the last tick to the listening total
    /// reported to the server. Gaps longer than a couple of ticks (a stall,
    /// a suspended app) are not counted.
    private func accumulateListeningTime() {
        let now = Date()
        defer { lastTick = isPlaying ? now : nil }
        guard isPlaying, let lastTick else { return }
        let delta = now.timeIntervalSince(lastTick)
        if delta > 0, delta < 2 { listenedSinceSync += delta }
    }

    private func pauseIfChapterSleepTimerReached() {
        guard let end = sleepTimerChapterEnd, currentTime >= max(end - 0.25, 0) else { return }
        pause()
        sleepTimerChapterEnd = nil
    }

    private func observe(_ item: AVPlayerItem) {
        removeItemObservers()
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { @Sendable [weak self] _ in
            Task { @MainActor in
                await self?.handleTrackEnded()
            }
        }
        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { @Sendable [weak self] _ in
            Task { @MainActor in
                await self?.recoverFromPlaybackFailure()
            }
        }
    }

    private func handleTrackEnded() async {
        let next = trackIndex + 1
        if tracks.indices.contains(next) {
            // More files in this book: carry straight on into the next one.
            currentTime = tracks[next].startOffset
            loadTrack(containing: currentTime, autoplay: isPlaying)
            return
        }
        state = .paused
        currentTime = duration
        stopProgressSync()
        nowPlaying?.refreshElapsed()
        await syncTask?.value
        await syncProgress(finished: true)
    }

    /// A stream died mid-file, typically because the URL stopped being
    /// valid (expired token on an older server, or the server restarted and
    /// forgot the session). Open a fresh session and resume where we were,
    /// at most once every 30 seconds so a dead server can't cause a loop.
    private func recoverFromPlaybackFailure() async {
        guard let item = loadedItem else { return }
        let wasPlaying = isPlaying
        if let last = lastRecoveryAttempt, Date().timeIntervalSince(last) < 30 {
            stopProgressSync()
            state = .failed("Playback stopped unexpectedly")
            lastError = "Playback stopped unexpectedly"
            return
        }
        lastRecoveryAttempt = Date()
        stopProgressSync()
        // Saved as pending so `load` resumes here rather than at the
        // server's slightly older position.
        progressStore.save(itemId: item.id, duration: duration, currentTime: currentTime, isFinished: false, pendingSync: true)
        state = .idle
        await load(item: item)
        if wasPlaying, state == .ready { play() }
    }

    private func removeItemObservers() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        endObserver = nil
        failureObserver = nil
    }

    private func cleanUpPlayer() {
        if let observer = timeObserver, let player {
            player.removeTimeObserver(observer)
        }
        timeObserver = nil
        removeItemObservers()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        tracks = []
        trackIndex = 0
        isSwitchingTrack = false
        lastTick = nil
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
        requestSync()
        nowPlaying?.refreshElapsed()
    }

    func togglePlay() { isPlaying ? pause() : play() }

    func seek(to seconds: Double) {
        // NaN and infinities reach here from arithmetic on bad server data
        // or an odd lock-screen event; a CMTime built from one makes
        // AVPlayer throw.
        guard seconds.isFinite else { return }
        let clamped = min(max(seconds, 0), max(duration, 0))
        currentTime = clamped
        if !tracks.isEmpty, trackIndex(containing: clamped) != trackIndex {
            loadTrack(containing: clamped, autoplay: isPlaying)
        } else {
            let local = clamped - (tracks.indices.contains(trackIndex) ? tracks[trackIndex].startOffset : 0)
            player?.seek(to: CMTime(seconds: max(local, 0), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        requestSync()
    }

    /// Skip by `seconds`, or by the user's configured `skipInterval`.
    func skipForward(seconds: Double? = nil) { seek(to: currentTime + (seconds ?? skipInterval)) }
    func skipBackward(seconds: Double? = nil) { seek(to: currentTime - (seconds ?? skipInterval)) }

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
                self.requestSync()
            }
        }
    }

    private func stopProgressSync() {
        progressSyncTask?.cancel()
        progressSyncTask = nil
    }

    /// Asks for the current position to be reported, keeping at most one
    /// request in flight. Scrubbing calls `seek` many times a second; a
    /// request per call queues up dozens that reach the server out of
    /// order and keep landing after playback has stopped. Requests made
    /// while one is running collapse into a single follow-up that sends
    /// the latest position.
    private func requestSync() {
        syncRequested = true
        guard syncTask == nil else { return }
        syncTask = Task { [weak self] in
            while let self, self.syncRequested {
                self.syncRequested = false
                await self.syncProgress(finished: false)
            }
            self?.syncTask = nil
        }
    }

    /// Waits for the position sync and session close that are under way.
    /// The app never needs this; tests use it to know the server is quiet.
    func waitForPendingServerCalls() async {
        await syncTask?.value
        await closeTask?.value
    }

    /// Reports the position to the server. With an open playback session
    /// that is a session sync, which also carries the time listened so the
    /// server's listening stats are right. Without one (offline start, or
    /// the server has dropped the session) it is a plain progress update.
    /// The position is saved locally first and stays pending if the server
    /// can't be reached.
    private func syncProgress(finished: Bool) async {
        guard let item = loadedItem, duration > 0 else { return }
        let record = progressStore.save(
            itemId: item.id,
            duration: duration,
            currentTime: currentTime,
            isFinished: finished,
            pendingSync: true
        )
        let listened = listenedSinceSync
        listenedSinceSync = 0
        do {
            var sessionSynced = false
            if let session, sessionIsOpen {
                do {
                    try await service().syncSession(
                        sessionId: session.id,
                        body: SessionSyncBody(currentTime: record.currentTime, timeListened: listened, duration: record.duration)
                    )
                    sessionSynced = true
                } catch APIError.http(let status, _) where status == 404 {
                    // The server closed the session (stale, or restarted).
                    sessionIsOpen = false
                }
            }
            // On a session sync the server decides "finished" from the
            // library's thresholds, so reaching the end is also sent
            // explicitly.
            if !sessionSynced || finished {
                try await service().updateProgress(itemId: item.id, update: record.update)
            }
            if progressStore.record(for: item.id)?.updatedAt == record.updatedAt {
                progressStore.markSynced(itemId: item.id)
            }
        } catch {
            listenedSinceSync += listened
            #if DEBUG
            print("[PlayerEngine] progress sync failed: \(error)")
            #endif
        }
    }

    /// Closes the open playback session, sending the final position and
    /// listening time. Fire-and-forget: the caller is moving on to another
    /// book or shutting the player down.
    private func closeSession() {
        guard let session, sessionIsOpen else { return }
        sessionIsOpen = false
        let body = SessionCloseBody(currentTime: currentTime, timeListened: listenedSinceSync, duration: duration)
        listenedSinceSync = 0
        let svc = service()
        // After any sync still in flight, so the close carries the final
        // position and is the last thing the server hears.
        syncRequested = false
        let inFlight = syncTask
        closeTask = Task {
            await inFlight?.value
            try? await svc.closeSession(sessionId: session.id, body: body)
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
        syncRequested = false
        stopProgressSync()
        cancelSleepTimer()
        closeSession()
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
