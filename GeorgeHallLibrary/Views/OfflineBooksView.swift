import SwiftUI

struct OfflineBooksView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var confirmRemoveAll = false

    var body: some View {
        Group {
            if model.offline.entries.isEmpty {
                ContentUnavailableView("No Books on This Mac", systemImage: "arrow.down.circle",
                                       description: Text("Choose Keep Offline on a book to read it without an internet connection for 30 days."))
            } else {
                List {
                    Section {
                        ForEach(model.offline.sortedEntries) { entry in
                            row(entry)
                        }
                    } header: {
                        Text("\(model.offline.entries.count) \(model.offline.entries.count == 1 ? "book" : "books") · \(model.offline.totalBytes.byteString) used")
                    } footer: {
                        Text("Books on this Mac are encrypted and can only be opened in this app while you're signed in. They're renewed automatically when you're online.")
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("On This Mac")
        .toolbar {
            ToolbarItem {
                Button("Remove All") { confirmRemoveAll = true }
                    .disabled(model.offline.entries.isEmpty)
            }
        }
        .confirmationDialog("Remove all books from this Mac?", isPresented: $confirmRemoveAll) {
            Button("Remove All", role: .destructive) { model.offline.removeAll() }
        } message: {
            Text("You can keep them offline again while you're online.")
        }
    }

    private func row(_ entry: OfflineEntry) -> some View {
        HStack(spacing: 14) {
            CoverView(bookID: entry.bookID, title: entry.title, thumbURL: entry.coverThumbURL)
                .frame(width: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title).font(.body.weight(.medium))
                if !entry.authors.isEmpty {
                    Text(entry.authors.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary)
                }
                Text("\(entry.byteCount.byteString) · kept until \(entry.keepUntil.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.offline.inProgress.contains(entry.bookID) {
                ProgressView().controlSize(.small)
            }
            Button("Read") { BookOpener(model: model, openWindow: openWindow).open(entry.bookID) }
            Button("Remove from This Mac") { model.offline.remove(entry.bookID) }
        }
        .padding(.vertical, 4)
    }
}
