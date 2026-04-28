import SwiftUI

/// Book detail — reached by tapping any book card. Shows description,
/// chapters, and an explicit Play button. Nothing auto-plays here.
struct BookDetailView: View {
    let item: LibraryItem
    let store: LibraryStore
    let onPlay: (LibraryItem) -> Void

    @Environment(AuthStore.self) private var auth
    @Environment(ThemeManager.self) private var themeManager
    @Environment(PlayerEngine.self) private var player
    @Environment(DownloadStore.self) private var downloads
    @Environment(\.dismiss) private var dismiss

    @State private var expanded: ExpandedItemResponse?
    @State private var detailedItem: LibraryItem?
    @State private var loadError: String?
    @State private var descriptionExpanded: Bool = false

    private var theme: Theme { themeManager.current }

    private var displayItem: LibraryItem {
        detailedItem ?? downloads.cachedItem(for: item.id) ?? item
    }
    private var chapters: [BookChapter] { expanded?.media.chapters ?? downloads.chapters(for: item.id) }
    private var progress: MediaProgress? { store.progressByItem[item.id] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                hero
                actionsRow
                if let description = displayItem.description, !description.isEmpty {
                    descriptionBlock(description)
                }
                if !chapters.isEmpty {
                    chaptersBlock
                }
                Color.clear.frame(height: 40)
            }
            .padding(.horizontal, ABSSpacing.screenHorizontal)
            .padding(.top, 12)
        }
        .background(theme.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(theme.bg, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task {
            do {
                let service = LibraryService(client: auth.client)
                async let expandedTask = service.expandedItem(id: item.id)
                async let fullItemTask = service.item(id: item.id, expanded: true)
                let (expandedItem, fullItem) = try await (expandedTask, fullItemTask)
                expanded = expandedItem
                detailedItem = fullItem
                if let chapters = expandedItem.media.chapters {
                    downloads.cacheMetadata(for: fullItem, chapters: chapters)
                }
            } catch {
                loadError = error.localizedDescription
            }
        }
    }

    private var hero: some View {
        HStack(alignment: .top, spacing: 16) {
            CoverImage(url: store.coverURL(for: displayItem), title: displayItem.title, cornerRadius: ABSSpacing.coverRadiusMedium, fallbackFontSize: 14)
                .frame(width: ABSSpacing.posterLargeWidth, height: ABSSpacing.posterLargeHeight)
                .shadow(color: .black.opacity(0.5), radius: 16, x: 0, y: 10)

            VStack(alignment: .leading, spacing: 8) {
                Text(displayItem.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(theme.text)
                    .lineLimit(4)
                Text(displayItem.authorName)
                    .font(ABSFont.nowMetaPrimary)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(2)
                if let narrator = displayItem.narratorName {
                    Text("Narrated by \(narrator)")
                        .font(ABSFont.listMeta)
                        .foregroundStyle(theme.textTertiary)
                        .lineLimit(2)
                }

                Spacer(minLength: 0)

                HStack(spacing: 12) {
                    if displayItem.duration > 0 {
                        Label(DurationFormatter.compact(seconds: displayItem.duration), systemImage: "clock")
                            .font(ABSFont.listMeta)
                            .foregroundStyle(theme.textSecondary)
                    }
                    if displayItem.numChapters > 0 {
                        Label("\(displayItem.numChapters)", systemImage: "list.bullet")
                            .font(ABSFont.listMeta)
                            .foregroundStyle(theme.textSecondary)
                    }
                }

                if let progress, progress.effectiveProgress > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressBar(progress: progress.effectiveProgress, height: 3)
                        Text("\(Int((progress.effectiveProgress * 100).rounded()))% complete")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textTertiary)
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private var actionsRow: some View {
        HStack(spacing: 12) {
            Button {
                onPlay(displayItem)
            } label: {
                Label(playLabel, systemImage: "play.fill")
                    .font(ABSFont.button)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(theme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            finishedToggle
            DownloadButton(item: displayItem)
                .frame(width: 48, height: 48)
                .background(theme.pill)
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private var finishedToggle: some View {
        let isFinished = progress?.isFinished == true
        return Button {
            Task { await store.setFinished(item, !isFinished) }
        } label: {
            Image(systemName: isFinished ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(isFinished ? theme.accent : theme.textSecondary)
                .frame(width: 48, height: 48)
                .background(theme.pill)
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFinished ? "Mark as not finished" : "Mark as finished")
        .accessibilityIdentifier("book-finished-toggle")
    }

    private var playLabel: String {
        if let progress, progress.effectiveProgress > 0, !progress.isFinished {
            return "Resume"
        } else if let progress, progress.isFinished {
            return "Play Again"
        } else {
            return "Play"
        }
    }

    private func descriptionBlock(_ description: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ABOUT")
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.textSecondary)
            Text(description.htmlStripped)
                .font(ABSFont.body)
                .foregroundStyle(theme.text)
                .lineLimit(descriptionExpanded ? nil : 6)
                .fixedSize(horizontal: false, vertical: true)
            Button { descriptionExpanded.toggle() } label: {
                Text(descriptionExpanded ? "Show less" : "Show more")
                    .font(ABSFont.listMeta)
                    .foregroundStyle(theme.accent)
            }
        }
    }

    private var chaptersBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CHAPTERS")
                    .font(ABSFont.sectionLabel)
                    .foregroundStyle(theme.textSecondary)
                Spacer()
                Text("\(chapters.count) · \(DurationFormatter.compact(seconds: chapters.reduce(0) { $0 + $1.duration }))")
                    .font(ABSFont.listMeta)
                    .foregroundStyle(theme.textTertiary)
            }
            VStack(spacing: 0) {
                ForEach(Array(chapters.enumerated()), id: \.element.id) { index, chapter in
                    HStack(spacing: 12) {
                        Text("\(index + 1)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.textTertiary)
                            .frame(width: 28, alignment: .leading)
                        Text(chapter.title)
                            .font(.system(size: 14))
                            .foregroundStyle(theme.text)
                            .lineLimit(1)
                        Spacer()
                        Text(DurationFormatter.compact(seconds: chapter.duration))
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textTertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    if index < chapters.count - 1 {
                        Rectangle().fill(theme.border).frame(height: 1)
                    }
                }
            }
            .background(theme.card)
            .clipShape(RoundedRectangle(cornerRadius: ABSSpacing.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: ABSSpacing.cardRadius)
                    .stroke(theme.border, lineWidth: 1)
            )
        }
    }
}
