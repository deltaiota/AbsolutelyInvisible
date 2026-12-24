import AppKit
import Sparkle

@MainActor
enum AppUpdates {
    private static var controller: SPUStandardUpdaterController?

    static var title: String {
        #if DEBUG
            settingsText("View Releases on GitHub")
        #else
            settingsText("Check for Updates…")
        #endif
    }

    static var canCheck: Bool { controller?.updater.canCheckForUpdates ?? true }

    static func check() {
        #if DEBUG
            if let url = URL(string: "https://github.com/deltaiota/AbsolutelyInvisible/releases") {
                NSWorkspace.shared.open(url)
            }
        #else
            // Start only on explicit request, and keep the session alive when Settings closes.
            if controller == nil {
                let updater = SPUStandardUpdaterController(
                    startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil
                )
                do {
                    try updater.updater.start()
                    controller = updater
                } catch {
                    NSAlert(error: error).runModal()
                    return
                }
            }
            if canCheck { controller?.checkForUpdates(nil) }
        #endif
    }
}
