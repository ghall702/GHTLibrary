import AppKit
import Foundation
import Observation
import SwiftUI

/// The app's state and services. One per app.
@Observable
@MainActor
final class AppModel {
    enum Phase {
        case launching
        case signedOut
        case signedIn
    }

    private(set) var phase: Phase = .launching
    private(set) var me: Me?
    private(set) var isSigningIn = false
    /// Shown on the sign-in screen (why you were signed out, sign-in errors).
    var notice: String?
    /// A book asked for by a `ghlibrary://book/<slug>` link, waiting until it can be opened.
    private(set) var pendingBookSlug: String?
    /// Opens windows when no view is at hand, such as when a link arrives with every window closed.
    @ObservationIgnored var windowOpener: OpenWindowAction?

    let tokens: TokenManager
    let api: APIClient
    let catalogue: CatalogueStore
    let inbox: InboxStore
    let progress: ProgressStore
    let offline: OfflineLibrary
    let network: NetworkMonitor
    let recorder: ReadingRecorder

    @ObservationIgnored private let discovery = DiscoveryService()
    @ObservationIgnored private let signInCoordinator = SignInCoordinator()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var signingOut = false
    @ObservationIgnored private var lastRefresh = Date.distantPast
    @ObservationIgnored private var openSessions: [String: ReaderSession] = [:]
    @ObservationIgnored private var housekeeping: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private static let meStoreName = "me"

    /// The one model, so links reaching the app delegate find it.
    static let shared = AppModel()

