import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmRemoveAll = false
    @AppStorage("reader.turnStyle") private var turnStyle: PageTurnStyle = .turn
    @AppStorage(PageTurnSound.preferenceKey) private var sound = "on"
    @AppStorage("updates.automatic") private var automaticUpdates = true
    @AppStorage(ReaderTabs.preferenceKey) private var openIn = "tabs"
    @Environment(UpdateChecker.self) private var updates

    var body: some View {
        Form {
            Section("Account") {
                if let me = model.me {
                    LabeledContent("Name", value: me.displayName)
                    LabeledContent("Email", value: me.email)
                    if !me.role.isEmpty { LabeledContent("Role", value: me.role.capitalized) }
                    Button("Sign Out") { Task { await model.signOut() } }
                } else {
                    Text("Not signed in.").foregroundStyle(.secondary)
                }
            }
            Section("Look") {
                Picker("Look", selection: Binding(
                    get: { LookStore.shared.shown },
                    set: { LookStore.shared.pick($0, personID: model.me?.id) })) {
                    ForEach(Look.allCases) { look in
                        Text(look.label).tag(look)
                    }
                }
                Text(LookStore.shared.shown.blurb + ". To see them all side by side, choose Change Look… from the account menu at the bottom of the sidebar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Reading") {
                Picker("Open books in", selection: $openIn) {
                    Text("New tabs").tag("tabs")
                    Text("New windows").tag("windows")
                }
                Picker("Page animation", selection: $turnStyle) {
                    ForEach(PageTurnStyle.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Page-turn sound", isOn: Binding(get: { sound != "off" }, set: { sound = $0 ? "on" : "off" }))
                Text("Grab a page and drag it to turn, swipe, tap a page, or use the arrow keys. Works with touch screens and smartboards.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Updates") {
                LabeledContent("Version", value: updates.currentVersion)
                Toggle("Check for updates automatically", isOn: $automaticUpdates)
                CheckForUpdatesCommand(updates: updates)
            }
            Section("Books on This Mac") {
                LabeledContent("Books", value: String(model.offline.entries.count))
                LabeledContent("Storage used", value: model.offline.totalBytes.byteString)
                Button("Remove All from This Mac", role: .destructive) { confirmRemoveAll = true }
                    .disabled(model.offline.entries.isEmpty)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .padding(.vertical, 8)
        .confirmationDialog("Remove all books from this Mac?", isPresented: $confirmRemoveAll) {
            Button("Remove All", role: .destructive) { model.offline.removeAll() }
        }
    }
}
