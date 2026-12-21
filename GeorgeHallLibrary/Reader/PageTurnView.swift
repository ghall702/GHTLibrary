import AppKit
import QuartzCore

enum TurnDirection {
    case forward
    case backward
}

enum PageTurnStyle: String, CaseIterable, Identifiable {
    case turn
    case slide
    case instant

    var id: String { rawValue }

    var label: String {
        switch self {
        case .turn: "Page Turn"
        case .slide: "Slide"
        case .instant: "Instant"
        }
    }
}

/// A reader (PDF or EPUB) that the page-turn view drives.
@MainActor
protocol PageSource: AnyObject {
    var contentView: NSView { get }
    var canGoNext: Bool { get }
    var canGoPrevious: Bool { get }
    /// Whether an up/down swipe should turn pages (false while a PDF is zoomed in).
    var verticalSwipesTurnPages: Bool { get }
    func goNext()
    func goPrevious()
    /// An in-memory picture of what is on screen now. Never written to disk.
    func snapshot() async -> CGImage?
    /// The source calls this when the visible page has settled.
    var onSettled: (() -> Void)? { get set }
    /// The source passes scroll events here first; return true if handled.
    var onScroll: ((NSEvent) -> Bool)? { get set }
}

/// Hosts a reader and turns its pages with fluid, finger-tracking animation.
///
/// Works with every way a Mac or a smartboard sends input:
/// - drag the page with a finger, pen or mouse (touch screens and smartboards
///   deliver touches as pointer drags), and the page follows;
/// - tap the left or right edge of the page;
/// - two-finger trackpad swipes, tracked live, and mouse wheels;
/// - arrow keys, Page Up/Down and presentation clickers (via the window).
@MainActor
final class PageTurnView: NSView, NSGestureRecognizerDelegate {
    var style: PageTurnStyle = .turn
    var spread = 1 {
        didSet { if spread != oldValue { invalidateCache() } }
    }

    private let source: PageSource
    private let overlay = PassThroughView()
    private var cached: CGImage?
    private var cacheTask: Task<Void, Never>?
    private var session: TurnSession?
    private var settleWaiters: [SettleWaiter] = []

    // Trackpad / wheel state
    private var scrollTracking = false
    private var scrollTranslation: CGFloat = 0
    private var scrollVelocity: CGFloat = 0
    private var lastScrollTime = Date.distantPast
    private var swallowMomentumUntil = Date.distantPast
    private var wheelAccumulator: CGFloat = 0
    private var wheelCooldownUntil = Date.distantPast

    init(source: PageSource) {
        self.source = source
        super.init(frame: .zero)
        wantsLayer = true

        let content = source.contentView
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)

        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        addSubview(overlay)

        let pan = NSPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        pan.delaysPrimaryMouseButtonEvents = false
        addGestureRecognizer(pan)

        let tap = NSClickGestureRecognizer(target: self, action: #selector(handleEdgeTap(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)

        source.onSettled = { [weak self] in self?.pageSettled() }
        source.onScroll = { [weak self] event in self?.handleScroll(event) ?? false }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { invalidateCache() }
    }

    // MARK: Public

    /// An animated turn (buttons, keys, edge taps, mouse wheel).
    func turn(_ direction: TurnDirection) {
        if session != nil { finishImmediately() }
        guard begin(direction) else {
            bounce(direction)
            return
        }
        finish(complete: true, velocity: 0)
    }