    init() {
        tokens = TokenManager(discovery: discovery)
        api = APIClient(tokens: tokens)
        catalogue = CatalogueStore(api: api)
        inbox = InboxStore(api: api)
        progress = ProgressStore()
        offline = OfflineLibrary(api: api)
        network = NetworkMonitor()
        recorder = ReadingRecorder(api: api)

        api.setFatalHandler { [weak self] error in
            Task { @MainActor in self?.handleFatal(error) }
        }
        network.onReconnect = { [weak self] in
            self?.refreshEverything(force: true)
        }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.appBecameActive() }
        })
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeAllSessions() }
        })
    }

    // MARK: Launch

    func start() async {
        guard !started else { return }
        started = true
        AppPaths.prepare()
        await tokens.load()

        guard await tokens.hasSession else {
            // Nobody is signed in: nothing of a previous person may remain.
            offline.wipeAll()
            SecureStore.shared.wipeAll()
            phase = .signedOut
            return
        }

        // Offline-first: open with what we know, then check with the server.
        if let cached = SecureStore.shared.load(Me.self, name: Self.meStoreName) {
            enter(cached)
        }
        do {
            let fresh = try await api.me()
            enter(fresh)
            refreshEverything(force: true)
        } catch {
            if me == nil && phase != .signedOut {
                phase = .signedOut
                notice = (error as? APIError) == .offline
                    ? "You're offline. Connect to the internet to sign in."
                    : error.localizedDescription
            }
        }
        startHousekeeping()
    }

    private func enter(_ person: Me) {
        if let current = me, current.id != person.id {
            catalogue.reset()
            progress.reset()
            recorder.reset()
        }
        let isNewPerson = me?.id != person.id
        if isNewPerson { CopilotFileCache.keepOnly(user: person.id) }
        me = person
        SecureStore.shared.save(person, as: Self.meStoreName)
        if isNewPerson {
            offline.load(owner: person.id)
            catalogue.load(for: person.id)
            progress.load(for: person.id)
            recorder.load(for: person.id)
            inbox.startPolling()
        }
        phase = .signedIn
        openPendingBookIfReady()
    }

    // MARK: Links

    /// A link sent to the app. Only `ghlibrary://book/<slug>` does anything; the sign-in
    /// callback never arrives here (the sign-in session takes it).
    func receive(_ url: URL) {
        NSApp.activate()
        guard let slug = BookLink.slug(from: url) else { return }
        pendingBookSlug = slug
        if phase == .signedOut {
            // Signing in happens in the library window, so make sure it's showing.
            windowOpener?(id: "main")
        }
        openPendingBookIfReady()
    }

    /// Opens the linked book once: signed in, a look picked, and the saved catalogue loaded.
    func openPendingBookIfReady() {
        guard let slug = pendingBookSlug, phase == .signedIn, !signingOut,
              let me, LookStore.shared.isChosen(by: me.id), let open = windowOpener
        else { return }
        pendingBookSlug = nil
        Task { @MainActor in
            let bookID = await self.bookID(forLink: slug)
            guard self.phase == .signedIn, self.me?.id == me.id else { return }
            BookOpener(model: self, openWindow: open).open(bookID)
            NSApp.activate()
        }
    }

    /// The book's UUID when it can be found, so a book already open is brought forward rather
    /// than opened twice. Otherwise the slug, for the reader to look up and report on.
    private func bookID(forLink slug: String) async -> String {
        if let book = catalogue.book(slug) { return book.id }
        if offline.entries[slug] != nil { return slug }
        guard network.isOnline, let book = try? await api.book(slug) else { return slug }
        catalogue.upsert(book)
        return book.id
    }

    // MARK: Sign in / out

    func signIn() async {
        guard !isSigningIn else { return }
        isSigningIn = true
        notice = nil
        defer { isSigningIn = false }
        do {
            let endpoints = try await discovery.discovery()
            let tokenSet = try await signInCoordinator.signIn(discovery: endpoints)
            try await tokens.store(tokenSet)
            let person = try await api.me()
            enter(person)
            refreshEverything(force: true)
            startHousekeeping()
        } catch SignInError.cancelled {
            // The person closed the window.
        } catch {
            notice = error.localizedDescription
            if phase != .signedIn { await tokens.clear() }
        }
    }

    /// Signs out and removes everything this person left on the Mac:
    /// offline books and their keys, the catalogue, progress, the event
    /// queue and the session tokens.
    func signOut(reason: String? = nil, sendPendingRecords: Bool = true) async {
        guard !signingOut else { return }
        signingOut = true
        defer { signingOut = false }

        closeAllSessions()
        if sendPendingRecords && network.isOnline && phase == .signedIn {
            let recorder = self.recorder
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await recorder.flush() }
                group.addTask { try? await Task.sleep(for: .seconds(5)) }
                await group.next()
                group.cancelAll()
            }
        }

        housekeeping?.cancel()
        housekeeping = nil
        inbox.reset()
        offline.wipeAll()
        CopilotFileCache.wipeAll()
        catalogue.reset()
        progress.reset()
        recorder.reset()
        ImageLoader.shared.clear()
        SecureStore.shared.wipeAll()
        await tokens.clear()

        me = nil
        notice = reason
        pendingBookSlug = nil
        phase = .signedOut
    }

    private func handleFatal(_ error: APIError) {
        guard phase == .signedIn, !signingOut else { return }
        if error.isAccountDisabled {
            Task { await signOut(reason: error.localizedDescription, sendPendingRecords: false) }
        } else if error == .unauthorized {
            Task { await signOut(reason: "Your session has ended. Please sign in again.", sendPendingRecords: false) }
        }
    }

    // MARK: Refreshing

    private func appBecameActive() {
        refreshEverything(force: false)
    }

    func refreshEverything(force: Bool) {
        guard phase == .signedIn else { return }
        guard force || Date().timeIntervalSince(lastRefresh) > 30 else { return }
        lastRefresh = Date()
        Task {
            if let fresh = try? await api.me(), phase == .signedIn { enter(fresh) }
        }
        Task { await inbox.refresh() }
        Task { await catalogue.sync() }
        Task { await offline.renewAll() }
        let recorder = self.recorder
        Task.detached { await recorder.flush() }
    }

    private func startHousekeeping() {
        housekeeping?.cancel()
        housekeeping = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
                guard let self, !Task.isCancelled else { return }
                self.offline.purgeExpired()
                await self.offline.renewAll()
            }
        }
    }

    // MARK: Books

    struct BookInfo {
        let id: String
        let title: String
        let authors: [String]
        let format: BookFormat
        let cover: URL?
    }

    func info(for bookID: String) -> BookInfo {
        if let book = catalogue.book(bookID) {
            return BookInfo(id: book.id, title: book.title, authors: book.authors, format: book.format, cover: book.coverThumbURL)
        }
        if let entry = offline.entries[bookID] {
            return BookInfo(id: bookID, title: entry.title, authors: entry.authors, format: entry.format, cover: entry.coverThumbURL)
        }
        if let saved = progress.entries[bookID] {
            return BookInfo(id: bookID, title: saved.title, authors: saved.authors, format: saved.format, cover: saved.coverThumbURL)
        }
        return BookInfo(id: bookID, title: "Book", authors: [], format: .unknown, cover: nil)
    }

    /// The book's bytes, in memory: from the encrypted copy on this Mac if
    /// there is one, otherwise fresh from the server.
    /// The page layout the library recommends for a book, or nil if it has none (or is offline).
    func recommendedLayout(_ bookID: String) async -> PageLayout? {
        if let known = catalogue.book(bookID)?.pageLayout { return known }
        guard network.isOnline else { return nil }
        let api = api
        return try? await withThrowingTaskGroup(of: PageLayout?.self) { group in
            group.addTask { try await api.pageLayout(bookID) }
            group.addTask { try await Task.sleep(for: .seconds(6)); return nil }
            let first = try await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    func loadBookData(_ bookID: String) async throws -> (Data, BookFormat) {
        if offline.isKept(bookID) {
            do {
                let result = try await offline.readData(bookID)
                if network.isOnline { Task { await offline.renewAll() } }
                return result
            } catch OfflineError.damaged {
                // Fall through to a fresh copy.
            }
        }
        do {
            let grant = try await api.fileGrant(bookID)
            let data = try await BookDownloader.fetch(grant.url)
            let format = grant.format != .unknown ? grant.format : info(for: bookID).format
            return (data, format)
        } catch let error as APIError where error.meansBookAccessLost {
            offline.remove(bookID)
            throw error
        }
    }

    func makeSession(for bookID: String) -> ReaderSession {
        let info = info(for: bookID)
        // Reading records and progress use the book's UUID, even if it was opened by slug.
        let session = ReaderSession(bookID: info.id, title: info.title, authors: info.authors, format: info.format,
                                    cover: info.cover, recorder: recorder, progress: progress)
        openSessions[session.sessionID] = session
        return session
    }

    func endSession(_ session: ReaderSession) {
        session.close()
        openSessions[session.sessionID] = nil
    }

    private func closeAllSessions() {
        for session in openSessions.values { session.close() }
        openSessions = [:]
    }

    var canSendBooks: Bool { me?.canSendBooks == true }
    var canOpenBooksInApp: Bool { me?.canOpenBooksInApp ?? true }
}
