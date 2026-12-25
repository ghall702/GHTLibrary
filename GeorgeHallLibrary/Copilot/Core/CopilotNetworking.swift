import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What went wrong with a Copilot call, mapped from the error table in the
/// Copilot brief. `message` is the exact text to show.
enum CopilotFailure: Error, Equatable, Sendable {
    /// 429 / 502 `copilot_busy`: offer Try again.
    case busy
    /// 503 `copilot_unavailable`: no retry.
    case unavailable
    /// 401 `invalid_client`: this build isn't approved. Show the server's message.
    case invalidClient(String)
    /// 401 that a refresh couldn't fix: sign out.
    case unauthorized
    /// 403 `account_disabled`: handled like the rest of the app.
    case accountDisabled(String)
    /// 403 `forbidden`.
    case forbidden(String)
    /// 404 `not_found`: the book is gone or hidden.
    case bookNotFound
    /// 404 `file_not_found`: remove the sheet's card.
    case fileNotFound
    /// No connection.
    case offline
    /// The stream ended without `done`.
    case interrupted
    /// Anything else, including 400s.
    case general

    static let busyText = "Copilot is busy right now. Please try again in a moment."
    static let unavailableText = "Copilot isn't set up yet - ask the site owner to finish setup."
    static let generalText = "Copilot couldn't answer just now. Please try again."
    static let interruptedText = "Copilot lost connection. Please try again."
    static let fileGoneText = "That sheet isn't available any more."
    static let offlineText = "Copilot needs an internet connection. Your downloaded sheets are still here."

    var message: String {
        switch self {
        case .busy: Self.busyText
        case .unavailable: Self.unavailableText
        case let .invalidClient(text): text.isEmpty ? "This app is not approved to use the George Hall Library." : text
        case .unauthorized: "Your session has ended. Please sign in again."
        case let .accountDisabled(text), let .forbidden(text): text.isEmpty ? Self.generalText : text
        case .bookNotFound: "This book isn't available any more."
        case .fileNotFound: Self.fileGoneText
        case .offline: Self.offlineText
        case .interrupted: Self.interruptedText
        case .general: Self.generalText
        }
    }

    /// Whether to show a Try again button.
    var canRetry: Bool {
        switch self {
        case .busy, .interrupted, .general, .offline: true
        default: false
        }
    }

    static func from(status: Int, code: String?, message: String?) -> CopilotFailure {
        let code = code ?? ""
        let message = message ?? ""
        switch (status, code) {
        case (_, "copilot_busy"), (429, _), (502, _): return .busy
        case (_, "copilot_unavailable"), (503, _): return .unavailable
        case (_, "invalid_client"): return .invalidClient(message)
        case (_, "account_disabled"): return .accountDisabled(message)
        case (_, "file_not_found"): return .fileNotFound
        case (401, _): return .unauthorized
        case (403, _): return .forbidden(message)
        case (404, _): return .bookNotFound
        default: return .general
        }
    }

    /// Maps a JSON error body `{ "error", "message" }`.
    static func from(status: Int, body: Data) -> CopilotFailure {
        struct Body: Decodable {
            let error: String?
            let message: String?
        }
        let parsed = try? JSONDecoder().decode(Body.self, from: body)
        return from(status: status, code: parsed?.error, message: parsed?.message)
    }

    static func errorCode(in body: Data) -> String? {
        struct Body: Decodable { let error: String? }
        return (try? JSONDecoder().decode(Body.self, from: body))?.error
    }
}

/// Gives the current access token; given a token that just got a 401, it
/// refreshes once and returns a new one.
typealias CopilotTokenProvider = @Sendable (_ failedToken: String?) async throws -> String

/// Downloads a sheet's PDF with the person's bearer token. The URL carries no
/// token and is never handed to another app.
struct CopilotFileFetcher: Sendable {
    let session: URLSession
    let token: CopilotTokenProvider

    func fetchPDF(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/pdf", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        var current = try await token(nil)
        var (data, response) = try await perform(request, token: current)
        if response.statusCode == 401, CopilotFailure.errorCode(in: data) != "invalid_client" {
            current = try await token(current)
            (data, response) = try await perform(request, token: current)
        }
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 404 { throw CopilotFailure.fileNotFound }
            throw CopilotFailure.from(status: response.statusCode, body: data)
        }
        guard !data.isEmpty else { throw CopilotFailure.general }
        return data
    }

    private func perform(_ request: URLRequest, token: String) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            throw CopilotFailure.offline
        }
        guard let http = response as? HTTPURLResponse else { throw CopilotFailure.general }
        return (data, http)
    }
}
