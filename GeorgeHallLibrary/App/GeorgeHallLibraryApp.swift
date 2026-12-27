import SwiftUI

@main
struct GeorgeHallLibraryApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared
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

/// Receives `ghlibrary://` links whether or not any window is open, the app was just launched
/// by one, or only a reader is showing. The sign-in callback is taken by the sign-in session
/// itself and never comes here.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls { AppModel.shared.receive(url) }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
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
        .onAppear {
            model.windowOpener = openWindow
            model.openPendingBookIfReady()
        }
        .onChange(of: mustPickLook) { _, picking in
            // A link that arrived while the look was being picked opens now.
            if !picking { model.openPendingBookIfReady() }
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
