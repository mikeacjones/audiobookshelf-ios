import SwiftUI
import Observation

struct Theme: Equatable, Identifiable {
    enum Kind: String, CaseIterable, Codable {
        case obsidian, noir, carbon
    }

    let kind: Kind
    let name: String
    let bg: Color
    let card: Color
    let accent: Color
    let text: Color
    let textSecondary: Color
    let textTertiary: Color
    let border: Color
    let pill: Color

    var id: Kind { kind }

    static let obsidian = Theme(
        kind: .obsidian,
        name: "Obsidian",
        bg: Color(hex: 0x0B0908),
        card: Color(hex: 0x201C18),
        accent: Color(hex: 0xE8913A),
        text: Color(hex: 0xF5EFE8),
        textSecondary: Color(hex: 0xF5EFE8, opacity: 0.56),
        textTertiary: Color(hex: 0xF5EFE8, opacity: 0.30),
        border: Color(hex: 0xF5EFE8, opacity: 0.07),
        pill: Color(hex: 0xF5EFE8, opacity: 0.08)
    )

    static let noir = Theme(
        kind: .noir,
        name: "Noir",
        bg: Color(hex: 0x08090F),
        card: Color(hex: 0x181B28),
        accent: Color(hex: 0x58A6FF),
        text: Color(hex: 0xE8EDF8),
        textSecondary: Color(hex: 0xE8EDF8, opacity: 0.56),
        textTertiary: Color(hex: 0xE8EDF8, opacity: 0.30),
        border: Color(hex: 0xE8EDF8, opacity: 0.07),
        pill: Color(hex: 0xE8EDF8, opacity: 0.08)
    )

    static let carbon = Theme(
        kind: .carbon,
        name: "Carbon",
        bg: Color(hex: 0x090909),
        card: Color(hex: 0x1A1A1A),
        accent: Color(hex: 0xFF6B5B),
        text: Color(hex: 0xF4F4F4),
        textSecondary: Color(hex: 0xF4F4F4, opacity: 0.56),
        textTertiary: Color(hex: 0xF4F4F4, opacity: 0.30),
        border: Color(hex: 0xF4F4F4, opacity: 0.07),
        pill: Color(hex: 0xF4F4F4, opacity: 0.08)
    )

    static func of(_ kind: Kind) -> Theme {
        switch kind {
        case .obsidian: return .obsidian
        case .noir: return .noir
        case .carbon: return .carbon
        }
    }
}

@Observable
final class ThemeManager {
    private let storageKey = "abs.themeKind"

    var kind: Theme.Kind {
        didSet {
            UserDefaults.standard.set(kind.rawValue, forKey: storageKey)
        }
    }

    var current: Theme { .of(kind) }

    init() {
        let env = ProcessInfo.processInfo.environment
        let debugOverride = env["SPOKENSHELF_DEBUG_THEME"].flatMap(Theme.Kind.init(rawValue:))
        let stored = UserDefaults.standard.string(forKey: storageKey).flatMap(Theme.Kind.init(rawValue:))
        self.kind = debugOverride ?? stored ?? .obsidian
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}
