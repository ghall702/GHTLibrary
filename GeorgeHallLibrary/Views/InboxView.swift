import SwiftUI

struct InboxView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.inbox.items.isEmpty {
                if model.inbox.isLoading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("Nothing Sent Yet", systemImage: "tray",
                                           description: Text("Books sent to you will appear here."))
                }
            } else {
                List {
                    ForEach(model.inbox.items) { item in
                        InboxRow(item: item)
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Sent to You")
        .toolbar {
            ToolbarItem {
                Button("Mark All as Read") {
                    Task { await model.inbox.markAllRead() }
                }
                .disabled(model.inbox.unread == 0)
            }
        }
        .task { await model.inbox.refresh() }
    }
}

struct InboxRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let item: InboxItem

    private var bookRef: String? { item.bookID ?? item.slug }

    var body: some View {
        Button {
            Task { await model.inbox.markRead(item) }
            if let bookRef {
                BookOpener(model: model, openWindow: openWindow).open(bookRef)
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Circle()
                    .fill(item.isRead ? Color.clear : Color.accentColor)
                    .frame(width: 8, height: 8)
                    .padding(.top, 6)
                if let bookRef {
                    let book = model.catalogue.book(bookRef)
                    CoverView(bookID: book?.id ?? bookRef, title: item.bookTitle ?? item.title, thumbURL: book?.coverThumbURL)
                        .frame(width: 44)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.bookTitle ?? item.title)
                        .font(.body.weight(item.isRead ? .regular : .semibold))
                    if let sender = item.senderName, !sender.isEmpty {
                        Text("From \(sender)").font(.callout).foregroundStyle(.secondary)
                    }
                    if let body = item.body, !body.isEmpty {
                        Text(body).font(.callout).lineLimit(3)
                    }
                }
                Spacer()
                if let date = item.createdAt {
                    Text(date.relativeDescription).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
