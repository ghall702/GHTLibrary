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
    @ObservationIgnored private(set) var turnView: PageTurnView?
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

    func load(bookID: String, model: AppModel, spread: Int, style: PageTurnStyle) async {
        guard case .idle = status else { return }
        self.model = model
        status = .loading
        title = model.info(for: bookID).title

        do {
            let (data, declared) = try await model.loadBookData(bookID)
            let format = declared != .unknown ? declared : Self.sniff(data)
            let saved = model.progress.entries[model.info(for: bookID).id]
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
                turnView = makeTurnView(controller, spread: spread, style: style)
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
                turnView = makeTurnView(controller, spread: spread, style: style)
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

    private func makeTurnView(_ source: PageSource, spread: Int, style: PageTurnStyle) -> PageTurnView {
        let view = PageTurnView(source: source)
        view.spread = spread
        view.style = style
        return view
    }

    func next() { turnView?.turn(.forward) }
    func previous() { turnView?.turn(.backward) }

    func setSpread(_ value: Int) {
        pdf?.setSpread(value)
        epub?.setSpread(value)
        turnView?.spread = value
    }

    func setStyle(_ style: PageTurnStyle) {
        turnView?.style = style
    }

    func toggleFullScreen() {
        window?.toggleFullScreen(nil)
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
        turnView = nil
        pdf = nil
        epub = nil
    }
}

struct ReaderWindow: View {
    @Environment(AppModel.self) private var model
    let bookID: String

    @AppStorage("reader.spread") private var spread = 1
    @AppStorage("reader.turnStyle") private var turnStyle: PageTurnStyle = .turn
    @State private var state = ReaderState()
    @State private var controlsVisible = true
    @State private var lastActivity = Date()

    var body: some View {
        content
            .frame(minWidth: 620, minHeight: 480)
            .navigationTitle(state.title.isEmpty ? "George Hall Library" : state.title)
            .navigationSubtitle(state.total > 0 ? "Page \(state.page) of \(state.total)" : "")
            .toolbar { toolbar }
            .background(WindowAccessor { state.attach($0) })
            .background(keyCommands)
            .task(id: model.phase) {
                switch model.phase {
                case .signedIn:
                    await state.load(bookID: bookID, model: model, spread: spread, style: turnStyle)
                case .signedOut:
                    state.close()
                    state.window?.close()
                case .launching:
                    break
                }
            }
            .task { await autoHideControls() }
            .onChange(of: spread) { _, value in state.setSpread(value) }
            .onChange(of: turnStyle) { _, value in state.setStyle(value) }
            .onChange(of: state.page) { _, _ in showControls() }
            .onDisappear { state.close() }
    }

    @ViewBuilder
    private var content: some View {
        switch state.status {
        case .idle, .loading:
            ProgressView("Opening…")
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(message):
            ContentUnavailableView("This Book Couldn't Be Opened", systemImage: "book.closed",
                                   description: Text(message))
        case .pdf, .epub:
            if let turnView = state.turnView {
                ZStack {
                    HostedView(view: turnView)
                    ReaderControls(state: state, visible: controlsVisible)
                }
                .onContinuousHover { phase in
                    if case .active = phase { showControls() }
                }
            }
        }
    }

    private func showControls() {
        lastActivity = Date()
        if !controlsVisible {
            withAnimation(.easeOut(duration: 0.2)) { controlsVisible = true }
        }
    }

    private func autoHideControls() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            if controlsVisible, Date().timeIntervalSince(lastActivity) > 3 {
                withAnimation(.easeInOut(duration: 0.4)) { controlsVisible = false }
            }
        }
    }

    /// Page Down / Page Up / Space: presentation clickers and smartboard pens
    /// usually send these.
    private var keyCommands: some View {
        ZStack {
            Button("") { state.next() }.keyboardShortcut(.pageDown, modifiers: [])
            Button("") { state.previous() }.keyboardShortcut(.pageUp, modifiers: [])
            Button("") { state.next() }.keyboardShortcut(.space, modifiers: [])
            Button("") { state.previous() }.keyboardShortcut(.space, modifiers: .shift)
            Button("") { state.next() }.keyboardShortcut(.downArrow, modifiers: [])
            Button("") { state.previous() }.keyboardShortcut(.upArrow, modifiers: [])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
        ToolbarItemGroup(placement: .primaryAction) {
            Picker("Layout", selection: $spread) {
                Label("Single Page", systemImage: "rectangle.portrait").tag(1)
                Label("Two Pages", systemImage: "book").tag(2)
            }
            .pickerStyle(.segmented)
            .help("Single page or two-page spread")

            Menu {
                Picker("Page Animation", selection: $turnStyle) {
                    ForEach(PageTurnStyle.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Page Animation", systemImage: "book.pages")
            }
            .help("How pages turn")

            Button {
                state.toggleFullScreen()
            } label: {
                Label("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .keyboardShortcut("f", modifiers: [.command, .control])
            .help("Full screen — best for a smartboard")
        }
    }
}

/// Big, touch-sized controls over the page: they fade in when the pointer
/// moves or a page turns, and fade out after a few seconds.
private struct ReaderControls: View {
    let state: ReaderState
    let visible: Bool

    var body: some View {
        HStack {
            arrow("chevron.left", label: "Previous Page") { state.previous() }
            Spacer()
            arrow("chevron.right", label: "Next Page") { state.next() }
        }
        .padding(.horizontal, 18)
        .overlay(alignment: .bottom) {
            if state.total > 0 {
                Text("\(state.page) / \(state.total)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 18)
                    .allowsHitTesting(false)
            }
        }
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
    }

    private func arrow(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .semibold))
                .frame(width: 76, height: 76)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.25)))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(label)
    }
}

private struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Hosts a view owned by a controller.
private struct HostedView: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
