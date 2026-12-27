import AppKit

@MainActor
final class ApplicationMonitor {
    private var interest: Layout.LaunchInterest = .none
    private var watcher: NSKeyValueObservation?
    private var refresh: Task<Void, Never>?
    private var recovery: Task<Void, Never>?

    func scheduleRecovery(_ model: Model) {
        cancelRefresh()
        recovery?.cancel()
        recovery = Task { [weak model] in
            // MenuBarAgent and Control Center can restart together before preferences settle.
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            model?.requestRead()
            model?.refreshConditions()
        }
    }

    func stop() {
        recovery?.cancel()
        cancelRefresh()
        watcher = nil
        interest = .none
    }

    func update(_ interest: Layout.LaunchInterest, model: Model) {
        guard self.interest != interest else { return }
        self.interest = interest
        if interest != .catalog { cancelRefresh() }
        guard interest != .none else {
            watcher = nil
            return
        }
        guard watcher == nil else { return }
        watcher = NSWorkspace.shared.observe(\.runningApplications) { [weak self, weak model] _, _ in
            Task { @MainActor in
                guard let self, let model, self.interest != .none else { return }
                model.runningChanged()
                guard self.interest == .catalog else { return }
                self.refresh?.cancel()
                self.refresh = Task {
                    try? await Task.sleep(for: .milliseconds(650), tolerance: .milliseconds(150))
                    if !Task.isCancelled { model.requestRead() }
                }
            }
        }
    }

    func cancelRefresh() {
        refresh?.cancel()
        refresh = nil
    }
}

extension Model {
    func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
            self,
            selector: #selector(applicationActivated),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(resumeSession),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(resumeSession),
            name: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(systemChanged),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(deactivated),
            name: NSWorkspace.didDeactivateApplicationNotification,
            object: nil
        )
    }

    @objc private func applicationActivated() {
        expansion.applicationChanged()
        foregroundChanged()
    }

    @objc private func systemChanged(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = app.bundleIdentifier?.lowercased(),
              ["com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.menubaragent"]
                  .contains(id) else { return }
        resumeSession()
    }

    @objc private func deactivated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.bundleIdentifier == "com.apple.systempreferences" { refresh() }
    }
}
