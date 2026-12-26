import SwiftUI

// MARK: - Choosing a look

/// Choosing a look. Everything changes as each one is clicked, and nothing is saved until it is
/// confirmed. [canCancel] is false straight after signing in, when one has to be chosen.
struct LookPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let canCancel: Bool

    private var store: LookStore { LookStore.shared }

    var body: some View {
        let trying = store.shown
        ZStack(alignment: .bottom) {
            LookBackdrop(look: trying, tab: .home)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        LookTitle(text: "Pick your look", size: 34)
                        Text(canCancel ? "Click one to try it on." : "Click one to try it on. You can change it whenever you like in Settings.")
                            .font(trying.body(14))
                            .foregroundStyle(trying.style.onPage)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 220), spacing: 16)], spacing: 16) {
                        ForEach(Look.allCases) { look in
                            LookSwatch(look: look, on: look == trying) { store.trying = look }
                        }
                    }
                }
                .padding(24)
                .padding(.bottom, 80)
            }
            HStack(spacing: 12) {
                if canCancel {
                    Button("Cancel") { store.trying = nil; dismiss() }
                        .buttonStyle(LookButtonStyle(loud: false))
                        .keyboardShortcut(.cancelAction)
                }
                Button("Use \(trying.label)") {
                    store.pick(trying, personID: model.me?.id)
                    dismiss()
                }
                .buttonStyle(LookButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
            .frame(maxWidth: .infinity)
            .padding(16)
            .background(trying.style.raised)
        }
        .environment(\.look, trying)
        .preferredColorScheme(trying.style.colorScheme)
        .frame(width: 820, height: 640)
        .animation(.easeInOut(duration: 0.2), value: trying)
        .interactiveDismissDisabled(!canCancel)
        .onDisappear { store.trying = nil }
    }
}

