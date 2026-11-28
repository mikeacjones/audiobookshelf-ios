import Foundation

/// Per-book playback speed and voice boost, kept on this device.
@MainActor
final class SpeedStore {
    private let defaults: UserDefaults
    private static let speedKey = "player.speedByBook"
    private static let boostKey = "player.voiceBoostBooks"
    private var speeds: [String: Double]
    private var boosted: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        speeds = defaults.dictionary(forKey: Self.speedKey) as? [String: Double] ?? [:]
        boosted = Set(defaults.stringArray(forKey: Self.boostKey) ?? [])
    }

    func speed(for itemID: String) -> Float? {
        speeds[itemID].map { Float(SettingsStore.clampSpeed($0)) }
    }

    func setSpeed(_ speed: Float, for itemID: String) {
        speeds[itemID] = SettingsStore.clampSpeed(Double(speed))
        defaults.set(speeds, forKey: Self.speedKey)
    }

    func voiceBoost(for itemID: String) -> Bool { boosted.contains(itemID) }

    func setVoiceBoost(_ enabled: Bool, for itemID: String) {
        if enabled { boosted.insert(itemID) } else { boosted.remove(itemID) }
        defaults.set(Array(boosted), forKey: Self.boostKey)
    }
}
