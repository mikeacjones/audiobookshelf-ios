import Foundation

struct APIClient {
    let baseURL: URL
    let token: String?
    let session: URLSession
    let decoder: JSONDecoder
    let encoder: JSONEncoder

    static func `default`(config: ServerConfig, token: String?) -> APIClient {
        let base = config.baseURL ?? URL(string: "https://invalid.local")!
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.waitsForConnectivity = false
        return APIClient(
            baseURL: base,
            token: token,
            session: URLSession(configuration: cfg),
            decoder: decoder,
            encoder: encoder
        )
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

    private func request(_ method: String, path: String, query: [URLQueryItem], body: Data?) throws -> URLRequest {
        let url = try url(path, query: query)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    private func send<R: Decodable>(_ req: URLRequest, as: R.Type = R.self) async throws -> R {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.transport(underlying: error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.http(status: -1, message: "Invalid response")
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

    func post<B: Encodable, R: Decodable>(_ path: String, body: B, query: [URLQueryItem] = []) async throws -> R {
        let data = try encoder.encode(body)
        let req = try request("POST", path: path, query: query, body: data)
        return try await send(req)
    }

    func patch<B: Encodable, R: Decodable>(_ path: String, body: B, query: [URLQueryItem] = []) async throws -> R {
        let data = try encoder.encode(body)
        let req = try request("PATCH", path: path, query: query, body: data)
        return try await send(req)
    }

    func postVoid<B: Encodable>(_ path: String, body: B, query: [URLQueryItem] = []) async throws {
        let data = try encoder.encode(body)
        let req = try request("POST", path: path, query: query, body: data)
        _ = try await send(req) as EmptyResponse
    }
}

struct EmptyResponse: Decodable {}
