import AppKit
import PDFKit
import SwiftUI

/// Shows a downloaded Copilot sheet (the server's own designed PDF) and lets
/// the pupil save, share or print it. Sheets are the pupil's study material,
/// not book content, so these are allowed here (and only here).
struct CopilotSheetPreview: View {
    let item: CopilotSheetPreviewItem
    @Environment(\.dismiss) private var dismiss
    @State private var shareAnchor: NSView?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                CopilotLogo(size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.file.title).font(.headline).lineLimit(1)
                    if !item.file.label.isEmpty {
                        Text(item.file.label).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Save…", systemImage: "square.and.arrow.down", action: save)
                Button("Share…", systemImage: "square.and.arrow.up", action: share)
                    .background(AnchorView { shareAnchor = $0 })
                Button("Print…", systemImage: "printer", action: printSheet)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            SheetPDFView(data: item.data)
        }
        .frame(minWidth: 640, idealWidth: 760, minHeight: 620, idealHeight: 860)
        .environment(\.colorScheme, .light)
    }

    private var document: PDFDocument? { PDFDocument(data: item.data) }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.file.filename
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? item.data.write(to: url, options: .atomic)
    }

    private func share() {
        guard let url = CopilotFileCache.namedCopy(of: item.file, user: item.userID) else { return }
        let picker = NSSharingServicePicker(items: [url])
        if let anchor = shareAnchor {
            picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        }
    }

    private func printSheet() {
        guard let document,
              let operation = document.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleToFit,
                                                      autoRotate: true) else { return }
        operation.jobTitle = (item.file.filename as NSString).deletingPathExtension
        operation.showsPrintPanel = true
        operation.run()
    }
}

private struct SheetPDFView: NSViewRepresentable {
    let data: Data

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = NSColor(white: 0.93, alpha: 1)
        view.document = PDFDocument(data: data)
        return view
    }

    func updateNSView(_ nsView: PDFView, context: Context) {}
}

/// Reports the NSView behind a SwiftUI view (to anchor the share picker).
private struct AnchorView: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onResolve(view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
