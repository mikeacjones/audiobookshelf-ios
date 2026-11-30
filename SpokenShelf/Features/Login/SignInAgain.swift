import ShelfCore
import SwiftUI

/// Shown where the account is, when the server has ended its session:
/// what happened, in a line, and the way to sign in again. Not an alert
/// and not the sign-in screen: the library and downloads on this phone
/// are still there to be used.
struct SignInAgainNotice: View {
    @State private var isSigningIn = false

    var body: some View {
        Button { isSigningIn = true } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign In Again").font(.subheadline.weight(.semibold))
                    Text("The server signed this phone out. Downloads still play; nothing syncs until you sign in.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
            } icon: {
                Image(systemName: "person.crop.circle.badge.exclamationmark")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .accessibilityIdentifier("signInAgain.notice")
        .sheet(isPresented: $isSigningIn) { SignInAgainSheet().themed() }
    }
}

/// Signs in again to the same server as the same user. The account on
/// this phone (its library, downloads, places and unsent changes) is that
/// user's, so neither can be changed here; signing out is how to change
/// them.
struct SignInAgainSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var isSubmitting = false
    @State private var confirmSignOut = false

    var body: some View {
        let config = auth.serverStore.config
        NavigationStack {
            ThemedForm {
                Section {
                    LabeledContent("Server", value: config.primaryURL?.host() ?? config.url)
                    LabeledContent("User", value: config.username)
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit { Task { await signIn() } }
                        .accessibilityIdentifier("signInAgain.password")
                } footer: {
                    if let error = auth.lastError {
                        Text(error).foregroundStyle(.red)
                    }
                }
                Section {
                    Button("Use Single Sign-On") { Task { await signInWithSingleSignOn() } }
                        .disabled(isSubmitting)
                }
                Section {
                    Button("Sign Out", role: .destructive) { confirmSignOut = true }
                        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                            Button("Sign Out and Remove Downloads", role: .destructive) {
                                dismiss()
                                model.signOut()
                            }
                        } message: {
                            Text("This removes the library, downloads and anything not yet sent to the server from this phone.")
                        }
                }
            }
            .navigationTitle("Sign In Again")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sign In") { Task { await signIn() } }
                        .disabled(password.isEmpty || isSubmitting)
                        .accessibilityIdentifier("signInAgain.submit")
                }
            }
        }
    }

    private func signIn() async {
        guard !password.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        let config = auth.serverStore.config
        await auth.signIn(url: config.url, username: config.username, password: password)
        await finish()
    }

    private func signInWithSingleSignOn() async {
        isSubmitting = true
        defer { isSubmitting = false }
        let expected = auth.serverStore.config.username
        await auth.signInWithOpenID(url: auth.serverStore.config.url)
        // The provider decides who signs in. Someone else's session must
        // not be laid over this account's library and unsent changes.
        if !auth.sessionEnded, auth.serverStore.config.username.caseInsensitiveCompare(expected) != .orderedSame {
            model.showToast("That is a different user. Signed out.")
            dismiss()
            model.signOut()
            return
        }
        await finish()
    }

    private func finish() async {
        guard !auth.sessionEnded else { return }
        dismiss()
        // The same account, with a session again: pick up where it was.
        await model.didSignIn()
    }
}
