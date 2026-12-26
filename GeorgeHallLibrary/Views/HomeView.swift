import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.look) private var look
    let onSelect: (SidebarItem) -> Void

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        return look.greeting(name: model.me?.firstName ?? "", hour: hour)
    }

    private var sentToYou: [InboxItem] {
        Array(model.inbox.items.filter { $0.bookID != nil || $0.slug != nil }.prefix(8))
    }

    private var recentlyAdded: [Book] {
        Array(model.catalogue.books
            .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
            .prefix(12))
    }

    var body: some View {
        let s = look.style
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                header

                if !model.network.isOnline {
                    LookCard {
                        Label("You're offline. Books kept on this Mac are still available.", systemImage: "wifi.slash")
                            .font(look.body(13, weight: 500))
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 28)
                }

                Group {
                    continueReading
                    sentSection
                    recentSection
                }
                .padding(.horizontal, 28)
            }
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(s.onPage)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Home")
    }

    private var header: some View {
        let art = LookTopArt.height(look)
        let ink = art > 0 ? LookTopArt.ink(look) : look.style.onPage
        return VStack(alignment: .leading, spacing: 6) {
            LookTitle(text: greeting, size: look == .cover ? 54 : look == .scrapbook ? 40 : 34, color: ink)
            Text(Date().formatted(date: .complete, time: .omitted))
                .font(look.body(13, weight: 500))
                .foregroundStyle(art > 0 ? LookTopArt.subInk(look) : ink.opacity(0.8))
        }
        .padding(.horizontal, 28)
        .padding(.top, 28)
        .padding(.bottom, art > 0 ? max(art - 120, 16) : 0)
        .frame(maxWidth: .infinity, minHeight: art, alignment: .topLeading)
        .background(alignment: .top) {
            if art > 0 { LookTopArt(look: look) }
        }
    }

    @ViewBuilder
    private var continueReading: some View {
        let recent = Array(model.progress.recent.prefix(10))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                LookHeading(title: look.style.carryOn)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { index, item in
                            Button {
                                BookOpener(model: model, openWindow: openWindow).open(item.bookID)
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    LookTileCover(index: index) {
                                        CoverView(bookID: item.bookID, title: item.title, thumbURL: item.coverThumbURL)
                                    }
                                    .frame(width: 120)
                                    .overlay(alignment: .topTrailing) {
                                        if model.offline.isKept(item.bookID) { OfflineBadge().padding(4) }
                                    }
                                    Text(item.title).font(look.body(13, weight: 700)).lineLimit(2)
                                    LookProgress(part: item.fraction).frame(width: 120)
                                    Text("Page \(item.page) of \(item.total)")
                                        .font(look.body(11)).opacity(0.75)
                                }
                                .frame(width: 120, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 4)
                }
            }
        }
    }

    @ViewBuilder
    private var sentSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            LookHeading(title: look.style.sent, action: "See All") { onSelect(.inbox) }
            LookCard(index: 1) {
                VStack(spacing: 0) {
                    if sentToYou.isEmpty {
                        Text("When someone sends you a book, it will appear here.")
                            .font(look.body(13))
                            .foregroundStyle(look.style.onCardMuted)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(Array(sentToYou.enumerated()), id: \.element.id) { index, item in
                            InboxRow(item: item)
                                .padding(.horizontal, 14)
                            if index < sentToYou.count - 1 {
                                look.style.onCard.opacity(0.12).frame(height: 1).padding(.horizontal, 14)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder
    private var recentSection: some View {
        if !recentlyAdded.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                LookHeading(title: look.style.newest, action: "All Books") { onSelect(.allBooks) }
                if look == .stacks {
                    ShelfRows(books: recentlyAdded)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 170), spacing: 20)], alignment: .leading, spacing: 22) {
                        ForEach(Array(recentlyAdded.enumerated()), id: \.element.id) { index, book in
                            NavigationLink(value: BookRoute(id: book.id)) {
                                BookCard(book: book, index: index)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

/// Books standing on wooden shelves, for The Stacks.
private struct ShelfRows: View {
    let books: [Book]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 170), spacing: 20)], alignment: .leading, spacing: 0) {
            ForEach(Array(books.enumerated()), id: \.element.id) { index, book in
                VStack(spacing: 0) {
                    NavigationLink(value: BookRoute(id: book.id)) {
                        BookCard(book: book, index: index)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 6)
                    Plank().padding(.horizontal, -10)
                }
                .padding(.bottom, 18)
            }
        }
    }
}
