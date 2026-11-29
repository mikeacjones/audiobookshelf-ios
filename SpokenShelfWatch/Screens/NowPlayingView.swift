import ShelfCore
import SwiftUI

/// Now Playing, for whichever player is in use: the phone's, which this
/// watch remotes, or the watch's own. The layout and controls are the
/// same; only where the state comes from and where the taps go differ.
struct NowPlayingView: View {
    let model: WatchModel

    @State private var showsChapters = false
    @State private var showsSleepTimer = false

    var body: some View {
        Group {
            if model.source == .watch, let player = model.listening?.player, let item = player.loadedItem {
                local(player, title: item.title)
            } else if let playing = model.nowPlaying {
                remote(playing)
            } else {
                ContentUnavailableView {
                    Label("Nothing Playing", systemImage: "headphones")
                } description: {
                    Text(model.link.player == nil ? "Open SpokenShelf on your iPhone." : "Pick a book from the shelf below.")
                }
                .accessibilityIdentifier("watch.nowPlaying.empty")
            }
        }
        .sheet(isPresented: $showsSleepTimer) {
            SleepTimerView(isOn: model.nowPlaying?.isSleepTimerOn ?? false) { command in
                model.send(command)
                showsSleepTimer = false
            }
        }
    }

    // MARK: The phone's player

    private func remote(_ playing: RemoteNowPlaying) -> some View {
        // Once a second is enough for a position readout, and the watch
        // stops the timeline by itself when the screen is off.
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let now = timeline.date
            NowPlayingLayout(
                title: playing.state.title,
                chapterTitle: playing.chapter(at: now)?.title,
                hasChapters: playing.coversChapter(at: now),
                progress: playing.progress(at: now),
                elapsed: playing.elapsed(at: now),
                remaining: playing.remaining(at: now),
                isPlaying: playing.state.isPlaying,
                skipBack: playing.state.skipBack,
                skipForward: playing.state.skipForward,
                controlsEnabled: model.link.isPhoneReachable,
                onSkipBack: { model.send(.skipBackward) },
                onPlayPause: { model.send(playing.state.isPlaying ? .pause : .play) },
                onSkipForward: { model.send(.skipForward) }
            ) {
                remoteStatus(playing, now: now)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                chaptersButton(enabled: !playing.chapters.isEmpty)
                Spacer()
                Button { showsSleepTimer = true } label: {
                    Image(systemName: playing.isSleepTimerOn ? "moon.zzz.fill" : "moon.zzz")
                }
                .accessibilityLabel("Sleep timer")
                .accessibilityValue(playing.sleepTimerLabel(at: .now) ?? "Off")
                .accessibilityIdentifier("watch.sleepTimer")
            }
        }
        .sheet(isPresented: $showsChapters) {
            ChapterListView(chapters: playing.chapters, currentID: playing.chapter(at: .now)?.id) { chapter in
                model.send(.seek(to: chapter.start))
                showsChapters = false
            }
        }
    }

    /// One line under the controls, in order of urgency: the phone cannot
    /// be reached, a jump can be undone, the sleep timer is running.
    @ViewBuilder
    private func remoteStatus(_ playing: RemoteNowPlaying, now: Date) -> some View {
        if !model.link.isPhoneReachable || model.notice != nil {
            Text(model.notice ?? "iPhone not reachable")
                .font(.caption2)
                .foregroundStyle(.orange)
                .accessibilityIdentifier("watch.notice")
        } else if let undo = playing.undo(at: now) {
            Button("Undo jump from \(TimeFormat.clock(undo.position))") { model.send(.undoJump) }
                .font(.caption2)
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityIdentifier("watch.undo")
        } else if let sleep = playing.sleepTimerLabel(at: now) {
            Text(sleep)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("watch.sleepStatus")
        }
    }

    // MARK: The watch's own player

    private func local(_ player: PlayerEngine, title: String) -> some View {
        let chapter = player.currentChapter
        // The same rule and setting as the phone's bar, as last heard.
        let range = ScrubberRange.make(scope: RemoteNowPlaying.RememberedScope.current(), chapter: chapter, duration: player.duration)
        let span = (start: range.start, end: range.end)
        let length = range.length
        return NowPlayingLayout(
            title: title,
            chapterTitle: chapter?.title,
            hasChapters: range.isPartOfBook(duration: player.duration),
            progress: length > 0 ? min(max((player.currentTime - span.start) / length, 0), 1) : 0,
            elapsed: max(player.currentTime - span.start, 0),
            remaining: max(span.end - player.currentTime, 0),
            isPlaying: player.isPlaying,
            skipBack: player.skipBackInterval,
            skipForward: player.skipForwardInterval,
            controlsEnabled: true,
            onSkipBack: { player.skipBackward() },
            onPlayPause: {
                if player.isPlaying { model.listening?.pause() } else if let id = player.loadedItem?.id { Task { await model.playOnWatch(id) } }
            },
            onSkipForward: { player.skipForward() }
        ) {
            if let notice = model.notice {
                Text(notice).font(.caption2).foregroundStyle(.orange).accessibilityIdentifier("watch.notice")
            } else {
                Text("Playing on this watch").font(.caption2).foregroundStyle(.secondary).accessibilityIdentifier("watch.local")
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                chaptersButton(enabled: !player.chapters.isEmpty)
                Spacer()
                // The watch's own sleep timer comes with storage and
                // settings; until then the slot shows where audio is going.
                Image(systemName: "applewatch.radiowaves.left.and.right")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Playing on this watch")
            }
        }
        .sheet(isPresented: $showsChapters) {
            ChapterListView(chapters: player.chapters, currentID: player.currentChapter?.id) { chapter in
                player.seekToChapter(chapter)
                showsChapters = false
            }
        }
    }

    private func chaptersButton(enabled: Bool) -> some View {
        Button { showsChapters = true } label: { Image(systemName: "list.bullet") }
            .disabled(!enabled)
            .accessibilityLabel("Chapters")
            .accessibilityIdentifier("watch.chapters")
    }
}

