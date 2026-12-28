import AppKit
import ApplicationServices
import Defaults
import KeyboardShortcuts
import Observation

@MainActor
@Observable
final class Model {
    private(set) var items: [BarItem] = []
    private(set) var state: EngineState = .preparing
    var authorized: Bool { state == .ready }
    private(set) var management: Management = Defaults[.managementPaused] ? .pausing : .active
    var paused: Bool { management != .active }
    var needsAccess: Bool { state == .permissionRequired }
    var error: String? { state.message ?? interactionError }
    var interactionError: String?
    var interactionNeedsAccessibility = false
    var folderMismatch = false
    @ObservationIgnored let expansion = ExpansionMonitor()
    var suspended: Set<String> { snapshot.released.subtracting(resuming) }
    private var resuming: Set<String> = []
    var shortcutEnabled = Defaults[.globalSearch] {
        didSet {
            Defaults[.globalSearch] = shortcutEnabled
            configureShortcut()
        }
    }
    private var layout = Defaults[.layout].flatMap { try? JSONDecoder().decode(Layout.self, from: $0) } ?? Layout()
    var sections: [BarSection] { layout.sections }
    var presentation = Presentation()
    @ObservationIgnored var usage = MenuUsage.load()
    private var undo: (layout: Layout, id: String)?
    var canUndoMove: Bool { undo != nil }
    private let engine = Visibility()
    @ObservationIgnored private let presence = MenuPresenceMonitor()
    let access = MenuAccess()
    private var snapshot = Snapshot(states: [:], owned: [])
    private var recovered = false
    private var stopping = false
    private var needsRead = false
    private var pending = false
    private var worker: Task<Void, Never>?
    private(set) var revealing: String?
    var interaction: Task<Void, Never>?
    @ObservationIgnored private let launches = ApplicationMonitor()
    private var expiry: Task<Void, Never>?
    private var deadline: ContinuousClock.Instant?
    @ObservationIgnored private(set) var applications: [String: NSRunningApplication] = [:]
    @ObservationIgnored private var inspectorCount = 0
    @ObservationIgnored private var icons: [pid_t: NSImage] = [:]
    let inactiveIcons = InactiveIcons()
    func start() {
        forgetExcludedUsage()
        access.onChange = { [weak self] in self?.rebuild() }
        expansion.onFinished = { [weak self] in self?.finishExpansion($0) }
        expansion.onAbandoned = { [weak self] in self?.dismissExpansions() }
        presence.onRemoval = { [weak self] id, pid in
            guard let self, authorized, !stopping, !suspended.contains(id),
                  let app = applications[id], app.processIdentifier == pid, !app.isTerminated,
                  let item = items.first(where: { $0.id == id }),
                  presentation.armNextAppearance(item, pid: pid, sections: sections) else { return }
            reconcile()
        }
        updateLaunches()
        requestRead()
        observeWorkspace()
        refreshConditions()
    }
    @objc func resumeSession() {
        launches.scheduleRecovery(self)
        access.invalidateDiscovery()
        interaction?.cancel()
        revealing = nil
        presence.stop()
        expansion.stop()
        presentation.endExpansions()
        presentation.expire(at: .now)
        scheduleExpiry()
    }

    func stop() throws {
        stopping = true
        interaction?.cancel()
        revealing = nil
        do {
            try engine.restore()
            expansion.stop()
            presence.stop()
            launches.stop()
            expiry?.cancel()
        } catch {
            stopping = false
            requestRead()
            throw error
        }
    }

    func placementChanges(for draft: BarSection) -> [(item: BarItem, destination: String?)] {
        layout.placementChanges(for: draft, items: placementItems())
    }

    func arrangedItems() -> [BarItem] { layout.arranged(items) }
    func placementItems() -> [BarItem] { layout.placementItems(items, inactive: inactiveIcons.installed) }
    func menuGroups() -> [MenuGroup] { layout.menuGroups(items) }

    func move(_ id: String, to destination: UUID?, before anchor: String? = nil) {
        let old = layout
        guard authorized, layout.move(id, to: destination, before: anchor, in: placementItems()) else { return }
        undo = (old, id)
        if old.assignments[id] != layout.assignments[id] || old.pinned.contains(id) != layout.pinned.contains(id) {
            presentation.reset(id)
            resume([id])
        }
        update()
    }

