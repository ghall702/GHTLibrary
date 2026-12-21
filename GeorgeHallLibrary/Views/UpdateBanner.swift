import AppKit
import SwiftUI

/// Shown at the top of the main window when a newer version is out.
struct UpdateBanner: View {
    @Environment(UpdateChecker.self) private var updates

    var body: some View {
        if let release = updates.bannerRelease {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.app.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.brandGold)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(release)).font(.callout.weight(.semibold))
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                actions(release)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.brandNavy.opacity(0.08))
            .overlay(alignment: .bottom) { Divider() }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func title(_ release: UpdateChecker.Release) -> String {
        switch updates.state {
        case .readyToInstall: "Drag George Hall Library into Applications to finish updating"
        default: "Version \(release.version) is available"
        }
    }

    private var subtitle: String {
        switch updates.state {
        case let .downloading(_, progress): "Downloading… \(Int(progress * 100))%"
        case .readyToInstall: "Choose Replace when asked, then reopen the app. Your books and sign-in are kept."
        default: "You have version \(updates.currentVersion)."
        }
    }

    @ViewBuilder
    private func actions(_ release: UpdateChecker.Release) -> some View {
        switch updates.state {
        case let .downloading(_, progress):
            ProgressView(value: progress).frame(width: 120)
        case .readyToInstall:
            Button("Quit to Finish") { updates.quitToFinish() }
                .buttonStyle(.borderedProminent)
        default:
            Button("Later") { withAnimation { updates.dismiss() } }
            Link("What's New", destination: release.pageURL)
            Button("Update Now") { updates.downloadAndInstall() }
                .buttonStyle(.borderedProminent)
        }
    }
}

/// App menu: "Check for Updates…"
struct CheckForUpdatesCommand: View {
    let updates: UpdateChecker

    var body: some View {
        Button("Check for Updates…") {
            Task {
                await updates.check(userInitiated: true)
                showResult()
            }
        }
    }

    @MainActor
    private func showResult() {
        let alert = NSAlert()
        switch updates.state {
        case let .available(release):
            alert.messageText = "Version \(release.version) is available"
            alert.informativeText = "You have version \(updates.currentVersion). Download and install it now?"
            alert.addButton(withTitle: "Update Now")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn { updates.downloadAndInstall() }
        case .upToDate:
            alert.messageText = "You're up to date"
            alert.informativeText = "George Hall Library \(updates.currentVersion) is the latest version."
            alert.runModal()
        case let .failed(message):
            alert.messageText = "Couldn't check for updates"
            alert.informativeText = message
            alert.runModal()
        default:
            break
        }
    }
}
