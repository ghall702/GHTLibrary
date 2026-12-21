import AppKit
import SwiftUI

extension Color {
    static let brandNavy = Color(red: 0.07, green: 0.16, blue: 0.32)
    static let brandGold = Color(red: 0.80, green: 0.64, blue: 0.27)
}

/// A book cover from memory: the small public thumbnail, or the full-size
/// cover via a five-minute link. Falls back to a titled placeholder.
struct CoverView: View {
    @Environment(AppModel.self) private var model
    let bookID: String
    let title: String
    let thumbURL: URL?
    var fullSize = false

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                placeholder
            }
        }
        .aspectRatio(2 / 3, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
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

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [.brandNavy, .brandNavy.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 8) {
                Rectangle().fill(Color.brandGold).frame(width: 28, height: 2)
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .serif))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(5)
                    .padding(.horizontal, 10)
                Rectangle().fill(Color.brandGold).frame(width: 28, height: 2)
            }
        }
    }
}

/// Shown on books kept on this Mac.
struct OfflineBadge: View {
    var body: some View {
        Image(systemName: "arrow.down.circle.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, Color.accentColor)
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
    let title: String
    var trailing: AnyView?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title2.weight(.semibold))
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
