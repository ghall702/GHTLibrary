import SwiftUI

private let black = color("#141414")

/// Heading lettering in the current look.
struct LookTitle: View {
    @Environment(\.look) private var look
    let text: String
    var size: CGFloat = 30
    var color: Color?

    var body: some View {
        Text(text)
            .font(look.display(size))
            .tracking(look.tracking(size))
            .foregroundStyle(color ?? look.style.onPage)
            .shadow(color: look == .arcade && size >= 24 ? look.style.accent.opacity(0.9) : .clear, radius: 12)
            .shadow(color: look == .comic && size >= 24 ? black : .clear, radius: 0, x: 3, y: 3)
            .rotationEffect(.degrees(look == .scrapbook ? -2 : 0), anchor: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A section heading with an optional action beside it.
struct LookHeading: View {
    @Environment(\.look) private var look
    let title: String
    var action: String?
    var onAction: () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            LookTitle(text: title, size: 22)
            Spacer()
            if let action {
                Button(action, action: onAction)
                    .buttonStyle(.plain)
                    .font(look.body(13, weight: 700))
                    .foregroundStyle(look.style.lightPage == false ? look.style.accent : look.style.primary)
            }
        }
        if look == .scrapbook {
            Canvas { g, size in g.squiggle(color("#E85555"), in: size) }
                .frame(width: 140, height: 10)
                .padding(.top, -6)
        }
    }
}

/// A card in the current look. [index] varies the colour or tilt where the look calls for it.
struct LookCard<Content: View>: View {
    @Environment(\.look) private var look
    var index = 0
    @ViewBuilder let content: Content

    var body: some View {
        let s = look.style
        let shape = RoundedRectangle(cornerRadius: s.corner, style: .continuous)
        let neon = ["#38FFB0", "#22E6FF", "#FF9F1C", "#FF3DF0"].map(color)
        let notes = ["#FFF3A3", "#E2F4EA", "#FFE1E8", "#E5E9FF"].map(color)
        let inner = content.foregroundStyle(s.onCard)
        switch look {
        case .comic:
            inner.background(s.card).overlay(Rectangle().strokeBorder(black, lineWidth: 3))
                .background(black.offset(x: 4, y: 4))
        case .story:
            inner.background(s.card, in: shape)
                .background(color("#23305A").opacity(0.16).clipShape(shape).offset(y: 6))
        case .aurora:
            inner.background(s.card, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.4), lineWidth: 1))
        case .cover:
            inner.background(s.card).overlay(alignment: .top) { black.frame(height: 2) }
        case .scrapbook:
            inner.background(notes[index % notes.count])
                .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                .rotationEffect(.degrees(index % 2 == 0 ? -0.7 : 0.7))
        case .arcade:
            inner.background(s.card, in: shape).overlay(shape.strokeBorder(neon[index % neon.count], lineWidth: 2))
        case .paper:
            inner.background(s.card, in: shape).shadow(color: color("#1D2342").opacity(0.25), radius: 8, y: 4)
        default:
            inner.background(s.card, in: shape)
        }
    }
}

/// Buttons in the current look: loud for the main thing on a screen, quiet for the rest.
struct LookButtonStyle: ButtonStyle {
    @Environment(\.look) private var look
    @Environment(\.isEnabled) private var enabled
    var loud = true
    var compact = false

    private struct Skin { var fill: Color; var ink: Color; var radius: CGFloat; var depth: Color?; var line: (Color, CGFloat)? }

