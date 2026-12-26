import SwiftUI

struct InboxView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.look) private var look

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
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        LookTitle(text: look.style.sent, size: 32, color: look == .comic ? color("#FFE03A") : nil)
                            .padding(.bottom, 6)
                        ForEach(Array(model.inbox.items.enumerated()), id: \.element.id) { index, item in
                            LookCard(index: index) {
                                InboxRow(item: item).padding(.horizontal, 14)
                            }
                        }
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollContentBackground(.hidden)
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
    @Environment(\.look) private var look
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
                    .fill(item.isRead ? Color.clear : look.style.accent)
                    .frame(width: 8, height: 8)
                    .padding(.top, 6)
                if let bookRef {
                    let book = model.catalogue.book(bookRef)
                    CoverView(bookID: book?.id ?? bookRef, title: item.bookTitle ?? item.title, thumbURL: book?.coverThumbURL)
                        .frame(width: 44)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.bookTitle ?? item.title)
                        .font(look.body(14, weight: item.isRead ? 500 : 700))
                    if let sender = item.senderName, !sender.isEmpty {
                        Text("From \(sender)").font(look.body(12.5)).foregroundStyle(look.style.onCardMuted)
                    }
                    if let body = item.body, !body.isEmpty {
                        Text(body).font(look.body(12.5)).lineLimit(3)
                    }
                }
                Spacer()
                if let date = item.createdAt {
                    Text(date.relativeDescription).font(look.body(11)).foregroundStyle(look.style.onCardMuted)
                }
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
