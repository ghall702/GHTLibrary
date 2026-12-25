import AppKit
import WebKit

/// Serves the EPUB's files to the web view from memory, through the private
/// `ghlbook://` scheme. Nothing is written to disk.
final class EPUBSchemeHandler: NSObject, WKURLSchemeHandler {
    private let book: EPUBBook

    init(book: EPUBBook) {
        self.book = book
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let path = EPUBBook.path(for: url)
        guard let data = try? book.archive.data(for: path) else {
            let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(Data())
            urlSchemeTask.didFinish()
            return
        }
        var contentType = book.mimeType(forPath: path)
        if contentType.hasPrefix("text/") { contentType += "; charset=utf-8" }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": contentType,
            "Content-Length": String(data.count),
            "Cache-Control": "no-store",
        ])!
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

/// A web view with no context menu, copy, drag-out or printing.
final class SecureWebView: WKWebView {
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        menu.removeAllItems()
    }

    override func menu(for event: NSEvent) -> NSMenu? { nil }

    /// Scroll events go to the page-turn view first.
    var scrollHandler: ((NSEvent) -> Bool)?

    override func scrollWheel(with event: NSEvent) {
        if scrollHandler?(event) == true { return }
        super.scrollWheel(with: event)
    }

    @objc func copy(_ sender: Any?) {}
    @objc func cut(_ sender: Any?) {}
    override func printView(_ sender: Any?) {}

    override func printOperation(with printInfo: NSPrintInfo) -> NSPrintOperation {
        // Printing book content is not allowed: print an empty view instead.
        NSPrintOperation(view: NSView(frame: .zero), printInfo: printInfo)
    }
}

@MainActor
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: EPUBReaderController?

    init(_ target: EPUBReaderController) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.handle(message.body)
    }
}

/// Paginated EPUB reading: each spine item is laid out in CSS columns, one
/// or two to a screen, and turned like pages.
@MainActor
final class EPUBReaderController: NSObject, WKNavigationDelegate {
    let webView: SecureWebView
    private let book: EPUBBook
    private let schemeHandler: EPUBSchemeHandler

    /// (page, total, spine, column) — one-based page across the whole book.
    var onPosition: ((Int, Int, Int, Int) -> Void)?

    /// A tap or swipe inside the page asked for a turn (the surface animates it).
    var onTurnRequest: ((TurnDirection) -> Void)?

    var canGoNext: Bool {
        if spineIndex + 1 < book.spine.count { return true }
        guard let count = chapterCounts[spineIndex] else { return true }
        return column + spread < count
    }

    var canGoPrevious: Bool { spineIndex > 0 || column > 0 }

