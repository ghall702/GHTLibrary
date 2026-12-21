import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let onSelect: (SidebarItem) -> Void

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let part = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        if let name = model.me?.firstName, !name.isEmpty { return "\(part), \(name)" }
        return part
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
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(greeting)
                        .font(.system(size: 30, weight: .semibold, design: .serif))
                    Text(Date().formatted(date: .complete, time: .omitted))
                        .foregroundStyle(.secondary)
                }

                if !model.network.isOnline {
                    Label("You're offline. Books kept on this Mac are still available.", systemImage: "wifi.slash")
                        .padding(10)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }

                continueReading
                sentSection
                recentSection
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Home")
    }

    @ViewBuilder
    private var continueReading: some View {
        let recent = Array(model.progress.recent.prefix(10))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Continue Reading")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(recent) { item in
                            Button {
                                BookOpener(model: model, openWindow: openWindow).open(item.bookID)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    CoverView(bookID: item.bookID, title: item.title, thumbURL: item.coverThumbURL)
                                        .frame(width: 120)
                                        .overlay(alignment: .topTrailing) {
                                            if model.offline.isKept(item.bookID) { OfflineBadge().padding(4) }
                                        }
                                    Text(item.title).font(.callout.weight(.medium)).lineLimit(2)
                                    ProgressView(value: item.fraction).frame(width: 120)
                                    Text("Page \(item.page) of \(item.total)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                .frame(width: 120, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    @ViewBuilder
    private var sentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Sent to You", trailing: AnyView(
                Button("See All") { onSelect(.inbox) }.buttonStyle(.link)))
            if sentToYou.isEmpty {
                Text("When someone sends you a book, it will appear here.")
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(sentToYou) { item in
                        InboxRow(item: item)
                        Divider()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var recentSection: some View {
        if !recentlyAdded.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "New in the Library", trailing: AnyView(
                    Button("All Books") { onSelect(.allBooks) }.buttonStyle(.link)))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 170), spacing: 20)], alignment: .leading, spacing: 22) {
                    ForEach(recentlyAdded) { book in
                        NavigationLink(value: BookRoute(id: book.id)) {
                            BookCard(book: book)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
