import CryptoKit
import Foundation
import Observation

struct OfflineEntry: Codable, Identifiable, Sendable {
    let bookID: String
    let ownerUserID: String
    var fileName: String
    var title: String
    var authors: [String]
    var format: BookFormat
    var coverThumbURL: URL?
    var keepUntil: Date
    var lastRenewed: Date
    var downloadedAt: Date
    var byteCount: Int64

    var id: String { bookID }
}

enum OfflineError: LocalizedError {
    case notAllowed
    case missing
    case damaged

    var errorDescription: String? {
        switch self {
        case .notAllowed: "This book can't be kept on this Mac."
        case .missing: "This book isn't kept on this Mac. Connect to the internet to read it."
        case .damaged: "The copy on this Mac couldn't be opened. It has been removed; connect to the internet to read it."
        }
    }
}

/// Books kept on this Mac for offline reading.
///
/// Rules (from the brief):
/// - Bytes are fetched into memory, sealed with AES-GCM using the per-person,
///   per-book `offline.key`, and only ciphertext is written, as
///   `books.noindex/<random uuid>.ghl`.
/// - Keys live only in the Keychain (this device only).
/// - The index (ids, titles, licence dates) is itself encrypted.
/// - A copy is deleted with its key past `keep_until`, on sign-out, when a
///   different account signs in, or on a 403/404 for that book.
@Observable
@MainActor
final class OfflineLibrary {
    private(set) var entries: [String: OfflineEntry] = [:]
    private(set) var inProgress: Set<String> = []
    var lastError: String?

    @ObservationIgnored private var ownerUserID: String?
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private var renewing = false

    private static let indexName = "offline-index"

    private struct Index: Codable {
        var ownerUserID: String?
        var entries: [String: OfflineEntry]
    }

    init(api: APIClient) {
        self.api = api
    }

    // MARK: Lifecycle

    /// Loads the index for this person. Anything belonging to someone else is wiped.
    func load(owner userID: String) {
        let index = SecureStore.shared.load(Index.self, name: Self.indexName)
        if let index, let previous = index.ownerUserID, previous != userID {
            wipeAll()
        } else {
            entries = index?.entries ?? [:]
        }
        ownerUserID = userID
        entries = entries.filter { $0.value.ownerUserID == userID }
        removeOrphanFiles()
        purgeExpired()
        save()
    }

