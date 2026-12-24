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
        let timer = Timer(timeInterval: 0.008, target: self, selector: #selector(sample), userInfo: nil, repeats: true)
        timer.tolerance = 0
        RunLoop.main.add(timer, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + 900) { NSApp.terminate(nil) }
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