    // MARK: Gestures

    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
        guard gestureRecognizer is NSClickGestureRecognizer else { return true }
        let x = convert(event.locationInWindow, from: nil).x
        return x < bounds.width * 0.18 || x > bounds.width * 0.82
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: NSGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? NSPanGestureRecognizer else { return true }
        let v = pan.velocity(in: self)
        let t = pan.translation(in: self)
        let dx = abs(v.x) + abs(t.x)
        let dy = abs(v.y) + abs(t.y)
        return dx > dy * 1.1
    }

    @objc private func handleEdgeTap(_ recognizer: NSClickGestureRecognizer) {
        let x = recognizer.location(in: self).x
        turn(x < bounds.width / 2 ? .backward : .forward)
    }

    @objc private func handlePan(_ recognizer: NSPanGestureRecognizer) {
        let t = recognizer.translation(in: self).x
        let v = recognizer.velocity(in: self).x
        switch recognizer.state {
        case .began:
            if session != nil { finishImmediately() }
            let lead = t != 0 ? t : v
            let direction: TurnDirection = lead < 0 ? .forward : .backward
            if !begin(direction) { bounce(direction) }
        case .changed:
            update(translation: t)
        case .ended:
            end(velocity: v)
        case .cancelled, .failed:
            if let session, !session.isFinishing { finish(complete: false, velocity: 0) }
        default:
            break
        }
    }

    // MARK: Trackpad and wheel

    private func handleScroll(_ event: NSEvent) -> Bool {
        // Momentum after a page-turn swipe: swallow it.
        if !event.momentumPhase.isEmpty {
            return Date() < swallowMomentumUntil
        }

        let horizontal = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)
        let rawDelta = horizontal ? event.scrollingDeltaX : event.scrollingDeltaY
        // Finger movement: negative means "towards the left / up" = forward.
        let finger = event.isDirectionInvertedFromDevice ? rawDelta : -rawDelta

        if !event.phase.isEmpty {
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                guard horizontal || source.verticalSwipesTurnPages else { return false }
                scrollTracking = true
                scrollTranslation = 0
                scrollVelocity = 0
                lastScrollTime = Date()
                return true
            }
            guard scrollTracking else { return false }
            if event.phase.contains(.changed) {
                let now = Date()
                let dt = max(now.timeIntervalSince(lastScrollTime), 1.0 / 240)
                lastScrollTime = now
                scrollTranslation += finger
                scrollVelocity = scrollVelocity * 0.6 + (finger / CGFloat(dt)) * 0.4
                if session == nil {
                    guard abs(scrollTranslation) > 3 else { return true }
                    let direction: TurnDirection = scrollTranslation < 0 ? .forward : .backward
                    if !begin(direction) {
                        bounce(direction)
                        scrollTracking = false
                        swallowMomentumUntil = Date().addingTimeInterval(1)
                        return true
                    }
                }
                update(translation: scrollTranslation)
                return true
            }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                scrollTracking = false
                swallowMomentumUntil = Date().addingTimeInterval(1.2)
                if session != nil { end(velocity: scrollVelocity) }
                return true
            }
            return true
        }

        // A mouse wheel, smartboard scroller or clicker: one notch = one page.
        guard horizontal || source.verticalSwipesTurnPages else { return false }
        if Date() < wheelCooldownUntil { return true }
        wheelAccumulator += finger
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 40 : 0.5
        if abs(wheelAccumulator) >= threshold {
            turn(wheelAccumulator < 0 ? .forward : .backward)
            wheelAccumulator = 0
            wheelCooldownUntil = Date().addingTimeInterval(0.28)
        }
        return true
    }

    // MARK: Snapshots

    private func pageSettled() {
        let waiters = settleWaiters
        settleWaiters = []
        waiters.forEach { $0.resume() }
        if session == nil { scheduleCache() }
    }

    private func invalidateCache() {
        cached = nil
        scheduleCache()
    }

    private func scheduleCache() {
        cacheTask?.cancel()
        cacheTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard let self, !Task.isCancelled, self.session == nil else { return }
            if let image = await self.source.snapshot(), !Task.isCancelled, self.session == nil {
                self.cached = image
            }
        }
    }

    /// Runs `action`, then waits until the source reports the new page (or a
    /// short timeout).
    private func performAndSettle(_ action: () -> Void) async {
        let waiter = SettleWaiter()
        settleWaiters.append(waiter)
        action()
        await waiter.wait(timeout: 0.7)
    }

    // MARK: Turning

    private var effectiveStyle: PageTurnStyle {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && style != .instant ? .instant : style
    }

    /// Starts a turn. Returns false if there is no page that way.
    @discardableResult
    private func begin(_ direction: TurnDirection) -> Bool {
        let canGo = direction == .forward ? source.canGoNext : source.canGoPrevious
        guard canGo else { return false }

        let style = effectiveStyle
        if style == .instant {
            navigate(direction)
            return true
        }

        cacheTask?.cancel()
        let session = TurnSession(direction: direction, style: style, spread: spread, bounds: bounds)
        self.session = session
        overlay.layer?.addSublayer(session.root)

        Task { [weak self] in
            guard let self else { return }
            var old = self.cached
            if old == nil { old = await self.source.snapshot() }
            guard self.session === session else { return }
            session.setOld(old)

            if direction == .forward {
                session.markReady()
                self.apply(session)
                if let pending = session.pendingFinish {
                    // Start animating now; the page changes underneath.
                    session.pendingFinish = nil
                    self.finish(complete: pending.complete, velocity: pending.velocity)
                }
                await self.performAndSettle {
                    guard !session.navigated else { return }
                    session.navigated = true
                    self.source.goNext()
                }
                if session.needsNewImage, self.session === session {
                    session.setNew(await self.source.snapshot())
                }
            } else {
                await self.performAndSettle {
                    guard !session.navigated else { return }
                    session.navigated = true
                    self.source.goPrevious()
                }
                guard self.session === session else { return }
                session.setNew(await self.source.snapshot())
                session.markReady()
                self.apply(session)
            }
            if self.session === session { self.cached = nil }
            guard self.session === session else { return }
            if let pending = session.pendingFinish {
                session.pendingFinish = nil
                self.finish(complete: pending.complete, velocity: pending.velocity)
            }
        }
        return true
    }

    private var dragDistance: CGFloat {
        max(1, bounds.width * (spread == 2 ? 0.85 : 0.7))
    }

    private func update(translation: CGFloat) {
        guard let session, !session.isFinishing else { return }
        let signed = session.direction == .forward ? -translation : translation
        session.progress = min(1, max(0, signed / dragDistance))
        apply(session)
    }

    private func end(velocity: CGFloat) {
        guard let session, !session.isFinishing else { return }
        let towards = session.direction == .forward ? -velocity : velocity
        let complete = (session.progress > 0.4 || towards > 450) && towards > -300
        finish(complete: complete, velocity: abs(velocity))
    }

    private func apply(_ session: TurnSession) {
        guard session.isReady else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        session.apply(progress: session.progress)
        CATransaction.commit()
    }

    private func finish(complete: Bool, velocity: CGFloat) {
        guard let session else { return }
        guard session.isReady else {
            session.pendingFinish = (complete, velocity)
            return
        }
        session.isFinishing = true
        let target: CGFloat = complete ? 1 : 0
        let remaining = abs(target - session.progress)
        var duration = 0.16 + 0.36 * Double(remaining)
        if velocity > 0 {
            duration = min(duration, max(0.14, Double(remaining * dragDistance / velocity) * 1.6))
        }

        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.22, 0.75, 0.25, 1))
        CATransaction.setCompletionBlock { [weak self] in
            self?.conclude(session, completed: complete)
        }
        session.animate(to: target, duration: duration)
        CATransaction.commit()
    }

    /// Jumps any running turn to its end so the next one can start at once.
    private func finishImmediately() {
        guard let session else { return }
        session.pendingFinish = nil
        session.root.removeAllAnimationsRecursively()
        conclude(session, completed: true)
    }

    private func conclude(_ session: TurnSession, completed: Bool) {
        guard self.session === session, !session.isConcluded else { return }
        session.isConcluded = true
        if completed && !session.navigated {
            // Its pictures were still being prepared: just change the page.
            navigate(session.direction)
        } else if !completed && session.navigated {
            navigate(session.direction == .forward ? .backward : .forward)
        }
        session.navigated = true
        self.session = nil
        // Give the reader a moment to draw the page underneath before uncovering it.
        let delay: Double = completed ? 0.03 : 0.14
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            session.root.removeFromSuperlayer()
        }
        scheduleCache()
    }

    private func navigate(_ direction: TurnDirection) {
        if direction == .forward { source.goNext() } else { source.goPrevious() }
    }

    /// A small nudge when there is no page in that direction.
    private func bounce(_ direction: TurnDirection) {
        guard let image = cached, effectiveStyle != .instant else { return }
        let layer = CALayer()
        layer.frame = bounds
        layer.contents = image
        layer.contentsGravity = .resize
        overlay.layer?.addSublayer(layer)
        let shift: CGFloat = direction == .forward ? -22 : 22
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = [0, shift, 0]
        animation.keyTimes = [0, 0.35, 1]
        animation.duration = 0.32
        animation.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        CATransaction.begin()
        CATransaction.setCompletionBlock { layer.removeFromSuperlayer() }
        layer.add(animation, forKey: "bounce")
        CATransaction.commit()
    }
}

