import AppKit
import CryptoKit
import SwiftUI

/// The looks a reader can choose between, the same ones as the Android app.
/// Raw values are saved on this Mac, so don't rename them.
enum Look: String, CaseIterable, Identifiable, Sendable {
    case playground = "PLAYGROUND"
    case premiere = "PREMIERE"
    case comic = "COMIC"
    case story = "STORY"
    case aurora = "AURORA"
    case cover = "COVER"
    case scrapbook = "SCRAPBOOK"
    case arcade = "ARCADE"
    case stacks = "STACKS"
    case paper = "PAPER"
    case classic = "ANDROID14"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .playground: "Playground"
        case .premiere: "Premiere"
        case .comic: "Comic Strip"
        case .story: "Story World"
        case .aurora: "Aurora"
        case .cover: "Cover Story"
        case .scrapbook: "Scrapbook"
        case .arcade: "Arcade"
        case .stacks: "The Stacks"
        case .paper: "Paper Cut"
        case .classic: "Classic"
        }
    }

    var blurb: String {
        switch self {
        case .playground: "Big shapes and loud colour"
        case .premiere: "Dark, like a film night"
        case .comic: "Panels, bubbles and drama"
        case .story: "Islands and clouds"
        case .aurora: "Glowing colour behind glass"
        case .cover: "A glossy magazine"
        case .scrapbook: "Tape, stickers and sticky notes"
        case .arcade: "Neon, levels and quests"
        case .stacks: "A cosy, lamplit library"
        case .paper: "Layers of cut paper"
        case .classic: "Plain and simple, light or dark like your Mac"
        }
    }

    var style: LookStyle { LookStyle.of(self) }

    func greeting(name: String, hour: Int) -> String {
        let part = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        func with(_ prefix: String, _ end: String = "", none: String? = nil) -> String {
            name.isEmpty ? "\(none ?? prefix)\(end)" : "\(prefix) \(name)\(end)"
        }
        switch self {
        case .playground: return name.isEmpty ? "Back to it?" : "Hey \(name), back to it?"
        case .premiere: return "George Hall Library"
        case .comic: return with("Welcome back,", "!", none: "Welcome back")
        case .story: return with("Hello,", "!", none: "Hello")
        case .aurora: return name.isEmpty ? part : "\(part),\n\(name)"
        case .cover: return "Library"
        case .scrapbook: return with("Hi", "!")
        case .arcade: return with("Player", none: "Player one")
        case .paper:
            let short = String(part.dropFirst("Good ".count)).capitalized
            return name.isEmpty ? short : "\(short),\n\(name)"
        case .stacks, .classic: return name.isEmpty ? part : "\(part), \(name)"
        }
    }
}

/// Background, three artwork colours, and the colour titles are written in.
struct CoverInk: Sendable {
    let bg: Color, a: Color, b: Color, c: Color, ink: Color
    let inkIsLight: Bool, cIsLight: Bool
}

enum LookFace: Sendable {
    case figtree, bricolage, outfit, baloo, sora, playfair, caveat, unbounded, bangers, dmSerif
    case system, serif
}

struct LookStyle: Sendable {
    let page: Color, onPage: Color, muted: Color, raised: Color
    let primary: Color, onPrimary: Color, accent: Color, onAccent: Color
    let soft: Color, onSoft: Color, line: Color
    let display: LookFace, body: LookFace
    /// Weight of headings, 100–900.
    let weight: CGFloat
    /// Letter spacing of headings, in ems.
    let tracking: CGFloat
    /// Size of headings against a typical font.
    let scale: CGFloat
    let card: Color, onCard: Color, onCardMuted: Color
    let corner: CGFloat
    let covers: [CoverInk]
    let coverCorner: CGFloat
    /// Outline around the artwork, in 200ths of the cover's width.
    let coverStroke: CGFloat
    let bar: Color, onBar: Color
    /// Fill of the chosen item in the sidebar; nil for none.
    let barPick: Color?
    let onBarPick: Color
    let carryOn: String, start: String, libraryTitle: String, sent: String, newest: String
    /// nil when the look follows the Mac's light or dark setting.
    let lightPage: Bool?

    var colorScheme: ColorScheme? { lightPage.map { $0 ? .light : .dark } }

    func ink(for key: String) -> CoverInk {
        var hash: UInt64 = 1469598103934665603
        for byte in key.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return covers[Int(hash % UInt64(covers.count))]
    }

