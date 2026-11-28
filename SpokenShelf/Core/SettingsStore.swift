import Foundation
import Observation
import ShelfCore

/// Every user setting, with the defaults from the redesign. Values live in
/// UserDefaults under `settings.v2.*`; secrets (custom headers) live in the
/// Keychain, see `ServerConfigStore`.
@Observable
@MainActor
final class SettingsStore {
    enum ScrubberScope: String, CaseIterable, Identifiable, Sendable {
        case chapter, book
        var id: String { rawValue }
        var label: String { self == .chapter ? "Chapter" : "Whole Book" }
    }

    enum LockScreenButtons: String, CaseIterable, Identifiable, Sendable {
        case skip, chapters, none
        var id: String { rawValue }
        var label: String {
            switch self {
            case .skip: "Skip"
            case .chapters: "Chapters"
            case .none: "None"
            }
        }
    }

    /// When the next book of a series is downloaded while listening to
    /// the one before it.
    enum NextInSeriesDownload: String, CaseIterable, Identifiable, Sendable {
        case off, atStart, atHalf, atEighty
        var id: String { rawValue }
        var label: String {
            switch self {
            case .off: "Off"
            case .atStart: "When I Start a Book"
            case .atHalf: "Halfway Through"
            case .atEighty: "80% Through"
            }
        }

        /// How far through the current book playback must be; nil is never.
        var threshold: Double? {
            switch self {
            case .off: nil
            case .atStart: 0
            case .atHalf: 0.5
            case .atEighty: 0.8
            }
        }

        func isDue(progress: Double) -> Bool {
            guard let threshold, progress.isFinite else { return false }
            return progress >= threshold
        }
    }

    enum HeadphonePresses: String, CaseIterable, Identifiable, Sendable {
        case skip, chapters
        var id: String { rawValue }
        var label: String { self == .skip ? "Skip" : "Chapters" }
    }

    static let skipIntervalOptions: [Int] = [5, 10, 15, 30, 45, 60, 90]
    static let speedRange: ClosedRange<Double> = 0.5...3.0
    static let speedStep = 0.05

    enum Key {
        static let version = "settings.version"
        static let skipBack = "settings.v2.skipBack"
        static let skipForward = "settings.v2.skipForward"
        static let smartRewind = "settings.v2.smartRewind"
        static let rememberSpeedPerBook = "settings.v2.rememberSpeedPerBook"
        static let defaultSpeed = "settings.v2.defaultSpeed"
        static let scrubberScope = "settings.v2.scrubberScope"
        static let continueSeries = "settings.v2.continueSeries"
        static let lockScreenScrubbing = "settings.v2.lockScreenScrubbing"
        static let lockScreenButtons = "settings.v2.lockScreenButtons"
        static let headphonePresses = "settings.v2.headphonePresses"
        static let limitLockScreenControls = "settings.v2.limitLockScreenControls"
        static let autoDownload = "settings.v2.autoDownload"
        /// The on/off switch this setting used to be; read once, as "80% Through".
        static let autoDownloadNext = "settings.v2.autoDownloadNext"
        static let nextInSeriesDownload = "settings.v2.nextInSeriesDownload"
        static let downloadCellular = "settings.v2.downloadCellular"
        static let removeFinished = "settings.v2.removeFinished"
        static let sleepMinutes = "settings.v2.sleepMinutes"
        static let sleepFade = "settings.v2.sleepFade"
        static let shakeToExtend = "settings.v2.shakeToExtend"
        static let autoSleep = "settings.v2.autoSleep"
        static let autoSleepStart = "settings.v2.autoSleepStart"
        static let autoSleepEnd = "settings.v2.autoSleepEnd"
        static let appearance = "settings.v2.appearance"
        static let lightTheme = "settings.v2.lightTheme"
        static let darkTheme = "settings.v2.darkTheme"
        static let fontChoice = "settings.v2.fontChoice"
        static let homeLayout = "settings.v2.homeLayout"
        static let homeShowsFinished = "settings.v2.homeShowsFinished"
    }