    private var skin: Skin {
        let s = look.style
        switch look {
        case .playground: return loud ? Skin(fill: s.primary, ink: s.onPrimary, radius: 30) : Skin(fill: color("#DAD2FB"), ink: s.onCard, radius: 30)
        case .premiere: return loud ? Skin(fill: s.primary, ink: s.onPrimary, radius: 10) : Skin(fill: color("#2A2D38"), ink: .white, radius: 10)
        case .comic: return Skin(fill: loud ? s.primary : color("#FFE03A"), ink: loud ? .white : black, radius: 2, depth: black, line: (black, 3))
        case .story: return loud ? Skin(fill: color("#5543CC"), ink: .white, radius: 22, depth: color("#35278F"))
            : Skin(fill: color("#EEF0FB"), ink: color("#23305A"), radius: 22, depth: color("#C3C9E6"))
        case .aurora: return loud ? Skin(fill: .white, ink: s.onPrimary, radius: 30)
            : Skin(fill: .white.opacity(0.16), ink: .white, radius: 30, line: (.white.opacity(0.5), 1))
        case .cover: return loud ? Skin(fill: s.primary, ink: .white, radius: 0) : Skin(fill: .white, ink: black, radius: 0, line: (black, 2))
        case .scrapbook: return loud ? Skin(fill: s.primary, ink: .white, radius: 26, depth: color("#1F438F")) : Skin(fill: .white, ink: s.onPage, radius: 22, line: (color("#2B2B3A"), 2))
        case .arcade: return loud ? Skin(fill: s.primary, ink: s.onPrimary, radius: 14) : Skin(fill: color("#120630"), ink: .white, radius: 14, line: (s.accent, 2))
        case .stacks: return loud ? Skin(fill: color("#1F6F5C"), ink: color("#FFF4E0"), radius: 10, depth: color("#103D32"))
            : Skin(fill: color("#FFF4E0"), ink: color("#3A1D10"), radius: 10, line: (color("#3A1D10"), 2))
        case .paper: return loud ? Skin(fill: s.primary, ink: .white, radius: 28) : Skin(fill: color("#FFDDB8"), ink: s.onPage, radius: 28)
        case .classic: return loud ? Skin(fill: s.primary, ink: s.onPrimary, radius: 30) : Skin(fill: s.soft, ink: s.onSoft, radius: 30)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let skin = skin
        let pressed = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: skin.radius, style: .continuous)
        let drop: CGFloat = look == .comic ? 4 : 5
        let size: CGFloat = compact ? 14 : loud ? 16 : 15
        configuration.label
            .font(LookFonts.font(look.style.display, size: size * look.style.scale, weight: max(look.style.weight, 600)))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(skin.ink)
            .padding(.horizontal, compact ? 14 : 20)
            .frame(minHeight: compact ? 32 : 40)
            .background(skin.fill.opacity(enabled ? 1 : 0.4), in: shape)
            .overlay { if let line = skin.line { shape.strokeBorder(line.0, style: StrokeStyle(lineWidth: line.1, dash: look == .scrapbook && !loud ? [7, 5] : [])) } }
            .background {
                if let depth = skin.depth, !pressed { shape.fill(depth).offset(x: look == .comic ? drop : 0, y: drop) }
                if look == .arcade, loud { Capsule().fill(skin.fill.opacity(0.35)).blur(radius: 14) }
                if look == .paper { shape.fill(color("#1D2342").opacity(0.12)).offset(y: 4).blur(radius: 2) }
            }
            .offset(x: pressed && look == .comic ? 3 : 0, y: pressed && skin.depth != nil ? 3 : 0)
            .scaleEffect(pressed && skin.depth == nil ? 0.97 : 1)
            .contentShape(shape)
            .animation(.easeOut(duration: 0.12), value: pressed)
    }
}

/// Reading progress, drawn to suit the look.
struct LookProgress: View {
    @Environment(\.look) private var look
    let part: Double

    var body: some View {
        let fill: Color = switch look {
        case .arcade: color("#FF3DF0")
        case .story: color("#FF8A5B")
        case .stacks: color("#F3C969")
        default: look.style.accent
        }
        let track = look.style.lightPage == false ? Color.white.opacity(0.2) : color("#1D2342").opacity(0.13)
        let square = look == .comic || look == .cover
        GeometryReader { geo in
            let w = max(geo.size.height, geo.size.width * min(max(part, 0), 1))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: square ? 0 : 4).fill(track)
                RoundedRectangle(cornerRadius: square ? 0 : 4)
                    .fill(look == .arcade ? AnyShapeStyle(LinearGradient(colors: [color("#22E6FF"), fill], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(fill))
                    .frame(width: w)
            }
        }
        .frame(height: 8)
        .accessibilityLabel("\(Int((part * 100).rounded())) percent read")
    }
}

