import AppKit
import AuthenticationServices
import CryptoKit
import Foundation
import Security

enum PKCE {
    static func random(bytes count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes).base64URLEncoded
    }

    /// 64-character code verifier (RFC 7636 allows 43–128).
    static func makeVerifier() -> String { random(bytes: 48) }

    static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
    }
}

/// Reads `GET /api/app/v1` once per launch for the OAuth endpoints.
actor DiscoveryService {
    private var cached: Discovery?

    func discovery() async throws -> Discovery {
        if let cached { return cached }
        guard let url = URL(string: AppConfig.apiBase) else { throw APIError.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await HTTP.data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw APIError.from(status: response.statusCode, data: data)
        }
        guard let discovery = try? JSONDecoder().decode(Discovery.self, from: data) else {
            throw APIError.decoding
        }
        cached = discovery
        return discovery
    }
}

struct TokenSet: Codable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
}

enum OAuthClient {
    static func exchange(code: String, verifier: String, tokenEndpoint: URL) async throws -> TokenSet {
        try await post(tokenEndpoint, form: [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": AppConfig.redirectURI,
            "client_id": AppConfig.clientID,
            "code_verifier": verifier,
        ], previousRefreshToken: nil)
    }

    static func refresh(_ refreshToken: String, tokenEndpoint: URL) async throws -> TokenSet {
        try await post(tokenEndpoint, form: [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": AppConfig.clientID,
        ], previousRefreshToken: refreshToken)
    }

    private static func post(_ url: URL, form: [String: String], previousRefreshToken: String?) async throws -> TokenSet {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = form
            .map { "\($0.key.formEncoded)=\($0.value.formEncoded)" }
            .joined(separator: "&")
            .data(using: .utf8)

        let (data, response) = try await HTTP.data(for: request)
        switch response.statusCode {
        case 200..<300:
            guard let token = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
                throw APIError.decoding
            }
            return TokenSet(
                accessToken: token.accessToken,
                refreshToken: token.refreshToken ?? previousRefreshToken,
                expiresAt: Date().addingTimeInterval(TimeInterval(token.expiresIn ?? 3600)))
        case 400, 401, 403:
            // invalid_grant and friends: the refresh token is no good.
            let error = APIError.from(status: response.statusCode, data: data)
            if error.isAccountDisabled { throw error }
            throw APIError.unauthorized
        default:
            throw APIError.from(status: response.statusCode, data: data)
        }
    }
}

/// Holds the session tokens (Keychain only) and refreshes them.
actor TokenManager {
    private let discovery: DiscoveryService
    private var tokens: TokenSet?
    private var refreshTask: Task<TokenSet, Error>?
    private let account = "tokens"

    init(discovery: DiscoveryService) {
        self.discovery = discovery
    }

    func load() {
        guard let data = Keychain.tokens.get(account) else { return }
        tokens = try? JSONDecoder().decode(TokenSet.self, from: data)
    }

    var hasSession: Bool { tokens != nil }

    func store(_ set: TokenSet) throws {
        tokens = set
        try Keychain.tokens.set(JSONEncoder().encode(set), for: account)
    }

    func clear() {
        refreshTask?.cancel()
        refreshTask = nil
        tokens = nil
        Keychain.tokens.delete(account)
    }

    /// A token good for at least another minute, refreshing first if needed.
    func accessToken() async throws -> String {
        guard let current = tokens else { throw APIError.unauthorized }
        if current.expiresAt.timeIntervalSinceNow > 60 { return current.accessToken }
        return try await refresh().accessToken
    }

    /// Called after a 401. If another call already refreshed, use that token.
    func accessTokenAfterUnauthorized(failed: String) async throws -> String {
        if let current = tokens, current.accessToken != failed { return current.accessToken }
        return try await refresh().accessToken
    }

    private func refresh() async throws -> TokenSet {
        if let running = refreshTask { return try await running.value }
        guard let refreshToken = tokens?.refreshToken else { throw APIError.unauthorized }
        let discovery = self.discovery
        let task = Task<TokenSet, Error> {
            let endpoint = try await discovery.discovery().tokenEndpoint
            return try await OAuthClient.refresh(refreshToken, tokenEndpoint: endpoint)
        }
        refreshTask = task
        do {
            let fresh = try await task.value
            refreshTask = nil
            if tokens != nil { try store(fresh) }
            return fresh
        } catch {
            refreshTask = nil
            throw error
        }
    }
}

enum SignInError: LocalizedError {
    case cancelled
    case couldNotStart
    case stateMismatch
    case server(String)
    case notConfigured

    var errorDescription: String? {
        switch self {
        case .cancelled: nil
        case .couldNotStart: "The sign-in window couldn't be opened."
        case .stateMismatch: "Sign-in couldn't be verified. Please try again."
        case let .server(message): message
        case .notConfigured: "This copy of the app hasn't been set up with a client ID yet."
        }
    }
}

/// Runs the authorization-code + PKCE flow in an `ASWebAuthenticationSession`.
/// The app never sees a password.
@MainActor
final class SignInCoordinator: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func signIn(discovery: Discovery) async throws -> TokenSet {
        guard AppConfig.isClientConfigured else { throw SignInError.notConfigured }

        let verifier = PKCE.makeVerifier()
        let state = PKCE.random(bytes: 32)
        let params: [(String, String)] = [
            ("response_type", "code"),
            ("client_id", AppConfig.clientID),
            ("redirect_uri", AppConfig.redirectURI),
            ("scope", AppConfig.scope),
            ("state", state),
            ("code_challenge", PKCE.challenge(for: verifier)),
            ("code_challenge_method", "S256"),
        ]
        var components = URLComponents(url: discovery.authorizationEndpoint, resolvingAgainstBaseURL: false)
        let extra = params.map { "\($0.0.formEncoded)=\($0.1.formEncoded)" }.joined(separator: "&")
        if let existing = components?.percentEncodedQuery, !existing.isEmpty {
            components?.percentEncodedQuery = existing + "&" + extra
        } else {
            components?.percentEncodedQuery = extra
        }
        guard let authURL = components?.url else { throw SignInError.couldNotStart }

        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: authURL, callbackURLScheme: AppConfig.callbackScheme) { url, error in
                if let url {
                    continuation.resume(returning: url)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: SignInError.cancelled)
                } else {
                    continuation.resume(throwing: error ?? SignInError.cancelled)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() {
                self.session = nil
                continuation.resume(throwing: SignInError.couldNotStart)
            }
        }
        session = nil

        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        if let error = value("error") {
            if error == "access_denied" { throw SignInError.cancelled }
            throw SignInError.server(value("error_description") ?? "Sign-in was refused (\(error)).")
        }
        guard value("state") == state else { throw SignInError.stateMismatch }
        guard let code = value("code"), !code.isEmpty else { throw SignInError.server("No authorization code was returned.") }

        return try await OAuthClient.exchange(code: code, verifier: verifier, tokenEndpoint: discovery.tokenEndpoint)
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
        }
    }
}
