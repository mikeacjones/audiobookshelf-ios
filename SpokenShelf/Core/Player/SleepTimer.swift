import Foundation
import Observation
import CoreMotion
import ShelfCore
import UIKit

/// What the sleep timer needs from the player. `PlayerEngine` conforms;
/// tests use a fake.
@MainActor
protocol SleepTimerHost: AnyObject {
    var currentTime: Double { get }
    var duration: Double { get }
    var isPlaying: Bool { get }
    var playbackRate: Float { get }
    var currentChapterEnd: Double? { get }
    func sleepTimerPause()
    func sleepTimerResume()
    func setFadeVolume(_ volume: Float)
    func seek(to seconds: Double, cause: SeekCause)
}

/// Detects a deliberate shake. Behind a protocol so tests can fake it.
@MainActor
protocol ShakeDetecting: AnyObject {
    var onShake: (() -> Void)? { get set }
    func start()
    func stop()
}

/// Shake detection from the accelerometer, which keeps delivering while
/// the screen is locked as long as audio keeps the app running.
@MainActor
final class MotionShakeDetector: ShakeDetecting {
    var onShake: (() -> Void)?
    private let manager = CMMotionManager()
    private var lastShake = Date.distantPast
    private var strongSamples: [Date] = []

    func start() {
        guard manager.isAccelerometerAvailable, !manager.isAccelerometerActive else { return }
        manager.accelerometerUpdateInterval = 1.0 / 30
        manager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let self, let a = data?.acceleration else { return }
            MainActor.assumeIsolated { self.sample(a) }
        }
    }

    func stop() {
        manager.stopAccelerometerUpdates()
        strongSamples.removeAll()
    }

    private func sample(_ a: CMAcceleration) {
        let magnitude = sqrt(a.x * a.x + a.y * a.y + a.z * a.z)
        let now = Date()
        // Three readings over 2.3 g within 0.8 s is a shake, not a step.
        guard magnitude > 2.3 else { return }
        strongSamples = strongSamples.filter { now.timeIntervalSince($0) < 0.8 } + [now]
        if strongSamples.count >= 3, now.timeIntervalSince(lastShake) > 1.5 {
            lastShake = now
            strongSamples.removeAll()
            onShake?()
        }
    }
}

/// The sleep timer: a clock-based deadline (right after the app was
/// suspended), end of chapter, or end of book; a fade over the last 30
/// seconds; shake to extend; and an optional nightly automatic start.
@Observable
@MainActor
final class SleepTimer {
    enum Mode: Equatable {
        case off
        case duration(deadline: Date, minutes: Int)
        case endOfChapter
        case endOfBook
    }

    static let fadeDuration: Double = 30
    static let shakeWindowBeforeEnd: TimeInterval = 60
    static let shakeWindowAfterStop: TimeInterval = 120

    private(set) var mode: Mode = .off
    /// When the timer last stopped playback; opens the after-stop shake
    /// window and tells Up Next not to continue.
    private(set) var stoppedAt: Date?
    /// Bumped on every tick while a timer runs, so the remaining-time
    /// label refreshes.
    private(set) var tickCount = 0

    @ObservationIgnored weak var host: SleepTimerHost?
    @ObservationIgnored private let shake: ShakeDetecting
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var fadeStartPosition: Double?
    @ObservationIgnored private var lastMinutes = 30
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored var fadeEnabled = true
    @ObservationIgnored var shakeEnabled = true
    @ObservationIgnored var onExtended: (() -> Void)?

    init(shake: ShakeDetecting, now: @escaping () -> Date = Date.init) {
        self.shake = shake
        self.now = now
        shake.onShake = { [weak self] in self?.handleShake() }
    }

    var isActive: Bool { mode != .off }

    /// Seconds of audio left before the timer stops playback, in wall
    /// time (book time divided by the playback rate for chapter and book
    /// modes).
    var remaining: TimeInterval? {
        guard let host else { return nil }
        let rate = Double(max(host.playbackRate, 0.1))
        switch mode {
        case .off: return nil
        case .duration(let deadline, _): return max(deadline.timeIntervalSince(now()), 0)
        case .endOfChapter: return host.currentChapterEnd.map { max(($0 - host.currentTime) / rate, 0) }
        case .endOfBook: return max((host.duration - host.currentTime) / rate, 0)
        }
    }

