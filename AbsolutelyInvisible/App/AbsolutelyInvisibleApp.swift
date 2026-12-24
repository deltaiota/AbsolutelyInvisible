import AppKit
import KeyboardShortcuts
import SFSafeSymbols
import TranslateKit

@main
@MainActor
final class AbsolutelyInvisibleApp: NSObject, NSApplicationDelegate {
    private let model = Model()
    private let search = SearchController()
    private var status: NSStatusItem?

    static func main() {
        let app = NSApplication.shared
        let delegate = AbsolutelyInvisibleApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let title = String(localized: "Absolutely Invisible")
        item.button?.image = NSImage(systemSymbol: .eyeSlash, accessibilityDescription: title)
        item.button?.toolTip = String(localized: "Search menu bar items. Right-click for sections and settings.")
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        status = item
        model.start()
        model.configureShortcut()
        KeyboardShortcuts.onKeyDown(for: .menuSearch) { [weak self] in self?.showSearch() }
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else if !model.authorized, model.items.isEmpty {
            settings()
        } else {
            search.show(model, below: status?.button)
        }
    }

    @objc private func showSearch() {
        search.show(model)
    }

    @objc private func settings() {
        SettingsController.shared.show(model)
    }

    private func showMenu() {
        guard let button = status?.button else { return }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            return item
        }
        _ = add(String(localized: "Search Menu Bar…"), #selector(showSearch))
        if !model.sections.isEmpty {
            menu.addItem(.separator())
            for section in model.sections {
                let item = add(section.name, #selector(toggle(_:)))
                item.representedObject = section.id
                item.state = model.expanded(section) ? .on : .off
            }
        }
        menu.addItem(.separator())
        let combination = KeyboardShortcuts.getShortcut(for: .menuSearch)?.description ?? ""
        let caption = settingsText("Global Search Shortcut") + (combination.isEmpty ? "" : " (\(combination))")
        let hotKey = add(caption, #selector(toggleShortcut))
        hotKey.state = model.shortcutEnabled ? .on : .off
        add(String(localized: "Settings…"), #selector(settings)).keyEquivalent = ","
        #if !DEBUG
            let update = add(AppUpdates.title, #selector(checkForUpdates))
            if !AppUpdates.canCheck { update.action = nil }
        #endif
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Quit Absolutely Invisible"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
    }

    @objc private func toggle(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID,
              let section = model.sections.first(where: { $0.id == id }) else { return }
        model.toggle(section)
    }

    @objc private func checkForUpdates() {
        AppUpdates.check()
    }

    @objc private func toggleShortcut() {
        model.shortcutEnabled.toggle()
    }

    func applicationDidChangeScreenParameters(_: Notification) {
        model.refresh()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        do {
            try model.stop()
            return .terminateNow
        } catch {
            let alert = NSAlert()
            alert.messageText = String(localized: "Could not restore menu bar items.")
            alert.addButton(withTitle: TK.Action.cancel)
            alert.addButton(withTitle: String(localized: "Quit Anyway"))
            return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
        }
    }
}
