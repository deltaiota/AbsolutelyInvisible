import AppKit

@main
@MainActor
final class Benchmark: NSObject, NSApplicationDelegate {
    private var anchor: NSStatusItem?
    private var origin: CGFloat = 0
    private var widths: [Target: CGFloat] = [:]
    private var hidden: Set<Target> = []
    private var log: FileHandle?
    private var store: Switches?
    private var started = false
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    static func main() {
        let app = NSApplication.shared
        let delegate = Benchmark()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_: Notification) {
        guard let index = CommandLine.arguments.firstIndex(of: "--record"),
              let path = CommandLine.arguments.dropFirst(index + 1).first else { exit(64) }
        let folder = URL(filePath: path)
        let file = folder.appending(path: "bench.log")
        guard !FileManager.default.fileExists(atPath: file.path),
              FileManager.default.createFile(atPath: file.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: file) else { exit(73) }
        log = handle
        let item = NSStatusBar.system.statusItem(withLength: 30)
        item.button?.title = "Δ"
        anchor = item
        Task {
            do {
                try await Task.sleep(for: .seconds(1))
                try calibrate(folder)
                let switches = try Switches()
                if (try? switches.states()) == nil { try requestAccess() }
                let initial = try switches.states()
                for target in Target.allCases { record("\(target.rawValue) \(initial[target] as Any)") }
                guard Target.allCases.allSatisfy({ initial[$0] == true }) else { throw ProbeError.unexpectedState }
                store = switches
                if CommandLine.arguments.contains("--search") {
                    try await search(folder)
                } else {
                    try await run()
                }
                guard try switches.states() == initial else { throw ProbeError.unexpectedState }
                record("restored verified")
            } catch {
                record("stopped \(error)")
                restore()
            }
            NSApp.terminate(nil)
        }
    }

    private func requestAccess() throws {
        let folder = URL.homeDirectory.appending(
            path: "Library/Group Containers/group.com.apple.controlcenter/Library/Preferences"
        )
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.message = "Select Control Center’s Preferences folder to measure SwitchProbeA and SwitchProbeB."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        record("waiting for folder selection")
        NSApp.activate()
        guard panel.runModal() == .OK, panel.url?.standardizedFileURL.path == folder.standardizedFileURL.path else {
            throw ProbeError.missingAccess
        }
    }

    private var position: CGFloat? {
        guard let window = anchor?.button?.window, window.occlusionState.contains(.visible),
              window.screen != nil else { return nil }
        return window.frame.midX
    }

    private func calibrate(_ folder: URL) throws {
        guard let position else { throw ProbeError.noObservation }
        origin = position
        for target in Target.allCases {
            let data = try String(contentsOf: folder.appending(path: target.rawValue + ".log"), encoding: .utf8)
            let fields = data.split(separator: "\n").last?.split(separator: " ") ?? []
            guard fields.count == 4, fields[1] == "on", let center = Double(fields[2]), center > origin,
                  let width = Double(fields[3]), width > 0 else { throw ProbeError.noObservation }
            widths[target] = width
            record("calibrate \(target.rawValue) center=\(center) width=\(width) origin=\(origin)")
        }
    }

    private func record(_ text: String) {
        log?.write(Data((text + "\n").utf8))
    }

    private func change(_ group: [Target], _ visible: Bool, _ mode: String, wait: Bool = true) async throws {
        guard let store else { throw ProbeError.missingAccess }
        let label = "\(mode) \(group.map(\.rawValue).joined()) \(visible ? "show" : "hide")"
        started = true
        let start = now
        try store.change(group, to: visible)
        let commit = now
        record("write \(label) \(start) \(commit)")
        if visible { hidden.subtract(group) } else { hidden.formUnion(group) }
        if wait { try await settle(label, start: start, commit: commit) }
    }

    /// The target's own status window can remain visible in AppKit even after MenuBarAgent hides its icon.
    private func settle(_ label: String, start: Double, commit: Double) async throws {
        let wanted = origin + hidden.reduce(0) { $0 + widths[$1]! }
        var reached: Double?
        var previous: CGFloat?
        while now - start < 4 {
            let current = position
            let timestamp = now
            if current != previous {
                record("position \(timestamp) \(current ?? -1)")
                previous = current
            }
            if current == wanted {
                if let reached, timestamp - reached >= 0.045 {
                    record("ready \(label) \(start) \(commit) \(reached)")
                    return
                }
                if reached == nil { reached = timestamp }
            } else {
                reached = nil
            }
            try await Task.sleep(for: .milliseconds(8))
        }
        throw ProbeError.noObservation
    }

