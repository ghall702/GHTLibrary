import Foundation

/// Calls the library API with `Authorization: Bearer <access_token>`.
///
/// On a 401 it refreshes once and retries. If the session cannot be
/// recovered, or the account is disabled, it reports a fatal error so the app
/// signs out (and, for a disabled account, deletes offline books).
final class APIClient: @unchecked Sendable {
    let tokens: TokenManager
    private let lock = NSLock()
    private var fatalHandler: (@Sendable (APIError) -> Void)?

    init(tokens: TokenManager) {
        self.tokens = tokens
    }

    func setFatalHandler(_ handler: @escaping @Sendable (APIError) -> Void) {
        lock.lock(); defer { lock.unlock() }
        fatalHandler = handler
    }

    func reportFatal(_ error: APIError) {
        lock.lock()
        let handler = fatalHandler
        lock.unlock()
        handler?(error)
    }

    private func makeURL(_ path: String, query: [String: String?]) throws -> URL {
        guard var components = URLComponents(string: AppConfig.apiBase + "/" + path) else {
            throw APIError.invalidResponse
        }
        let pairs = query.compactMap { key, value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return "\(key.formEncoded)=\(value.formEncoded)"
        }
        if !pairs.isEmpty { components.percentEncodedQuery = pairs.sorted().joined(separator: "&") }
        guard let url = components.url else { throw APIError.invalidResponse }
        return url
    }

    func send<T: Decodable>(_ method: String, _ path: String, query: [String: String?] = [:],
                            body: (any Encodable)? = nil, as type: T.Type) async throws -> T {
        let data = try await sendRaw(method, path, query: query, body: body)
        do {
            return try JSONDecoder().decode(T.self, from: data.isEmpty ? Data("{}".utf8) : data)
        } catch {
            throw APIError.decoding
        }
    }

    @discardableResult
    func sendRaw(_ method: String, _ path: String, query: [String: String?] = [:],
                 body: (any Encodable)? = nil) async throws -> Data {
        var request = URLRequest(url: try makeURL(path, query: query))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if method != "GET" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(AnyEncodable(body ?? EmptyBody()))
        }

        do {
            var token = try await tokens.accessToken()
            var (data, response) = try await perform(request, token: token)
            // invalid_client: this build isn't approved; a new token won't help.
            if response.statusCode == 401, CopilotFailure.errorCode(in: data) == "invalid_client" {
                throw APIError.from(status: 401, data: data)
            }
            if response.statusCode == 401 {
                token = try await tokens.accessTokenAfterUnauthorized(failed: token)
                (data, response) = try await perform(request, token: token)
                if response.statusCode == 401 { throw APIError.unauthorized }
            }
            guard (200..<300).contains(response.statusCode) else {
                throw APIError.from(status: response.statusCode, data: data)
            }
            return data
        } catch let error as APIError {
            if error == .unauthorized || error.isAccountDisabled { reportFatal(error) }
            throw error
        }
    }

    private func perform(_ request: URLRequest, token: String) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await HTTP.data(for: request)
    }
}

// MARK: - Endpoints

extension APIClient {
    private static func segment(_ value: String) -> String { value.formEncoded }

    func me() async throws -> Me {
        try await send("GET", "me", as: LenientObject<Me>.self).value
    }

    func books(q: String? = nil, shelfID: String? = nil, createdSince: Date? = nil,
               limit: Int = AppConfig.catalogPageSize, offset: Int = 0) async throws -> BookPage {
        try await send("GET", "books", query: [
            "q": q,
            "shelf_id": shelfID,
            "created_since": createdSince.map { ISO8601.string(from: $0, secondsFromGMT: 0) },
            "limit": String(limit),
            "offset": String(offset),
        ], as: BookPage.self)
    }

    func book(_ idOrSlug: String) async throws -> Book {
        try await send("GET", "books/\(Self.segment(idOrSlug))", as: LenientObject<Book>.self).value
    }

    /// The best page layout for a book. The library works it out with Copilot the first time
    /// it is asked, then remembers it for everyone.
    func pageLayout(_ idOrSlug: String) async throws -> PageLayout? {
        try await send("POST", "books/\(Self.segment(idOrSlug))/layout", as: PageLayoutResponse.self).layout
    }

    func fileGrant(_ idOrSlug: String) async throws -> FileGrant {
        try await send("POST", "books/\(Self.segment(idOrSlug))/file", as: FileGrant.self)
    }

    func coverLink(_ idOrSlug: String) async throws -> CoverLink {
        try await send("POST", "books/\(Self.segment(idOrSlug))/cover", as: CoverLink.self)
    }

    func shelves() async throws -> [Shelf] {
        try await send("GET", "shelves", as: LenientList<Shelf>.self).items
    }

    func inbox() async throws -> Inbox {
        try await send("GET", "inbox", as: Inbox.self)
    }

    func markInboxRead(id: String?) async throws {
        struct Body: Encodable { let id: String? }
        try await sendRaw("POST", "inbox/read", body: Body(id: id))
    }

    func recipients(q: String) async throws -> [Recipient] {
        try await send("GET", "recipients", query: ["q": q], as: LenientList<Recipient>.self).items
    }

    func share(book: String, recipients: [String], note: String?) async throws -> Int {
        try await send("POST", "shares", body: ShareRequest(book: book, recipients: recipients, note: note),
                       as: ShareResult.self).sent
    }

    func sendReadingEvents(_ request: ReadingEventsRequest) async throws {
        try await sendRaw("POST", "reading-events", body: request)
    }
}

/// Fetches a short-lived file link into memory. The link is never stored or
/// logged, and no bearer token is sent to the file host.
enum BookDownloader {
    static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let (data, response) = try await HTTP.data(for: request)
        guard (200..<300).contains(response.statusCode), !data.isEmpty else {
            throw APIError.server(status: response.statusCode, code: "download_failed",
                                  message: "The book couldn't be downloaded. Please try again.")
        }
        return data
    }
}

/// Wraps any Encodable value so it can be passed to JSONEncoder.
private struct AnyEncodable: Encodable {
    let value: any Encodable

    init(_ value: any Encodable) {
        self.value = value
    }

    func encode(to encoder: Encoder) throws {
        try value.encode(to: encoder)
    }
}
