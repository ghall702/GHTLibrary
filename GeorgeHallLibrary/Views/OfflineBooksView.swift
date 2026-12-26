import SwiftUI

struct OfflineBooksView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.look) private var look
    @State private var confirmRemoveAll = false

    var body: some View {
        Group {
            if model.offline.entries.isEmpty {
                ContentUnavailableView("No Books on This Mac", systemImage: "arrow.down.circle",
                                       description: Text("Choose Keep Offline on a book to read it without an internet connection for 30 days."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            LookTitle(text: "On This Mac", size: 32, color: look == .comic ? color("#FFE03A") : nil)
                            Text("\(model.offline.entries.count) \(model.offline.entries.count == 1 ? "book" : "books") · \(model.offline.totalBytes.byteString) used")
                                .font(look.body(13, weight: 500))
                                .foregroundStyle(look == .comic ? color("#141414") : look.style.onPage.opacity(0.75))
                        }
                        .padding(.bottom, 6)
                        ForEach(Array(model.offline.sortedEntries.enumerated()), id: \.element.id) { index, entry in
                            LookCard(index: index) { row(entry).padding(.horizontal, 14).padding(.vertical, 8) }
                        }
                        Text("Books on this Mac are encrypted and can only be opened in this app while you're signed in. They're renewed automatically when you're online.")
                            .font(look.body(12))
                            .foregroundStyle(look == .comic ? color("#141414") : look.style.onPage.opacity(0.75))
                            .padding(.top, 4)
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollContentBackground(.hidden)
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
                Text(entry.title).font(look.body(14, weight: 700))
                if !entry.authors.isEmpty {
                    Text(entry.authors.joined(separator: ", ")).font(look.body(12.5)).foregroundStyle(look.style.onCardMuted)
                }
                Text("\(entry.byteCount.byteString) · kept until \(entry.keepUntil.formatted(date: .abbreviated, time: .omitted))")
                    .font(look.body(11))
                    .foregroundStyle(look.style.onCardMuted)
            }
            Spacer()
            if model.offline.inProgress.contains(entry.bookID) {
                ProgressView().controlSize(.small)
            }
            Button("Remove") { model.offline.remove(entry.bookID) }
                .buttonStyle(LookButtonStyle(loud: false, compact: true))
                .help("Remove from This Mac")
            Button("Read") { BookOpener(model: model, openWindow: openWindow).open(entry.bookID) }
                .buttonStyle(LookButtonStyle(compact: true))
        }
        .padding(.vertical, 4)
    }
}
