import Foundation

struct LoginRequest: Encodable {
    let username: String
    let password: String
}

struct LoginResponse: Decodable {
    let user: LoginUser
}

struct LoginUser: Decodable {
    let id: String
    let username: String
    let email: String?
    let type: String?
    /// Legacy non-expiring token. Deprecated in AudiobookShelf 2.26.0 and
    /// due to be removed, so it is only a fallback for older servers.
    let token: String?
    /// Short-lived JWT (AudiobookShelf 2.26+).
    let accessToken: String?
    /// Only present when the request carried `x-return-tokens: true`
    /// (login) or `x-refresh-token` (refresh).
    let refreshToken: String?

    var bearerToken: String? {
        if let accessToken, !accessToken.isEmpty { return accessToken }
        if let token, !token.isEmpty { return token }
        return nil
    }
}

struct AuthUser: Decodable, Equatable {
    let id: String
    let username: String
    let type: String?

    init(id: String, username: String, type: String?) {
        self.id = id
        self.username = username
        self.type = type
    }

    init(from login: LoginUser) {
        self.id = login.id
        self.username = login.username
        self.type = login.type
    }
}