/// A strip of sticky tape, for the scrapbook.
struct Tape: View {
    let color: Color
    let degrees: Double

    var body: some View {
        Rectangle()
            .fill(color.opacity(0.75))
            .frame(width: 64, height: 20)
            .mask(ZigZagEdges())
            .rotationEffect(.degrees(degrees))
            .accessibilityHidden(true)
    }

    private struct ZigZagEdges: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            let teeth = 5, step = rect.height / CGFloat(teeth)
            p.move(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: rect.width, y: 0))
            for i in 0..<teeth { p.addLine(to: CGPoint(x: rect.width - (i % 2 == 0 ? 4 : 0), y: step * CGFloat(i) + step / 2)) }
            p.addLine(to: CGPoint(x: rect.width, y: rect.height))
            p.addLine(to: CGPoint(x: 0, y: rect.height))
            for i in (0..<teeth).reversed() { p.addLine(to: CGPoint(x: i % 2 == 0 ? 4 : 0, y: step * CGFloat(i) + step / 2)) }
            p.closeSubpath()
            return p
        }
    }
}

/// A wooden shelf, for The Stacks.
struct Plank: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(color("#E9B77C")).frame(height: 2)
            LinearGradient(colors: [color("#C98A4B"), color("#8A5227")], startPoint: .top, endPoint: .bottom).frame(height: 14)
            LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom).frame(height: 12)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Choosing a look

/// Choosing a look. Everything changes as each one is clicked, and nothing is saved until it is
/// confirmed. [canCancel] is false straight after signing in, when one has to be chosen.
struct LookPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let canCancel: Bool

    private var store: LookStore { LookStore.shared }

    var body: some View {
        let trying = store.shown
        ZStack(alignment: .bottom) {
            LookBackdrop(look: trying, tab: .home)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        LookTitle(text: "Pick your look", size: 34)
                        Text(canCancel ? "Click one to try it on." : "Click one to try it on. You can change it whenever you like in Settings.")
                            .font(trying.body(14))
                            .foregroundStyle(trying.style.onPage)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 220), spacing: 16)], spacing: 16) {
                        ForEach(Look.allCases) { look in
                            LookSwatch(look: look, on: look == trying) { store.trying = look }
                        }
                    }
                }
                .padding(24)
                .padding(.bottom, 80)
            }
            HStack(spacing: 12) {
                if canCancel {
                    Button("Cancel") { store.trying = nil; dismiss() }
                        .buttonStyle(LookButtonStyle(loud: false))
                        .keyboardShortcut(.cancelAction)
                }
                Button("Use \(trying.label)") {
                    store.pick(trying, personID: model.me?.id)
                    dismiss()
                }
                .buttonStyle(LookButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
            .frame(maxWidth: .infinity)
            .padding(16)
            .background(trying.style.raised)
        }
        .environment(\.look, trying)
        .preferredColorScheme(trying.style.colorScheme)
        .frame(width: 820, height: 640)
        .animation(.easeInOut(duration: 0.2), value: trying)
        .interactiveDismissDisabled(!canCancel)
        .onDisappear { store.trying = nil }
    }
}

/// A small picture of [look], drawn in its own colours and lettering.
private struct LookSwatch: View {
    @Environment(\.look) private var outer
    let look: Look
    let on: Bool
    let onClick: () -> Void

    private static let samples: [(title: String, key: String)] = [("Space and forces", "c"), ("Cells", "a"), ("Maths", "b")]

