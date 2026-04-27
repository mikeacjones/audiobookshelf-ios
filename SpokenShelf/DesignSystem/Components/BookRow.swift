import SwiftUI

/// Vertical list row for "All Books" style sections.
struct BookRow: View {
    let item: LibraryItem
    let coverURL: URL?
    let progress: MediaProgress?
    var showSeparator: Bool = true

    @Environment(ThemeManager.self) private var themeManager

    var body: some View {
        let theme = themeManager.current
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                CoverImage(url: coverURL, title: item.title, cornerRadius: ABSSpacing.coverRadiusSmall)
                    .frame(width: ABSSpacing.posterThumbWidth, height: ABSSpacing.posterThumbHeight)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(ABSFont.listTitle)
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    Text(item.authorName)
                        .font(ABSFont.listMeta)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        ProgressBar(progress: progress?.effectiveProgress ?? 0, height: 3)
                            .frame(width: nil)
                        Text(percentageLabel)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textTertiary)
                            .frame(minWidth: 40, alignment: .trailing)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, ABSSpacing.listHorizontal)
            .padding(.vertical, 10)

            if showSeparator {
                Rectangle().fill(theme.border).frame(height: 1)
            }
        }
    }

    private var percentageLabel: String {
        guard let progress else { return "" }
        let pct = Int((progress.effectiveProgress * 100).rounded())
        return "\(pct)%"
    }
}