/// An overlay that never takes clicks.
private final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// One-shot wait for the reader to settle on a new page.
@MainActor
private final class SettleWaiter {
    private var continuation: CheckedContinuation<Void, Never>?
    private var done = false

    func wait(timeout: Double) async {
        if done { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            continuation = c
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.resume()
            }
        }
    }

    func resume() {
        guard !done else { return }
        done = true
        continuation?.resume()
        continuation = nil
    }
}

/// The layers for one page turn.
///
/// Page Turn: the page hinges at the spine and swings over in 3D with
/// shading. On a single page it hinges at its left edge; on a two-page
/// spread the right page turns over the spine onto the left.
/// Slide: the page slides away (or back) with a soft edge shadow.
@MainActor
private final class TurnSession {
    let direction: TurnDirection
    let style: PageTurnStyle
    let spread: Int
    let bounds: CGRect

    let root = CALayer()
    private let cover = CALayer()
    private let leaf = CATransformLayer()
    private let front = CALayer()
    private let back = CALayer()
    private let frontShade = CALayer()
    private let backShade = CALayer()
    private let castShadow = CAGradientLayer()

    var progress: CGFloat = 0
    var isFinishing = false
    var isConcluded = false
    var navigated = false
    var pendingFinish: (complete: Bool, velocity: CGFloat)?
    private(set) var isReady = false