    static func of(_ look: Look) -> LookStyle { table[look]! }

    // MARK: - Colours

    private static let table: [Look: LookStyle] = Dictionary(uniqueKeysWithValues: Look.allCases.map { ($0, make($0)) })

    private static func make(_ look: Look) -> LookStyle {
        switch look {
        case .playground:
            return build("#fff #16163A #55527A #EFEBFF #2B4BFF #fff #2B4BFF #fff #C9F25C #16163A #DAD4F5",
                         .bricolage, .figtree, 800, -0.035, 1, "#EFEBFF #16163A #55527A", 24, """
                         #2B4BFF #FFC629 #FF5A3C #fff #fff
                         #007F5F #C9F25C #FF7AB8 #fff #fff
                         #5B2BE0 #FFC629 #FF7AB8 #2B4BFF #fff
                         #FF5A3C #FFC629 #fff #2B4BFF #16163A
                         #FFC629 #fff #FF5A3C #2B4BFF #16163A
                         #FF7AB8 #5B2BE0 #FFC629 #fff #16163A
                         #16163A #fff #2B4BFF #FFC629 #fff
                         #C9F25C #5B2BE0 #FF5A3C #2B4BFF #16163A
                         """, 18, 0, "#16163A #fff #C9F25C #16163A",
                         ["Keep reading", "Read it now", "The library", "Sent to you", "Fresh in"])
        case .premiere:
            return build("#08090D #fff #AAB0C0 #1C1E27 #fff #08090D #FFB938 #08090D #FFB938 #08090D #2A2D38",
                         .outfit, .outfit, 800, -0.01, 1, "#15171F #fff #AAB0C0", 10, """
                         #16224f #3E6BFF #8CB4FF #F2C14E #fff
                         #0b3b3c #17A398 #7DE2D1 #F2C14E #fff
                         #2c1248 #C86BFA #5D2E8C #8E44AD #fff
                         #4a0f16 #E63946 #FFB4A2 #F2C14E #fff
                         #3a2208 #E09F3E #9E2A2B #FFF3B0 #fff
                         #0e2a47 #38BDF8 #0EA5E9 #F8FAFC #fff
                         #321b2f #F4ACB7 #9D4EDD #FFD6A5 #fff
                         #10241b #4ADE80 #FACC15 #A7F3D0 #fff
                         """, 8, 0, "#0C0D12 #B9BECC - #FFB938",
                         ["Continue", "Start reading", "Explore", "Sent to you", "Latest arrivals"])
        case .comic:
            return build("#fff #141414 #4A4A4A #FFF7C7 #C81E1E #fff #C81E1E #fff #FFE03A #141414 #141414",
                         .bangers, .figtree, 400, 0.02, 1.12, "#fff #141414 #4A4A4A", 4, """
                         #FFE03A #FF3B3B #29B6F6 #fff #141414
                         #5CE1A0 #fff #FF7AC6 #FFE03A #141414
                         #9C8BFF #FFE03A #FF7AC6 #29B6F6 #141414
                         #FF6B60 #FFE03A #fff #29B6F6 #141414
                         #4CC9FF #fff #FF3B3B #FFE03A #141414
                         #FF9BD2 #FFE03A #29B6F6 #fff #141414
                         #FFB13D #fff #8F7BFF #FF3B3B #141414
                         #C6F24E #FF3B3B #FFE03A #29B6F6 #141414
                         """, 4, 5, "#fff #4A4A4A #FFE03A #141414",
                         ["Keep going!", "Start reading!", "Pick your adventure!", "Meanwhile…", "Hot off the press!"])
        case .story:
            return build("#9ADBC0 #23305A #34436F #fff #4A38BD #fff #A33608 #fff #FFD36E #23305A #7CC7A8",
                         .baloo, .baloo, 800, 0, 1.05, "#fff #23305A #56628C", 24, """
                         #FFD36E #FF8A5B #3AA6A0 #fff #23305A
                         #9BE3C9 #fff #FF9EB5 #FFD36E #23305A
                         #3B3F8F #FFE9A8 #6C72D9 #8E95F5 #fff
                         #FF9A76 #FFE9A8 #fff #3AA6A0 #23305A
                         #A9DEF9 #FFF4D6 #E4705A #FFD36E #23305A
                         #D9C2FF #fff #7C6CE0 #FFD36E #23305A
                         #FFB8CF #fff #5C7CFA #FFD36E #23305A
                         #7EDCC5 #23305A #FF8A5B #FFD36E #23305A
                         """, 16, 0, "#fff #56628C #FFD36E #23305A",
                         ["Carry on", "Start the story", "Where to today?", "Special delivery", "Just washed ashore"])
        case .aurora:
            return build("#3A1BB0 #fff #E6DEFF #4A2BC4 #fff #3A1BB0 #FFD9F0 #3A1BB0 #fff #3A1BB0 #7A5FE0",
                         .sora, .sora, 700, -0.03, 0.92, "#FFFFFF2B #fff #EFEAFF", 28, """
                         #3730ff #8be9ff #a9a4ff #ff8bd8 #fff
                         #007a6e #b6ffe0 #cfeeea #4f7bff #fff
                         #a020f0 #ffb3f0 #c46bf5 #ffd28b #fff
                         #d92b5c #ffd28b #fff #a020f0 #fff
                         #c2500a #fff0b3 #ff4d7d #ffd2ad #fff
                         #1f6fd6 #c9b6ff #cfe0ff #b6ffe0 #fff
                         #6a4dff #fff #ff8bd8 #8be9ff #fff
                         #0d6cc6 #b6ffe0 #fff #ffb3f0 #fff
                         """, 20, 0, "#4527BE #fff #fff #3A1BB0",
                         ["Carry on", "Read now", "Discover", "Sent to you", "Just added"])
        case .cover:
            return build("#fff #111111 #55514A #F4EFE6 #111111 #fff #D01C14 #fff #F4C430 #111111 #111111",
                         .playfair, .figtree, 900, -0.04, 1.12, "#fff #111111 #55514A", 0, """
                         #D01C14 #111 #F4EFE6 #fff #fff
                         #F2B8C6 #E5231B #111 #F4EFE6 #111
                         #1B2A8C #F4EFE6 #E5231B #F2B8C6 #fff
                         #F4C430 #E5231B #111 #fff #111
                         #0F5B46 #F4EFE6 #F4C430 #E5231B #fff
                         #F4EFE6 #1B2A8C #F4C430 #E5231B #111
                         #BFD7EA #fff #111 #E5231B #111
                         #111 #F4C430 #E5231B #F4EFE6 #fff
                         """, 0, 0, "#fff #55514A - #D01C14",
                         ["Continue reading", "Read the book", "In this issue", "Letters to you", "New this issue"])
        case .scrapbook:
            return build("#FDFCF7 #2B2B3A #5B5B6C #fff #2F5FC4 #fff #C73A3A #fff #FFD166 #2B2B3A #CFCFDA",
                         .caveat, .figtree, 700, 0, 1.3, "#E2F4EA #2B2B3A #50505F", 6, """
                         #ff8f6b #fff3c4 #4f86f7 #fff #2b2b3a
                         #7fd1ae #fff #ff8fa3 #ffd166 #2b2b3a
                         #5563e0 #ffe08a #b8c0ff #fff #fff
                         #ffd166 #ff6b6b #fff #4f86f7 #2b2b3a
                         #8ecae6 #fff #e76f51 #ffd166 #2b2b3a
                         #cdb4ff #fff #ff8fa3 #ffd166 #2b2b3a
                         #ffb3c6 #fff #4f86f7 #ffd166 #2b2b3a
                         #b5e48c #4f86f7 #ff6b6b #ffd166 #2b2b3a
                         """, 3, 0, "#fff #5B5B6C #FFD166 #2B2B3A",
                         ["Carry on →", "Start reading", "My library", "Notes for you", "New stickers"])
        case .arcade:
            return build("#150736 #fff #D9CCFF #22105A #38FFB0 #06251C #22E6FF #120630 #22E6FF #120630 #4B2C91",
                         .unbounded, .figtree, 800, -0.01, 0.78, "#180A3E #fff #D9CCFF", 16, """
                         #1a0f4a #22e6ff #ff3df0 #fff34d #fff
                         #06322f #38ffb0 #0a6b5b #fff34d #fff
                         #2d0a4f #fff34d #8a2be2 #ff3df0 #fff
                         #3d0838 #ff3df0 #22e6ff #fff34d #fff
                         #3a1606 #ff9f1c #ff3d5a #22e6ff #fff
                         #081f4d #22e6ff #3d7bff #ff3df0 #fff
                         #33062a #ff7ae6 #22e6ff #fff34d #fff
                         #0c2b0c #8dff3d #ff3df0 #fff34d #fff
                         """, 12, 0, "#120630 #fff #22E6FF #120630",
                         ["Resume", "Press start", "Choose your world", "Side quests", "New unlocks"])
        case .stacks:
            return build("#4A2412 #FFF4E0 #FFE0B3 #5E3019 #F3C969 #3A1D10 #F3C969 #3A1D10 #F3C969 #3A1D10 #8A5227",
                         .dmSerif, .figtree, 400, 0, 1.03, "#FFF4E0 #3A1D10 #7A4F36", 12, """
                         #24478f #f3c969 #e4572e #fff4e0 #fff4e0
                         #1f6f5c #f3c969 #fff4e0 #e4572e #fff4e0
                         #6b2d5c #f3c969 #b5658f #e4a0b7 #fff4e0
                         #b83722 #f3c969 #fff4e0 #24478f #fff4e0
                         #e0a030 #fff4e0 #7b2d26 #24478f #3a1d10
                         #2f3e46 #84a98c #f3c969 #fff4e0 #fff4e0
                         #a63d57 #fff4e0 #24478f #f3c969 #fff4e0
                         #386641 #f3c969 #fff4e0 #c8402a #fff4e0
                         """, 4, 0, "#331709 #FFE9C9 - #F3C969",
                         ["Open book", "Take it off the shelf", "The library", "Left on your desk", "New on the shelves"])
        case .paper:
            return build("#FFF1E0 #1D2342 #4E5475 #fff #30336B #fff #B8372F #fff #F25C54 #1D2342 #EBD3B8",
                         .bricolage, .figtree, 800, -0.035, 1, "#fff #1D2342 #565C7C", 24, """
                         #f25c54 #f7b267 #fff1e0 #247ba0 #1d2342
                         #1b7a6e #e9f5db #f4a261 #f25c54 #fff
                         #30336b #f7b267 #6d72c3 #f25c54 #fff
                         #f7b267 #f25c54 #30336b #fff1e0 #1d2342
                         #1f6b8c #fff1e0 #f25c54 #f7b267 #fff
                         #f4a6b7 #30336b #f7b267 #fff1e0 #1d2342
                         #8ab17d #fff1e0 #f25c54 #30336b #1d2342
                         #ffe3c2 #2a9d8f #f25c54 #f7b267 #1d2342
                         """, 6, 0, "#fff #565C7C #F25C54 #1D2342",
                         ["On to the next page", "Start reading", "Find something good", "From your teachers", "Freshly cut"])
        case .classic:
            func dyn(_ light: String, _ dark: String) -> Color {
                let l = NSColor(hex(light)), d = NSColor(hex(dark))
                return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l })
            }
            let words = ["Continue reading", "Read now", "Library", "Sent to you", "New in the library"]
            return LookStyle(
                page: dyn("#FAF8F3", "#0F141D"), onPage: dyn("#1A1C21", "#E5E3DD"), muted: dyn("#4A4D55", "#C3C6CF"),
                raised: dyn("#F1EEE6", "#1A202B"), primary: dyn("#122952", "#B3C8F2"), onPrimary: dyn("#FFFFFF", "#0B1E40"),
                accent: dyn("#735A17", "#E0BC68"), onAccent: dyn("#FFFFFF", "#3B2C04"),
                soft: dyn("#F6E6BF", "#55430F"), onSoft: dyn("#3F2F05", "#F9E3AE"), line: dyn("#D3CFC4", "#3B414D"),
                display: .serif, body: .system, weight: 600, tracking: 0, scale: 1,
                card: dyn("#E5E2DA", "#2F3541"), onCard: dyn("#1A1C21", "#E5E3DD"), onCardMuted: dyn("#4A4D55", "#C3C6CF"),
                corner: 12, covers: covers("#122952 #CCA345 #F8F2E4 #fff #F8F2E4"), coverCorner: 6, coverStroke: 0,
                bar: dyn("#F1EEE6", "#1A202B"), onBar: dyn("#4A4D55", "#C3C6CF"),
                barPick: dyn("#F6E6BF", "#55430F"), onBarPick: dyn("#3F2F05", "#F9E3AE"),
                carryOn: words[0], start: words[1], libraryTitle: words[2], sent: words[3], newest: words[4], lightPage: nil)
        }
    }

    /// [page] is the screen and [raised] anything solid on it. [soft] fills chips and badges.
    private static func build(_ scheme: String, _ display: LookFace, _ body: LookFace, _ weight: CGFloat,
                              _ tracking: CGFloat, _ scale: CGFloat, _ card: String, _ corner: CGFloat,
                              _ coverText: String, _ coverCorner: CGFloat, _ stroke: CGFloat, _ bar: String,
                              _ words: [String]) -> LookStyle {
        let s = scheme.split(separator: " ").map { color(String($0)) }
        let k = card.split(separator: " ").map { color(String($0)) }
        let b = bar.split(separator: " ").map(String.init)
        return LookStyle(
            page: s[0], onPage: s[1], muted: s[2], raised: s[3], primary: s[4], onPrimary: s[5],
            accent: s[6], onAccent: s[7], soft: s[8], onSoft: s[9], line: s[10],
            display: display, body: body, weight: weight, tracking: tracking, scale: scale,
            card: k[0], onCard: k[1], onCardMuted: k[2], corner: corner,
            covers: covers(coverText), coverCorner: coverCorner, coverStroke: stroke,
            bar: color(b[0]), onBar: color(b[1]), barPick: b[2] == "-" ? nil : color(b[2]), onBarPick: color(b[3]),
            carryOn: words[0], start: words[1], libraryTitle: words[2], sent: words[3], newest: words[4],
            lightPage: luminance(hex(String(scheme.prefix(while: { $0 != " " })))) > 0.3)
    }

    private static func covers(_ text: String) -> [CoverInk] {
        text.split(separator: "\n").map { line in
            let parts = line.split(separator: " ").map(String.init)
            let c = parts.map(color)
            return CoverInk(bg: c[0], a: c[1], b: c[2], c: c[3], ink: c[4],
                            inkIsLight: isLight(hex(parts[4])), cIsLight: isLight(hex(parts[3])))
        }
    }
}

