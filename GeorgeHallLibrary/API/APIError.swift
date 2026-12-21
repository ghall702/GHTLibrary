import Foundation

enum APIError: Error, LocalizedError, Equatable {
    /// No connection, or the server could not be reached.
    case offline
    /// The session is gone (401 after a refresh, or the refresh was refused).
    case unauthorized
    /// `{ "error": code, "message": text }` from the server.
    case server(status: Int, code: String, message: String)
    case invalidResponse
    case decoding

    var errorDescription: String? {
        switch self {
        case .offline:
            "You're offline. Connect to the internet and try again."
        case .unauthorized:
            "Your session has ended. Please sign in again."
        case let .server(_, _, message):
            message.isEmpty ? "The library couldn't complete that request." : message
        case .invalidResponse, .decoding:
            "The library sent a response this app didn't understand."
        }
    }

    var status: Int? {
        if case let .server(status, _, _) = self { return status }
        return nil
    }

    var isAccountDisabled: Bool {
        if case let .server(403, code, _) = self { return code == "account_disabled" }
        return false
    }

    /// A 403 or 404 for a specific book: access to it has gone.
    var meansBookAccessLost: Bool {
        guard let status else { return false }
        return status == 403 || status == 404
    }

    static func from(status: Int, data: Data) -> APIError {
        struct Body: Decodable {
            let error: String?
            let message: String?
        }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        return .server(status: status, code: body?.error ?? "http_\(status)", message: body?.message ?? "")
    }

    static func isConnectivity(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
             .timedOut, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed, .secureConnectionFailed:
            return true
        default:
            return false
        }
    }
}

enum HTTP {
    /// Ephemeral, no disk cache, no cookies, no credential storage.
    /// Used for API calls and for book bytes, which stay in memory.
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 15 * 60
        return URLSession(configuration: config)
    }()

    static func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
            return (data, http)
        } catch let error as APIError {
            throw error
        } catch {
            if APIError.isConnectivity(error) { throw APIError.offline }
            throw error
        }
    }
}
