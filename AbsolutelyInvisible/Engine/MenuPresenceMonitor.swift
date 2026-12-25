import ApplicationServices
import Foundation

/// AppKit may post AXUIElementDestroyed but no AXCreated when a status item returns.
/// While the item is absent, restore its system switch so the next creation is visible.
@MainActor
final class MenuPresenceMonitor {
    private var watches: [String: Watch] = [:]
    var onRemoval: ((String, pid_t) -> Void)?

    func update(items: [BarItem], sections: [BarSection], suspended: Set<String>) {
        let candidates = items.filter { item in
            item.manageable && !item.visible && !suspended.contains(item.id) &&
                sections.contains { $0.id == item.sectionID && $0.policy == .whenAppearing }
        }
        guard !candidates.isEmpty, AXIsProcessTrusted() else { stop(); return }
        for (id, watch) in watches where !candidates.contains(where: {
            $0.id == id && $0.processIdentifier == watch.pid
        }) {
            watch.stop()
            watches[id] = nil
        }
        for item in candidates where watches[item.id] == nil {
            let watch = Watch(pid: item.processIdentifier)
            watches[item.id] = watch
            watch.start { [weak self, weak watch] in
                guard let self, let watch, watches[item.id] === watch else { return }
                onRemoval?(item.id, watch.pid)
            }
        }
    }

    func stop() {
        for watch in watches.values { watch.stop() }
        watches.removeAll()
    }
}

@MainActor
private final class Watch {
    let pid: pid_t
    private var observer: AXObserver?
    private var task: Task<Void, Never>?
    private var onRemoval: (() -> Void)?

    init(pid: pid_t) { self.pid = pid }

    func start(onRemoval: @escaping () -> Void) {
        self.onRemoval = onRemoval
        task = Task(priority: .utility) {
            await subscribe()
            guard !Task.isCancelled else { return }
            task = nil
            checkPresence()
        }
    }

    private nonisolated func subscribe() async {
        var result: AXObserver?
        let status = AXObserverCreate(pid, { _, _, _, context in
            guard let context else { return }
            let watch = Unmanaged<Watch>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watch.checkPresence() }
        }, &result)
        guard status == .success, let observer = result else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        let destroyed = kAXUIElementDestroyedNotification as CFString
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard AXObserverAddNotification(observer, app, destroyed, context) == .success else { return }
        await attach(observer)
    }

    private func attach(_ observer: sending AXObserver) {
        guard !Task.isCancelled else { return }
        self.observer = observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    func stop() {
        task?.cancel()
        task = nil
        onRemoval = nil
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            self.observer = nil
        }
    }

    private func checkPresence() {
        guard task == nil else { return }
        task = Task(priority: .utility) {
            // Coalesce destruction bursts from unrelated windows of the same app.
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled else { return }
            let absent = await Self.absent(pid)
            guard !Task.isCancelled else { return }
            task = nil
            if absent { onRemoval?() }
        }
    }

    private nonisolated static func absent(_ pid: pid_t) async -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var value: CFTypeRef?
        // Visibility, geometry and AX errors (including timeouts) are not evidence of removal.
        return AXUIElementCopyAttributeValue(app, kAXExtrasMenuBarAttribute as CFString, &value) == .noValue
    }
}
