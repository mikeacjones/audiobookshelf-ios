import SwiftUI

/// Displays a book cover from a URL. Falls back to a gradient placeholder
/// with the book's initials while loading or on failure.
struct CoverImage: View {
    let url: URL?
    let title: String
    let cornerRadius: CGFloat

    init(url: URL?, title: String, cornerRadius: CGFloat = ABSSpacing.coverRadiusMedium) {
        self.url = url
        self.title = title
        self.cornerRadius = cornerRadius
    }

    var body: some View {
        ZStack {
            InitialsGradient(title: title)
            if let url {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    default:
                        Color.clear
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

struct InitialsGradient: View {
    let title: String

    private var initials: String {
        let words = title
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .prefix(2)
        let letters = words.compactMap { $0.first.map(String.init) }.joined()
        return letters.isEmpty ? "??" : letters.uppercased()
    }

    private var palette: (Color, Color) {
        // Deterministic palette from title hash.
        var h: UInt64 = 5381
        for byte in title.utf8 { h = (h &* 33) &+ UInt64(byte) }
        let hue1 = Double((h >> 8) & 0xFFFF) / 65535.0
        let hue2 = (hue1 + 0.12).truncatingRemainder(dividingBy: 1)
        return (
            Color(hue: hue1, saturation: 0.45, brightness: 0.55),
            Color(hue: hue2, saturation: 0.55, brightness: 0.35)
        )
    }

    var body: some View {
        let (top, bottom) = palette
        LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(
                Text(initials)
                    .font(.system(size: 22, weight: .heavy))
                    .foregroundStyle(.white.opacity(0.88))
            )
    }
}
