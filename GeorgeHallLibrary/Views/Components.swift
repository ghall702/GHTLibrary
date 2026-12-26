import AppKit
import SwiftUI

extension Color {
    static let brandNavy = Color(red: 0.07, green: 0.16, blue: 0.32)
    static let brandGold = Color(red: 0.80, green: 0.64, blue: 0.27)
}

/// A book cover from memory: the small public thumbnail, or the full-size
/// cover via a five-minute link. Without one, artwork for its subject in the look's colours.
struct CoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.look) private var look
    let bookID: String
    let title: String
    let thumbURL: URL?
    var fullSize = false
    var shelves: [String] = []

    @State private var image: NSImage?

    var body: some View {
        let s = look.style
        let shape = RoundedRectangle(cornerRadius: s.coverCorner, style: .continuous)
        // A fixed 2:3 box that the picture fills, so a cover of any shape can't spill over its neighbours.
        Color.clear
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    LookCoverArt(look: look, key: bookID, title: title, shelves: shelves)
                }
            }
            .clipShape(shape)
            .contentShape(shape)
        .overlay {
            switch look {
            case .comic: GeometryReader { g in shape.strokeBorder(color("#141414"), lineWidth: g.size.width < 72 ? 2 : 3) }
            case .story, .scrapbook: GeometryReader { g in shape.strokeBorder(.white, lineWidth: g.size.width < 72 ? 2 : 4) }
            case .arcade: shape.strokeBorder(s.ink(for: bookID).a.opacity(0.8), lineWidth: 2)
            case .stacks:
                LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.07)],
                               startPoint: .leading, endPoint: .trailing).clipShape(shape)
            default: EmptyView()
            }
        }
        .background {
            if look == .comic { color("#141414").offset(x: 4, y: 4) }
        }
        .shadow(color: .black.opacity(look == .comic || look == .playground || look == .cover || look == .arcade ? 0 : look == .stacks || look == .paper ? 0.3 : 0.18),
                radius: look == .stacks || look == .paper ? 8 : 4, y: 2)
        .task(id: bookID) {
            if fullSize, model.network.isOnline,
               let full = await ImageLoader.shared.fullCover(bookID: bookID, api: model.api) {
                image = full
            } else if let thumbURL {
                image = await ImageLoader.shared.image(for: thumbURL)
            }
        }
        .accessibilityLabel(Text("Cover of \(title)"))
    }
}

/// Tilts a cover and tapes it down, where the look calls for it.
struct LookTileCover<Content: View>: View {
    @Environment(\.look) private var look
    var index = 0
    @ViewBuilder let content: Content

    var body: some View {
        let tilt: Double = switch look {
        case .scrapbook: [-2, 2.4, 1.6, -2.4][index % 4]
        case .paper: [-1.4, 1.2, 0.8, -1][index % 4]
        default: 0
        }
        content
            .rotationEffect(.degrees(tilt))
            .overlay(alignment: .top) {
                if look == .scrapbook {
                    Tape(color: ["#7FD1AE", "#FFD166", "#4F86F7", "#FF8FA3"].map(color)[index % 4],
                         degrees: index % 2 == 0 ? 4 : -6)
                        .offset(y: -8)
                }
            }
    }
}

/// Shown on books kept on this Mac.
struct OfflineBadge: View {
    @Environment(\.look) private var look

    var body: some View {
        Image(systemName: "arrow.down.circle.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(look.style.barPick == nil ? look.style.page : look.style.onBarPick,
                             look.style.barPick ?? look.style.accent)
            .font(.system(size: 18))
            .help("Kept on this Mac")
            .accessibilityLabel("Kept on this Mac")
    }
}

/// Opens a book in a reader window, or on the website when this person may
/// not open books in the app.
@MainActor
struct BookOpener {
    let model: AppModel
    let openWindow: OpenWindowAction

    func open(_ bookID: String) {
        if model.canOpenBooksInApp {
            openWindow(id: "reader", value: bookID)
        } else {
            let url = model.catalogue.book(bookID)?.webURL ?? AppConfig.siteURL
            NSWorkspace.shared.open(url)
        }
    }
}

/// Lets a view learn which NSWindow it is in.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = TrackingView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class TrackingView: NSView {
        var onWindow: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }
}

struct SectionHeader: View {
    @Environment(\.look) private var look
    let title: String
    var trailing: AnyView?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            LookTitle(text: title, size: 22)
            Spacer()
            trailing
        }
    }
}

extension Date {
    var relativeDescription: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: self, relativeTo: Date())
    }
}
