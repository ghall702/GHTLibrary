import Foundation

// Plain Foundation types for Copilot. Everything in Copilot/Core is also built
// as the `CopilotCore` Swift package so it can be unit tested (see Package.swift).

/// Any JSON value (used for a sheet's structured `data`).
enum JSONValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value") }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case let .string(v): try c.encode(v)
        case let .number(v): try c.encode(v)
        case let .bool(v): try c.encode(v)
        case let .object(v): try c.encode(v)
        case let .array(v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    subscript(key: String) -> JSONValue? {
        if case let .object(dict) = self { return dict[key] }
        return nil
    }

    var string: String? {
        if case let .string(v) = self { return v }
        return nil
    }

    var array: [JSONValue] {
        if case let .array(v) = self { return v }
        return []
    }
}

/// A printable study sheet Copilot made for this person.
struct CopilotFile: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let bookID: String?
    let kind: String
    let label: String
    let title: String
    let filename: String
    let contentType: String?
    let url: URL
    let dataURL: URL?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, label, title, filename, url
        case bookID = "book_id"
        case contentType = "content_type"
        case dataURL = "data_url"
        case createdAt = "created_at"
    }

    init(id: String, bookID: String?, kind: String, label: String, title: String, filename: String,
         contentType: String?, url: URL, dataURL: URL?, createdAt: String?) {
        self.id = id
        self.bookID = bookID
        self.kind = kind
        self.label = label
        self.title = title
        self.filename = filename
        self.contentType = contentType
        self.url = url
        self.dataURL = dataURL
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        url = try c.decode(URL.self, forKey: .url)
        bookID = try? c.decodeIfPresent(String.self, forKey: .bookID)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
        let title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "Copilot sheet"
        self.title = title
        let name = (try? c.decodeIfPresent(String.self, forKey: .filename)) ?? ""
        filename = name.isEmpty ? title + ".pdf" : name
        contentType = try? c.decodeIfPresent(String.self, forKey: .contentType)
        dataURL = try? c.decodeIfPresent(URL.self, forKey: .dataURL)
        createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
    }
}

struct CopilotSuggestion: Codable, Hashable, Sendable, Identifiable {
    let kind: String
    let label: String
    let prompt: String

    var id: String { kind + "|" + label }
    var isMake: Bool { kind == "make" }

    /// The three "make" cards, built locally when the server's suggestions fail.
    static func fallback(bookTitle: String) -> [CopilotSuggestion] {
        [
            CopilotSuggestion(kind: "make", label: "Make me flashcards", prompt: "Make me flashcards for \(bookTitle)"),
            CopilotSuggestion(kind: "make", label: "Make me a summary sheet", prompt: "Make me a summary sheet for \(bookTitle)"),
            CopilotSuggestion(kind: "make", label: "Make me a recap quiz", prompt: "Make me a recap of \(bookTitle) so far"),
        ]
    }

    /// Make cards first (as the server sends them), then up to three ask cards.
    static func ordered(_ items: [CopilotSuggestion]) -> [CopilotSuggestion] {
        let make = items.filter(\.isMake)
        let ask = items.filter { !$0.isMake }.prefix(3)
        return make + ask
    }
}

struct CopilotLimits: Codable, Hashable, Sendable {
    var maxQuestionChars: Int?

    enum CodingKeys: String, CodingKey {
        case maxQuestionChars = "max_question_chars"
    }
}

struct CopilotSuggestionsResponse: Decodable, Sendable {
    let data: [CopilotSuggestion]
    let limits: CopilotLimits?

    init(from decoder: Decoder) throws {
        enum K: String, CodingKey { case data, limits }
        let c = try decoder.container(keyedBy: K.self)
        data = ((try? c.decodeIfPresent([LossyItem<CopilotSuggestion>].self, forKey: .data)) ?? nil)?
            .compactMap(\.value) ?? []
        limits = try? c.decodeIfPresent(CopilotLimits.self, forKey: .limits)
    }
}

struct CopilotMessage: Codable, Hashable, Sendable, Identifiable {
    let id: String
    let role: String
    let content: String
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, role, content
        case createdAt = "created_at"
    }

    var isUser: Bool { role == "user" }
    var date: Date? { createdAt.flatMap(CopilotDates.parse) }
}

struct CopilotMessagesResponse: Decodable, Sendable {
    let data: [CopilotMessage]

    init(from decoder: Decoder) throws {
        enum K: String, CodingKey { case data }
        let c = try decoder.container(keyedBy: K.self)
        data = ((try? c.decodeIfPresent([LossyItem<CopilotMessage>].self, forKey: .data)) ?? nil)?
            .compactMap(\.value) ?? []
    }
}

struct CopilotFilesResponse: Decodable, Sendable {
    let data: [CopilotFile]

    init(from decoder: Decoder) throws {
        enum K: String, CodingKey { case data }
        let c = try decoder.container(keyedBy: K.self)
        data = ((try? c.decodeIfPresent([LossyItem<CopilotFile>].self, forKey: .data)) ?? nil)?
            .compactMap(\.value) ?? []
    }
}

/// Decodes an array element, or nil if that element is malformed.
struct LossyItem<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// The body of `POST /books/{book}/copilot/ask`.
struct CopilotAskBody: Encodable, Sendable {
    var question: String
    var page: Int?
    var total: Int?
    var pageText: String?
    var pageImage: String?
    var since: String?
    var stream = true

    enum CodingKeys: String, CodingKey {
        case question, page, total, since, stream
        case pageText = "page_text"
        case pageImage = "page_image"
    }
}

enum CopilotDates {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// ISO-8601 with milliseconds and a time zone, e.g. 2026-12-25T18:00:00.000Z.
    static func string(from date: Date) -> String { withFraction.string(from: date) }

    static func parse(_ text: String) -> Date? {
        withFraction.date(from: text) ?? plain.date(from: text)
    }
}