    /// Keys from before the redesign, read once by `migrate`.
    enum LegacyKey {
        static let disableScrubbing = "abs.settings.disableScrubbing"
        static let disableSkipButtons = "abs.settings.disableSkipButtons"
        static let defaultSpeed = "abs.settings.defaultSpeed"
        static let skipInterval = "abs.settings.skipInterval"
        static let autoDownload = "abs.settings.autoDownload"
        static let downloadCellular = "abs.settings.downloadCellular"
        static let themeKind = "abs.themeKind"
        static let homeHidden = "home.hiddenShelves.v1"
        static var all: [String] { [disableScrubbing, disableSkipButtons, defaultSpeed, skipInterval, autoDownload, downloadCellular, themeKind, homeHidden] }
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Called after any change, so the player and lock screen apply it
    /// immediately.
    @ObservationIgnored var onChange: (() -> Void)?

    // Appearance
    var appearance: AppearanceMode { didSet { store(appearance.rawValue, Key.appearance) } }
    /// Theme ids; `Theme.systemID` is the system look. One is kept for
    /// each appearance, so following the system switches between them.
    var lightThemeID: String { didSet { store(lightThemeID, Key.lightTheme) } }
    var darkThemeID: String { didSet { store(darkThemeID, Key.darkTheme) } }
    var fontChoice: FontChoice {
        didSet {
            AppFontState.shared.face = fontChoice.faceNames.first
            store(fontChoice.rawValue, Key.fontChoice)
        }
    }

    /// Which Home sections show and in what order.
    var homeLayout: HomeLayout {
        didSet { if let data = try? JSONEncoder().encode(homeLayout) { store(data, Key.homeLayout) } }
    }

    /// Off by default: Home is for what to listen to next, so Recently
    /// Added and Downloaded leave out books already finished.
    var homeShowsFinished: Bool { didSet { store(homeShowsFinished, Key.homeShowsFinished) } }

    /// The theme to draw with in the given appearance; `nil` is the
    /// system look.
    func theme(dark: Bool) -> Theme? {
        Theme.named(dark ? darkThemeID : lightThemeID, dark: dark)
    }

    // Playback
    var skipBackInterval: Int { didSet { store(skipBackInterval, Key.skipBack) } }
    var skipForwardInterval: Int { didSet { store(skipForwardInterval, Key.skipForward) } }
    var smartRewind: Bool { didSet { store(smartRewind, Key.smartRewind) } }
    var rememberSpeedPerBook: Bool { didSet { store(rememberSpeedPerBook, Key.rememberSpeedPerBook) } }
    var defaultSpeed: Double { didSet { store(defaultSpeed, Key.defaultSpeed) } }
    var scrubberScope: ScrubberScope { didSet { store(scrubberScope.rawValue, Key.scrubberScope) } }
    var continueToNextInSeries: Bool { didSet { store(continueToNextInSeries, Key.continueSeries) } }

    // Lock screen and remotes
    var lockScreenScrubbing: Bool { didSet { store(lockScreenScrubbing, Key.lockScreenScrubbing) } }
    var lockScreenButtons: LockScreenButtons { didSet { store(lockScreenButtons.rawValue, Key.lockScreenButtons) } }
    var headphonePresses: HeadphonePresses { didSet { store(headphonePresses.rawValue, Key.headphonePresses) } }
    /// The master switch: lock screen, Control Center, CarPlay and remotes
    /// offer play/pause only.
    var limitLockScreenControls: Bool { didSet { store(limitLockScreenControls, Key.limitLockScreenControls) } }

    // Downloads
    var autoDownload: Bool { didSet { store(autoDownload, Key.autoDownload) } }
    var nextInSeriesDownload: NextInSeriesDownload { didSet { store(nextInSeriesDownload.rawValue, Key.nextInSeriesDownload) } }
    var downloadOverCellular: Bool { didSet { store(downloadOverCellular, Key.downloadCellular) } }
    var removeFinished: RemoveFinished { didSet { store(removeFinished.rawValue, Key.removeFinished) } }

