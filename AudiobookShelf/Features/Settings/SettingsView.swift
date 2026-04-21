import SwiftUI

struct SettingsView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(ThemeManager.self) private var themeManager
    @Environment(SettingsStore.self) private var settings
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss

    @State private var editField: EditField?

    private var theme: Theme { themeManager.current }

    enum EditField: String, Identifiable {
        case serverURL, username, password
        var id: String { rawValue }

        var label: String {
            switch self {
            case .serverURL: return "Server URL"
            case .username: return "Username"
            case .password: return "Password"
            }
        }
    }

    var body: some View {
        @Bindable var settings = settings
        ZStack {
            theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: ABSSpacing.sectionGap) {
                    header
                    lockScreenSection($settings)
                    playbackSection($settings)
                    offlineSection($settings)
                    appearanceSection
                    serverSection
                    signOutSection
                    Color.clear.frame(height: 40)
                }
                .padding(.top, 24)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(false)
        .toolbarBackground(theme.bg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .sheet(item: $editField) { field in
            EditFieldSheet(field: field)
                .presentationDetents([.fraction(0.35)])
                .presentationBackground(theme.card)
                .environment(auth)
                .environment(themeManager)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SETTINGS")
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.accent)
            Text("Preferences")
                .font(ABSFont.pageTitle)
                .foregroundStyle(theme.text)
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    @ViewBuilder
    private func lockScreenSection(_ settings: Bindable<SettingsStore>) -> some View {
        SettingsSection(label: "Lock Screen") {
            SettingsRow(
                title: "Disable Scrubbing",
                detail: "Prevents seeking from the lock screen"
            ) {
                Toggle("", isOn: settings.disableScrubbing)
                    .labelsHidden()
                    .tint(theme.accent)
            }
            SettingsRow(
                title: "Disable Skip Buttons",
                detail: "Hides ±30s buttons on lock screen"
            ) {
                Toggle("", isOn: settings.disableSkipButtons)
                    .labelsHidden()
                    .tint(theme.accent)
            }
            NavigationLink {
                LockScreenPreviewView()
            } label: {
                SettingsRow(title: "Preview Lock Screen", showsDivider: false) {
                    DisclosureIcon()
                }
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func playbackSection(_ settings: Bindable<SettingsStore>) -> some View {
        SettingsSection(label: "Playback") {
            SettingsRow(title: "Default Speed", axis: .vertical) {
                PillGroup(options: SettingsStore.speedOptions, selection: settings.defaultSpeed) { speed in
                    let trimmed = speed.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(speed))" : String(format: "%.2g", speed)
                    return "\(trimmed)×"
                }
            }
            SettingsRow(title: "Skip Interval", showsDivider: false, axis: .vertical) {
                PillGroup(options: SettingsStore.skipIntervalOptions, selection: settings.skipInterval) { "\($0)s" }
            }
        }
    }

    @ViewBuilder
    private func offlineSection(_ settings: Bindable<SettingsStore>) -> some View {
        SettingsSection(label: "Offline & Downloads") {
            SettingsRow(title: "Auto-Download on WiFi") {
                Toggle("", isOn: settings.autoDownload)
                    .labelsHidden()
                    .tint(theme.accent)
            }
            SettingsRow(title: "Download over Cellular", showsDivider: false) {
                Toggle("", isOn: settings.downloadCellular)
                    .labelsHidden()
                    .tint(theme.accent)
            }
        }
    }

    @ViewBuilder
    private var appearanceSection: some View {
        SettingsSection(label: "Appearance") {
            ForEach(Array(Theme.Kind.allCases.enumerated()), id: \.element) { index, kind in
                Button {
                    themeManager.kind = kind
                } label: {
                    SettingsRow(
                        title: Theme.of(kind).name,
                        showsDivider: index < Theme.Kind.allCases.count - 1
                    ) {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(Theme.of(kind).accent)
                                .frame(width: 18, height: 18)
                            if themeManager.kind == kind {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(theme.accent)
                            } else {
                                Spacer().frame(width: 14)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("theme-\(kind.rawValue)")
            }
        }
    }

    @ViewBuilder
    private var serverSection: some View {
        SettingsSection(label: "Server") {
            Button { editField = .serverURL } label: {
                SettingsRow(title: "Server URL", detail: auth.serverStore.config.url.isEmpty ? "Not configured" : auth.serverStore.config.url) {
                    DisclosureIcon()
                }
            }
            .buttonStyle(.plain)
            Button { editField = .username } label: {
                SettingsRow(title: "Username", detail: auth.serverStore.config.username.isEmpty ? "Not configured" : auth.serverStore.config.username) {
                    DisclosureIcon()
                }
            }
            .buttonStyle(.plain)
            Button { editField = .password } label: {
                SettingsRow(title: "Password", detail: "••••••", showsDivider: false) {
                    DisclosureIcon()
                }
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var signOutSection: some View {
        VStack(spacing: 0) {
            Button { auth.signOut() } label: {
                Text("Sign Out")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .background(theme.card)
            .clipShape(RoundedRectangle(cornerRadius: ABSSpacing.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: ABSSpacing.cardRadius)
                    .stroke(theme.border, lineWidth: 1)
            )
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }
}

private struct EditFieldSheet: View {
    let field: SettingsView.EditField
    @Environment(AuthStore.self) private var auth
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.dismiss) private var dismiss
    @State private var value: String = ""
    @State private var showPassword = false

    private var theme: Theme { themeManager.current }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Capsule()
                .fill(theme.border)
                .frame(width: 36, height: 5)
                .frame(maxWidth: .infinity)

            Text(field.label)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(theme.text)

            HStack {
                if field == .password && !showPassword {
                    SecureField("", text: $value, prompt: Text(placeholder).foregroundStyle(theme.textTertiary))
                } else {
                    TextField("", text: $value, prompt: Text(placeholder).foregroundStyle(theme.textTertiary))
                }
                if field == .password {
                    Button { showPassword.toggle() } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye")
                            .foregroundStyle(theme.textSecondary)
                    }
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(field == .serverURL ? .URL : .default)
            .padding(14)
            .background(theme.bg)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(theme.border, lineWidth: 1)
            )

            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Text("Cancel")
                        .font(ABSFont.button)
                        .foregroundStyle(theme.text)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(theme.pill)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                Button { save() } label: {
                    Text("Save")
                        .font(ABSFont.button)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(theme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .padding(20)
        .padding(.bottom, 20)
        .onAppear {
            switch field {
            case .serverURL: value = auth.serverStore.config.url
            case .username: value = auth.serverStore.config.username
            case .password: value = auth.serverStore.storedPassword() ?? ""
            }
        }
    }

    private var placeholder: String {
        switch field {
        case .serverURL: return "audiobooks.example.com"
        case .username: return "username"
        case .password: return "••••••"
        }
    }

    private func save() {
        let url: String
        let username: String
        let password: String
        switch field {
        case .serverURL:
            url = value
            username = auth.serverStore.config.username
            password = auth.serverStore.storedPassword() ?? ""
        case .username:
            url = auth.serverStore.config.url
            username = value
            password = auth.serverStore.storedPassword() ?? ""
        case .password:
            url = auth.serverStore.config.url
            username = auth.serverStore.config.username
            password = value
        }
        try? auth.serverStore.save(url: url, username: username, password: password)
        dismiss()
    }
}
