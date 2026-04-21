import SwiftUI

/// Phase 0 placeholder home screen. Replaced in Phase 1 with the full Library design.
struct LibraryHomeView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(ThemeManager.self) private var themeManager

    private var theme: Theme { themeManager.current }

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Text("AUDIOBOOKSHELF")
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.accent)

            if case let .signedIn(user) = auth.state {
                Text("Signed in as \(user.username)")
                    .font(ABSFont.pageTitle)
                    .foregroundStyle(theme.text)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Text("Phase 0 placeholder — the full Library lands in Phase 1.")
                .font(ABSFont.listMeta)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Spacer()

            Button("Sign Out") {
                auth.signOut()
            }
            .font(ABSFont.button)
            .foregroundStyle(theme.accent)
            .padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bg)
    }
}
