import SwiftUI

/// Pictures drawn for a subject when a book has no cover of its own.
enum Motif: CaseIterable {
    case shapes, atom, rocket, cell, poem, house, pencil, maths

    private var words: [String] {
        switch self {
        case .shapes: ["geometr", "shape", "trigon", "angle"]
        case .atom: ["chemi", "atom", "bond", "element", "nuclear"]
        case .rocket: ["physic", "force", "motion", "space", "energy", "engineer", "comput", "coding"]
        case .cell: ["biolog", "cell", "scien", "life sci", "human body", "psycholog", "health"]
        case .poem: ["poet", "poem", "drama", "shakespeare", "night", "music", "art", "relig"]
        case .house: ["histor", "tudor", "victorian", "geograph", "war", "ancient", "econom", "business"]
        case .pencil: ["writ", "english", "gramm", "spell", "essay", "vocab", "language", "literacy", "exam", "paper", "practice"]
        case .maths: ["math", "algebra", "number", "arithm", "fraction", "statist", "calcul"]
        }
    }

    /// Whole beginnings of words only, so that "party" isn't "art".
    private static func match(_ text: String) -> Motif? {
        let lower = " " + text.lowercased()
        return allCases.first { m in
            m.words.contains { word in
                var search = lower.startIndex
                while let r = lower.range(of: word, range: search..<lower.endIndex) {
                    if r.lowerBound > lower.startIndex, !lower[lower.index(before: r.lowerBound)].isLetter { return true }
                    search = lower.index(after: r.lowerBound)
                }
                return false
            }
        }
    }

    static func of(key: String) -> Motif {
        var hash: UInt64 = 5381
        for byte in key.utf8 { hash = (hash &* 33) ^ UInt64(byte) }
        return allCases[Int(hash % UInt64(allCases.count))]
    }

    static func of(title: String, shelves: [String], key: String) -> Motif {
        match(title) ?? shelves.lazy.compactMap(match).first ?? of(key: key)
    }
}

/// Draws in a space 200 units wide, whatever size it ends up.
private struct Pen {
    var g: GraphicsContext
    let ink: CoverInk
    let outline: CGFloat

    func shape(_ d: String, _ color: Color) {
        let p = SVGPath.path(d)
        g.fill(p, with: .color(color))
        if outline > 0 { g.stroke(p, with: .color(ink.ink), style: StrokeStyle(lineWidth: outline, lineCap: .round, lineJoin: .round)) }
    }

