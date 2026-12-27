import AppKit
import ApplicationServices

@MainActor
final class MenuAccess {
    enum AccessError: LocalizedError {
        case applicationNotRunning

        case menuExtraNotReady
        case pressFailed(AXError)

        var errorDescription: String? {
            switch self {
            case .applicationNotRunning:
                String(localized: "The application is not running.")

            case .menuExtraNotReady:
                String(localized: "The menu bar item did not become ready.")

            case .pressFailed:
                String(localized: "Could not open this menu.")
            }
        }
    }

    private struct Candidate: Sendable {
        let bundleID: String
        let processIdentifier: pid_t
    }

    private(set) var cachedIDs = Set<String>()
    private var scanned: [String: pid_t] = [:]
    var onChange: (() -> Void)?
    private var discoveryTask: Task<Void, Never>?

    /// Only inspect unknown processes while a UI is open. Cache negative results too.
    func discover(_ apps: [String: NSRunningApplication]) {
        let current = apps.mapValues(\.processIdentifier)
        guard current != scanned else { return }
        discoveryTask?.cancel()
        cachedIDs = cachedIDs.filter { current[$0] == scanned[$0] && current[$0] != nil }
        let candidates = current.compactMap { id, pid in
            scanned[id] == pid ? nil : Candidate(bundleID: id, processIdentifier: pid)
        }
        scanned = scanned.filter { current[$0.key] == $0.value }
        guard !candidates.isEmpty else { return }
        discoveryTask = Task(priority: .utility) { [weak self] in
            var found = Set<String>()
            for candidate in candidates {
                guard !Task.isCancelled else { return }
                if await Target(pid: candidate.processIdentifier).available() {
                    found.insert(candidate.bundleID)
                }
            }
            guard !Task.isCancelled, let self else { return }
            scanned = current
            if !found.isEmpty {
                cachedIDs.formUnion(found)
                onChange?()
            }
            discoveryTask = nil
        }
    }

    func invalidateDiscovery() {
        stopDiscovery()
        // Retry negative probes after the system rebuilds menu extras without restarting their owners.
        scanned = scanned.filter { cachedIDs.contains($0.key) }
    }

    func stopDiscovery() {
        discoveryTask?.cancel()
        discoveryTask = nil
    }

    func target(for item: BarItem) -> Target? {
        guard item.id != Bundle.main.bundleIdentifier, !item.id.hasPrefix("com.apple."), item.id != "com.apple",
              let app = NSRunningApplication(processIdentifier: item.processIdentifier),
              app.bundleIdentifier == item.id, !app.isTerminated else { return nil }
        return Target(pid: item.processIdentifier)
    }

    private struct Handle {
        let application: AXUIElement
        let element: AXUIElement
    }

    /// Each interaction owns its AX references. A superseding request cannot reuse a stale process or handle.
    actor Target {
        private let pid: pid_t
        private var handle: Handle?

        init(pid: pid_t) { self.pid = pid }

        func available() -> Bool { menuExtra(for: pid) != nil }

        func contains(_ point: CGPoint) -> Bool {
            guard let target = menuExtra(for: pid), let bounds = frame(of: target.element),
                  bounds.contains(point) else { return false }
            handle = target
            return true
        }

        func press(afterReveal: Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            let system = afterReveal ? AXUIElementCreateSystemWide() : nil
            while true {
                try Task.checkCancellation()
                if let target = menuExtra(for: pid),
                   let rect = frame(of: target.element),
                   (attribute(kAXHiddenAttribute, of: target.element) as Bool?) != true,
                   isReady(target.element, at: rect, system: system) {
                    handle = target
                    try Task.checkCancellation()
                    // AXPress may time out while tracking an already open menu. Never press twice.
                    let result = AXUIElementPerformAction(target.element, kAXPressAction as CFString)
                    if result == .success { return }
                    if result == .cannotComplete {
                        for attempt in 0 ..< 3 {
                            if attempt > 0 { try await Task.sleep(for: .milliseconds(80)) }
                            if interacting() { return }
                        }
                    }
                    throw AccessError.pressFailed(result)
                }
                guard ContinuousClock.now < deadline else { throw AccessError.menuExtraNotReady }
                try await Task.sleep(for: .milliseconds(25))
            }
        }

        /// Hidden items can still report their old frame until MenuBarAgent has repacked the bar.
        private func isReady(_ element: AXUIElement, at rect: CGRect, system: AXUIElement?) -> Bool {
            guard let system else {
                var count: UInt32 = 0
                let center = CGPoint(x: rect.midX, y: rect.midY)
                return CGGetDisplaysWithPoint(center, 0, nil, &count) == .success && count > 0
            }
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(rect.midX), Float(rect.midY), &hit) == .success,
                  let hit else { return false }
            return CFEqual(hit, element)
        }

