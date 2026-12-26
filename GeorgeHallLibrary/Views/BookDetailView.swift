import SwiftUI

struct BookDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.look) private var look
    let bookID: String
    let onSend: (Book) -> Void

    @State private var fetched: Book?
    @State private var loadError: String?

    private var book: Book? { model.catalogue.book(bookID) ?? fetched }

    var body: some View {
        Group {
            if let book {
                content(book)
            } else if let loadError {
                ContentUnavailableView("Book Unavailable", systemImage: "book.closed", description: Text(loadError))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(book?.title ?? "Book")
        .task(id: bookID) {
            guard model.catalogue.book(bookID) == nil else { return }
            do {
                let fresh = try await model.api.book(bookID)
                fetched = fresh
                model.catalogue.upsert(fresh)
            } catch {
                loadError = error.localizedDescription
            }
        }
    }

    private func content(_ book: Book) -> some View {
        ScrollView {
            HStack(alignment: .top, spacing: 32) {
                CoverView(bookID: book.id, title: book.title, thumbURL: book.coverThumbURL, fullSize: true,
                          shelves: book.shelves.map(\.name))
                    .frame(width: 240)

                VStack(alignment: .leading, spacing: 14) {
                    if let series = book.series, !series.isEmpty {
                        Text(series.uppercased())
                            .font(look.body(11.5, weight: 800))
                            .tracking(1)
                            .foregroundStyle(look.style.lightPage == false ? look.style.accent : look.style.primary)
                    }
                    LookTitle(text: book.title, size: 30, color: look == .comic ? color("#141414") : nil)
                        .textSelection(.enabled)
                    if !book.authors.isEmpty {
                        Text(book.authorLine).font(look.body(16, weight: 500)).opacity(0.8)
                    }

                    actions(book)

                    if let summary = book.summary, !summary.isEmpty {
                        Text(summary)
                            .font(look.body(14))
                            .lineSpacing(3)
                            .frame(maxWidth: 620, alignment: .leading)
                    }

                    details(book)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(look == .comic ? color("#141414") : look.style.onPage)
            .padding(32)
        }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func actions(_ book: Book) -> some View {
        HStack(spacing: 10) {
            if model.canOpenBooksInApp {
                Button {
                    BookOpener(model: model, openWindow: openWindow).open(book.id)
                } label: {
                    Label(readLabel(book), systemImage: "book")
                }
                .buttonStyle(LookButtonStyle())
                .disabled(!model.network.isOnline && !model.offline.isKept(book.id))

                offlineButton(book)
            } else {
                Link(destination: book.webURL) {
                    Label("Open on the Library Website", systemImage: "safari")
                }
                .buttonStyle(LookButtonStyle())
            }

            if model.canSendBooks {
                Button {
                    onSend(book)
                } label: {
                    Label("Send Book", systemImage: "paperplane")
                }
                .buttonStyle(LookButtonStyle(loud: false))
            }
        }
        .padding(.vertical, 4)

        if let error = model.offline.lastError, !model.offline.inProgress.contains(book.id) {
            Text(error).font(.callout).foregroundStyle(.red)
        }
    }

    private func readLabel(_ book: Book) -> String {
        if let progress = model.progress.entries[book.id], progress.page > 1 {
            return "Continue Reading (page \(progress.page))"
        }
        return look.style.start
    }

    @ViewBuilder
    private func offlineButton(_ book: Book) -> some View {
        if model.offline.inProgress.contains(book.id) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Saving to this Mac…").foregroundStyle(.secondary)
            }
        } else if let entry = model.offline.entries[book.id] {
            Menu {
                Text("\(entry.byteCount.byteString) · kept until \(entry.keepUntil.formatted(date: .abbreviated, time: .omitted))")
                Button("Remove from This Mac", role: .destructive) { model.offline.remove(book.id) }
            } label: {
                Label("On This Mac", systemImage: "checkmark.circle.fill")
            }
            .menuStyle(.button)
            .controlSize(.large)
            .fixedSize()
        } else {
            Button {
                Task { await model.offline.keep(book) }
            } label: {
                Label("Keep Offline", systemImage: "arrow.down.circle")
            }
            .buttonStyle(LookButtonStyle(loud: false))
            .disabled(!model.network.isOnline)
            .help("Keep an encrypted copy on this Mac for 30 days")
        }
    }

    private func details(_ book: Book) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            row("Format", book.format.label)
            if let pages = book.pageCount { row("Pages", String(pages)) }
            if let isbn = book.isbn, !isbn.isEmpty { row("ISBN", isbn) }
            if let added = book.createdAt { row("Added", added.formatted(date: .long, time: .omitted)) }
            if !book.shelves.isEmpty { row("Shelves", book.shelves.map(\.name).joined(separator: ", ")) }
        }
        .font(look.body(13))
        .padding(.top, 8)
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value)
        }
    }
}
