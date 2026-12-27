import AppKit
import Sparkle
import Observation

@MainActor
enum AppUpdates {
    private static var controller: SPUStandardUpdaterController?
    @Observable fileprivate final class Availability {
        var enabled = true
    }

    private static let availability = Availability()
    private static var observation: NSKeyValueObservation?

    static var title: String {
        #if DEBUG
            settingsText("View Releases on GitHub")
        #else
            settingsText("Check for Updates…")
        #endif
    }

    static var canCheck: Bool { availability.enabled }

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
                    observation = updater.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { _, _ in
                        Task { @MainActor in
                            availability.enabled = controller?.updater.canCheckForUpdates ?? true
                        }
                    }
                } catch {
                    NSAlert(error: error).runModal()
                    return
                }
            }
            if let controller, controller.updater.canCheckForUpdates { controller.checkForUpdates(nil) }
        #endif
    }
}
