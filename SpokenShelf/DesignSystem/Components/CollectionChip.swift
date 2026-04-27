import SwiftUI

/// 162x76 collection chip with gradient background derived from the name hash.
struct CollectionChip: View {
    let collection: AbsCollection

    @Environment(ThemeManager.self) private var themeManager

    private var palette: (Color, Color) {
        var h: UInt64 = 5381
        for byte in collection.name.utf8 { h = (h &* 33) &+ UInt64(byte) }
        let hue = Double((h >> 8) & 0xFFFF) / 65535.0
        return (
            Color(hue: hue, saturation: 0.55, brightness: 0.5),
            Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.65, brightness: 0.3)
        )
    }

    var body: some View {
        let theme = themeManager.current
        let (top, bottom) = palette
        VStack(alignment: .leading, spacing: 4) {
            Text(collection.name)
                .font(ABSFont.cardTitle)
                .foregroundStyle(.white)
                .lineLimit(2)
            Text("\(collection.bookCount) book\(collection.bookCount == 1 ? "" : "s")")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
            Spacer(minLength: 0)
        }
        .frame(width: 162, height: 76, alignment: .topLeading)
        .padding(12)
        .background(
            LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(theme.border, lineWidth: 1)
        )
    }
}
