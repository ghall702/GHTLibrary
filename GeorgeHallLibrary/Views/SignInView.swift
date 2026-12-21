import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.brandNavy)
                    .frame(width: 96, height: 96)
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Color.brandGold)
            }
            VStack(spacing: 6) {
                Text("George Hall Library")
                    .font(.system(size: 30, weight: .semibold, design: .serif))
                Text("Sign in with your George Hall Tuition Microsoft 365 account.")
                    .foregroundStyle(.secondary)
            }

            if let notice = model.notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            Button {
                Task { await model.signIn() }
            } label: {
                HStack {
                    if model.isSigningIn { ProgressView().controlSize(.small) }
                    Text(model.isSigningIn ? "Waiting for sign-in…" : "Sign In")
                }
                .frame(minWidth: 180)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(model.isSigningIn)

            Text("You'll sign in on the library website, then press Connect.")
                .font(.footnote)
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(40)
        .frame(minWidth: 560, minHeight: 460)
    }
}
