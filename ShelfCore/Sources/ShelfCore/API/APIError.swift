import Foundation

public enum APIError: Error, LocalizedError {
    case missingBaseURL
    case invalidURL
    case http(status: Int, message: String?)
    case decoding(underlying: Error)
    case transport(underlying: Error)

    public var errorDescription: String? {
        switch self {
        case .missingBaseURL:
            return "Server URL is not configured"
        case .invalidURL:
            return "The request URL could not be built"
        case .http(let status, let message):
            return message ?? "Server returned HTTP \(status)"
        case .decoding(let underlying):
            return "Could not read server response: \(underlying.localizedDescription)"
        case .transport(let underlying):
            return underlying.localizedDescription
        }
    }
}
