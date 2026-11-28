import SwiftUI

struct NowPlayingView: View {
    let item: LibraryItem
    @Environment(PlayerEngine.self) private var player
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.dismiss) private var dismiss

    @State private var showChapters = false
    @State private var showSleep = false

    private var theme: Theme { themeManager.current }

    private var sleepLabel: String {
        if player.sleepTimerChapterEnd != nil { return "Chapter" }
        guard let deadline = player.sleepTimerDeadline else { return "Sleep" }
        let remaining = max(0, deadline.timeIntervalSinceNow)
        let mins = Int((remaining / 60).rounded(.up))
        return mins > 0 ? "\(mins) min" : "—"
    }

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                navRow
                Spacer(minLength: 12)
                artwork
                Spacer(minLength: 24)
                titleBlock
                Spacer(minLength: 20)
                scrubber
                timeRow
                Spacer(minLength: 16)
                controlsRow
                Spacer(minLength: 16)
                secondaryRow
                Spacer(minLength: 34)
            }
        }
        .task {
            if player.loadedItem?.id != item.id {
                await player.load(item: item)
                player.play()
            }
        }
        .sheet(isPresented: $showChapters) {
            ChapterListView(showSheet: $showChapters)
                .environment(player)
                .environment(themeManager)
                .presentationDetents([.large])
                .presentationBackground(theme.bg)
        }
        .sheet(isPresented: $showSleep) {
            SleepTimerSheet(isPresented: $showSleep)
                .environment(player)
                .environment(themeManager)
                .presentationDetents([.medium])
                .presentationBackground(theme.bg)
        }
    }

    private var background: some View {
        theme.bg
            .overlay(
                LinearGradient(
                    colors: [theme.accent.opacity(0.18), .clear],
                    startPoint: .topLeading,
                    endPoint: .center
                )
            )
            .ignoresSafeArea()
    }

    private var navRow: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: "chevron.left")
                    Text("Library").font(ABSFont.listMeta)
                }
                .foregroundStyle(theme.textSecondary)
            }
            Spacer()
            Text("NOW PLAYING")
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.textTertiary)
            Spacer()
            DownloadButton(item: item)
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
        .padding(.top, 8)
    }

    private var artwork: some View {
        CoverImage(url: player.coverURL, title: item.title, cornerRadius: ABSSpacing.coverRadiusLarge)
            .frame(width: 262, height: 262)
            .shadow(color: .black.opacity(0.7), radius: 36, x: 0, y: 28)
            .shadow(color: theme.accent.opacity(player.isPlaying ? 0.45 : 0.15), radius: 40, x: 0, y: 0)
            .scaleEffect(player.isPlaying ? 1.03 : 0.98)
            .animation(.easeInOut(duration: 0.5), value: player.isPlaying)
    }

    private var titleBlock: some View {
        VStack(spacing: 6) {
            Text(item.title)
                .font(ABSFont.nowTitle)
                .foregroundStyle(theme.text)
                .multilineTextAlignment(.center)
                .lineLimit(2)

            HStack(spacing: 6) {
                Text(item.authorName)
                    .font(ABSFont.nowMetaPrimary)
                    .foregroundStyle(theme.textSecondary)
                if let narrator = item.narratorName {
                    Text("·").foregroundStyle(theme.textTertiary)
                    Text(narrator)
                        .font(ABSFont.nowMetaSecondary)
                        .foregroundStyle(theme.textTertiary)
                }
            }

            if let chapter = player.currentChapter {
                Text(chapter.title)
                    .font(ABSFont.chip)
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(theme.accent.opacity(0.12))
                    .clipShape(Capsule())
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    private var scrubber: some View {
        WaveformScrubber(progress: player.progress) { fraction in
            player.seek(to: fraction * player.duration)
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    private var timeRow: some View {
        HStack {
            Text(DurationFormatter.clock(seconds: player.currentTime))
            Spacer()
            Text("-" + DurationFormatter.clock(seconds: max(player.duration - player.currentTime, 0)))
        }
        .font(ABSFont.listMeta)
        .monospacedDigit()
        .foregroundStyle(theme.textTertiary)
        .padding(.horizontal, ABSSpacing.screenHorizontal)
        .padding(.top, 4)
    }

    private var controlsRow: some View {
        HStack(spacing: 38) {
            Button { player.skipBackward() } label: {
                SkipBadge(label: "\(Int(player.skipInterval))", direction: .backward)
            }
            .foregroundStyle(theme.text)

            Button { player.togglePlay() } label: {
                ZStack {
                    Circle()
                        .fill(theme.accent)
                        .frame(width: 70, height: 70)
                        .shadow(color: theme.accent.opacity(0.45), radius: 14, x: 0, y: 8)
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: player.isPlaying ? 0 : 2)
                }
            }

            Button { player.skipForward() } label: {
                SkipBadge(label: "\(Int(player.skipInterval))", direction: .forward)
            }
            .foregroundStyle(theme.text)
        }
    }

    private var secondaryRow: some View {
        HStack {
            Button { player.cycleRate() } label: {
                Text(rateLabel)
                    .font(ABSFont.chip)
                    .foregroundStyle(theme.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(theme.pill)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            Spacer()
            Button { showChapters = true } label: {
                Label("Chapters", systemImage: "list.bullet")
                    .labelStyle(.iconLabelledOrNone)
                    .font(ABSFont.chip)
                    .foregroundStyle(theme.text)
            }
            Spacer()
            Button { showSleep = true } label: {
                Label(sleepLabel, systemImage: player.sleepTimerDeadline == nil && player.sleepTimerChapterEnd == nil ? "moon" : "moon.fill")
                    .labelStyle(.iconLabelledOrNone)
                    .font(ABSFont.chip)
                    .foregroundStyle(player.sleepTimerDeadline == nil && player.sleepTimerChapterEnd == nil ? theme.text : theme.accent)
            }
        }
        .padding(.horizontal, 42)
    }

    private var rateLabel: String {
        let r = player.rate
        let trimmed = r.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(r))" : String(format: "%.2g", r)
        return "\(trimmed)×"
    }
}

private struct SkipBadge: View {
    enum Direction { case forward, backward }
    let label: String
    let direction: Direction

    var body: some View {
        ZStack {
            Image(systemName: direction == .forward ? "goforward" : "gobackward")
                .font(.system(size: 34, weight: .semibold))
            Text(label)
                .font(.system(size: 11, weight: .bold))
                .offset(y: 2)
        }
        .frame(width: 44, height: 44)
    }
}

// Simple label style that shows icon + text stacked horizontally.
private struct IconLabelledOrNone: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            configuration.title
        }
    }
}

private extension LabelStyle where Self == IconLabelledOrNone {
    static var iconLabelledOrNone: IconLabelledOrNone { IconLabelledOrNone() }
}
