import SwiftUI

/// "Aurora Glow": Copilot's light, colourful look. Always light, even in dark mode.
enum Aurora {
    static let canvas = Color(hex: 0xFBFAFF)
    static let ink = Color(hex: 0x1B1B2E)
    static let muted = Color(hex: 0x6B6788)
    static let placeholder = Color(hex: 0x8A86A3)
    static let hairline = Color(hex: 0xE7E3F5)
    static let hairlineHover = Color(hex: 0xC9BDF0)
    static let card = Color.white
    static let chipBackground = Color(hex: 0xEEF3FF)
    static let chipIcon = Color(hex: 0x2563EB)
    static let cyan = Color(hex: 0x0CBAF5)
    static let violet = Color(hex: 0x933AFF)
    static let pink = Color(hex: 0xFF329A)
    static let orange = Color(hex: 0xFF983E)
    static let yellow = Color(hex: 0xFFE500)
    static let glowBase = Color(hex: 0x238FF3)

    static let rainbow = LinearGradient(colors: [cyan, violet, pink, yellow], startPoint: .leading, endPoint: .trailing)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// The 2 pt rainbow line under the header.
struct RainbowLine: View {
    var body: some View {
        Aurora.rainbow.frame(height: 2)
    }
}

/// Five soft colour washes behind the thread, slowly breathing (14 s).
struct AuroraBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    private struct Wash {
        let color: Color
        let opacity: Double
        let center: CGPoint
        let size: CGSize
    }

    private let washes: [Wash] = [
        Wash(color: Aurora.yellow, opacity: 0.31, center: CGPoint(x: 0.08, y: 0.95), size: CGSize(width: 0.40, height: 0.45)),
        Wash(color: Aurora.orange, opacity: 0.23, center: CGPoint(x: 0.35, y: 1.05), size: CGSize(width: 0.35, height: 0.40)),
        Wash(color: Aurora.pink, opacity: 0.23, center: CGPoint(x: 0.95, y: 0.90), size: CGSize(width: 0.40, height: 0.50)),
        Wash(color: Aurora.violet, opacity: 0.25, center: CGPoint(x: 0.95, y: 0.05), size: CGSize(width: 0.45, height: 0.50)),
        Wash(color: Aurora.cyan, opacity: 0.23, center: CGPoint(x: 0.15, y: 0.00), size: CGSize(width: 0.45, height: 0.45)),
    ]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Aurora.canvas
                ZStack {
                    ForEach(washes.indices, id: \.self) { index in
                        let wash = washes[index]
                        // Radii are half the stated width and height.
                        Ellipse()
                            .fill(EllipticalGradient(colors: [wash.color.opacity(wash.opacity), wash.color.opacity(0)],
                                                     center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
                            .frame(width: geo.size.width * wash.size.width * 2,
                                   height: geo.size.height * wash.size.height * 2)
                            .position(x: geo.size.width * wash.center.x, y: geo.size.height * wash.center.y)
                    }
                }
                .opacity(reduceMotion ? 1 : (breathe ? 1 : 0.85))
                .scaleEffect(reduceMotion ? 1 : (breathe ? 1.06 : 1))
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { if !reduceMotion { startBreathing() } }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced { breathe = false } else { startBreathing() }
        }
    }

    private func startBreathing() {
        withAnimation(.easeInOut(duration: 14).repeatForever(autoreverses: true)) { breathe = true }
    }
}

