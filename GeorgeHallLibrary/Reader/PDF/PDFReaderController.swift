import AppKit
import PDFKit

/// A PDF view with no copy, select-all, context menu, drag-out or printing.
/// Any text selection is cleared as soon as it is made.
final class SecurePDFView: PDFView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        acceptsDraggedFiles = false
        NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged(_:)),
                                               name: .PDFViewSelectionChanged, object: self)
    }

    @objc private func selectionChanged(_ note: Notification) {
        guard currentSelection != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.clearSelection() }
    }

    override func copy(_ sender: Any?) {}
    override func selectAll(_ sender: Any?) {}
    override func menu(for event: NSEvent) -> NSMenu? { nil }
    override func printView(_ sender: Any?) {}
    override func print(with printInfo: NSPrintInfo, autoRotate doRotate: Bool) {}
    override func print(with printInfo: NSPrintInfo, autoRotate doRotate: Bool, pageScaling scale: PDFPrintScalingMode) {}
}

@MainActor
final class PDFReaderController: NSObject {
    let view = SecurePDFView(frame: .zero)

    /// (page, total) — one-based.
    var onPosition: ((Int, Int) -> Void)?

    override init() {
        super.init()
        view.autoScales = true
        view.displayDirection = .horizontal
        view.displaysPageBreaks = true
        view.backgroundColor = NSColor.windowBackgroundColor
        NotificationCenter.default.addObserver(self, selector: #selector(pageChanged(_:)),
                                               name: .PDFViewPageChanged, object: view)
    }

    func load(_ document: PDFDocument, startPage: Int, spread: Int) {
        view.document = document
        setSpread(spread)
        if startPage > 1, let page = document.page(at: min(startPage, document.pageCount) - 1) {
            view.go(to: page)
        }
        report()
    }

    func setSpread(_ value: Int) {
        view.displayMode = value == 2 ? .twoUp : .singlePage
        view.displaysAsBook = value == 2
        view.autoScales = true
    }

    func next() { view.goToNextPage(nil) }
    func previous() { view.goToPreviousPage(nil) }

    @objc private func pageChanged(_ note: Notification) {
        report()
    }

    private func report() {
        guard let document = view.document, let page = view.currentPage else { return }
        onPosition?(document.index(for: page) + 1, document.pageCount)
    }
}
