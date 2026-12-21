import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmRemoveAll = false
    @AppStorage("reader.turnStyle") private var turnStyle: PageTurnStyle = .turn
    @AppStorage("updates.automatic") private var automaticUpdates = true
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
            Section("Reading") {
                Picker("Page animation", selection: $turnStyle) {
                    ForEach(PageTurnStyle.allCases) { Text($0.label).tag($0) }
                }
                Text("Drag a page, swipe, tap the edges of the page, or use the arrow keys to turn. Works with touch screens and smartboards.")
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
