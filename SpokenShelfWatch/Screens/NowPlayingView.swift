import ShelfCore
import SwiftUI

/// The phone's player, on the wrist: what is playing, how far through the
/// chapter it is, and the controls. Everything shown is the phone's state
/// as last heard; every control sends the phone a command.
struct NowPlayingView: View {
    let model: WatchModel

    @State private var showsChapters = false
    @State private var showsSleepTimer = false

    var body: some View {
        Group {
            if let playing = model.nowPlaying {
                content(playing)
            } else {
                ContentUnavailableView {
                    Label("Nothing Playing", systemImage: "headphones")
                } description: {
                    Text(model.link.player == nil ? "Open SpokenShelf on your iPhone." : "Pick a book from the shelf below.")
                }
                .accessibilityIdentifier("watch.nowPlaying.empty")
            }
        }
        .sheet(isPresented: $showsChapters) {
            if let playing = model.nowPlaying {
                ChapterListView(chapters: playing.chapters, currentID: playing.chapter(at: .now)?.id) { chapter in
                    model.send(.seek(to: chapter.start))
                    showsChapters = false
                }
            }
        }
        .sheet(isPresented: $showsSleepTimer) {
            SleepTimerView(isOn: model.nowPlaying?.isSleepTimerOn ?? false) { command in
                model.send(command)
                showsSleepTimer = false
            }
        }
    }

    private func content(_ playing: RemoteNowPlaying) -> some View {
        // Once a second is enough for a position readout, and the watch
        // stops the timeline by itself when the screen is off.
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let now = timeline.date
            VStack(spacing: 4) {
                VStack(spacing: 1) {
                    Text(playing.state.title)
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("watch.nowPlaying.title")
                    if let chapter = playing.chapter(at: now) {
                        Text(chapter.title)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .accessibilityIdentifier("watch.nowPlaying.chapter")
                    }
                }

                ProgressView(value: playing.progress(at: now))
                    .tint(.accentColor)
                    .accessibilityLabel(playing.chapters.isEmpty ? "Book progress" : "Chapter progress")
                    .accessibilityValue("\(TimeFormat.spoken(playing.elapsed(at: now))) of \(TimeFormat.spoken(playing.elapsed(at: now) + playing.remaining(at: now)))")
                HStack {
                    Text(TimeFormat.clock(playing.elapsed(at: now)))
                    Spacer()
                    Text(TimeFormat.remaining(playing.remaining(at: now)))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

                transport(playing)

                status(playing, now: now)
            }
            .padding(.horizontal, 4)
        }
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button { showsChapters = true } label: { Image(systemName: "list.bullet") }
                    .disabled(playing.chapters.isEmpty)
                    .accessibilityLabel("Chapters")
                    .accessibilityIdentifier("watch.chapters")
                Spacer()
                Button { showsSleepTimer = true } label: {
                    Image(systemName: playing.isSleepTimerOn ? "moon.zzz.fill" : "moon.zzz")
                }
                .accessibilityLabel("Sleep timer")
                .accessibilityValue(playing.sleepTimerLabel(at: .now) ?? "Off")
                .accessibilityIdentifier("watch.sleepTimer")
            }
        }
    }

    private func transport(_ playing: RemoteNowPlaying) -> some View {
        HStack(spacing: 6) {
            Button { model.send(.skipBackward) } label: {
                Image(systemName: Self.skipSymbol("gobackward", playing.state.skipBack)).font(.title3)
            }
            .accessibilityLabel("Skip back \(Int(playing.state.skipBack)) seconds")
            .accessibilityIdentifier("watch.skipBack")

            Button { model.send(playing.state.isPlaying ? .pause : .play) } label: {
                Image(systemName: playing.state.isPlaying ? "pause.fill" : "play.fill").font(.title2)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel(playing.state.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("watch.playPause")

            Button { model.send(.skipForward) } label: {
                Image(systemName: Self.skipSymbol("goforward", playing.state.skipForward)).font(.title3)
            }
            .accessibilityLabel("Skip forward \(Int(playing.state.skipForward)) seconds")
            .accessibilityIdentifier("watch.skipForward")
        }
        .buttonBorderShape(.circle)
        .disabled(!model.link.isPhoneReachable)
    }

    /// One line under the controls, in order of urgency: the phone cannot
    /// be reached, a jump can be undone, the sleep timer is running.
    @ViewBuilder
    private func status(_ playing: RemoteNowPlaying, now: Date) -> some View {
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
