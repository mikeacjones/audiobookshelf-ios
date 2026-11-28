import ShelfCore
import SwiftUI

/// Speed (0.5× to 3.0× in 0.05 steps, plus presets) and voice boost.
struct SpeedSheet: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss
    private let presets: [Float] = [0.8, 1.0, 1.25, 1.5, 1.75, 2.0]

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    VStack(spacing: Spacing.m) {
                        Text(TimeFormat.speed(player.rate))
                            .font(.system(.largeTitle, design: .rounded).monospacedDigit().weight(.semibold))
                        HStack {
                            Button { step(-1) } label: { Image(systemName: "minus").hitTarget() }
                                .accessibilityLabel("Slower")
                            Slider(value: Binding(get: { Double(player.rate) }, set: { player.setRate(Float($0)) }),
                                   in: SettingsStore.speedRange, step: SettingsStore.speedStep)
                                .accessibilityLabel("Speed")
                                .accessibilityValue(TimeFormat.speed(player.rate))
                            Button { step(1) } label: { Image(systemName: "plus").hitTarget() }
                                .accessibilityLabel("Faster")
                        }
                        .buttonStyle(.borderless)
                        HStack {
                            ForEach(presets, id: \.self) { preset in
                                Button(TimeFormat.speed(preset)) { player.setRate(preset) }
                                    .buttonStyle(.bordered)
                                    .tint(abs(player.rate - preset) < 0.01 ? nil : Color.secondary)
                                    .font(.footnote.monospacedDigit())
                            }
                        }
                    }
                    .padding(.vertical, Spacing.s)
                } footer: {
                    Text("\(TimeFormat.left(player.timeLeftInBook)) at this speed. Speed is remembered for this book.")
                }
                Section {
                    Toggle("Voice Boost", isOn: Binding(get: { player.voiceBoost }, set: { player.setVoiceBoost($0) }))
                } footer: {
                    Text("Raises quiet narration without clipping. Remembered for this book.")
                }
            }
            .navigationTitle("Speed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func step(_ direction: Float) {
        player.setRate(player.rate + direction * Float(SettingsStore.speedStep))
    }
}

/// Durations from 5 to 120 minutes, end of chapter, end of book.
struct SleepTimerSheet: View {
    @Environment(SleepTimer.self) private var timer
    @Environment(SettingsStore.self) private var settings
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var minutes = 30

    var body: some View {
        NavigationStack {
            ThemedForm {
                if timer.isActive {
                    Section {
                        let _ = timer.tickCount
                        LabeledContent("Remaining", value: timer.remaining.map { TimeFormat.clock($0) } ?? "")
                            .font(.body.monospacedDigit())
                        Button("Turn Off Timer", role: .destructive) { timer.cancel(); dismiss() }
                    }
                }
                Section {
                    Stepper(value: $minutes, in: 5...120, step: 5) {
                        LabeledContent("Duration", value: "\(minutes) min")
                    }
                    Button("Start \(minutes)-Minute Timer") {
                        settings.sleepTimerMinutes = minutes
                        timer.start(minutes: minutes)
                        dismiss()
                    }
                    .accessibilityIdentifier("sleep.start")
                }
                Section {
                    Button("End of Chapter") { timer.startEndOfChapter(); dismiss() }
                        .disabled(player.chapters.isEmpty)
                    Button("End of Book") { timer.startEndOfBook(); dismiss() }
                } footer: {
                    Text(settings.shakeToExtend ? "Audio fades out over the last 30 seconds. Shake your phone near the end to add more time." : "Audio fades out over the last 30 seconds.")
                }
            }
            .navigationTitle("Sleep Timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { minutes = settings.sleepTimerMinutes }
        }
    }
}

struct ChaptersSheet: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ThemedList {
                    ForEach(Array(player.chapters.enumerated()), id: \.element.id) { index, chapter in
                        Button {
                            player.seekToChapter(chapter)
                            dismiss()
                        } label: {
                            HStack {
                                Text("\(index + 1)").font(.footnote.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 28)
                                Text(chapter.title).lineLimit(2)
                                    .fontWeight(index == player.currentChapterIndex ? .semibold : .regular)
                                Spacer()
                                if index == player.currentChapterIndex {
                                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint)
                                }
                                Text(TimeFormat.clock(chapter.duration)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .foregroundStyle(.primary)
                        .id(chapter.id)
                        .accessibilityLabel("Chapter \(index + 1), \(chapter.title)\(index == player.currentChapterIndex ? ", current" : "")")
                    }
                }
                .onAppear {
                    if let current = player.currentChapter { proxy.scrollTo(current.id, anchor: .center) }
                }
            }
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Tap to jump (recorded in history), swipe to delete, edit the note.
struct BookmarksSheet: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(BookmarkStore.self) private var bookmarks
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var editing: Bookmark?
    @State private var note = ""

    var body: some View {
        NavigationStack {
            let list = player.loadedItem.map { bookmarks.bookmarks(for: $0.id) } ?? []
            ThemedList {
                ForEach(list) { bookmark in
                    Button {
                        player.seek(to: bookmark.time, cause: .bookmark)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(bookmark.title).lineLimit(3)
                                Text(TimeFormat.clock(bookmark.time)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                    .foregroundStyle(.primary)
                    .swipeActions {
                        Button("Delete", role: .destructive) { Task { await bookmarks.delete(bookmark) } }
                        Button("Edit") { note = bookmark.title; editing = bookmark }.tint(theme?.accent.color ?? .accentColor)
                    }
                    .accessibilityAction(named: "Edit note") { note = bookmark.title; editing = bookmark }
                    .accessibilityAction(named: "Delete") { Task { await bookmarks.delete(bookmark) } }
                }
            }
            .overlay {
                if list.isEmpty {
                    ContentUnavailableView("No Bookmarks", systemImage: "bookmark", description: Text("Tap Bookmark in the player to add one."))
                }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Edit Note", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                TextField("Note", text: $note)
                Button("Save") {
                    if let editing { Task { await bookmarks.rename(editing, to: note) } }
                    editing = nil
                }
                Button("Cancel", role: .cancel) { editing = nil }
            }
        }
    }
}

/// Every jump in this book with its cause and when; tap one to go back.
struct PositionHistorySheet: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(PositionHistory.self) private var history
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let _ = history.revision
            let entries = player.loadedItem.map { history.entries(for: $0.id) } ?? []
            List(entries) { entry in
                Button {
                    player.undo(entry)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Back to \(TimeFormat.clock(entry.from))").font(.body.weight(.medium))
                        Text("\(entry.cause.label), \(TimeFormat.relative(entry.at)) · moved to \(TimeFormat.clock(entry.to))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
                .themedGroupedRows()
            }
            .themedScreen()
            .overlay {
                if entries.isEmpty {
                    ContentUnavailableView("No Jumps Yet", systemImage: "clock.arrow.circlepath",
                                           description: Text("When the position jumps by more than a minute, you can come back to where you were from here."))
                }
            }
            .navigationTitle("Position History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
