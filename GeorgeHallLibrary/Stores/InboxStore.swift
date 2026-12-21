import AppKit
import Foundation
import Observation

/// Books sent to the signed-in person. Polled when the app becomes active and
/// every few minutes.
@Observable
@MainActor
final class InboxStore {
    private(set) var items: [InboxItem] = []
    private(set) var unread = 0
    private(set) var isLoading = false
    var lastError: String?

    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    init(api: APIClient) {
        self.api = api
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let inbox = try await api.inbox()
            items = inbox.items.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
            unread = inbox.unread
            lastError = nil
        } catch APIError.offline {
        } catch {
            lastError = error.localizedDescription
        }
        updateBadge()
    }

    func markRead(_ item: InboxItem) async {
        guard !item.isRead else { return }
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            items[i].isRead = true
            unread = max(0, unread - 1)
            updateBadge()
        }
        try? await api.markInboxRead(id: item.id)
    }

    func markAllRead() async {
        for i in items.indices { items[i].isRead = true }
        unread = 0
        updateBadge()
        try? await api.markInboxRead(id: nil)
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(AppConfig.inboxPollInterval))
                guard !Task.isCancelled else { return }
                await self?.refresh()
            }
        }
    }

    func reset() {
        pollTask?.cancel()
        pollTask = nil
        items = []
        unread = 0
        lastError = nil
        updateBadge()
    }

    private func updateBadge() {
        NSApp?.dockTile.badgeLabel = unread > 0 ? String(unread) : nil
    }
}
