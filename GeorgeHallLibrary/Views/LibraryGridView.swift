import SwiftUI

struct LibraryGridView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.look) private var look
    let title: String
    var heading: String?
    let books: [Book]
    let onSend: (Book) -> Void

    enum SortOrder: String, CaseIterable, Identifiable {
        case title = "Title"
        case author = "Author"
        case newest = "Recently Added"
        var id: String { rawValue }
    }

    @State private var query = ""
    @AppStorage("library.sort") private var sort: SortOrder = .title

    private var shown: [Book] {
        let filtered = CatalogueStore.filter(books, query: query)
        switch sort {
        case .title:
            return filtered.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .author:
            return filtered.sorted { ($0.authors.first ?? "~").localizedCaseInsensitiveCompare($1.authors.first ?? "~") == .orderedAscending }
        case .newest:
            return filtered.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        }
    }

    var body: some View {
        let list = shown
        Group {
            if list.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 4) {
                            LookTitle(text: heading ?? title, size: 32,
                                      color: look == .comic ? color("#FFE03A") : nil)
                            Text("\(list.count) \(list.count == 1 ? "book" : "books")")
                                .font(look.body(13, weight: 500))
                                .foregroundStyle(look == .comic ? color("#141414") : look.style.onPage.opacity(0.75))
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 22)],
                                  alignment: .leading, spacing: 26) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { index, book in
                                NavigationLink(value: BookRoute(id: book.id)) {
                                    BookCard(book: book, index: index)
                                }
                                .buttonStyle(.plain)
                                .contextMenu { menu(for: book) }
                            }
                        }
                    }
                    .padding(24)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle(title)
        .navigationSubtitle("\(list.count) \(list.count == 1 ? "book" : "books")")
        .searchable(text: $query, placement: .toolbar, prompt: "Title, author, series or ISBN")
        .toolbar {
            ToolbarItem {
                Picker("Sort", selection: $sort) {
                    ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                .help("Sort books")
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !query.isEmpty {
            ContentUnavailableView.search(text: query)
        } else if model.catalogue.isSyncing {
            ProgressView("Loading the library…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView("No Books Here", systemImage: "books.vertical",
                                   description: Text(model.catalogue.lastError ?? "Books you can read will appear here."))
        }
    }

    @ViewBuilder
    private func menu(for book: Book) -> some View {
        Button("Read") { BookOpener(model: model, openWindow: openWindow).open(book.id) }
        if model.canOpenBooksInApp {
            if model.offline.isKept(book.id) {
                Button("Remove from This Mac") { model.offline.remove(book.id) }
            } else {
                Button("Keep Offline") { Task { await model.offline.keep(book) } }
                    .disabled(!model.network.isOnline)
            }
        }
        if model.canSendBooks {
            Divider()
            Button("Send Book…") { onSend(book) }
        }
    }
}

struct BookCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.look) private var look
    let book: Book
    var index = 0

    var body: some View {
        let s = look.style
        let onPage = look == .comic ? color("#141414") : s.onPage
        VStack(alignment: .leading, spacing: 6) {
            LookTileCover(index: index) {
                CoverView(bookID: book.id, title: book.title, thumbURL: book.coverThumbURL,
                          shelves: book.shelves.map(\.name))
            }
                .overlay(alignment: .topTrailing) {
                    if model.offline.inProgress.contains(book.id) {
                        ProgressView().controlSize(.small).padding(6)
                    } else if model.offline.isKept(book.id) {
                        OfflineBadge().padding(5)
                    }
                }
            Text(book.title)
                .font(look.body(13, weight: 700))
                .foregroundStyle(onPage)
                .lineLimit(2)
            if !book.authors.isEmpty {
                Text(book.authorLine)
                    .font(look.body(11.5))
                    .foregroundStyle(onPage.opacity(0.72))
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}
