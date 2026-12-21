import Foundation

/// Reading records: every open, page turn, focus change and close is queued,
/// stored encrypted, and sent to `POST /reading-events` (immediately when
/// online; in batches of up to 200, oldest first, on reconnect).
final class ReadingRecorder: @unchecked Sendable {
    struct QueuedEvent: Codable, Sendable {
        let id: UUID
        let book: String
        let session: String
        let kind: String
        let page: Int?
        let total: Int?
        let at: Date
        let secondsFromGMT: Int
    }

    private let api: APIClient
    private let lock = NSLock()
    private var queue: [QueuedEvent] = []
    private var userID: String?
    private var flushing = false

    init(api: APIClient) {
        self.api = api
    }

    private var storeName: String? { userID.map { "events.\($0)" } }

    func load(for userID: String) {
        lock.lock(); defer { lock.unlock() }
        self.userID = userID
        queue = storeName.flatMap { SecureStore.shared.load([QueuedEvent].self, name: $0) } ?? []
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        if let name = storeName { SecureStore.shared.remove(name) }
        userID = nil
        queue = []
    }

    var pendingCount: Int {
        lock.lock(); defer { lock.unlock() }
        return queue.count
    }

    func record(book: String, session: String, kind: String, page: Int? = nil, total: Int? = nil) {
        lock.lock()
        guard userID != nil else { lock.unlock(); return }
        queue.append(QueuedEvent(id: UUID(), book: book, session: session, kind: kind, page: page, total: total,
                                 at: Date(), secondsFromGMT: TimeZone.current.secondsFromGMT()))
        persistLocked()
        lock.unlock()
        Task { await self.flush() }
    }

    private func persistLocked() {
        guard let name = storeName else { return }
        SecureStore.shared.save(queue, as: name)
    }

    /// The oldest run of events from one book + session, up to 200.
    private func nextBatch() -> [QueuedEvent] {
        lock.lock(); defer { lock.unlock() }
        let cutoff = Date().addingTimeInterval(-AppConfig.eventMaxAge)
        let before = queue.count
        queue.removeAll { $0.at < cutoff }
        if queue.count != before { persistLocked() }
        guard let first = queue.first else { return [] }
        var batch: [QueuedEvent] = []
        for event in queue {
            guard event.book == first.book, event.session == first.session,
                  batch.count < AppConfig.eventBatchSize else { break }
            batch.append(event)
        }
        return batch
    }

    private func drop(_ batch: [QueuedEvent]) {
        lock.lock(); defer { lock.unlock() }
        let ids = Set(batch.map(\.id))
        queue.removeAll { ids.contains($0.id) }
        persistLocked()
    }

    private func beginFlush() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if flushing || userID == nil { return false }
        flushing = true
        return true
    }

    private func endFlush() {
        lock.lock(); defer { lock.unlock() }
        flushing = false
    }

    func flush() async {
        guard beginFlush() else { return }
        defer { endFlush() }
        while true {
            let batch = nextBatch()
            guard let first = batch.first else { return }
            let request = ReadingEventsRequest(
                book: first.book,
                session: first.session,
                events: batch.map {
                    .init(kind: $0.kind, page: $0.page, total: $0.total,
                          at: ISO8601.string(from: $0.at, secondsFromGMT: $0.secondsFromGMT))
                })
            do {
                try await api.sendReadingEvents(request)
                drop(batch)
            } catch let error as APIError {
                if case let .server(status, _, _) = error, (400..<500).contains(status),
                   ![401, 403, 408, 429].contains(status) {
                    drop(batch) // The server will never accept these; don't block the queue.
                    continue
                }
                return // Offline, signed out, or the server is unwell: try again later.
            } catch {
                return
            }
        }
    }
}