    func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ color: Color, line: Bool = true) {
        let p = Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
        g.fill(p, with: .color(color))
        if line, outline > 0 { g.stroke(p, with: .color(ink.ink), lineWidth: outline) }
    }

    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color, line: Bool = true) { oval(x, y, r, r, color, line: line) }

    func stroke(_ d: String, _ width: CGFloat, _ color: Color? = nil) {
        g.stroke(SVGPath.path(d), with: .color(color ?? ink.ink), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    func at(_ x: CGFloat, _ y: CGFloat, _ degrees: Double, _ draw: (Pen) -> Void) {
        var inner = g
        inner.translateBy(x: x, y: y)
        inner.rotate(by: .degrees(degrees))
        draw(Pen(g: inner, ink: ink, outline: outline))
    }

    func draw(_ motif: Motif) {
        let a = ink.a, b = ink.b, c = ink.c, bg = ink.bg
        switch motif {
        case .maths:
            dot(142, 80, 58, a)
            shape("M6 198L92 60L178 198Z", b)
            shape("M116 134H182V200H116Z", c)
            let mark = ink.cIsLight == ink.inkIsLight ? bg : ink.ink
            stroke("M133 151l32 32M165 151l-32 32", 9, mark)
            stroke("M26 40h34M43 23v34", 8)
        case .cell:
            shape("M22 108C20 40 92 18 142 44s64 104 14 140S26 188 22 108Z", a)
            dot(106, 108, 42, b)
            dot(114, 102, 18, c)
            at(54, 92, -40) { $0.oval(0, 0, 17, 8, c) }
            at(146, 160, 25) { $0.oval(0, 0, 19, 8, c) }
            dot(150, 70, 7, bg, line: false)
            dot(66, 160, 9, bg, line: false)
        case .poem:
            dot(138, 66, 42, a)
            dot(154, 56, 36, bg)
            shape("M0 170q50-46 100-8t100-14v56H0Z", b)
            shape("M0 196q60-34 110-4t90-8v20H0Z", c)
            stroke("M46 60q24-20 40 8M36 92q24-20 40 8", 5, a)
            dot(30, 36, 4, a, line: false); dot(84, 28, 3, a, line: false); dot(184, 120, 3, a, line: false)
        case .rocket:
            shape("M0 204Q80 190 104 100T200 0V204Z", a)
            at(94, 96, 38) { p in
                p.shape("M0-58q30 28 22 76h-44q-8-48 22-76Z", b)
                p.shape("M-22 6l-16 26 18-6zM22 6l16 26-18-6z", c)
                p.shape("M-11 20h22L0 56Z", c)
                p.dot(0, -14, 10, bg)
            }
            stroke("M20 40h40M12 60h28M30 80h22", 5, b)
        case .house:
            shape("M38 84H162V204H38Z", a)
            shape("M26 88l74-62 74 62Z", b)
            stroke("M38 124h124M80 84v120M122 84v120M38 124l42 42M162 124l-42 42", 7)
            shape("M88 150H114V204H88Z", c)
            dot(172, 36, 14, c, line: false)
        case .shapes:
            shape("M100 20l82 60-31 96H49L18 80Z", a)
            shape("M100 54l50 86H50Z", b)
            dot(100, 112, 24, c)
            stroke("M20 194h160M30 187v14M60 187v14M90 187v14M120 187v14M150 187v14", 4)
        case .pencil:
            shape("M32 34H130Q136 34 136 40V178Q136 184 130 184H32Q26 184 26 178V40Q26 34 32 34Z", a)
            stroke("M44 64h74M44 88h74M44 112h50", 6, b)
            at(140, 120, 35) { p in
                p.shape("M-13-90H13V20H-13Z", b)
                p.shape("M-13 20h26L0 54Z", c)
                p.shape("M-13-90H13V-72H-13Z", c)
            }
        case .atom:
            for turn in [0.0, 60, 120] {
                at(100, 106, turn) { $0.g.stroke(Path(ellipseIn: CGRect(x: -84, y: -30, width: 168, height: 60)), with: .color(a), lineWidth: 7) }
            }
            dot(100, 106, 24, b)
            dot(182, 100, 12, c); dot(58, 34, 12, c); dot(62, 180, 12, c)
        }
    }
}

extension GraphicsContext {
    /// Draws [motif] across [width] points from the top left.
    func motif(_ motif: Motif, ink: CoverInk, outline: CGFloat, width: CGFloat) {
        var g = self
        g.scaleBy(x: width / 200, y: width / 200)
        Pen(g: g, ink: ink, outline: outline).draw(motif)
    }

    func shape(_ d: String, _ color: Color, x: CGFloat = 0, y: CGFloat = 0, scale: CGFloat = 1, degrees: Double = 0) {
        var g = self
        g.translateBy(x: x, y: y)
        g.rotate(by: .degrees(degrees))
        g.scaleBy(x: scale, y: scale)
        g.fill(SVGPath.path(d), with: .color(color))
    }

    func glow(_ color: Color, center: CGPoint, radius: CGFloat) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        fill(Path(ellipseIn: rect), with: .radialGradient(Gradient(colors: [color, color.opacity(0)]),
                                                          center: center, startRadius: 0, endRadius: radius))
    }

    func halftone(_ color: Color, in size: CGSize, step: CGFloat = 10) {
        var dots = Path()
        var y = step / 2
        while y < size.height {
            var x = step / 2
            while x < size.width {
                dots.addEllipse(in: CGRect(x: x - step / 4, y: y - step / 4, width: step / 2, height: step / 2))
                x += step
            }
            y += step
        }
        fill(dots, with: .color(color))
    }

    func squaredPaper(_ line: Color, in size: CGSize) {
        var p = Path()
        var x: CGFloat = 0
        while x < size.width { p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)); x += 20 }
        var y: CGFloat = 0
        while y < size.height { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)); y += 20 }
        stroke(p, with: .color(line), lineWidth: 1)
    }

    /// A neon floor running to the horizon, over the bottom of the area.
    func neonFloor(_ color: Color, in size: CGSize) {
        let top = size.height * 0.62
        var p = Path()
        for i in -9...9 {
            p.move(to: CGPoint(x: size.width / 2, y: top))
            p.addLine(to: CGPoint(x: size.width / 2 + CGFloat(i) * size.width * 0.32, y: size.height))
        }
        var gap: CGFloat = 6
        var y = top + gap
        while y < size.height { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)); gap *= 1.45; y += gap }
        stroke(p, with: .color(color), lineWidth: 1.5)
    }

    func wood(in size: CGSize) {
        fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
            Gradient(colors: [color("#6E3A1C"), color("#4A2412"), color("#331709")]),
            center: CGPoint(x: size.width / 2, y: size.height * 0.08), startRadius: 0, endRadius: max(size.width, size.height)))
        var planks = Path()
        var x: CGFloat = 58
        while x < size.width { planks.move(to: CGPoint(x: x, y: 0)); planks.addLine(to: CGPoint(x: x, y: size.height)); x += 60 }
        stroke(planks, with: .color(.black.opacity(0.16)), lineWidth: 2)
        var light = Path()
        light.move(to: CGPoint(x: size.width * 0.64, y: 0))
        light.addLine(to: CGPoint(x: size.width * 0.2, y: 400))
        light.addLine(to: CGPoint(x: size.width * 1.08, y: 400))
        light.closeSubpath()
        fill(light, with: .linearGradient(Gradient(colors: [color("#FFDF9A30"), color("#FFDF9A00")]),
                                          startPoint: .zero, endPoint: CGPoint(x: 0, y: 400)))
    }

    func cloud(x: CGFloat, y: CGFloat, scale d: CGFloat) {
        let white = GraphicsContext.Shading.color(.white)
        func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) {
            fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)), with: white)
        }
        circle(x, y, 18 * d)
        circle(x + 22 * d, y - 8 * d, 22 * d)
        circle(x + 46 * d, y, 17 * d)
        fill(Path(roundedRect: CGRect(x: x - 4 * d, y: y, width: 54 * d, height: 18 * d), cornerRadius: 9 * d), with: white)
    }

    func tree(x: CGFloat, y: CGFloat, scale: CGFloat, color c: Color) {
        shape("M-4 0H4V22H-4Z", color("#8A5A3B"), x: x, y: y, scale: scale)
        shape("M0-50L24 4H-24ZM0-66L18-24H-18Z", c, x: x, y: y, scale: scale)
    }

    func leaf(x: CGFloat, y: CGFloat, degrees: Double, scale: CGFloat, color c: Color) {
        shape("M0 0C-10-14-34-8-38-26-20-34-6-26-2-12-8-34-34-38-32-58-12-60 0-46 0-30-4-54-16-66-6-86 8-72 12-52 4-30 6-46 20-58 36-52 34-36 12-34 4-12 12-26 30-30 40-20 34-6 12-12 0 0Z",
              c, x: x, y: y, scale: scale, degrees: degrees)
    }

    /// The bottom edge of a sheet of cut paper, [y] down, with a little shadow.
    func paperEdge(_ c: Color, y base: CGFloat, wave: CGFloat, flip: Bool = false, width w: CGFloat) {
        let h = wave * (flip ? -1 : 1)
        func path(_ dy: CGFloat) -> Path {
            var p = Path()
            p.move(to: .zero); p.addLine(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w, y: base + dy))
            p.addCurve(to: CGPoint(x: w * 0.5, y: base + dy), control1: CGPoint(x: w * 0.75, y: base + h + dy), control2: CGPoint(x: w * 0.62, y: base + h + dy))
            p.addCurve(to: CGPoint(x: 0, y: base + dy), control1: CGPoint(x: w * 0.32, y: base - h + dy), control2: CGPoint(x: w * 0.2, y: base + h + dy))
            p.closeSubpath()
            return p
        }
        for i in stride(from: 4, through: 1, by: -1) { fill(path(CGFloat(i) * 2.2), with: .color(color("#1D2342").opacity(0.06))) }
        fill(path(0), with: .color(c))
    }

    func squiggle(_ c: Color, in size: CGSize) {
        var p = Path()
        let step = size.width / 8, middle = size.height / 2
        p.move(to: CGPoint(x: 2, y: middle))
        var x: CGFloat = 2
        for _ in 0..<4 {
            p.addQuadCurve(to: CGPoint(x: x + step * 0.96, y: middle), control: CGPoint(x: x + step * 0.48, y: 0)); x += step * 0.96
            p.addQuadCurve(to: CGPoint(x: x + step * 0.96, y: middle), control: CGPoint(x: x + step * 0.48, y: middle * 2)); x += step * 0.96
        }
        stroke(p, with: .color(c), style: StrokeStyle(lineWidth: 4, lineCap: .round))
    }
}