    var body: some View {
        let s = look.style
        Button(action: onClick) {
            ZStack(alignment: .topLeading) {
                Canvas { g, size in
                    LookBackdrop.draw(g, size: size, look: look, tab: look == .playground || look == .paper ? .home : .library)
                    let w = size.width, h = size.height
                    switch look {
                    case .playground:
                        g.fill(Path(ellipseIn: CGRect(x: w - 52, y: -52, width: 104, height: 104)), with: .color(color("#FFC629")))
                        g.shape("M-50-50H50V50H-50Z", color("#2B4BFF"), x: 6, y: h, degrees: 20)
                    case .premiere: g.glow(color("#E63946").opacity(0.8), center: CGPoint(x: w * 0.5, y: h * 0.75), radius: w * 0.8)
                    case .cover: g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color("#F4C430")))
                    case .paper:
                        g.paperEdge(color("#247BA0"), y: 148, wave: 18, width: w)
                        g.paperEdge(color("#30336B"), y: 96, wave: 18, flip: true, width: w)
                    case .story:
                        g.cloud(x: w * 0.56, y: 98, scale: 0.6)
                        g.shape("M0 40Q90 0 180 34T360 10V200H0Z", color("#9ADBC0"), x: 0, y: h - 66, scale: w / 360)
                    default: break
                    }
                }
                Text(look.label)
                    .font(look.display(20))
                    .tracking(look.tracking(20))
                    .foregroundStyle(look == .paper ? color("#FFF1E0") : look == .comic ? black : s.onPage)
                    .padding(14)
                    .frame(maxWidth: look == .playground ? 140 : .infinity, alignment: .leading)
                covers
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 16)
            }
            .frame(height: 204)
            .clipShape(RoundedRectangle(cornerRadius: on ? 15 : 21, style: .continuous))
            .padding(on ? 6 : 1)
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(on ? outer.style.onPage : outer.style.onPage.opacity(0.25), lineWidth: on ? 4 : 1))
            .overlay(alignment: .topTrailing) {
                if on {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(outer.style.page)
                        .frame(width: 26, height: 26)
                        .background(outer.style.onPage, in: Circle())
                        .padding(9)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .environment(\.colorScheme, .light)
        .accessibilityLabel("\(look.label). \(look.blurb)")
        .accessibilityAddTraits(on ? .isSelected : [])
        .help(look.blurb)
    }

    private var covers: some View {
        let s = look.style
        let flat: Set<Look> = [.premiere, .cover, .arcade, .stacks, .classic]
        return ZStack(alignment: .bottom) {
            ForEach(0..<3, id: \.self) { i in
                let ink = s.covers[[3, 1, 0][i] % s.covers.count]
                let shape = RoundedRectangle(cornerRadius: s.coverCorner * 0.6, style: .continuous)
                Group {
                    if look == .classic {
                        ZStack { ink.bg; ink.a.frame(width: 30, height: 2) }
                    } else {
                        Canvas { g, size in
                            g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ink.bg))
                            g.motif([Motif.rocket, .cell, .maths][i], ink: ink, outline: s.coverStroke, width: size.width)
                            g.fill(Path(CGRect(x: 0, y: size.width * 1.02, width: size.width, height: size.height)), with: .color(ink.bg))
                        }
                    }
                }
                .frame(width: 58, height: 81)
                .clipShape(shape)
                .overlay {
                    switch look {
                    case .comic: shape.strokeBorder(black, lineWidth: 2)
                    case .story, .scrapbook: shape.strokeBorder(.white, lineWidth: 2)
                    case .arcade: shape.strokeBorder(ink.a, lineWidth: 1.5)
                    case .aurora: shape.strokeBorder(.white.opacity(0.5), lineWidth: 1)
                    default: EmptyView()
                    }
                }
                .rotationEffect(.degrees(flat.contains(look) ? 0 : Double(i - 1) * 7))
                .offset(x: CGFloat(i - 1) * 42, y: i == 1 ? -8 : 0)
                .zIndex(i == 1 ? 1 : 0)
            }
            if look == .stacks { Plank().frame(width: 150).offset(y: 22) }
        }
        .frame(width: 140, height: 100)
    }
}
