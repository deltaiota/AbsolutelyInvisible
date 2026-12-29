import Luminare
import SwiftUI

@MainActor
final class SettingsController {
    static let shared = SettingsController()
    static let showPermissions = Notification.Name("AbsolutelyInvisible.showPermissions")
    private var controller: LuminareWindowController?
    var windowFrame: CGRect? { controller?.window?.frame }

    private init() {}

    func show(_ model: Model) {
        if controller == nil {
            controller = LuminareWindowController { window in
                window.title = String(localized: "Settings", table: "InvisibleSettings")
            } onClose: {
                model.endInspecting()
            } content: {
                SettingsView(model: model).frame(height: 620)
            }
        }
        if controller?.window == nil {
            model.beginInspecting()
        } else {
            model.refresh()
            if model.needsAccess {
                NotificationCenter.default.post(name: Self.showPermissions, object: model)
            }
        }
        controller?.show()
    }
}
