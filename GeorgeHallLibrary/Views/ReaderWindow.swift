import AppKit
import PDFKit
import SwiftUI

/// Everything one reader window holds: the book in memory, the renderer and
/// the reading session.
@Observable
@MainActor
final class ReaderState {
    enum Status {
        case idle
        case loading
        case pdf
        case epub
        case failed(String)
    }

    private(set) var status: Status = .idle
    private(set) var page = 0
    private(set) var total = 0
    private(set) var title = ""

    @ObservationIgnored private(set) var pdf: PDFReaderController?
    @ObservationIgnored private(set) var epub: EPUBReaderController?
    @ObservationIgnored private var session: ReaderSession?
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    var isReady: Bool {
        switch status {
        case .pdf, .epub: true
        default: false
        }
    }

    func load(bookID: String, model: AppModel, spread: Int) async {
        guard case .idle = status else { return }
        self.model = model
        status = .loading
        title = model.info(for: bookID).title

        do {
            let (data, declared) = try await model.loadBookData(bookID)
            let format = declared != .unknown ? declared : Self.sniff(data)
            let saved = model.progress.entries[bookID]
            let session = model.makeSession(for: bookID)
            self.session = session

            switch format {
            case .pdf:
                guard let document = PDFDocument(data: data) else { throw EPUBBook.EPUBError.invalid }
                let controller = PDFReaderController()
                controller.onPosition = { [weak self, weak session] page, total in
                    self?.page = page
                    self?.total = total
                    session?.pageChanged(page: page, total: total)
                }
                pdf = controller
                status = .pdf
                controller.load(document, startPage: saved?.page ?? 1, spread: spread)

            case .epub, .unknown:
                let book = try await Task.detached(priority: .userInitiated) { try EPUBBook.parse(data) }.value
                if let bookTitle = book.title, title == "Book" { title = bookTitle }
                let controller = EPUBReaderController(book: book)
                await controller.installContentRules()
                controller.onPosition = { [weak self, weak session] page, total, spine, column in
                    self?.page = page
                    self?.total = total
                    session?.pageChanged(page: page, total: total, epubSpine: spine, epubColumn: column)
                }
                epub = controller
                status = .epub
                controller.start(spine: saved?.epubSpine ?? 0, column: saved?.epubColumn ?? 0, spread: spread)
            }
            if let window, !window.isKeyWindow { session.setVisible(false) }
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private static func sniff(_ data: Data) -> BookFormat {
        if data.starts(with: Data("%PDF".utf8)) { return .pdf }
        if data.starts(with: Data([0x50, 0x4B])) { return .epub }
        return .unknown
    }

    func next() {
        pdf?.next()
        epub?.next()
    }

    func previous() {
        pdf?.previous()
        epub?.previous()
    }

    func setSpread(_ value: Int) {
        pdf?.setSpread(value)
        epub?.setSpread(value)
    }

    /// Records `hidden` / `visible` as the window loses or regains focus.
    func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        let center = NotificationCenter.default
        observers.forEach { center.removeObserver($0) }
        observers = []
        let events: [(Notification.Name, Bool)] = [
            (NSWindow.didBecomeKeyNotification, true),
            (NSWindow.didResignKeyNotification, false),
            (NSWindow.didMiniaturizeNotification, false),
        ]
        for (name, visible) in events {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.session?.setVisible(visible) }
            })
        }
    }

    func close() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        if let session { model?.endSession(session) }
        session = nil
        pdf = nil
        epub = nil
    }
}

struct ReaderWindow: View {
    @Environment(AppModel.self) private var model
    let bookID: String

    @AppStorage("reader.spread") private var spread = 1
    @State private var state = ReaderState()

    var body: some View {
        content
            .frame(minWidth: 620, minHeight: 480)
            .navigationTitle(state.title.isEmpty ? "George Hall Library" : state.title)
            .navigationSubtitle(state.total > 0 ? "Page \(state.page) of \(state.total)" : "")
            .toolbar { toolbar }
            .background(WindowAccessor { state.attach($0) })
            .task(id: model.phase) {
                switch model.phase {
                case .signedIn:
                    await state.load(bookID: bookID, model: model, spread: spread)
                case .signedOut:
                    state.close()
                    state.window?.close()
                case .launching:
                    break
                }
            }
            .onChange(of: spread) { _, value in state.setSpread(value) }
            .onDisappear { state.close() }
    }

    @ViewBuilder
    private var content: some View {
        switch state.status {
        case .idle, .loading:
            ProgressView("Opening…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(message):
            ContentUnavailableView("This Book Couldn't Be Opened", systemImage: "book.closed",
                                   description: Text(message))
        case .pdf:
            if let controller = state.pdf { HostedView(view: controller.view) }
        case .epub:
            if let controller = state.epub { HostedView(view: controller.webView) }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                state.previous()
            } label: {
                Label("Previous Page", systemImage: "chevron.left")
            }
            .keyboardShortcut(.leftArrow, modifiers: [])
            .disabled(!state.isReady)

            Button {
                state.next()
            } label: {
                Label("Next Page", systemImage: "chevron.right")
            }
            .keyboardShortcut(.rightArrow, modifiers: [])
            .disabled(!state.isReady)
        }
        ToolbarItem(placement: .primaryAction) {
            Picker("Layout", selection: $spread) {
                Label("Single Page", systemImage: "rectangle.portrait").tag(1)
                Label("Two Pages", systemImage: "book").tag(2)
            }
            .pickerStyle(.segmented)
            .help("Single page or two-page spread")
        }
    }
}

/// Hosts a view owned by a controller.
private struct HostedView: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
