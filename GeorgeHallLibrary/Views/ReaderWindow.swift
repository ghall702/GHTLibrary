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
    /// 1 single page, 2 two pages, 3 two pages with the cover alone.
    private(set) var spread = 1
    private(set) var total = 0
    private(set) var title = ""
    private(set) var bookUUID = ""

    @ObservationIgnored private(set) var surface: ReaderSurface?
    @ObservationIgnored private var session: ReaderSession?
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Copilot's starter cards, kept in memory for this reading session.
    @ObservationIgnored var copilotSuggestions: [CopilotSuggestion]?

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
        let info = model.info(for: bookID)
        title = info.title
        bookUUID = info.id

        do {
            async let recommended = model.recommendedLayout(bookID)
            let (data, declared) = try await model.loadBookData(bookID)
            // The reader's own choice for this book wins, then the library's recommendation,
            // then the layout last used.
            let chosen = UserDefaults.standard.object(forKey: Self.layoutKey(info.id)) as? Int
            var spread = spread
            if let chosen { spread = chosen } else if let layout = await recommended { spread = layout.spread }
            self.spread = spread
            let format = declared != .unknown ? declared : Self.sniff(data)
            let saved = model.progress.entries[info.id]
            let session = model.makeSession(for: bookID)
            self.session = session

            switch format {
            case .pdf:
                guard let document = PDFDocument(data: data) else { throw EPUBBook.EPUBError.invalid }
                let book = PDFBookView(document: document, data: data)
                book.style = style
                book.onPosition = { [weak self, weak session] page, total in
                    self?.page = page
                    self?.total = total
                    session?.pageChanged(page: page, total: total)
                }
                surface = book
                status = .pdf
                book.load(startPage: saved?.page ?? 1, spread: spread)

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
                let epubSurface = EPUBSurface(controller: controller)
                epubSurface.style = style
                surface = epubSurface
                status = .epub
                epubSurface.start(spine: saved?.epubSpine ?? 0, column: saved?.epubColumn ?? 0, spread: spread)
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

    func next() { surface?.turn(.forward) }
    func previous() { surface?.turn(.backward) }

    private static func layoutKey(_ bookID: String) -> String { "reader.layout.\(bookID)" }

    /// The reader picked a layout for this book: use it now and next time.
    func chooseSpread(_ value: Int) {
        spread = value
        if !bookUUID.isEmpty { UserDefaults.standard.set(value, forKey: Self.layoutKey(bookUUID)) }
        setSpread(value)
    }

    func setSpread(_ value: Int) {
        surface?.setSpread(value)
    }

    func setStyle(_ style: PageTurnStyle) {
        surface?.style = style
    }

    /// The page on screen right now, for a Copilot question.
    func pageContext() async -> CopilotPageContext {
        var context = await surface?.pageContext() ?? CopilotPageContext()
        if total > 0 {
            context.page = page
            context.total = total
        }
        return context
    }

    func openingText() async -> String? {
        await surface?.openingText()
    }

    func toggleFullScreen() {
        window?.toggleFullScreen(nil)
    }

    /// Records `hidden` / `visible` as the window loses or regains focus.
    func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        ReaderTabs.adopt(window)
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
        surface = nil
    }
}

struct ReaderWindow: View {
    @Environment(AppModel.self) private var model
    let bookID: String

    @Environment(\.openWindow) private var openWindow
    @AppStorage("reader.spread") private var spread = 1
    @AppStorage("reader.turnStyle") private var turnStyle: PageTurnStyle = .turn
    @State private var state = ReaderState()
    @AppStorage(PageTurnSound.preferenceKey) private var sound = "on"
    @State private var controlsVisible = true
    @State private var lastActivity = Date()
    @State private var copilot: CopilotViewModel?

    var body: some View {
        content
            .frame(minWidth: 620, minHeight: 480)
            .navigationTitle(state.title.isEmpty ? "George Hall Library" : state.title)
            .navigationSubtitle(state.total > 0 ? "Page \(state.page) of \(state.total)" : "")
            .toolbar { toolbar }
            .toolbar(copilot == nil ? .visible : .hidden, for: .windowToolbar)
            .background(WindowAccessor { state.attach($0) })
            .onAppear { if model.windowOpener == nil { model.windowOpener = openWindow } }
            .background { if copilot == nil { keyCommands } }
            .task(id: model.phase) {
                switch model.phase {
                case .signedIn:
                    await state.load(bookID: bookID, model: model, spread: spread, style: turnStyle)
                case .signedOut:
                    closeCopilot()
                    state.close()
                    state.window?.close()
                case .launching:
                    break
                }
            }
            .task { await autoHideControls() }
            .onChange(of: turnStyle) { _, value in state.setStyle(value) }
            .onChange(of: model.network.isOnline) { _, online in
                if online { copilot?.reconnectIfNeeded() }
            }
            .onDisappear {
                closeCopilot()
                state.close()
            }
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
            if let surface = state.surface {
                ZStack {
                    HostedView(view: surface.view)
                    ReaderControls(state: state, visible: controlsVisible && copilot == nil)
                    if let copilot {
                        CopilotView(model: copilot, onClose: closeCopilot)
                            .transition(.opacity)
                            .zIndex(1)
                    }
                }
                .onContinuousHover { phase in
                    if case .active = phase { showControls() }
                }
            }
        }
    }

    // MARK: Copilot

    private func openCopilot() {
        guard copilot == nil, state.isReady, let userID = model.me?.id else { return }
        let state = self.state
        let viewModel = CopilotViewModel(
            bookID: state.bookUUID.isEmpty ? bookID : state.bookUUID,
            bookTitle: state.title,
            service: CopilotService(api: model.api),
            userID: userID,
            network: model.network,
            cachedSuggestions: state.copilotSuggestions,
            pageContext: { await state.pageContext() },
            openingText: { await state.openingText() })
        viewModel.onSuggestionsLoaded = { state.copilotSuggestions = $0 }
        viewModel.onBookGone = { [model] in
            closeCopilot()
            model.refreshEverything(force: true)
        }
        viewModel.open()
        withAnimation(.easeOut(duration: 0.2)) { copilot = viewModel }
    }

    private func closeCopilot() {
        guard let copilot else { return }
        copilot.cancel()
        withAnimation(.easeIn(duration: 0.15)) { self.copilot = nil }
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
            if controlsVisible, Date().timeIntervalSince(lastActivity) > 2.5 {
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
            Button(action: openCopilot) {
                CopilotLogo(size: 22)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Ask Copilot")
            .accessibilityLabel("Ask Copilot")
            .disabled(!state.isReady)

            Picker("Layout", selection: Binding(get: { state.spread }, set: { state.chooseSpread($0); spread = $0 })) {
                Label("Single Page", systemImage: "rectangle.portrait").tag(1)
                Label("Two Pages", systemImage: "book").tag(2)
                Label("Two Pages, Cover Alone", systemImage: "book.closed").tag(3)
            }
            .pickerStyle(.segmented)
            .help("Single page, two-page spread, or spread with the cover on its own")

            Button {
                sound = sound == "off" ? "on" : "off"
            } label: {
                Label(sound == "off" ? "Turn Sound On" : "Mute Page Sound",
                      systemImage: sound == "off" ? "speaker.slash" : "speaker.wave.2")
            }
            .help(sound == "off" ? "Page-turn sound is off" : "Page-turn sound is on")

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
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 6)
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
