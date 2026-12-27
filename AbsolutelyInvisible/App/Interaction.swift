import AppKit
import Defaults

extension Model {
    func requiresTracking(_ item: BarItem) -> Bool {
        guard !paused, let section = sections.first(where: { $0.id == item.sectionID }) else { return false }
        return !item.visible || section.policy == .temporarily || section.policy == .searchOnly ||
            presentation.isTemporaryExpansion(section)
    }

    enum MenuAction {
        case open, reveal, pin
    }

    func open(
        _ item: BarItem, action: MenuAction = .open, fromSearch: Bool = false, context: String? = nil,
        feedback: @escaping (String?) -> Void = { _ in }
    ) {
        guard !isSearchOnly(item) || (fromSearch && action != .pin) else { return }
        guard action == .open || (item.manageable && authorized && !paused) else {
            feedback(error ?? String(localized: "This item cannot be managed."))
            return
        }
        interaction?.cancel()
        interactionError = nil
        if action == .pin {
            togglePin(item)
            interaction = Task { await reveal(nil) }
            return
        }
        interaction = Task {
            await reveal(item.id)
            guard !Task.isCancelled else { return }
            if !items.contains(where: { $0.id == item.id && $0.visible }) {
                feedback(error ?? String(localized: "The menu bar item did not become ready."))
            } else if let target = access.target(for: item) {
                await interact(item, target: target, action: action, context: context, feedback: feedback)
            } else {
                feedback(MenuAccess.AccessError.applicationNotRunning.localizedDescription)
            }
            guard !Task.isCancelled else { return }
            await reveal(nil)
        }
    }

    private func interact(
        _ item: BarItem, target: MenuAccess.Target, action: MenuAction, context: String?,
        feedback: (String?) -> Void
    ) async {
        let trusted = AXIsProcessTrusted()
        let tracking = requiresTracking(item)
        let monitor = tracking && trusted ? await MenuCloseMonitor.start(pid: item.processIdentifier) : nil
        defer { monitor?.stop() }
        guard !Task.isCancelled else { return }
        var manual = action == .reveal || !trusted
        if !manual {
            do {
                try await target.press(afterReveal: !item.visible)
                guard !Task.isCancelled else { return }
                feedback(nil)
                remember(item.id, context: context)
            } catch {
                guard !Task.isCancelled else { return }
                manual = true
                interactionError = error.localizedDescription
            }
        }
        if action == .reveal { remember(item.id, context: context) }
        if manual { feedback(manualFeedback(item, action: action, trusted: trusted)) }
        guard tracking else { return }
        await target.waitForClose(manual: manual, trusted: trusted, monitor: monitor)
        if !manual, !Task.isCancelled { finishExpansion(item) }
    }

    private func manualFeedback(_ item: BarItem, action: MenuAction, trusted: Bool) -> String? {
        guard action == .open else { return nil }
        if !trusted {
            interactionError = String(localized: "Allow Accessibility in System Settings to open menus.")
        }
        return item.visible ? interactionError : String(localized: "Icon shown. Click it in the menu bar.")
    }

    func forgetExcludedUsage() {
        let excluded = excludedUsageIDs()
        if !excluded.isEmpty, usage.forget(excluded) { Defaults[.menuUsage] = usage }
    }

    private func remember(_ id: String, context: String?) {
        guard let item = items.first(where: { $0.id == id }), !isSearchOnly(item) else { return }
        let safeContext = context.flatMap { excludedUsageIDs().contains($0) ? nil : $0 }
        usage.record(id, context: safeContext)
        Defaults[.menuUsage] = usage
    }

    func searchContext() -> String? {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              id != Bundle.main.bundleIdentifier,
              !excludedUsageIDs().contains(id) else { return nil }
        return id
    }
}