/// Which screen a backdrop is behind.
enum LookTab { case home, library, inbox, offline, other }

/// The page behind a screen. Anything drawn here sits still, so it stays quiet enough to read over.
struct LookBackdrop: View {
    let look: Look
    var tab: LookTab = .other

    var body: some View {
        Canvas(opaque: true, rendersAsynchronously: false) { g, size in
            Self.draw(g, size: size, look: look, tab: tab)
        }
        .clipped()
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    static func draw(_ g: GraphicsContext, size: CGSize, look: Look, tab: LookTab) {
        let all = Path(CGRect(origin: .zero, size: size))
        g.fill(all, with: .color(look.style.page))
        switch look {
        case .comic where tab != .home:
            g.fill(all, with: .color(color("#7DD8FF")))
            g.halftone(color("#4CC9FF"), in: size)
        case .story where tab == .library:
            g.fill(all, with: .color(color("#9BDCF2")))
        case .aurora:
            let blobs: [String] = switch tab {
            case .library: ["#006E68", "#3D2BD0", "#6A1FC0", "#0A5FB0"]
            case .inbox: ["#7A1FD6", "#B02A78", "#2F3BD0", "#5A1FB0"]
            case .offline: ["#0A5FB0", "#5A1FB0", "#006E68", "#3D2BD0"]
            default: ["#B82A80", "#3D2BD0", "#007088", "#7A1FD6"]
            }
            let places = [CGPoint(x: 0.12, y: 0.08), CGPoint(x: 0.95, y: 0.3), CGPoint(x: 0.02, y: 0.6), CGPoint(x: 0.9, y: 0.92)]
            for (i, tone) in blobs.enumerated() {
                g.glow(color(tone), center: CGPoint(x: places[i].x * size.width, y: places[i].y * size.height),
                       radius: min(size.width, size.height) * 0.95)
            }
        case .scrapbook:
            g.squaredPaper(color("#BCD6F0").opacity(0.5), in: size)
        case .arcade:
            g.fill(all, with: .linearGradient(Gradient(colors: [color("#120630"), color("#230A50"), color("#0D0424")]),
                                              startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            g.neonFloor(color("#FF3DF0").opacity(0.22), in: size)
        case .stacks:
            g.wood(in: size)
        default:
            break
        }
    }
}

/// Scenery behind the greeting at the top of Home. It scrolls away with it.
struct LookTopArt: View {
    let look: Look

    var body: some View {
        Canvas { g, size in
            let w = size.width, h = size.height
            switch look {
            case .story:
                g.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                    Gradient(colors: [color("#FFB88A"), color("#FFDDA6")]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.75)))
                g.fill(Path(ellipseIn: CGRect(x: w * 0.8 - 44, y: 78, width: 88, height: 88)), with: .color(color("#FFF4D6")))
                g.cloud(x: w * 0.5, y: 150, scale: 0.8); g.cloud(x: w * 0.66, y: 112, scale: 0.6)
                g.shape("M0 30Q80-30 180 26T360 0V400H0Z", color("#B9E5C4"), x: 0, y: h - 110, scale: w / 360)
                g.tree(x: w * 0.1, y: h - 80, scale: 0.8, color: color("#2E8B6B"))
                g.tree(x: w * 0.92, y: h - 90, scale: 0.9, color: color("#2E8B6B"))
                g.shape("M0 30Q120-20 230 26T360 20V400H0Z", color("#9ADBC0"), x: 0, y: h - 50, scale: w / 360)
            case .paper:
                g.paperEdge(color("#247BA0"), y: h - 40, wave: 30, width: w)
                g.paperEdge(color("#30336B"), y: h - 120, wave: 30, flip: true, width: w)
                g.fill(Path(ellipseIn: CGRect(x: w - 98, y: 48, width: 72, height: 72)), with: .color(color("#1D2342").opacity(0.2)))
                g.fill(Path(ellipseIn: CGRect(x: w - 98, y: 44, width: 72, height: 72)), with: .color(color("#F7B267")))
                g.leaf(x: 22, y: h - 14, degrees: 16, scale: 1.1, color: color("#2A9D8F"))
                g.leaf(x: w - 16, y: h - 10, degrees: -24, scale: 1.3, color: color("#F25C54"))
            case .cover:
                g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color("#F4C430")))
            case .comic:
                g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color("#29A3E0")))
                g.halftone(.white.opacity(0.12), in: size, step: 12)
            case .playground:
                g.fill(Path(ellipseIn: CGRect(x: w - 90, y: -90, width: 180, height: 180)), with: .color(color("#FFC629")))
                g.shape("M-50-50H50V50H-50Z", color("#2B4BFF"), x: w - 210, y: h - 20, scale: 0.6, degrees: 20)
                g.fill(Path(ellipseIn: CGRect(x: w * 0.55, y: h - 34, width: 26, height: 26)), with: .color(color("#FF7AB8")))
            case .premiere:
                g.glow(color("#E63946").opacity(0.55), center: CGPoint(x: w * 0.7, y: h * 0.9), radius: w * 0.6)
            default:
                break
            }
        }
        // Not clipped: the hills run on down behind the first section. Nothing reaches the sidebar.
        .accessibilityHidden(true)
    }

    /// The colour of the date under the greeting.
    static func subInk(_ look: Look) -> Color {
        look == .comic ? .white : ink(look).opacity(0.8)
    }

    /// The colour of the greeting over this art.
    static func ink(_ look: Look) -> Color {
        switch look {
        case .paper: color("#FFF1E0")
        case .comic: color("#FFE03A")
        default: look.style.onPage
        }
    }

    static func height(_ look: Look) -> CGFloat {
        switch look {
        case .story: 250
        case .paper: 230
        case .cover, .comic: 170
        case .playground, .premiere: 150
        default: 0
        }
    }
}

