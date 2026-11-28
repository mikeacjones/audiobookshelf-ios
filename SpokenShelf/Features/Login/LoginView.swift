import SwiftUI
import AuthenticationServices

/// Sign-in, with the saved server address and user name prefilled. Offers
/// single sign-on when the server advertises OpenID, and the built-in
/// demo library.
struct LoginView: View {
    let onTryDemo: () -> Void

    @Environment(AuthStore.self) private var auth
    @State private var url = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isSubmitting = false
    @State private var offersSSO = false
    @FocusState private var focus: Field?

    enum Field { case url, username, password }

    private var canSubmit: Bool {
        !url.trimmingCharacters(in: .whitespaces).isEmpty && !username.trimmingCharacters(in: .whitespaces).isEmpty
            && !password.isEmpty && !isSubmitting
    }

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    TextField("audiobooks.example.com", text: $url)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .url)
                        .submitLabel(.next)
                        .onSubmit { focus = .username }
                        .accessibilityLabel("Server address")
                        .accessibilityIdentifier("login.url")
                } header: {
                    Text("Server")
                } footer: {
                    Text("Your AudiobookShelf server's address.")
                }
                Section("Account") {
                    TextField("User name", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                        .accessibilityIdentifier("login.username")
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(submit)
                        .accessibilityIdentifier("login.password")
                }
                if let error = auth.lastError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
                Section {
                    Button(action: submit) {
                        HStack {
                            Spacer()
                            if isSubmitting { ProgressView() } else { Text("Sign In").bold() }
                            Spacer()
                        }
                    }
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("login.submit")
                    if offersSSO {
                        Button("Sign In with SSO") { Task { await signInWithSSO() } }
                            .frame(maxWidth: .infinity)
                    }
                }
                Section {
                    Button("Try the Demo Library", action: onTryDemo)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("login.demo")
                } footer: {
                    Text("Public-domain audiobooks built into the app. No server needed.")
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("SpokenShelf")
            .onAppear {
                url = auth.serverStore.config.url
                username = auth.serverStore.config.username
                focus = url.isEmpty ? .url : (username.isEmpty ? .username : .password)
            }
            .task(id: url) { await checkSSO() }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        isSubmitting = true
        Task {
            await auth.signIn(url: url, username: username.trimmingCharacters(in: .whitespaces), password: password)
            isSubmitting = false
        }
    }

    private func checkSSO() async {
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        offersSSO = await auth.serverOffersOpenID(url: url)
    }

    private func signInWithSSO() async {
        isSubmitting = true
        defer { isSubmitting = false }
        await auth.signInWithOpenID(url: url)
    }
}
