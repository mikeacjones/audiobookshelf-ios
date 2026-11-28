import Foundation
import Observation

/// Keeps the watch signed in to the account the phone is signed in to,
/// with a session of its own.
///
/// The watch cannot share the phone's tokens: the server replaces the
/// refresh token each time it is used, so two devices on one session would
/// keep signing each other out. Instead the phone says which account it is
/// on (`WatchAccountMarker`, in the context) and hands over the address,
/// user name and password on request (`WatchCredentials`, a live message),
/// and the watch signs in with `AuthStore` and keeps its own tokens in its
/// own Keychain. From then on it refreshes by itself, with or without the
/// phone.
@Observable
@MainActor
public final class WatchAccountSession {
    public enum Status: Equatable, Sendable {
        /// The phone has not said which account it is on, and the watch
        /// has no session of its own.
        case waitingForPhone
        case signedOut
        /// Credentials are needed and the phone cannot be reached to give
        /// them.
        case needsPhone
        case signingIn
        case signedIn(username: String)
        /// The phone is on a single sign-on account, which has no password
        /// to hand over.
        case singleSignOn
        case failed(String)
    }

    public private(set) var status: Status = .waitingForPhone

    @ObservationIgnored private let link: WatchSideLink
    @ObservationIgnored public let auth: AuthStore
    @ObservationIgnored private let defaults: UserDefaults
    /// The marker revision a credentials request is out for, so one is
    /// asked for at a time.
    @ObservationIgnored private var requestedRevision: String?
    @ObservationIgnored private var isSigningIn = false
    @ObservationIgnored private static let revisionKey = "watch.account.revision"

    public init(link: WatchSideLink, auth: AuthStore, defaults: UserDefaults = .standard) {
        self.link = link
        self.auth = auth
        self.defaults = defaults
        link.onAccountChange = { [weak self] in self?.reconcile() }
        link.onReachabilityChange = { [weak self] in self?.reconcile() }
        link.onCredentials = { [weak self] credentials in
            Task { await self?.signIn(with: credentials) }
        }
    }

    /// The revision of the phone's account the watch last signed in with.
    private var signedInRevision: String? {
        get { defaults.string(forKey: Self.revisionKey) }
        set { defaults.set(newValue, forKey: Self.revisionKey) }
    }

    private var isSignedIn: Bool {
        if case .signedIn = auth.state { return true }
        return false
    }

    private var username: String {
        if case .signedIn(let user) = auth.state { return user.username }
        return auth.serverStore.config.username
    }

    /// Restores the watch's own session, then squares it with what the
    /// phone says. Call once at launch.
    public func start() async {
        await auth.restore()
        reconcile()
    }

    /// Brings the watch's session in line with the phone's account.
    private func reconcile() {
        guard !isSigningIn else { return }
        guard let marker = link.account else {
            // The phone has not spoken. A session the watch already has
            // stays: the phone may simply be elsewhere.
            status = isSignedIn ? .signedIn(username: username) : .waitingForPhone
            return
        }
        switch marker.kind {
        case .signedOut:
            discardSession()
            status = .signedOut
        case .singleSignOn:
            // A session from an earlier password account is not this one.
            discardSession()
            status = .singleSignOn
        case .password:
            if isSignedIn, signedInRevision == marker.revision {
                status = .signedIn(username: username)
            } else if link.isPhoneReachable {
                status = .signingIn
                requestCredentials(for: marker.revision)
            } else {
                // The account changed, or was never set up here, and only
                // the phone has the password.
                status = .needsPhone
            }
        }
    }

    private func discardSession() {
        requestedRevision = nil
        guard isSignedIn || auth.hasStoredSession || signedInRevision != nil else { return }
        auth.signOut()
        signedInRevision = nil
    }

    private func requestCredentials(for revision: String) {
        guard requestedRevision != revision else { return }
        requestedRevision = revision
        Task {
            do {
                try await link.requestCredentials()
            } catch {
                // Out of reach after all: ask again when it is back.
                if requestedRevision == revision { requestedRevision = nil }
                reconcile()
            }
        }
    }

    private func signIn(with credentials: WatchCredentials) async {
        // Credentials for an account the phone has since left are stale.
        guard let marker = link.account, marker.kind == .password, marker.revision == credentials.revision else { return }
        if isSignedIn, signedInRevision == credentials.revision { return }
        guard !isSigningIn else { return }
        isSigningIn = true
        status = .signingIn
        auth.serverStore.setLocalURL(credentials.localURL)
        auth.serverStore.setCustomHeaders(credentials.customHeaders)
        await auth.signIn(url: credentials.serverURL, username: credentials.username, password: credentials.password)
        isSigningIn = false
        requestedRevision = nil
        if isSignedIn {
            signedInRevision = credentials.revision
        } else {
            status = .failed(auth.lastError ?? "Couldn't sign in")
            return
        }
        // The phone's account may have moved on while this was in flight.
        reconcile()
    }
}
