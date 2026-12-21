import SwiftUI

@main
struct GeorgeHallLibraryApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("George Hall Library", id: "main") {
            RootView()
                .environment(model)
                .task { await model.start() }
                .onOpenURL { _ in
                    // ghlibrary:// callbacks are handled by the sign-in session.
                }
        }
        .defaultSize(width: 1180, height: 780)
        .commands { LibraryCommands(model: model) }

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
        }
    }
}

/// Menus. Printing, saving, exporting and new documents are removed
/// entirely: book content never leaves the app.
struct LibraryCommands: Commands {
    let model: AppModel

    var body: some Commands {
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

    var body: some View {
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
