import AppKit
import Observation

/// One item in the Copilot thread. Kept in memory only: the server is the
/// source of truth and `GET …/messages` restores conversations.
struct CopilotThreadItem: Identifiable, Equatable {
    enum Role { case user, assistant }

    enum Status: Equatable {
        case complete
        /// Waiting for the first words: "Copilot is thinking…".
        case thinking
        case streaming
        /// Failed before or during the answer.
        case failed(CopilotFailure)
    }

    let id = UUID()
    let role: Role
    var text: String
    var files: [CopilotFile] = []
    var status: Status = .complete
    /// The question an answer belongs to (for Try again).
    var question: String?
}

enum CopilotDownloadState: Equatable {
    case idle
    case downloading
    case downloaded
}

@Observable
@MainActor
final class CopilotViewModel {
    let bookID: String
    let bookTitle: String

    private(set) var chat = CopilotChatState()
    private(set) var items: [CopilotThreadItem] = []
    private(set) var suggestions: [CopilotSuggestion] = []
    private(set) var suggestionsLoading = false
    private(set) var isAnswering = false
    private(set) var downloads: [String: CopilotDownloadState] = [:]
    private(set) var cachedSheets: [CopilotFile] = []
    private(set) var notice: String?
    var preview: CopilotSheetPreviewItem?
    var draft = ""
    var maxQuestionCharacters = 1500

    /// Bumped when new content arrives, to keep the newest in view.
    private(set) var scrollTick = 0

    @ObservationIgnored private let service: CopilotService
    @ObservationIgnored private let userID: String
    @ObservationIgnored private let network: NetworkMonitor
    @ObservationIgnored private let pageContext: () async -> CopilotPageContext
    @ObservationIgnored private let openingText: () async -> String?
    @ObservationIgnored private var askTask: Task<Void, Never>?
    @ObservationIgnored private var historyTask: Task<Void, Never>?
    @ObservationIgnored private var serverFiles: [CopilotFile] = []
    @ObservationIgnored private var pendingText = ""
    @ObservationIgnored private var flushScheduled = false
    /// Suggestions are cached in memory for the reading session.
    @ObservationIgnored var onSuggestionsLoaded: (([CopilotSuggestion]) -> Void)?
    /// The book has gone or is hidden from this person: close and refresh.
    @ObservationIgnored var onBookGone: (() -> Void)?

    init(bookID: String, bookTitle: String, service: CopilotService, userID: String, network: NetworkMonitor,
         cachedSuggestions: [CopilotSuggestion]?,
         pageContext: @escaping () async -> CopilotPageContext,
         openingText: @escaping () async -> String?) {
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.service = service
        self.userID = userID
        self.network = network
        self.pageContext = pageContext
        self.openingText = openingText
        if let cachedSuggestions { suggestions = cachedSuggestions }
    }

    var isOnline: Bool { network.isOnline }
    var showsEmptyState: Bool { items.isEmpty }
    var canSend: Bool {
        !isAnswering && isOnline && CopilotText.cleanQuestion(draft, limit: maxQuestionCharacters) != nil
    }

    // MARK: Opening, review and new chat

    /// Opening Copilot: always a new chat.
    func open() {
        chat = CopilotChatState(now: Date())
        items = []
        cachedSheets = CopilotFileCache.cachedFiles(bookID: bookID, user: userID)
        for sheet in cachedSheets { downloads[sheet.id] = .downloaded }
        guard isOnline else { return }
        loadSuggestions()
        loadHistory()
    }

    func reconnectIfNeeded() {
        guard isOnline else { return }
        if suggestions.isEmpty && !suggestionsLoading { loadSuggestions() }
        if !chat.historyLoaded { loadHistory() }
    }

    private func loadSuggestions() {
        guard suggestions.isEmpty else { return }
        suggestionsLoading = true
        Task {
            let text = await openingText()
            do {
                let response = try await service.suggestions(bookID: bookID, pageText: text)
                if let limit = response.limits?.maxQuestionChars, limit > 0 { maxQuestionCharacters = limit }
                let ordered = CopilotSuggestion.ordered(response.data)
                suggestions = ordered.isEmpty ? CopilotSuggestion.fallback(bookTitle: bookTitle) : ordered
                if !ordered.isEmpty { onSuggestionsLoaded?(ordered) }
            } catch let failure as CopilotFailure where failure == .bookNotFound {
                onBookGone?()
            } catch {
                suggestions = CopilotSuggestion.fallback(bookTitle: bookTitle)
            }
            suggestionsLoading = false
        }
    }

    private func loadHistory() {
        historyTask?.cancel()
        historyTask = Task {
            async let messagesCall = service.messages(bookID: bookID)
            async let filesCall = service.files(bookID: bookID)
            let messages = try? await messagesCall
            let files = (try? await filesCall) ?? []
            guard !Task.isCancelled else { return }
            serverFiles = files
            if let messages { chat.historyArrived(messages) }
        }
    }

    /// "Review previous Copilot conversation".
    func review() {
        let earlier = chat.review()
        var restored: [CopilotThreadItem] = []
        for message in earlier {
            if message.isUser {
                restored.append(CopilotThreadItem(role: .user, text: message.content))
            } else {
                let (text, titles) = CopilotText.stripSheetLines(message.content)
                let files = titles.compactMap { title in serverFiles.first { $0.title == title } }
                restored.append(CopilotThreadItem(role: .assistant, text: text, files: files))
            }
        }
        items = restored + items
        scrollTick += 1
    }

