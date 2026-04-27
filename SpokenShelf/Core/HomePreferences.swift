import Foundation
import Observation

/// Which personalized shelves are shown on Home and in what order.
/// Order mirrors the server's default unless the user reorders.
@Observable
@MainActor
final class HomePreferences {
    /// Stable shelf IDs the server uses. Anything not in this set we still
    /// surface under its server label, but we can't show a friendly name
    /// offline without it.
    static let knownShelfIDs: [String] = [
        "continue-listening",
        "continue-series",
        "recently-added",
        "recent-series",
        "discover",
        "listen-again",
        "newest-authors",
    ]

    /// The Continue Listening shelf is rendered as the hero + strip by the
    /// home view, so it is never shown again as a generic section.
    static let heroShelfIDs: Set<String> = ["continue-listening"]

    private let defaults: UserDefaults
    private let hiddenKey = "home.hiddenShelves.v1"

    var hidden: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let arr = defaults.array(forKey: hiddenKey) as? [String] {
            self.hidden = Set(arr)
        } else {
            self.hidden = []
        }
    }

    func isVisible(_ shelfID: String) -> Bool {
        !hidden.contains(shelfID)
    }

    func setVisible(_ shelfID: String, _ visible: Bool) {
        if visible { hidden.remove(shelfID) } else { hidden.insert(shelfID) }
        defaults.set(Array(hidden), forKey: hiddenKey)
    }
}
