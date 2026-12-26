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
                            .background(LookBackdrop(look: LookStore.shared.shown))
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
        let look = LookStore.shared.shown
        let s = look.style
        // A native list does its own hit-testing, so clicks land on the row under the pointer.
        return List {
            Section {
                SidebarRow(title: "Home", icon: "house", item: .home, selection: $selection)
                SidebarRow(title: "All Books", icon: "books.vertical", item: .allBooks, selection: $selection)
                SidebarRow(title: "Sent to You", icon: "tray", item: .inbox, badge: model.inbox.unread, selection: $selection)
                SidebarRow(title: "On This Mac", icon: "arrow.down.circle", item: .offline, badge: model.offline.entries.count, selection: $selection)
            } header: {
                Text("George Hall Library")
                    .font(look.display(17))
                    .tracking(look.tracking(17))
                    .foregroundStyle(s.onBar)
                    .textCase(nil)
                    .padding(.bottom, 6)
            }
            if !model.catalogue.shelves.isEmpty {
                Section {
                    ForEach(model.catalogue.shelves) { shelf in
                        SidebarRow(title: shelf.name, icon: "square.stack", item: .shelf(shelf), selection: $selection)
                    }
                } header: {
                    Text("Shelves")
                        .font(look.body(11, weight: 700))
                        .textCase(.uppercase)
                        .foregroundStyle(s.onBar.opacity(0.7))
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(s.bar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        .safeAreaInset(edge: .bottom) {
            if let me = model.me {
                AccountFooter(me: me, isOnline: model.network.isOnline)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        let look = LookStore.shared.shown
        switch selection ?? .home {
        case .home:
            HomeView(onSelect: { selection = $0 })
                .background(LookBackdrop(look: look, tab: .home))
        case .allBooks:
            LibraryGridView(title: "All Books", heading: look.style.libraryTitle, books: model.catalogue.books, onSend: { sendTarget = SendTarget(book: $0) })
                .background(LookBackdrop(look: look, tab: .library))
        case let .shelf(shelf):
            LibraryGridView(title: shelf.name, heading: shelf.name, books: model.catalogue.books(onShelf: shelf), onSend: { sendTarget = SendTarget(book: $0) })
                .background(LookBackdrop(look: look, tab: .library))
        case .inbox:
            InboxView()
                .background(LookBackdrop(look: look, tab: .inbox))
        case .offline:
            OfflineBooksView()
                .background(LookBackdrop(look: look, tab: .offline))
        }
    }
}

/// One place in the sidebar, drawn in the look's colours.
private struct SidebarRow: View {
    @Environment(\.look) private var look
    let title: String
    let icon: String
    let item: SidebarItem
    var badge = 0
    @Binding var selection: SidebarItem?

    var body: some View {
        let s = look.style
        let on = (selection ?? .home) == item
        Button {
            selection = item
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 20)
                Text(title)
                    .font(look.body(13.5, weight: on ? 700 : 500))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if badge > 0 {
                    Text(String(badge))
                        .font(look.body(11, weight: 700))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(on ? s.onBarPick.opacity(0.15) : s.onBar.opacity(0.15), in: Capsule())
                }
            }
            .foregroundStyle(on ? s.onBarPick : s.onBar)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                if on {
                    if let pick = s.barPick {
                        RoundedRectangle(cornerRadius: min(s.corner, 10), style: .continuous).fill(pick)
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(s.onBar.opacity(0.1))
                    }
                }
            }
            .overlay(alignment: .leading) {
                if on, s.barPick == nil {
                    Capsule().fill(s.onBarPick).frame(width: 3, height: 16)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct AccountFooter: View {
    @Environment(AppModel.self) private var model
    @Environment(\.look) private var look
    @State private var picking = false
    let me: Me
    let isOnline: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(look.style.primary)
                Text(String(me.firstName.prefix(1)).uppercased())
                    .font(look.display(13))
                    .foregroundStyle(look.style.onPrimary)
            }
            .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(me.displayName).font(look.body(13, weight: 600)).lineLimit(1)
                Text(isOnline ? me.email : "Offline")
                    .font(look.body(11))
                    .opacity(0.75)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Menu {
                Button("Change Look…") { picking = true }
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
        .foregroundStyle(look.style.onBar)
        .padding(10)
        .background(look.style.bar)
        .overlay(alignment: .top) { look.style.onBar.opacity(0.12).frame(height: 1) }
        .sheet(isPresented: $picking) { LookPicker(canCancel: true).environment(model) }
    }
}