    func undoMove() {
        guard let undo else { return }
        self.undo = nil
        layout = undo.layout
        presentation.reset(undo.id)
        update()
    }

    func usesRules(_ item: BarItem) -> Bool { layout.assignments[item.id] == nil && !isPinned(item) }

    func automate(_ item: BarItem) {
        undo = nil
        layout.assignments[item.id] = nil
        layout.pinned.remove(item.id)
        presentation.reset(item.id)
        resume([item.id])
        update()
    }

    func togglePin(_ item: BarItem) {
        undo = (layout, item.id)
        // Preserve a previous manual assignment so unpinning restores it.
        layout.pinned.formSymmetricDifference([item.id])
        resume([item.id])
        presentation.reset(item.id)
        update()
    }

    func isPinned(_ item: BarItem) -> Bool { layout.pinned.contains(item.id) }

    func toggle(_ section: BarSection) {
        guard !paused, section.policy != .searchOnly else { return }
        let group = members(section)
        presentation.toggle(section, members: group)
        updateExpansions()
        resume(group.map(\.id))
        scheduleExpiry()
        reconcile()
    }

    func finishExpansion(_ item: BarItem) {
        guard let section = sections.first(where: { $0.id == item.sectionID }),
              presentation.isTemporaryExpansion(section), items.contains(item) else { return }
        presentation.finish(section)
        updateExpansions()
        reconcile()
    }

    private func updateExpansions() {
        let groups = sections.filter { presentation.isTemporaryExpansion($0) }
        guard !groups.isEmpty else { expansion.stop(); return }
        expansion.update(items.filter { item in
            item.manageable && groups.contains { $0.id == item.sectionID }
        })
    }

    func reorderSection(_ id: UUID, before anchor: UUID?) {
        guard layout.reorderSection(id, before: anchor) else { return }
        undo = nil
        update()
    }
    func save(_ section: BarSection) {
        undo = nil
        if let index = sections.firstIndex(where: { $0.id == section.id }) {
            let old = sections[index]
            if old.policy != section.policy || old.duration != section.duration || old.triggers != section
                .triggers || old.orDisplay != section.orDisplay {
                let group = members(old)
                presentation.changed(section, members: group)
                resume(group.map(\.id))
            }
            layout.sections[index] = section
        } else {
            layout.sections.append(section)
        }
        update()
    }
    func remove(_ section: BarSection) {
        undo = nil
        presentation.changed(section, members: members(section))
        layout.remove(section)
        update()
    }

    private func resume(_ ids: [String]) {
        resuming.formUnion(snapshot.released.intersection(ids))
    }

    func excludedUsageIDs() -> Set<String> { layout.searchOnlyIDs(items) }

    private func update() {
        refreshConditions()
        Defaults[.layout] = try? JSONEncoder().encode(layout)
        forgetExcludedUsage()
        for item in items where item.sectionID != layout.section(for: item.id, name: item.name) {
            presentation.reset(item.id)
        }
        rebuild()
        reconcile()
    }
}

extension Model {
    func beginInspecting() {
        inspectorCount += 1
        updateLaunches()
        refresh()
    }

    func endInspecting() {
        inspectorCount -= 1
        guard inspectorCount == 0 else { return }
        updateLaunches()
        access.stopDiscovery()
        icons.removeAll()
    }

    func icon(for item: BarItem) -> NSImage? {
        guard inspectorCount > 0 else { return nil }
        if item.isInactive { return inactiveIcons.image(for: item.id) }
        let pid = item.processIdentifier
        if let icon = icons[pid] { return icon }
        guard let app = applications[item.id], app.processIdentifier == pid,
              let icon = app.icon else { return nil }
        icons[pid] = icon
        return icon
    }

    private func updateLaunches() {
        let interest = layout.launchInterest(
            inspecting: inspectorCount > 0, managing: !management.restores, hasOverrides: !snapshot.owned.isEmpty
        )
        launches.update(interest, model: self)
    }

