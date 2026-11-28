import SwiftUI

/// The range the scrubber covers and where the position sits in it. Pure,
/// so the "never leaves the chapter" rule is unit tested.
struct ScrubberRange: Equatable {
    let start: Double
    let end: Double

    /// The current chapter by default; the whole book when that is the
    /// setting or the book has no chapters.
    static func make(scope: SettingsStore.ScrubberScope, chapter: BookChapter?, duration: Double) -> ScrubberRange {
        if scope == .chapter, let chapter, chapter.end > chapter.start {
            return ScrubberRange(start: chapter.start, end: min(chapter.end, max(duration, chapter.end)))
        }
        return ScrubberRange(start: 0, end: max(duration, 0))
    }

    var length: Double { max(end - start, 0) }

    func fraction(of time: Double) -> Double {
        guard length > 0 else { return 0 }
        return min(max((time - start) / length, 0), 1)
    }

    /// A position for a fraction of the range, kept inside it: a drag can
    /// never cross into another chapter. The very end stays half a second
    /// short so the chapter itself is kept.
    func time(at fraction: Double) -> Double {
        let raw = start + min(max(fraction, 0), 1) * length
        return min(max(raw, start), max(end - 0.5, start))
    }

    func clamp(_ time: Double) -> Double { min(max(time, start), max(end - 0.5, start)) }
}

/// Scoped to the current chapter by default, with a thin whole-book line
/// and "time left in book" beneath. Dragging shows a large readout and
/// seeks once, on release.
struct PlayerScrubber: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerEngine.self) private var player
    @Environment(SettingsStore.self) private var settings
    @State private var dragFraction: Double?

    var body: some View {
        let range = ScrubberRange.make(scope: settings.scrubberScope, chapter: player.currentChapter, duration: player.duration)
        let position = dragFraction.map { range.time(at: $0) } ?? player.currentTime
        let fraction = range.fraction(of: position)

        VStack(spacing: Spacing.s) {
            if let dragFraction {
                Text(TimeFormat.clock(range.time(at: dragFraction)))
                    .font(.system(.largeTitle, design: .rounded).monospacedDigit().weight(.semibold))
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.25)).frame(height: dragFraction == nil ? 6 : 10)
                    Capsule().fill(Color.accentColor).frame(width: max(geo.size.width * fraction, 6), height: dragFraction == nil ? 6 : 10)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard !model.isPlayerLocked else { return }
                            withAnimation(.easeOut(duration: 0.1)) {
                                dragFraction = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                            }
                        }
                        .onEnded { _ in
                            guard let final = dragFraction else { return }
                            // Exactly one seek, on release.
                            player.seek(to: range.time(at: final), cause: .scrub)
                            withAnimation(.easeOut(duration: 0.15)) { dragFraction = nil }
                        }
                )
            }
            .frame(height: 32)

            HStack {
                Text(TimeFormat.clock(position - range.start))
                Spacer()
                Text(TimeFormat.remaining(max(range.end - position, 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)

            if range.start > 0 || range.end < player.duration {
                BookProgressLine()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(range.start > 0 || range.end < player.duration ? "Chapter position" : "Position")
        .accessibilityValue("\(TimeFormat.spoken(position - range.start)) of \(TimeFormat.spoken(range.length)). \(TimeFormat.spoken(player.timeLeftInBook)) left in book")
        .accessibilityAdjustableAction { direction in
            guard !model.isPlayerLocked else { return }
            switch direction {
            case .increment: player.seek(to: range.clamp(player.currentTime + player.skipForwardInterval), cause: .scrub)
            case .decrement: player.seek(to: range.clamp(player.currentTime - player.skipBackInterval), cause: .scrub)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("player.scrubber")
    }
}

private struct BookProgressLine: View {
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        VStack(spacing: Spacing.xs) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule().fill(Color.secondary.opacity(0.7)).frame(width: geo.size.width * player.progress)
                }
            }
            .frame(height: 2)
            Text(TimeFormat.left(player.timeLeftInBook) + " in book")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.top, Spacing.xs)
    }
}
