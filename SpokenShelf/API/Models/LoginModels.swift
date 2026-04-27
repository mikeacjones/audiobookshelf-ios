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
    let token: String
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
