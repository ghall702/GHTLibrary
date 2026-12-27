import Foundation

/// Links from the library website's "Open in app": `ghlibrary://book/<slug>`.
///
/// Any app or website can send a link, so only the slug is ever used, and only when it is
/// plainly a slug. Everything else, the sign-in callback included, gives nil.
public enum BookLink {
    public static let maxSlugLength = 200

    public static func slug(from url: URL) -> String? {
        slug(from: url.absoluteString)
    }

    public static func slug(from text: String) -> String? {
        guard let parts = URLComponents(string: text),
              parts.scheme?.lowercased() == "ghlibrary",
              parts.host?.lowercased() == "book",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil
        else { return nil }

        // The encoded path, so "%2F" and other escapes are refused rather than decoded.
        var path = parts.percentEncodedPath
        guard path.hasPrefix("/") else { return nil }
        path.removeFirst()
        if path.hasSuffix("/") { path.removeLast() }
        guard isSlug(path) else { return nil }
        return path
    }

    /// Letters, digits, `.`, `_`, `~` and `-`; at least one letter or digit; 1–200 long.
    /// That also rules out `.` and `..`.
    public static func isSlug(_ text: String) -> Bool {
        guard !text.isEmpty, text.utf8.count <= maxSlugLength else { return false }
        var hasLetterOrDigit = false
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                hasLetterOrDigit = true
            case UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"), UInt8(ascii: "-"):
                break
            default:
                return false
            }
        }
        return hasLetterOrDigit
    }
}
