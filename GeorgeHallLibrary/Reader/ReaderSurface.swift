import AppKit
import CoreGraphics

enum TurnDirection {
    case forward
    case backward
}

enum PageTurnStyle: String, CaseIterable, Identifiable {
    case turn
    case instant

    var id: String { rawValue }

    var label: String {
        switch self {
        case .turn: "Page Turn"
        case .instant: "Instant"
        }
    }
}

/// What Copilot is told about the page on screen when a question is sent.
struct CopilotPageContext {
    var page: Int?
    var total: Int?
    var text: String?
    var imageDataURL: String?
}

/// A book on screen: the PDF book view or the EPUB view.
@MainActor
protocol ReaderSurface: AnyObject {
    var view: NSView { get }
    var style: PageTurnStyle { get set }
    /// 1 single, 2 two pages, 3 two pages with the cover on its own.
    func setSpread(_ value: Int)
    /// An animated turn (buttons, keys, clicks), with the page-turn sound.
    func turn(_ direction: TurnDirection)
    /// The visible page(s), captured at the moment a question is sent.
    func pageContext() async -> CopilotPageContext
    /// Text from the start of the book, for Copilot's first suggestions.
    func openingText() async -> String?
}

extension NSWorkspace {
    var reducesMotion: Bool { accessibilityDisplayShouldReduceMotion }
}

enum PageImageEncoder {
    /// A JPEG data URL of `image`, within Copilot's size cap, or nil.
    static func dataURL(for image: CGImage) -> String? {
        PageImageDataURL.make { longEdge, quality in
            jpeg(image, longEdge: longEdge, quality: quality)
        }
    }

    static func jpeg(_ image: CGImage, longEdge: Int, quality: Double) -> Data? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        guard w > 0, h > 0 else { return nil }
        let scale = min(1, CGFloat(longEdge) / max(w, h))
        let size = CGSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        guard let scaled = context.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: scaled)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }
}
