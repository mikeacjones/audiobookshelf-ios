import SwiftUI

/// Home — focused, editorial layout. A hero card for the book you should
/// resume, a compact Continue Series row when there are series to advance,
/// and nothing else. The Library tab is one tab away for the full browser.
struct HomeView: View {
    let store: LibraryStore
    let onSelect: (LibraryItem) -> Void

    @Environment(ThemeManager.self) private var themeManager
    @Environment(PlayerEngine.self) private var player

    private var theme: Theme { themeManager.current }

    private var resumeItem: LibraryItem? {
        store.continueListening.first ?? store.allBooks.first
    }

    private var continueSeries: [LibraryItem] {
        store.shelves.first(where: { $0.labelStringKey == "LabelContinueSeries" || $0.label == "Continue Series" })?
            .entities ?? []
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                theme.bg.ignoresSafeArea()
                content
            }
            .navigationDestination(for: LibraryItem.self) { item in
                BookDetailView(item: item, store: store, onPlay: onSelect)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch store.state {
        case .idle, .loading:
            ProgressView().tint(theme.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let msg):
            errorView(msg)
        case .loaded:
            loadedView
        }
    }

    private func errorView(_ msg: String) -> some View {
        VStack(spacing: 16) {
            Text("Couldn't load library")
                .font(ABSFont.pageTitle)
                .foregroundStyle(theme.text)
            Text(msg)
                .font(ABSFont.listMeta)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Retry") { Task { await store.refresh() } }
                .font(ABSFont.button)
                .foregroundStyle(theme.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var loadedView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                greeting
                if let item = resumeItem {
                    heroCard(for: item)
                }
                if !continueSeries.isEmpty {
                    seriesRow
                }
                Color.clear.frame(height: 40)
            }
            .padding(.horizontal, ABSSpacing.screenHorizontal)
            .padding(.top, 24)
        }
        .refreshable { await store.refresh() }
    }

    private var greeting: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Self.timeOfDayGreeting().uppercased())
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.accent)
            Text("What's next?")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(theme.text)
        }
    }

    private func heroCard(for item: LibraryItem) -> some View {
        let progress = store.progressByItem[item.id]
        let url = store.coverURL(for: item)
        return VStack(spacing: 0) {
            NavigationLink(value: item) {
                HStack(alignment: .top, spacing: 14) {
                    CoverImage(url: url, title: item.title, cornerRadius: ABSSpacing.coverRadiusMedium, fallbackFontSize: 14)
                        .frame(width: 120, height: 120)
                        .shadow(color: .black.opacity(0.6), radius: 12, x: 0, y: 6)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(progress == nil ? "START LISTENING" : "JUMP BACK IN")
                            .font(ABSFont.sectionLabel)
                            .foregroundStyle(theme.accent)
                        Text(item.title)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(theme.text)
                            .lineLimit(3)
                        Text(item.authorName)
                            .font(ABSFont.nowMetaSecondary)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if let progress {
                            ProgressBar(progress: progress.progress, height: 3)
                            Text(DurationFormatter.shortRemaining(seconds: max(0, item.duration - progress.currentTime)))
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textTertiary)
                        } else if item.duration > 0 {
                            Text(DurationFormatter.compact(seconds: item.duration))
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textTertiary)
                        }
                    }
                    .frame(height: 120, alignment: .topLeading)
                }
                .padding(16)
            }
            .buttonStyle(.plain)

            Button {
                onSelect(item)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 14, weight: .bold))
                    Text(progress == nil ? "Play" : "Resume")
                        .font(ABSFont.button)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(theme.accent)
            }
            .buttonStyle(.plain)
        }
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: ABSSpacing.largeCardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: ABSSpacing.largeCardRadius)
                .stroke(theme.border, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.3), radius: 18, x: 0, y: 10)
    }

    private var seriesRow: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline) {
                Text("CONTINUE SERIES")
                    .font(ABSFont.sectionLabel)
                    .foregroundStyle(theme.textSecondary)
                Spacer()
                Text("\(continueSeries.count) waiting")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textTertiary)
            }

            VStack(spacing: 10) {
                ForEach(continueSeries.prefix(4)) { item in
                    NavigationLink(value: item) {
                        seriesRowContent(item)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func seriesRowContent(_ item: LibraryItem) -> some View {
        HStack(spacing: 12) {
            CoverImage(url: store.coverURL(for: item), title: item.title, cornerRadius: ABSSpacing.coverRadiusSmall, fallbackFontSize: 10)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                if let series = item.seriesName {
                    Text(series)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .textCase(.uppercase)
                        .lineLimit(1)
                }
                Text(item.title)
                    .font(ABSFont.listTitle)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text(item.authorName)
                    .font(ABSFont.listMeta)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.textTertiary)
        }
        .padding(12)
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(theme.border, lineWidth: 1)
        )
    }

    private static func timeOfDayGreeting() -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        case 17..<22: return "Good evening"
        default: return "Late night"
        }
    }
}
