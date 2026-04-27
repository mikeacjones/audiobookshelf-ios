import SwiftUI

struct SeriesDetailView: View {
    let series: AbsSeries
    let store: LibraryStore?
    let onPlay: (LibraryItem) -> Void

    @Environment(ThemeManager.self) private var themeManager
    private var theme: Theme { themeManager.current }

    private var palette: (Color, Color) {
        var h: UInt64 = 5381
        for byte in series.name.utf8 { h = (h &* 33) &+ UInt64(byte) }
        let hue = Double((h >> 8) & 0xFFFF) / 65535.0
        return (
            Color(hue: hue, saturation: 0.55, brightness: 0.5),
            Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.2)
        )
    }

    private var books: [LibraryItem] { series.books ?? [] }

    private var progressFraction: Double {
        guard !books.isEmpty, let progress = store?.progressByItem else { return 0 }
        let finished = books.filter { progress[$0.id]?.isFinished == true }.count
        return Double(finished) / Double(books.count)
    }

    private var nextUp: LibraryItem? {
        guard let progress = store?.progressByItem else { return books.first }
        return books.first { item in
            let p = progress[item.id]
            return p == nil || p?.isFinished == false
        } ?? books.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                banner
                    .padding(.horizontal, ABSSpacing.screenHorizontal)
                booksList
                    .padding(.horizontal, ABSSpacing.screenHorizontal)
                Color.clear.frame(height: 40)
            }
        }
        .background(theme.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(theme.bg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private var banner: some View {
        let (top, _) = palette
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: -16) {
                ForEach(Array(books.prefix(3).enumerated()), id: \.element.id) { idx, item in
                    CoverImage(
                        url: store?.coverURL(for: item),
                        title: item.title,
                        cornerRadius: ABSSpacing.coverRadiusMedium
                    )
                    .frame(width: 54, height: 54)
                    .overlay(
                        RoundedRectangle(cornerRadius: ABSSpacing.coverRadiusMedium)
                            .stroke(theme.bg, lineWidth: 2)
                    )
                    .zIndex(Double(3 - idx))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(series.name)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(theme.text)
                Text("\(books.count) book\(books.count == 1 ? "" : "s") · Series")
                    .font(ABSFont.nowMetaPrimary)
                    .foregroundStyle(theme.textSecondary)
            }
            if let description = series.description?.htmlStripped, !description.isEmpty {
                Text(description)
                    .font(ABSFont.body)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(3)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("FINISHED")
                        .font(ABSFont.sectionLabel)
                        .foregroundStyle(theme.textSecondary)
                    Spacer()
                    Text("\(Int((progressFraction * 100).rounded()))%")
                        .font(ABSFont.sectionLabel)
                        .foregroundStyle(theme.accent)
                }
                ProgressBar(progress: progressFraction, height: 4)
            }
            .padding(.top, 8)

            if let next = nextUp {
                Button {
                    onPlay(next)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text(nextUpLabel(for: next))
                            .font(ABSFont.button)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(theme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .padding(18)
        .background(
            LinearGradient(colors: [top.opacity(0.56), theme.bg], startPoint: .top, endPoint: .bottom)
        )
        .clipShape(RoundedRectangle(cornerRadius: ABSSpacing.largeCardRadius))
    }

    private func nextUpLabel(for item: LibraryItem) -> String {
        let p = store?.progressByItem[item.id]
        if p == nil { return "Start \(sequenceLabel(for: item))" }
        if p?.effectiveProgress ?? 0 > 0 { return "Resume \(sequenceLabel(for: item))" }
        return "Play \(sequenceLabel(for: item))"
    }

    private func sequenceLabel(for item: LibraryItem) -> String {
        if let series = item.seriesName, let hash = series.firstIndex(of: "#") {
            return "Book " + series[series.index(after: hash)...]
        }
        return item.title
    }

    private var booksList: some View {
        VStack(spacing: 0) {
            ForEach(Array(books.enumerated()), id: \.element.id) { index, item in
                let link = NavigationLink(value: item) {
                    row(for: item, index: index)
                }
                .buttonStyle(.plain)
                if let store {
                    link.bookContextMenu(item: item, store: store)
                } else {
                    link
                }
            }
        }
    }

    @ViewBuilder
    private func row(for item: LibraryItem, index: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                CoverImage(
                    url: store?.coverURL(for: item),
                    title: item.title,
                    cornerRadius: ABSSpacing.coverRadiusMedium
                )
                .frame(width: ABSSpacing.posterThumbWidth, height: ABSSpacing.posterThumbHeight)

                VStack(alignment: .leading, spacing: 4) {
                    if let seq = sequenceNumber(for: item) {
                        Text("BOOK \(seq)")
                            .font(ABSFont.sectionLabel)
                            .foregroundStyle(theme.accent)
                    }
                    Text(item.title)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(theme.text)
                        .lineLimit(2)
                    Text(item.authorName)
                        .font(ABSFont.nowMetaSecondary)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        ProgressBar(progress: store?.progressByItem[item.id]?.effectiveProgress ?? 0, height: 3)
                        Text(remainingText(for: item))
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textTertiary)
                            .frame(minWidth: 70, alignment: .trailing)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)

            if index < books.count - 1 {
                Rectangle().fill(theme.border).frame(height: 1)
            }
        }
    }

    private func sequenceNumber(for item: LibraryItem) -> String? {
        guard let series = item.seriesName, let hash = series.firstIndex(of: "#") else { return nil }
        return String(series[series.index(after: hash)...])
    }

    private func remainingText(for item: LibraryItem) -> String {
        let progress = store?.progressByItem[item.id]
        let remaining = max(0, item.duration - (progress?.currentTime ?? 0))
        return DurationFormatter.compact(seconds: remaining) + " left"
    }
}
