import Foundation
import Observation

@Observable
@MainActor
final class SettingsStore {
    static let skipIntervalOptions: [Int] = [10, 15, 30, 60]
    static let speedOptions: [Double] = [0.75, 1.0, 1.2, 1.5, 2.0]

    private enum Key {
        static let disableScrubbing = "abs.settings.disableScrubbing"
        static let disableSkipButtons = "abs.settings.disableSkipButtons"
        static let defaultSpeed = "abs.settings.defaultSpeed"
        static let skipInterval = "abs.settings.skipInterval"
        static let autoDownload = "abs.settings.autoDownload"
        static let downloadCellular = "abs.settings.downloadCellular"
        static let themeKind = "abs.themeKind"
    }

    private let defaults: UserDefaults

    var disableScrubbing: Bool {
        didSet { defaults.set(disableScrubbing, forKey: Key.disableScrubbing); onChange?() }
    }
    var disableSkipButtons: Bool {
        didSet { defaults.set(disableSkipButtons, forKey: Key.disableSkipButtons); onChange?() }
    }
    var defaultSpeed: Double {
        didSet { defaults.set(defaultSpeed, forKey: Key.defaultSpeed); onChange?() }
    }
    var skipInterval: Int {
        didSet { defaults.set(skipInterval, forKey: Key.skipInterval); onChange?() }
    }
    var autoDownload: Bool {
        didSet { defaults.set(autoDownload, forKey: Key.autoDownload); onChange?() }
    }
    var downloadCellular: Bool {
        didSet { defaults.set(downloadCellular, forKey: Key.downloadCellular); onChange?() }
    }

    var onChange: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.disableScrubbing = defaults.bool(forKey: Key.disableScrubbing)
        self.disableSkipButtons = defaults.bool(forKey: Key.disableSkipButtons)
        let storedSpeed = defaults.double(forKey: Key.defaultSpeed)
        self.defaultSpeed = storedSpeed == 0 ? 1.0 : storedSpeed
        let storedInterval = defaults.integer(forKey: Key.skipInterval)
        self.skipInterval = storedInterval == 0 ? 30 : storedInterval
        self.autoDownload = defaults.bool(forKey: Key.autoDownload)
        self.downloadCellular = defaults.bool(forKey: Key.downloadCellular)
    }
}
