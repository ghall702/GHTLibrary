import AppKit
import QuartzCore
import WebKit

/// Hosts the paginated EPUB and gives each turn a subtle 3D tilt: 450 ms,
/// ease-out, 9° towards the reader at 40 % with a slight dimming, then back.
/// Next pages tilt from the left edge, previous pages from the right.
@MainActor
final class EPUBSurface: NSView, ReaderSurface {
    var view: NSView { self }
    var style: PageTurnStyle = .turn

    let controller: EPUBReaderController
    private let tiltView = NSView()
    private let dimView = PassThroughView()
    private var spreadSetting = 1
    private var appliedSpread = 0

    // Trackpad and wheel
    private var scrollTracking = false
    private var scrollTranslation: CGFloat = 0
    private var swallowMomentumUntil = Date.distantPast
    private var wheelAccumulator: CGFloat = 0
    private var wheelCooldownUntil = Date.distantPast

    init(controller: EPUBReaderController) {
        self.controller = controller
        super.init(frame: .zero)
        wantsLayer = true

        tiltView.wantsLayer = true
        tiltView.frame = bounds
        tiltView.autoresizingMask = [.width, .height]
        addSubview(tiltView)

        let web = controller.webView
        web.frame = tiltView.bounds
        web.autoresizingMask = [.width, .height]
        tiltView.addSubview(web)

        dimView.wantsLayer = true
        dimView.layer?.backgroundColor = NSColor.black.cgColor
        dimView.layer?.opacity = 0
        dimView.frame = tiltView.bounds
        dimView.autoresizingMask = [.width, .height]
        tiltView.addSubview(dimView)

        controller.onTurnRequest = { [weak self] direction in self?.turn(direction) }
        web.scrollHandler = { [weak self] event in self?.handleScroll(event) ?? false }
        PageTurnSound.shared.preload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Two pages only when chosen and the window is wider than 700 points.
    private var effectiveSpread: Int {
        spreadSetting >= 2 && bounds.width > 700 ? 2 : 1
    }

    func start(spine: Int, column: Int, spread: Int) {
        spreadSetting = spread
        appliedSpread = bounds.width > 0 ? effectiveSpread : 1
        controller.start(spine: spine, column: column, spread: appliedSpread)
    }

    func setSpread(_ value: Int) {
        spreadSetting = value
        applySpread()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        applySpread()
    }

    private func applySpread() {
        guard appliedSpread != 0, bounds.width > 0, effectiveSpread != appliedSpread else { return }
        appliedSpread = effectiveSpread
        controller.setSpread(appliedSpread)
    }

    // MARK: Turning

    func turn(_ direction: TurnDirection) {
        let possible = direction == .forward ? controller.canGoNext : controller.canGoPrevious
        guard possible else { return }
        // EPUB: the sound plays as soon as the turn is asked for.
        PageTurnSound.shared.play()
        if style == .turn && !NSWorkspace.shared.reducesMotion { tilt(direction) }
        if direction == .forward { controller.next() } else { controller.previous() }
    }

    private func tilt(_ direction: TurnDirection) {
        guard let layer = tiltView.layer else { return }
        let w = layer.bounds.width, h = layer.bounds.height
        guard w > 0, h > 0 else { return }
        let anchor = CGPoint(x: layer.anchorPoint.x * w, y: layer.anchorPoint.y * h)
        let edge = (direction == .forward ? 0 : w) - anchor.x
        let center = CGPoint(x: w / 2 - anchor.x, y: h / 2 - anchor.y)
        let angle: CGFloat = (direction == .forward ? -9 : 9) * .pi / 180

        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / 1800
        var t = CATransform3DMakeTranslation(-edge, 0, 0)
        t = CATransform3DConcat(t, CATransform3DMakeRotation(angle, 0, 1, 0))
        t = CATransform3DConcat(t, CATransform3DMakeTranslation(edge, 0, 0))
        t = CATransform3DConcat(t, CATransform3DMakeTranslation(-center.x, -center.y, 0))
        t = CATransform3DConcat(t, perspective)
        t = CATransform3DConcat(t, CATransform3DMakeTranslation(center.x, center.y, 0))

        let tiltAnimation = CAKeyframeAnimation(keyPath: "transform")
        tiltAnimation.values = [CATransform3DIdentity, t, CATransform3DIdentity].map { NSValue(caTransform3D: $0) }
        tiltAnimation.keyTimes = [0, 0.4, 1]
        tiltAnimation.duration = 0.45
        tiltAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        tiltAnimation.isRemovedOnCompletion = true
        layer.add(tiltAnimation, forKey: "ghl-turn")

        let dim = CAKeyframeAnimation(keyPath: "opacity")
        dim.values = [0, 0.06, 0]
        dim.keyTimes = [0, 0.4, 1]
        dim.duration = 0.45
        dim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        dimView.layer?.add(dim, forKey: "ghl-turn-dim")
    }

    // MARK: Copilot

    func pageContext() async -> CopilotPageContext {
        let text = await controller.chapterText().map { CopilotText.capped($0, 20_000) }
        var image: String?
        if (text?.count ?? 0) < 40, let picture = await controller.snapshot() {
            image = PageImageEncoder.dataURL(for: picture)
        }
        return CopilotPageContext(page: nil, total: nil, text: text, imageDataURL: image)
    }

    func openingText() async -> String? {
        await controller.chapterText().map { CopilotText.capped($0, 4000) }
    }

    // MARK: Trackpad and wheel (taps and drags are handled inside the page)

    private func handleScroll(_ event: NSEvent) -> Bool {
        if !event.momentumPhase.isEmpty { return true }
        let horizontal = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)
        let raw = horizontal ? event.scrollingDeltaX : event.scrollingDeltaY
        let finger = event.isDirectionInvertedFromDevice ? raw : -raw

        if !event.phase.isEmpty {
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                scrollTracking = true
                scrollTranslation = 0
            } else if event.phase.contains(.changed), scrollTracking {
                scrollTranslation += finger
                if abs(scrollTranslation) > 40 {
                    scrollTracking = false
                    turn(scrollTranslation < 0 ? .forward : .backward)
                }
            } else if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                scrollTracking = false
            }
            return true
        }

        if Date() < wheelCooldownUntil { return true }
        wheelAccumulator += finger
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 40 : 0.5
        if abs(wheelAccumulator) >= threshold {
            turn(wheelAccumulator < 0 ? .forward : .backward)
            wheelAccumulator = 0
            wheelCooldownUntil = Date().addingTimeInterval(0.3)
        }
        return true
    }
}

/// A view that never takes clicks.
final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
