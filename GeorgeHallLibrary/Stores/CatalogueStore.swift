import Foundation
import Observation

/// The books and shelves the signed-in person may see, exactly as the API
/// returns them. Cached encrypted per account and wiped on sign-out.
@Observable
@MainActor
final class CatalogueStore {
    private(set) var books: [Book] = []
    private(set) var shelves: [Shelf] = []
    private(set) var isSyncing = false
    private(set) var lastSynced: Date?
    var lastError: String?

    @ObservationIgnored private var byID: [String: Book] = [:]
    @ObservationIgnored private var bySlug: [String: Book] = [:]
    @ObservationIgnored private var userID: String?
    @ObservationIgnored private let api: APIClient

    private struct Snapshot: Codable {
        let books: [Book]
        let shelves: [Shelf]
        let syncedAt: Date?
    }

    init(api: APIClient) {
        self.api = api
    }

    private var storeName: String? { userID.map { "catalogue.\($0)" } }

    func load(for userID: String) {
        self.userID = userID
        if let name = storeName, let snapshot = SecureStore.shared.load(Snapshot.self, name: name) {
            apply(books: snapshot.books, shelves: snapshot.shelves)
            lastSynced = snapshot.syncedAt
        } else {
            apply(books: [], shelves: [])
        }
    }

    func reset() {
        if let name = storeName { SecureStore.shared.remove(name) }
        userID = nil
        apply(books: [], shelves: [])
        lastSynced = nil
        lastError = nil
    }

    private func apply(books: [Book], shelves: [Shelf]) {
        self.books = books
        self.shelves = shelves
        byID = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        bySlug = Dictionary(books.compactMap { book in book.slug.map { ($0, book) } }, uniquingKeysWith: { first, _ in first })
    }

    func book(_ idOrSlug: String) -> Book? {
        byID[idOrSlug] ?? bySlug[idOrSlug]
    }

    /// Adds or replaces a single book fetched outside a full sync.
    func upsert(_ book: Book) {
        var list = books
        if let i = list.firstIndex(where: { $0.id == book.id }) {
            list[i] = book
        } else {
            list.append(book)
        }
        apply(books: list, shelves: shelves)
    }

    /// Pages through `GET /books`, 200 at a time.
    func sync() async {
        guard !isSyncing, let owner = userID else { return }
        isSyncing = true
        defer { isSyncing = false }

        var all: [Book] = []
        var offset = 0
        do {
            while true {
                let page = try await api.books(limit: AppConfig.catalogPageSize, offset: offset)
                all.append(contentsOf: page.data)
                offset += page.data.count
                if page.data.isEmpty { break }
                if let total = page.total, offset >= total { break }
                if page.total == nil && page.data.count < AppConfig.catalogPageSize { break }
            }
            var fetchedShelves = shelves
            if let list = try? await api.shelves() { fetchedShelves = list }

            guard userID == owner else { return } // signed out mid-sync
            apply(books: all, shelves: fetchedShelves)
            lastSynced = Date()
            lastError = nil
            if let name = storeName {
                SecureStore.shared.save(Snapshot(books: all, shelves: fetchedShelves, syncedAt: lastSynced), as: name)
            }
        } catch APIError.offline {
            // Keep the cached catalogue.
        } catch {
            if userID == owner { lastError = error.localizedDescription }
        }
    }

    func books(onShelf shelf: Shelf) -> [Book] {
        books.filter { book in
            book.shelves.contains { ref in
                ref.id == shelf.id || (ref.slug != nil && ref.slug == shelf.slug) || ref.name == shelf.name
            }
        }
    }

    static func filter(_ books: [Book], query: String) -> [Book] {
        let terms = query.lowercased().split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return books }
        return books.filter { book in
            let haystack = ([book.title, book.series ?? "", book.isbn ?? ""] + book.authors).joined(separator: " ").lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }
}