    /// Whether a timer stopped playback recently enough that Up Next must
    /// not start the next book.
    func endedPlaybackRecently(within seconds: TimeInterval = 5) -> Bool {
        guard let stoppedAt else { return false }
        return now().timeIntervalSince(stoppedAt) < seconds
    }

    // MARK: Control

    func start(minutes: Int) {
        guard minutes > 0 else { return cancel() }
        lastMinutes = minutes
        begin(.duration(deadline: now().addingTimeInterval(Double(minutes) * 60), minutes: minutes))
    }

    func startEndOfChapter() { begin(.endOfChapter) }
    func startEndOfBook() { begin(.endOfBook) }

    func cancel() {
        restoreVolume()
        mode = .off
        fadeStartPosition = nil
        ticker?.cancel()
        ticker = nil
        if !inAfterStopWindow { shake.stop() }
    }

    private func begin(_ newMode: Mode) {
        restoreVolume()
        fadeStartPosition = nil
        stoppedAt = nil
        mode = newMode
        startTicker()
        if shakeEnabled { shake.start() }
    }

    /// Arms the default timer when playback starts inside the nightly
    /// window, unless a timer is already set.
    func armIfInWindow(enabled: Bool, startMinute: Int, endMinute: Int, defaultMinutes: Int, calendar: Calendar = .current) {
        guard enabled, mode == .off, Self.isInWindow(now(), start: startMinute, end: endMinute, calendar: calendar) else { return }
        start(minutes: defaultMinutes)
    }

    /// True when `date` falls between two times of day; the window may
    /// cross midnight (22:00 to 06:00).
    static func isInWindow(_ date: Date, start: Int, end: Int, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if start == end { return false }
        return start < end ? (minute >= start && minute < end) : (minute >= start || minute < end)
    }

    // MARK: Ticking

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    /// Checks the deadline. Called by the ticker, by the player's time
    /// observer, and when the app becomes active, so it is right after a
    /// suspension.
    func tick() {
        guard let host, let remaining else { return }
        tickCount &+= 1
        guard host.isPlaying else { return }
        if fadeEnabled, remaining <= Self.fadeDuration {
            if fadeStartPosition == nil { fadeStartPosition = host.currentTime }
            host.setFadeVolume(Float(max(remaining / Self.fadeDuration, 0)))
        }
        if remaining <= 0.05 { fire() }
    }

    /// The player reached a file boundary: stop there if it is where the
    /// timer ends (end of chapter that is also the end of a file).
    func shouldStop(atBookTime time: Double) -> Bool {
        guard let host else { return false }
        switch mode {
        case .endOfChapter:
            guard let end = host.currentChapterEnd else { return false }
            return abs(end - time) < 1
        case .endOfBook:
            return time >= host.duration - 1
        default:
            return false
        }
    }

    func fire() {
        guard let host else { return }
        let rewindTo = fadeStartPosition
        host.sleepTimerPause()
        restoreVolume()
        // Resume at the last point clearly heard: where the fade began.
        if let rewindTo, rewindTo < host.currentTime {
            host.seek(to: rewindTo, cause: .reload)
        }
        mode = .off
        fadeStartPosition = nil
        stoppedAt = now()
        ticker?.cancel()
        ticker = nil
        if !shakeEnabled { shake.stop() }
        scheduleShakeWindowClose()
    }

    private func restoreVolume() {
        host?.setFadeVolume(1)
    }

    // MARK: Shake

    private var inAfterStopWindow: Bool {
        guard let stoppedAt else { return false }
        return now().timeIntervalSince(stoppedAt) <= Self.shakeWindowAfterStop
    }

    private var inBeforeEndWindow: Bool {
        guard let remaining else { return false }
        return remaining <= Self.shakeWindowBeforeEnd
    }

    /// Adds the default duration again, within the last minute or the two
    /// minutes after the timer stopped playback.
    func handleShake() {
        guard shakeEnabled, inBeforeEndWindow || inAfterStopWindow else { return }
        let resume = mode == .off
        start(minutes: lastMinutes)
        if resume { host?.sleepTimerResume() }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onExtended?()
    }

    private func scheduleShakeWindowClose() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.shakeWindowAfterStop + 1))
            guard let self, self.mode == .off else { return }
            self.shake.stop()
        }
    }

    func setDefaultMinutes(_ minutes: Int) {
        if minutes > 0 { lastMinutes = minutes }
    }
}
