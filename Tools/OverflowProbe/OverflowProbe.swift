import AppKit

@main
@MainActor
final class OverflowProbe: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let bar = NSStatusBar.system
    private var layoutID = ""
    private var markers: [(name: String, item: NSStatusItem)] = []
    private var spacers: [[NSStatusItem]] = []
    private var trials: [Trial] = []
    private var baseline: Observation?
    private var step = 0
    private var measuring = false
    private let manual = CommandLine.arguments.contains("--manual")
    private let park = CommandLine.arguments.contains("--park")
    private let idleWidth: CGFloat = CommandLine.arguments.contains("--zero") ? 0 : 1
    private let started = ProcessInfo.processInfo.systemUptime
    private var logFile: FileHandle?

    static func main() {
        let app = NSApplication.shared
        let delegate = OverflowProbe()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_: Notification) {
        let args = CommandLine.arguments
        let sizes = args.firstIndex(of: "--groups").map { args.dropFirst($0 + 1).first ?? "" } ?? "1,2,1"
        let counts = sizes.split(separator: ",", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        guard !counts.isEmpty, counts.allSatisfy({ (1 ... 9).contains($0) }), counts.reduce(0, +) <= 16 else {
            log("Use --groups 2,2 or another list of 1–9 items per group, up to 16 items total.")
            exit(64)
        }
        // macOS restores visibility by registration slot otherwise: yesterday's spacer can be today's marker.
        let mode = park ? "park" : "width-\(Int(idleWidth))"
        layoutID = mode + "-" + counts.map(String.init).joined(separator: "-")
        let groups = counts.enumerated().map { index, count in
            (1 ... count).map { "\(UnicodeScalar(65 + index)!)\($0)" }
        }
        let screens = NSScreen.screens.map(\.frame)
        guard let width = screens.map(\.width).min() else { exit(1) }
        let url = URL.libraryDirectory.appending(path: "Logs/OverflowProbe-\(UUID().uuidString).log")
        if FileManager.default.createFile(atPath: url.path, contents: nil) {
            logFile = try? FileHandle(forWritingTo: url)
            log("report=\(url.path)")
        }
        let version = ProcessInfo.processInfo.operatingSystemVersionString
        log("\(version) screens=\(screens) groups=\(sizes) manual=\(manual) mode=\(mode)")
        log("Window proxies only. Check the system overflow arrow and click markers to verify real menus.")
        trials = Trial.plan(groups: groups, screenWidth: width, cycles: manual ? 1 : 5)

        // New status items normally land on the left. R must stay usable to the right of every boundary.
        let guardItem = marker("R")
        if manual {
            guardItem.button?.target = self
            guardItem.button?.action = #selector(advance)
            log("Click R for the next step; click any lettered item for its menu. Auto-exit after 120 seconds.")
        } else {
            attachMenu(to: guardItem, name: "R")
        }
        for (index, group) in groups.enumerated().reversed() {
            spacers.append((0 ..< 2).map { slot in
                statusItem("spacer-\(index)-\(slot)", length: idleWidth)
            })
            for name in group.reversed() { attachMenu(to: marker(name), name: name) }
        }
        markers.reverse()
        spacers.reverse()
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { NSApp.terminate(nil) }
        advance()
    }

    private func statusItem(_ name: String, length: CGFloat) -> NSStatusItem {
        let item = bar.statusItem(withLength: length)
        item.autosaveName = "probe-\(layoutID)-\(name)"
        item.isVisible = true
        return item
    }

    private func marker(_ name: String) -> NSStatusItem {
        let item = statusItem(name, length: 32)
        item.button?.title = name
        markers.append((name, item))
        return item
    }

    private func attachMenu(to item: NSStatusItem, name: String) {
        let menu = NSMenu(title: name)
        menu.delegate = self
        menu.addItem(
            withTitle: "Quit OverflowProbe (\(name))",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        item.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        log("menu-open=\(menu.title) step=\(step)")
    }

    func menuDidClose(_ menu: NSMenu) {
        log("menu-closed=\(menu.title) step=\(step)")
    }

    private func observe() -> Observation {
        Observation(slots: markers.map { name, item in
            guard let window = item.button?.window else {
                return .init(name: name, placement: .unknown, frame: .zero)
            }
            let frame = window.frame
            let placement: Observation.Placement = if frame.isEmpty {
                .unknown
            } else if window.occlusionState.contains(.visible), window.screen != nil {
                .drawn
            } else {
                .occluded
            }
            return .init(name: name, placement: placement, frame: frame)
        })
    }

    private func apply(_ trial: Trial) {
        if let guardItem = markers.last?.item, guardItem.length != 32 + trial.extraWidth {
            guardItem.length = 32 + trial.extraWidth
        }
        for (index, boundary) in spacers.enumerated() {
            for (slot, item) in boundary.enumerated() {
                let active = index == trial.boundary && trial.widths.indices.contains(slot)
                // On 27.3.1 shrinking a used spacer to 1 pt can leave a 17 pt slot.
                if park, !active {
                    if item.isVisible { item.isVisible = false }
                    continue
                }
                let width = active ? trial.widths[slot] : idleWidth
                if item.length != width { item.length = width }
                if park, !item.isVisible { item.isVisible = true }
            }
        }
    }

    @objc private func advance() {
        guard !measuring else { return }
        measuring = true
        Task {
            repeat {
                guard step < trials.count else {
                    NSApp.terminate(nil)
                    return
                }
                let trial = trials[step]
                step += 1
                log("step=\(step) \(trial.name) widths=\(trial.widths) expected-off=\(trial.expectedHidden.sorted())")
                if trial.burst {
                    for _ in 0 ..< 4 {
                        apply(trial)
                        try? await Task.sleep(for: .milliseconds(70))
                        apply(trials[0])
                        try? await Task.sleep(for: .milliseconds(70))
                    }
                }
                apply(trial)
                await measure(trial)
            } while !manual
            measuring = false
        }
    }

    private func measure(_ trial: Trial) async {
        var last: Observation?
        var unchanged = 0
        for _ in 0 ..< (step == 1 ? 30 : 16) {
            try? await Task.sleep(for: .milliseconds(50))
            let sample = observe()
            if sample == last {
                unchanged += 1
            } else {
                log(sample.description)
                last = sample
                unchanged = 0
            }
        }
        guard let last else { return }
        if step == 1, unchanged >= 4 { baseline = last }
        let result = baseline.map { last.verdict(for: trial, baseline: $0) } ?? "inconclusive"
        log("step=\(step) result=\(unchanged < 4 ? "unstable" : result)")
    }

    private func log(_ text: String) {
        let timestamp = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
        let data = Data("\(timestamp)ms \(text)\n".utf8)
        FileHandle.standardOutput.write(data)
        logFile?.write(data)
    }

    func applicationWillTerminate(_: Notification) {
        for boundary in spacers {
            for item in boundary { bar.removeStatusItem(item) }
        }
        for marker in markers { bar.removeStatusItem(marker.item) }
        log("removed probe items")
        try? logFile?.close()
    }
}
