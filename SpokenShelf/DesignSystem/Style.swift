import SwiftUI

/// The few constants the screens share. Colours are the system's semantic
/// colours plus one accent (Assets: AccentColor, with light and dark
/// variants that pass WCAG AA on the system backgrounds); text uses the
/// system text styles, so everything scales with Dynamic Type.
enum Spacing {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

enum Radius {
    static let cover: CGFloat = 8
    static let coverLarge: CGFloat = 14
    static let card: CGFloat = 16
}

enum CoverSize {
    /// Audiobook covers are square.
    static let aspect: CGFloat = 1
    static let row: CGFloat = 56
    static let shelf: CGFloat = 132
    static let gridMinimum: CGFloat = 150
    static let hero: CGFloat = 220
    static let player: CGFloat = 340
}

extension Font {
    /// Computed, not stored: `title3` follows the chosen font.
    static var sectionTitle: Font { Font.title3.weight(.semibold) }
}

/// Durations as listeners read them.
enum TimeFormat {
    /// "3:12:04" or "12:04".
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(max(seconds, 0).rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "−12:04" for a remaining time.
    static func remaining(_ seconds: Double) -> String { "−" + clock(seconds) }

    /// "5h 12m", "42m", "under a minute".
    static func short(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 60 else { return seconds > 0 ? "under a minute" : "0m" }
        let total = Int(seconds / 60)
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    static func left(_ seconds: Double) -> String { "\(short(seconds)) left" }

    /// Spoken form for VoiceOver: "3 hours, 12 minutes".
    static func spoken(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        return formatter.string(from: max(seconds, 0)) ?? ""
    }

    static func speed(_ rate: Float) -> String {
        let value = Double(rate)
        let text = value.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", value)
            : (value * 10).truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.1f", value) : String(format: "%.2f", value)
        return "\(text)×"
    }

    static func relative(_ date: Date, now: Date = Date()) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

extension View {
    /// Large hit target for small icon buttons.
    func hitTarget() -> some View {
        frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }
}