    func newChat() {
        askTask?.cancel()
        askTask = nil
        isAnswering = false
        items = []
        chat.newChat(now: Date())
        if isOnline { loadHistory() }
    }

    // MARK: Asking

    func sendDraft() {
        guard canSend, let question = CopilotText.cleanQuestion(draft, limit: maxQuestionCharacters) else { return }
        draft = ""
        ask(question)
    }

    func ask(_ question: String) {
        guard !isAnswering, isOnline else { return }
        items.append(CopilotThreadItem(role: .user, text: question))
        items.append(CopilotThreadItem(role: .assistant, text: "", status: .thinking, question: question))
        start(question: question, answerID: items[items.count - 1].id)
    }

    /// Try again: asks the same question once more, into the same bubble.
    func retry(_ itemID: UUID) {
        guard !isAnswering, let index = items.firstIndex(where: { $0.id == itemID }),
              let question = items[index].question else { return }
        items[index].text = ""
        items[index].files = []
        items[index].status = .thinking
        start(question: question, answerID: itemID)
    }

    private func start(question: String, answerID: UUID) {
        isAnswering = true
        scrollTick += 1
        let since = chat.since
        askTask = Task {
            // Page context is taken now, from the page the reader is on.
            let context = await pageContext()
            let body = CopilotAskBody(question: question, page: context.page, total: context.total,
                                      pageText: context.text, pageImage: context.imageDataURL,
                                      since: since.map(CopilotDates.string(from:)), stream: true)
            var answered = false
            do {
                for try await event in service.ask(bookID: bookID, body: body) {
                    switch event {
                    case let .delta(text):
                        append(text, to: answerID)
                    case let .sheet(_, _, file):
                        flush(answerID)
                        if let file { addFile(file, to: answerID) }
                    case .done:
                        flush(answerID)
                        setStatus(.complete, for: answerID)
                        answered = true
                    case let .error(message):
                        flush(answerID)
                        // The answer broke off part-way: keep what arrived.
                        _ = message
                        setStatus(.failed(.interrupted), for: answerID)
                    case .unknown:
                        break
                    }
                }
            } catch is CancellationError {
                return
            } catch let failure as CopilotFailure {
                flush(answerID)
                if failure == .bookNotFound { onBookGone?() }
                setStatus(.failed(failure), for: answerID)
            } catch {
                flush(answerID)
                setStatus(.failed(.general), for: answerID)
            }
            isAnswering = false
            askTask = nil
            if answered, let item = items.first(where: { $0.id == answerID }) { announce(item.text) }
        }
    }

    func cancel() {
        askTask?.cancel()
        askTask = nil
        historyTask?.cancel()
        isAnswering = false
    }

    /// Text is shown at most about ten times a second while streaming.
    private func append(_ text: String, to id: UUID) {
        pendingText += text
        if let index = items.firstIndex(where: { $0.id == id }), items[index].status == .thinking {
            items[index].status = .streaming
        }
        guard !flushScheduled else { return }
        flushScheduled = true
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            flush(id)
        }
    }

    private func flush(_ id: UUID) {
        flushScheduled = false
        guard !pendingText.isEmpty, let index = items.firstIndex(where: { $0.id == id }) else {
            pendingText = ""
            return
        }
        items[index].text += pendingText
        pendingText = ""
        scrollTick += 1
    }

    private func setStatus(_ status: CopilotThreadItem.Status, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].status = status
        scrollTick += 1
    }

    private func addFile(_ file: CopilotFile, to id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        if !items[index].files.contains(where: { $0.id == file.id }) { items[index].files.append(file) }
        serverFiles.insert(file, at: 0)
        scrollTick += 1
    }

    /// Screen readers hear a new answer once, when it is complete.
    private func announce(_ text: String) {
        let plain = text.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "#", with: "")
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: plain,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    // MARK: Sheets

    func downloadState(_ file: CopilotFile) -> CopilotDownloadState {
        downloads[file.id] ?? .idle
    }

    /// Download PDF, or Open once downloaded.
    func openSheet(_ file: CopilotFile) {
        if let data = CopilotFileCache.data(file.id, user: userID) {
            downloads[file.id] = .downloaded
            preview = CopilotSheetPreviewItem(file: file, data: data, userID: userID)
            return
        }
        guard downloadState(file) != .downloading else { return }
        downloads[file.id] = .downloading
        Task {
            do {
                let data = try await service.downloadPDF(file)
                CopilotFileCache.save(data, for: file, user: userID)
                downloads[file.id] = .downloaded
                preview = CopilotSheetPreviewItem(file: file, data: data, userID: userID)
            } catch let failure as CopilotFailure where failure == .fileNotFound {
                downloads[file.id] = nil
                CopilotFileCache.remove(file.id, user: userID)
                removeCard(file.id)
                notice = CopilotFailure.fileGoneText
            } catch let failure as CopilotFailure {
                downloads[file.id] = .idle
                notice = failure == .offline ? CopilotFailure.offlineText : CopilotFailure.generalText
            } catch {
                downloads[file.id] = .idle
                notice = CopilotFailure.generalText
            }
        }
    }

    private func removeCard(_ fileID: String) {
        for index in items.indices { items[index].files.removeAll { $0.id == fileID } }
        cachedSheets.removeAll { $0.id == fileID }
        serverFiles.removeAll { $0.id == fileID }
    }

    func dismissNotice() {
        notice = nil
    }
}

struct CopilotSheetPreviewItem: Identifiable {
    let file: CopilotFile
    let data: Data
    let userID: String
    var id: String { file.id }
}
