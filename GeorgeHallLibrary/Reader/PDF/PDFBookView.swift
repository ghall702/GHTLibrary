import AppKit
import PDFKit
import QuartzCore

/// Renders a PDF as a book and turns its pages with a paper fold that follows
/// the hand.
///
/// - Grab a page and drag: the fold, the revealed page, the moving crease and
///   the shadows track the pointer continuously, in either direction. Let go
///   past half a page (or flick) to finish, otherwise the page settles back.
/// - Clicks on a page, toolbar buttons and keys play a 700 ms turn.
/// - Pages keep their own proportions inside a consistent book slot.
/// - Only pages near the current one are rendered (a bounded cache).
///
/// Mouse, touch screens and smartboards all arrive as one stream of pointer
/// events, handled by one tracker, so a turn is never committed twice.
/// The view is layer-hosting: it owns a tree of Core Animation layers and has
/// no subviews, no text selection, no menu and no drag-out.
@MainActor
final class PDFBookView: NSView, ReaderSurface {
    // MARK: Public

    var view: NSView { self }
    var style: PageTurnStyle = .turn
    /// (page, total) — one-based; the first page on screen.
    var onPosition: ((Int, Int) -> Void)?

    let document: PDFDocument
    let pageCount: Int

    // MARK: Layout state

    private struct Spread: Equatable {
        var left: Int?
        var right: Int?
        var pages: [Int] { [left, right].compactMap { $0 } }
    }

    private let cgDocument: CGPDFDocument?
    private let pageSizes: [CGSize]
    private let aspect: CGFloat
    private var spreadSetting = 1
    private var twoUp = false
    private var spreads: [Spread] = []
    private var spreadIndex = 0
    /// The first page on screen, kept across relayouts (and before the first one).
    private var anchorPage = 0
    private var slot = CGSize(width: 1, height: 1)
    private var bookRect = CGRect.zero
    private var spineX: CGFloat = 0

    // MARK: Zoom

    private var zoom: CGFloat = 1
    private var pan = CGPoint.zero

    // MARK: Rendering

    private var images: [Int: CGImage] = [:]
    private var renderScale: CGFloat = 2
    private var renderGeneration = 0
    private var pending: Set<Int> = []
    nonisolated private static let renderQueue = DispatchQueue(label: "library.pdf-render", qos: .userInitiated)
    private static let cacheRadius = 3

    // MARK: Layers

    private let root = CALayer()
    private let content = CALayer()
    private let shadowSoft = CALayer()
    private let shadowTight = CALayer()
    private let leftRest = CALayer()
    private let rightRest = CALayer()
    private let spine = CAGradientLayer()

    private let foldRoot = CALayer()
    private let fStaticLeft = CALayer()
    private let fUnder = CALayer()
    private let fCastBox = CALayer()
    private let fCastMask = CAShapeLayer()
    private let fCast = CAGradientLayer()
    private let fFront = CALayer()
    private let fFrontMask = CAShapeLayer()
    private let fFlapDrop = CAShapeLayer()
    private let fFlap = CALayer()
    private let fFlapImage = CALayer()
    private let fFlapSeeThrough = CALayer()
    private let fFlapMask = CAShapeLayer()
    private let fCreaseBox = CALayer()
    private let fCreaseMask = CAShapeLayer()
    private let fCrease = CAGradientLayer()

    nonisolated private static let paper = CGColor(red: 0.992, green: 0.980, blue: 0.957, alpha: 1)
    nonisolated private static let shadowInk = CGColor(red: 0.12, green: 0.15, blue: 0.22, alpha: 1)

    // MARK: Turning state

    /// One turning leaf, in sheet coordinates: origin at the top of the spine,
    /// y down, the leaf's resting front at x ∈ [0, W].
    private struct Fold {
        let direction: TurnDirection
        let target: Int
        let corner: CGPoint
        var point: CGPoint
        var offset: CGPoint
    }

    private struct FoldAnimation {
        let start: CFTimeInterval
        let duration: CFTimeInterval
        let complete: Bool
        let position: (CGFloat) -> CGPoint
    }

    private var fold: Fold?
    private var animation: FoldAnimation?
    private var frameLink: CADisplayLink?

    private enum Drag {
        case none
        case pending(start: CGPoint, time: TimeInterval)
        case turning(start: CGPoint)
        case panning(last: CGPoint)
        case ignored
    }

    private var drag = Drag.none
    private var samples: [(time: TimeInterval, x: CGFloat)] = []

    // Trackpad
    private var scrollTracking = false
    private var scrollTranslation: CGFloat = 0
    private var scrollGrab = CGPoint.zero
    private var swallowMomentumUntil = Date.distantPast
    private var wheelAccumulator: CGFloat = 0
    private var wheelCooldownUntil = Date.distantPast

    // MARK: Init

