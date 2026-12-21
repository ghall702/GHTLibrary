import SwiftUI

enum SidebarItem: Hashable {
    case home
    case allBooks
    case offline
    case inbox
    case shelf(Shelf)
}

struct BookRoute: Hashable {
    let id: String
}

struct SendTarget: Identifiable {
    let id = UUID()
    let book: Book?
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: SidebarItem? = .home
    @State private var sendTarget: SendTarget?

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            NavigationStack {
                detail
                    .navigationDestination(for: BookRoute.self) { route in
                        BookDetailView(bookID: route.id, onSend: { sendTarget = SendTarget(book: $0) })
                    }
            }
            .id(selection)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.catalogue.isSyncing {
                    ProgressView().controlSize(.small)
                }
                if model.canSendBooks {
                    Button {
                        sendTarget = SendTarget(book: nil)
                    } label: {
                        Label("Send Book", systemImage: "paperplane")
                    }
                    .help("Send a book to students or staff")
                }
            }
        }
        .sheet(item: $sendTarget) { target in
            SendBookSheet(initialBook: target.book)
                .environment(model)
        }
        .frame(minWidth: 900, minHeight: 600)
    }

    private var sidebar: some View {
        List(selection: $selection) {
            Section {
                Label("Home", systemImage: "house").tag(SidebarItem.home)
                Label("All Books", systemImage: "books.vertical").tag(SidebarItem.allBooks)
                Label("Sent to You", systemImage: "tray")
                    .badge(model.inbox.unread)
                    .tag(SidebarItem.inbox)
                Label("On This Mac", systemImage: "arrow.down.circle")
                    .badge(model.offline.entries.count)
                    .tag(SidebarItem.offline)
            }
            if !model.catalogue.shelves.isEmpty {
                Section("Shelves") {
                    ForEach(model.catalogue.shelves) { shelf in
                        Label(shelf.name, systemImage: "square.stack").tag(SidebarItem.shelf(shelf))
                    }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        .safeAreaInset(edge: .bottom) {
            if let me = model.me {
                AccountFooter(me: me, isOnline: model.network.isOnline)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection ?? .home {
        case .home:
            HomeView(onSelect: { selection = $0 })
        case .allBooks:
            LibraryGridView(title: "All Books", books: model.catalogue.books, onSend: { sendTarget = SendTarget(book: $0) })
        case let .shelf(shelf):
            LibraryGridView(title: shelf.name, books: model.catalogue.books(onShelf: shelf), onSend: { sendTarget = SendTarget(book: $0) })
        case .inbox:
            InboxView()
        case .offline:
            OfflineBooksView()
        }
    }
}

private struct AccountFooter: View {
    @Environment(AppModel.self) private var model
    let me: Me
    let isOnline: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(Color.brandNavy)
                Text(String(me.firstName.prefix(1)).uppercased())
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.brandGold)
            }
            .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(me.displayName).font(.callout).lineLimit(1)
                Text(isOnline ? me.email : "Offline")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Menu {
                Button("Refresh") { model.refreshEverything(force: true) }
                Divider()
                Button("Sign Out") { Task { await model.signOut() } }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(10)
        .background(.bar)
    }
}
