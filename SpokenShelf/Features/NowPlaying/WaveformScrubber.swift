import SwiftUI

/// 68-bar waveform that acts as a draggable scrubber.
struct WaveformScrubber: View {
    let progress: Double
    let onScrub: (Double) -> Void

    @Environment(ThemeManager.self) private var themeManager
    @State private var dragFraction: Double?

    private let barCount = 68
    private let heights: [CGFloat] = WaveformScrubber.pseudoRandomHeights(barCount: 68)

    private var effectiveProgress: Double {
        dragFraction ?? progress
    }

    var body: some View {
        let theme = themeManager.current
        GeometryReader { geo in
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<barCount, id: \.self) { i in
                    Capsule()
                        .fill(barColor(for: i, accent: theme.accent))
                        .frame(height: heights[i] * geo.size.height)
                        .frame(maxHeight: .infinity, alignment: .center)
                        .animation(.easeOut(duration: 0.05), value: effectiveProgress)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let x = value.location.x
                        dragFraction = min(max(x / geo.size.width, 0), 1)
                    }
                    .onEnded { value in
                        let x = value.location.x
                        let fraction = min(max(x / geo.size.width, 0), 1)
                        dragFraction = nil
                        onScrub(fraction)
                    }
            )
        }
        .frame(height: 40)
    }

    private func barColor(for index: Int, accent: Color) -> Color {
        let fraction = Double(index) / Double(max(barCount - 1, 1))
        return fraction <= effectiveProgress ? accent : Color.white.opacity(0.13)
    }

    /// Deterministic heights so the waveform looks varied but stable between renders.
    static func pseudoRandomHeights(barCount: Int) -> [CGFloat] {
        var heights: [CGFloat] = []
        var seed: UInt64 = 2654435761
        for _ in 0..<barCount {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            let value = CGFloat((seed % 80)) / 100.0 + 0.20
            heights.append(min(max(value, 0.2), 1.0))
        }
        return heights
    }
}
