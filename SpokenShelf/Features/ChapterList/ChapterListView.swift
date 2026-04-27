import SwiftUI

struct ChapterListView: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(ThemeManager.self) private var themeManager
    @Binding var showSheet: Bool

    private var theme: Theme { themeManager.current }
    private var currentIndex: Int? { player.currentChapterIndex }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().background(theme.border)
            if player.chapters.isEmpty {
                empty
            } else {
                list
            }
        }
        .background(theme.bg)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 40)
            Image(systemName: "list.bullet")
                .font(.system(size: 34))
                .foregroundStyle(theme.textTertiary)
            Text("No chapters")
                .font(ABSFont.listTitle)
                .foregroundStyle(theme.textSecondary)
            Text("This book doesn't have chapter markers.")
                .font(ABSFont.listMeta)
                .foregroundStyle(theme.textTertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    showSheet = false
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left")
                        Text("Now Playing").font(ABSFont.listMeta)
                    }
                    .foregroundStyle(theme.textSecondary)
                }
                Spacer()
                CoverImage(url: player.coverURL, title: player.loadedItem?.title ?? "", cornerRadius: ABSSpacing.coverRadiusSmall)
                    .frame(width: 38, height: 38)
            }

            Text("Chapters")
                .font(ABSFont.pageTitle)
                .foregroundStyle(theme.text)
            if let title = player.loadedItem?.title {
                Text(title)
                    .font(ABSFont.listMeta)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }

            HStack {
                Text("Ch. \((currentIndex ?? 0) + 1) of \(player.chapters.count)")
                    .font(ABSFont.listMeta)
                    .foregroundStyle(theme.textSecondary)
                Spacer()
                Text("\(Int((player.progress * 100).rounded()))% complete")
                    .font(ABSFont.listMeta)
                    .foregroundStyle(theme.accent)
            }
            .padding(.top, 4)

            ProgressBar(progress: player.progress, height: 4)
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
        .padding(.vertical, 20)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(player.chapters.enumerated()), id: \.element.id) { index, chapter in
                        ChapterRow(
                            chapter: chapter,
                            index: index,
                            current: index == currentIndex,
                            done: index < (currentIndex ?? -1)
                        )
                        .id(chapter.id)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            player.seekToChapter(chapter)
                            showSheet = false
                        }
                    }
                }
            }
            .onAppear {
                if let idx = currentIndex, idx < player.chapters.count {
                    proxy.scrollTo(player.chapters[idx].id, anchor: .center)
                }
            }
        }
    }
}

private struct ChapterRow: View {
    let chapter: BookChapter
    let index: Int
    let current: Bool
    let done: Bool

    @Environment(ThemeManager.self) private var themeManager
    private var theme: Theme { themeManager.current }

    var body: some View {
        HStack(spacing: 12) {
            badge
            VStack(alignment: .leading, spacing: 2) {
                Text(chapter.title)
                    .font(.system(size: 15, weight: current ? .bold : .medium))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
            }
            Spacer()
            Text(DurationFormatter.compact(seconds: chapter.duration))
                .font(.system(size: 12))
                .foregroundStyle(theme.textTertiary)
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
        .padding(.vertical, 14)
        .background(current ? theme.accent.opacity(0.08) : .clear)
        .overlay(alignment: .leading) {
            if current {
                Rectangle().fill(theme.accent).frame(width: 3)
            }
        }
    }

    private var titleColor: Color {
        if current { return theme.accent }
        if done { return theme.textSecondary }
        return theme.text
    }

    private var badge: some View {
        ZStack {
            if done {
                Circle().fill(theme.accent)
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            } else if current {
                Circle().fill(theme.accent.opacity(0.22))
                Text("\(index + 1)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(theme.accent)
            } else {
                Circle().fill(Color.white.opacity(0.06))
                Text("\(index + 1)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.textTertiary)
            }
        }
        .frame(width: 28, height: 28)
    }
}