    init(document: PDFDocument, data: Data) {
        self.document = document
        self.pageCount = max(0, document.pageCount)
        self.cgDocument = CGDataProvider(data: data as CFData).flatMap { CGPDFDocument($0) }

        var sizes: [CGSize] = []
        for index in 0..<pageCount {
            sizes.append(Self.effectiveSize(of: document.page(at: index)))
        }
        pageSizes = sizes
        let ratios = sizes.prefix(80).map { $0.width / max($0.height, 1) }.sorted()
        aspect = ratios.isEmpty ? 0.707 : min(max(ratios[ratios.count / 2], 0.3), 3)

        super.init(frame: .zero)
        buildLayers()
        PageTurnSound.shared.preload()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Book page")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func menu(for event: NSEvent) -> NSMenu? { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private static func effectiveSize(of page: PDFPage?) -> CGSize {
        guard let page else { return CGSize(width: 595, height: 842) }
        let box = page.bounds(for: .cropBox)
        let rotated = page.rotation % 180 != 0
        let size = rotated ? CGSize(width: box.height, height: box.width) : box.size
        return CGSize(width: max(size.width, 1), height: max(size.height, 1))
    }

    private func buildLayers() {
        root.isGeometryFlipped = true
        root.masksToBounds = true
        layer = root
        wantsLayer = true
        updateBackground()

        root.addSublayer(content)
        for shadow in [shadowSoft, shadowTight] {
            shadow.shadowColor = Self.shadowInk
            content.addSublayer(shadow)
        }
        shadowSoft.shadowOpacity = 0.35
        shadowSoft.shadowRadius = 12
        shadowSoft.shadowOffset = .zero
        shadowTight.shadowOpacity = 0.12
        shadowTight.shadowRadius = 1.5
        shadowTight.shadowOffset = .zero

        for page in [leftRest, rightRest] {
            page.contentsGravity = .resize
            page.backgroundColor = Self.paper
            content.addSublayer(page)
        }

        spine.startPoint = CGPoint(x: 0, y: 0.5)
        spine.endPoint = CGPoint(x: 1, y: 0.5)
        spine.colors = [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0.10), CGColor(gray: 0, alpha: 0)]
        content.addSublayer(spine)

        foldRoot.isHidden = true
        content.addSublayer(foldRoot)
        for layer in [fStaticLeft, fUnder, fFront, fFlapImage, fFlapSeeThrough] {
            layer.contentsGravity = .resize
            layer.backgroundColor = Self.paper
        }
        foldRoot.addSublayer(fStaticLeft)
        foldRoot.addSublayer(fUnder)