    /// The text of the chapter on screen, tags stripped, in memory only.
    func chapterText() async -> String? {
        let result = try? await webView.evaluateJavaScript("document.body ? document.body.innerText : ''")
        let text = (result as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    func snapshot() async -> CGImage? {
        // Let the last scroll reach the screen first.
        try? await Task.sleep(for: .milliseconds(30))
        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = true
        let image: NSImage? = await withCheckedContinuation { continuation in
            webView.takeSnapshot(with: config) { image, _ in
                continuation.resume(returning: image)
            }
        }
        return image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private(set) var spineIndex = 0
    private var column = 0
    private var spread = 1
    private var chapterCounts: [Int?]
    private var pending: (column: Int, fragment: String?) = (0, nil)
    private var isLoading = false

    init(book: EPUBBook) {
        self.book = book
        let handler = EPUBSchemeHandler(book: book)
        self.schemeHandler = handler
        self.chapterCounts = Array(repeating: nil, count: book.spine.count)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(handler, forURLScheme: EPUBBook.scheme)
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.preferences.isFraudulentWebsiteWarningEnabled = false
        config.suppressesIncrementalRendering = true
        self.webView = SecureWebView(frame: .zero, configuration: config)
        super.init()

        let controller = config.userContentController
        controller.add(WeakMessageHandler(self), name: "ghl")
        controller.addUserScript(WKUserScript(source: Self.paginationScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        webView.navigationDelegate = self
        webView.allowsMagnification = false
        webView.allowsBackForwardNavigationGestures = false
    }

    /// Blocks every remote load so book content can't reach the network.
    func installContentRules() async {
        let rules = #"[{"trigger":{"url-filter":"^(https?|ftp|wss?|file|blob)://"},"action":{"type":"block"}}]"#
        if let list = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "ghl-epub-offline", encodedContentRuleList: rules) {
            webView.configuration.userContentController.add(list)
        }
    }

    func start(spine: Int, column: Int, spread: Int) {
        self.spread = spread
        show(spine: min(max(0, spine), book.spine.count - 1), column: column)
    }

    private func show(spine index: Int, column: Int, fragment: String? = nil) {
        spineIndex = index
        pending = (column, fragment)
        isLoading = true
        webView.load(URLRequest(url: book.url(forSpine: index)))
    }

    func next() {
        guard !isLoading else { return }
        webView.evaluateJavaScript("window.__ghl ? __ghl.next() : false") { [weak self] result, _ in
            let moved = (result as? Bool) ?? false
            Task { @MainActor in
                guard let self, !moved, self.spineIndex + 1 < self.book.spine.count else { return }
                self.show(spine: self.spineIndex + 1, column: 0)
            }
        }
    }

    func previous() {
        guard !isLoading else { return }
        webView.evaluateJavaScript("window.__ghl ? __ghl.prev() : false") { [weak self] result, _ in
            let moved = (result as? Bool) ?? false
            Task { @MainActor in
                guard let self, !moved, self.spineIndex > 0 else { return }
                self.show(spine: self.spineIndex - 1, column: -1)
            }
        }
    }

    func setSpread(_ value: Int) {
        guard value != spread else { return }
        spread = value
        webView.evaluateJavaScript("window.__ghl ? (__ghl.relayout(\(value)), true) : false", completionHandler: nil)
    }

    // MARK: Messages from the page

    fileprivate func handle(_ body: Any) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
        switch type {
        case "position":
            guard let col = message["col"] as? Int, let count = message["count"] as? Int else { return }
            column = col
            chapterCounts[spineIndex] = count
            isLoading = false
            report()
        case "turn":
            onTurnRequest?((message["dir"] as? String) == "prev" ? .backward : .forward)
        default:
            break
        }
    }

    private func report() {
        let before = (0..<spineIndex).reduce(0) { $0 + pages(inChapter: $1) }
        let total = (0..<book.spine.count).reduce(0) { $0 + pages(inChapter: $1) }
        let page = before + column + 1
        onPosition?(page, max(total, page), spineIndex, column)
    }

    /// Measured page count, or an estimate from the chapter's size.
    private func pages(inChapter index: Int) -> Int {
        if let measured = chapterCounts[index] { return measured }
        var bytes = 0, pages = 0
        for (i, count) in chapterCounts.enumerated() {
            if let count { bytes += book.spine[i].size; pages += count }
        }
        let bytesPerPage = pages > 0 ? max(500, Double(bytes) / Double(pages)) : 2500
        return max(1, Int((Double(book.spine[index].size) / bytesPerPage).rounded()))
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let fragment = pending.fragment.map { "\"\($0.replacingOccurrences(of: "\"", with: ""))\"" } ?? "null"
        webView.evaluateJavaScript("__ghl.setup(\(spread), \(pending.column), \(fragment)); true", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { return decisionHandler(.cancel) }

        if url.scheme == EPUBBook.scheme {
            guard navigationAction.navigationType == .linkActivated else { return decisionHandler(.allow) }
            // An internal link: go to that chapter (and anchor) ourselves.
            let path = EPUBBook.path(for: url)
            if let index = book.spineIndex(forPath: path) {
                show(spine: index, column: 0, fragment: url.fragment)
            }
            return decisionHandler(.cancel)
        }

        if navigationAction.navigationType == .linkActivated, let scheme = url.scheme?.lowercased(),
           scheme == "https" || scheme == "http" || scheme == "mailto" {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        // Never hand book content to a download.
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .cancel)
    }

    // MARK: Pagination script

    private static let paginationScript = #"""
    (function () {
      if (window.__ghl) return;
      const post = (m) => { try { window.webkit.messageHandlers.ghl.postMessage(m); } catch (e) {} };
      const g = {
        pad: 56, spread: 1, col: 0, ready: false, style: null,
        colWidth() { return (window.innerWidth - 2 * this.pad - (this.spread - 1) * 2 * this.pad) / this.spread; },
        step() { return this.colWidth() + 2 * this.pad; },
        apply(spread) {
          this.spread = spread;
          if (!this.style) {
            this.style = document.createElement('style');
            (document.head || document.documentElement).appendChild(this.style);
          }
          this.style.textContent = `
            html { height: 100vh !important; max-height: 100vh !important; margin: 0 !important;
                   padding: 44px ${this.pad}px !important; box-sizing: border-box !important;
                   overflow: hidden !important; column-count: ${spread} !important;
                   column-gap: ${2 * this.pad}px !important; column-fill: auto !important; }
            body { margin: 0 !important; padding: 0 !important; overflow: visible !important; }
            * { -webkit-user-select: none !important; user-select: none !important;
                -webkit-user-drag: none !important; -webkit-touch-callout: none !important; }
            img, svg, video { max-width: 100% !important; max-height: calc(100vh - 88px) !important;
                              object-fit: contain; break-inside: avoid; }
            @media print { html, body { display: none !important; } }
          `;
        },
        count() {
          return Math.max(1, Math.round(document.documentElement.scrollWidth / this.step()));
        },
        go(col) {
          const n = this.count();
          col = Math.max(0, Math.min(n - 1, col));
          col = col - (col % this.spread);
          this.col = col;
          window.scrollTo(col * this.step(), 0);
          post({ type: 'position', col: this.col, count: n });
          return true;
        },
        next() { if (this.col + this.spread < this.count()) { this.go(this.col + this.spread); return true; } return false; },
        prev() { if (this.col > 0) { this.go(this.col - this.spread); return true; } return false; },
        setup(spread, col, fragment) {
          this.apply(spread);
          this.ready = true;
          if (fragment) {
            const el = document.getElementById(fragment);
            if (el) { return this.go(Math.floor((el.getBoundingClientRect().left + window.scrollX) / this.step())); }
          }
          return this.go(col < 0 ? this.count() - 1 : col);
        },
        relayout(spread) {
          const fraction = this.col / Math.max(1, this.count());
          this.apply(spread);
          return this.go(Math.round(fraction * this.count()));
        }
      };
      window.__ghl = g;
      g.apply(1);
      window.addEventListener('resize', () => { if (g.ready) g.relayout(g.spread); });
      window.addEventListener('load', () => { if (g.ready) g.go(g.col); });
      if (document.fonts) document.fonts.ready.then(() => { if (g.ready) g.go(g.col); });
      ['contextmenu', 'copy', 'cut', 'dragstart', 'selectstart'].forEach((t) =>
        document.addEventListener(t, (e) => e.preventDefault(), true));
      window.print = function () {};
      // Scrolling is handled natively, never by the page.
      window.addEventListener('wheel', (e) => e.preventDefault(), { passive: false });

      // Taps and swipes: one recogniser, the library website's thresholds.
      let ps = null;
      document.addEventListener('pointerdown', (e) => {
        if (!e.isPrimary) return;
        ps = { x: e.clientX, y: e.clientY, t: performance.now(), target: e.target };
      }, true);
      document.addEventListener('pointercancel', () => { ps = null; }, true);
      document.addEventListener('pointerup', (e) => {
        if (!ps || !e.isPrimary) return;
        const s = ps; ps = null;
        const dx = e.clientX - s.x, dy = e.clientY - s.y;
        const elapsed = Math.max(performance.now() - s.t, 1);
        const w = window.innerWidth;
        if (Math.abs(dx) < 10 && Math.abs(dy) < 10) {
          const t = s.target;
          if (t && t.closest && t.closest('a, button, input, select, textarea, [role="button"]')) return;
          const fx = e.clientX / w;
          if (fx >= 0.7) post({ type: 'turn', dir: 'next' });
          else if (fx <= 0.3) post({ type: 'turn', dir: 'prev' });
          return;
        }
        if (Math.abs(dx) <= Math.abs(dy)) return;
        const far = Math.abs(dx) > w * 0.18;
        const quick = Math.abs(dx) / elapsed > 0.4 && Math.abs(dx) > 24;
        if (far || quick) post({ type: 'turn', dir: dx < 0 ? 'next' : 'prev' });
      }, true);
    })();
    """#
}
