import SwiftUI

/// Horizontal scroll row card — 186px wide per the handoff.
struct BookCard: View {
    let item: LibraryItem
    let coverURL: URL?
    let progress: MediaProgress?

    @Environment(ThemeManager.self) private var themeManager

    var body: some View {
        let theme = themeManager.current
        VStack(alignment: .leading, spacing: 10) {
            CoverImage(url: coverURL, title: item.title, cornerRadius: ABSSpacing.coverRadiusMedium)
                .aspectRatio(1, contentMode: .fit)
                .frame(height: 108)
                .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(ABSFont.cardTitle)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text(item.authorName)
                    .font(ABSFont.cardAuthor)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)

                if let progress {
                    ProgressBar(progress: progress.effectiveProgress)
                        .padding(.top, 6)
                    Text(remainingLabel(for: progress, duration: item.duration))
                        .font(ABSFont.remaining)
                        .foregroundStyle(theme.textTertiary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .frame(width: 186)
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: ABSSpacing.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: ABSSpacing.cardRadius)
                .stroke(theme.border, lineWidth: 1)
        )
    }

    private func remainingLabel(for progress: MediaProgress, duration: Double) -> String {
        let base = duration > 0 ? duration : progress.duration
        let remaining = max(0, base - progress.currentTime)
        return DurationFormatter.shortRemaining(seconds: remaining)
    }
}

enum DurationFormatter {
    static func shortRemaining(seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        if hrs > 0 { return "\(hrs)h \(mins)m left" }
        if mins > 0 { return "\(mins)m left" }
        return "Just starting"
    }

    static func compact(seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        if hrs > 0 { return "\(hrs)h \(mins)m" }
        return "\(mins)m"
    }

    /// H:MM:SS (or M:SS under an hour) — the format the iOS system
    /// player uses for its elapsed / remaining time labels.
    static func clock(seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}
