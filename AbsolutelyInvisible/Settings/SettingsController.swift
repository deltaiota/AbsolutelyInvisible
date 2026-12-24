import AppKit
import Luminare
import Observation
import SwiftUI

@MainActor
final class SettingsController {
    static let shared = SettingsController()

    private var window: LuminareWindow?
    private var closeObserver: NSObjectProtocol?

    private init() {}

    func show(_ model: Model) {
        if window == nil { model.beginInspecting() } else { model.refresh() }
        let window = window ?? makeWindow(model)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        if NSApp.isHidden { NSApp.unhide(nil) }
        if !NSApp.isActive { NSApp.activate() }
    }

    private func makeWindow(_ model: Model) -> LuminareWindow {
        let window = LuminareWindow {
            SettingsView(model: model)
                .frame(height: 620)
        }
        window.title = String(localized: "Settings", table: "InvisibleSettings")
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        self.window = window
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let token = self.closeObserver { NotificationCenter.default.removeObserver(token) }
                model.endInspecting()
                self.closeObserver = nil
                self.window = nil
            }
        }
        return window
    }
}
