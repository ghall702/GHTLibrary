import Foundation

/// Copilot calls, all to the library API with the person's normal access
/// token. The app never talks to any other service for Copilot, and no
/// conversation text is logged or cached.
@MainActor
final class CopilotService {
    let api: APIClient

    init(api: APIClient) {
        self.api = api
    }

    nonisolated private static func path(_ bookID: String, _ rest: String) -> String {
        "books/\(bookID.formEncoded)/copilot/\(rest)"
    }

    func suggestions(bookID: String, pageText: String?) async throws -> CopilotSuggestionsResponse {
        struct Body: Encodable {
            let pageText: String?
            enum CodingKeys: String, CodingKey { case pageText = "page_text" }
        }
        return try await wrap {
            try await api.send("POST", Self.path(bookID, "suggestions"),
                               body: Body(pageText: pageText.map { CopilotText.capped($0, 4000) }),
                               as: CopilotSuggestionsResponse.self)
        }
    }

    func messages(bookID: String) async throws -> [CopilotMessage] {
        try await wrap {
            try await api.send("GET", Self.path(bookID, "messages"), query: ["limit": "200"],
                               as: CopilotMessagesResponse.self).data
        }
    }

    func files(bookID: String) async throws -> [CopilotFile] {
        try await wrap {
            try await api.send("GET", Self.path(bookID, "files"), as: CopilotFilesResponse.self).data
        }
    }

    func downloadPDF(_ file: CopilotFile) async throws -> Data {
        // Only ever the library's own file route, with the bearer token.
        guard file.url.host == URL(string: AppConfig.apiBase)?.host else { throw CopilotFailure.fileNotFound }
        let tokens = api.tokens
        let fetcher = CopilotFileFetcher(session: HTTP.session) { failed in
            if let failed { return try await tokens.accessTokenAfterUnauthorized(failed: failed) }
            return try await tokens.accessToken()
        }
        do {
            return try await fetcher.fetchPDF(file.url)
        } catch let failure as CopilotFailure {
            report(failure)
            throw failure
        } catch let error as APIError {
            throw map(error)
        }
    }

    /// Streams an answer. Cancelling the task that iterates the stream
    /// cancels the HTTP request.
    func ask(bookID: String, body: CopilotAskBody) -> AsyncThrowingStream<CopilotStreamEvent, Error> {
        let api = self.api
        let url = URL(string: AppConfig.apiBase + "/" + Self.path(bookID, "ask"))!
        return AsyncThrowingStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                do {
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("application/x-ndjson", forHTTPHeaderField: "Accept")
                    request.timeoutInterval = 120
                    request.httpBody = try JSONEncoder().encode(body)

                    var token = try await api.tokens.accessToken()
                    var (bytes, response) = try await Self.open(request, token: token)
                    if response.statusCode == 401 {
                        let errorBody = try await Self.collect(bytes)
                        guard CopilotFailure.errorCode(in: errorBody) != "invalid_client" else {
                            throw CopilotFailure.from(status: 401, body: errorBody)
                        }
                        token = try await api.tokens.accessTokenAfterUnauthorized(failed: token)
                        (bytes, response) = try await Self.open(request, token: token)
                    }
                    guard (200..<300).contains(response.statusCode) else {
                        let errorBody = try await Self.collect(bytes)
                        throw CopilotFailure.from(status: response.statusCode, body: errorBody)
                    }

                    var parser = NDJSONStreamParser()
                    var line = Data()
                    var finished = false
                    for try await byte in bytes {
                        line.append(byte)
                        guard byte == 0x0A else { continue }
                        for event in parser.append(line) {
                            continuation.yield(event)
                            if event == .done { finished = true }
                            if case .error = event { finished = true }
                        }
                        line.removeAll(keepingCapacity: true)
                    }
                    for event in parser.append(line) + parser.finish() {
                        continuation.yield(event)
                        if event == .done { finished = true }
                        if case .error = event { finished = true }
                    }
                    if !finished { throw CopilotFailure.interrupted }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch let failure as CopilotFailure {
                    await MainActor.run { CopilotService.reportFatal(failure, api: api) }
                    continuation.finish(throwing: failure)
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish(throwing: CancellationError())
                } catch let error as URLError {
                    continuation.finish(throwing: APIError.isConnectivity(error) ? CopilotFailure.offline
                                                                                 : CopilotFailure.interrupted)
                } catch let error as APIError {
                    if error == .unauthorized { api.reportFatal(.unauthorized) }
                    continuation.finish(throwing: error == .offline ? CopilotFailure.offline : CopilotFailure.from(
                        status: error.status ?? 0, code: nil, message: nil))
                } catch {
                    continuation.finish(throwing: CopilotFailure.general)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// No disk cache, nothing logged; long enough for a slow first answer.
    nonisolated private static let streamSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 300
        return URLSession(configuration: config)
    }()

    nonisolated private static func open(_ request: URLRequest, token: String) async throws
        -> (URLSession.AsyncBytes, HTTPURLResponse) {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (bytes, response) = try await streamSession.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw CopilotFailure.general }
        return (bytes, http)
    }

    nonisolated private static func collect(_ bytes: URLSession.AsyncBytes) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > 64_000 { break }
        }
        return data
    }

    // MARK: Errors

    private func wrap<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as APIError {
            throw map(error)
        }
    }

    private func map(_ error: APIError) -> CopilotFailure {
        switch error {
        case .offline: .offline
        case .unauthorized: .unauthorized
        case let .server(status, code, message): CopilotFailure.from(status: status, code: code, message: message)
        case .invalidResponse, .decoding: .general
        }
    }

    private func report(_ failure: CopilotFailure) {
        Self.reportFatal(failure, api: api)
    }

    /// Disabled accounts and dead sessions are handled like the rest of the app.
    static func reportFatal(_ failure: CopilotFailure, api: APIClient) {
        switch failure {
        case let .accountDisabled(message):
            api.reportFatal(.server(status: 403, code: "account_disabled", message: message))
        case .unauthorized:
            api.reportFatal(.unauthorized)
        default:
            break
        }
    }
}
