import AppKit
import KeyboardShortcuts
import Observation
import SFSafeSymbols
import TranslateKit

extension KeyboardShortcuts.Name {
    static let menuSearch = Self("menuSearch", initial: .init(.space, modifiers: .option))
}

@main
@MainActor
final class AbsolutelyInvisibleApp: NSObject, NSApplicationDelegate {
    private let model = Model()
    private let search = SearchController()
    private let picker = SectionPicker()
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
        item.button?.image = NSImage(systemSymbol: .chevronLeft2, accessibilityDescription: title)
        item.button?
            .toolTip = String(localized: "Click to search. Drag down for sections. Right-click for options.")
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseUp])
        status = item
        observeManagement()
        model.start()
        observeInitialAccess()
        model.configureShortcut()
        KeyboardShortcuts.onKeyDown(for: .menuSearch) { [weak self] in self?.showSearch() }
    }

    private func observeManagement() {
        let mode = withObservationTracking { model.management } onChange: { [weak self] in
            Task { @MainActor in self?.observeManagement() }
        }
        status?.button?.alphaValue = mode == .paused ? 0.6 : 1
        let title = mode == .active ?
            String(localized: "Click to search. Drag down for sections. Right-click for options.") : mode.title
        status?.button?.toolTip = title
        status?.button?.setAccessibilityHelp(title)
    }

    private func observeInitialAccess() {
        guard model.state == .preparing else {
            if model.needsAccess { settings() }
            return
        }
        _ = withObservationTracking { model.state } onChange: { [weak self] in
            Task { @MainActor in self?.observeInitialAccess() }
        }
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            picker.cancel()
            showMenu()
        } else if event?.type == .leftMouseDown, let button = status?.button {
            guard event?.modifierFlags.contains(.command) != true else { return }
            picker.begin(button: button, model: model) { [weak self] in self?.openFromButton() }
        } else {
            openFromButton()
        }
    }

    private func openFromButton() {
        if model.needsAccess || (!model.authorized && model.items.isEmpty) {
            settings()
        } else {
            search.show(model, below: status?.button)
        }
    }

    @objc private func showSearch() {
        picker.cancel()
        if model.needsAccess { settings() } else { search.show(model) }
    }

    @objc private func settings() {
        SettingsController.shared.show(model)
    }

    @objc private func toggleManagement() {
        model.toggleManagement()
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
        if model.authorized, !model.paused { addSections(to: menu) }
        menu.addItem(.separator())
        if model.authorized || model.paused {
            let action = add(model.management.title, #selector(toggleManagement))
            if model.management.busy { action.action = nil }
        }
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

    @objc private func checkForUpdates() {
        AppUpdates.check()
    }

    @objc private func toggleShortcut() {
        model.shortcutEnabled.toggle()
    }

    func applicationDidChangeScreenParameters(_: Notification) {
        picker.cancel()
        model.displaysChanged()
        model.refresh()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        picker.cancel()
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

private extension AbsolutelyInvisibleApp {
    func addSections(to menu: NSMenu) {
        let groups = model.menuGroups()
        guard !groups.isEmpty else { return }
        menu.addItem(.separator())
        let sections = groups.compactMap(\.section)
        for start in stride(from: 0, to: sections.count, by: 6) {
            let row = NSMenu()
            row.presentationStyle = .palette
            row.selectionMode = .selectAny
            for section in sections.dropFirst(start).prefix(6) {
                let button = row.addItem(withTitle: section.name, action: #selector(toggle(_:)), keyEquivalent: "")
                button.target = self
                button.representedObject = section.id
                button.image = NSImage(systemSymbolName: section.symbol, accessibilityDescription: section.name)
                button.toolTip = section.name
                button.state = model.expanded(section) ? .on : .off
            }
            menu.addItem(withTitle: settingsText("Sections"), action: nil, keyEquivalent: "").submenu = row
        }
        for group in groups {
            let name = group.section?.name ?? settingsText("Always Visible")
            let branch = menu.addItem(withTitle: name, action: nil, keyEquivalent: "")
            branch.image = NSImage(systemSymbolName: group.section?.symbol ?? "eye", accessibilityDescription: nil)
            branch.preferredImageVisibility = .visible
            let apps = NSMenu(title: name)
            for app in group.items {
                let item = apps.addItem(withTitle: app.name, action: #selector(selectApp(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = app
                item.image = model.menuIcon(for: app)
                item.preferredImageVisibility = .visible
            }
            branch.submenu = apps
        }
    }

    @objc func toggle(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID,
              let section = model.sections.first(where: { $0.id == id }) else { return }
        model.toggle(section)
    }

    @objc func selectApp(_ item: NSMenuItem) {
        guard let selected = item.representedObject as? BarItem,
              let current = model.items.first(where: { $0.id == selected.id }),
              current.processIdentifier == selected.processIdentifier else { return }
        model.open(current, action: current.visible ? .open : .reveal, context: model.searchContext())
    }
}
