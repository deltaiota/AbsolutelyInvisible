import AppKit
import ApplicationServices

@MainActor
final class MenuAccess {
    enum AccessError: LocalizedError {
        case applicationNotRunning
        case menuExtraUnavailable
        case menuExtraNotReady
        case pressFailed(AXError)

        var errorDescription: String? {
            switch self {
            case .applicationNotRunning:
                String(localized: "The application is not running.")
            case .menuExtraUnavailable:
                String(localized: "The application does not expose a menu bar item.")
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

    private let helper = Helper()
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
            let found = await Helper().discover(candidates)
            guard !Task.isCancelled, let self else { return }
            scanned = current
            if !found.isEmpty {
                cachedIDs.formUnion(found)
                onChange?()
            }
            discoveryTask = nil
        }
    }

    func stopDiscovery() {
        discoveryTask?.cancel()
        discoveryTask = nil
    }

    func prepareForMonitoring(_ id: String) async {
        guard AXIsProcessTrusted(), isThirdParty(id),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { return }
        _ = await helper.prepare(Candidate(bundleID: id, processIdentifier: app.processIdentifier))
    }

    /// Reports whether the target menu extra currently owns an open menu or anchored popover.
    func interacting(_ id: String) async -> Bool {
        guard isThirdParty(id),
              let application = NSRunningApplication.runningApplications(withBundleIdentifier: id).first,
              !application.isTerminated
        else { return false }
        return await helper.interacting(id, processIdentifier: application.processIdentifier)
    }

    /// Presses the menu extra belonging to `id` exactly once.
    func press(_ id: String) async throws {
        guard isThirdParty(id),
              let application = NSRunningApplication.runningApplications(withBundleIdentifier: id).first,
              !application.isTerminated
        else {
            throw AccessError.applicationNotRunning
        }

        let candidate = Candidate(bundleID: id, processIdentifier: application.processIdentifier)
        await helper.invalidate(id)

        // Visibility changes are laid out asynchronously by the menu bar. Wait for a bounded
        // interval, but never retry the action itself: a repeated AXPress can close the menu.
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        let screens = NSScreen.screens
        let primaryTop = screens.first?.frame.maxY ?? 0
        let bounds = screens.map { screen in
            let frame = screen.frame
            return CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
        }
        while await !(helper.ready(candidate, screens: bounds)) {
            guard ContinuousClock.now < deadline else {
                throw AccessError.menuExtraNotReady
            }
            try await Task.sleep(for: .milliseconds(30))
        }

        try Task.checkCancellation()
        let result = await helper.press(id)
        // AXPress can time out while the target is tracking a menu it already opened.
        if result == .cannotComplete {
            for _ in 0 ..< 3 {
                if await interacting(id) { return }
                try await Task.sleep(for: .milliseconds(80))
            }
        }
        guard result == .success else { throw AccessError.pressFailed(result) }
    }

    private func isThirdParty(_ bundleID: String) -> Bool {
        bundleID != Bundle.main.bundleIdentifier &&
            !bundleID.hasPrefix("com.apple.") &&
            bundleID != "com.apple"
    }

    private struct Handle {
        let processIdentifier: pid_t
        let application: AXUIElement
        let extras: AXUIElement
        let element: AXUIElement
    }

    private actor Helper {
        private var handles: [String: Handle] = [:]

        func discover(_ candidates: [Candidate]) -> Set<String> {
            var found = Set<String>()
            for candidate in candidates {
                if Task.isCancelled { break }
                if menuExtra(for: candidate.processIdentifier) != nil { found.insert(candidate.bundleID) }
            }
            return found
        }

        func invalidate(_ id: String) { handles[id] = nil }

        func ready(_ candidate: Candidate, screens: [CGRect]) -> Bool {
            if prepare(candidate), isReady(candidate.bundleID, screens: screens) { return true }
            invalidate(candidate.bundleID)
            return false
        }

        func prepare(_ candidate: Candidate) -> Bool {
            if let handle = handles[candidate.bundleID],
               handle.processIdentifier == candidate.processIdentifier {
                return true
            }
            guard let result = menuExtra(for: candidate.processIdentifier) else {
                handles.removeValue(forKey: candidate.bundleID)
                return false
            }
            handles[candidate.bundleID] = result
            return true
        }

        func isReady(_ bundleID: String, screens: [CGRect]) -> Bool {
            guard let element = handles[bundleID]?.element else { return false }

            if let hidden: Bool = attribute(kAXHiddenAttribute, of: element), hidden {
                return false
            }

            guard let rect = frame(of: element) else { return false }
            return screens.contains { $0.contains(CGPoint(x: rect.midX, y: rect.midY)) }
        }

        func press(_ bundleID: String) -> AXError {
            guard !Task.isCancelled, let element = handles[bundleID]?.element else { return .invalidUIElement }
            return AXUIElementPerformAction(element, kAXPressAction as CFString)
        }

        func interacting(_ bundleID: String, processIdentifier: pid_t) -> Bool {
            // AXExtras retains its AXMenu child after tracking ends. Only an on-screen
            // menu-level window owned by this process indicates an active native menu.
            if let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
               windows.contains(where: { window in
                   guard window[kCGWindowOwnerPID as String] as? pid_t == processIdentifier,
                         let layer = window[kCGWindowLayer as String] as? Int else { return false }
                   return layer >= Int(CGWindowLevelForKey(.popUpMenuWindow))
               }) { return true }

            guard let handle = handles[bundleID], handle.processIdentifier == processIdentifier,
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
                Handle(
                    processIdentifier: processIdentifier,
                    application: application,
                    extras: extras,
                    element: element
                )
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
