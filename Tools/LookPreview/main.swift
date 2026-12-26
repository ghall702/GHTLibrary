// Renders a picture of every look, so they can be checked without running the app.
// Built and run by CI only: swiftc GeorgeHallLibrary/Look/{Look,LookFonts,SVGPath,LookArt,LookViews}.swift Tools/LookPreview/main.swift
import AppKit
import SwiftUI

struct Sample: View {
    let look: Look
    private let books = [("Forces and Motion", "k1"), ("The Human Body", "k2"), ("Algebra Practice", "k3"),
                         ("Tudor England", "k4"), ("Poems for Night", "k5"), ("Essay Writing", "k6")]

    var body: some View {
        let s = look.style
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("George Hall Library").font(look.display(15)).foregroundStyle(s.onBar).padding(.bottom, 8)
                ForEach(["Home", "All Books", "Sent to You", "On This Mac"], id: \.self) { name in
                    let on = name == "Home"
                    Text(name).font(look.body(13, weight: on ? 700 : 500))
                        .foregroundStyle(on ? s.onBarPick : s.onBar)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(on ? (s.barPick ?? s.onBar.opacity(0.1)) : .clear, in: RoundedRectangle(cornerRadius: min(s.corner, 10)))
                }
                Spacer()
            }
            .padding(12)
            .frame(width: 190)
            .background(s.bar)
            ZStack(alignment: .topLeading) {
                LookBackdrop(look: look, tab: .home)
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        LookTitle(text: look.greeting(name: "George", hour: 10), size: look == .cover ? 54 : 34,
                                  color: LookTopArt.height(look) > 0 ? LookTopArt.ink(look) : nil)
                        Text("Saturday, 26 December 2026").font(look.body(13, weight: 500))
                            .foregroundStyle((LookTopArt.height(look) > 0 ? LookTopArt.ink(look) : s.onPage).opacity(0.8))
                    }
                    .padding(.horizontal, 28).padding(.top, 28)
                    .padding(.bottom, max(LookTopArt.height(look) - 120, 16))
                    .frame(maxWidth: .infinity, minHeight: LookTopArt.height(look), alignment: .topLeading)
                    .background(alignment: .top) { if LookTopArt.height(look) > 0 { LookTopArt(look: look) } }
                    VStack(alignment: .leading, spacing: 14) {
                        LookHeading(title: s.newest, action: "All Books")
                        HStack(alignment: .top, spacing: 18) {
                            ForEach(Array(books.enumerated()), id: \.offset) { i, b in
                                VStack(alignment: .leading, spacing: 6) {
                                    LookCoverArt(look: look, key: b.1, title: b.0)
                                        .aspectRatio(2 / 3, contentMode: .fit)
                                        .clipShape(RoundedRectangle(cornerRadius: s.coverCorner))
                                        .rotationEffect(.degrees(look == .scrapbook ? [-2, 2.4, 1.6, -2.4][i % 4] : 0))
                                    Text(b.0).font(look.body(12, weight: 700)).foregroundStyle(look == .comic ? color("#141414") : s.onPage).lineLimit(1)
                                    if i < 2 { LookProgress(part: i == 0 ? 0.6 : 0.25) }
                                }
                                .frame(width: 104)
                            }
                        }
                        HStack(spacing: 12) {
                            Button(s.start) {}.buttonStyle(LookButtonStyle())
                            Button("Keep Offline") {}.buttonStyle(LookButtonStyle(loud: false))
                            LookCard(index: 1) {
                                Text("From Mr Hall: read chapter 3").font(look.body(13, weight: 600)).padding(12)
                            }
                        }
                    }
                    .padding(.horizontal, 28)
                }
            }
        }
        .frame(width: 1000, height: 600)
        .environment(\.look, look)
        .environment(\.colorScheme, s.lightPage == false ? .dark : .light)
    }
}

@main
struct Preview {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        print("styles", Look.allCases.map { $0.style.covers.count })
        let args = CommandLine.arguments
        let fonts = URL(fileURLWithPath: args[1])
        let out = URL(fileURLWithPath: args[2])
        let urls = try FileManager.default.contentsOfDirectory(at: fonts, includingPropertiesForKeys: nil).filter { $0.pathExtension == "ttf" }
        LookFonts.register(urls: urls)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // The CI machine has no GPU, so draw through AppKit rather than ImageRenderer.
        func save(_ view: some View, _ name: String) throws {
            let host = NSHostingView(rootView: view)
            let size = host.fittingSize
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { print("no image for \(name)"); return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
        }
        for look in Look.allCases { print("render", look.label); try save(Sample(look: look), look.rawValue.lowercased()) }
        let swatches = LazyVGrid(columns: Array(repeating: GridItem(.fixed(190), spacing: 14), count: 4), spacing: 14) {
            ForEach(Look.allCases) { look in LookSwatch(look: look, on: look == .playground) {} }
        }
        .padding(20).frame(width: 860).background(Color.white).environment(\.look, .playground)
        try save(swatches, "picker")
        print("rendered", Look.allCases.count + 1)
    }
}