/// The Now Playing screen's layout: title, chapter, progress with times,
/// the three transport buttons and one status line.
private struct NowPlayingLayout<Status: View>: View {
    let title: String
    let chapterTitle: String?
    let hasChapters: Bool
    let progress: Double
    let elapsed: Double
    let remaining: Double
    let isPlaying: Bool
    let skipBack: Double
    let skipForward: Double
    let controlsEnabled: Bool
    let onSkipBack: () -> Void
    let onPlayPause: () -> Void
    let onSkipForward: () -> Void
    @ViewBuilder let status: () -> Status

    var body: some View {
        VStack(spacing: 4) {
            VStack(spacing: 1) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("watch.nowPlaying.title")
                if let chapterTitle {
                    Text(chapterTitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityIdentifier("watch.nowPlaying.chapter")
                }
            }

            ProgressView(value: progress)
                .tint(.accentColor)
                .accessibilityLabel(hasChapters ? "Chapter progress" : "Book progress")
                .accessibilityValue("\(TimeFormat.spoken(elapsed)) of \(TimeFormat.spoken(elapsed + remaining))")
            HStack {
                Text(TimeFormat.clock(elapsed))
                Spacer()
                Text(TimeFormat.remaining(remaining))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)

            HStack(spacing: 6) {
                Button(action: onSkipBack) {
                    Image(systemName: Self.skipSymbol("gobackward", skipBack)).font(.title3)
                }
                .accessibilityLabel("Skip back \(Int(skipBack)) seconds")
                .accessibilityIdentifier("watch.skipBack")

                Button(action: onPlayPause) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.title2)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("watch.playPause")

                Button(action: onSkipForward) {
                    Image(systemName: Self.skipSymbol("goforward", skipForward)).font(.title3)
                }
                .accessibilityLabel("Skip forward \(Int(skipForward)) seconds")
                .accessibilityIdentifier("watch.skipForward")
            }
            .buttonBorderShape(.circle)
            .disabled(!controlsEnabled)

            status()
        }
        .padding(.horizontal, 4)
    }

    /// "gobackward.15" where SF Symbols has that number, else the plain
    /// arrow.
    static func skipSymbol(_ base: String, _ seconds: Double) -> String {
        let known: Set<Int> = [5, 10, 15, 30, 45, 60, 75, 90]
        return known.contains(Int(seconds)) ? "\(base).\(Int(seconds))" : base
    }
}

/// The current book's chapters; tap one to jump there.
struct ChapterListView: View {
    let chapters: [BookChapter]
    let currentID: Int?
    let onPick: (BookChapter) -> Void

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(chapters) { chapter in
                    Button { onPick(chapter) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(chapter.title).lineLimit(2)
                                Text(TimeFormat.short(chapter.duration)).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if chapter.id == currentID {
                                Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint).accessibilityHidden(true)
                            }
                        }
                    }
                    .id(chapter.id)
                    .accessibilityIdentifier("watch.chapter.\(chapter.id)")
                    .accessibilityLabel("\(chapter.title), \(TimeFormat.spoken(chapter.duration))")
                    .accessibilityAddTraits(chapter.id == currentID ? .isSelected : [])
                }
                .onAppear { if let currentID { proxy.scrollTo(currentID, anchor: .center) } }
            }
            .navigationTitle("Chapters")
        }
    }
}

/// Start, change or turn off the phone's sleep timer.
struct SleepTimerView: View {
    let isOn: Bool
    let onPick: (WatchCommand) -> Void

    private static let minutes = [15, 30, 45, 60]

    var body: some View {
        NavigationStack {
            List {
                if isOn {
                    Button("Turn Off Timer", role: .destructive) { onPick(.cancelSleepTimer) }
                        .accessibilityIdentifier("watch.sleep.off")
                }
                ForEach(Self.minutes, id: \.self) { minutes in
                    Button("\(minutes) Minutes") { onPick(.startSleepTimer(minutes: minutes)) }
                        .accessibilityIdentifier("watch.sleep.\(minutes)")
                }
                Button("End of Chapter") { onPick(.sleepAtEndOfChapter) }
                    .accessibilityIdentifier("watch.sleep.chapter")
            }
            .navigationTitle("Sleep Timer")
        }
    }
}
