import Foundation
import Observation

struct ReadingProgress: Codable, Identifiable, Sendable {
    let bookID: String
    var title: String
    var authors: [String]
    var format: BookFormat
    var coverThumbURL: URL?
    var page: Int
    var total: Int
    var lastOpened: Date
    /// EPUB position: spine item and column within it.
    var epubSpine: Int?
    var epubColumn: Int?

    var id: String { bookID }

    var fraction: Double {
        total > 0 ? min(1, Double(page) / Double(total)) : 0
    }
}

/// Where each book was left, for "Continue reading". Encrypted per account.
@Observable
@MainActor
final class ProgressStore {
    private(set) var entries: [String: ReadingProgress] = [:]
    @ObservationIgnored private var userID: String?

    private var storeName: String? { userID.map { "progress.\($0)" } }

    func load(for userID: String) {
        self.userID = userID
        entries = storeName.flatMap { SecureStore.shared.load([String: ReadingProgress].self, name: $0) } ?? [:]
    }

    func reset() {
        if let name = storeName { SecureStore.shared.remove(name) }
        userID = nil
        entries = [:]
    }

    var recent: [ReadingProgress] {
        entries.values.sorted { $0.lastOpened > $1.lastOpened }
    }

    func update(_ progress: ReadingProgress) {
        entries[progress.bookID] = progress
        if let name = storeName { SecureStore.shared.save(entries, as: name) }
    }

    func remove(_ bookID: String) {
        entries[bookID] = nil
        if let name = storeName { SecureStore.shared.save(entries, as: name) }
    }
}
