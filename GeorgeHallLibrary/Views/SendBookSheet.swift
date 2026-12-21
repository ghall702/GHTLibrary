import SwiftUI

/// Managers only. From a book: straight to choosing people. From the
/// toolbar: pick a book first.
struct SendBookSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let initialBook: Book?

    @State private var book: Book?
    @State private var bookQuery = ""
    @State private var recipientQuery = ""
    @State private var results: [Recipient] = []
    @State private var searching = false
    @State private var selected: [Recipient] = []
    @State private var note = ""
    @State private var sending = false
    @State private var errorText: String?
    @State private var sentCount: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            Group {
                if let sentCount {
                    done(sentCount)
                } else if let book {
                    recipientsStep(book)
                } else {
                    bookStep
                }
            }
            .padding(20)
        }
        .frame(width: 560, height: 560)
        .onAppear { book = initialBook }
    }

    private var header: some View {
        HStack {
            Text(book == nil ? "Send a Book" : "Send “\(book!.title)”")
                .font(.headline)
                .lineLimit(1)
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    // MARK: Step 1 — book

    private var bookStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Search for a book", text: $bookQuery)
                .textFieldStyle(.roundedBorder)
            List(Array(CatalogueStore.filter(model.catalogue.books, query: bookQuery)
                    .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                    .prefix(200))) { candidate in
                Button {
                    book = candidate
                } label: {
                    HStack(spacing: 10) {
                        CoverView(bookID: candidate.id, title: candidate.title, thumbURL: candidate.coverThumbURL)
                            .frame(width: 30)
                        VStack(alignment: .leading) {
                            Text(candidate.title)
                            if !candidate.authors.isEmpty {
                                Text(candidate.authorLine).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.bordered)
        }
    }

    // MARK: Step 2 — people and note

    private func recipientsStep(_ book: Book) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !selected.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(selected) { person in
                            HStack(spacing: 4) {
                                Text(person.displayName)
                                Button {
                                    selected.removeAll { $0.id == person.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(person.displayName)")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                        }
                    }
                }
            }

            HStack {
                TextField("Search students and staff by name or email", text: $recipientQuery)
                    .textFieldStyle(.roundedBorder)
                if searching { ProgressView().controlSize(.small) }
            }

            List(results) { person in
                Button {
                    toggle(person)
                } label: {
                    HStack {
                        Image(systemName: selected.contains(person) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected.contains(person) ? Color.accentColor : .secondary)
                        VStack(alignment: .leading) {
                            Text(person.displayName)
                            Text([person.email, person.role ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.bordered)
            .task(id: recipientQuery) { await search() }

            TextField("Add a note (optional)", text: $note, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)

            if let errorText {
                Text(errorText).foregroundStyle(.red).font(.callout)
            }

            HStack {
                if initialBook == nil {
                    Button("Choose Another Book") { self.book = nil }
                }
                Spacer()
                Button {
                    Task { await send(book) }
                } label: {
                    if sending {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(selected.count > 1 ? "Send to \(selected.count) People" : "Send")
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty || sending)
            }
        }
    }

    private func done(_ count: Int) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.green)
            Text(count == 1 ? "Sent to 1 person." : "Sent to \(count) people.")
                .font(.title3)
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func toggle(_ person: Recipient) {
        if let i = selected.firstIndex(of: person) {
            selected.remove(at: i)
        } else {
            selected.append(person)
        }
    }

    private func search() async {
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        searching = true
        defer { searching = false }
        do {
            let found = try await model.api.recipients(q: recipientQuery.trimmingCharacters(in: .whitespaces))
            guard !Task.isCancelled else { return }
            results = found
            errorText = nil
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { errorText = error.localizedDescription }
        }
    }

    private func send(_ book: Book) async {
        sending = true
        errorText = nil
        defer { sending = false }
        do {
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            let count = try await model.api.share(book: book.id, recipients: selected.map(\.id),
                                                  note: trimmed.isEmpty ? nil : trimmed)
            sentCount = count > 0 ? count : selected.count
        } catch {
            errorText = error.localizedDescription
        }
    }
}