        func waitForClose(manual: Bool, trusted: Bool, monitor: MenuCloseMonitor?) async {
            if manual {
                try? await Task.sleep(for: .seconds(10), tolerance: .milliseconds(200))
                guard !Task.isCancelled else { return }
                if trusted, handle == nil { handle = menuExtra(for: pid) }
            }
            // A successful press can return before the menu or popover is on screen.
            let deadline = ContinuousClock.now + .seconds(10)
            var tracking = false
            while !Task.isCancelled {
                if interacting() {
                    tracking = true
                } else if manual || ContinuousClock.now >= deadline {
                    return
                } else if tracking {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled, interacting() else { return }
                }
                if await MenuCloseMonitor.wait(monitor, tracking: true) {
                    guard await remainsOpenAfterClose() else { return }
                    tracking = true
                }
            }
        }

        private func remainsOpenAfterClose() async -> Bool {
            // AXMenuClosed precedes the end of the fade. Only recheck quickly during that
            // transition; a parent menu surviving a submenu close still needs tracking.
            let deadline = ContinuousClock.now + .milliseconds(200)
            while !Task.isCancelled, interacting() {
                if ContinuousClock.now >= deadline { return true }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return false
        }

        private func interacting() -> Bool {
            // AXExtras retains its AXMenu child after tracking ends. Only an on-screen
            // menu-level window owned by this process indicates an active native menu.
            if let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
               windows.contains(where: { window in
                   guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                         let layer = window[kCGWindowLayer as String] as? Int else { return false }
                   return layer >= Int(CGWindowLevelForKey(.popUpMenuWindow))
               }) { return true }

            guard let handle,
                  let itemFrame = frame(of: handle.element),
                  let windows: [AXUIElement] = attribute(kAXWindowsAttribute, of: handle.application)
            else { return false }

            for window in windows {
                guard let role: String = attribute(kAXRoleAttribute, of: window),
                      role == (kAXPopoverRole as String) || role == (kAXWindowRole as String),
                      let windowFrame = frame(of: window) else { continue }

                // Status-item panels are attached immediately below the owning item. Requiring
                // both proximity and horizontal overlap excludes unrelated windows of the app.
                let horizontalOverlap = windowFrame.maxX >= itemFrame.minX && windowFrame.minX <= itemFrame.maxX
                let verticalGap = windowFrame.minY - itemFrame.maxY
                if horizontalOverlap, verticalGap >= -2, verticalGap <= 12 { return true }
            }
            return false
        }

        private func menuExtra(for processIdentifier: pid_t) -> Handle? {
            let application = AXUIElementCreateApplication(processIdentifier)
            AXUIElementSetMessagingTimeout(application, 0.20)

            guard let extras: AXUIElement = attribute(kAXExtrasMenuBarAttribute, of: application) else {
                return nil
            }
            AXUIElementSetMessagingTimeout(extras, 0.20)

            func handle(_ element: AXUIElement) -> Handle {
                Handle(application: application, element: element)
            }
            if supportsPress(extras) { return handle(extras) }
            guard let children: [AXUIElement] = attribute(kAXChildrenAttribute, of: extras) else {
                return nil
            }

            for child in children {
                AXUIElementSetMessagingTimeout(child, 0.20)
                if supportsPress(child) { return handle(child) }
            }
            return nil
        }

        private func frame(of element: AXUIElement) -> CGRect? {
            guard let position = pointAttribute(kAXPositionAttribute, of: element),
                  let size = sizeAttribute(kAXSizeAttribute, of: element),
                  size.width > 0, size.height > 0
            else { return nil }
            return CGRect(origin: position, size: size)
        }

        private func supportsPress(_ element: AXUIElement) -> Bool {
            var names: CFArray?
            guard AXUIElementCopyActionNames(element, &names) == .success,
                  let actions = names as? [String]
            else { return false }
            return actions.contains(kAXPressAction as String)
        }

        private func attribute<T>(_ name: String, of element: AXUIElement) -> T? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
                return nil
            }
            return value as? T
        }

        private func pointAttribute(_ name: String, of element: AXUIElement) -> CGPoint? {
            guard let value: AXValue = attribute(name, of: element),
                  AXValueGetType(value) == .cgPoint
            else { return nil }
            var result = CGPoint.zero
            guard AXValueGetValue(value, .cgPoint, &result) else { return nil }
            return result
        }

        private func sizeAttribute(_ name: String, of element: AXUIElement) -> CGSize? {
            guard let value: AXValue = attribute(name, of: element),
                  AXValueGetType(value) == .cgSize
            else { return nil }
            var result = CGSize.zero
            guard AXValueGetValue(value, .cgSize, &result) else { return nil }
            return result
        }
    }
}
