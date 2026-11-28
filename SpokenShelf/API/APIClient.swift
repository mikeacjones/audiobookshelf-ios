import Foundation

struct APIClient: Sendable {
    let baseURL: URL
    let token: String?
    let session: URLSession
    let decoder: JSONDecoder
    let encoder: JSONEncoder
    /// The server's custom headers, added to every request. Never logged.
    var extraHeaders: [String: String] = [:]

    /// When set, supplies the bearer token for each request instead of the
    /// `token` snapshot. Access tokens expire (one hour by default on
    /// AudiobookShelf 2.26+), so long-lived clients must read the current one.
    var currentToken: (@Sendable () -> String?)?

    /// Called with the rejected token when the server answers 401. Returns a
    /// replacement token to retry the request with, or nil when the session
    /// can't be recovered.
    var authRecovery: (@Sendable (String?) async -> String?)?

    /// One session for every client. `AuthStore.client` builds a new
    /// `APIClient` per call, and a `URLSession` per client is never
    /// invalidated.
    private static let sharedSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    static func `default`(config: ServerConfig, token: String?) -> APIClient {
        let base = config.baseURL ?? URL(string: "https://invalid.local")!
        return APIClient(
            baseURL: base,
            token: token,
            session: sharedSession,
            decoder: JSONDecoder(),
            encoder: JSONEncoder(),
            extraHeaders: config.customHeaders
        )
    }

    /// The token requests are sent with right now.
    var bearerToken: String? {
        let value = currentToken?() ?? token
        return value?.isEmpty == false ? value : nil
    }

    func url(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        guard var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw APIError.invalidURL
        }
        let trimmed = path.hasPrefix("/") ? path : "/" + path
        comps.path = (comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).isEmpty
            ? trimmed
            : comps.path + trimmed
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw APIError.invalidURL }
        return url
    }

    private func request(_ method: String, path: String, query: [URLQueryItem], body: Data?, headers: [String: String] = [:]) throws -> URLRequest {
        let url = try url(path, query: query)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in extraHeaders {
            req.setValue(value, forHTTPHeaderField: name)
        }
        if body != nil {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        if let token = bearerToken {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (name, value) in headers {
            req.setValue(value, forHTTPHeaderField: name)
        }
        return req
    }

    private func perform(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.transport(underlying: error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.http(status: -1, message: "Invalid response")
        }
        return (data, http)
    }

    private func send<R: Decodable>(_ req: URLRequest, as: R.Type = R.self) async throws -> R {
        var (data, http) = try await perform(req)
        if http.statusCode == 401,
           let authRecovery,
           let sent = req.value(forHTTPHeaderField: "Authorization"),
           let fresh = await authRecovery(String(sent.dropFirst("Bearer ".count))),
           "Bearer \(fresh)" != sent {
            var retry = req
            retry.setValue("Bearer \(fresh)", forHTTPHeaderField: "Authorization")
            (data, http) = try await perform(retry)
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8)
            throw APIError.http(status: http.statusCode, message: message?.prefix(500).description)
        }
        do {
            if R.self == EmptyResponse.self {
                return EmptyResponse() as! R
            }
            return try decoder.decode(R.self, from: data)
        } catch {
            throw APIError.decoding(underlying: error)
        }
    }

    func get<R: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> R {
        let req = try request("GET", path: path, query: query, body: nil)
        return try await send(req)
    }

    func post<B: Encodable, R: Decodable>(_ path: String, body: B, query: [URLQueryItem] = [], headers: [String: String] = [:]) async throws -> R {
        let data = try encoder.encode(body)
        let req = try request("POST", path: path, query: query, body: data, headers: headers)
        return try await send(req)
    }

    func patch<B: Encodable, R: Decodable>(_ path: String, body: B, query: [URLQueryItem] = []) async throws -> R {
        let data = try encoder.encode(body)
        let req = try request("PATCH", path: path, query: query, body: data)
        return try await send(req)
    }

    func delete(_ path: String) async throws {
        let req = try request("DELETE", path: path, query: [], body: nil)
        _ = try await send(req) as EmptyResponse
    }

    func postVoid<B: Encodable>(_ path: String, body: B, query: [URLQueryItem] = []) async throws {
        let data = try encoder.encode(body)
        let req = try request("POST", path: path, query: query, body: data)
        _ = try await send(req) as EmptyResponse
    }
}

struct EmptyResponse: Decodable {}

struct EmptyBody: Encodable {}
