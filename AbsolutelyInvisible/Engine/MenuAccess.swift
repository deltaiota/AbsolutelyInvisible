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
    private let scanner = Helper()
    private var cachedIDs = Set<String>()
    var onChange: (() -> Void)?
    private var discoveryTask: Task<Void, Never>?

    /// Returns the most recently completed discovery and refreshes it off the main actor.
    /// Accessibility messaging is synchronous, so returning the cache keeps callers responsive.
    func discover() -> Set<String> {
        let candidates = runningCandidates()
        guard discoveryTask == nil else { return cachedIDs }

        discoveryTask = Task { [weak self, scanner] in
            let ids = await scanner.discover(candidates)
            guard let self else { return }
            if cachedIDs != ids {
                cachedIDs = ids
                onChange?()
            }
            discoveryTask = nil
        }
        return cachedIDs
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
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(600))
        while await !(helper.ready(candidate)) {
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

    private func runningCandidates() -> [Candidate] {
        NSWorkspace.shared.runningApplications.compactMap { application in
            guard !application.isTerminated,
                  let bundleID = application.bundleIdentifier,
                  isThirdParty(bundleID)
            else { return nil }
            return Candidate(bundleID: bundleID, processIdentifier: application.processIdentifier)
        }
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
            let live = Dictionary(
                candidates.map { ($0.bundleID, $0.processIdentifier) },
                uniquingKeysWith: { first, _ in first }
            )
            handles = handles.filter { bundleID, handle in
                live[bundleID] == handle.processIdentifier
            }

            for candidate in candidates where handles[candidate.bundleID] == nil {
                handles[candidate.bundleID] = menuExtra(for: candidate.processIdentifier)
            }
            return Set(handles.keys)
        }

        func invalidate(_ id: String) { handles[id] = nil }

        func ready(_ candidate: Candidate) -> Bool {
            if prepare(candidate), isReady(candidate.bundleID) { return true }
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

        func isReady(_ bundleID: String) -> Bool {
            guard let element = handles[bundleID]?.element else { return false }

            if let hidden: Bool = attribute(kAXHiddenAttribute, of: element), hidden {
                return false
            }

            guard let position = pointAttribute(kAXPositionAttribute, of: element),
                  let size = sizeAttribute(kAXSizeAttribute, of: element)
            else { return false }

            return position.x.isFinite && position.y.isFinite &&
                size.width.isFinite && size.height.isFinite &&
                size.width > 0 && size.height > 0
        }

        func press(_ bundleID: String) -> AXError {
            guard let element = handles[bundleID]?.element else { return .invalidUIElement }
            return AXUIElementPerformAction(element, kAXPressAction as CFString)
        }

        func interacting(_ bundleID: String, processIdentifier: pid_t) -> Bool {
            guard let handle = handles[bundleID], handle.processIdentifier == processIdentifier else {
                return false
            }

            // AXExtras retains its AXMenu child after tracking ends. Only an on-screen
            // menu-level window owned by this process indicates an active native menu.
            if let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
               windows.contains(where: { window in
                   guard window[kCGWindowOwnerPID as String] as? pid_t == processIdentifier,
                         let layer = window[kCGWindowLayer as String] as? Int else { return false }
                   return layer >= Int(CGWindowLevelForKey(.popUpMenuWindow))
               }) { return true }

            guard let itemFrame = frame(of: handle.element),
                  let windows: [AXUIElement] = attribute(kAXWindowsAttribute, of: handle.application)
            else { return false }

            for window in windows {
                guard let role: String = attribute(kAXRoleAttribute, of: window) else { continue }
                if role == (kAXPopoverRole as String) { return true }
                guard role == (kAXWindowRole as String), let windowFrame = frame(of: window) else { continue }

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