    // Sleep timer
    var sleepTimerMinutes: Int { didSet { store(sleepTimerMinutes, Key.sleepMinutes) } }
    var sleepTimerFade: Bool { didSet { store(sleepTimerFade, Key.sleepFade) } }
    var shakeToExtend: Bool { didSet { store(shakeToExtend, Key.shakeToExtend) } }
    var autoSleepTimer: Bool { didSet { store(autoSleepTimer, Key.autoSleep) } }
    /// Minutes after midnight.
    var autoSleepStart: Int { didSet { store(autoSleepStart, Key.autoSleepStart) } }
    var autoSleepEnd: Int { didSet { store(autoSleepEnd, Key.autoSleepEnd) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        Self.migrate(defaults)
        func int(_ key: String, _ fallback: Int) -> Int { defaults.object(forKey: key) as? Int ?? fallback }
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        func double(_ key: String, _ fallback: Double) -> Double { defaults.object(forKey: key) as? Double ?? fallback }
        func string(_ key: String) -> String? { defaults.string(forKey: key) }

        appearance = string(Key.appearance).flatMap(AppearanceMode.init(rawValue:)) ?? .system
        lightThemeID = string(Key.lightTheme) ?? Theme.systemID
        darkThemeID = string(Key.darkTheme) ?? Theme.systemID
        let storedFont = string(Key.fontChoice).flatMap(FontChoice.init(rawValue:)) ?? .standard
        fontChoice = storedFont
        // didSet does not run in init.
        AppFontState.shared.face = storedFont.faceNames.first
        homeLayout = defaults.data(forKey: Key.homeLayout).flatMap { try? JSONDecoder().decode(HomeLayout.self, from: $0) } ?? .standard
        homeShowsFinished = bool(Key.homeShowsFinished, false)
        skipBackInterval = int(Key.skipBack, 15)
        skipForwardInterval = int(Key.skipForward, 30)
        smartRewind = bool(Key.smartRewind, true)
        rememberSpeedPerBook = bool(Key.rememberSpeedPerBook, true)
        defaultSpeed = Self.clampSpeed(double(Key.defaultSpeed, 1.0))
        scrubberScope = string(Key.scrubberScope).flatMap(ScrubberScope.init(rawValue:)) ?? .chapter
        continueToNextInSeries = bool(Key.continueSeries, true)
        lockScreenScrubbing = bool(Key.lockScreenScrubbing, false)
        lockScreenButtons = string(Key.lockScreenButtons).flatMap(LockScreenButtons.init(rawValue:)) ?? .skip
        headphonePresses = string(Key.headphonePresses).flatMap(HeadphonePresses.init(rawValue:)) ?? .skip
        limitLockScreenControls = bool(Key.limitLockScreenControls, false)
        autoDownload = bool(Key.autoDownload, true)
        // The earlier on/off switch downloaded at 80%, so "on" carries over as that.
        nextInSeriesDownload = string(Key.nextInSeriesDownload).flatMap(NextInSeriesDownload.init(rawValue:))
            ?? (bool(Key.autoDownloadNext, false) ? .atEighty : .off)
        downloadOverCellular = bool(Key.downloadCellular, false)
        removeFinished = string(Key.removeFinished).flatMap(RemoveFinished.init(rawValue:)) ?? .afterOneDay
        sleepTimerMinutes = int(Key.sleepMinutes, 30)
        sleepTimerFade = bool(Key.sleepFade, true)
        shakeToExtend = bool(Key.shakeToExtend, true)
        autoSleepTimer = bool(Key.autoSleep, false)
        autoSleepStart = int(Key.autoSleepStart, 22 * 60)
        autoSleepEnd = int(Key.autoSleepEnd, 6 * 60)
    }

    static func clampSpeed(_ speed: Double) -> Double {
        guard speed.isFinite else { return 1 }
        let stepped = (speed / speedStep).rounded() * speedStep
        return min(max(stepped, speedRange.lowerBound), speedRange.upperBound)
    }

    private func store(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        onChange?()
    }

    /// Carries settings from before the redesign over once:
    /// - the old single skip interval becomes the forward interval, and
    ///   back defaults to 15;
    /// - "disable scrubbing" means lock-screen scrubbing stays off, and a
    ///   user who had explicitly allowed scrubbing keeps it;
    /// - "disable skip buttons" becomes lock-screen buttons None;
    /// - auto-download becomes on unless the user had set it either way;
    /// - default speed and cellular downloads carry over;
    /// - the theme and Home customisation keys are dropped.
    static func migrate(_ defaults: UserDefaults) {
        guard defaults.integer(forKey: Key.version) < 2 else { return }
        if defaults.object(forKey: Key.skipForward) == nil, let old = defaults.object(forKey: LegacyKey.skipInterval) as? Int, old > 0 {
            defaults.set(old, forKey: Key.skipForward)
        }
        if let disabled = defaults.object(forKey: LegacyKey.disableScrubbing) as? Bool {
            defaults.set(!disabled, forKey: Key.lockScreenScrubbing)
        }
        if defaults.object(forKey: LegacyKey.disableSkipButtons) as? Bool == true {
            defaults.set(LockScreenButtons.none.rawValue, forKey: Key.lockScreenButtons)
        }
        if let auto = defaults.object(forKey: LegacyKey.autoDownload) as? Bool {
            defaults.set(auto, forKey: Key.autoDownload)
        }
        if let speed = defaults.object(forKey: LegacyKey.defaultSpeed) as? Double, speed > 0 {
            defaults.set(clampSpeed(speed), forKey: Key.defaultSpeed)
        }
        if let cellular = defaults.object(forKey: LegacyKey.downloadCellular) as? Bool {
            defaults.set(cellular, forKey: Key.downloadCellular)
        }
        for key in LegacyKey.all { defaults.removeObject(forKey: key) }
        defaults.set(2, forKey: Key.version)
    }

    /// A text dump for the diagnostics export: setting names and values
    /// only, nothing identifying.
    var diagnosticsSummary: [String] {
        [
            "skipBack=\(skipBackInterval)", "skipForward=\(skipForwardInterval)", "smartRewind=\(smartRewind)",
            "rememberSpeedPerBook=\(rememberSpeedPerBook)", "defaultSpeed=\(defaultSpeed)",
            "scrubberScope=\(scrubberScope.rawValue)", "continueSeries=\(continueToNextInSeries)",
            "lockScreenScrubbing=\(lockScreenScrubbing)", "lockScreenButtons=\(lockScreenButtons.rawValue)",
            "headphonePresses=\(headphonePresses.rawValue)", "limitLockScreenControls=\(limitLockScreenControls)",
            "autoDownload=\(autoDownload)", "nextInSeriesDownload=\(nextInSeriesDownload.rawValue)",
            "downloadCellular=\(downloadOverCellular)", "removeFinished=\(removeFinished.rawValue)",
            "sleepMinutes=\(sleepTimerMinutes)", "sleepFade=\(sleepTimerFade)", "shakeToExtend=\(shakeToExtend)",
            "autoSleep=\(autoSleepTimer)",
            "appearance=\(appearance.rawValue)", "lightTheme=\(lightThemeID)", "darkTheme=\(darkThemeID)", "font=\(fontChoice.rawValue)", "homeShowsFinished=\(homeShowsFinished)",
            "home=\(homeLayout.shown(offline: false).map(\.rawValue).joined(separator: ","))",
        ]
    }
}

extension RemoveFinished: Identifiable {
    var id: String { rawValue }
    var label: String {
        switch self {
        case .never: "Never"
        case .immediately: "Immediately"
        case .afterOneDay: "After 1 Day"
        case .afterSevenDays: "After 7 Days"
        }
    }
}