/// Artwork for a book with no cover of its own: a picture of its subject in the look's colours,
/// with the title underneath.
struct LookCoverArt: View {
    let look: Look
    let key: String
    let title: String
    var shelves: [String] = []

    var body: some View {
        let s = look.style
        let ink = s.ink(for: key)
        let motif = Motif.of(title: title, shelves: shelves, key: key)
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                ink.bg
                Canvas { g, size in
                    g.motif(motif, ink: ink, outline: s.coverStroke, width: size.width)
                    g.fill(Path(CGRect(x: 0, y: size.width * 1.02, width: size.width, height: size.height)), with: .color(ink.bg))
                }
                if w >= 60 {
                    let part: CGFloat = (title.count > 44 ? 0.078 : title.count > 26 ? 0.094 : 0.118) * min(max(s.scale, 0.85), 1.2)
                    let fontSize = w * part
                    Text(title)
                        .font(LookFonts.font(s.display, size: fontSize, weight: s.weight))
                        .tracking(s.tracking * fontSize)
                        .foregroundStyle(ink.ink)
                        .lineLimit(title.count > 44 ? 4 : 3)
                        .lineSpacing(-fontSize * 0.12)
                        .padding(.leading, w * 0.08)
                        .padding(.trailing, w * 0.05)
                        .offset(y: w * 1.045)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
