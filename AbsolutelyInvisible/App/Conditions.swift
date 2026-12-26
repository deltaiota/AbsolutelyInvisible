import AppKit

extension Model {
    func refreshConditions() {
        displaysChanged()
        foregroundChanged()
        runningChanged()
    }

    func runningChanged() {
        guard sections.contains(where: { $0.policy == .running }) else { return }
        let active = Set(
            NSWorkspace.shared.runningApplications.lazy.filter { !$0.isTerminated }
                .compactMap(\.bundleIdentifier)
        )
        if presentation.evaluate(
            .running,
            sections: sections,
            matchingRule: { !active.isDisjoint(with: $0.triggers.keys) }
        ) {
            conditionsChanged()
        }
    }

    func displaysChanged() {
        guard sections.contains(where: { $0.policy == .externalDisplay || $0.orDisplay }) else { return }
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

    @objc func foregroundChanged() {
        guard sections.contains(where: { $0.policy == .foreground }),
              let identifier = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              presentation.activate(identifier, sections: sections) else { return }
        conditionsChanged()
    }
}
