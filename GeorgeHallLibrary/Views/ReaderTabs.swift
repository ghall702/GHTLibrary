import AppKit

/// Books open as tabs in the library window, unless the reader chooses separate windows in Settings.
enum ReaderTabs {
    static let preferenceKey = "reader.openIn"
    static let identifier = "com.georgehalltuition.library.tabs"

    static var useTabs: Bool { UserDefaults.standard.string(forKey: preferenceKey) != "windows" }

    /// The library window takes part in tabbing.
    @MainActor
    static func prepareLibrary(_ window: NSWindow) {
        window.tabbingIdentifier = identifier
        window.tabbingMode = .automatic
    }

    /// Puts a reader window into the tab group of the window in front, after its last tab.
    @MainActor
    static func adopt(_ window: NSWindow) {
        window.tabbingIdentifier = identifier
        guard useTabs else {
            window.tabbingMode = .disallowed
            return
        }
        window.tabbingMode = .preferred
        let ours = NSApp.windows.filter { $0 !== window && $0.isVisible && $0.tabbingIdentifier == identifier }
        guard let host = ours.first(where: \.isKeyWindow) ?? ours.first(where: \.isMainWindow) ?? ours.first else { return }
        if host.tabGroup?.windows.contains(window) == true { return }
        (host.tabGroup?.windows.last ?? host).addTabbedWindow(window, ordered: .above)
        window.makeKeyAndOrderFront(nil)
    }
}
