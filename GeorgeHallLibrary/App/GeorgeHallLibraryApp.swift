import SwiftUI

@main
struct GeorgeHallLibraryApp: App {
    @State private var model = AppModel()
    @State private var updates = UpdateChecker()

    init() {
        LookFonts.register()
    }

    var body: some Scene {
        Window("George Hall Library", id: "main") {
            RootView()
                .environment(model)
                .environment(updates)
                .task { await model.start() }
                .task { updates.startAutomaticChecks() }
                .onOpenURL { _ in
                    // ghlibrary:// callbacks are handled by the sign-in session.
                }
        }
        .defaultSize(width: 1180, height: 780)
        .commands { LibraryCommands(model: model, updates: updates) }

        WindowGroup("Reader", id: "reader", for: String.self) { $bookID in
            if let bookID {
                ReaderWindow(bookID: bookID)
                    .environment(model)
            }
        }
        .defaultSize(width: 1100, height: 820)
        .handlesExternalEvents(matching: Set<String>())

        Settings {
            SettingsView()
                .environment(model)
                .environment(updates)
        }
    }
}

/// Menus. Printing, saving, exporting and new documents are removed
/// entirely: book content never leaves the app.
struct LibraryCommands: Commands {
    let model: AppModel
    let updates: UpdateChecker

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesCommand(updates: updates)
        }

        CommandGroup(replacing: .newItem) {}
        CommandGroup(replacing: .saveItem) {}
        CommandGroup(replacing: .importExport) {}
        CommandGroup(replacing: .printItem) {}

        CommandGroup(after: .appSettings) {
            if model.phase == .signedIn {
                Button("Sign Out") {
                    Task { await model.signOut() }
                }
            }
        }

        CommandGroup(after: .toolbar) {
            Picker("Look", selection: Binding(
                get: { LookStore.shared.shown },
                set: { LookStore.shared.pick($0, personID: model.me?.id) })) {
                ForEach(Look.allCases) { look in
                    Text(look.label).tag(look)
                }
            }
            Divider()
        }

        CommandMenu("Library") {
            Button("Refresh") {
                model.refreshEverything(force: true)
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(model.phase != .signedIn)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var mustPickLook = false

    var body: some View {
        let look = LookStore.shared.shown
        VStack(spacing: 0) {
            UpdateBanner()
            phaseView
        }
        .environment(\.look, look)
        .background(WindowAccessor { ReaderTabs.prepareLibrary($0) })
        .preferredColorScheme(look.style.colorScheme)
        .tint(look.style.lightPage == false ? look.style.accent : look.style.primary)
        .onChange(of: model.me?.id, initial: true) { _, id in
            // Straight after signing in, each person picks a look of their own.
            if let id, !LookStore.shared.isChosen(by: id) { mustPickLook = true }
        }
        .sheet(isPresented: $mustPickLook) {
            LookPicker(canCancel: false).environment(model)
        }
    }

    @ViewBuilder
    private var phaseView: some View {
        switch model.phase {
        case .launching:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .signedOut:
            SignInView()
        case .signedIn:
            MainView()
        }
    }
}