// MARK: - Hex colours

/// Red, green, blue and alpha, 0–1, from "#rgb", "#rrggbb" or "#rrggbbaa".
func hex(_ text: String) -> (r: Double, g: Double, b: Double, a: Double) {
    var h = text.hasPrefix("#") ? String(text.dropFirst()) : text
    if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
    if h.count == 6 { h += "FF" }
    let v = UInt64(h, radix: 16) ?? 0
    return (Double((v >> 24) & 0xFF) / 255, Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
}

func color(_ text: String) -> Color {
    let c = hex(text)
    return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
}

extension NSColor {
    convenience init(_ c: (r: Double, g: Double, b: Double, a: Double)) {
        self.init(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a)
    }
}

private func luminance(_ c: (r: Double, g: Double, b: Double, a: Double)) -> Double {
    func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
}

private func isLight(_ c: (r: Double, g: Double, b: Double, a: Double)) -> Bool {
    c.r * 0.3 + c.g * 0.6 + c.b * 0.1 > 0.5
}

// MARK: - The chosen look

/// Remembers the chosen look on this Mac, and for whom, so a different person is asked afresh.
@MainActor
@Observable
final class LookStore {
    static let shared = LookStore()

    private(set) var chosen: Look?
    private var person: String?
    /// A look being tried on in the picker, shown everywhere until it is kept or cancelled.
    var trying: Look?

    /// What to show; before anyone has chosen, the liveliest.
    var shown: Look { trying ?? chosen ?? .playground }

    private init() {
        let defaults = UserDefaults.standard
        chosen = defaults.string(forKey: "look").flatMap(Look.init(rawValue:))
        person = defaults.string(forKey: "look.person")
    }

    func isChosen(by personID: String) -> Bool {
        chosen != nil && person == Self.mark(personID)
    }

    func pick(_ look: Look, personID: String?) {
        chosen = look
        trying = nil
        person = personID.map(Self.mark)
        UserDefaults.standard.set(look.rawValue, forKey: "look")
        UserDefaults.standard.set(person, forKey: "look.person")
    }

    private static func mark(_ personID: String) -> String {
        SHA256.hash(data: Data(personID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

private struct LookKey: EnvironmentKey {
    static let defaultValue: Look = .classic
}

extension EnvironmentValues {
    var look: Look {
        get { self[LookKey.self] }
        set { self[LookKey.self] = newValue }
    }
}