    /// Deletes every offline book, every book key and the index.
    func wipeAll() {
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: AppPaths.books, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "ghl" {
                try? fm.removeItem(at: file)
            }
        }
        Keychain.bookKeys.deleteAll()
        SecureStore.shared.remove(Self.indexName)
        entries = [:]
        inProgress = []
        ownerUserID = nil
    }

    private func save() {
        SecureStore.shared.save(Index(ownerUserID: ownerUserID, entries: entries), as: Self.indexName)
    }

    private func removeOrphanFiles() {
        let known = Set(entries.values.map(\.fileName))
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: AppPaths.books, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "ghl" && !known.contains(file.lastPathComponent) {
            try? fm.removeItem(at: file)
        }
    }

    // MARK: Queries

    func isKept(_ bookID: String) -> Bool { entries[bookID] != nil }

    var totalBytes: Int64 { entries.values.reduce(0) { $0 + $1.byteCount } }

    var sortedEntries: [OfflineEntry] {
        entries.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private func keyAccount(_ bookID: String) -> String {
        "\(ownerUserID ?? "-"):\(bookID)"
    }

    private func fileURL(_ entry: OfflineEntry) -> URL {
        AppPaths.books.appendingPathComponent(entry.fileName)
    }

    // MARK: Keep / remove

    func keep(_ book: Book) async {
        guard ownerUserID != nil, !inProgress.contains(book.id) else { return }
        inProgress.insert(book.id)
        defer { inProgress.remove(book.id) }
        do {
            let grant = try await api.fileGrant(book.id)
            let data = try await BookDownloader.fetch(grant.url)
            try await store(book: book, grant: grant, plain: data)
            lastError = nil
        } catch let error as APIError where error.meansBookAccessLost {
            remove(book.id)
            lastError = error.localizedDescription
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Seals `plain` and writes it. Also used to re-seal a copy when the
    /// server hands out a new key.
    private func store(book: Book?, grant: FileGrant, plain: Data, existing: OfflineEntry? = nil) async throws {
        guard let owner = ownerUserID else { return }
        guard let offline = grant.offline,
              let keyData = Data(lenientBase64: offline.key), keyData.count == 32
        else { throw OfflineError.notAllowed }

        let bookID = book?.id ?? existing?.bookID ?? grant.bookID
        let fileName = UUID().uuidString.lowercased() + ".ghl"
        let destination = AppPaths.books.appendingPathComponent(fileName)
        let key = SymmetricKey(data: keyData)

        let size: Int64 = try await Task.detached(priority: .userInitiated) {
            let sealed = try BookCipher.encrypt(plain, key: key)
            try sealed.write(to: destination, options: [.atomic])
            return Int64(sealed.count)
        }.value

        // Signed out (or switched account) while we were working: discard.
        guard ownerUserID == owner else {
            try? FileManager.default.removeItem(at: destination)
            return
        }

        try Keychain.bookKeys.set(keyData, for: keyAccount(bookID))
        if let old = entries[bookID], old.fileName != fileName {
            try? FileManager.default.removeItem(at: fileURL(old))
        }
        entries[bookID] = OfflineEntry(
            bookID: bookID,
            ownerUserID: owner,
            fileName: fileName,
            title: book?.title ?? existing?.title ?? "Book",
            authors: book?.authors ?? existing?.authors ?? [],
            format: grant.format != .unknown ? grant.format : (book?.format ?? existing?.format ?? .unknown),
            coverThumbURL: book?.coverThumbURL ?? existing?.coverThumbURL,
            keepUntil: offline.keepUntil,
            lastRenewed: Date(),
            downloadedAt: Date(),
            byteCount: size)
        save()
    }

    func remove(_ bookID: String) {
        guard let entry = entries[bookID] else { return }
        try? FileManager.default.removeItem(at: fileURL(entry))
        Keychain.bookKeys.delete(keyAccount(bookID))
        entries[bookID] = nil
        save()
    }

    func removeAll() {
        for id in Array(entries.keys) { remove(id) }
    }

    // MARK: Reading

    /// Decrypts the kept copy into memory.
    func readData(_ bookID: String) async throws -> (Data, BookFormat) {
        purgeExpired()
        guard let entry = entries[bookID] else { throw OfflineError.missing }
        guard let keyData = Keychain.bookKeys.get(keyAccount(bookID)) else {
            remove(bookID)
            throw OfflineError.damaged
        }
        let url = fileURL(entry)
        let key = SymmetricKey(data: keyData)
        do {
            let plain = try await Task.detached(priority: .userInitiated) {
                try BookCipher.decrypt(try Data(contentsOf: url), key: key)
            }.value
            return (plain, entry.format)
        } catch {
            remove(bookID)
            throw OfflineError.damaged
        }
    }

    // MARK: Licences

    func purgeExpired() {
        let now = Date()
        for entry in entries.values where entry.keepUntil < now {
            remove(entry.bookID)
        }
    }

    /// Re-calls `POST /books/{id}/file` to renew each licence (at most
    /// every few hours per book).
    func renewAll(force: Bool = false) async {
        guard !renewing else { return }
        renewing = true
        defer { renewing = false }
        purgeExpired()
        for entry in entries.values {
            let due = force || Date().timeIntervalSince(entry.lastRenewed) > AppConfig.licenceRenewInterval
            guard due else { continue }
            let keepGoing = await renew(entry.bookID)
            if !keepGoing { break }
        }
    }

    /// Returns false if renewing should stop (offline or signed out).
    @discardableResult
    func renew(_ bookID: String) async -> Bool {
        guard let entry = entries[bookID], !inProgress.contains(bookID) else { return true }
        inProgress.insert(bookID)
        defer { inProgress.remove(bookID) }
        do {
            let grant = try await api.fileGrant(bookID)
            guard let offline = grant.offline, let newKey = Data(lenientBase64: offline.key), newKey.count == 32 else {
                // No longer allowed offline.
                remove(bookID)
                return true
            }
            if Keychain.bookKeys.get(keyAccount(bookID)) == newKey {
                var updated = entry
                updated.keepUntil = offline.keepUntil
                updated.lastRenewed = Date()
                entries[bookID] = updated
                save()
            } else {
                // The key changed: fetch again and re-seal under the new key.
                let data = try await BookDownloader.fetch(grant.url)
                try await store(book: nil, grant: grant, plain: data, existing: entry)
            }
            return true
        } catch let error as APIError {
            if error == .offline || error == .unauthorized || error.isAccountDisabled { return false }
            if error.meansBookAccessLost { remove(bookID) }
            return true
        } catch {
            return true
        }
    }
}
