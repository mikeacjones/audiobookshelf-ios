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
        Color.clear
            .overlay(
                CachedCoverImage(url: url, fallbackTitle: title, fallbackFontSize: fallbackFontSize)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

/// Cover image backed by CoverImageCache. Returns a cached image
/// synchronously on the initial render pass so repeated appearances of the
/// same cover (e.g. a book moving from hero → strip when you switch
/// playback) don't flash the title-fallback while URLCache hits async.
private struct CachedCoverImage: View {
    let url: URL?
    let fallbackTitle: String
    let fallbackFontSize: CGFloat?

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                TitleCover(title: fallbackTitle, fontSize: fallbackFontSize)
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            // Synchronous cache hit — no loading flash.
            if let hit = CoverImageCache.shared.cached(url) {
                if image !== hit { image = hit }
                return
            }
            image = nil
            let loaded = await CoverImageCache.shared.load(url)
            if !Task.isCancelled { image = loaded }
        }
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
