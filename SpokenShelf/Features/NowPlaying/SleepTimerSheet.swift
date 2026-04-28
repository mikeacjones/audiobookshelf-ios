import SwiftUI

/// Pick a duration after which playback should auto-pause.
struct SleepTimerSheet: View {
    @Binding var isPresented: Bool

    @Environment(PlayerEngine.self) private var player
    @Environment(ThemeManager.self) private var themeManager
    private var theme: Theme { themeManager.current }

    private let options: [(label: String, minutes: Int)] = [
        ("5 minutes", 5),
        ("10 minutes", 10),
        ("15 minutes", 15),
        ("30 minutes", 30),
        ("45 minutes", 45),
        ("1 hour", 60),
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            list
            Spacer(minLength: 0)
        }
        .background(theme.bg.ignoresSafeArea())
    }

    private var header: some View {
        HStack {
            Text("SLEEP TIMER")
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.textSecondary)
            Spacer()
            Button("Done") { isPresented = false }
                .font(ABSFont.button)
                .foregroundStyle(theme.accent)
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }

    private var list: some View {
        VStack(spacing: 0) {
            if player.currentChapter != nil {
                Button {
                    player.startSleepTimerAtEndOfChapter()
                    isPresented = false
                } label: {
                    row("End of current chapter", isOn: player.sleepTimerChapterEnd != nil)
                }
                Rectangle().fill(theme.border).frame(height: 1)
            }
            ForEach(Array(options.enumerated()), id: \.offset) { idx, opt in
                Button {
                    player.startSleepTimer(minutes: opt.minutes)
                    isPresented = false
                } label: {
                    row(opt.label, isOn: false)
                }
                if idx < options.count - 1 {
                    Rectangle().fill(theme.border).frame(height: 1)
                }
            }
            if player.sleepTimerDeadline != nil || player.sleepTimerChapterEnd != nil {
                Rectangle().fill(theme.border).frame(height: 1)
                Button {
                    player.cancelSleepTimer()
                    isPresented = false
                } label: {
                    row("Cancel Timer", isOn: true, destructive: true)
                }
            }
        }
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: ABSSpacing.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: ABSSpacing.cardRadius)
                .stroke(theme.border, lineWidth: 1)
        )
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    private func row(_ label: String, isOn: Bool, destructive: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(ABSFont.body)
                .foregroundStyle(destructive ? Color.red : theme.text)
            Spacer()
            if isOn {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.accent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }
}
