import AppKit

@MainActor
final class ExpansionMonitor {
    private var token: Any?
    private var candidates: [BarItem] = []
    private var tracking: Task<Void, Never>?
    var onFinished: ((BarItem) -> Void)?
    var onAbandoned: (() -> Void)?

    func applicationChanged() {
        guard token != nil, tracking == nil, NSEvent.pressedMouseButtons == 0 else { return }
        onAbandoned?()
    }

    func update(_ items: [BarItem]) {
        guard !items.isEmpty else { stop(); return }
        guard items != candidates else { return }
        stop()
        candidates = items
        token = NSEvent.addGlobalMonitorForEvents(matching: [
            .leftMouseDown,
            .rightMouseDown
        ]) { [weak self] event in
            guard let point = event.cgEvent?.location else { return }
            MainActor.assumeIsolated { self?.clicked(point) }
        }
    }

    func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
        candidates = []
        tracking?.cancel()
        tracking = nil
    }

    private func clicked(_ point: CGPoint) {
        guard let main = NSScreen.screens.first else { return }
        let location = CGPoint(x: point.x, y: main.frame.maxY - point.y)
        guard NSScreen.screens.contains(where: {
            $0.frame.contains(location) && location.y >= $0.frame.maxY - NSStatusBar.system.thickness - 2
        }) else {
            // A click in an open menu belongs to the menu-close tracker.
            if tracking == nil { onAbandoned?() }
            return
        }
        track(point)
    }

    private func track(_ point: CGPoint) {
        guard AXIsProcessTrusted() else { return }
        tracking?.cancel()
        tracking = Task { [weak self, candidates] in
            defer { if !Task.isCancelled { self?.tracking = nil } }
            for item in candidates where item.visible {
                guard !Task.isCancelled else { return }
                let target = MenuAccess.Target(pid: item.processIdentifier)
                guard await target.contains(point) else { continue }
                guard !Task.isCancelled else { return }
                let monitor = await MenuCloseMonitor.start(pid: item.processIdentifier)
                defer { monitor?.stop() }
                guard !Task.isCancelled else { return }
                await target.waitForClose(manual: false, trusted: true, monitor: monitor)
                if !Task.isCancelled { self?.onFinished?(item) }
                return
            }
        }
    }
}
