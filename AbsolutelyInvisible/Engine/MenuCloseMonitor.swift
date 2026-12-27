import ApplicationServices
import Foundation

/// The main run loop delivers AX callbacks. The interaction keeps the monitor alive until stop().
@MainActor
final class MenuCloseMonitor {
    private var observer: AXObserver?
    private var sleeper: Task<Void, Never>?
    private var opened = false
    private var pendingClose = false

    private nonisolated init() {}

    nonisolated static func start(pid: pid_t) async -> MenuCloseMonitor? {
        var result: AXObserver?
        let status = AXObserverCreate(pid, { _, _, name, context in
            guard let context else { return }
            let monitor = Unmanaged<MenuCloseMonitor>.fromOpaque(context).takeUnretainedValue()
            let closed = CFEqual(name, kAXMenuClosedNotification as CFString)
            MainActor.assumeIsolated { monitor.receive(close: closed) }
        }, &result)
        guard status == .success, let observer = result else { return nil }

        let monitor = MenuCloseMonitor()
        let context = Unmanaged.passUnretained(monitor).toOpaque()
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.2)
        let closed = kAXMenuClosedNotification as CFString
        guard AXObserverAddNotification(observer, application, closed, context) == .success else { return nil }
        AXObserverAddNotification(observer, application, kAXMenuOpenedNotification as CFString, context)
        await monitor.attach(observer)
        return monitor
    }

    private func attach(_ observer: sending AXObserver) {
        self.observer = observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    func stop() {
        guard let observer else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        self.observer = nil
    }

    private func receive(close: Bool) {
        opened = !close
        if !close { pendingClose = false }
        if close {
            pendingClose = true
            sleeper?.cancel()
        }
    }

    /// Buffer a close that arrived during AXPress or a window query. A registered observer
    /// alone doesn't mean the app actually posts events (especially for custom panels).
    static func wait(_ monitor: MenuCloseMonitor?, tracking: Bool) async -> Bool {
        let fallback: Duration = tracking ? .milliseconds(220) : .milliseconds(75)
        guard let monitor else {
            try? await Task.sleep(for: fallback, tolerance: .milliseconds(25))
            return false
        }
        if !monitor.pendingClose {
            let delay = tracking && monitor.opened ? .seconds(1) : fallback
            let task = Task<Void, Never> { try? await Task.sleep(for: delay, tolerance: .milliseconds(25)) }
            monitor.sleeper = task
            await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
            monitor.sleeper = nil
        }
        defer { monitor.pendingClose = false }
        return monitor.pendingClose
    }
}
