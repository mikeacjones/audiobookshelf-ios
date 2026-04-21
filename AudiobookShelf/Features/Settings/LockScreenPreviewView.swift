import SwiftUI

struct LockScreenPreviewView: View {
    @Environment(ThemeManager.self) private var themeManager
    @Environment(SettingsStore.self) private var settings
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss

    @State private var scrubValue: Double = 0

    private var theme: Theme { themeManager.current }

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                backRow
                Spacer(minLength: 40)
                timeAndDate
                Spacer(minLength: 28)
                widget
                    .padding(.horizontal, 18)
                Spacer()
                statusBadge
                    .padding(.bottom, 28)
            }
        }
        .navigationBarBackButtonHidden(true)
        .onAppear {
            scrubValue = player.progress
        }
    }

    private var background: some View {
        ZStack {
            Color(hex: 0x0C0E16).ignoresSafeArea()
            if let url = player.coverURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                            .blur(radius: 80)
                            .opacity(0.6)
                    default: Color.clear
                    }
                }
                .ignoresSafeArea()
            } else {
                LinearGradient(
                    colors: [theme.accent.opacity(0.25), Color.clear],
                    startPoint: .top, endPoint: .center
                )
                .ignoresSafeArea()
            }
            Color.black.opacity(0.35).ignoresSafeArea()
        }
    }

    private var backRow: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: "chevron.left")
                    Text("Settings").font(ABSFont.listMeta)
                }
                .foregroundStyle(.white.opacity(0.85))
            }
            Spacer()
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
        .padding(.top, 16)
    }

    private var timeAndDate: some View {
        VStack(spacing: 4) {
            Text(Self.currentTimeString())
                .font(.system(size: 78, weight: .light, design: .default))
                .kerning(-4)
                .foregroundStyle(.white)
            Text(Self.currentDateString())
                .font(.system(size: 16))
                .foregroundStyle(.white.opacity(0.78))
        }
    }

    private var widget: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                CoverImage(
                    url: player.coverURL,
                    title: player.loadedItem?.title ?? "No Book",
                    cornerRadius: ABSSpacing.coverRadiusMedium
                )
                .frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.loadedItem?.title ?? "Nothing Playing")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(player.currentChapter?.title ?? player.loadedItem?.authorName ?? "—")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            if settings.disableScrubbing {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(height: 4)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.white).frame(width: 120 * player.progress, height: 4)
                    }
            } else {
                Slider(value: $scrubValue, in: 0...1)
                    .tint(.white)
            }

            HStack(spacing: 36) {
                Spacer()
                if !settings.disableSkipButtons {
                    Image(systemName: "gobackward.30")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                if !settings.disableSkipButtons {
                    Image(systemName: "goforward.30")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Spacer()
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22)
                .fill(Color(.sRGB, red: 0.11, green: 0.11, blue: 0.12, opacity: 0.82))
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 22))
        )
    }

    private var statusBadge: some View {
        HStack(spacing: 10) {
            dot(on: !settings.disableScrubbing, label: "Scrubbing")
            dot(on: !settings.disableSkipButtons, label: "Skip")
        }
        .font(.system(size: 11, weight: .semibold))
    }

    private func dot(on: Bool, label: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(on ? Color.green : Color.white.opacity(0.3))
                .frame(width: 6, height: 6)
            Text(label)
                .foregroundStyle(.white.opacity(0.75))
        }
    }

    private static func currentTimeString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm"
        return formatter.string(from: Date())
    }

    private static func currentDateString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, MMMM d"
        return formatter.string(from: Date())
    }
}
