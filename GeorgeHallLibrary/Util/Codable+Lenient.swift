import Foundation

/// A coding key built from any string, for tolerant decoding.
struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { self.stringValue = String(intValue); self.intValue = intValue }
}

extension KeyedDecodingContainer {
    /// A string that the server may send as a string or a number.
    func flexibleString(_ key: Key) throws -> String {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let i = try? decode(Int.self, forKey: key) { return String(i) }
        throw DecodingError.typeMismatch(
            String.self,
            .init(codingPath: codingPath + [key], debugDescription: "Expected a string or number"))
    }

    func flexibleStringIfPresent(_ key: Key) -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s }
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return String(i) }
        return nil
    }

    func flexibleIntIfPresent(_ key: Key) -> Int? {
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return i }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return Int(d) }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Int(s) }
        return nil
    }

    func flexibleBool(_ key: Key, default fallback: Bool = false) -> Bool {
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b }
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return i != 0 }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return ["true", "1", "yes"].contains(s.lowercased()) }
        return fallback
    }

    func lenientURL(_ key: Key) -> URL? {
        guard let s = try? decodeIfPresent(String.self, forKey: key), !s.isEmpty else { return nil }
        return URL(string: s)
    }

    func lenientDate(_ key: Key) -> Date? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return ISO8601.date(from: s) }
        if let d = try? decodeIfPresent(Date.self, forKey: key) { return d }
        return nil
    }
}

/// A value the server may send as a plain string or as an object with a name.
struct LenientName: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        if let s = try? decoder.singleValueContainer().decode(String.self) {
            value = s
            return
        }
        let c = try decoder.container(keyedBy: AnyKey.self)
        for k in ["name", "full_name", "title", "label"] {
            if let s = try? c.decode(String.self, forKey: AnyKey(k)) {
                value = s
                return
            }
        }
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "No name"))
    }
}

/// A list the server may send bare or wrapped in `{ "data": [...] }`.
struct LenientList<T: Decodable>: Decodable {
    let items: [T]

    init(from decoder: Decoder) throws {
        if let list = try? decoder.singleValueContainer().decode([T].self) {
            items = list
            return
        }
        let c = try decoder.container(keyedBy: AnyKey.self)
        for k in ["data", "items", "results", "shelves", "recipients"] {
            if let list = try? c.decode([T].self, forKey: AnyKey(k)) {
                items = list
                return
            }
        }
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Expected a list"))
    }
}

/// A single object the server may send bare or wrapped in `{ "data": {...} }`.
struct LenientObject<T: Decodable>: Decodable {
    let value: T

    init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: AnyKey.self)
        if let c, let wrapped = try? c.decode(T.self, forKey: AnyKey("data")) {
            value = wrapped
            return
        }
        value = try T(from: decoder)
    }
}

enum ISO8601 {
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let lock = NSLock()

    static func date(from string: String) -> Date? {
        lock.lock(); defer { lock.unlock() }
        return fractional.date(from: string) ?? plain.date(from: string)
    }

    /// An ISO-8601 time with fractional seconds and the given time-zone offset,
    /// e.g. `2026-12-21T14:03:22.118+00:00`.
    static func string(from date: Date, secondsFromGMT: Int) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(secondsFromGMT: secondsFromGMT) ?? .current
        return f.string(from: date)
    }
}

extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Accepts standard or URL-safe base64, with or without padding.
    init?(lenientBase64 string: String) {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s.append("=") }
        self.init(base64Encoded: s)
    }
}

extension String {
    /// Percent-encodes for a form body or a query value (RFC 3986 unreserved set only).
    var formEncoded: String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
}

extension Int64 {
    var byteString: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}
