import AppKit
import Defaults

extension Model {
    enum MenuAction {
        case open, reveal, pin
    }

    func open(_ item: BarItem, action: MenuAction = .open, feedback: @escaping (String?) -> Void = { _ in }) {
        guard action == .open || (item.manageable && authorized) else {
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
            if items.contains(where: { $0.id == item.id && $0.visible }) {
                await interact(item, action: action, feedback: feedback)
            } else {
                feedback(error ?? String(localized: "The menu bar item did not become ready."))
            }
            guard !Task.isCancelled else { return }
            await reveal(nil)
        }
    }

    private func interact(_ item: BarItem, action: MenuAction, feedback: (String?) -> Void) async {
        let trusted = AXIsProcessTrusted()
        var manual = action == .reveal || !trusted
        if !manual {
            do {
                try await access.press(item.id)
                guard !Task.isCancelled else { return }
                feedback(nil)
                remember(item.id)
            } catch {
                guard !Task.isCancelled else { return }
                manual = true
                interactionError = error.localizedDescription
            }
        }
        if manual {
            feedback(manualFeedback(item, action: action, trusted: trusted))
            guard requiresTracking(item) else { return }
            try? await Task.sleep(for: .seconds(10), tolerance: .milliseconds(200))
            guard !Task.isCancelled else { return }
            await access.prepareForMonitoring(item.id)
        } else {
            // Visible items require no tracking or restoration.
            guard requiresTracking(item) else { return }
            try? await Task.sleep(for: .milliseconds(350))
        }
        // Only an active, temporarily revealed target warrants any polling.
        var interval = 200
        while !Task.isCancelled, await access.interacting(item.id) {
            try? await Task.sleep(for: .milliseconds(interval), tolerance: .milliseconds(60))
            interval = min(750, interval + 100)
        }
    }

    private func manualFeedback(_ item: BarItem, action: MenuAction, trusted: Bool) -> String? {
        guard action == .open else { return nil }
        if !trusted {
            interactionError = String(localized: "Allow Accessibility in System Settings to open menus.")
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        return item.visible ? interactionError : String(localized: "Icon shown. Click it in the menu bar.")
    }

    private func remember(_ id: String) {
        var recent = Defaults[.recentMenus]
        guard recent.first != id else { return }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        Defaults[.recentMenus] = Array(recent.prefix(5))
    }
}
