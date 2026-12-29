import AppKit

extension Model {
    func members(_ section: BarSection) -> [BarItem] { items.filter { $0.sectionID == section.id } }
    func expanded(_ section: BarSection) -> Bool { presentation.expanded(section) }

    func isSearchOnly(_ item: BarItem) -> Bool {
        sections.contains { $0.id == item.sectionID && $0.policy == .searchOnly }
    }

    func finishExpansion(_ item: BarItem) {
        guard let section = sections.first(where: { $0.id == item.sectionID }),
              presentation.isTemporaryExpansion(section), items.contains(item) else { return }
        presentation.finish(section)
        updateExpansions()
        reconcile()
    }

    func updateExpansions() {
        let groups = sections.filter { presentation.isTemporaryExpansion($0) }
        guard !groups.isEmpty else { expansion.stop(); return }
        expansion.update(items.filter { item in
            item.manageable && groups.contains { $0.id == item.sectionID }
        })
    }

    func refreshConditions() {
        displaysChanged()
        foregroundChanged()
        runningChanged()
    }

    func runningChanged() {
        guard !management.restores, sections.contains(where: { $0.policy == .running }) else { return }
        let active = Set(
            NSWorkspace.shared.runningApplications.lazy.filter { !$0.isTerminated }
                .compactMap(\.bundleIdentifier)
        )
        if presentation.running(active, sections: sections) {
            conditionsChanged()
        }
    }

    func displaysChanged() {
        guard !management.restores,
              sections.contains(where: { $0.policy == .externalDisplay || $0.orDisplay }) else { return }
        let connected = NSScreen.screens.contains { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return false }
            return CGDisplayIsBuiltin(number.uint32Value) == 0
        }
        if presentation.externalConnected != connected {
            presentation.externalConnected = connected
            foregroundChanged()
            runningChanged()
        }
        if presentation.evaluate(.externalDisplay, sections: sections, matchingRule: { _ in connected }) {
            conditionsChanged()
        }
    }

    func foregroundChanged() {
        guard !management.restores, sections.contains(where: { $0.policy == .foreground }),
              let identifier = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              presentation.activate(identifier, sections: sections) else { return }
        conditionsChanged()
    }
}