        fCast.startPoint = CGPoint(x: 0, y: 0.5)
        fCast.endPoint = CGPoint(x: 1, y: 0.5)
        fCast.colors = [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)]
        fCast.anchorPoint = CGPoint(x: 0, y: 0.5)
        fCastBox.mask = fCastMask
        fCastBox.addSublayer(fCast)
        foldRoot.addSublayer(fCastBox)

        fFront.mask = fFrontMask
        foldRoot.addSublayer(fFront)

        fFlapDrop.fillColor = Self.paper
        fFlapDrop.shadowColor = Self.shadowInk
        fFlapDrop.shadowRadius = 7
        fFlapDrop.shadowOffset = .zero
        foldRoot.addSublayer(fFlapDrop)

        fFlap.anchorPoint = .zero
        fFlap.mask = fFlapMask
        fFlap.addSublayer(fFlapImage)
        fFlapSeeThrough.opacity = 0.10
        fFlapSeeThrough.backgroundColor = nil
        fFlap.addSublayer(fFlapSeeThrough)
        foldRoot.addSublayer(fFlap)

        fCrease.startPoint = CGPoint(x: 0, y: 0.5)
        fCrease.endPoint = CGPoint(x: 1, y: 0.5)
        fCrease.colors = [CGColor(gray: 0, alpha: 0.9), CGColor(gray: 0, alpha: 0.25), CGColor(gray: 0, alpha: 0)]
        fCrease.locations = [0, 0.35, 1]
        fCrease.anchorPoint = CGPoint(x: 0, y: 0.5)
        fCreaseBox.mask = fCreaseMask
        fCreaseBox.addSublayer(fCrease)
        foldRoot.addSublayer(fCreaseBox)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            root.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        relayout()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    // MARK: Public API

    func load(startPage: Int, spread: Int) {
        spreadSetting = spread
        relayout()
        jump(toPage: max(1, startPage))
    }

    func setSpread(_ value: Int) {
        guard value != spreadSetting else { return }
        spreadSetting = value
        relayout()
    }

    /// A direct jump: no animation and no sound.
    func jump(toPage page: Int) {
        finishImmediately()
        let index = min(max(page - 1, 0), max(pageCount - 1, 0))
        anchorPage = index
        spreadIndex = spreads.firstIndex { $0.pages.contains(index) } ?? 0
        showRest()
        report()
    }

    func turn(_ direction: TurnDirection) {
        finishImmediately()
        guard let target = targetSpread(direction) else { return }
        if style == .instant || NSWorkspace.shared.reducesMotion {
            complete(at: target)
            return
        }
        let W = slot.width, H = slot.height
        let corner = CGPoint(x: W, y: H)
        let start = direction == .forward ? corner : CGPoint(x: -W, y: H)
        guard beginFold(direction, target: target, corner: corner, point: start, offset: .zero) else { return }
        let lift = H * 0.14
        let path: (CGFloat) -> CGPoint = { t in
            let x = W - 2 * W * t
            return CGPoint(x: x, y: H - lift * sin(.pi * t))
        }
        let forward = direction == .forward
        animate(duration: 0.7, complete: true) { u in
            let e = Self.easeInOut(u)
            return path(forward ? e : 1 - e)
        }
    }

    func pageContext() async -> CopilotPageContext {
        let pages = spreads.indices.contains(spreadIndex) ? spreads[spreadIndex].pages : []
        var text = pages.compactMap { document.page(at: $0)?.string }.joined(separator: "\n\n")
        text = CopilotText.capped(text.trimmingCharacters(in: .whitespacesAndNewlines), 20_000)
        var image: String?
        if text.count < 40, let picture = visibleImage() {
            image = PageImageEncoder.dataURL(for: picture)
        }
        return CopilotPageContext(page: pages.first.map { $0 + 1 }, total: pageCount,
                                  text: text.isEmpty ? nil : text, imageDataURL: image)
    }

    func openingText() async -> String? {
        var text = ""
        for index in 0..<min(pageCount, 12) {
            if let string = document.page(at: index)?.string { text += string + "\n" }
            if text.count >= 4000 { break }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : CopilotText.capped(trimmed, 4000)
    }

    /// The visible page(s) side by side, for a picture book's Copilot question.
    private func visibleImage() -> CGImage? {
        guard spreads.indices.contains(spreadIndex) else { return nil }
        let spread = spreads[spreadIndex]
        let pages: [CGImage?] = twoUp ? [image(spread.left), image(spread.right)] : [image(spread.right)]
        let present = pages.compactMap { $0 }
        guard let first = present.first else { return nil }
        if present.count == 1 { return first }
        let w = first.width, h = first.height
        guard let context = CGContext(data: nil, width: w * 2, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return first }
        context.setFillColor(Self.paper)
        context.fill(CGRect(x: 0, y: 0, width: w * 2, height: h))
        for (i, page) in pages.enumerated() {
            if let page { context.draw(page, in: CGRect(x: i * w, y: 0, width: w, height: h)) }
        }
        return context.makeImage()
    }

    // MARK: Layout

    private func relayout() {
        guard bounds.width > 10, bounds.height > 10, pageCount > 0 else { return }
        finishImmediately()
        let currentPage = anchorPage

        // Two pages only when chosen and the window is wide enough.
        twoUp = spreadSetting >= 2 && bounds.width > 700
        spreads = buildSpreads()
        spreadIndex = spreads.firstIndex { $0.pages.contains(currentPage) } ?? 0

        let margin: CGFloat = bounds.width < 700 ? 16 : 32
        var available = bounds.insetBy(dx: margin, dy: margin)
        // Room below the book for the page counter, so it never covers a page.
        available.size.height -= 16
        let bookAspect = aspect * (twoUp ? 2 : 1)
        var size = CGSize(width: available.width, height: available.width / bookAspect)
        if size.height > available.height {
            size = CGSize(width: available.height * bookAspect, height: available.height)
        }
        size.width = max(1, size.width.rounded())
        size.height = max(1, size.height.rounded())
        let newSlot = CGSize(width: (twoUp ? size.width / 2 : size.width).rounded(), height: size.height)
        bookRect = CGRect(x: (bounds.width - size.width) / 2, y: available.minY + (available.height - size.height) / 2,
                          width: size.width, height: size.height).integral
        spineX = twoUp ? bookRect.midX : bookRect.minX

        let scale = min(window?.backingScaleFactor ?? 2, 2) * 1.25 * zoom
        if newSlot != slot || abs(scale - renderScale) > 0.01 {
            slot = newSlot
            renderScale = min(scale, 6)
            images.removeAll()
            pending.removeAll()
            renderGeneration += 1
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.bounds = bounds
        content.position = CGPoint(x: bounds.midX, y: bounds.midY)
        applyZoom()
        foldRoot.frame = CGRect(x: spineX, y: bookRect.minY, width: slot.width, height: slot.height)
        let sheet = CGRect(origin: .zero, size: slot)
        fStaticLeft.frame = sheet.offsetBy(dx: -slot.width, dy: 0)
        fUnder.frame = sheet
        fFront.frame = sheet
        fFrontMask.frame = sheet
        fCastBox.frame = CGRect(x: -slot.width, y: 0, width: slot.width * 2, height: slot.height)
        fCastMask.frame = fCastBox.bounds
        fFlap.bounds = sheet
        fFlap.position = .zero
        fFlapImage.frame = sheet
        fFlapSeeThrough.bounds = sheet
        fFlapSeeThrough.position = CGPoint(x: sheet.midX, y: sheet.midY)
        fFlapSeeThrough.transform = CATransform3DMakeScale(-1, 1, 1)
        fFlapMask.frame = sheet
        fCreaseBox.frame = fCastBox.frame
        fCreaseMask.frame = fCastBox.bounds
        CATransaction.commit()

        showRest()
        report()
    }

    private func buildSpreads() -> [Spread] {
        guard twoUp else { return (0..<pageCount).map { Spread(left: nil, right: $0) } }
        var result: [Spread] = []
        var index = 0
        if spreadSetting == 3 {
            // The front cover on its own, on the right.
            result.append(Spread(left: nil, right: 0))
            index = 1
        }
        while index < pageCount {
            result.append(Spread(left: index, right: index + 1 < pageCount ? index + 1 : nil))
            index += 2
        }
        return result
    }

    private func pageRect(left: Bool) -> CGRect {
        CGRect(x: left ? spineX - slot.width : spineX, y: bookRect.minY, width: slot.width, height: slot.height)
    }

    /// The resting book: current spread, shadow and spine.
    private func showRest() {
        guard spreads.indices.contains(spreadIndex) else { return }
        let spread = spreads[spreadIndex]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        leftRest.frame = pageRect(left: true)
        rightRest.frame = pageRect(left: false)
        leftRest.contents = image(spread.left)
        rightRest.contents = image(spread.right)
        leftRest.isHidden = spread.left == nil || !twoUp
        rightRest.isHidden = spread.right == nil

        var shape = CGRect.null
        if !leftRest.isHidden { shape = shape.union(leftRest.frame) }
        if !rightRest.isHidden { shape = shape.union(rightRest.frame) }
        for shadow in [shadowSoft, shadowTight] {
            shadow.frame = content.bounds
            shadow.shadowPath = shape.isNull ? nil : CGPath(rect: shape, transform: nil)
        }
        spine.isHidden = !(twoUp && spread.left != nil && spread.right != nil)
        spine.frame = CGRect(x: spineX - 22, y: bookRect.minY, width: 44, height: slot.height)
        CATransaction.commit()
        prefetch()
    }

    private func report() {
        guard spreads.indices.contains(spreadIndex), let first = spreads[spreadIndex].pages.first else { return }
        onPosition?(first + 1, pageCount)
    }

    // MARK: Page images (bounded cache)

    private func image(_ index: Int?) -> CGImage? {
        guard let index, index >= 0, index < pageCount else { return nil }
        if let cached = images[index] { return cached }
        // Needed right now: render on the spot.
        guard let page = cgDocument?.page(at: index + 1) else { return nil }
        let rendered = Self.render(PageBox(page: page), number: index + 1, slot: slot, scale: renderScale)
        images[index] = rendered
        return rendered
    }

    private func prefetch() {
        guard spreads.indices.contains(spreadIndex) else { return }
        let current = spreads[spreadIndex].pages
        guard let low = current.min(), let high = current.max() else { return }
        let keep = max(0, low - Self.cacheRadius)...min(pageCount - 1, high + Self.cacheRadius)
        for key in images.keys where !keep.contains(key) { images[key] = nil }

        let generation = renderGeneration
        let slot = self.slot, scale = renderScale
        let order = keep.sorted { abs($0 - low) < abs($1 - low) }
        for index in order where images[index] == nil && !pending.contains(index) {
            guard let page = cgDocument?.page(at: index + 1) else { continue }
            pending.insert(index)
            let box = PageBox(page: page)
            Self.renderQueue.async { [weak self] in
                let rendered = Self.render(box, number: index + 1, slot: slot, scale: scale)
                let delivery = ImageBox(image: rendered)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.renderGeneration == generation else { return }
                        self.pending.remove(index)
                        if self.images[index] == nil, let image = delivery.image { self.images[index] = image }
                    }
                }
            }
        }
    }

    private struct PageBox: @unchecked Sendable { let page: CGPDFPage }
    private struct ImageBox: @unchecked Sendable { let image: CGImage? }
    nonisolated private static let drawLock = NSLock()

    /// Draws one page onto warm paper, fitted proportionally and centred in
    /// the slot (never stretched), with a small page number at the bottom right.
    nonisolated private static func render(_ box: PageBox, number: Int, slot: CGSize, scale: CGFloat) -> CGImage? {
        let width = Int((slot.width * scale).rounded()), height = Int((slot.height * scale).rounded())
        guard width > 0, height > 0, width * height < 60_000_000,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let page = box.page
        context.setFillColor(paper)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let crop = page.getBoxRect(.cropBox)
        let rotation = ((page.rotationAngle % 360) + 360) % 360
        let rotated = rotation % 180 != 0
        let pw = rotated ? crop.height : crop.width
        let ph = rotated ? crop.width : crop.height
        let W = CGFloat(width), H = CGFloat(height)
        let fit = min(W / max(pw, 1), H / max(ph, 1))

        drawLock.lock()
        context.saveGState()
        context.interpolationQuality = .high
        context.translateBy(x: W / 2, y: H / 2)
        context.rotate(by: -CGFloat(rotation) * .pi / 180)
        context.scaleBy(x: fit, y: fit)
        context.translateBy(x: -crop.midX, y: -crop.midY)
        context.clip(to: crop)
        context.drawPDFPage(page)
        context.restoreGState()
        drawLock.unlock()

        // Page number: 10 pt, bottom right.
        let font = CTFontCreateWithName("Helvetica" as CFString, 10 * scale, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.45, alpha: 0.9),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(number)", attributes: attributes))
        let bounds = CTLineGetImageBounds(line, context)
        context.textPosition = CGPoint(x: W - bounds.width - 8 * scale, y: 6 * scale)
        CTLineDraw(line, context)
        return context.makeImage()
    }

    // MARK: Turning

    private func targetSpread(_ direction: TurnDirection) -> Int? {
        let target = spreadIndex + (direction == .forward ? 1 : -1)
        return spreads.indices.contains(target) ? target : nil
    }

    /// Sets up the fold layers for the leaf that turns between two spreads.
    @discardableResult
    private func beginFold(_ direction: TurnDirection, target: Int, corner: CGPoint, point: CGPoint,
                           offset: CGPoint) -> Bool {
        // The leaf is always described as turning forward from `a` to `b`;
        // a backward turn runs the same leaf in reverse.
        let a = direction == .forward ? spreads[spreadIndex] : spreads[target]
        let b = direction == .forward ? spreads[target] : spreads[spreadIndex]
        let front = image(a.right)
        let under = image(b.right)
        let back = twoUp ? image(b.left) : nil

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fStaticLeft.contents = twoUp ? image(a.left) : nil
        fStaticLeft.isHidden = !twoUp || a.left == nil
        fUnder.contents = under
        fUnder.isHidden = b.right == nil
        fFront.contents = front
        fFront.isHidden = a.right == nil
        fFlapImage.contents = back
        // A single page has no facing page: show the back of the paper with
        // a faint show-through of the front.
        fFlapSeeThrough.contents = back == nil ? front : nil
        fFlapSeeThrough.isHidden = back != nil
        leftRest.isHidden = true
        rightRest.isHidden = true
        spine.isHidden = true
        foldRoot.isHidden = false
        for shadow in [shadowSoft, shadowTight] {
            var shape = pageRect(left: false)
            if twoUp { shape = shape.union(pageRect(left: true)) }
            shadow.shadowPath = CGPath(rect: shape, transform: nil)
        }
        CATransaction.commit()

        fold = Fold(direction: direction, target: target, corner: corner, point: point, offset: offset)
        applyFold()
        return true
    }

    private func setFoldPoint(_ point: CGPoint) {
        guard var current = fold else { return }
        current.point = constrain(point, corner: current.corner)
        fold = current
        applyFold()
    }

    /// Keeps the spine edge of the leaf attached: neither spine end may move.
    private func constrain(_ point: CGPoint, corner: CGPoint) -> CGPoint {
        let W = slot.width, H = slot.height
        var p = CGPoint(x: min(max(point.x, -W), W), y: point.y)
        for _ in 0..<2 {
            for anchor in [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: H)] {
                let limit = hypot(corner.x - anchor.x, corner.y - anchor.y)
                let dx = p.x - anchor.x, dy = p.y - anchor.y
                let distance = hypot(dx, dy)
                if distance > limit, distance > 0 {
                    p = CGPoint(x: anchor.x + dx * limit / distance, y: anchor.y + dy * limit / distance)
                }
            }
        }
        return p
    }

    /// Positions every fold layer for the current corner point.
    private func applyFold() {
        guard let fold else { return }
        let W = slot.width, H = slot.height
        let C = fold.corner, M = fold.point
        let dx = C.x - M.x, dy = C.y - M.y
        let length = hypot(dx, dy)
        let sheet = [CGPoint(x: 0, y: 0), CGPoint(x: W, y: 0), CGPoint(x: W, y: H), CGPoint(x: 0, y: H)]

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        guard length > 0.5 else {
            fFrontMask.path = Self.path(sheet)
            for layer in [fFlap, fFlapDrop, fCastBox, fCreaseBox] { layer.isHidden = true }
            return
        }
        for layer in [fFlap, fFlapDrop, fCastBox, fCreaseBox] { layer.isHidden = false }

        // Fold line: the perpendicular bisector of corner → point.
        let n = CGPoint(x: dx / length, y: dy / length)
        let q = CGPoint(x: (C.x + M.x) / 2, y: (C.y + M.y) / 2)
        let side: (CGPoint) -> CGFloat = { ($0.x - q.x) * n.x + ($0.y - q.y) * n.y }
        let kept = Self.clip(sheet) { side($0) }
        let folded = Self.clip(sheet) { -side($0) }
        fFrontMask.path = Self.path(kept)

        // Reflection across the fold line.
        let r11 = 1 - 2 * n.x * n.x, r12 = -2 * n.x * n.y, r22 = 1 - 2 * n.y * n.y
        let k = 2 * (n.x * q.x + n.y * q.y)
        let reflect: (CGPoint) -> CGPoint = {
            CGPoint(x: r11 * $0.x + r12 * $0.y + k * n.x, y: r12 * $0.x + r22 * $0.y + k * n.y)
        }

        // The back of the leaf: its image is laid out mirrored (u = W - x),
        // then reflected. Two reflections make a rotation plus a move.
        fFlap.setAffineTransform(CGAffineTransform(a: -r11, b: -r12, c: r12, d: r22,
                                                   tx: r11 * W + k * n.x, ty: r12 * W + k * n.y))
        fFlapMask.path = Self.path(folded.map { CGPoint(x: W - $0.x, y: $0.y) })
        let flapShape = folded.map(reflect)
        fFlapDrop.path = Self.path(flapShape)

        // Strength fades in as the page lifts and out as it lands.
        let progress = min(1, length / (2 * W))
        let strength = sin(.pi * progress)
        fFlapDrop.shadowOpacity = Float(0.32 * strength)

        let offset = CGPoint(x: W, y: 0) // the shadow boxes start at x = -W
        let angle = atan2(n.y, n.x)
        let band = 2 * (W + H)

        // Shadow the flap casts on the page being revealed.
        fCastMask.path = Self.path(folded.map { CGPoint(x: $0.x + offset.x, y: $0.y) })
        fCast.bounds = CGRect(x: 0, y: 0, width: max(8, min(W * 0.35, length * 0.45 + 8)), height: band)
        fCast.position = CGPoint(x: q.x + offset.x, y: q.y)
        fCast.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        fCast.opacity = Float(0.45 * strength)

        // Crease shading on the flap itself.
        fCreaseMask.path = Self.path(flapShape.map { CGPoint(x: $0.x + offset.x, y: $0.y) })
        fCrease.bounds = CGRect(x: 0, y: 0, width: max(6, min(W * 0.22, length * 0.3 + 6)), height: band)
        fCrease.position = CGPoint(x: q.x + offset.x, y: q.y)
        fCrease.setAffineTransform(CGAffineTransform(rotationAngle: angle + .pi))
        fCrease.opacity = Float(0.28 * strength)
    }

    /// Keeps the part of a convex polygon where `value` ≤ 0.
    private static func clip(_ polygon: [CGPoint], _ value: (CGPoint) -> CGFloat) -> [CGPoint] {
        var result: [CGPoint] = []
        for i in polygon.indices {
            let current = polygon[i]
            let previous = polygon[(i + polygon.count - 1) % polygon.count]
            let vc = value(current), vp = value(previous)
            if vc <= 0 {
                if vp > 0 { result.append(intersect(previous, current, vp, vc)) }
                result.append(current)
            } else if vp <= 0 {
                result.append(intersect(previous, current, vp, vc))
            }
        }
        return result
    }

    private static func intersect(_ a: CGPoint, _ b: CGPoint, _ va: CGFloat, _ vb: CGFloat) -> CGPoint {
        let t = va / (va - vb)
        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    private static func path(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        path.closeSubpath()
        return path
    }

    private static func easeInOut(_ t: CGFloat) -> CGFloat {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    private static func easeOut(_ t: CGFloat) -> CGFloat {
        1 - pow(1 - t, 3)
    }

    // MARK: Animation

    private func animate(duration: CFTimeInterval, complete: Bool, position: @escaping (CGFloat) -> CGPoint) {
        animation = FoldAnimation(start: CACurrentMediaTime(), duration: max(duration, 0.05),
                                  complete: complete, position: position)
        if frameLink == nil {
            let link = self.displayLink(target: self, selector: #selector(step(_:)))
            link.add(to: .main, forMode: .common)
            frameLink = link
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let animation else { return stopDisplayLink() }
        let u = min(1, CGFloat((CACurrentMediaTime() - animation.start) / animation.duration))
        setFoldPoint(animation.position(u))
        if u >= 1 { endAnimation() }
    }

    private func stopDisplayLink() {
        frameLink?.invalidate()
        frameLink = nil
    }

    private func endAnimation() {
        guard let animation, let fold else {
            self.animation = nil
            stopDisplayLink()
            return
        }
        self.animation = nil
        stopDisplayLink()
        // A backward turn completes when the leaf lies flat on the right.
        let turned = animation.complete
        endFold()
        if turned { complete(at: fold.target) }
    }

    /// Lands on a spread after a turn: then the sound plays.
    private func complete(at target: Int) {
        spreadIndex = target
        anchorPage = spreads[target].pages.first ?? anchorPage
        showRest()
        report()
        PageTurnSound.shared.play()
    }

    private func endFold() {
        fold = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        foldRoot.isHidden = true
        CATransaction.commit()
        showRest()
    }

    /// Ends any turn in progress at once (a new turn, a resize, a jump).
    private func finishImmediately() {
        if let animation {
            let complete = animation.complete
            self.animation = nil
            stopDisplayLink()
            let target = fold?.target
            endFold()
            if complete, let target { self.complete(at: target) }
        } else if fold != nil {
            endFold()
        }
        if case .turning = drag { drag = .ignored }
    }

    /// Finishes or settles back after a drag, from wherever the page is.
    private func release(commit: Bool) {
        guard let fold else { return }
        let W = slot.width
        let flatRight = CGPoint(x: W, y: fold.corner.y)
        let flatLeft = CGPoint(x: -W, y: fold.corner.y)
        let target: CGPoint
        switch (fold.direction, commit) {
        case (.forward, true), (.backward, false): target = flatLeft
        case (.forward, false), (.backward, true): target = flatRight
        }
        let from = fold.point
        // Shorter remaining distance, shorter animation.
        let remaining = hypot(target.x - from.x, target.y - from.y) / (2 * W)
        let duration = min(0.7, max(0.12, 0.7 * Double(remaining)))
        animate(duration: duration, complete: commit) { u in
            let e = Self.easeOut(u)
            return CGPoint(x: from.x + (target.x - from.x) * e, y: from.y + (target.y - from.y) * e)
        }
    }

    // MARK: Pointer (mouse, touch screen, smartboard)

    private func contentPoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        return CGPoint(x: c.x + (p.x - c.x - pan.x) / zoom, y: c.y + (p.y - c.y - pan.y) / zoom)
    }

    private func sheetPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - spineX, y: p.y - bookRect.minY)
    }

    override func mouseDown(with event: NSEvent) {
        let p = contentPoint(event)
        drag = .pending(start: p, time: event.timestamp)
        samples = [(event.timestamp, p.x)]
    }

    override func mouseDragged(with event: NSEvent) {
        let p = contentPoint(event)
        samples.append((event.timestamp, p.x))
        if samples.count > 8 { samples.removeFirst(samples.count - 8) }

        switch drag {
        case let .pending(start, _):
            let dx = p.x - start.x, dy = p.y - start.y
            guard hypot(dx, dy) >= 10 else { return } // under 10 pt it is still a tap
            if abs(dy) > abs(dx) {
                drag = zoom > 1.01 ? .panning(last: convert(event.locationInWindow, from: nil)) : .ignored
                return
            }
            let direction: TurnDirection = dx < 0 ? .forward : .backward
            finishImmediately()
            guard let target = targetSpread(direction), style != .instant, !NSWorkspace.shared.reducesMotion else {
                // No page that way, or animation off: a decisive drag still turns, on release.
                drag = targetSpread(direction) == nil ? .ignored : .turning(start: start)
                return
            }
            let W = slot.width, H = slot.height
            let grab = sheetPoint(start)
            let corner = CGPoint(x: W, y: min(max(grab.y, 0), H))
            let origin = direction == .forward ? corner : CGPoint(x: -W, y: corner.y)
            let offset = CGPoint(x: origin.x - grab.x, y: origin.y - grab.y)
            beginFold(direction, target: target, corner: corner, point: origin, offset: offset)
            drag = .turning(start: start)
            setFoldPoint(foldPoint(for: p))
        case .turning:
            if fold != nil { setFoldPoint(foldPoint(for: p)) }
        case let .panning(last):
            let now = convert(event.locationInWindow, from: nil)
            pan.x += now.x - last.x
            pan.y += now.y - last.y
            drag = .panning(last: now)
            applyZoom()
        case .none, .ignored:
            break
        }
    }

    private func foldPoint(for contentPoint: CGPoint) -> CGPoint {
        guard let fold else { return .zero }
        let s = sheetPoint(contentPoint)
        return CGPoint(x: s.x + fold.offset.x, y: s.y + fold.offset.y)
    }

    override func mouseUp(with event: NSEvent) {
        let p = contentPoint(event)
        defer { drag = .none }
        switch drag {
        case let .pending(start, time):
            // A click on a page turns it: right page forward, left page back.
            guard hypot(p.x - start.x, p.y - start.y) < 10, event.timestamp - time < 0.8 else { return }
            let middle = twoUp ? spineX : bookRect.midX
            turn(p.x >= middle ? .forward : .backward)
        case let .turning(start):
            let travel = p.x - start.x
            let velocity = horizontalVelocity() // points per millisecond
            if let fold {
                let sign: CGFloat = fold.direction == .forward ? -1 : 1
                let past = travel * sign > slot.width * 0.5
                let flick = velocity * sign > 0.4 && travel * sign > 30
                let flickedBack = velocity * sign < -0.4
                release(commit: (past || flick) && !flickedBack)
            } else {
                // Animation off: turn instantly on a decisive drag.
                let direction: TurnDirection = travel < 0 ? .forward : .backward
                if abs(travel) > 30 { turn(direction) }
            }
        case .panning, .none, .ignored:
            break
        }
    }

    private func horizontalVelocity() -> CGFloat {
        guard let last = samples.last else { return 0 }
        let recent = samples.filter { last.time - $0.time <= 0.1 }
        guard let first = recent.first, last.time > first.time else { return 0 }
        return (last.x - first.x) / CGFloat((last.time - first.time) * 1000)
    }

    // MARK: Trackpad, wheel and pinch

    override func scrollWheel(with event: NSEvent) {
        if !event.momentumPhase.isEmpty {
            if Date() < swallowMomentumUntil { return }
            if zoom > 1.01 { panBy(event) }
            return
        }
        let horizontal = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)

        // Zoomed in: two-finger scrolling moves around the page.
        if zoom > 1.01 {
            panBy(event)
            return
        }

        let raw = horizontal ? event.scrollingDeltaX : event.scrollingDeltaY
        let finger = event.isDirectionInvertedFromDevice ? raw : -raw

        if !event.phase.isEmpty {
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                scrollTracking = true
                scrollTranslation = 0
                samples = [(event.timestamp, 0)]
                return
            }
            guard scrollTracking else { return }
            if event.phase.contains(.changed) {
                scrollTranslation += finger
                samples.append((event.timestamp, scrollTranslation))
                if samples.count > 8 { samples.removeFirst(samples.count - 8) }
                if fold == nil, animation == nil {
                    guard abs(scrollTranslation) > 4 else { return }
                    let direction: TurnDirection = scrollTranslation < 0 ? .forward : .backward
                    guard let target = targetSpread(direction) else {
                        scrollTracking = false
                        swallowMomentumUntil = Date().addingTimeInterval(1)
                        return
                    }
                    if style == .instant || NSWorkspace.shared.reducesMotion {
                        turn(direction)
                        scrollTracking = false
                        swallowMomentumUntil = Date().addingTimeInterval(1.2)
                        return
                    }
                    let W = slot.width, H = slot.height
                    let corner = CGPoint(x: W, y: H * 0.8)
                    let origin = direction == .forward ? corner : CGPoint(x: -W, y: corner.y)
                    beginFold(direction, target: target, corner: corner, point: origin, offset: .zero)
                    scrollGrab = origin
                }
                if fold != nil, animation == nil {
                    setFoldPoint(CGPoint(x: scrollGrab.x + scrollTranslation * 1.4, y: scrollGrab.y))
                }
                return
            }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                scrollTracking = false
                swallowMomentumUntil = Date().addingTimeInterval(1.2)
                if let fold, animation == nil {
                    let sign: CGFloat = fold.direction == .forward ? -1 : 1
                    let velocity = horizontalVelocity()
                    let past = scrollTranslation * 1.4 * sign > slot.width * 0.5
                    let flick = velocity * sign > 0.3 && scrollTranslation * sign > 20
                    release(commit: (past || flick) && !event.phase.contains(.cancelled))
                }
            }
            return
        }

        // A mouse wheel, smartboard scroller or clicker: one notch, one page.
        if Date() < wheelCooldownUntil { return }
        wheelAccumulator += finger
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 40 : 0.5
        if abs(wheelAccumulator) >= threshold {
            turn(wheelAccumulator < 0 ? .forward : .backward)
            wheelAccumulator = 0
            wheelCooldownUntil = Date().addingTimeInterval(0.3)
        }
    }

    private func panBy(_ event: NSEvent) {
        pan.x += event.scrollingDeltaX
        pan.y += event.scrollingDeltaY
        applyZoom()
    }

    override func magnify(with event: NSEvent) {
        zoom = min(4, max(1, zoom * (1 + event.magnification)))
        if zoom <= 1.001 {
            zoom = 1
            pan = .zero
        }
        applyZoom()
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            relayout() // re-renders sharper (or smaller) for the new zoom
        }
    }

    override func smartMagnify(with event: NSEvent) {
        zoom = zoom > 1.01 ? 1 : 2
        pan = .zero
        applyZoom()
        relayout()
    }

    private func applyZoom() {
        let maxX = bounds.width * (zoom - 1) / 2, maxY = bounds.height * (zoom - 1) / 2
        pan = CGPoint(x: min(max(pan.x, -maxX), maxX), y: min(max(pan.y, -maxY), maxY))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.setAffineTransform(CGAffineTransform(translationX: pan.x, y: pan.y).scaledBy(x: zoom, y: zoom))
        CATransaction.commit()
    }
}