    private var isSpreadTurn: Bool { style == .turn && spread == 2 }

    /// The turn needs a picture of the new page (for the back of the leaf).
    var needsNewImage: Bool { direction == .forward && isSpreadTurn }

    init(direction: TurnDirection, style: PageTurnStyle, spread: Int, bounds: CGRect) {
        self.direction = direction
        self.style = style
        self.spread = spread
        self.bounds = bounds

        let w = bounds.width, h = bounds.height
        root.frame = bounds
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / max(800, w * 2.4)
        root.sublayerTransform = perspective
        root.masksToBounds = true

        cover.contentsGravity = .resize
        cover.isHidden = true
        root.addSublayer(cover)

        castShadow.colors = [NSColor.black.withAlphaComponent(0.28).cgColor, NSColor.black.withAlphaComponent(0).cgColor]
        castShadow.startPoint = CGPoint(x: 0, y: 0.5)
        castShadow.endPoint = CGPoint(x: 1, y: 0.5)
        castShadow.opacity = 0
        root.addSublayer(castShadow)

        // The leaf: hinged at x = 0 (single) or at the spine (spread).
        let leafWidth = isSpreadTurn ? w / 2 : w
        leaf.anchorPoint = CGPoint(x: 0, y: 0.5)
        leaf.bounds = CGRect(x: 0, y: 0, width: leafWidth, height: h)
        leaf.position = CGPoint(x: isSpreadTurn ? w / 2 : 0, y: h / 2)
        leaf.isHidden = true
        root.addSublayer(leaf)

        for layer in [front, back] {
            layer.frame = CGRect(x: 0, y: 0, width: leafWidth, height: h)
            layer.contentsGravity = .resize
            layer.isDoubleSided = false
            layer.masksToBounds = false
        }
        front.shadowColor = NSColor.black.cgColor
        front.shadowOpacity = style == .slide ? 0.35 : 0.18
        front.shadowRadius = 14
        front.shadowOffset = .zero
        front.shadowPath = CGPath(rect: front.bounds, transform: nil)
        back.transform = CATransform3DMakeRotation(.pi, 0, 1, 0)

        for (shade, host) in [(frontShade, front), (backShade, back)] {
            shade.frame = host.bounds
            shade.backgroundColor = NSColor.black.cgColor
            shade.opacity = 0
            host.addSublayer(shade)
        }
        leaf.addSublayer(front)
        if isSpreadTurn { leaf.addSublayer(back) }
    }

    private static let leftHalf = CGRect(x: 0, y: 0, width: 0.5, height: 1)
    private static let rightHalf = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
    private static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

    private func set(_ layer: CALayer, _ image: CGImage?, rect: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = image
        layer.contentsRect = rect
        CATransaction.commit()
    }

    /// The page being left.
    func setOld(_ image: CGImage?) {
        let w = bounds.width, h = bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch (direction, isSpreadTurn) {
        case (.forward, false):
            set(front, image, rect: Self.whole)
        case (.forward, true):
            set(front, image, rect: Self.rightHalf)
            cover.frame = CGRect(x: 0, y: 0, width: w / 2, height: h)
            set(cover, image, rect: Self.leftHalf)
            cover.isHidden = false
        case (.backward, false):
            cover.frame = bounds
            set(cover, image, rect: Self.whole)
            cover.isHidden = false
        case (.backward, true):
            // Cover everything until the new spread is ready.
            cover.frame = bounds
            set(cover, image, rect: Self.whole)
            cover.isHidden = false
            set(back, image, rect: Self.leftHalf)
        }
        CATransaction.commit()
    }

