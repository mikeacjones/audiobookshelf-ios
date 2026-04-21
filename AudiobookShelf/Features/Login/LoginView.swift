import SwiftUI

struct LoginView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(ThemeManager.self) private var themeManager

    @State private var url: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var showPassword = false
    @State private var isSubmitting = false

    private var theme: Theme { themeManager.current }

    private var canSubmit: Bool {
        !url.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
            && !password.isEmpty
            && !isSubmitting
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AUDIOBOOKSHELF")
                        .font(ABSFont.sectionLabel)
                        .foregroundStyle(theme.accent)
                    Text("Sign In")
                        .font(ABSFont.pageTitle)
                        .foregroundStyle(theme.text)
                }
                .padding(.top, 48)

                VStack(spacing: 14) {
                    field(label: "Server URL", text: $url, placeholder: "audiobooks.example.com", keyboard: .URL)
                    field(label: "Username", text: $username, placeholder: "username", keyboard: .default)
                    passwordField
                }

                if let err = auth.lastError {
                    Text(err)
                        .font(ABSFont.listMeta)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button(action: submit) {
                    ZStack {
                        if isSubmitting {
                            ProgressView().tint(.white)
                        } else {
                            Text("Sign In")
                                .font(ABSFont.button)
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(canSubmit ? theme.accent : theme.accent.opacity(0.4))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .disabled(!canSubmit)

                Spacer(minLength: 40)
            }
            .padding(.horizontal, ABSSpacing.screenHorizontal)
        }
        .background(theme.bg)
    }

    private func field(label: String, text: Binding<String>, placeholder: String, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased())
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.textSecondary)
            TextField("", text: text, prompt: Text(placeholder).foregroundStyle(theme.textTertiary))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(keyboard)
                .font(ABSFont.body)
                .foregroundStyle(theme.text)
                .padding(14)
                .background(theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(theme.border, lineWidth: 1)
                )
        }
    }

    private var passwordField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PASSWORD")
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.textSecondary)
            HStack {
                Group {
                    if showPassword {
                        TextField("", text: $password, prompt: Text("••••••").foregroundStyle(theme.textTertiary))
                    } else {
                        SecureField("", text: $password, prompt: Text("••••••").foregroundStyle(theme.textTertiary))
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(ABSFont.body)
                .foregroundStyle(theme.text)

                Button { showPassword.toggle() } label: {
                    Image(systemName: showPassword ? "eye.slash" : "eye")
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .padding(14)
            .background(theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(theme.border, lineWidth: 1)
            )
        }
    }

    private func submit() {
        isSubmitting = true
        Task {
            await auth.signIn(url: url, username: username, password: password)
            isSubmitting = false
        }
    }
}
