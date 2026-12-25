import AppKit
import KeyboardShortcuts

extension Model {
    func menuIcon(for item: BarItem) -> NSImage? {
        guard let app = applications[item.id], app.processIdentifier == item.processIdentifier,
              let icon = app.icon?.copy() as? NSImage else { return nil }
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    func configureShortcut() {
        if shortcutEnabled {
            if KeyboardShortcuts.getShortcut(for: .menuSearch) == nil {
                KeyboardShortcuts.setShortcut(.init(.space, modifiers: .option), for: .menuSearch)
            }
            KeyboardShortcuts.enable(.menuSearch)
        } else {
            KeyboardShortcuts.disable(.menuSearch)
        }
    }

    func authorize() {
        let folder = URL.homeDirectory.appending(
            path: "Library/Group Containers/group.com.apple.controlcenter/Library/Preferences"
        )
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.message = String(localized: "Select Control Center’s Preferences folder to manage menu bar items.")
        panel.prompt = settingsText("Allow Access")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK else { return }
        guard panel.url?.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path else {
            folderMismatch = true
            return
        }
        folderMismatch = false
        refresh()
    }
}
