import SwiftUI

/// Displays a book cover from a URL. Falls back to a gradient placeholder
/// with the full book title while loading or on failure.
struct CoverImage: View {
    let url: URL?
    let title: String
    let cornerRadius: CGFloat
    var fallbackFontSize: CGFloat?

    init(url: URL?, title: String, cornerRadius: CGFloat = ABSSpacing.coverRadiusMedium, fallbackFontSize: CGFloat? = nil) {
        self.url = url
        self.title = title
        self.cornerRadius = cornerRadius
        self.fallbackFontSize = fallbackFontSize
    }

    var body: some View {
        // Use a Color.clear sizer so the frame proposed by the caller is
        // authoritative; the AsyncImage fills it via overlay and is clipped
        // to the container. Without this, `.aspectRatio(.fill)` lets the
        // image overflow the frame in one axis (you see covers bleeding
        // into their neighbors in horizontal strips).
        Color.clear
            .overlay(
                ZStack {
                    TitleCover(title: title, fontSize: fallbackFontSize)
                    if let url {
                        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFill()
                            default:
                                Color.clear
                            }
                        }
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

/// Fallback that renders the full title on a deterministic gradient.
struct TitleCover: View {
    let title: String
    var fontSize: CGFloat?

    private var palette: (Color, Color) {
        var h: UInt64 = 5381
        for byte in title.utf8 { h = (h &* 33) &+ UInt64(byte) }
        let hue1 = Double((h >> 8) & 0xFFFF) / 65535.0
        let hue2 = (hue1 + 0.12).truncatingRemainder(dividingBy: 1)
        return (
            Color(hue: hue1, saturation: 0.45, brightness: 0.55),
            Color(hue: hue2, saturation: 0.55, brightness: 0.30)
        )
    }

    var body: some View {
        GeometryReader { geo in
            let (top, bottom) = palette
            let size = fontSize ?? max(10, min(geo.size.width / 8, 24))
            LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(
                    Text(title)
                        .font(.system(size: size, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.92))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 6)
                        .minimumScaleFactor(0.5)
                )
        }
    }
}
