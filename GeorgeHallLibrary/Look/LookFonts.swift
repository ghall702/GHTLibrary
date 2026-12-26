import AppKit
import CoreText
import SwiftUI

/// The lettering of the looks. The fonts ship inside the app (SIL Open Font Licence; the
/// licences sit beside them) and are made available to this app only.
enum LookFonts {
    private static let registered: Void = {
        var urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        urls += Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
        let ours = urls.filter { $0.lastPathComponent.hasPrefix("LookFont-") }
        if !ours.isEmpty {
            CTFontManagerRegisterFontURLs(ours as CFArray, .process, true, nil)
        }
    }()

    static func register() { _ = registered }

    /// For tools that run outside the app bundle.
    static func register(urls: [URL]) {
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }

    private static let cache = FontCache()

    static func family(_ face: LookFace) -> String? {
        switch face {
        case .figtree: "Figtree"
        case .bricolage: "Bricolage Grotesque"
        case .outfit: "Outfit"
        case .baloo: "Baloo 2"
        case .sora: "Sora"
        case .playfair: "Playfair Display"
        case .caveat: "Caveat"
        case .unbounded: "Unbounded"
        case .bangers: "Bangers"
        case .dmSerif: "DM Serif Display"
        case .system, .serif: nil
        }
    }

    /// [weight] is 100–900; fonts with one weight ignore it.
    static func font(_ face: LookFace, size: CGFloat, weight: CGFloat) -> Font {
        Font(nsFont(face, size: size, weight: weight))
    }

    static func nsFont(_ face: LookFace, size: CGFloat, weight: CGFloat) -> NSFont {
        register()
        let key = "\(face)|\(size)|\(weight)"
        if let font = cache[key] { return font }
        let made: NSFont
        if let family = family(face) {
            let wght = 0x7767_6874 as NSNumber // 'wght'
            let descriptor = CTFontDescriptorCreateWithAttributes([
                kCTFontFamilyNameAttribute: family,
                kCTFontVariationAttribute: [wght: weight],
            ] as CFDictionary)
            let ct = CTFontCreateWithFontDescriptor(descriptor, size, nil)
            let name = CTFontCopyFamilyName(ct) as String
            made = name == family ? ct as NSFont : systemFont(size: size, weight: weight, serif: false)
        } else {
            made = systemFont(size: size, weight: weight, serif: face == .serif)
        }
        cache[key] = made
        return made
    }

    private static func systemFont(size: CGFloat, weight: CGFloat, serif: Bool) -> NSFont {
        let w: NSFont.Weight = switch weight {
        case ..<350: .light
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        case ..<750: .bold
        case ..<850: .heavy
        default: .black
        }
        let font = NSFont.systemFont(ofSize: size, weight: w)
        if serif, let d = font.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: d, size: size) { return f }
        return font
    }
}

private final class FontCache: @unchecked Sendable {
    private let lock = NSLock()
    private var fonts: [String: NSFont] = [:]

    subscript(key: String) -> NSFont? {
        get { lock.lock(); defer { lock.unlock() }; return fonts[key] }
        set { lock.lock(); fonts[key] = newValue; lock.unlock() }
    }
}

extension Look {
    /// Heading lettering; [size] is what it would be in a typical font.
    func display(_ size: CGFloat) -> Font {
        LookFonts.font(style.display, size: size * style.scale, weight: style.weight)
    }

    /// Ordinary text, in the look's body font.
    func body(_ size: CGFloat, weight: CGFloat = 400) -> Font {
        LookFonts.font(style.body, size: size, weight: weight)
    }

    /// Letter spacing of headings at [size], in points.
    func tracking(_ size: CGFloat) -> CGFloat { style.tracking * size * style.scale }
}
