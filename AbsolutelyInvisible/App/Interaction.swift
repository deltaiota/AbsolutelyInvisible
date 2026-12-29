import AppKit
import Defaults

extension Model {
    func cancelMenuInteraction() {
        guard let interaction else { return }
        interaction.cancel()
        self.interaction = nil
        if revealing != nil {
            self.interaction = Task { await reveal(nil) }
        }
    }

    func dismissExpansions() {
        presentation.endExpansions()
        expansion.stop()
        reconcile()
    }

    func requiresTracking(_ item: BarItem) -> Bool {
        guard !paused, let section = sections.first(where: { $0.id == item.sectionID }) else { return false }
        return !item.visible || section.policy == .temporarily || section.policy == .searchOnly ||
            presentation.isTemporaryExpansion(section)
    }

    enum MenuFeedback {
        case opened, manual(String?), failed(String)
    }

    enum MenuAction {
        case open, reveal, pin
    }

    func open(
        _ item: BarItem, action: MenuAction = .open, fromSearch: Bool = false, context: String? = nil,
        feedback: @escaping (MenuFeedback) -> Void = { _ in }
    ) {
        guard !isSearchOnly(item) || action == .reveal || (fromSearch && action == .open) else { return }
        guard action == .open || (item.manageable && authorized && !paused) else {
            feedback(.failed(error ?? String(localized: "This item cannot be managed.")))
            return
        }
        interaction?.cancel()
        interactionError = nil
        interactionNeedsAccessibility = false
        if action == .pin {
            togglePin(item)
            interaction = Task { await reveal(nil) }
            return
        }
        interaction = Task {
            await reveal(item.id)
            guard !Task.isCancelled else { return }
            if needsAccess, item.manageable {
                feedback(.failed(String(localized: "Control Center access is required.")))
            } else if !items.contains(where: { $0.id == item.id && $0.visible }) {
                feedback(.failed(error ?? String(localized: "The menu bar item did not become ready.")))
            } else if let target = access.target(for: item) {
                await interact(item, target: target, action: action, context: context, feedback: feedback)
            } else {
                feedback(.failed(MenuAccess.AccessError.applicationNotRunning.localizedDescription))
            }
            guard !Task.isCancelled else { return }
            await reveal(nil)
        }
    }

    private func interact(
        _ item: BarItem, target: MenuAccess.Target, action: MenuAction, context: String?,
        feedback: (MenuFeedback) -> Void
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
                feedback(.opened)
                remember(item.id, context: context)
            } catch {
                guard !Task.isCancelled else { return }
                manual = true
                recordMenuFailure(error)
            }
        }
        if action == .reveal { remember(item.id, context: context) }
        if manual {
            let message = manualFeedback(item, action: action, trusted: trusted)
            if trusted, item.visible, let message {
                feedback(.failed(message))
                return
            }
            feedback(.manual(message))
        }
        guard tracking else { return }
        await target.waitForClose(manual: manual, trusted: trusted, monitor: monitor)
        if !manual, !Task.isCancelled { finishExpansion(item) }
    }

    private func recordMenuFailure(_ error: Error) {
        if let accessError = error as? MenuAccess.AccessError, case .pressFailed(.apiDisabled) = accessError {
            interactionNeedsAccessibility = true
        }
        interactionError = error.localizedDescription
    }

    private func manualFeedback(_ item: BarItem, action: MenuAction, trusted: Bool) -> String? {
        guard action == .open else { return nil }
        if !trusted {
            interactionNeedsAccessibility = true
            interactionError = String(
                localized: "Allow System & App Protection Override in System Settings to open menus."
            )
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
