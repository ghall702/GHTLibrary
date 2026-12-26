import Foundation

struct Me: Codable, Equatable, Sendable {
    let id: String
    let email: String
    let fullName: String
    let role: String
    let isStudent: Bool
    let canSendBooks: Bool
    let canOpenBooksInApp: Bool

    enum CodingKeys: String, CodingKey {
        case id, email, role
        case fullName = "full_name"
        case isStudent = "is_student"
        case canSendBooks = "can_send_books"
        case canOpenBooksInApp = "can_open_books_in_app"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.flexibleString(.id)
        email = (try? c.decodeIfPresent(String.self, forKey: .email)) ?? ""
        fullName = (try? c.decodeIfPresent(String.self, forKey: .fullName)) ?? ""
        role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? ""
        isStudent = c.flexibleBool(.isStudent)
        canSendBooks = c.flexibleBool(.canSendBooks)
        canOpenBooksInApp = c.flexibleBool(.canOpenBooksInApp, default: true)
    }

    var displayName: String { fullName.isEmpty ? email : fullName }

    var firstName: String {
        fullName.split(separator: " ").first.map(String.init) ?? displayName
    }
}

enum BookFormat: String, Codable, Sendable {
    case pdf, epub, unknown

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self))?.lowercased() ?? ""
        self = BookFormat(rawValue: raw) ?? .unknown
    }

    var label: String {
        switch self {
        case .pdf: "PDF"
        case .epub: "EPUB"
        case .unknown: "Book"
        }
    }
}

struct Shelf: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let slug: String?
    let bookCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, slug
        case bookCount = "book_count"
    }

    init(id: String, name: String, slug: String? = nil, bookCount: Int? = nil) {
        self.id = id
        self.name = name
        self.slug = slug
        self.bookCount = bookCount
    }

    init(from decoder: Decoder) throws {
        if let s = try? decoder.singleValueContainer().decode(String.self) {
            self.init(id: s, name: s)
            return
        }
        let c = try decoder.container(keyedBy: AnyKey.self)
        let slug = c.flexibleStringIfPresent(AnyKey("slug"))
        let name = (try? c.decode(String.self, forKey: AnyKey("name")))
            ?? (try? c.decode(String.self, forKey: AnyKey("title")))
            ?? slug ?? "Shelf"
        let id = c.flexibleStringIfPresent(AnyKey("id")) ?? slug ?? name
        let count = c.flexibleIntIfPresent(AnyKey("book_count")) ?? c.flexibleIntIfPresent(AnyKey("books_count"))
        self.init(id: id, name: name, slug: slug, bookCount: count)
    }
}

struct Book: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let slug: String?
    let title: String
    let authors: [String]
    let summary: String?
    let format: BookFormat
    let coverThumbURL: URL?
    let pageCount: Int?
    let isbn: String?
    let createdAt: Date?
    let series: String?
    let shelves: [Shelf]
    let permalink: URL?
    /// How the pages are best laid out, as the library decided with Copilot. nil until it has.
    let pageLayout: PageLayout?

    enum CodingKeys: String, CodingKey {
        case id, slug, title, authors, summary, format, isbn, series, shelves, permalink
        case pageLayout = "page_layout"
        case coverThumbURL = "cover_thumb_url"
        case pageCount = "page_count"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.flexibleString(.id)
        slug = c.flexibleStringIfPresent(.slug)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "Untitled"
        if let list = try? c.decodeIfPresent([LenientName].self, forKey: .authors) {
            authors = list.map(\.value)
        } else if let single = try? c.decodeIfPresent(String.self, forKey: .authors) {
            authors = [single]
        } else {
            authors = []
        }
        summary = try? c.decodeIfPresent(String.self, forKey: .summary)
        format = (try? c.decodeIfPresent(BookFormat.self, forKey: .format)) ?? .unknown
        coverThumbURL = c.lenientURL(.coverThumbURL)
        pageCount = c.flexibleIntIfPresent(.pageCount)
        isbn = c.flexibleStringIfPresent(.isbn)
        createdAt = c.lenientDate(.createdAt)
        series = (try? c.decodeIfPresent(LenientName.self, forKey: .series))?.value
        shelves = (try? c.decodeIfPresent([Shelf].self, forKey: .shelves)) ?? []
        permalink = c.lenientURL(.permalink)
        pageLayout = (try? c.decodeIfPresent(String.self, forKey: .pageLayout)).flatMap(PageLayout.init(text:))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(slug, forKey: .slug)
        try c.encode(title, forKey: .title)
        try c.encode(authors, forKey: .authors)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encode(format.rawValue, forKey: .format)
        try c.encodeIfPresent(coverThumbURL?.absoluteString, forKey: .coverThumbURL)
        try c.encodeIfPresent(pageCount, forKey: .pageCount)
        try c.encodeIfPresent(isbn, forKey: .isbn)
        if let createdAt {
            try c.encode(ISO8601.string(from: createdAt, secondsFromGMT: 0), forKey: .createdAt)
        }
        try c.encodeIfPresent(series, forKey: .series)
        try c.encode(shelves, forKey: .shelves)
        try c.encodeIfPresent(permalink?.absoluteString, forKey: .permalink)
        try c.encodeIfPresent(pageLayout?.rawValue, forKey: .pageLayout)
    }

    var authorLine: String { authors.joined(separator: ", ") }

    var webURL: URL {
        permalink ?? AppConfig.siteURL.appendingPathComponent("books").appendingPathComponent(slug ?? id)
    }
}

