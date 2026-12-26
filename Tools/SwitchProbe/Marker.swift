import AppKit

@main
@MainActor
final class Marker: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let name = String(Bundle.main.bundleIdentifier!.suffix(1))
    private var item: NSStatusItem?
    private var previous: String?
    private var log: FileHandle?

    static func main() {
        let app = NSApplication.shared
        let delegate = Marker()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_: Notification) {
        guard let index = CommandLine.arguments.firstIndex(of: "--record"),
              let path = CommandLine.arguments.dropFirst(index + 1).first else { exit(64) }
        let file = URL(filePath: path).appending(path: name + ".log")
        guard !FileManager.default.fileExists(atPath: file.path),
              FileManager.default.createFile(atPath: file.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: file) else { exit(73) }
        log = handle
        let status = NSStatusBar.system.statusItem(withLength: 40)
        item = status
        status.button?.title = "T\(name)"
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(
            withTitle: "Quit Probe \(name)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        status.menu = menu
        if CommandLine.arguments.contains("--status-events"), let button = status.button {
            Task { await experiment(button) }
            return
        }
        if CommandLine.arguments.contains("--foreground-events") {
            NSWorkspace.shared.notificationCenter.addObserver(
                self,
                selector: #selector(activated(_:)),
                name: NSWorkspace.didActivateApplicationNotification,
                object: nil
            )
        }
        let timer = Timer(
            timeInterval: 0.008,
            target: self,
            selector: #selector(sample),
            userInfo: nil,
            repeats: true
        )
        timer.tolerance = 0
        RunLoop.main.add(timer, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + 900) { NSApp.terminate(nil) }
    }

    @objc private func activated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        let front = NSWorkspace.shared.frontmostApplication
        record("activate \(app?.processIdentifier ?? -1) front \(front?.processIdentifier ?? -1)")
    }

    private func experiment(_ button: NSStatusBarButton) async {
        try? await Task.sleep(for: .seconds(1))
        var observer: AXObserver?
        let result = AXObserverCreate(getpid(), { _, _, notification, context in
            guard let context else { return }
            let marker = Unmanaged<Marker>.fromOpaque(context).takeUnretainedValue()
            let message = notification as String
            MainActor.assumeIsolated { marker.record("received \(message)") }
        }, &observer)
        guard result == .success, let observer else { record("observer failed \(result.rawValue)"); return }
        let application = AXUIElementCreateApplication(getpid())
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(application, kAXExtrasMenuBarAttribute as CFString, &value)
        guard error == .success, let value else { record("extras failed \(error.rawValue)"); return }
        guard let extras = ([value] as? [AXUIElement])?.first else { record("invalid extras"); return }
        var children: CFTypeRef?
        AXUIElementCopyAttributeValue(extras, kAXChildrenAttribute as CFString, &children)
        let target = (children as? [AXUIElement])?.first ?? extras
        for event in [kAXTitleChangedNotification, kAXValueChangedNotification] {
            let status = AXObserverAddNotification(
                observer,
                target,
                event as CFString,
                Unmanaged.passUnretained(self).toOpaque()
            )
            record("subscribe \(event) \(status.rawValue)")
            let appStatus = AXObserverAddNotification(
                observer, application, event as CFString, Unmanaged.passUnretained(self).toOpaque()
            )
            record("application \(event) \(appStatus.rawValue)")
        }
        let source = AXObserverGetRunLoopSource(observer)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        defer { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        await exercise(button)
        withExtendedLifetime(observer) { record("done") }
    }

    private func exercise(_ button: NSStatusBarButton) async {
        for step in 0 ... 5 {
            record("step \(step)")
            switch step {
            case 0: button.title = "VPN"
            case 1: button.toolTip = "Connecting"
            case 2: button.setAccessibilityLabel("VPN connected")
            case 3: button.setAccessibilityValue("Connected")
            case 4: NSAccessibility.post(element: button, notification: .valueChanged)
            default: NSAccessibility.post(element: button, notification: .titleChanged)
            }
            try? await Task.sleep(for: .milliseconds(400))
        }
    }

    @objc private func sample() {
        let window = item?.button?.window
        let frame = window?.frame ?? .zero
        let shown = window?.occlusionState.contains(.visible) == true && !frame.isEmpty && window?.screen != nil
        let state = "\(shown ? "on" : "off") \(Int(frame.midX)) \(Int(frame.width))"
        if previous != state {
            record(state)
            previous = state
        }
    }

    private func record(_ state: String) {
        let now = ProcessInfo.processInfo.systemUptime
        log?.write(Data("\(now) \(state)\n".utf8))
    }

    func menuWillOpen(_: NSMenu) {
        record("menu-open")
    }

    func menuDidClose(_: NSMenu) {
        record("menu-closed")
    }

    func applicationWillTerminate(_: Notification) {
        record("quit")
        try? log?.close()
    }
}
