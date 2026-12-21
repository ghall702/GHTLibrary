import AppKit
import Foundation
import Observation

/// Checks GitHub Releases for a newer build and installs it in one click:
/// downloads the installer to Downloads and opens it, ready to drag over the
/// old app.
///
/// Version numbers come from the build: release `v1.0.N` is build `N`
/// (`CFBundleVersion`).
@Observable
@MainActor
final class UpdateChecker {
    struct Release: Equatable {
        let build: Int
        let version: String
        let notes: String
        let pageURL: URL
        let installerURL: URL
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case downloading(Release, Double)
        case readyToInstall(Release, URL)
        case failed(String)
    }

    private(set) var state: State = .idle
    var dismissedBuild: Int? {
        get { UserDefaults.standard.object(forKey: "updates.dismissedBuild") as? Int }
        set { UserDefaults.standard.set(newValue, forKey: "updates.dismissedBuild") }
    }

    static let repository = "ghall702/GHTLibrary"
    private static let latestURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!

    let currentBuild = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"

    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var downloadTask: Task<Void, Never>?

    var automaticChecks: Bool {
        get { UserDefaults.standard.object(forKey: "updates.automatic") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "updates.automatic") }
    }

    /// A newer version the person hasn't dismissed.
    var bannerRelease: Release? {
        switch state {
        case let .available(release):
            release.build == dismissedBuild ? nil : release
        case let .downloading(release, _), let .readyToInstall(release, _):
            release
        default:
            nil
        }
    }

    func startAutomaticChecks() {
        // Builds made in Xcode (build 1) don't nag about updates.
        guard currentBuild > 1 else { return }
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            while !Task.isCancelled {
                if let self, self.automaticChecks { await self.check(userInitiated: false) }
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    func check(userInitiated: Bool) async {
        switch state {
        case .checking, .downloading, .readyToInstall: return
        default: break
        }
        state = .checking
        do {
            var request = URLRequest(url: Self.latestURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("GeorgeHallLibrary-Mac", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await HTTP.data(for: request)
            guard (200..<300).contains(response.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let release = try Self.parse(data)
            if release.build > currentBuild {
                state = .available(release)
                if userInitiated { dismissedBuild = nil }
            } else {
                state = .upToDate
            }
        } catch {
            state = userInitiated ? .failed("Couldn't check for updates. Check your internet connection and try again.") : .idle
        }
    }

    private static func parse(_ data: Data) throws -> Release {
        struct Payload: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: URL
            }

            let tag_name: String
            let body: String?
            let html_url: URL
            let assets: [Asset]
        }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        let version = payload.tag_name.hasPrefix("v") ? String(payload.tag_name.dropFirst()) : payload.tag_name
        guard let build = version.split(separator: ".").last.flatMap({ Int($0) }),
              let installer = payload.assets.first(where: { $0.name.hasSuffix(".dmg") })
        else { throw URLError(.cannotParseResponse) }
        return Release(build: build, version: version, notes: payload.body ?? "",
                       pageURL: payload.html_url, installerURL: installer.browser_download_url)
    }

    func dismiss() {
        if case let .available(release) = state { dismissedBuild = release.build }
    }

    /// Downloads the installer to Downloads, then opens it.
    func downloadAndInstall() {
        guard case let .available(release) = state else { return }
        state = .downloading(release, 0)
        downloadTask = Task { [weak self] in
            do {
                let (bytes, response) = try await URLSession.shared.bytes(from: release.installerURL)
                let expected = max(1, response.expectedContentLength)
                var data = Data()
                data.reserveCapacity(Int(expected))
                var lastReport = Date.distantPast
                for try await byte in bytes {
                    data.append(byte)
                    if Date().timeIntervalSince(lastReport) > 0.1 {
                        lastReport = Date()
                        self?.state = .downloading(release, Double(data.count) / Double(expected))
                    }
                }
                let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
                let file = downloads.appendingPathComponent("GeorgeHallLibrary-\(release.version).dmg")
                try data.write(to: file, options: .atomic)
                self?.state = .readyToInstall(release, file)
                NSWorkspace.shared.open(file)
            } catch {
                // Fall back to the browser.
                NSWorkspace.shared.open(release.installerURL)
                self?.state = .available(release)
            }
        }
    }

    /// After dragging the new app into Applications.
    func quitToFinish() {
        NSApp.terminate(nil)
    }
}