struct BookPage: Decodable {
    let data: [Book]
    let total: Int?
    let limit: Int?
    let offset: Int?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        data = (try? c.decode([Book].self, forKey: AnyKey("data"))) ?? []
        total = c.flexibleIntIfPresent(AnyKey("total"))
        limit = c.flexibleIntIfPresent(AnyKey("limit"))
        offset = c.flexibleIntIfPresent(AnyKey("offset"))
    }
}

struct OfflineGrant: Decodable, Sendable {
    let key: String
    let algorithm: String?
    let keepUntil: Date

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        key = try c.decode(String.self, forKey: AnyKey("key"))
        algorithm = try? c.decodeIfPresent(String.self, forKey: AnyKey("algorithm"))
        keepUntil = c.lenientDate(AnyKey("keep_until")) ?? Date().addingTimeInterval(30 * 24 * 3600)
    }
}

/// Response of `POST /books/{id}/file`. `url` dies after five minutes and is
/// never stored or logged.
struct FileGrant: Decodable, Sendable {
    let bookID: String
    let url: URL
    let format: BookFormat
    let offline: OfflineGrant?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        bookID = c.flexibleStringIfPresent(AnyKey("book_id")) ?? ""
        guard let url = c.lenientURL(AnyKey("url")) else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "Missing url"))
        }
        self.url = url
        format = (try? c.decodeIfPresent(BookFormat.self, forKey: AnyKey("format"))) ?? .unknown
        offline = try? c.decodeIfPresent(OfflineGrant.self, forKey: AnyKey("offline"))
    }
}

struct CoverLink: Decodable {
    let url: URL

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        guard let url = c.lenientURL(AnyKey("url")) else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "Missing url"))
        }
        self.url = url
    }
}

struct InboxItem: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let body: String?
    var isRead: Bool
    let createdAt: Date?
    let shareID: String?
    let bookID: String?
    let slug: String?
    let bookTitle: String?
    let senderName: String?

    enum CodingKeys: String, CodingKey {
        case id, title, body, slug
        case isRead = "is_read"
        case createdAt = "created_at"
        case shareID = "share_id"
        case bookID = "book_id"
        case bookTitle = "book_title"
        case senderName = "sender_name"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.flexibleString(.id)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        body = try? c.decodeIfPresent(String.self, forKey: .body)
        isRead = c.flexibleBool(.isRead)
        createdAt = c.lenientDate(.createdAt)
        shareID = c.flexibleStringIfPresent(.shareID)
        bookID = c.flexibleStringIfPresent(.bookID)
        slug = c.flexibleStringIfPresent(.slug)
        bookTitle = try? c.decodeIfPresent(String.self, forKey: .bookTitle)
        senderName = try? c.decodeIfPresent(String.self, forKey: .senderName)
    }
}

