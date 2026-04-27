import SwiftUI

/// Compact player pinned above the bottom safe area. Tapping it opens Now Playing.
struct MiniPlayer: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(ThemeManager.self) private var themeManager

    let onTap: () -> Void

    private var theme: Theme { themeManager.current }

    var body: some View {
        if let item = player.loadedItem, player.state != .idle {
            Button(action: onTap) {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        CoverImage(url: player.coverURL, title: item.title, cornerRadius: ABSSpacing.coverRadiusSmall)
                            .frame(width: 42, height: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(ABSFont.cardTitle)
                                .foregroundStyle(theme.text)
                                .lineLimit(1)
                            Text(player.currentChapter?.title ?? item.authorName)
                                .font(ABSFont.cardAuthor)
                                .foregroundStyle(theme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Button {
                            player.togglePlay()
                        } label: {
                            ZStack {
                                Circle().fill(theme.accent.opacity(0.15)).frame(width: 38, height: 38)
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(theme.accent)
                                    .offset(x: player.isPlaying ? 0 : 1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(theme.card)
                    ProgressBar(progress: player.progress, height: 2)
                        .padding(.horizontal, 0)
                }
                .clipShape(RoundedRectangle(cornerRadius: ABSSpacing.cardRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: ABSSpacing.cardRadius)
                        .stroke(theme.border, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.65), radius: 22, x: 0, y: 12)
                .padding(.horizontal, ABSSpacing.screenHorizontal)
            }
            .buttonStyle(.plain)
        } else {
            EmptyView()
        }
    }
}
