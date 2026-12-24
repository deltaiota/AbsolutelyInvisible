import AppKit
import ApplicationServices
import Defaults
import KeyboardShortcuts
import Observation

extension KeyboardShortcuts.Name {
    static let menuSearch = Self("menuSearch", initial: .init(.space, modifiers: .option))
}

@MainActor
@Observable
final class Model {
    private(set) var items: [BarItem] = []
    private(set) var authorized = false
    var error: String?
    var shortcutEnabled = Defaults[.globalSearch] {
        didSet {
            Defaults[.globalSearch] = shortcutEnabled
            configureShortcut()
        }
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

    private var layout = Defaults[.layout].flatMap {
        try? JSONDecoder().decode(Layout.self, from: $0)
    } ?? Layout()
    var sections: [BarSection] { layout.sections }

    private let engine = Visibility()
    private let access = MenuAccess()
    private var snapshot = Snapshot(states: [:], owned: [])
    private var recovered = false
    private var syncing = false
    private var pending = false
    private var stopping = false
    private var revealing: String?
    private var interaction: Task<Void, Never>?
    private var transient: Set<String> = []
    private var baseline = false
    private var watcher: NSKeyValueObservation?
    private var scheduledRefresh: Task<Void, Never>?

    func start() {
        access.onChange = { [weak self] in self?.rebuild() }
        refresh()
        // Launch notifications omit some accessory-only applications. Observe the list itself.
        watcher = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor in self?.scheduleRefresh() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil
        )
    }

    func stop() throws {
        stopping = true
        interaction?.cancel()
        do {
            try engine.restore()
            watcher?.invalidate()
            scheduledRefresh?.cancel()
        } catch {
            stopping = false
            throw error
        }
    }

    func authorize() {
        let folder = URL.homeDirectory.appending(
            path: "Library/Group Containers/group.com.apple.controlcenter/Library/Preferences"
        )
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.message = String(localized: "Select Control Center’s Preferences folder to manage menu bar items.")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK else { return }
        guard panel.url?.standardizedFileURL.path == folder.standardizedFileURL.path else {
            error = panel.message
            return
        }
        refresh()
    }

    func members(_ section: BarSection) -> [BarItem] { items.filter { $0.sectionID == section.id } }

    func arrangedItems() -> [BarItem] { layout.arranged(items) }

    func move(_ id: String, to destination: UUID?, before anchor: String? = nil) {
        guard authorized, layout.move(id, to: destination, before: anchor, in: arrangedItems()) else { return }
        transient.remove(id)
        update()
    }

    func usesRules(_ item: BarItem) -> Bool {
        layout.assignments[item.id] == nil && !layout.pinned.contains(item.id)
    }

    func automate(_ item: BarItem) {
        layout.assignments[item.id] = nil
        layout.pinned.remove(item.id)
        update()
    }

    func toggle(_ section: BarSection) {
        var next = section
        next.collapsed.toggle()
        save(next)
    }

    func save(_ section: BarSection) {
        if let index = sections.firstIndex(where: { $0.id == section.id }) {
            layout.sections[index] = section
        } else {
            layout.sections.append(section)
        }
        transient.subtract(members(section).map(\.id))
        update()
    }

    func remove(_ section: BarSection) {
        layout.remove(section)
        update()
    }

    private func update() {
        Defaults[.layout] = try? JSONEncoder().encode(layout)
        rebuild()
        synchronize()
    }

    private func scheduleRefresh() {
        scheduledRefresh?.cancel()
        scheduledRefresh = Task {
            try? await Task.sleep(for: .milliseconds(650))
            if !Task.isCancelled { refresh() }
        }
    }

    @objc func refresh() {
        guard !stopping else { return }
        guard !syncing else {
            scheduleRefresh()
            return
        }
        syncing = true
        Task {
            do {
                snapshot = try await engine.read(recover: !recovered)
                recovered = true
                authorized = true
                error = nil
            } catch { report(error) }
            rebuild()
            syncing = false
            synchronize()
        }
    }

    private func rebuild() {
        let discovered = AXIsProcessTrusted() ? access.discover() : []
        let previous = Set(items.map(\.id))
        var seen = Set<String>()
        var updated: [BarItem] = []
        for app in NSWorkspace.shared.runningApplications {
            guard !app.isTerminated, let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                  !id.hasPrefix("com.apple."), seen.insert(id).inserted else { continue }
            let managed = snapshot.owned.contains(id) || snapshot.states[id] == true
            guard managed || (snapshot.states[id] == nil && discovered.contains(id)) else { continue }
            let name = app.localizedName ?? id
            let sectionID = layout.section(for: id, name: name)
            if baseline, !previous.contains(id), sections.contains(where: { $0.id == sectionID && $0.transient }) {
                transient.insert(id)
            }
            updated.append(BarItem(
                id: id,
                name: name,
                icon: app.icon,
                manageable: managed && authorized,
                visible: snapshot.states[id] ?? true,
                sectionID: sectionID
            ))
        }
        items = updated.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        transient.formIntersection(items.map(\.id))
        if authorized { baseline = true }
    }

    private func synchronize() {
        guard !stopping, authorized else { return }
        pending = true
        guard !syncing else { return }
        syncing = true
        Task {
            defer { syncing = false }
            while pending, !stopping {
                pending = false
                let off = layout.hidden(items, revealing: revealing).subtracting(transient)
                var changes: [String: Bool] = [:]
                for id in snapshot.owned.subtracting(off) { changes[id] = true }
                for id in off where snapshot.states[id] == true { changes[id] = false }
                guard !changes.isEmpty else { continue }
                do {
                    snapshot = try await engine.apply(changes)
                    rebuild()
                } catch {
                    report(error)
                    break
                }
            }
        }
    }

    private func report(_ failure: Error) {
        authorized = false
        if case SwitchStore.StoreError.missingAccess = failure {
            error = String(localized: "Control Center access is required.")
        } else {
            error = String(localized: "Menu bar changes paused. Refresh to check access and retry.")
        }
    }

    func open(_ item: BarItem) {
        guard AXIsProcessTrusted() else {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            error = String(localized: "Allow Accessibility in System Settings to open menus.")
            return
        }
        interaction?.cancel()
        error = nil
        revealing = item.id
        synchronize()
        interaction = Task {
            defer {
                if !Task.isCancelled {
                    revealing = nil
                    synchronize()
                }
            }
            do {
                while syncing { try await Task.sleep(for: .milliseconds(5)) }
                try Task.checkCancellation()
                guard snapshot.states[item.id] != false else { return }
                try await access.press(item.id)
                try await Task.sleep(for: .milliseconds(550))
                while await access.interacting(item.id) {
                    try await Task.sleep(for: .milliseconds(200))
                }
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