/// The vivid multicolour fill used by make cards, the send button and the
/// Download PDF button. Drawn 25 % larger than its shape and slowly drifting.
struct GlowFill: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                Aurora.glowBase
                // 110° CSS gradient: towards the right and slightly down.
                LinearGradient(stops: [
                    .init(color: Color(hex: 0x48CBA3), location: 0),
                    .init(color: Color(hex: 0x248AF8), location: 0.48),
                    .init(color: Color(hex: 0xBD30DC), location: 1),
                ], startPoint: UnitPoint(x: 0.03, y: 0.33), endPoint: UnitPoint(x: 0.97, y: 0.67))
                blob(Gradient(colors: [Aurora.yellow, Color(hex: 0xDCE82A).opacity(0.6), Aurora.yellow.opacity(0)]),
                     at: UnitPoint(x: 0.19, y: 0.82), radius: max(w, h) * 0.55)
                blob(Gradient(colors: [Aurora.orange, Aurora.orange.opacity(0)]), at: UnitPoint(x: 0.43, y: 0.90),
                     radius: max(w, h) * 0.5)
                blob(Gradient(colors: [Aurora.pink, Aurora.pink.opacity(0)]), at: UnitPoint(x: 0.82, y: 0.77),
                     radius: max(w, h) * 0.55)
                blob(Gradient(colors: [Aurora.violet, Aurora.violet.opacity(0)]), at: UnitPoint(x: 0.90, y: 0.16),
                     radius: max(w, h) * 0.55)
                blob(Gradient(colors: [Aurora.cyan, Aurora.cyan.opacity(0)]), at: UnitPoint(x: 0.18, y: 0.14),
                     radius: max(w, h) * 0.5)
            }
            .frame(width: w * 1.25, height: h * 1.25)
            .scaleEffect(reduceMotion ? 1.05 : (drift ? 1.07 : 1.04))
            .rotationEffect(.degrees(reduceMotion ? 0 : (drift ? 3 : -3)))
            .offset(x: reduceMotion ? 0 : (drift ? w * 0.02 : -w * 0.02),
                    y: reduceMotion ? 0 : (drift ? -h * 0.02 : h * 0.02))
            .position(x: w / 2, y: h / 2)
        }
        .clipped()
        .allowsHitTesting(false)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 11).repeatForever(autoreverses: true)) { drift = true }
        }
    }

    private func blob(_ gradient: Gradient, at point: UnitPoint, radius: CGFloat) -> some View {
        RadialGradient(gradient: gradient, center: point, startRadius: 0, endRadius: max(radius, 12))
    }
}

extension View {
    /// A glow surface clipped to `shape`, with its violet shadow.
    func glowSurface<S: Shape>(_ shape: S, highlighted: Bool = false) -> some View {
        background(GlowFill().clipShape(shape))
            .brightness(highlighted ? 0.06 : 0)
            .saturation(highlighted ? 1.1 : 1)
            .shadow(color: Color(hex: 0x8A36FF).opacity(0.45), radius: 10, y: 6)
    }

    /// White text on glow surfaces carries a soft shadow.
    func glowText() -> some View {
        foregroundStyle(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 1)
    }
}

/// George's Copilot logo, never tinted.
struct CopilotLogo: View {
    var size: CGFloat

    var body: some View {
        Image("CopilotLogo")
            .resizable()
            .renderingMode(.original)
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityLabel("Copilot")
    }
}

/// White card with a hairline border that darkens on hover or press.
struct CopilotCardButtonStyle: ButtonStyle {
    var radius: CGFloat = 16

    func makeBody(configuration: Configuration) -> some View {
        CardBody(configuration: configuration, radius: radius)
    }

    private struct CardBody: View {
        let configuration: Configuration
        let radius: CGFloat
        @State private var hovering = false

        var body: some View {
            configuration.label
                .background(Aurora.card, in: RoundedRectangle(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(hovering || configuration.isPressed ? Aurora.hairlineHover : Aurora.hairline))
                .contentShape(RoundedRectangle(cornerRadius: radius))
                .onHover { hovering = $0 }
        }
    }
}

/// Glow fill clipped to a shape; brighter on hover or press.
struct GlowButtonStyle<S: Shape>: ButtonStyle {
    let shape: S

    func makeBody(configuration: Configuration) -> some View {
        GlowBody(configuration: configuration, shape: shape)
    }

    private struct GlowBody: View {
        let configuration: Configuration
        let shape: S
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .glowSurface(shape, highlighted: hovering || configuration.isPressed)
                .opacity(isEnabled ? 1 : 0.5)
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}