    private var confirmed: Double?

    @objc private func confirm(_ field: NSSearchField) {
        guard field.stringValue.lowercased() == "ta" else { return }
        confirmed = now
        field.window?.orderOut(nil)
    }

    private func search(_ folder: URL) async throws {
        guard AXIsProcessTrusted() else {
            record("Accessibility required for SwitchProbe")
            throw ProbeError.missingAccess
        }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 32),
            styleMask: [.nonactivatingPanel, .titled],
            backing: .buffered,
            defer: false
        )
        let field = NSSearchField(frame: panel.contentView!.bounds)
        field.sendsWholeSearchString = true
        field.target = self
        field.action = #selector(confirm(_:))
        panel.contentView = field
        panel.title = "SwitchProbe"
        panel.center()
        panel.level = .floating
        panel.hidesOnDeactivate = false
        defer { panel.orderOut(nil) }
        try await change([.first], false, "prepare")
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        let deadline = now + 45
        while confirmed == nil, now < deadline { try await Task.sleep(for: .milliseconds(2)) }
        guard let confirmed else { throw ProbeError.noObservation }
        record("confirmed \(confirmed)")
        guard let current = position, let width = widths[.first] else { throw ProbeError.noObservation }
        origin = current - width
        try await change([.first], true, "search", wait: false)
        while position != origin, now - confirmed < 2 { try await Task.sleep(for: .milliseconds(4)) }
        guard position == origin else { throw ProbeError.noObservation }
        record("layout \(now)")
        let data = try String(contentsOf: folder.appending(path: "A.log"), encoding: .utf8)
        guard let line = data.split(separator: "\n").last(where: { $0.contains(" on ") }),
              let center = Float(line.split(separator: " ")[2]) else { throw ProbeError.noObservation }
        var hit: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), center, 13, &hit)
        var title: CFTypeRef?
        guard result == .success, let hit else { throw ProbeError.noObservation }
        AXUIElementCopyAttributeValue(hit, kAXTitleAttribute as CFString, &title)
        record("target \(title as? String ?? "unknown")")
        guard title as? String == "TA" else { throw ProbeError.unexpectedState }
        record("press \(now)")
        let response = AXUIElementPerformAction(hit, kAXPressAction as CFString)
        record("response \(response.rawValue) \(now)")
    }

    private func run() async throws {
        for mode in ["hold", "single", "batch", "serial", "idle", "reverse"] {
            let cycles = ["hold": 1, "idle": 3, "reverse": 3][mode] ?? 5
            for _ in 0 ..< cycles {
                guard position == origin else { throw ProbeError.noObservation }
                if mode == "reverse" {
                    try await change([.first], false, mode, wait: false)
                    try await observe(forSeconds: 0.1)
                    try await change([.first], true, mode, wait: false)
                    try await observe(forSeconds: 2.5)
                    continue
                }
                for visible in [false, true] {
                    try await measure(mode, visible: visible)
                }
            }
        }
        guard position == origin else { throw ProbeError.noObservation }
    }

    private func observe(forSeconds duration: Double) async throws {
        let start = now
        var last = position
        while now - start < duration {
            if position != last {
                last = position
                record("reverse-position \(now) \(last ?? -1)")
            }
            try await Task.sleep(for: .milliseconds(8))
        }
    }

    private func measure(_ mode: String, visible: Bool) async throws {
        switch mode {
        case "batch": try await change(Target.allCases, visible, mode)
        case "serial":
            for target in Target.allCases { try await change([target], visible, mode) }
        default: try await change([.first], visible, mode)
        }
        if mode == "hold" {
            try await Task.sleep(for: .seconds(8))
        } else {
            try await Task.sleep(for: .milliseconds(mode == "idle" ? 1600 : 30))
        }
    }

    private func restore() {
        guard started, let store else { return }
        do {
            let current = try store.states()
            let off = Target.allCases.filter { current[$0] == false }
            if !off.isEmpty { try store.change(off, to: true) }
            let final = try store.states()
            record("restored \(Target.allCases.allSatisfy { final[$0] == true })")
            started = false
        } catch {
            record("restore failed \(error)")
        }
    }

    func applicationWillTerminate(_: Notification) {
        restore()
        try? log?.close()
    }
}
