import Foundation

/// Fixed configuration for the George Hall Library app.
///
/// The app is a public OAuth client: it holds no server secret. The only
/// value set at development time is `clientID`, obtained once by running
/// `scripts/register-client.sh` and handed to George so the server can be
/// locked to this app.
enum AppConfig {
    static let siteURL = URL(string: "https://library.georgehalltuition.com")!
    static let apiBase = "https://library.georgehalltuition.com/api/app/v1"

    /// Returned by `POST {registration_endpoint}` (see scripts/register-client.sh).
    static let clientID = "3c4bc57d-caaa-4eb3-a59f-4c9bbd0883ba"

    static let redirectURI = "ghlibrary://oauth/callback"
    static let callbackScheme = "ghlibrary"
    static let scope = "openid email profile"

    static var bundleID: String { Bundle.main.bundleIdentifier ?? "com.georgehalltuition.library" }

    static let catalogPageSize = 200
    static let eventBatchSize = 200
    static let eventMaxAge: TimeInterval = 30 * 24 * 3600
    static let inboxPollInterval: TimeInterval = 180
    static let licenceRenewInterval: TimeInterval = 12 * 3600
    static let encryptionChunkSize = 1 << 20

    static var isClientConfigured: Bool { !clientID.hasPrefix("REPLACE_") }
}