    func refresh() {
        interactionError = nil
        interactionNeedsAccessibility = false
        requestRead()
    }

    func requestRead() {
        needsRead = true
        reconcile()
    }

    private func catalog() {
        var running: [String: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard !app.isTerminated, let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                  !id.hasPrefix("com.apple."), running[id] == nil else { continue }
            running[id] = app
        }
        if !icons.isEmpty {
            for (id, app) in applications where running[id]?.processIdentifier != app.processIdentifier {
                icons[app.processIdentifier] = nil
            }
        }
        applications = running
        if authorized { inactiveIcons.update(snapshot, running: running, layout: layout) }
        if inspectorCount > 0, AXIsProcessTrusted() {
            access.discover(running.filter { snapshot.states[$0.key] == nil })
        }
    }

    private func rebuild() {
        updateLaunches()
        var updated: [BarItem] = []
        for (id, app) in applications {
            let managed = snapshot.owned.contains(id) || snapshot.states[id] == true
            guard managed || (snapshot.states[id] == nil && access.cachedIDs.contains(id)) else { continue }
            let name = app.localizedName ?? id
            updated.append(BarItem(
                id: id, name: name, processIdentifier: app.processIdentifier,
                manageable: managed, visible: snapshot.states[id] ?? true,
                sectionID: layout.section(for: id, name: name)
            ))
        }
        updated.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if items != updated {
            items = updated
            forgetExcludedUsage()
        }
        if authorized, !paused {
            presentation.observe(items: updated, sections: sections)
            updateExpansions()
            presence.update(items: updated, sections: sections, suspended: suspended)
            scheduleExpiry()
        }
    }

    func conditionsChanged() {
        updateExpansions()
        scheduleExpiry()
        reconcile()
    }

    private func scheduleExpiry() {
        let next = presentation.nextExpiry
        guard next != deadline else { return }
        expiry?.cancel()
        deadline = next
        guard let next else { return }
        expiry = Task {
            do {
                try await Task.sleep(until: next, tolerance: .milliseconds(100), clock: .continuous)
            } catch { return }
            presentation.expire(at: .now)
            scheduleExpiry()
            reconcile()
        }
    }

    private func accept(_ result: Snapshot) {
        snapshot = result
        resuming.formIntersection(result.released)
        state = .ready
        folderMismatch = false
    }

    func reconcile() {
        guard !stopping else { return }
        pending = true
        guard worker == nil else { return }
        worker = Task {
            defer { worker = nil }
            while pending, !stopping {
                pending = false
                do {
                    if needsRead {
                        needsRead = false
                        try await accept(engine.read(recover: !recovered || management.restores))
                        recovered = true
                        catalog()
                        rebuild()
                    }
                    guard !stopping, authorized, !needsRead else { continue }
                    try await applyManagement()
                } catch {
                    if management == .pausing || management == .resuming { management = .failed }
                    state = EngineState(error)
                    if needsAccess { presentation.endExpansions() }
                    expansion.stop()
                    presence.stop()
                    if inspectorCount > 0 { catalog(); rebuild() }
                }
            }
        }
    }
    private func applyManagement() async throws {
        if management == .pausing || management == .failed { management = .paused }
        guard !management.restores else { return }
        if management == .resuming { refreshConditions() }
        let off = presentation.hidden(items, sections: sections, revealing: revealing, suspended: suspended)
        let changes = snapshot.changesToApply(off: off, resuming: resuming)
        if !changes.isEmpty { try await accept(engine.apply(changes, resuming: resuming)) }
        if management == .resuming, !needsRead {
            management = .active
            Defaults[.managementPaused] = false
            rebuild()
        } else if !changes.isEmpty { rebuild() }
    }

    func toggleManagement() {
        management = management == .paused ? .resuming : .pausing
        Defaults[.managementPaused] = true
        updateLaunches()
        interaction?.cancel()
        revealing = nil
        expansion.stop()
        presence.stop()
        presentation = Presentation()
        scheduleExpiry()
        requestRead()
    }

    func reveal(_ id: String?) async {
        guard !Task.isCancelled else { return }
        revealing = id
        reconcile()
        await worker?.value
    }
}