struct Inbox: Decodable {
    let unread: Int
    let items: [InboxItem]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        items = (try? c.decode([InboxItem].self, forKey: AnyKey("items"))) ?? []
        unread = c.flexibleIntIfPresent(AnyKey("unread")) ?? items.filter { !$0.isRead }.count
    }
}

struct Recipient: Decodable, Identifiable, Hashable {
    let id: String
    let email: String
    let fullName: String
    let role: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        id = try c.flexibleString(AnyKey("id"))
        email = (try? c.decode(String.self, forKey: AnyKey("email"))) ?? ""
        fullName = (try? c.decode(String.self, forKey: AnyKey("full_name"))) ?? ""
        role = try? c.decodeIfPresent(String.self, forKey: AnyKey("role"))
    }

    var displayName: String { fullName.isEmpty ? email : fullName }
}

struct ShareRequest: Encodable {
    let book: String
    let recipients: [String]
    let note: String?
}

struct ShareResult: Decodable {
    let sent: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        if let n = c.flexibleIntIfPresent(AnyKey("sent")) {
            sent = n
        } else if let list = try? c.decode([AnyCodableIgnored].self, forKey: AnyKey("sent")) {
            sent = list.count
        } else {
            sent = 0
        }
    }
}

/// Decodes and discards any JSON value.
struct AnyCodableIgnored: Decodable {
    init(from decoder: Decoder) throws {}
}

struct ReadingEventsRequest: Encodable {
    struct Event: Encodable {
        let kind: String
        let page: Int?
        let total: Int?
        let at: String
    }

    let book: String
    let session: String
    let events: [Event]
}

struct EmptyBody: Encodable {}

struct EmptyResponse: Decodable {
    init(from decoder: Decoder) throws {}
}

/// `GET /api/app/v1` — tells the app where to sign in.
struct Discovery: Decodable, Sendable {
    let authorizationEndpoint: URL
    let tokenEndpoint: URL
    let registrationEndpoint: URL?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyKey.self)
        let c = (try? root.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey("oauth"))) ?? root
        guard let auth = c.lenientURL(AnyKey("authorization_endpoint")),
              let token = c.lenientURL(AnyKey("token_endpoint"))
        else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "Missing OAuth endpoints"))
        }
        authorizationEndpoint = auth
        tokenEndpoint = token
        registrationEndpoint = c.lenientURL(AnyKey("registration_endpoint"))
    }
}

struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        accessToken = try c.decode(String.self, forKey: AnyKey("access_token"))
        refreshToken = try? c.decodeIfPresent(String.self, forKey: AnyKey("refresh_token"))
        expiresIn = c.flexibleIntIfPresent(AnyKey("expires_in"))
    }
}

/// How a book's pages are best laid out: one at a time, in pairs from page 1, or in pairs from
/// page 2 with the cover on its own.
enum PageLayout: String, Sendable {
    case single
    case spreadFrom1 = "spread_from_1"
    case spreadFrom2 = "spread_from_2"

    init?(text: String) {
        switch text.lowercased().replacingOccurrences(of: "-", with: "_") {
        case "single", "single_page", "one": self = .single
        case "spread_from_1", "spread", "double", "double_from_1", "spread_1": self = .spreadFrom1
        case "spread_from_2", "spread_cover", "cover_alone", "double_from_2", "spread_2": self = .spreadFrom2
        default: return nil
        }
    }

    /// The reader's layout setting: 1 single, 2 two pages, 3 two pages with the cover alone.
    var spread: Int {
        switch self {
        case .single: 1
        case .spreadFrom1: 2
        case .spreadFrom2: 3
        }
    }
}

struct PageLayoutResponse: Decodable {
    let layout: PageLayout?

    enum CodingKeys: String, CodingKey { case pageLayout = "page_layout" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        layout = (try? c.decodeIfPresent(String.self, forKey: .pageLayout)).flatMap(PageLayout.init(text:))
    }
}