    /// The page being arrived at.
    func setNew(_ image: CGImage?) {
        let w = bounds.width, h = bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch (direction, isSpreadTurn) {
        case (.forward, true):
            set(back, image, rect: Self.leftHalf)
        case (.forward, false):
            break
        case (.backward, false):
            set(front, image, rect: Self.whole)
        case (.backward, true):
            set(front, image, rect: Self.rightHalf)
            // Old right page stays put until the leaf lands on it.
            let old = cover.contents
            cover.frame = CGRect(x: w / 2, y: 0, width: w / 2, height: h)
            cover.contents = old
            cover.contentsRect = Self.rightHalf
        }
        CATransaction.commit()
    }

    func markReady() {
        isReady = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        leaf.isHidden = false
        apply(progress: progress)
        CATransaction.commit()
    }

    // MARK: Geometry

    /// How far the leaf has travelled from where it starts (0) to where it
    /// lands (1).
    private func travel(_ p: CGFloat) -> CGFloat {
        direction == .forward ? p : 1 - p
    }

    private func transform(at p: CGFloat) -> CATransform3D {
        let t = travel(p)
        switch style {
        case .slide:
            return CATransform3DMakeTranslation(-bounds.width * t, 0, 0)
        default:
            // Single page: swing to edge-on (90°). Spread: all the way over (180°).
            let angle = isSpreadTurn ? -CGFloat.pi * t : -CGFloat.pi / 2 * t
            return CATransform3DMakeRotation(angle, 0, 1, 0)
        }
    }

    private func frontShadeOpacity(at p: CGFloat) -> Float {
        guard style == .turn else { return 0 }
        let t = travel(p)
        return Float(isSpreadTurn ? min(1, t * 2) * 0.32 : t * 0.45)
    }

    private func backShadeOpacity(at p: CGFloat) -> Float {
        guard isSpreadTurn else { return 0 }
        return Float(max(0, 1 - travel(p)) * 0.3)
    }

    private func castShadowFrame(at p: CGFloat) -> CGRect {
        let w = bounds.width, h = bounds.height
        let t = travel(p)
        switch style {
        case .slide:
            return CGRect(x: w * (1 - t), y: 0, width: 26, height: h)
        default:
            let hinge = isSpreadTurn ? w / 2 : 0
            let width = (isSpreadTurn ? w / 2 : w) * max(0.05, cos(.pi / 2 * min(1, t * (isSpreadTurn ? 2 : 1)))) * 0.35
            return CGRect(x: hinge, y: 0, width: max(8, width), height: h)
        }
    }

    private func castShadowOpacity(at p: CGFloat) -> Float {
        let t = travel(p)
        return Float(sin(.pi * min(1, t)) * 0.9)
    }

    func apply(progress p: CGFloat) {
        leaf.transform = transform(at: p)
        frontShade.opacity = frontShadeOpacity(at: p)
        backShade.opacity = backShadeOpacity(at: p)
        castShadow.frame = castShadowFrame(at: p)
        castShadow.opacity = castShadowOpacity(at: p)
    }

    /// Animates from the current progress to `target` (inside a CATransaction).
    func animate(to target: CGFloat, duration: Double) {
        let from = progress
        progress = target

        func add(_ layer: CALayer, _ keyPath: String, _ fromValue: Any, _ toValue: Any) {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = fromValue
            animation.toValue = toValue
            animation.duration = duration
            layer.add(animation, forKey: keyPath)
        }

        add(leaf, "transform", NSValue(caTransform3D: transform(at: from)), NSValue(caTransform3D: transform(at: target)))
        add(frontShade, "opacity", frontShadeOpacity(at: from), frontShadeOpacity(at: target))
        add(backShade, "opacity", backShadeOpacity(at: from), backShadeOpacity(at: target))
        add(castShadow, "opacity", castShadowOpacity(at: from), castShadowOpacity(at: target))
        let a = castShadowFrame(at: from), b = castShadowFrame(at: target)
        add(castShadow, "bounds", NSValue(rect: CGRect(origin: .zero, size: a.size)), NSValue(rect: CGRect(origin: .zero, size: b.size)))
        add(castShadow, "position", NSValue(point: CGPoint(x: a.midX, y: a.midY)), NSValue(point: CGPoint(x: b.midX, y: b.midY)))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        leaf.transform = transform(at: target)
        frontShade.opacity = frontShadeOpacity(at: target)
        backShade.opacity = backShadeOpacity(at: target)
        castShadow.opacity = castShadowOpacity(at: target)
        castShadow.frame = castShadowFrame(at: target)
        CATransaction.commit()
    }
}

private extension CALayer {
    func removeAllAnimationsRecursively() {
        removeAllAnimations()
        sublayers?.forEach { $0.removeAllAnimationsRecursively() }
    }
}
